using System.Diagnostics;

namespace AeroEFB;

// Synthetic fixes and layouts, deliberately isolated from simulator sessions.
sealed class Demo(FlightState state) : BackgroundService
{
    public static readonly FlightPlan Route = new("DEMO", "VHHH", "RJAA",
        [new("VHHH", 22.308, 113.9185), new("D01", 22.96, 116.45), new("D02", 24.2, 120.9),
         new("D03", 27.25, 126.12), new("D04", 30.73, 132.17), new("D05", 34.52, 138.45),
         new("RJAA", 35.765, 140.386)], "35000");

    public static Sample At(double seconds)
    {
        double f = seconds % 360 / 360;
        var points = Route.Waypoints;
        int leg = (int)(f * (points.Length - 1)) + 1;
        var a = points[leg - 1];
        var b = points[leg];
        var p = a.Offset(a.Bearing(b), a.Distance(b) * (f * (points.Length - 1) - leg + 1));
        double heading = p.Bearing(b);
        double climb = Math.Clamp(Math.Min(f, 1 - f) * 6, 0, 1);
        double alt = 35000 * climb;
        var ground = alt < 25;
        var vertical = ground || climb >= 1 ? 0 : f < 0.5 ? 1800 : -1550;
        return new(new(p.Lat, p.Lon, alt + 20, alt + 20, alt),
            new(143 + climb * 125, 150 + climb * 323, 152 + climb * 346, .22 + climb * .60, vertical),
            new((heading + 358) % 360, (heading + 1) % 360, heading, vertical > 0 ? 7 : 2.1, 0),
            new(245, 8 + climb * 24, 21 - climb * 72), ground, false,
            new("A330-300", "CPA123"), DemoLeg: leg);
    }

    protected override async Task ExecuteAsync(CancellationToken stop)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(100));
        var elapsed = Stopwatch.StartNew();
        do { state.Publish(At(elapsed.Elapsed.TotalSeconds)); }
        while (await timer.WaitForNextTickAsync(stop));
    }
}
