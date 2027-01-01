using System.Runtime.InteropServices;

namespace AeroEFB;

// MSFS 2024 native x64 ABI. Only load an explicitly selected or installed SDK binary.
static class Native
{
    const string Library = "SimConnect.dll";
    static string? loadedPath;
    public static bool Install(string? explicitPath)
    {
        if (!OperatingSystem.IsWindows() || RuntimeInformation.ProcessArchitecture != Architecture.X64) return false;
        var sdk = Environment.GetEnvironmentVariable("MSFS2024_SDK") ?? @"C:\MSFS 2024 SDK";
        var candidates = explicitPath == null
            ? new[] { Path.Combine(AppContext.BaseDirectory, Library), Path.Combine(sdk, "SimConnect SDK", "lib", Library) }
            : [explicitPath];
        var path = candidates.FirstOrDefault(File.Exists);
        if (loadedPath != null) return string.Equals(path, loadedPath, StringComparison.OrdinalIgnoreCase);
        if (path == null || !NativeLibrary.TryLoad(Path.GetFullPath(path), out var handle)) return false;
        loadedPath = path;
        NativeLibrary.SetDllImportResolver(typeof(Native).Assembly, (name, _, _) => name == Library ? handle : 0);
        return true;
    }

    [DllImport(Library)] public static extern int SimConnect_Open(out nint sim, string name, nint hwnd, uint msg, nint evt, uint config);
    [DllImport(Library)] public static extern int SimConnect_Close(nint sim);
    [DllImport(Library)] public static extern int SimConnect_GetNextDispatch(nint sim, out nint data, out uint size);
    [DllImport(Library)] public static extern int SimConnect_AddToDataDefinition(nint sim, uint definition, string name, string? unit,
        uint type = 4, float epsilon = 0, uint id = uint.MaxValue);
    [DllImport(Library)] public static extern int SimConnect_RequestDataOnSimObject(nint sim, uint request, uint definition,
        uint obj, uint period, uint flags = 0, uint origin = 0, uint interval = 0, uint limit = 0);
    [DllImport(Library)] public static extern int SimConnect_RequestDataOnSimObjectType(nint sim, uint request,
        uint definition, uint radiusMeters, uint type);
    [DllImport(Library)] public static extern int SimConnect_SubscribeToSystemEvent(nint sim, uint id, string name);
    [DllImport(Library)] public static extern int SimConnect_RequestSystemState(nint sim, uint request, string name);
    [DllImport(Library)] public static extern int SimConnect_SubscribeToCommBusEvent(nint sim, uint eventId, string eventName);
    [DllImport(Library)] public static extern int SimConnect_CallCommBusEvent(nint sim, string eventName,
        uint broadcastTo, uint size, byte[] data);
    [DllImport(Library)] public static extern int SimConnect_AddToFacilityDefinition(nint sim, uint definition, string name);
    [DllImport(Library)] public static extern int SimConnect_RequestFacilityData(nint sim, uint definition, uint request,
        string icao, string region);
    [DllImport(Library)] public static extern int SimConnect_RequestFacilityData_EX1(nint sim, uint definition, uint request,
        string icao, string region, byte type);

    public static void Check(int hr)
    {
        if (hr < 0) throw new IOException($"SimConnect HRESULT 0x{hr:X8}");
    }
}
