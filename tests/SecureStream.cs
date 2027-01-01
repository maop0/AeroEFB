using AeroEFB;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.Logging;
using System.Net;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text.Json;

static class SecureStream
{
    public static async Task Verify(Pairing pairing)
    {
        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.SetMinimumLevel(LogLevel.Error);
        builder.WebHost.ConfigureKestrel(k => k.Listen(IPAddress.Loopback, 0,
            endpoint => endpoint.UseHttps(pairing.Certificate)));
        var state = new FlightState(new(Demo: true), TimeProvider.System);
        state.Publish(Demo.At(2));
        await using var app = builder.Build();
        // Simulate the peer address without listening on any real network interface.
        app.Use(async (ctx, next) =>
        {
            ctx.Connection.RemoteIpAddress = IPAddress.Parse("192.168.0.22");
            await next();
        });
        Access.Protect(app, pairing);
        app.UseWebSockets();
        app.Run(ctx => StreamApi.Send(ctx, state));
        await app.StartAsync();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var uri = new Uri(app.Urls.Single().Replace("https:", "wss:") + "/api/v1/stream");

        async Task Connect(string code)
        {
            using var socket = new ClientWebSocket();
            socket.Options.RemoteCertificateValidationCallback = (_, cert, _, _) =>
                cert?.GetCertHashString(HashAlgorithmName.SHA256)[..16] == code[..16];
            socket.Options.SetRequestHeader("Authorization", "Bearer " + code[16..]);
            socket.Options.CollectHttpResponseDetails = true;
            try { await socket.ConnectAsync(uri, timeout.Token); }
            catch (WebSocketException) when (socket.HttpStatusCode == HttpStatusCode.Unauthorized && code != pairing.Code)
            {
                return;
            }
            if (code != pairing.Code) throw new Exception("Bad token accepted");
            byte[] buffer = new byte[4096];
            var received = await socket.ReceiveAsync(buffer.AsMemory(), timeout.Token);
            using var doc = JsonDocument.Parse(buffer.AsMemory(0, received.Count));
            if (doc.RootElement.GetProperty("type").GetString() != "status") throw new Exception("Missing greeting");
            await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "", timeout.Token);
        }
        using var http = new HttpClient(new HttpClientHandler
        {
            ServerCertificateCustomValidationCallback = (_, cert, _, _) =>
                cert?.Thumbprint == pairing.Certificate.Thumbprint
        });
        http.DefaultRequestHeaders.Add("X-AeroEFB", "connect");
        var endpoint = app.Urls.Single() + "/api/v1/connect";
        pairing.Approve = (_, _) => Task.FromResult(false);
        using var denied = await http.PostAsync(endpoint, null, timeout.Token);
        if (denied.StatusCode != HttpStatusCode.Forbidden) throw new Exception("Expected refusal");
        pairing.Approve = (peer, _) => Task.FromResult(peer.Equals(IPAddress.Parse("192.168.0.22")));
        using var approved = await http.PostAsync(endpoint, null, timeout.Token);
        if (await approved.Content.ReadAsStringAsync() != pairing.Code) throw new Exception("Approval failed");
        pairing.Approve = null;
        await Connect(pairing.Code[..16] + "INVALID");
        await Connect(pairing.Code);
        await app.StopAsync(timeout.Token);
        Console.WriteLine("WSS certificate pin, token rejection and authenticated stream passed");
    }
}
