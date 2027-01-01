using AeroEFB;

Console.OutputEncoding = System.Text.Encoding.UTF8;
Options options;
try { options = Options.Parse(args); }
catch (ArgumentException error) { Console.Error.WriteLine(error.Message); return 2; }

using var pairing = options.Lan is { } address ? Pairing.Load(address,
    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AeroEFB")) : null;
if (pairing != null && !Console.IsInputRedirected)
{
    var gate = new SemaphoreSlim(1);
    pairing.Approve = async (peer, token) =>
    {
        if (!gate.Wait(0)) return false;
        try
        {
            while (Console.KeyAvailable) Console.ReadKey(true);
            Console.WriteLine($"允许 {peer} 连接？30 秒内按 Y 同意，其他键拒绝。");
            while (!token.IsCancellationRequested)
            {
                if (Console.KeyAvailable) return Console.ReadKey(true).Key == ConsoleKey.Y;
                await Task.Delay(100);
            }
            return false;
        }
        finally { gate.Release(); }
    };
}
var app = BridgeHost.Build(options, pairing);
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
