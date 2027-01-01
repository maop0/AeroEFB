using static AeroEFB.Native;
using static AeroEFB.FlightPlans;
using static System.BitConverter;

namespace AeroEFB;

// Queries run only on the SimConnect poll loop. IDs are never reused when the route changes.
sealed class RouteFacilities(nint sim, uint first = RouteFacilities.FirstRequest)
{
    const uint Waypoint = 60, Vor = 61, Ndb = 62, Departure = 63, Arrival = 64, Airport = 65;
    public const uint FirstRequest = 0x40000000;
    uint sequence = first;
    readonly Queue<(Leg Leg, uint Definition)> queue = new();
    readonly Dictionary<uint, (Leg Leg, uint Definition, long Start)> pending = [];
    readonly Dictionary<Leg, Point?> positions = [];
    readonly ProcedureData departures = new(), arrivals = new();

    public void Configure()
    {
        void Define(uint id, params string[] fields)
        {
            foreach (var field in fields) Check(SimConnect_AddToFacilityDefinition(sim, id, field));
        }
        foreach (var (id, name) in new[] { (Waypoint,"WAYPOINT"), (Vor,"VOR"), (Ndb,"NDB"), (Airport,"AIRPORT") })
        {
            var prefix = id == Vor ? "VOR_" : "";
            Define(id,"OPEN "+name,prefix+"LATITUDE",prefix+"LONGITUDE","CLOSE "+name);
        }
        foreach (var (id, name) in new[] { (Departure,"DEPARTURE"), (Arrival,"ARRIVAL") })
        {
            void Legs(string type = "APPROACH_LEG") =>
                Define(id,"OPEN "+type,"TYPE","FIX_ICAO","FIX_LATITUDE","FIX_LONGITUDE","CLOSE "+type);
            Define(id,"OPEN AIRPORT","LATITUDE","LONGITUDE","OPEN "+name,"NAME",
                      "OPEN RUNWAY_TRANSITION","RUNWAY_NUMBER","RUNWAY_DESIGNATOR");
            Legs();
            Define(id,"CLOSE RUNWAY_TRANSITION","OPEN ENROUTE_TRANSITION","NAME");
            Legs();
            Define(id,"CLOSE ENROUTE_TRANSITION");
            Legs();
            Define(id,"CLOSE "+name);
            if (id == Arrival)
            {
                Define(id,"OPEN APPROACH","TYPE","RUNWAY_NUMBER","RUNWAY_DESIGNATOR","SUFFIX",
                          "OPEN APPROACH_TRANSITION","NAME","IAF_ICAO");
                Legs();
                Define(id,"CLOSE APPROACH_TRANSITION");
                Legs("FINAL_APPROACH_LEG");
                Define(id,"CLOSE APPROACH");
            }
            Define(id,"CLOSE AIRPORT");
        }
    }

    public void Reset()
    {
        queue.Clear();
        pending.Clear();
        positions.Clear();
        departures.Clear();
        arrivals.Clear();
    }

    public void Begin(PlnData data)
    {
        Reset();
        if (data.Procedures.Sid != null) queue.Enqueue((new(data.Origin,'A',"",null),Departure));
        if (data.Destination.Length > 0 && (data.Procedures.Star != null || data.Procedures.Approach != null))
            queue.Enqueue((new(data.Destination,'A',"",null),Arrival));
        foreach (var leg in data.Legs.Where(l => l.Location == null).Distinct())
        {
            uint definition = leg.Kind switch { 'W' => Waypoint, 'V' => Vor, 'N' => Ndb, 'A' => Airport, _ => 0 };
            if (definition != 0 && leg.Ident.Length is > 0 and <= 8 && leg.Ident.All(char.IsAsciiLetterOrDigit)
                && leg.Region.Length <= 2 && leg.Region.All(char.IsAsciiLetterOrDigit))
                queue.Enqueue((leg, definition));
        }
    }

    public bool Ready()
    {
        long now = Environment.TickCount64;
        foreach (var (id, request) in pending)
            if (now - request.Start > 6000) pending.Remove(id);
        while (pending.Count < 32 && queue.TryDequeue(out var item))
        {
            var (leg, definition) = item;
            uint id = ++sequence;
            int hr = leg.Kind == 'A' ? SimConnect_RequestFacilityData(sim, definition, id, leg.Ident, "")
                : SimConnect_RequestFacilityData_EX1(sim, definition, id, leg.Ident, leg.Region, (byte)leg.Kind);
            if (hr >= 0) pending[id] = (leg, definition, now);
        }
        return queue.Count == 0 && pending.Count == 0;
    }

    public void Receive(uint id, bool end, ReadOnlySpan<byte> data)
    {
        if (!pending.TryGetValue(id, out var request)) return;
        if (end) { pending.Remove(id); return; }
        if (data.Length < 40) return;
        int type = ToInt32(data[24..]);
        if (request.Definition is Departure or Arrival)
            (request.Definition == Departure ? departures : arrivals).Add(type, data);
        else if (data.Length >= 56 && type == (request.Leg.Kind switch { 'W'=>21, 'V'=>19, 'N'=>20, _=>0 }))
        {
            var p = new Point(ToDouble(data[40..]), ToDouble(data[48..]));
            // Ambiguous matches are a break in the route, never pick the last one.
            if (p.Valid && !positions.TryAdd(request.Leg, p)) positions[request.Leg] = null;
        }
    }

    public FlightPlan Build(PlnData data, Point? origin, Point? destination)
    {
        var proc = data.Procedures;
        // The A330 may report only the procedure names. Keep the raw reply
        // untouched and infer a runway only from a single published branch.
        if (data.Source == AvionicsRoute.Source)
            data = data with {
                DepartureRunway = data.DepartureRunway ?? departures.UniqueRunway(10, proc.Sid),
                ArrivalRunway = data.ArrivalRunway ?? arrivals.UniqueRunway(11, proc.Star)
            };
        string? approach = proc.Approach == null ? null : proc.Approach + " " + (proc.ApproachRunway ?? data.ArrivalRunway);
        List<Fix> fixes = [];
        List<string> missing = [];
        bool gap = false;
        void Append(Fix? fix)
        {
            if (fix == null) { gap = true; return; }
            if (!gap && fixes.Count > 0 && fixes[^1].Ident == fix.Ident && fixes[^1].Distance(fix) < .05) return;
            fixes.Add(fix with { BreakBefore = gap || fix.BreakBefore });
            gap = false;
        }
        void Procedure(IEnumerable<Fix?>? legs, string name)
        {
            if (legs == null) { missing.Add(name); gap = true; return; }
            foreach (var leg in legs) Append(leg == null ? null : leg with { Segment = name });
        }
        if (data.NeedsOrigin && origin != null) Append(new(data.Origin,origin.Lat,origin.Lon));
        if (proc.Sid != null) Procedure(departures.Procedure(10, proc.Sid, data.DepartureRunway, proc.SidTransition), proc.Sid);
        foreach (var leg in data.Legs)
        {
            var p = leg.Location ?? positions.GetValueOrDefault(leg);
            if (p == null) { gap = true; missing.Add(leg.Ident); continue; }
            if (leg.BreakBefore || !string.IsNullOrEmpty(leg.Via)) gap = true;
            Append(new(leg.Ident,p.Lat,p.Lon,Segment:leg.Via));
        }
        if (data.Source == AvionicsRoute.Source && data.TrailingGap) gap = true;
        if (proc.Star != null) Procedure(arrivals.Procedure(11, proc.Star, data.ArrivalRunway, proc.StarTransition), proc.Star);
        if (approach != null) Procedure(arrivals.Approach(approach, proc.ApproachTransition, proc.Suffix), approach);
        else if (data.Source == AvionicsRoute.Source && proc.Star != null && !missing.Contains(proc.Star)
            && data.ArrivalRunway is { } runway && arrivals.Threshold(runway) is { } threshold)
            Append(threshold);
        bool endpointsOnly = data.NeedsOrigin && data.NeedsDestination && fixes.Count == 1;
        if (data.NeedsDestination && destination != null)
            Append(new(data.Destination,destination.Lat,destination.Lon,endpointsOnly));
        if (fixes.Count is < 2 or > 1500) throw new InvalidDataException("Invalid resolved plan length");
        return new(data.Source,data.Origin,data.Destination,[.. fixes],data.Cruise,EndpointsOnly:endpointsOnly,
            DepartureRunway:data.DepartureRunway,ArrivalRunway:data.ArrivalRunway,Sid:proc.Sid,Star:proc.Star,
            Approach:approach,Unresolved:[..missing], SidTransition:proc.SidTransition,
            StarTransition:proc.StarTransition, ApproachTransition:proc.ApproachTransition, ApproachSuffix:proc.Suffix,
            TrailingDiscontinuity:gap && data.Source == AvionicsRoute.Source && data.TrailingGap);
    }
}

sealed class ProcedureData
{
    record Node(int Id, int Parent, int Type, string Name, string? Alternate = null, Fix? Fix = null);
    readonly List<Node> nodes = [];
    public void Clear() => nodes.Clear();
    static string Runway(int n, int d) => $"{n:00}" + (d switch { 1=>"L",2=>"R",3=>"C",4=>"W",5=>"A",6=>"B",_=>"" });
    static string ApproachName(int type) => type switch
    {
        1=>"GPS",2=>"VOR",3=>"NDB",4=>"ILS",5=>"LOCALIZER",6=>"SDF",7=>"LDA",8=>"VORDME",
        9=>"NDBDME",10=>"RNAV",11=>"LOCALIZER_BACK_COURSE",_=>"?"
    };
    public void Add(int type, ReadOnlySpan<byte> record)
    {
        var b = record[40..];
        if (b.Length < 8) return;
        int id = ToInt32(record[16..]), parent = ToInt32(record[20..]);
        switch (type)
        {
            case 10 or 11 or 13: nodes.Add(new(id,parent,type,SimSession.Text(b[..8]))); break;
            case 12: nodes.Add(new(id,parent,type,Runway(ToInt32(b),ToInt32(b[4..])))); break;
            case 5 when b.Length >= 16:
                nodes.Add(new(id,parent,type,ApproachName(ToInt32(b))+" "+Runway(ToInt32(b[4..]),ToInt32(b[8..])),
                    ((char)ToInt32(b[12..])).ToString().Trim(' ','\0'))); break;
            case 6 when b.Length >= 16: nodes.Add(new(id,parent,type,SimSession.Text(b[..8]),SimSession.Text(b[8..16]))); break;
            case 7 or 8 when b.Length >= 28:
                var label = SimSession.Text(b[4..12]);
                var fix = new Fix(label,ToDouble(b[12..]),ToDouble(b[20..]),ToInt32(b) is not (4 or 7 or 15 or 18));
                nodes.Add(new(id,parent,type,label,Fix:label.Length > 0 && fix.Valid && (fix.Lat != 0 || fix.Lon != 0) ? fix : null));
                break;
        }
    }

    IEnumerable<Fix?> Legs(Node node) => nodes.Where(n => n.Parent == node.Id && n.Type is 7 or 8).Select(n=>n.Fix);
    public string? UniqueRunway(int type, string? name)
    {
        if (name == null) return null;
        var procedures = nodes.Where(n => n.Type == type && n.Name == name).ToArray();
        if (procedures.Length != 1) return null;
        var branches = nodes.Where(n => n.Parent == procedures[0].Id && n.Type == 12).ToArray();
        return branches.Length == 1 && !branches[0].Name.StartsWith("00") ? branches[0].Name : null;
    }

    // Multiple approaches can share a threshold. Do not select an approach
    // or import its intermediate fixes when the aircraft did not report one.
    public Fix? Threshold(string runway)
    {
        var fixes = nodes.Where(n => n.Type == 8 && n.Name == "RW" + runway)
            .Select(n => n.Fix).OfType<Fix>().ToArray();
        return fixes.Length > 0 && fixes.All(f => f.Distance(fixes[0]) < .05) ? fixes[0] : null;
    }

    public IEnumerable<Fix?>? Procedure(int type,string name,string? runway,string? transition)
    {
        var main = nodes.FirstOrDefault(n=>n.Type == type && n.Name == name);
        if (main == null) return null;
        var branches = nodes.Where(n=>n.Parent == main.Id).ToList();
        var rw = branches.FirstOrDefault(n=>n.Type==12 && n.Name==runway);
        var en = branches.FirstOrDefault(n=>n.Type==13 && n.Name==transition);
        IEnumerable<Fix?> runwayLegs = rw != null ? Legs(rw) : branches.Any(n=>n.Type==12) ? [null] : [];
        IEnumerable<Fix?> enrouteLegs = en != null ? Legs(en) : transition != null ? [null] : [];
        var all = type == 10 ? runwayLegs.Concat(Legs(main)).Concat(enrouteLegs)
                             : enrouteLegs.Concat(Legs(main)).Concat(runwayLegs);
        return all.Any(x=>x!=null) ? all : null;
    }

    public IEnumerable<Fix?>? Approach(string name,string? transition,string? suffix)
    {
        var apps = nodes.Where(n=>n.Type==5 && n.Name==name && (suffix==null || n.Alternate==suffix)).ToList();
        if (apps.Count != 1) return null;
        var main = apps[0];
        var entry = nodes.FirstOrDefault(n=>n.Parent==main.Id && n.Type==6 && (n.Name==transition || n.Alternate==transition));
        if (transition != null && entry == null) return null;
        return entry == null ? Legs(main) : Legs(entry).Concat(Legs(main));
    }
}
