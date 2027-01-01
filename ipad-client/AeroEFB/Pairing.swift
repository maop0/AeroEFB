import CryptoKit
import Foundation
import Security

struct Pairing: Codable {
    let host: String
    let port: Int
    let code: String

    var valid: Bool {
        validAddress && code.count == 40 && code.allSatisfy { $0.isHexDigit && $0.isASCII }
    }

    var validAddress: Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let ip = parts.compactMap { UInt8($0) }
        guard ip.count == 4, ip.map({ String($0) }).joined(separator: ".") == host,
              (1...65535).contains(port) else {
            return false
        }
        return ip[0] == 10 || (ip[0] == 192 && ip[1] == 168) || (ip[0] == 172 && (16...31).contains(ip[1]))
    }

    func request(_ path: String, socket: Bool = false) -> URLRequest {
        let scheme = socket ? "wss" : "https"
        let url = URL(string: "\(scheme)://\(host):\(port)/api/v1/\(path)")!
        var req = URLRequest(url: url, timeoutInterval: 15)
        if code.isEmpty {
            precondition(path == "connect" && !socket)
            req.httpMethod = "POST"
            req.timeoutInterval = 35
            req.setValue("connect", forHTTPHeaderField: "X-AeroEFB")
        } else {
            req.setValue("Bearer " + String(code.dropFirst(16)), forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "AeroEFB.Bridge",
         kSecAttrAccount as String: "local"]
    }

    static func saved() -> Pairing? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else { return nil }
        return value
    }

    static func forget() { SecItemDelete(query as CFDictionary) }

    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(Self.query as CFDictionary, changes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var q = Self.query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

final class PinnedBridge: NSObject, URLSessionTaskDelegate {
    private let pairing: Pairing
    init(_ pairing: Pairing) { self.pairing = pairing }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == pairing.host,
              let trust = space.serverTrust,
              let certs = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = certs.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
        let pin = digest.prefix(8).map { String(format: "%02X", $0) }.joined()
        guard pairing.code.isEmpty || pairing.code.hasPrefix(pin) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
