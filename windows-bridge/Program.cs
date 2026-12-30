using System.Net;
using AeroEFB;

Console.OutputEncoding = System.Text.Encoding.UTF8;
Options options;
try { options = Options.Parse(args); }
catch (ArgumentException error) { Console.Error.WriteLine(error.Message); return 2; }

using var pairing = options.Lan is { } address ? Pairing.Load(address,
    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AeroEFB")) : null;
var builder = WebApplication.CreateBuilder(new WebApplicationOptions { ContentRootPath = AppContext.BaseDirectory });
builder.Logging.SetMinimumLevel(LogLevel.Warning);
builder.WebHost.ConfigureKestrel(k =>
{
    k.AddServerHeader = false;
    k.Listen(IPAddress.Loopback, options.Port);
    if (options.Lan != null) k.Listen(options.Lan, options.Port, listen =>
    {
        listen.Protocols = Microsoft.AspNetCore.Server.Kestrel.Core.HttpProtocols.Http1;
        listen.UseHttps(pairing!.Certificate);
    });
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
app.Lifetime.ApplicationStarted.Register(() =>
{
    Console.WriteLine($"AeroEFB   {(options.Demo ? "DEMO × accelerated" : "MSFS 2024")}   仅供模拟飞行使用");
    var panel = $"http://127.0.0.1:{options.Port}/";
    Console.WriteLine($"本机仪表   {panel}");
    if (options.OpenPanel && OperatingSystem.IsWindows())
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(panel) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { Console.Error.WriteLine("请手动打开上方本机仪表网址。"); }
    }
    if (pairing == null) return;
    Console.WriteLine($"iPad   {options.Lan}:{options.Port}   配对码（请勿分享）  {pairing.Code}");
    if (OperatingSystem.IsWindows()) Bonjour.Advertise(options, app.Lifetime.ApplicationStopping);
});
await app.RunAsync();
return 0;
