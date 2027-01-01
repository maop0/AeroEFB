using System.Net.WebSockets;
using System.Text.Json;

namespace AeroEFB;

static class StreamApi
{
    public static async Task Send(HttpContext context, FlightState state)
    {
        if (!context.WebSockets.IsWebSocketRequest)
        {
            context.Response.StatusCode = StatusCodes.Status426UpgradeRequired;
            return;
        }
        using var socket = await context.WebSockets.AcceptWebSocketAsync();
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(
            context.RequestAborted, context.RequestServices.GetRequiredService<IHostApplicationLifetime>().ApplicationStopping);
        var reader = WatchClose(socket, lifetime);
        // Poll more frequently than the producer so timer jitter doesn't skip every other frame.
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(50));
        long lastPlan = -1, lastSequence = -1;
        Status? prior = null;
        Traffic? lastTraffic = null;
        int heartbeat = 0;
        async Task Write(object message)
        {
            var data = JsonSerializer.SerializeToUtf8Bytes(message, JsonSerializerOptions.Web);
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            deadline.CancelAfter(TimeSpan.FromSeconds(4));
            await socket.SendAsync(data.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
        }
        try
        {
            do
            {
                var current = state.Read();
                if (prior != current.Status || ++heartbeat >= 20)
                {
                    await Write(current.Status);
                    prior = current.Status;
                    heartbeat = 0;
                }
                if (lastPlan != current.Status.PlanRevision)
                {
                    lastPlan = current.Status.PlanRevision;
                    await Write(new { type = "flightplan", version = 1, revision = lastPlan, plan = current.Plan });
                }
                if (current.Telemetry is { } frame && frame.Sequence != lastSequence)
                {
                    await Write(frame);
                    lastSequence = frame.Sequence;
                }
                if (current.Traffic != lastTraffic)
                {
                    lastTraffic = current.Traffic;
                    if (lastTraffic != null) await Write(lastTraffic);
                    else await Write(new { type = "traffic", version = 1, targets = Array.Empty<TrafficTarget>() });
                }
            } while (await timer.WaitForNextTickAsync(lifetime.Token));
        }
        catch (Exception ex) when (ex is WebSocketException or OperationCanceledException) { }
        finally
        {
            lifetime.Cancel();
            await reader;
            if (socket.State == WebSocketState.CloseReceived)
            {
                try { await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, "", CancellationToken.None); }
                catch (WebSocketException) { }
            }
        }
    }

    static async Task WatchClose(WebSocket socket, CancellationTokenSource lifetime)
    {
        var buffer = new byte[256];
        try
        {
            while ((await socket.ReceiveAsync(buffer, lifetime.Token)).MessageType != WebSocketMessageType.Close) { }
        }
        catch (Exception ex) when (ex is WebSocketException or OperationCanceledException) { }
        finally { lifetime.Cancel(); }
    }
}
