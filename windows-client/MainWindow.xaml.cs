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
        Network.Items.Add("关闭（仅本机）");
        foreach (var ip in NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up)
            .SelectMany(n => n.GetIPProperties().UnicastAddresses)
            .Select(a => a.Address).Where(Options.Private).Distinct())
            Network.Items.Add(ip);
        Network.SelectedIndex = 0;
        Panel.NavigationCompleted += (_, e) =>
        {
            if (closing || active == null || e.WebErrorStatus == CoreWebView2WebErrorStatus.OperationCanceled) return;
            if (e.IsSuccess && e.HttpStatusCode == 200) Panel.Visibility = Visibility.Visible;
            else Message.Text = "仪表加载失败，请点击「应用并连接」重试。";
        };
    }

    async void StartPanel(object sender, RoutedEventArgs e)
    {
        if (busy || closing) return;
        if (!ushort.TryParse(Port.Text, out var port) || port == 0)
        {
            MessageBox.Show(this, "请输入 1 到 65535 之间的端口号。", Title);
            return;
        }
        var options = new Options(Mode.SelectedIndex == 1, port, Network.SelectedItem as IPAddress);
        busy = true;
        Controls.IsEnabled = false;
        Pair.Visibility = Visibility.Collapsed;
        Panel.Visibility = Visibility.Hidden;
        Message.Text = "正在启动 AeroEFB…";
        try
        {
            await StopBridge();
            if (Panel.CoreWebView2 == null)
            {
                var environment = await CoreWebView2Environment.CreateAsync(userDataFolder: Path.Combine(Folder, "WebView2"));
                await Panel.EnsureCoreWebView2Async(environment);
            }
            if (closing) return;
            if (options.Lan != null) pairing = Pairing.Load(options.Lan, Folder);
            bridge = BridgeHost.Build(options, pairing);
            await bridge.StartAsync();
            active = options;
            if (pairing != null)
            {
                Bonjour.Advertise(options, bridge.Lifetime.ApplicationStopping);
                Pair.Visibility = Visibility.Visible;
            }
            Panel.CoreWebView2!.Navigate($"http://127.0.0.1:{port}/");
        }
        catch (Exception error)
        {
            Message.Text = error switch
            {
                WebView2RuntimeNotFoundException => "请安装 Microsoft Edge WebView2 运行时后重新启动。",
                IOException when error.InnerException is Microsoft.AspNetCore.Connections.AddressInUseException =>
                    $"端口 {port} 已占用，请更换端口后点击「应用并连接」。",
                _ => $"启动失败，请检查设置后重试。\n{error.Message}"
            };
            await StopBridge();
        }
        finally
        {
            busy = false;
            Controls.IsEnabled = true;
            if (closing) Close();
        }
    }

    void ShowPairing(object sender, RoutedEventArgs e)
    {
        if (active != null && pairing != null)
            MessageBox.Show(this, $"在同一局域网的 iPad 上连接 {active.Lan}:{active.Port}\n\n配对码（请勿分享）\n{pairing.Code}", "iPad 配对");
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
