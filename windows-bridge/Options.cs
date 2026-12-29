using System.Net;

namespace AeroEFB;

record Options(bool Demo = false, int Port = 8380, IPAddress? Lan = null,
               string? Dll = null, string? Pilot = null, string? Pln = null, bool OpenPanel = false)
{
    public static Options Parse(string[] args)
    {
        var value = new Options();
        for (int i = 0; i < args.Length; i++)
        {
            string Next() => ++i < args.Length ? args[i] : throw new ArgumentException("缺少参数值");
            value = args[i] switch
            {
                "--demo" => value with { Demo = true },
                "--open" => value with { OpenPanel = true },
                "--port" when int.TryParse(Next(), out int port) && port is > 0 and <= 65535 => value with { Port = port },
                "--lan" when IPAddress.TryParse(Next(), out var ip) && Private(ip) => value with { Lan = ip },
                "--dll" => value with { Dll = Path.GetFullPath(Next()) },
                "--simbrief" => value with { Pilot = Next() },
                "--pln" => value with { Pln = Path.GetFullPath(Next()) },
                _ => throw new ArgumentException("参数无效。支持 --demo --open --port 8380 --lan <本机私网 IPv4> --dll <路径> --simbrief <Pilot ID> --pln <路径>")
            };
        }
        if (value.Pilot != null && (value.Pilot.Length is < 1 or > 12 || !value.Pilot.All(char.IsAsciiDigit)))
            throw new ArgumentException("SimBrief Pilot ID 必须为数字");
        if (value.Pilot != null && value.Pln != null) throw new ArgumentException("--simbrief 和 --pln 只能指定一个");
        return value;
    }

    public static bool Private(IPAddress ip) => ip.GetAddressBytes() is [10, _, _, _] or [192, 168, _, _]
        or [172, >= 16 and <= 31, _, _];
}
