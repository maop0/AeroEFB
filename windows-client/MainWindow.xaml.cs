using System.ComponentModel;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Windows;
using Microsoft.AspNetCore.Builder;
using Microsoft.Web.WebView2.Core;

namespace AeroEFB;

public partial class MainWindow : Window
{
    static readonly string Folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AeroEFB");
    WebApplication? bridge;
    Pairing? pairing;
    Options? active;
    bool busy;
    bool closing;
    bool stopped;

    [STAThread]
    public static void Main() => new Application().Run(new MainWindow());

    public MainWindow()
    {
        InitializeComponent();
        Panel.NavigationCompleted += (_, e) =>
        {
            if (closing || active == null || e.WebErrorStatus == CoreWebView2WebErrorStatus.OperationCanceled) return;
            if (e.IsSuccess && e.HttpStatusCode == 200) return;
            ShowError("仪表加载失败，请点击「应用并连接」重试。");
        };
    }

    void ShowError(string message)
    {
        Panel.Visibility = Visibility.Hidden;
        Message.Text = message;
    }

    async Task PreparePanel()
    {
        if (Panel.CoreWebView2 != null) return;
        var environment = await CoreWebView2Environment.CreateAsync(userDataFolder: Path.Combine(Folder, "WebView2"));
        if (!closing) await Panel.EnsureCoreWebView2Async(environment);
    }

    async Task<IPAddress[]> StartBridge(Options options)
    {
        var addresses = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up)
            .SelectMany(n => n.GetIPProperties().UnicastAddresses)
            .Where(a => a.DuplicateAddressDetectionState == DuplicateAddressDetectionState.Preferred)
            .Select(a => a.Address).Where(Options.Private).Distinct().ToArray();
        if (addresses.Length > 0) pairing = Pairing.Load(addresses[0], Folder);
        bridge = BridgeHost.Build(options, pairing, addresses);
        await bridge.StartAsync();
        return addresses;
    }

    async void StartPanel(object? sender, EventArgs e)
    {
        if (busy || closing) return;
        if (!ushort.TryParse(Port.Text, out var port) || port == 0)
        {
            MessageBox.Show(this, "请输入 1 到 65535 之间的端口号。", Title);
            return;
        }
        var options = new Options(Mode.SelectedIndex == 1, port);
        busy = true;
        Controls.IsEnabled = false;
        // A hidden WebView2 can finish navigation without painting its first frame.
        Panel.Visibility = Visibility.Visible;
        Message.Text = "正在启动 AeroEFB…";
        try
        {
            await StopBridge();
            if (closing) return;
            var server = Task.Run(() => StartBridge(options));
            await Task.WhenAll(server, PreparePanel());
            if (closing) return;
            var addresses = await server;
            active = options;
            Panel.CoreWebView2!.Navigate($"http://127.0.0.1:{port}/");
            var stopping = bridge!.Lifetime.ApplicationStopping;
            // Let the local panel load while Windows registers LAN services.
            await Task.Run(() =>
            {
                foreach (var address in addresses)
                    Bonjour.Advertise(options with { Lan = address }, stopping);
            });
        }
        catch (Exception error)
        {
            ShowError(error switch
            {
                WebView2RuntimeNotFoundException => "请安装 Microsoft Edge WebView2 运行时后重新启动。",
                IOException when error.InnerException is Microsoft.AspNetCore.Connections.AddressInUseException =>
                    $"端口 {port} 已占用，请更换端口后点击「应用并连接」。",
                _ => $"启动失败，请检查设置后重试。\n{error.Message}"
            });
            await StopBridge();
        }
        finally
        {
            busy = false;
            Controls.IsEnabled = true;
            if (closing) Close();
        }
    }

    async Task StopBridge()
    {
        active = null;
        if (bridge != null)
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(2));
            await bridge.StopAsync(timeout.Token);
            await bridge.DisposeAsync();
            bridge = null;
        }
        pairing?.Dispose();
        pairing = null;
    }

    async void OnClosing(object? sender, CancelEventArgs e)
    {
        if (stopped) return;
        e.Cancel = true;
        closing = true;
        if (busy) return;
        busy = true;
        Hide();
        Panel.Dispose();
        await Task.Yield();
        await StopBridge();
        stopped = true;
        Close();
    }
}
