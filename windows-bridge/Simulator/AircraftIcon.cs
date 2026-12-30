using System.Text.RegularExpressions;

namespace AeroEFB;

// Stylised plan views, in display points, not physical dimensions. Keep the
// engine pods wider than scale so they remain legible at airport zoom.
sealed record AircraftIcon(string Model, int Engines, int[] Outline)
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
        // Some MSFS passive models report incorrect engine counts (e.g. B737-800 = 4).
        return code.Split('-')[0] switch
        {
            "A380" or "A388" => Jet(code, 46, 42, 4, 16, 5.6),
            "B747" or "B741" or "B742" or "B743" or "B744" or "B748" or "B74F" => Jet(code, 41, 44, 4, 18, 5),
            "A340" or "A342" or "A343" or "A345" or "A346" => Jet(code, 39, code is "A346" or "A340-600" ? 46 : 40, 4, 15),
            "A350" or "A359" or "A35K" => Jet(code, 40, code is "A35K" or "A350-1000" ? 45 : 41, 2, 16, 4.8),
            "A330" or "A332" or "A333" or "A338" or "A339" => Jet(code, 37, code is "A332" or "A338" or "A330-200" ? 36 : 40, 2, 14),
            "B777" or "B772" or "B773" or "B77L" or "B77W" or "B77F" => Jet(code, 39, code is "B77W" or "B773" || code.Contains("-300") ? 44 : 39, 2, 16, 5),
            "B787" or "B788" or "B789" or "B78X" => Jet(code, 37, code is "B788" or "B787-8" or "B787-08" ? 35 : code is "B78X" or "B787-10" ? 42 : 39, 2, 17),
            "B767" or "B762" or "B763" or "B764" or "A300" or "A310" => Jet(code, 33, 36, 2, 12),
            "B757" or "B752" or "B753" => Jet(code, 28, 36, 2, 11, 3.5),
            "A318" or "A319" or "A19N" => Jet(code, 25, 24, 2, 8),
            "A320" or "A20N" => Jet(code, 25, 27, 2, 8),
            "A321" or "A21N" => Jet(code, 25, 31, 2, 8),
            "B737" or "B736" or "B737M" or "B738" or "B739" or "B38M" or "B39M" or "B37M" or "B3XM"
                => Jet(code, 24, code is "B737-700" or "B736" or "B37M" ? 24 : code is "B739" or "B737-900" or "B39M" ? 30 : 27, 2, 9, 3.5),
            "E170" or "E175" or "E75L" or "E75S" => Jet(code, 21, 22, 2, 7, 3.4),
            "E190" or "E195" or "A220" or "BCS1" or "BCS3" => Jet(code, 22, 25, 2, 7, 3.4),
            "B727" or "B722" => Jet(code, 25, 32, 3, 10, rear: true),
            "DC10" or "MD11" => Jet(code, 35, 39, 3, 13),
            _ when code.StartsWith("CRJ") || code.StartsWith("MD") || code is "C25A" or "C25B" or "C700"
                => Jet(code, 21, 26, 2, 7, 3.3, rear: true),
            "AT42" or "AT72" or "AT76" or "DH8D" or "DHC8" => Jet(code, 23, 22, 2, 1, 3.4),
            "C152" or "C172" or "C182" or "C208" => Jet(code, 18, 15, 1, 1, 3),
            _ => Fallback(code, engines, span, prop)
        };
    }

    static AircraftIcon Fallback(string code, int engines, double span, bool prop)
    {
        int width = double.IsFinite(span) && span > 0 ? (int)Math.Clamp(10 + span * .46, 17, 46) : 24;
        int count = engines is >= 0 and <= 4 ? engines : 2;
        string model = code.Length > 0 ? code : prop ? "PROP" : "JET";
        return Jet(model, width, prop ? width * .84 : width * 1.05, count, prop ? 1 : width * .34, width > 32 ? 4.6 : 3.5);
    }

    static AircraftIcon Jet(string model, double width, double length, int engines, double sweep,
        double body = 4, bool rear = false)
    {
        // Right side, nose up. Clients mirror this continuous contour around x=0.
        List<int> points = [];
        void Point(double x, double y)
        {
            points.Add((int)Math.Round(x * 10));
            points.Add((int)Math.Round(y * 10));
        }
        double w = width / 2, h = length / 2, r = body / 2;
        Point(0,-h); Point(.6*r,-h+.6); Point(.93*r,-h+2); Point(r,-h+3.8);
        double root = -length * .18;
        Point(r, root);
        void Pod(double x)
        {
            double y = root + sweep * (x-r)/(w-r);
            double radius = Math.Min(width * .055, engines == 4 ? 1.75 : 2.05);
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
        double trailing = sweep <= 1 ? root + 2.8 : length*.085;
        Point(w*.45, trailing); Point(r,trailing);
        if (rear)
        {
            Point(r,h*.4); Point(r+2.2,h*.33); Point(r+2.2,h*.68); Point(r,h*.7);
        }
        if (engines == 3) { Point(r*1.18,h*.7); Point(r*1.18,h*.82); }
        else Point(r*.78,h*.69);
        Point(w*.38,h*.89); Point(w*.38,h*.99);
        Point(r*.48,h*.9); Point(0,h);
        return new(model, engines, [..points]);
    }
}
