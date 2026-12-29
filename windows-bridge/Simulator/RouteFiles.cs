namespace AeroEFB;

// Compare the active flight file with the two explicit AeroEFB inputs. Never scan unrelated saved plans.
sealed class RouteFiles(string root)
{
    internal record Version(string Active, DateTime ActiveTime, string Selected, DateTime SelectedTime);
    readonly DateTime connectedAt = DateTime.UtcNow;
    readonly string export = Path.Combine(root, "AeroEFB.PLN");
    readonly string[] live = ["MSFS2024", "MSFS2020"];
    public static string DefaultRoot => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "Microsoft Flight Simulator 2024");

    public Version Current(string path)
    {
        if (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\") ||
            !path.EndsWith(".pln", StringComparison.OrdinalIgnoreCase) || !File.Exists(path)) path = "";
        var activeTime = path == "" ? connectedAt : File.GetLastWriteTimeUtc(path);
        var selected = new Version(path, activeTime, path, activeTime);
        foreach (string directory in live)
        {
            string file = Path.Combine(root,"WASM",directory,"aeroefb-route","work","AeroEFB.PLN");
            DateTime modified = File.GetLastWriteTimeUtc(file);
            if (modified >= selected.SelectedTime) selected = selected with { Selected = file, SelectedTime = modified };
        }
        var saved = File.GetLastWriteTimeUtc(export);
        if (path != "" && saved > selected.SelectedTime)
            selected = selected with { Selected = export, SelectedTime = saved };
        return selected;
    }

    public FlightPlans.PlnData? Read(Version file)
    {
        if (file.Selected == "") return null;
        if (file.Selected == file.Active) return FlightPlans.ReadPln(file.Active);
        if (file.Selected == export)
        {
            var active = FlightPlans.ReadPln(file.Active);
            var copy = FlightPlans.ReadPln(export);
            return copy.Origin == active.Origin && copy.Destination == active.Destination
                ? copy with { Source = "MSFS EFB · PLN" } : active;
        }
        if (new FileInfo(file.Selected).Length == 10 && File.ReadAllText(file.Selected) == "<Cleared/>") return null;
        return FlightPlans.ReadPln(file.Selected) with { Source = "MSFS EFB · LIVE" };
    }
}
