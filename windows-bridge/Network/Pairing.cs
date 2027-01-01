using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace AeroEFB;

sealed class Pairing(X509Certificate2 certificate, string token) : IDisposable
{
    public X509Certificate2 Certificate => certificate;
    public Func<IPAddress, CancellationToken, Task<bool>>? Approve { get; set; }
    public string Code => certificate.GetCertHashString(HashAlgorithmName.SHA256)[..16] + token;
    public bool Matches(string header) => CryptographicOperations.FixedTimeEquals(
        Encoding.UTF8.GetBytes("Bearer " + token), Encoding.UTF8.GetBytes(header));

    public static Pairing Load(IPAddress address, string folder)
    {
        Directory.CreateDirectory(folder);
        string path = Path.Combine(folder, "bridge.pfx");
        if (!File.Exists(path))
        {
            using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
            var request = new CertificateRequest("CN=AeroEFB", key, HashAlgorithmName.SHA256);
            var names = new SubjectAlternativeNameBuilder();
            names.AddIpAddress(address);
            names.AddDnsName(Dns.GetHostName() + ".local");
            request.CertificateExtensions.Add(names.Build());
            request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, true));
            request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection { new("1.3.6.1.5.5.7.3.1") }, false));
            var now = DateTimeOffset.UtcNow;
            using var cert = request.CreateSelfSigned(now.AddMinutes(-5), now.AddYears(2));
            using var file = new FileStream(path, FileMode.CreateNew, FileAccess.Write);
            file.Write(cert.Export(X509ContentType.Pfx));
        }
        string secret = Path.Combine(folder, "pairing.txt");
        if (!File.Exists(secret)) File.WriteAllText(secret, Convert.ToHexString(RandomNumberGenerator.GetBytes(12)));
        var token = File.ReadAllText(secret).Trim();
        if (token.Length != 24 || !token.All(char.IsAsciiHexDigit)) throw new InvalidDataException("Invalid pairing.txt");
        // Schannel needs a user key container to complete a server-side TLS handshake.
        return new(X509CertificateLoader.LoadPkcs12FromFile(path, null, X509KeyStorageFlags.UserKeySet), token);
    }
    public void Dispose() => certificate.Dispose();
}
