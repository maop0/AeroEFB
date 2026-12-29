using System.Runtime.InteropServices;

namespace AeroEFB;

record Avionics(int From, int To, double? PlanDistanceNm, string Selector, bool Managed, bool Dashed,
    double? SelectedDegrees, int RollMode, int RollActive, int RollArmed, double? IlsMhz, bool AutoTune,
    double LocalizerDots, double GlideslopeDots, int ApproachType, double? DepartureCourse, double? ArrivalCourse,
    int InterceptDirectRaw, double DirectCourseRaw, double ActiveCourseRaw, int McduPage,
    int PreviousPage, int RnavFirst, int RnavLast, int RestrictionIndex, double RestrictionDistanceNm,
    double RestrictionAltitudeFt)
{
    public string Source => "iniBuilds A330";
    public bool HasFullPlan => false;
    public string RouteState { get; init; } = "waiting";
    public string? DepartureIcao { get; init; }
    public string? ArrivalIcao { get; init; }
    public string? AlternateIcao { get; init; }
    public bool TemporaryPlan { get; init; }
    public bool HoldActive { get; init; }
    public int TopOfDescentIndex { get; init; }
    public int DecelerationIndex { get; init; }
    public ApproachGuidance? Guidance { get; init; }
    public bool CheckProcedures { get; init; }
}

// These L: variables are aircraft-specific. The FMGS leg numbers include internal legs
// that have no counterpart in the EFB route. Never use them as PLN array indices.
static class IniA330
{
    internal static readonly string[] Variables =
    [
        "INI_WPT_FROM", "INI_WPT_TO", "INI_CABIN_FPLAN_DISTANCE", "INI_TRACK_FPA_STATE",
        "INI_FCU_HDG_DOT", "INI_FCU_HDG_DASHED", "AUTOPILOT HEADING LOCK DIR",
        "INI_ROLL_MODE", "INI_ROLL_MODE_ACTIVE", "INI_ROLL_MODE_ARM", "INI_ILS_FREQUENCY",
        "INI_ILS_AUTOTUNE_ACTIVE", "INI_LOCALIZER_DOTS", "INI_GLIDESLOPE_ERROR_DOTS", "INI_APPROACH_TYPE",
        "INI_DEP_RUNWAY_HDG", "INI_ARR_RUNWAY_HDG", "INI_FMC_LEGS_INTDIR_ACT",
        "INI_DIR_TO_COURSE", "INI_DIR_TO_ACT_CRS", "INI_FMC_PAGE1",
        "INI_FMC_PAGE1_PREV", "INI_RNAV_IDX_FIRST", "INI_RNAV_IDX_LAST", "INI_REST_WPT_ALT_IDX",
        "INI_REST_WPT_ALT_DIST", "INI_REST_WPT_ALT",
        "INI_DEP_ICAO_EFB", "INI_DEP_ICAO2_EFB", "INI_ARR_ICAO_EFB", "INI_ARR_ICAO2_EFB",
        "INI_ALTN_ICAO_EFB", "INI_ALTN_ICAO2_EFB", "FMGS_TMPY_ACTIVE", "FMGS_HOLD_ACTIVE",
        "FMGS_VNAV_TD_IDX", "FMGS_VNAV_DECEL_IDX"
    ];

    public static bool Supports(Aircraft aircraft) =>
        aircraft.Title.StartsWith("A330-", StringComparison.OrdinalIgnoreCase);

    // Each A330 LVar packs two ASCII character codes as decimal pairs, e.g. 8672 = VH.
    internal static string? AirportCode(double high, double low)
    {
        if (high is < 4848 or > 9090 || low is < 4848 or > 9090 ||
            high != Math.Truncate(high) || low != Math.Truncate(low)) return null;
        string code = new([(char)((int)high/100), (char)((int)high%100), (char)((int)low/100), (char)((int)low%100)]);
        return code.All(c => char.IsAsciiLetterUpper(c) || char.IsAsciiDigit(c)) && char.IsAsciiLetterUpper(code[0])
            ? code : null;
    }

    public static Avionics? Decode(Aircraft aircraft, ReadOnlySpan<byte> payload)
    {
        if (!Supports(aircraft) || payload.Length != Variables.Length * sizeof(double)) return null;
        var v = MemoryMarshal.Cast<byte,double>(payload);
        foreach (double value in v) if (!double.IsFinite(value) || Math.Abs(value) > 1e6) return null;
        if (v[1] <= 0 && v[2] <= 0 && v[4] != 1 && v[10] is not (>= 10800 and < 11200)) return null;
        static double? Course(double n) => n is > 0 and <= 360 ? n : null;
        return new((int)v[0], (int)v[1], v[2] > 0 ? v[2] : null, v[3] == 1 ? "TRK" : "HDG",
            v[4] == 1, v[5] == 1, v[5] == 0 && v[6] is >= 0 and <= 360 ? v[6] : null,
            (int)v[7], (int)v[8], (int)v[9], v[10] is >= 10800 and < 11200 ? v[10] / 100 : null,
            v[11] == 1, v[12], v[13], (int)v[14], Course(v[15]), Course(v[16]),
            (int)v[17], v[18], v[19], (int)v[20], (int)v[21], (int)v[22], (int)v[23],
            (int)v[24], v[25], v[26]) {
                DepartureIcao = AirportCode(v[27],v[28]), ArrivalIcao = AirportCode(v[29],v[30]),
                AlternateIcao = AirportCode(v[31],v[32]), TemporaryPlan = v[33] == 1, HoldActive = v[34] == 1,
                TopOfDescentIndex = (int)v[35], DecelerationIndex = (int)v[36]
            };
    }

    // Observed A330 convention for a runway-to-runway plan with an ILS final.
    // Re-index from the far end after DIR shortens the FMGS route. Require a
    // second independent match against the aircraft's next restriction distance.
    public static (int Index, string Method)? Estimate(FlightPlan plan, Sample s, Avionics a, bool confirmedDirect = false)
    {
        var fixes = plan.Waypoints;
        if (!a.Managed || a.TemporaryPlan || a.HoldActive ||
            !(plan.Source.StartsWith("MSFS EFB", StringComparison.Ordinal) || plan.Source == AvionicsRoute.Source) ||
            fixes.Length < 7 || plan.Unresolved is { Length: > 0 } || plan.Sid == null ||
            plan.Approach?.StartsWith("ILS ", StringComparison.Ordinal) != true ||
            fixes[1].Ident != "RW" + plan.DepartureRunway || fixes[^2].Ident != "RW" + plan.ArrivalRunway ||
            fixes[^3].Segment != plan.Approach || a.RnavFirst <= 0 || a.RnavLast != a.RnavFirst + 1 ||
            a.RestrictionIndex <= 0 || a.RestrictionDistanceNm <= 0 || a.To < 3) return null;

        int skipped = fixes.Length - 3 - a.RnavLast;
        int target = a.To - 2 + skipped;
        int constraint = a.RestrictionIndex + skipped;
        if (skipped < 0 || target < 1 || target >= constraint || constraint >= fixes.Length - 2) return null;
        bool direct = skipped > 0 && a.From == 0 && a.To == 3;
        if (direct && !confirmedDirect && (a.PreviousPage != 9 || a.McduPage == 9)) return null;
        double nm = s.Position.Distance(fixes[target]);
        for (int i = target + 1; i <= constraint; ++i)
        {
            if (fixes[i].BreakBefore) return null;
            nm += fixes[i-1].Distance(fixes[i]);
        }
        if (Math.Abs(nm - a.RestrictionDistanceNm) > (s.OnGround ? .05 : .5)) return null;
        return (target, direct ? "DIR EST" : "FMGS EST");
    }
}
