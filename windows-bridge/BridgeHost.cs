using System.Net;

namespace AeroEFB;

static class BridgeHost
{
    public static WebApplication Build(Options options, Pairing? pairing, IPAddress[] addresses)
    {
        var builder = WebApplication.CreateBuilder(new WebApplicationOptions { ContentRootPath = AppContext.BaseDirectory });
        builder.Logging.SetMinimumLevel(LogLevel.Warning);
        builder.WebHost.ConfigureKestrel(k =>
        {
            k.AddServerHeader = false;
            k.Listen(IPAddress.Loopback, options.Port);
            foreach (var address in addresses)
            {
                k.Listen(address, options.Port, listen =>
                {
                    listen.Protocols = Microsoft.AspNetCore.Server.Kestrel.Core.HttpProtocols.Http1;
                    listen.UseHttps(pairing!.Certificate);
                });
            }
        });
        builder.Services.AddSingleton(options);
        builder.Services.AddSingleton(TimeProvider.System);
        builder.Services.AddSingleton<FlightState>();
        builder.Services.AddSingleton<Airports>();
        if (options.Demo) builder.Services.AddHostedService<Demo>();
        else builder.Services.AddHostedService<SimConnectService>();
        builder.Services.AddHostedService<DispatchService>();
        var app = builder.Build();
        Access.Protect(app, pairing);
        app.UseWebSockets(new WebSocketOptions { KeepAliveInterval = TimeSpan.FromSeconds(10) });
        app.UseDefaultFiles();
        app.UseStaticFiles();
        var api = app.MapGroup("/api/v1");
        api.MapGet("/status", (FlightState s) => s.Read().Status);
        api.MapGet("/telemetry", (FlightState s) => s.Read().Telemetry is { } t ? Results.Ok(t) : Results.StatusCode(503));
        api.MapGet("/traffic", (FlightState s) => s.Read() switch
        {
            { Telemetry: null } => Results.StatusCode(503),
            { Traffic: { } traffic } => Results.Ok(traffic),
            _ => Results.NoContent()
        });
        api.MapGet("/avionics", (FlightState s) => s.Read().Telemetry switch
        {
            null => Results.StatusCode(503),
            { Avionics: { } a } => Results.Ok(a),
            _ => Results.NoContent()
        });
        api.MapGet("/aircraft", (FlightState s) => s.Read().Telemetry is { } t ? Results.Ok(t.Aircraft) : Results.StatusCode(503));
        api.MapGet("/flightplan", (FlightState s) => s.Read().Plan is { } p ? Results.Ok(p) : Results.NoContent());
        api.MapGet("/avionics/route", (FlightState s) => s.Read() switch
        {
            { Telemetry: null } => Results.StatusCode(503),
            { Report: { } report } => Results.Ok(report),
            _ => Results.NoContent()
        });
        api.MapGet("/stream", StreamApi.Send);
        async Task<IResult> AirportData(string icao, Airports airports, FlightState state, CancellationToken token)
        {
            if (icao.Length != 4 || !icao.All(char.IsAsciiLetterOrDigit)) return Results.BadRequest();
            if (!state.Read().Status.Connected) return Results.StatusCode(503);
            var result = await airports.Get(icao.ToUpperInvariant(), token);
            return result == null ? Results.NotFound() : Results.Ok(result);
        }
        api.MapGet("/airports/{icao}/layout", AirportData);
        api.MapGet("/airports/{icao}", AirportData);
        return app;
    }
}
