using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;

namespace AeroEFB;

// Let the Windows DNS client handle mDNS queries, interface selection and name conflicts.
static class Bonjour
{
    const int Pending = 9506;
    [StructLayout(LayoutKind.Sequential)]
    struct Request
    {
        public uint Version, Interface;
        public nint Instance, Callback, Context, Credentials;
        public int Unicast;
    }
    delegate void Completion(uint status, nint context, nint instance);
    static readonly Completion Callback = Complete;

    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    static extern nint DnsServiceConstructInstance(string service, string host, ref uint address, nint ipv6,
        ushort port, ushort priority, ushort weight, uint count, nint keys, nint values);
    [DllImport("dnsapi.dll")] static extern int DnsServiceRegister(ref Request req, nint cancel);
    [DllImport("dnsapi.dll")] static extern int DnsServiceDeRegister(ref Request req, nint cancel);
    [DllImport("dnsapi.dll")] static extern void DnsServiceFreeInstance(nint instance);

    static void Complete(uint status, nint context, nint instance)
    {
        if (status != 0) Console.Error.WriteLine($"Bonjour {status}，请在 iPad 上输入 IP。");
        if (instance != 0 && instance != context) DnsServiceFreeInstance(instance);
    }

    public static void Advertise(Options options, CancellationToken stopping)
    {
        try
        {
            var nic = NetworkInterface.GetAllNetworkInterfaces().Select(n => n.GetIPProperties())
                .FirstOrDefault(p => p.UnicastAddresses.Any(a => a.Address.Equals(options.Lan)));
            if (nic?.GetIPv4Properties() is not { } props) return;
            var host = Dns.GetHostName().Split('.')[0];
            var ip = BitConverter.ToUInt32(options.Lan!.GetAddressBytes());
            var request = new Request()
            {
                Version = 1, Interface = (uint)props.Index, Callback = Marshal.GetFunctionPointerForDelegate(Callback),
                Instance = DnsServiceConstructInstance($"AeroEFB-{host}._aeroefb._tcp.local", $"{host}.local",
                    ref ip, 0, (ushort)options.Port, 0, 0, 0, 0, 0)
            };
            request.Context = request.Instance;
            if (request.Instance == 0 || DnsServiceRegister(ref request, 0) != Pending)
            {
                if (request.Instance != 0) DnsServiceFreeInstance(request.Instance);
                Console.Error.WriteLine("Bonjour 未发布，请使用 IP。");
                return;
            }
            // Keep the original instance alive until process exit (deregistration is asynchronous).
            stopping.Register(() => DnsServiceDeRegister(ref request, 0));
        }
        catch (Exception e) when (e is EntryPointNotFoundException or NetworkInformationException or DllNotFoundException)
        {
            Console.Error.WriteLine("Bonjour 不可用，请使用 IP。");
        }
    }
}
