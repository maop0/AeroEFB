using System.Runtime.InteropServices;

namespace AeroEFB;

// Keep the standard AP channel separate from proprietary FMGS variables. A tuned
// frequency, centred needles or a lit APPR button alone are not capture evidence.
record ApproachGuidance(string Localizer, string Glideslope)
{
    public string Source => "SimConnect AP";
    internal static readonly (string Name, string Unit)[] Variables =
    [
        ("NAV ACTIVE FREQUENCY:1","MHz"), ("NAV SIGNAL:1","number"),
        ("NAV HAS LOCALIZER:1","bool"), ("NAV HAS GLIDE SLOPE:1","bool"),
        ("AUTOPILOT APPROACH IS LOCALIZER","bool"), ("AUTOPILOT APPROACH ARM","bool"),
        ("AUTOPILOT APPROACH CAPTURED","bool"), ("AUTOPILOT GLIDESLOPE ARM","bool"),
        ("AUTOPILOT GLIDESLOPE ACTIVE","bool")
    ];

    public static ApproachGuidance? Decode(ReadOnlySpan<byte> bytes, double? tuned)
    {
        if (bytes.Length != Variables.Length * sizeof(double) || tuned == null) return null;
        var v = MemoryMarshal.Cast<byte,double>(bytes);
        foreach (double n in v) if (!double.IsFinite(n)) return null;
        if (Math.Abs(v[0] - tuned.Value) > .005 || v[4] == 0) return null;
        bool signal = v[1] > 0 && v[2] != 0;
        static string Mode(bool captured, bool armed, bool valid) =>
            captured ? valid ? "captured" : "unknown" : armed ? "armed" : "unknown";
        return new(Mode(v[6] != 0, v[5] != 0, signal),
                   Mode(v[8] != 0, v[7] != 0, signal && v[3] != 0));
    }
}
