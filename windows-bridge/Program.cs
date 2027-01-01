using AeroEFB;

Console.OutputEncoding = System.Text.Encoding.UTF8;
Options options;
try { options = Options.Parse(args); }
catch (ArgumentException error) { Console.Error.WriteLine(error.Message); return 2; }

using var pairing = options.Lan is { } address ? Pairing.Load(address,
    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AeroEFB")) : null;
var app = BridgeHost.Build(options, pairing, options.Lan is null ? [] : [options.Lan]);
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
    Console.WriteLine($"iPad   {options.Lan}:{options.Port}");
    if (OperatingSystem.IsWindows()) Bonjour.Advertise(options, app.Lifetime.ApplicationStopping);
});
await app.RunAsync();
return 0;
