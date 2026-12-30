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
        bool straight = sweepRatio < .1;
        bool raked = sweepRatio >= .38 && engines == 2;
        // Right side, nose up. Clients mirror this continuous contour around x=0.
        List<int> points = [];
        void Point(double x, double y)
        {
            points.Add((int)Math.Round(x * 10));
            points.Add((int)Math.Round(y * 10));
        }
        double w = width / 2, h = length / 2, r = body / 2;
        double nose = Math.Max(2.4 * r, length * .085);
        Point(0, -h);
        Point(.44 * r, -h + .12 * nose);
        Point(.74 * r, -h + .36 * nose);
        Point(.93 * r, -h + .67 * nose);
        Point(r, -h + nose);

        double root = -length * .155;
        Point(r, root);
        double LeadingEdge(double x)
        {
            double fraction = (x - r) / (w - r);
            // Sweep increases toward the raked tips of the newer widebodies.
            double profile = raked ? fraction * (.78 + .22 * fraction) : fraction;
            return root + sweep * profile;
        }

        void Pod(double x)
        {
            double y = LeadingEdge(x);
            double halfWidth = body * (engines == 4 ? .23 : .28);
            double front = y - halfWidth * 2.7;
            Point(x - halfWidth, LeadingEdge(x - halfWidth));
            Point(x - halfWidth, front + halfWidth * .42);
            Point(x - halfWidth * .63, front);
            Point(x + halfWidth * .63, front);
            Point(x + halfWidth, front + halfWidth * .42);
            Point(x + halfWidth, LeadingEdge(x + halfWidth));
        }

        Point(w * .23, LeadingEdge(w * .23) - (straight ? 0 : length * .019));
        if (!rear && engines >= 2) Pod(w * .40);
        if (engines == 4) Pod(w * .69);
        Point(w * .84, LeadingEdge(w * .84));
        Point(w, LeadingEdge(w) - (raked ? length * .026 : 0));
        Point(w, LeadingEdge(w) + length * (straight ? .06 : .013));

        double trailing = root + length * (straight ? .17 : .235);
        Point(w * .72, straight ? trailing - length * .021 : root + sweep * .76 + length * .044);
        Point(w * .42, trailing + (straight ? 0 : length * .065));
        Point(w * .22, trailing);
        Point(r, trailing);
        if (rear)
        {
            Point(r, h * .35);
            Point(r + body * .38, h * .32);
            Point(r + body * .50, h * .42);
            Point(r + body * .42, h * .58);
            Point(r * .90, h * .65);
        }
        // A narrow tail cone and swept stabilisers leave the heading clear at map scale.
        Point(r * (engines == 3 ? 1.05 : .79), h * (rear ? .73 : .62));
        double tail = w * (rear ? .30 : .35);
        Point(tail * .69, h * .76);
        Point(tail, h * .91);
        Point(tail * .98, h * .95);
        Point(tail * .49, h * .90);
        Point(r * .42, h * .89);
        Point(r * .22, h * .975);
        Point(0, h);
        return new(model, engines, [..points], spanM, lengthM, estimated);
    }
}
