using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;

namespace AeroEFB;

static class FlightPlans
{
    static bool Number(string? raw, out double n) =>
        double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out n) && double.IsFinite(n);

    public static FlightPlan SimBrief(Stream data)
    {
        using var doc = JsonDocument.Parse(data);
        var root = doc.RootElement;
        static JsonElement Get(JsonElement e, string key) =>
            e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var value) ? value : default;
        static string Text(JsonElement e, string key) => Get(e, key).ToString().Trim();
        var points = new List<Fix>();
        bool gap = false;
        void Add(JsonElement entry, string field, bool required = false)
        {
            var ident = Text(entry, field);
            if (ident.Length is 0 or > 64 || !Number(Text(entry, "pos_lat"), out var lat) ||
                !Number(Text(entry, "pos_long"), out var lon) || !new Point(lat, lon).Valid)
            {
                if (required) throw new InvalidDataException("Invalid SimBrief airport");
                gap = true;
                return;
            }
            if (points.Count == 0 || points[^1].Ident != ident || points[^1].Distance(new(lat, lon)) > 0.1)
                points.Add(new(ident, lat, lon, gap));
            gap = false;
        }
        Add(Get(root, "origin"), "icao_code", true);
        var fixes = Get(Get(root, "navlog"), "fix");
        if (fixes.ValueKind == JsonValueKind.Object) Add(fixes, "ident");
        else if (fixes.ValueKind == JsonValueKind.Array)
            foreach (var entry in fixes.EnumerateArray()) Add(entry, "ident");
        else throw new InvalidDataException("Missing SimBrief navlog");
        Add(Get(root, "destination"), "icao_code", true);
        if (points.Count is < 2 or > 1000) throw new InvalidDataException("Invalid route length");
        return new("SIMBRIEF", points[0].Ident, points[^1].Ident, [.. points],
                   Text(Get(root, "general"), "initial_altitude"), Text(Get(root, "alternate"), "icao_code"),
                   Text(Get(root, "params"), "airac"));
    }

    static double Coordinate(string raw)
    {
        var part = raw.Trim().ToUpperInvariant();
        if (Number(part, out var n)) return n;
        var m = Regex.Match(part, """^([NSEW])\s*(\d{1,3})°\s*(\d{1,2})'\s*(\d+(?:\.\d+)?)"?$""");
        if (!m.Success) return double.NaN;
        double Value(int i) => double.Parse(m.Groups[i].Value, CultureInfo.InvariantCulture);
        if (Value(3) >= 60 || Value(4) >= 60) return double.NaN;
        return (m.Groups[1].Value is "S" or "W" ? -1 : 1) * (Value(2) + Value(3) / 60 + Value(4) / 3600);
    }

    // Legacy PLN includes airports in the waypoint list. 2024 EFB PLN can omit both
    // airport coordinates and all en-route fixes. Resolve those airports through SimConnect.
    internal record Leg(string Ident, char Kind, string Region, Point? Location, string? Via = null, bool BreakBefore = false);
    internal record Procedures(string? Sid, string? SidTransition, string? Star, string? StarTransition,
                               string? Approach, string? ApproachRunway, string? ApproachTransition, string? Suffix);
    internal record PlnData(string Origin, string Destination, Fix[] Points, string? Cruise, bool TrailingGap,
                            string? DepartureRunway, string? ArrivalRunway)
    {
        public Leg[] Legs { get; init; } = [];
        public required Procedures Procedures { get; init; }
        public string Source { get; init; } = "MSFS PLN";
        public bool NeedsOrigin => Points.Length == 0 || Points[0].Ident != Origin;
        public bool NeedsDestination => Destination.Length > 0 && (Points.Length == 0 || Points[^1].Ident != Destination);

        public FlightPlan Complete(bool simulator, Point? departure = null, Point? arrival = null)
        {
            List<Fix> fixes = [.. Points];
            if (NeedsOrigin && departure is { Valid: true }) fixes.Insert(0, new(Origin, departure.Lat, departure.Lon));
            if (NeedsDestination && arrival is { Valid: true })
                fixes.Add(new(Destination, arrival.Lat, arrival.Lon, TrailingGap || Points.Length == 0));
            if (fixes.Count is < 2 or > 1000) throw new InvalidDataException("Invalid .pln waypoints");
            return new(simulator ? "MSFS PLN" : "FILE PLN", Origin, Destination, [.. fixes],
                       Cruise, EndpointsOnly: Points.Length == 0, DepartureRunway: DepartureRunway, ArrivalRunway: ArrivalRunway);
        }
    }

    public static FlightPlan Pln(string path, bool simulator = false) => ReadPln(path).Complete(simulator);

    public static PlnData ReadPln(string path)
    {
        if (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\") ||
            !Path.GetExtension(path).Equals(".pln", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Expected a local .pln file");
        using var stream = File.OpenRead(path);
        using var xml = XmlReader.Create(stream, new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 4_000_000
        });
        return ParsePln(XDocument.Load(xml));
    }

    public static PlnData ParsePln(XDocument document)
    {
        var plan = document.Descendants().FirstOrDefault(e => e.Name.LocalName == "FlightPlan.FlightPlan")
                   ?? throw new InvalidDataException("No MSFS flight plan");
        static string? Field(XElement e, string key) => e.Elements().FirstOrDefault(c => c.Name.LocalName == key)?.Value.Trim();
        string? Runway(string section)
        {
            var details = plan.Elements().FirstOrDefault(e => e.Name.LocalName == section);
            if (details == null || !int.TryParse(Field(details, "RunwayNumberFP"), out int number) ||
                number is < 1 or > 36) return null;
            var suffix = Field(details, "RunwayDesignatorFP")?.ToUpperInvariant() switch
            {
                "LEFT" => "L", "RIGHT" => "R", "CENTER" => "C", "WATER" => "W",
                "A" => "A", "B" => "B", null or "" or "NONE" => "", _ => null
            };
            return suffix == null ? null : $"{number:00}{suffix}";
        }
        List<Fix> points = [];
        List<Leg> legs = [];
        bool gap = false;
        foreach (var entry in plan.Elements().Where(e => e.Name.LocalName == "ATCWaypoint"))
        {
            var id = entry.Attribute("id")?.Value.Trim() ??
                     entry.Descendants().FirstOrDefault(e => e.Name.LocalName == "ICAOIdent")?.Value.Trim();
            var pos = Field(entry, "WorldPosition")?.Split(',');
            var kind = Field(entry, "ATCWaypointType")?.ToUpperInvariant() switch
            {
                "INTERSECTION" => 'W', "NDB" => 'N', "VOR" => 'V', "AIRPORT" => 'A', _ => '?'
            };
            var region = entry.Descendants().FirstOrDefault(e => e.Name.LocalName == "ICAORegion")?.Value.Trim() ?? "";
            var coord = pos is { Length: >= 2 } ? new Point(Coordinate(pos[0]), Coordinate(pos[1])) : null;
            var ident = entry.Descendants().FirstOrDefault(e => e.Name.LocalName == "ICAOIdent")?.Value.Trim();
            if (coord == null && !string.IsNullOrWhiteSpace(ident)) id = ident;
            legs.Add(new(id ?? "?", kind, region, coord is { Valid: true } ? coord : null, Field(entry,"ATCAirway")));
            if (string.IsNullOrEmpty(id) || coord is not { Valid: true })
            {
                gap = true;
                continue;
            }
            points.Add(new(id, coord.Lat, coord.Lon, gap));
            gap = false;
        }
        var origin = Field(plan, "DepartureID") ?? points.FirstOrDefault()?.Ident;
        var destination = Field(plan, "DestinationID") ?? points.LastOrDefault()?.Ident;
        if (string.IsNullOrEmpty(origin) || string.IsNullOrEmpty(destination) || legs.Count > 998)
            throw new InvalidDataException("Invalid .pln route");
        var cruise = Field(plan, "CruisingAlt");
        string? Detail(string section, string field)
        {
            var item = plan.Elements().FirstOrDefault(e => e.Name.LocalName == section);
            return item != null && Field(item, field) is { Length: > 0 } s ? s : null;
        }
        const string dep = "DepartureDetails", arr = "ArrivalDetails", app = "ApproachDetails";
        return new(origin, destination, [.. points], Number(cruise, out var feet) && feet > 0 ? feet.ToString(CultureInfo.InvariantCulture) : null,
                   gap, Runway(dep), Runway(arr))
        {
            Legs = [.. legs],
            Procedures = new(Detail(dep,"DepartureFP"), Detail(dep,"TransitionFP"), Detail(arr,"ArrivalFP"),
                             Detail(arr,"TransitionFP"), Detail(app,"ApproachTypeFP"), Runway(app), Detail(app,"TransitionFP"),
                             Detail(app,"SuffixFP") ?? Detail(app,"ApproachSuffixFP"))
        };
    }
}

sealed class DispatchService(Options options, FlightState state) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stop)
    {
        if (options.Pln != null)
        {
            try { state.SetPlan(FlightPlans.Pln(options.Pln)); }
            catch (Exception ex) when (ex is IOException or XmlException or InvalidDataException or UnauthorizedAccessException)
            {
                state.PlanError("PLN import failed");
                Console.Error.WriteLine(ex.Message);
            }
            return;
        }
        if (options.Pilot == null) return;
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = 16_000_000 };
        string? previous = null;
        while (!stop.IsCancellationRequested)
        {
            try
            {
                var json = await http.GetStringAsync(
                    $"https://www.simbrief.com/api/xml.fetcher.php?userid={options.Pilot}&json=1", stop);
                if (previous != json)
                {
                    using var stream = new MemoryStream(System.Text.Encoding.UTF8.GetBytes(json));
                    var plan = FlightPlans.SimBrief(stream);
                    state.SetPlan(plan);
                    previous = json;
                    Console.WriteLine($"SimBrief  {plan.Origin} → {plan.Destination}");
                }
                state.PlanError(null);
            }
            catch (Exception e) when (e is HttpRequestException or JsonException or InvalidDataException or TaskCanceledException)
            {
                if (!stop.IsCancellationRequested) state.PlanError("SimBrief refresh failed");
            }
            await Task.Delay(TimeSpan.FromMinutes(5), stop);
        }
    }
}
