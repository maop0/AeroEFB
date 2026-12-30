namespace AeroEFB;

record Point(double Lat, double Lon)
{
    [System.Text.Json.Serialization.JsonIgnore]
    public bool Valid => double.IsFinite(Lat) && Math.Abs(Lat) <= 90 && double.IsFinite(Lon) && Math.Abs(Lon) <= 180;
    const double Rad = Math.PI / 180;
    public double Distance(Point to)
    {
        double a = Math.Pow(Math.Sin((to.Lat - Lat) * Rad / 2), 2)
                 + Math.Cos(Lat * Rad) * Math.Cos(to.Lat * Rad) * Math.Pow(Math.Sin((to.Lon - Lon) * Rad / 2), 2);
        return 6880.13 * Math.Asin(Math.Sqrt(Math.Clamp(a, 0, 1)));
    }

    public double Bearing(Point to)
    {
        var delta = (to.Lon - Lon) * Rad;
        return (Math.Atan2(Math.Sin(delta) * Math.Cos(to.Lat * Rad),
            Math.Cos(Lat * Rad) * Math.Sin(to.Lat * Rad) -
            Math.Sin(Lat * Rad) * Math.Cos(to.Lat * Rad) * Math.Cos(delta)) / Rad + 360) % 360;
    }

    public Point Offset(double heading, double nm)
    {
        double d = nm / 3440.065, h = heading * Rad, l = Lat * Rad;
        double lat = Math.Asin(Math.Clamp(Math.Sin(l) * Math.Cos(d) + Math.Cos(l) * Math.Sin(d) * Math.Cos(h), -1, 1));
        double lon = Lon + Math.Atan2(Math.Sin(h) * Math.Sin(d) * Math.Cos(l), Math.Cos(d) - Math.Sin(l) * Math.Sin(lat)) / Rad;
        return new(lat / Rad, (lon + 540) % 360 - 180);
    }
}

record Position(double Lat, double Lon, double AltitudeFt, double IndicatedFt, double AglFt) : Point(Lat, Lon);
record Speed(double IasKt, double TasKt, double GsKt, double Mach, double VerticalFpm);
record Attitude(double HeadingTrue, double HeadingMagnetic, double TrackTrue, double Pitch, double Bank);
record Weather(double WindDirection, double WindSpeedKt, double TemperatureC);
record Aircraft(string Title, string Callsign);
record Sample(Position Position, Speed Speed, Attitude Attitude, Weather Environment, bool OnGround,
              bool Paused, Aircraft Aircraft, string? GpsNext = null, int? DemoLeg = null, Avionics? Avionics = null);
record Navigation(string Ident, int Index, double DistanceNm, DateTimeOffset? EtaUtc, string Method);
record Telemetry(long Sequence, DateTimeOffset Timestamp, Position Position, Speed Speed, Attitude Attitude,
    Weather Environment, bool OnGround, bool Paused, Aircraft Aircraft, Navigation? Navigation, Avionics? Avionics = null)
{
    public string Type => "telemetry";
    public int Version => 1;
}

record Fix(string Ident, double Lat, double Lon, bool BreakBefore = false, string? Segment = null) : Point(Lat, Lon);
record FlightPlan(string Source, string Origin, string Destination, Fix[] Waypoints, string? Cruise = null,
                  string? Alternate = null, string? Airac = null, bool EndpointsOnly = false,
                  string? DepartureRunway = null, string? ArrivalRunway = null, string? Sid = null,
                  string? Star = null, string? Approach = null, string[]? Unresolved = null,
                  string? SidTransition = null, string? StarTransition = null, string? ApproachTransition = null,
                  string? ApproachSuffix = null, string[]? ProcedureChanges = null, string[]? ReportedLegs = null,
                  bool TrailingDiscontinuity = false)
{
    public string[] ChangesFrom(FlightPlan? old)
    {
        if (old == null || old.Origin != Origin || old.Destination != Destination ||
            old.EndpointsOnly || EndpointsOnly) return [];
        List<string> changes = [];
        void Compare(string field, string? before, string? after)
        {
            if (before != after) changes.Add($"{field} {before ?? "—"} → {after ?? "—"}");
        }
        Compare("DEP", old.DepartureRunway, DepartureRunway);
        Compare("SID", old.Sid, Sid);
        Compare("SID TRANS", old.SidTransition, SidTransition);
        Compare("ARR", old.ArrivalRunway, ArrivalRunway);
        Compare("STAR", old.Star, Star);
        Compare("STAR TRANS", old.StarTransition, StarTransition);
        Compare("APP", old.Approach, Approach);
        Compare("APP SUFFIX", old.ApproachSuffix, ApproachSuffix);
        Compare("VIA", old.ApproachTransition, ApproachTransition);
        return [..changes];
    }

    // Only match a unique GPS fix in the simulator plan. Projection is an estimate, never an FMS claim.
    public Navigation? Next(Sample s, DateTimeOffset now)
    {
        if (EndpointsOnly) return null;
        int next = -1;
        string method = "EST";
        if (s.DemoLeg == null && IniA330.Supports(s.Aircraft))
        {
            if (s.Avionics == null || IniA330.Estimate(this, s, s.Avionics) is not { } match) return null;
            (next, method) = match;
        }
        if (Source == "DEMO" && s.DemoLeg is int leg) (next, method) = (leg, "DEMO");
        if (next < 0 && Source.StartsWith("MSFS ", StringComparison.Ordinal) && !string.IsNullOrWhiteSpace(s.GpsNext))
        {
            var first = Array.FindIndex(Waypoints, w => w.Ident.Equals(s.GpsNext, StringComparison.OrdinalIgnoreCase));
            if (first > 0 && first == Array.FindLastIndex(Waypoints, w => w.Ident.Equals(s.GpsNext, StringComparison.OrdinalIgnoreCase)))
                (next, method) = (first, "GPS");
        }
        if (next < 0)
        {
            double best = 80; // Avoid guessing a leg when far from the route.
            for (int i = 1; i < Waypoints.Length; ++i)
            {
                var a = Waypoints[i - 1];
                var b = Waypoints[i];
                var length = a.Distance(b);
                if (b.BreakBefore || length < 0.01) continue;
                var along = a.Distance(s.Position) * Math.Cos((a.Bearing(s.Position) - a.Bearing(b)) * Math.PI / 180);
                var distance = a.Offset(a.Bearing(b), Math.Clamp(along, 0, length)).Distance(s.Position);
                if (distance <= best) (best, next) = (distance, i);
            }
        }
        return Target(next, method, s, now);
    }

    internal Navigation? Target(int next, string method, Sample s, DateTimeOffset now)
    {
        if (next < 1 || next >= Waypoints.Length) return null;
        var fix = Waypoints[next];
        var nm = s.Position.Distance(fix);
        DateTimeOffset? eta = s.Speed.GsKt > 5 && !s.Paused ? now.AddHours(nm / s.Speed.GsKt) : null;
        return new(fix.Ident, next, nm, eta, method);
    }
}

record Status(string Mode, bool Connected, bool Valid, string State, long PlanRevision, string? PlanError)
{
    public string Type => "status";
    public int Version => 1;
}
record AvionicsReport(DateTimeOffset ReceivedUtc, string Source, string Origin, string Destination,
    string? DepartureRunway, string? ArrivalRunway, string? Cruise, FlightPlans.Procedures Procedures,
    FlightPlans.Leg[] Legs, bool TrailingDiscontinuity);
record Snapshot(Status Status, Telemetry? Telemetry, FlightPlan? Plan, AvionicsReport? Report = null, Traffic? Traffic = null);

sealed class FlightState(Options options, TimeProvider clock)
{
    readonly Lock gate = new();
    Telemetry? latest;
    Traffic? traffic;
    long trafficArrived;
    long sequence, revision, arrived;
    FlightPlan? simulatorPlan;
    FlightPlan? mcduPlan;
    AvionicsReport? report;
    FlightPlan? fallback = options.Demo ? Demo.Route : null;
    FlightPlan? Plan
    {
        get
        {
            if (mcduPlan != null) return mcduPlan;
            if (simulatorPlan == null) return fallback;
            if (!simulatorPlan.EndpointsOnly) return simulatorPlan;
            return fallback != null && simulatorPlan.Origin == fallback.Origin &&
                simulatorPlan.Destination == fallback.Destination ? fallback : simulatorPlan;
        }
    }
    string state = "starting";
    string? planError, routeError;
    bool connected;
    A330Tracker tracker = new();

    public Snapshot Read()
    {
        lock (gate)
        {
            bool valid = latest != null && clock.GetElapsedTime(arrived) < TimeSpan.FromSeconds(3);
            var status = new Status(options.Demo ? "demo" : "msfs", connected, valid,
                latest != null && !valid ? "stale" : state, revision, mcduPlan == null ? routeError ?? planError :
                mcduPlan.Unresolved is { Length: > 0 } missing ? "航电未解析 " + string.Join("、",missing.Take(10)) : null);
            return new(status, valid ? latest : null, Plan,
                valid && latest?.Avionics != null && report != null &&
                clock.GetUtcNow() - report.ReceivedUtc < TimeSpan.FromSeconds(18) ? report : null,
                valid && traffic != null && clock.GetElapsedTime(trafficArrived) < TimeSpan.FromSeconds(3) ? traffic : null);
        }
    }

    public void PublishTraffic(TrafficTarget[] targets, AircraftIcon? ownIcon = null)
    {
        lock (gate)
        {
            if (latest == null) return;
            traffic = new(clock.GetUtcNow(), targets, ownIcon);
            trafficArrived = clock.GetTimestamp();
        }
    }

    public void Invalidate(string reason, bool isConnected = false)
    {
        lock (gate)
        {
            latest = null;
            traffic = null;
            report = null;
            SetMcduPlan(null);
            tracker = new();
            connected = isConnected;
            state = reason;
            if (!isConnected) routeError = null;
            if (!isConnected && simulatorPlan != null) SetPlan(null, true);
        }
    }

    public void PlanError(string? message) { lock (gate) planError = message; }
    public void RouteError(string? message) { lock (gate) routeError = message; }
    public void ReportAvionics(FlightPlans.PlnData? data)
    {
        lock (gate)
        {
            report = data?.Source == AvionicsRoute.Source
                ? new(clock.GetUtcNow(), data.Source, data.Origin, data.Destination, data.DepartureRunway,
                    data.ArrivalRunway, data.Cruise, data.Procedures, data.Legs, data.TrailingGap)
                : null;
        }
    }
    public void SetMcduPlan(FlightPlan? value)
    {
        lock (gate)
        {
            var prior = Plan;
            if (value != null && value != mcduPlan && value.ChangesFrom(mcduPlan) is { Length: > 0 } delta)
                value = value with { ProcedureChanges = delta };
            mcduPlan = value;
            OnPlanChanged(prior);
        }
    }
    public void SetPlan(FlightPlan? value, bool fromSim = false)
    {
        lock (gate)
        {
            var prior = Plan;
            if (fromSim)
            {
                if (value != null && value != simulatorPlan && value.ChangesFrom(simulatorPlan) is { Length: > 0 } delta)
                    value = value with { ProcedureChanges = delta };
                simulatorPlan = value;
            }
            else fallback = value;
            OnPlanChanged(prior);
        }
    }

    void OnPlanChanged(FlightPlan? prior)
    {
        if (prior == Plan) return;
        ++revision;
        tracker = new();
        if (latest != null) latest = latest with { Navigation = null };
    }

    public void Publish(Sample s)
    {
        if (!s.Position.Valid) return;
        lock (gate)
        {
            var now = clock.GetUtcNow();
            state = s.Paused ? "paused" : "running";
            connected = true;
            if (latest?.Aircraft != s.Aircraft || clock.GetElapsedTime(arrived).TotalSeconds >= 3)
                tracker = new();
            arrived = clock.GetTimestamp();
            Navigation? navigation;
            if (s.DemoLeg == null && IniA330.Supports(s.Aircraft))
            {
                if (s.Avionics == null) tracker = new();
                navigation = tracker.Update(Plan, s, now);
                if (s.Avionics != null)
                    s = s with { Avionics = s.Avionics with { CheckProcedures = tracker.CheckProcedures } };
            }
            else navigation = Plan?.Next(s, now);
            latest = new(++sequence, now, s.Position, s.Speed, s.Attitude, s.Environment, s.OnGround,
                         s.Paused, s.Aircraft, navigation, s.Avionics);
        }
    }
}
