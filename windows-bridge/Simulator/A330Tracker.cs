namespace AeroEFB;

// One instance per aircraft and route revision. Never derive a leg from the stock GPS on this aircraft.
sealed class A330Tracker
{
    (double? Departure, double? Arrival, int Type)? baseline;
    DateTimeOffset? changed;
    (int From, int To, int Last, int Restriction)? direct;
    Point? previous;
    int current = -1;
    public bool CheckProcedures { get; private set; }

    public Navigation? Update(FlightPlan? plan, Sample sample, DateTimeOffset now)
    {
        if (sample.Avionics is not { } a) return null;
        var signature = (a.DepartureCourse, a.ArrivalCourse, a.ApproachType);
        if (baseline == null && signature != (null, null, 0)) baseline = signature;
        static bool SameCourse(double? x, double? y) => x == y ||
            (x.HasValue && y.HasValue && Math.Abs(Math.IEEERemainder(x.Value - y.Value, 360)) < .5);
        if (baseline is { } b && b.Type == a.ApproachType && SameCourse(b.Departure,a.DepartureCourse)
            && SameCourse(b.Arrival,a.ArrivalCourse)) changed = null;
        else if (baseline != null && !sample.Paused) changed ??= now;
        CheckProcedures = changed.HasValue && now - changed.Value >= TimeSpan.FromSeconds(2);
        if (plan == null || plan.EndpointsOnly || changed != null || a.TemporaryPlan || a.HoldActive ||
            (a.DepartureIcao != null && a.DepartureIcao != plan.Origin) ||
            (a.ArrivalIcao != null && a.ArrivalIcao != plan.Destination) ||
            !a.Managed || plan.Unresolved is { Length: > 0 })
        {
            previous = null;
            current = -1;
            direct = null;
            return null;
        }

        var key = (a.From, a.To, a.RnavLast, a.RestrictionIndex);
        if (direct != key) direct = null;
        var pos = sample.Position;
        if (previous != null && previous.Distance(pos) > 2)
        {
            current = -1;
            direct = null;
            previous = null;
        }
        if (IniA330.Estimate(plan, sample, a, direct != null) is { } match &&
            (current < 0 || match.Index >= current || sample.OnGround))
        {
            if (match.Method == "DIR EST") direct = key;
            current = match.Index;
            previous = pos;
            return plan.Target(current, match.Method, sample, now);
        }

        // A disagreeing distance or an unconfirmed shortcut must not become a geometric guess.
        if (sample.OnGround || sample.Speed.GsKt < 40 ||
            !plan.Source.StartsWith("MSFS ", StringComparison.Ordinal) ||
            direct != null || (a.From == 0 && a.To == 3 &&
                a.RnavLast > 0 && a.RnavLast < plan.Waypoints.Length - 3))
            return null;
        var fixes = plan.Waypoints;
        if (sample.Paused) return plan.Target(current, "TRACK EST", sample, now);
        if (current < 0)
        {
            // Acquire only on one unambiguous inbound segment, clear of both endpoints.
            for (int i = 1; i < fixes.Length; i++)
            {
                var start = fixes[i-1];
                var end = fixes[i];
                if (end.BreakBefore || !Aligned(sample, start.Bearing(end))) continue;
                double range = start.Distance(pos);
                double angle = (start.Bearing(pos) - start.Bearing(end)) * Math.PI / 180;
                double along = range * Math.Cos(angle);
                if (along < .3 || along > start.Distance(end) - .3 || Math.Abs(range * Math.Sin(angle)) > .75) continue;
                if (current > 0) { current = -1; return null; }
                current = i;
            }
        }
        else if (previous != null)
        {
            var target = fixes[current];
            double nm = pos.Distance(target);
            double prior = previous.Distance(target);
            if (current+1 < fixes.Length && prior < 1.5 && nm > prior &&
                !fixes[current+1].BreakBefore && Aligned(sample, pos.Bearing(fixes[current+1])) &&
                pos.Distance(fixes[current+1]) < previous.Distance(fixes[current+1]))
                current++;
            else if ((nm > 1.5 || nm > prior) && !Aligned(sample, pos.Bearing(target)))
            {
                previous = pos;
                return null;
            }
        }
        previous = pos;
        return plan.Target(current, "TRACK EST", sample, now);
    }

    static bool Aligned(Sample s, double bearing) =>
        Math.Abs(Math.IEEERemainder(s.Attitude.TrackTrue - bearing, 360)) < 25;
}
