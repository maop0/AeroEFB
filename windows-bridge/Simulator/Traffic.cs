using System.Runtime.InteropServices;
using static AeroEFB.Native;

namespace AeroEFB;

record TrafficTarget(uint Id, string Callsign, double Lat, double Lon, double AltitudeFt,
    double HeadingTrue, double GsKt, bool OnGround, AircraftIcon Icon) : Point(Lat, Lon);

record Traffic(DateTimeOffset Timestamp, TrafficTarget[] Targets, AircraftIcon? OwnIcon)
{
    public string Type => "traffic";
    public int Version => 1;
}

// SIMOBJECT_DATA_BYTYPE is a sequence of individual replies, including the user
// aircraft with its real object ID. Publish only complete, current scans.
sealed class TrafficScan
{
    const uint Definition = 7, Aircraft = 2;
    readonly Dictionary<uint, TrafficTarget> targets = [];
    readonly HashSet<uint> entries = [];
    public AircraftIcon? OwnIcon { get; private set; }
    uint request = 0x20000000, total;
    long started;
    bool pending;

    public static void Configure(nint sim)
    {
        Check(SimConnect_AddToDataDefinition(sim, Definition, "IS USER SIM", "bool"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "PLANE LATITUDE", "degrees"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "PLANE LONGITUDE", "degrees"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "PLANE ALTITUDE", "feet"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "PLANE HEADING DEGREES TRUE", "degrees"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "GROUND VELOCITY", "knots"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "SIM ON GROUND", "bool"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "ATC ID", null, 6)); // STRING32
        Check(SimConnect_AddToDataDefinition(sim, Definition, "NUMBER OF ENGINES", "number"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "WING SPAN", "meters"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "ENGINE TYPE", "enum"));
        Check(SimConnect_AddToDataDefinition(sim, Definition, "TITLE", null, 8)); // STRING128
    }

    public void Tick(nint sim, long now)
    {
        if (now - started < (pending ? 1500 : 500)) return;
        var id = Begin(now);
        if (SimConnect_RequestDataOnSimObjectType(sim, id, Definition, 100000, Aircraft) < 0)
            pending = false;
    }

    public void Reset()
    {
        pending = false;
        started = 0;
    }

    internal uint Begin(long now)
    {
        started = now;
        pending = true;
        entries.Clear();
        targets.Clear();
        OwnIcon = null;
        total = 0;
        return ++request;
    }

    public TrafficTarget[]? Receive(ReadOnlySpan<byte> data)
    {
        if (!pending || data.Length < 40 + 10 * 8 + 32 + 128) return null;
        var header = MemoryMarshal.Cast<byte, uint>(data[..40]);
        uint id = header[4], entry = header[7], count = header[8];
        if (header[3] != request || header[5] != Definition || header[9] != 12 ||
            count is 0 or > 8192 || entry == 0 || entry > count ||
            total != 0 && count != total || !entries.Add(entry)) return null;
        total = count;
        if (Decode(id, data[40..]) is { } target) targets[id] = target;
        if (entries.Count != total) return null;
        pending = false;
        return [..targets.Values];
    }

    TrafficTarget? Decode(uint id, ReadOnlySpan<byte> payload)
    {
        var v = MemoryMarshal.Cast<byte, double>(payload[..56]);
        foreach (double n in v) if (!double.IsFinite(n)) return null;
        var spec = MemoryMarshal.Cast<byte, double>(payload[88..112]);
        var icon = AircraftIcon.Identify(SimSession.Text(payload[112..240]), (int)spec[0], spec[1], spec[2] is 0 or 5);
        if (id == 0 || v[0] != 0) { OwnIcon = icon; return null; }
        string callsign = SimSession.Text(payload[56..88]);
        if (callsign.Length == 0 || callsign.Any(char.IsControl)) return null;
        var target = new TrafficTarget(id, callsign, v[1], v[2], v[3], (v[4] % 360 + 360) % 360, v[5], v[6] != 0, icon);
        return target.Valid ? target : null;
    }
}
