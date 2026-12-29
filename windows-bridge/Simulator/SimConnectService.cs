using System.Runtime.InteropServices;
using System.Text;
using static AeroEFB.Native;

namespace AeroEFB;

sealed class SimConnectService(Options options, FlightState state, Airports airports) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stop)
    {
        if (!Install(options.Dll))
        {
            state.Invalidate("sdkMissing");
            Console.Error.WriteLine("找不到 MSFS 2024 x64 SimConnect.dll。请使用 --dll 指定路径，或用 --demo 启动演示。");
            return;
        }
        string? lastError = null;
        while (!stop.IsCancellationRequested)
        {
            nint sim = 0;
            try
            {
                Check(SimConnect_Open(out sim, "AeroEFB", 0, 0, 0, 0));
                var session = new SimSession(sim, state, airports);
                session.Start();
                lastError = null;
                using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(16));
                while (await timer.WaitForNextTickAsync(stop)) session.Poll();
            }
            catch (Exception e) when (e is IOException or EntryPointNotFoundException or DllNotFoundException)
            {
                if (lastError != e.Message) Console.Error.WriteLine($"等待 MSFS 2024，3 秒后重试。{e.Message}");
                lastError = e.Message;
            }
            finally
            {
                if (sim != 0) SimConnect_Close(sim);
                airports.Disconnect();
                state.Invalidate("disconnected");
            }
            await Task.Delay(3000, stop);
        }
    }
}

sealed class SimSession(nint sim, FlightState state, Airports airports)
{
    // Native 2024 SDK 1.8.3 SimConnect.h omits the legacy PICK entry in the online enum.
    const int FacilityData = 28, FacilityEnd = 29;
    const uint Flight = 1, Identity = 2, PlanPath = 3, SimState = 4, Instruments = 5;
    const uint PauseEvent = 10, SimEvent = 11, PlanEvent = 12, ClearEvent = 13;
    const int ObjectHeader = 40;
    static readonly (string Name, string Units)[] Variables =
    [
        ("PLANE LATITUDE","degrees"), ("PLANE LONGITUDE","degrees"), ("PLANE ALTITUDE","feet"),
        ("INDICATED ALTITUDE","feet"), ("PLANE ALT ABOVE GROUND","feet"),
        ("AIRSPEED INDICATED","knots"), ("AIRSPEED TRUE","knots"), ("GROUND VELOCITY","knots"),
        ("AIRSPEED MACH","mach"), ("VERTICAL SPEED","feet per minute"),
        ("PLANE HEADING DEGREES TRUE","degrees"), ("PLANE HEADING DEGREES MAGNETIC","degrees"),
        ("GPS GROUND TRUE TRACK","degrees"), ("PLANE PITCH DEGREES","degrees"), ("PLANE BANK DEGREES","degrees"),
        ("AMBIENT WIND DIRECTION","degrees"), ("AMBIENT WIND VELOCITY","knots"), ("AMBIENT TEMPERATURE","celsius"),
        ("SIM ON GROUND","bool"), ("CAMERA STATE","enum")
    ];

    bool running, paused;
    int? cameraState;
    string? gpsNext;
    Avionics? avionics;
    const uint Guidance = 6;
    byte[]? guidanceData;
    long lastGuidance;
    readonly McduReader mcdu = new();
    long lastInstruments;
    bool requestedInstruments;
    Aircraft aircraft = new("MSFS 2024", "");
    long lastResponse = Environment.TickCount64, lastCheck, lastPublish;
    readonly RouteFacilities routes = new(sim);
    const uint McduRequest = 0x60000000;
    readonly RouteFacilities mcduFacilities = new(sim, McduRequest);
    FlightPlans.PlnData? pendingMcdu;
    string[]? mapped;
    readonly RouteFiles files = new(RouteFiles.DefaultRoot);
    RouteFiles.Version? lastFile;
    long lastPlanCheck;
    string activePath = "";
    bool retryPlan;
    record PendingPlan(FlightPlans.PlnData Data, Task<Airport?> Origin, Task<Airport?> Destination);
    PendingPlan? pendingPlan;
    string? lastPlanError;

    public void Start()
    {
        state.Invalidate("waiting");
        foreach (var (name, unit) in Variables) Check(SimConnect_AddToDataDefinition(sim, Flight, name, unit));
        // VISUAL_FRAME also lets us distinguish paused frames from a dead connection.
        Check(SimConnect_RequestDataOnSimObject(sim, Flight, Flight, 0, 2));
        Check(SimConnect_AddToDataDefinition(sim, Identity, "TITLE", null, 8));
        Check(SimConnect_AddToDataDefinition(sim, Identity, "ATC ID", null, 6));
        Check(SimConnect_AddToDataDefinition(sim, Identity, "GPS WP NEXT ID", null, 6));
        Check(SimConnect_RequestDataOnSimObject(sim, Identity, Identity, 0, 4));
        Check(SimConnect_SubscribeToSystemEvent(sim, PauseEvent, "Pause_EX1"));
        Check(SimConnect_SubscribeToSystemEvent(sim, SimEvent, "Sim"));
        Check(SimConnect_SubscribeToSystemEvent(sim, PlanEvent, "FlightPlanActivated"));
        Check(SimConnect_SubscribeToSystemEvent(sim, ClearEvent, "FlightPlanDeactivated"));
        airports.Configure(sim);
        routes.Configure();
    }

    // SimConnect owns the receive buffer. Consume it synchronously before the next dispatch.
    public unsafe void Poll()
    {
        for (int i = 0; i < 1024; ++i)
        {
            if (SimConnect_GetNextDispatch(sim, out var ptr, out var size) < 0 || ptr == 0 || size < 12 || size > 1_000_000) break;
            var data = new ReadOnlySpan<byte>((void*)ptr, (int)size);
            int id = BitConverter.ToInt32(data[8..]);
            if (id == 0) break;
            Dispatch(id, data);
        }
        long now = Environment.TickCount64;
        if (now - lastResponse > 15000) throw new IOException("SimConnect timed out");
        if (lastCheck == 0 || now - lastCheck > 5000)
        {
            lastCheck = now;
            Check(SimConnect_RequestSystemState(sim, SimState, "Sim"));
            Check(SimConnect_RequestSystemState(sim, PlanPath, "FlightPlan"));
        }
        airports.Poll(sim);
        if (now - lastPlanCheck >= 1000) LoadPlan(activePath);
        FinishPlan();
    }

    public static string Text(ReadOnlySpan<byte> value)
    {
        int end = value.IndexOf((byte)0);
        return Encoding.UTF8.GetString(end < 0 ? value : value[..end]).Trim();
    }

    public static Sample? Decode(ReadOnlySpan<byte> bytes, bool paused, Aircraft aircraft, string? next)
    {
        if (bytes.Length < Variables.Length * 8) return null;
        var v = MemoryMarshal.Cast<byte, double>(bytes)[..Variables.Length];
        foreach (var value in v) if (!double.IsFinite(value)) return null;
        return new(new(v[0], v[1], v[2], v[3], v[4]), new(v[5], v[6], v[7], v[8], v[9]),
            new(v[10], v[11], v[12], v[13], v[14]), new(v[15], v[16], v[17]), v[18] != 0, paused, aircraft, next);
    }

    internal void Dispatch(int id, ReadOnlySpan<byte> data)
    {
        if (data.Length < 12) return;
        var words = MemoryMarshal.Cast<byte, uint>(data);
        switch (id)
        {
            case 1 when data.Length >= 24:
                Console.Error.WriteLine($"SimConnect exception {words[3]}, send {words[4]}, index {words[5]}");
                break;
            case 2 when data.Length >= 300:
                state.Invalidate("waiting", true);
                Console.WriteLine($"SimConnect connected: {Text(data[12..268])} {words[67]}.{words[68]}.{words[69]}.{words[70]}");
                break;
            case 3: throw new IOException("MSFS quit");
            case 4 when data.Length >= 24:
                switch (words[4])
                {
                    case PauseEvent: paused = words[5] != 0; break;
                    case SimEvent: Running(words[5] != 0); break;
                    case ClearEvent: LoadPlan(""); break;
                }
                break;
            case 6 when data.Length > 24 && words[4] == PlanEvent:
                LoadPlan(Text(data[24..]));
                break;
            case 8 when data.Length >= ObjectHeader:
                lastResponse = Environment.TickCount64;
                var payload = data[ObjectHeader..];
                if (words[3] == Identity && payload.Length >= 192)
                {
                    var identity = new Aircraft(Text(payload[..128]), Text(payload[128..160]));
                    if (aircraft != identity)
                    {
                        avionics = null;
                        guidanceData = null;
                        mcdu.Reset();
                    }
                    aircraft = identity;
                    gpsNext = Text(payload[160..192]);
                    if (!requestedInstruments && IniA330.Supports(aircraft) && sim != 0)
                    {
                        requestedInstruments = true;
                        foreach (var name in IniA330.Variables)
                        {
                            bool local = name.StartsWith("INI_", StringComparison.Ordinal);
                            Check(SimConnect_AddToDataDefinition(sim, Instruments, local ? "L:" + name : name,
                                local ? "number" : "degrees"));
                        }
                        Check(SimConnect_RequestDataOnSimObject(sim, Instruments, Instruments, 0, 2, interval: 5));
                        foreach (var (name, unit) in ApproachGuidance.Variables)
                            Check(SimConnect_AddToDataDefinition(sim, Guidance, name, unit));
                        Check(SimConnect_RequestDataOnSimObject(sim, Guidance, Guidance, 0, 2, interval: 5));
                    }
                }
                if (running && words[3] == Guidance && words[5] == Guidance && words[9] == ApproachGuidance.Variables.Length)
                {
                    guidanceData = payload.ToArray();
                    lastGuidance = lastResponse;
                }
                if (running && words[3] == Instruments && words[5] == Instruments && words[9] == IniA330.Variables.Length)
                {
                    avionics = IniA330.Decode(aircraft, payload);
                    lastInstruments = lastResponse;
                }
                if (running && words[3] == Flight && words[5] == Flight && words[9] == Variables.Length &&
                    (lastPublish == 0 || lastResponse - lastPublish >= 85) &&
                    Decode(payload, paused, aircraft, gpsNext) is { } frame)
                {
                    lastPublish = lastResponse;
                    // Sim can be 1 even on the 2024 welcome screen and in the world map.
                    int camera = (int)BitConverter.ToDouble(payload[((Variables.Length - 1) * 8)..]);
                    if (cameraState != camera)
                    {
                        cameraState = camera;
                        Console.WriteLine($"SimConnect CAMERA STATE {camera}");
                    }
                    if (camera is 0 or 10 or 11 or 12 or 13 or 19 or 30 or 31 or 32 or 33 or 35)
                    {
                        mcdu.Reset();
                        UpdateMcdu(null);
                        state.Invalidate("menu", true);
                    }
                    else if (frame.Position.IndicatedFt < -10000 || !frame.Position.Valid)
                    {
                        UpdateMcdu(null);
                        state.Invalidate("waiting", true);
                    }
                    else
                    {
                        var instruments = lastResponse - lastInstruments < 3000 ? avionics : null;
                        if (instruments != null)
                            instruments = instruments with {
                                Guidance = lastResponse - lastGuidance < 2000
                                    ? ApproachGuidance.Decode(guidanceData, instruments.IlsMhz) : null,
                                McduFixes = mcdu.Read()
                            };
                        UpdateMcdu(mcdu.Map ? instruments?.McduFixes : null);
                        state.Publish(frame with { Avionics = instruments });
                    }
                }
                break;
            case 15 when data.Length >= 24:
                lastResponse = Environment.TickCount64;
                if (words[3] == SimState) Running(words[4] != 0);
                if (words[3] == PlanPath) LoadPlan(Text(data[24..]));
                break;
            case FacilityData or FacilityEnd when data.Length >= 16:
                if (words[3] >= McduRequest) mcduFacilities.Receive(words[3], id == FacilityEnd, data);
                else if (words[3] >= RouteFacilities.FirstRequest) routes.Receive(words[3], id == FacilityEnd, data);
                else airports.Receive(words[3], id == FacilityEnd, data);
                break;
        }
    }

    // Use the same facility definitions but a separate request range and lookup cache.
    void UpdateMcdu(string[]? ids)
    {
        if (!(mapped ?? []).SequenceEqual(ids ?? []))
        {
            mapped = ids;
            state.SetMcduPlan(null);
            mcduFacilities.Reset();
            pendingMcdu = ids == null ? null : McduReader.Route(ids);
            if (pendingMcdu != null) mcduFacilities.Begin(pendingMcdu);
        }
        if (pendingMcdu is not { } data || !mcduFacilities.Ready()) return;
        pendingMcdu = null;
        try
        {
            var plan = mcduFacilities.Build(data,null,null);
            if (plan.Waypoints.Length >= 3 && plan.Waypoints[0].Ident == data.Origin &&
                plan.Waypoints[^1].Ident == data.Destination) state.SetMcduPlan(plan);
        }
        catch (InvalidDataException) { /* Fewer than two resolved facilities. Keep the transcription. */ }
    }

    void Running(bool value)
    {
        running = value;
        if (!running)
        {
            avionics = null;
            guidanceData = null;
            mcdu.Reset();
            UpdateMcdu(null);
            state.Invalidate("menu", true);
        }
    }

    void LoadPlan(string path)
    {
        activePath = path;
        lastPlanCheck = Environment.TickCount64;
        try
        {
            var file = files.Current(path);
            if (file == lastFile && !retryPlan) return;
            retryPlan = false;
            if (file.Active != lastFile?.Active)
            {
                mcdu.Reset();
                UpdateMcdu(null);
                state.SetPlan(null, true);
            }
            var data = files.Read(file);
            if (file.ActiveTime != lastFile?.ActiveTime && state.Read().Plan is { } old &&
                (old.Origin != data?.Origin || old.Destination != data?.Destination))
            {
                mcdu.Reset();
                UpdateMcdu(null);
                state.SetPlan(null,true);
            }
            if (data == null)
            {
                lastFile = file;
                pendingPlan = null;
                routes.Reset();
                lastPlanError = null;
                state.RouteError(null);
                state.SetPlan(null, true);
                return;
            }
            routes.Begin(data);
            Task<Airport?> Lookup(string code, bool needed) =>
                needed && code.Length == 4 && code.All(char.IsAsciiLetterOrDigit)
                ? airports.Get(code.ToUpperInvariant(), CancellationToken.None, centerOnly: true)
                : Task.FromResult<Airport?>(null);
            pendingPlan = new(data, Lookup(data.Origin, data.NeedsOrigin), Lookup(data.Destination, data.NeedsDestination));
            lastFile = file;
            FinishPlan();
        }
        catch (Exception ex) when (ex is IOException or System.Xml.XmlException or InvalidDataException or UnauthorizedAccessException or ArgumentException)
        {
            PlanFailed(ex.Message);
        }
    }

    // Commit on the poll loop only. Replacing or clearing a plan drops all earlier lookups.
    bool FinishPlan()
    {
        if (pendingPlan is not { } pending || !routes.Ready() ||
            !pending.Origin.IsCompleted || !pending.Destination.IsCompleted) return false;
        pendingPlan = null;
        try
        {
            var origin = pending.Origin.GetAwaiter().GetResult()?.Center;
            var destination = pending.Destination.GetAwaiter().GetResult()?.Center;
            if (pending.Data.NeedsOrigin && origin == null || pending.Data.NeedsDestination && destination == null)
                throw new InvalidDataException("Airport coordinates unavailable");
            var plan = routes.Build(pending.Data, origin, destination);
            Console.WriteLine($"{plan.Source}  {plan.Origin} → {plan.Destination}  {plan.Waypoints.Length} fixes  unresolved: {string.Join(", ",plan.Unresolved ?? [])}");
            state.SetPlan(plan, true);
            state.RouteError(plan.Unresolved is { Length: > 0 } missing ? "未解析 " + string.Join("、",missing.Take(10)) : null);
            lastPlanError = null;
        }
        catch (InvalidDataException ex) { PlanFailed(ex.Message); }
        return true;
    }

    void PlanFailed(string message)
    {
        retryPlan = true;
        state.RouteError("航路更新失败，正在重试");
        pendingPlan = null;
        if (message != lastPlanError) Console.Error.WriteLine($"MSFS PLN: {message}");
        lastPlanError = message;
    }
}
