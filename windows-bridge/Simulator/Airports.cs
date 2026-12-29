using System.Threading.Channels;
using static AeroEFB.Native;

namespace AeroEFB;

record Airport(string Icao, string Name, string Source, Point Center, List<Frequency> Frequencies, List<Feature> Features)
{
    public string Type => "FeatureCollection";
}
record Frequency(string Name, double Mhz);
record Feature(object Geometry, object Properties)
{
    public string Type => "Feature";
    public static Feature Line(string kind, string name, Point a, Point b, float width) =>
        new(new { type = "LineString", coordinates = new[] { new[] { a.Lon, a.Lat }, new[] { b.Lon, b.Lat } } },
            new { kind, name, width });
    public static Feature Stand(string name, Point p) =>
        new(new { type = "Point", coordinates = new[] { p.Lon, p.Lat } }, new { kind = "stand", name });
}

sealed class Airports(Options options)
{
    const uint Definition = 50, Reference = 51;
    record Query(string Icao, uint Definition, TaskCompletionSource<Airport?> Reply);
    readonly Channel<Query> requests = Channel.CreateBounded<Query>(8);
    // Only the SimConnect poll loop accesses pending requests and the native handle.
    readonly Dictionary<uint, (Query Query, LayoutBuilder Layout, long Start)> pending = [];
    uint sequence = 100;
    bool enabled, referenceEnabled;

    public async Task<Airport?> Get(string icao, CancellationToken token, bool centerOnly = false)
    {
        if (options.Demo) return Example(icao);
        var query = new Query(icao, centerOnly ? Reference : Definition, new(TaskCreationOptions.RunContinuationsAsynchronously));
        if (!requests.Writer.TryWrite(query)) return null;
        try { return await query.Reply.Task.WaitAsync(TimeSpan.FromSeconds(10), token); }
        catch (TimeoutException) { return null; }
        finally { query.Reply.TrySetCanceled(); }
    }

    public void Configure(nint sim)
    {
        string[] fields =
        [
            "OPEN AIRPORT", "LATITUDE", "LONGITUDE", "NAME64",
            "OPEN RUNWAY", "LATITUDE", "LONGITUDE", "HEADING", "LENGTH", "WIDTH",
            "PRIMARY_NUMBER", "PRIMARY_DESIGNATOR", "SECONDARY_NUMBER", "SECONDARY_DESIGNATOR", "CLOSE RUNWAY",
            "OPEN FREQUENCY", "FREQUENCY", "NAME", "CLOSE FREQUENCY",
            "OPEN TAXI_POINT", "BIAS_X", "BIAS_Z", "CLOSE TAXI_POINT",
            "OPEN TAXI_PARKING", "BIAS_X", "BIAS_Z", "NUMBER", "NAME", "SUFFIX", "CLOSE TAXI_PARKING",
            "OPEN TAXI_NAME", "NAME", "CLOSE TAXI_NAME",
            "OPEN TAXI_PATH", "TYPE", "START", "END", "NAME_INDEX", "WIDTH", "CLOSE TAXI_PATH",
            "CLOSE AIRPORT"
        ];
        enabled = fields.All(field => SimConnect_AddToFacilityDefinition(sim, Definition, field) >= 0);
        // EFB plans may only contain airport codes. Avoid fetching thousands of taxiways for two points.
        string[] reference = ["OPEN AIRPORT", "LATITUDE", "LONGITUDE", "NAME64", "CLOSE AIRPORT"];
        referenceEnabled = reference.All(field => SimConnect_AddToFacilityDefinition(sim, Reference, field) >= 0);
        if (!enabled) Console.Error.WriteLine("SimConnect facility definition unavailable");
    }

    public void Poll(nint sim)
    {
        if (pending.Count > 0)
            foreach (var (id, entry) in pending)
                if (Environment.TickCount64 - entry.Start >= 10000)
                {
                    pending.Remove(id);
                    entry.Query.Reply.TrySetResult(null);
                }
        while (pending.Count < 2 && requests.Reader.TryRead(out var q))
        {
            if (q.Reply.Task.IsCompleted) continue;
            uint id = ++sequence;
            if ((q.Definition == Reference ? referenceEnabled : enabled) &&
                SimConnect_RequestFacilityData(sim, q.Definition, id, q.Icao, "") >= 0)
                pending[id] = (q, new(q.Icao), Environment.TickCount64);
            else q.Reply.TrySetResult(null);
        }
    }

    public void Receive(uint id, bool end, ReadOnlySpan<byte> data)
    {
        if (!pending.TryGetValue(id, out var entry)) return;
        if (!end) entry.Layout.Add(data);
        else
        {
            pending.Remove(id);
            entry.Query.Reply.TrySetResult(entry.Layout.Build());
        }
    }

    public void Disconnect()
    {
        foreach (var entry in pending.Values) entry.Query.Reply.TrySetResult(null);
        pending.Clear();
        while (requests.Reader.TryRead(out var q)) q.Reply.TrySetResult(null);
    }

    static Airport? Example(string icao)
    {
        if (icao is not ("VHHH" or "RJAA")) return null;
        var p = icao == "VHHH" ? Demo.Route.Waypoints[0] : Demo.Route.Waypoints[^1];
        int h = icao == "VHHH" ? 73 : 157;
        var a = p.Offset(h + 180, 1);
        var b = p.Offset(h, 1);
        var c = a.Offset(h + 90, .15);
        var d = b.Offset(h + 90, .15);
        return new(icao, "Synthetic layout", "DEMO", p, [],
            [Feature.Line("runway", "DEMO", a, b, 55), Feature.Line("taxi", "A", c, d, 23),
             Feature.Line("taxi", "B", a, c, 23), Feature.Line("taxi", "C", b, d, 23),
             Feature.Stand("D25", p.Offset(h + 90, .21))]);
    }
}

sealed class LayoutBuilder(string icao)
{
    Point? center;
    string name = "";
    readonly Dictionary<int, (float X, float Z)> nodes = [];
    readonly Dictionary<int, (float X, float Z)> stands = [];
    readonly Dictionary<int, string> standNames = [], taxiNames = [];
    readonly List<(int Kind, int Start, int End, int Name, float Width)> paths = [];
    readonly List<Frequency> frequencies = [];
    readonly List<Feature> features = [];

    static string Designator(int num, int suffix) => $"{num:00}" + (suffix switch
    {
        1 => "L", 2 => "R", 3 => "C", 4 => "W", 5 => "A", 6 => "B", _ => ""
    });

    public void Add(ReadOnlySpan<byte> data)
    {
        // Native SimConnect.h declares IsListItem as DWORD. Data starts after 10 DWORDs.
        const int start = 40;
        if (data.Length < start) return;
        int kind = BitConverter.ToInt32(data[24..]);
        int size = kind switch { 0 => 80, 1 => 44, 3 => 68, 14 => 8, 15 or 16 => 20, 17 => 32, _ => 0 };
        if (size == 0 || data.Length < start + size) return;
        int index = BitConverter.ToInt32(data[(start - 8)..]);
        var bytes = data.Slice(start, size);
        var ints = System.Runtime.InteropServices.MemoryMarshal.Cast<byte, int>(bytes);
        var floats = System.Runtime.InteropServices.MemoryMarshal.Cast<byte, float>(bytes);
        switch (kind)
        {
            case 0:
                center = new(BitConverter.ToDouble(bytes), BitConverter.ToDouble(bytes[8..]));
                name = SimSession.Text(bytes[16..]);
                break;
            case 1:
                var p = new Point(BitConverter.ToDouble(bytes), BitConverter.ToDouble(bytes[8..]));
                if (!p.Valid || !float.IsFinite(floats[4]) || !(floats[5] is > 0 and < 20000) ||
                    !float.IsFinite(floats[6])) break;
                string label = Designator(ints[7], ints[8]) + "/" + Designator(ints[9], ints[10]);
                double nm = floats[5] / 3704.0;
                features.Add(Feature.Line("runway", label, p.Offset(floats[4] + 180, nm), p.Offset(floats[4], nm), floats[6]));
                break;
            case 3: frequencies.Add(new(SimSession.Text(bytes[4..]), ints[0] / 1_000_000.0)); break;
            case 14 or 15 when float.IsFinite(floats[0]) && float.IsFinite(floats[1]):
                (kind == 14 ? nodes : stands)[index] = (floats[0], floats[1]);
                if (kind == 15)
                    standNames[index] = GateLetter(ints[3]) + ints[2] + GateLetter(ints[4]);
                break;
            case 16 when ints[0] is 1 or 3 or 4 && float.IsFinite(floats[4]):
                paths.Add((ints[0], ints[1], ints[2], ints[3], floats[4]));
                break;
            case 17: taxiNames[index] = SimSession.Text(bytes); break;
        }
    }

    static string GateLetter(int code) => code is >= 12 and <= 37 ? ((char)('A' + code - 12)).ToString() : "";

    public Airport? Build()
    {
        if (center is not { Valid: true }) return null;
        Point Convert((float X, float Z) v) => center.Offset(Math.Atan2(v.X, v.Z) * 180 / Math.PI,
            Math.Sqrt((double)v.X * v.X + (double)v.Z * v.Z) / 1852);
        foreach (var (i, stand) in stands) features.Add(Feature.Stand(standNames[i], Convert(stand)));
        foreach (var path in paths)
            if (nodes.TryGetValue(path.Start, out var a) &&
                (path.Kind == 3 ? stands : nodes).TryGetValue(path.End, out var b))
                features.Add(Feature.Line("taxi", taxiNames.GetValueOrDefault(path.Name, ""), Convert(a), Convert(b), path.Width));
        return new(icao, name, "MSFS", center, frequencies, features);
    }
}
