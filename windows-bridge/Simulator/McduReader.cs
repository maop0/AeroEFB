namespace AeroEFB;

// The optional map path resolves reviewed names against SimConnect facilities only.
sealed class McduReader(string? path = null)
{
    readonly string file = path ?? Path.Combine(Environment.GetFolderPath(
        Environment.SpecialFolder.LocalApplicationData), "AeroEFB", "mcdu.txt");
    DateTime after = DateTime.UtcNow;
    long nextCheck;
    string[]? fixes;
    public bool Map { get; private set; }

    public void Reset()
    {
        after = DateTime.UtcNow;
        Map = false;
        fixes = null;
        nextCheck = 0;
    }

    public string[]? Read()
    {
        long now = Environment.TickCount64;
        if (now < nextCheck) return fixes;
        nextCheck = now + 500;
        Map = false;
        fixes = null;
        try
        {
            var info = new FileInfo(file);
            var stamp = info.LastWriteTimeUtc;
            var age = DateTime.UtcNow - stamp;
            if (!info.Exists || stamp <= after || age.TotalMinutes is < 0 or > 10 || info.Length > 4096) return null;
            using var stream = info.OpenRead();
            if (stream.Length > 4096) return null;
            using var input = new StreamReader(stream);
            string[] ids = input.ReadToEnd().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
            if (ids is ["@MAP", ..]) { Map = true; ids = ids[1..]; }
            if (ids.Length is >= 1 and <= 256 &&
                ids.All(id => id == "?" || (id.Length is >= 2 and <= 9 &&
                    id.All(c => char.IsAsciiLetterUpper(c) || char.IsAsciiDigit(c)) && id.Any(char.IsAsciiLetter))))
                fixes = ids;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        return fixes;
    }

    internal static FlightPlans.PlnData? Route(string[] ids)
    {
        if (ids.Length < 3 || ids[0].Length != 4 || ids[^1].Length != 4) return null;
        var legs = ids.Select((id,i) => new FlightPlans.Leg(id,
            i == 0 || i == ids.Length-1 ? 'A' : id.Length == 5 ? 'W' : '?', "", null)).ToArray();
        return new(ids[0],ids[^1],[],null,false,null,null) {
            Legs = legs, Source = "MCDU · OCR",
            Procedures = new(null,null,null,null,null,null,null,null)
        };
    }
}
