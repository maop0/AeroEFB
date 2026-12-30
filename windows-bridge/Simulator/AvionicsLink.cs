using System.Text.Json;
using static AeroEFB.Native;

namespace AeroEFB;

// Runs on the SimConnect poll loop. The plug-in maps this client token to an SDK request ID.
// All plan replies are independent of the EFB PLN watcher and have their own facility requests.
sealed class AvionicsLink(nint sim, FlightState state, Airports airports)
{
    public const uint FirstFacility = 0x60000000;
    readonly RouteFacilities facilities = new(sim, FirstFacility);
    readonly CommBusMessage bus = new();
    record Pending(FlightPlans.PlnData Data, Task<Airport?> Start, Task<Airport?> End);
    Pending? pending;
    FlightPlan? active;
    FlightPlans.PlnData? reported;
    string? token, fingerprint;
    string phase = "waiting";
    long deadline, nextRequest, expires;
    bool enabled;
    public string Status { get; private set; } = "waiting";

    public void Subscribe()
    {
        try
        {
            enabled = SimConnect_SubscribeToCommBusEvent(sim, CommBusMessage.EventId, "AeroEFB.Route.Reply.v1") >= 0;
        }
        catch (EntryPointNotFoundException) { enabled = false; }
    }

    public void Reset()
    {
        token = null;
        nextRequest = 0;
        Clear("waiting");
    }

    void Clear(string status)
    {
        if (reported != null)
        {
            reported = null;
            state.ReportAvionics(null);
        }
        if (pending != null || active != null)
        {
            facilities.Reset();
            pending = null;
            active = null;
            state.SetMcduPlan(null);
        }
        fingerprint = null;
        Status = status;
    }

    static bool Matches(Avionics a, string origin, string destination) =>
        (a.DepartureIcao == null || a.DepartureIcao == origin) &&
        (a.ArrivalIcao == null || a.ArrivalIcao == destination);

    public void Facility(uint id, bool end, ReadOnlySpan<byte> bytes) => facilities.Receive(id,end,bytes);

    bool Send(byte[] bytes)
    {
        try { return SimConnect_CallCommBusEvent(sim, "AeroEFB.Route.Request.v1", 1, (uint)bytes.Length, bytes) >= 0; }
        catch (EntryPointNotFoundException) { enabled = false; return false; }
    }

    public void Tick(Avionics? a, bool paused, long now, Func<byte[],bool>? transport = null)
    {
        if (a == null) { Reset(); return; }
        if (!enabled && transport == null) { Clear("unsupported"); return; }
        if (reported != null && !Matches(a,reported.Origin,reported.Destination)) Reset();
        if (reported != null && now >= expires) Clear("expired");
        if (a.TemporaryPlan)
        {
            token = null;
            nextRequest = 0;
            if (pending != null) Clear("temporary");
            Status = "temporary";
            return;
        }
        // No queued JS events while paused. Demand a new response after a long pause.
        if (paused) return;
        if (pending is { } work && facilities.Ready() && work.Start.IsCompleted && work.End.IsCompleted)
        {
            try
            {
                var start = work.Start.GetAwaiter().GetResult()?.Center;
                var end = work.End.GetAwaiter().GetResult()?.Center;
                if (start == null || work.Data.NeedsDestination && end == null)
                    throw new InvalidDataException("Airport unavailable");
                active = facilities.Build(work.Data,start,end) with {
                    ReportedLegs = work.Data.Legs.Select(l => l.Ident).ToArray()
                };
                pending = null;
                state.SetMcduPlan(active);
                Status = active.EndpointsOnly || active.Unresolved is {Length:>0} ? "partial" : "received";
                Console.WriteLine($"MSFS AVIONICS {active.Origin} → {(active.Destination.Length == 0 ? "—" : active.Destination)}, {active.ReportedLegs.Length} reported enroute legs, {Status}");
            }
            catch (InvalidDataException)
            {
                // Missing scenery coordinates must not discard the aircraft's own answer.
                pending = null;
                active = null;
                state.SetMcduPlan(null);
                Status = "unresolved";
            }
        }
        if (token != null && now >= deadline)
        {
            token = null;
            nextRequest = now + 15000;
            Clear(phase switch { "requested" => "noReply", "connected" => "notReady", _ => "noPlugin" });
            Console.WriteLine($"MSFS AVIONICS {Status}");
        }
        if (pending != null || token != null || now < nextRequest) return;
        phase = "waiting";
        if (active == null && Status == "temporary") Status = phase;
        token = Guid.NewGuid().ToString("N");
        deadline = now + 6000;
        nextRequest = now + 7000;
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new {token, sent = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()});
        // CommBus uses a null-terminated JSON string.
        if (!(transport ?? Send)([..bytes,0]))
        {
            token = null;
            Clear("unsupported");
        }
    }

    public void Receive(ReadOnlySpan<byte> data, Avionics? a, long now)
    {
        if (a == null || a.TemporaryPlan || token == null || now >= deadline || bus.Append(data) is not { } bytes) return;
        try
        {
            using var doc = JsonDocument.Parse(bytes, new JsonDocumentOptions {MaxDepth=12});
            var reply = doc.RootElement;
            if (!reply.TryGetProperty("token",out var id) || id.GetString() != token) return;
            var status = reply.GetProperty("state").GetString();
            if (status is "connected" or "requested")
            {
                phase = status;
                if (active == null) Status = status;
                return;
            }
            token = null;
            if (status != "reply")
            {
                Clear(status == "unsupported" ? "unsupported" : "invalid");
                return;
            }
            var route = reply.GetProperty("route");
            string key = route.GetRawText();
            if (active != null && key == fingerprint && Matches(a,active.Origin,active.Destination))
            {
                expires = now + 18000;
                state.ReportAvionics(reported);
                Status = active.EndpointsOnly || active.Unresolved is {Length:>0} ? "partial" : "received";
                return;
            }
            var plan = AvionicsRoute.Decode(route);
            if (plan == null) { Clear("empty"); return; }
            if (!Matches(a,plan.Origin,plan.Destination)) { Clear("mismatch"); return; }
            fingerprint = key;
            reported = plan;
            state.ReportAvionics(plan);
            Status = "resolving";
            expires = now + 18000;
            facilities.Begin(plan);
            pending = new(plan,airports.Get(plan.Origin,CancellationToken.None,true),
                plan.NeedsDestination ? airports.Get(plan.Destination,CancellationToken.None,true) : Task.FromResult<Airport?>(null));
        }
        catch (Exception e) when (e is InvalidDataException or InvalidOperationException or JsonException or
            KeyNotFoundException or FormatException or OverflowException)
        {
            if (token == null) Clear("invalid");
        }
    }
}
