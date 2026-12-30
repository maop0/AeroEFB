using System.Text.RegularExpressions;

namespace AeroEFB;

// Nominal span, overall length and external fuselage width in metres.
// Outline stays in display units for compatibility with older clients.
sealed record AircraftIcon(string Model, int Engines, int[] Outline, double SpanM, double LengthM, bool Estimated)
{
    static readonly Regex TypeCode = new(
        @"(?<![A-Z0-9])(?:B3XM|(?:AIRBUS|BOEING|CESSNA|BCS|CRJ|DHC|BEECH|MD|DC|AT|DH|PC|[ABEC])[ -]?\d{1,4}[A-Z]?(?:-\d{1,4}[A-Z]{0,2})?)(?![A-Z0-9])",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

    public static AircraftIcon Identify(string title, int engines, double span, bool prop)
    {
        string code = TypeCode.Match(title).Value.ToUpperInvariant()
            .Replace("AIRBUS", "A").Replace("BOEING", "B").Replace("CESSNA", "C").Replace(" ", "")
            .Replace("A-", "A").Replace("B-", "B").Replace("MD-", "MD").Replace("DC-", "DC")
            .Replace("CRJ-", "CRJ");
        // Prefer the variant over a family default. MSFS model geometry can be
        // approximate and some passive 737s even report four engines.
        AircraftIcon Jet(double spanM, double lengthM, double diameter, int count = 2,
                         double sweep = .34, bool rear = false) =>
            Draw(code, spanM, lengthM, diameter, count, sweep, rear, false);
        return code switch
        {
            "A380" or "A388" or "A380-800" => Jet(79.75, 72.72, 7.14, 4),
            "B748" or "B747-8" or "B747-8F" or "B747-8I" => Jet(68.4, 76.3, 6.5, 4, .43),
            "B744" or "B74F" or "B747-400" or "B747-400F" => Jet(64.44, 70.67, 6.5, 4, .43),
            "B747" or "B741" or "B742" or "B743" => Jet(59.64, 70.67, 6.5, 4, .43),
            "A346" or "A340-600" => Jet(63.45, 75.36, 5.64, 4),
            "A345" or "A340-500" => Jet(63.45, 67.93, 5.64, 4),
            "A342" or "A340-200" => Jet(60.3, 59.39, 5.64, 4),
            "A340" or "A343" or "A340-300" => Jet(60.3, 63.69, 5.64, 4),
            "A35K" or "A350-1000" => Jet(64.75, 73.79, 5.96, sweep: .38),
            "A350" or "A359" or "A350-900" => Jet(64.75, 66.8, 5.96, sweep: .38),
            "A332" or "A330-200" or "A330-200F" => Jet(60.3, 58.82, 5.64),
            "A338" or "A330-800" => Jet(64, 58.82, 5.64),
            "A339" or "A330-900" => Jet(64, 63.66, 5.64),
            "A330" or "A333" or "A330-300" => Jet(60.3, 63.66, 5.64),
            "B77W" or "B777-300ER" => Jet(64.8, 73.86, 6.2, sweep: .39),
            "B773" or "B777-300" => Jet(60.93, 73.86, 6.2, sweep: .39),
            "B77L" or "B77F" or "B777-200LR" => Jet(64.8, 63.73, 6.2, sweep: .39),
            "B777" or "B772" or "B777-200" or "B777-200ER" => Jet(60.93, 63.73, 6.2, sweep: .39),
            "B788" or "B787-8" or "B787-08" => Jet(60.12, 56.72, 5.77, sweep: .4),
            "B78X" or "B787-10" => Jet(60.12, 68.28, 5.77, sweep: .4),
            "B787" or "B789" or "B787-9" or "B787-09" => Jet(60.12, 62.81, 5.77, sweep: .4),
            "B762" or "B767-200" => Jet(47.57, 48.51, 5.03),
            "B764" or "B767-400ER" => Jet(51.92, 61.37, 5.03),
            "B767" or "B763" or "B767-300" or "B767-300ER" => Jet(47.57, 54.94, 5.03),
            "A300" or "A300-600" => Jet(44.84, 54.08, 5.64),
            "A310" or "A310-300" => Jet(43.9, 46.66, 5.64),
            "B757" or "B752" or "B757-200" => Jet(38.05, 47.32, 3.76),
            "B753" or "B757-300" => Jet(38.05, 54.47, 3.76),
            "A318" => Jet(34.1, 31.44, 3.95),
            "A319" or "A319-100" or "A19N" => Jet(35.8, 33.84, 3.95),
            "A320" or "A320-200" or "A20N" => Jet(35.8, 37.57, 3.95),
            "A321" or "A321-200" or "A21N" => Jet(35.8, 44.51, 3.95),
            "B736" or "B737-600" => Jet(34.32, 31.24, 3.76),
            "B737-700" or "B37M" => Jet(35.8, 33.63, 3.76),
            "B739" or "B737-900" or "B737-900ER" or "B39M" => Jet(35.8, 42.11, 3.76),
            "B3XM" or "B737-10" => Jet(35.9, 43.8, 3.76),
            "B737" or "B737-800" or "B738" or "B38M" or "B737-8" => Jet(35.8, 39.47, 3.76),
            "E170" => Jet(26, 29.9, 3.01),
            "E175" or "E75L" or "E75S" => Jet(26, 31.68, 3.01),
            "E190" => Jet(28.72, 36.24, 3.01),
            "E195" => Jet(28.72, 38.65, 3.01),
            "A220-100" or "BCS1" => Jet(35.1, 35, 3.7),
            "A220" or "A220-300" or "BCS3" => Jet(35.1, 38.7, 3.7),
            "B727" or "B722" or "B727-200" => Jet(32.92, 46.69, 3.76, 3, rear: true),
            "DC10" => Jet(50.41, 55.5, 6.02, 3),
            "MD11" => Jet(51.66, 61.21, 6.02, 3),
            "AT42" => Jet(24.57, 22.67, 2.86, sweep: .04),
            "AT72" or "AT76" => Jet(27.05, 27.17, 2.86, sweep: .04),
            "DH8D" or "DHC8-400" => Jet(28.42, 32.84, 2.69, sweep: .04),
            "C172" => Jet(11, 8.28, 1.1, 1, .04),
            _ => Fallback(code, engines, span, prop)
        };
    }

    static AircraftIcon Fallback(string code, int engines, double span, bool prop)
    {
        double width = span is >= 2 and <= 120 ? span : prop ? 12 : 35;
        int count = engines is >= 0 and <= 4 ? engines : 2;
        string model = code.Length > 0 ? code : prop ? "PROP" : "JET";
        bool rear = code.StartsWith("CRJ") || code.StartsWith("MD") || code is "C25A" or "C25B" or "C700";
        return Draw(model, width, width * (prop ? .84 : rear ? 1.25 : 1.05), width * .1,
                    count, prop ? .04 : .34, rear, true);
    }

    static AircraftIcon Draw(string model, double spanM, double lengthM, double diameter, int engines,
                             double sweepRatio, bool rear, bool estimated)
    {
        double extent = Math.Max(spanM, lengthM);
        double unit = Math.Clamp(10 + extent * .45, 18, 46) / extent;
        double width = spanM * unit, length = lengthM * unit;
        double body = diameter * unit, sweep = width * sweepRatio;
        // Right side, nose up. Clients mirror this continuous contour around x=0.
        List<int> points = [];
        void Point(double x, double y)
        {
            points.Add((int)Math.Round(x * 10));
            points.Add((int)Math.Round(y * 10));
        }
        double w = width / 2, h = length / 2, r = body / 2;
        Point(0,-h); Point(.5*r,-h+.25*r); Point(.82*r,-h+.7*r);
        Point(.96*r,-h+1.25*r); Point(r,-h+2.2*r);
        double root = -length * .155;
        Point(r, root);
        void Pod(double x)
        {
            double y = root + sweep * (x-r)/(w-r);
            double radius = body * (engines == 4 ? .25 : .3);
            Point(x-radius*.65, y-radius*.5);
            Point(x-radius, y-radius*2.6);
            Point(x-radius*.82, y-radius*3);
            Point(x+radius*.82, y-radius*3);
            Point(x+radius, y-radius*2.6);
            Point(x+radius*.65, y+radius*.5);
        }
        if (!rear && engines >= 2) Pod(w*.42);
        if (engines == 4) Pod(w*.72);
        Point(w-.5, root+sweep); Point(w,root+sweep-.5); Point(w,root+sweep+1.6);
        double trailing = sweepRatio < .1 ? root + 2.8 : length*.065;
        Point(w*.4, trailing); Point(r,trailing);
        if (rear)
        {
            Point(r,h*.4); Point(r+body*.65,h*.33); Point(r+body*.65,h*.68); Point(r,h*.7);
        }
        if (engines == 3) { Point(r*1.18,h*.7); Point(r*1.18,h*.82); }
        else Point(r*.78,h*.69);
        Point(w*.38,h*.89); Point(w*.38,h*.99);
        Point(r*.48,h*.9); Point(0,h);
        return new(model, engines, [..points], spanM, lengthM, estimated);
    }
}
