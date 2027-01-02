import Combine
import CryptoKit
import Foundation
import Security

struct FoxChart: Decodable, Identifiable {
    let id: UUID
    let name: String
    let code: String?
    let type: Int
    let type_key: String?
    struct Metadata: Decodable {
        let runways: [String]
        enum CodingKeys: CodingKey { case type_key, value }
        init(from decoder: Decoder) throws {
            let item = try decoder.container(keyedBy: CodingKeys.self)
            if try item.decodeIfPresent(String.self, forKey: .type_key) == "Runways" {
                runways = (try? item.decode([String].self, forKey: .value)) ?? []
            } else {
                runways = []
            }
        }
    }
    let meta: [Metadata]?

    var title: String { [code, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ") }
    var runways: String { (meta ?? []).flatMap(\.runways).joined(separator: " · ") }
    var runwayDesignators: Set<String> {
        Set((meta ?? []).flatMap(\.runways).compactMap { value in
            let label = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard let match = label.wholeMatch(of: #/(?:RWY?\s*)?([0-9]{1,2})([A-Z]?)/#),
                  let number = Int(match.1), (1...36).contains(number) else { return nil }
            return String(format: "%02d", number) + match.2
        })
    }

    func webURL(airport: String) -> URL {
        URL(string: "https://chartfox.org/\(airport)#\(id.uuidString.lowercased())")!
    }
}

struct FoxRunwayGroup: Identifiable {
    let id: String?
    let charts: [FoxChart]

    var title: String { Self.title(for: id) }

    static func title(for runway: String?) -> String {
        runway.map { "RWY \($0)" } ?? "未标注跑道"
    }
}

struct FoxGroup: Identifiable {
    let id: Int
    let title: String
    let charts: [FoxChart]

    var isRunwayProcedure: Bool { (4...6).contains(id) }

    static func airportRunways(in groups: [Self]) -> [String] {
        Set(groups.flatMap(\.charts).flatMap(\.runwayDesignators)).sorted()
    }

    func runwayGroups(airportRunways: [String]) -> [FoxRunwayGroup] {
        var chartsByRunway: [String: [FoxChart]] = [:]
        var unmarked: [FoxChart] = []
        for chart in charts {
            let runways = chart.runwayDesignators
            if runways.isEmpty { unmarked.append(chart) }
            for runway in runways { chartsByRunway[runway, default: []].append(chart) }
        }
        var groups = airportRunways.map { FoxRunwayGroup(id: $0, charts: chartsByRunway[$0] ?? []) }
        if !unmarked.isEmpty { groups.append(FoxRunwayGroup(id: nil, charts: unmarked)) }
        return groups
    }

    static func decode(_ data: Data) throws -> [Self] {
        struct Index: Decodable {
            let charts: [FoxChart]
            enum CodingKeys: CodingKey { case data }
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                // An empty or consecutively keyed PHP dictionary can be a JSON array.
                if let groups = try? container.decode([[FoxChart]].self, forKey: .data) {
                    charts = groups.flatMap { $0 }
                } else {
                    charts = try container.decode([String: [FoxChart]].self, forKey: .data).values.flatMap { $0 }
                }
            }
        }
        let charts = try JSONDecoder().decode(Index.self, from: data).charts
        let titles = [3: "机场图 · 地面布局", 4: "SID · 标准离场", 5: "STAR · 标准进场",
                      6: "APP · 进近", 7: "过渡程序", 1: "综合资料", 2: "文字资料", 99: "简报", 0: "其他"]
        let order = [3, 4, 5, 6, 7, 1, 2, 99, 0]
        return Dictionary(grouping: charts, by: \.type).map { type, charts in
            Self(id: type, title: titles[type] ?? charts.first?.type_key ?? "其他 (\(type))",
                 charts: charts.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
        }.sorted { (order.firstIndex(of: $0.id) ?? order.count, $0.id) <
                   (order.firstIndex(of: $1.id) ?? order.count, $1.id) }
    }
}

struct FoxDetail: Decodable {
    struct File: Decodable { let type: Int; let url: String }
    struct Source: Decodable { let display_name: String?; let copyright_statement_short: String? }
    let files: [File]?
    let url, source_url: String?
    let source_url_type: Int?
    let requires_preauth: Bool?
    let source: Source?

    var candidates: [URL] {
        let mirrors = (files ?? []).sorted { $0.type < $1.type }.map(\.url)
        var urls: [URL] = []
        var paths = mirrors
        if let url { paths.append(url) }
        if let source_url, source_url_type != 2, requires_preauth != true { paths.append(source_url) }
        for path in paths {
            guard let link = URL(string: path), link.scheme == "https", link.host != nil,
                  link.user == nil, link.password == nil, !urls.contains(link) else { continue }
            urls.append(link)
        }
        return urls
    }
}

enum FoxError: LocalizedError {
    case login, callback, permission, storage, missing, rate(Int), server(Int), unavailable
    var errorDescription: String? {
        switch self {
        case .login: "ChartFox 登录已失效，请重新登录。"
        case .callback: "ChartFox 授权未完成，请重试。"
        case .permission: "没有读取权限，请检查 ChartFox 方案并重新授权。"
        case .storage: "无法更新钥匙串，请解锁设备后重试。"
        case .missing: "未找到机场或航图，请核对 ICAO 或刷新目录。"
        case .rate(let seconds): "请求过于频繁，请在 \(seconds) 秒后重试。"
        case .server(let code): "ChartFox 请求失败（\(code)），请稍后重试。"
        case .unavailable: "暂时无法在应用内查看，请在 ChartFox 中打开。"
        }
    }
}

struct FoxAuthorization {
    static let clientID = "01a2cbff-cd22-77db-8fb0-db6daa57d903"
    static let callback = URL(string: "com.aeroefb.ipad://chartfox/callback")!
    let state = UUID().uuidString
    let verifier = UUID().uuidString + UUID().uuidString

    var url: URL {
        let digest = Data(SHA256.hash(data: Data(verifier.utf8)))
        let challenge = digest.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return URL(string: "https://api.chartfox.org/oauth/authorize")!.appending(queryItems: [
            .init(name: "client_id", value: Self.clientID), .init(name: "redirect_uri", value: Self.callback.absoluteString),
            .init(name: "response_type", value: "code"), .init(name: "state", value: state),
            .init(name: "scope", value: "charts:index charts:view charts:files charts:view_source_url"),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: challenge)
        ])
    }

    func exchange(_ url: URL) throws -> URLRequest {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = parts.queryItems else { throw FoxError.callback }
        parts.query = nil
        guard parts.url == Self.callback, items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else { throw FoxError.callback }
        return Self.request(["grant_type": "authorization_code", "redirect_uri": Self.callback.absoluteString,
                             "code_verifier": verifier, "code": code])
    }

    static func request(_ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.chartfox.org/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [.init(name: "client_id", value: clientID)] + fields.map(URLQueryItem.init)
        request.httpBody = body.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return request
    }
}

struct FoxToken: Codable {
    let access: String
    let refresh: String?
    let expires: Date

    private static var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "AeroEFB.ChartFox",
         kSecAttrAccount as String: FoxAuthorization.clientID]
    }
    static func load() -> Self? {
        var query = key
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    static func store(_ token: Self?) throws {
        guard let token else {
            let result = SecItemDelete(key as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { throw FoxError.storage }
            return
        }
        let changes = [kSecValueData as String: try JSONEncoder().encode(token)]
        var result = SecItemUpdate(key as CFDictionary, changes as CFDictionary)
        if result == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = changes[kSecValueData as String]
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            result = SecItemAdd(item as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw FoxError.storage }
    }
}

// Authenticated requests never follow redirects. File URLs use a separate, anonymous session.
private final class FoxNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class ChartFoxSession: ObservableObject {
    @Published private var token: FoxToken?
    private let store: (FoxToken?) throws -> Void
    var connected: Bool { token != nil }
    private var refreshTask: Task<FoxToken, Error>?
    private var retryAfter = Date.distantPast
    private var cache: [String: (Date, [FoxGroup])] = [:]
    private let session: URLSession
    private let noRedirect = FoxNoRedirect()

    init(configuration: URLSessionConfiguration = .ephemeral, token: FoxToken? = FoxToken.load(),
         store: @escaping (FoxToken?) throws -> Void = FoxToken.store) {
        session = URLSession(configuration: configuration)
        self.token = token
        self.store = store
    }

    static func icao(_ input: String) -> String? {
        let code = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 4, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return code
    }

    func logout() throws {
        try store(nil)
        refreshTask?.cancel()
        refreshTask = nil
        token = nil
        cache.removeAll()
    }

    private func send(_ request: URLRequest) async throws -> Data {
        if retryAfter > Date() { throw FoxError.rate(Int(ceil(retryAfter.timeIntervalSinceNow))) }
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request, delegate: noRedirect)
        guard let http = response as? HTTPURLResponse else { throw FoxError.unavailable }
        switch http.statusCode {
        case 200...299: return data
        case 401: throw FoxError.login
        case 403: throw FoxError.permission
        case 404: throw FoxError.missing
        case 429:
            let seconds = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            retryAfter = Date().addingTimeInterval(TimeInterval(seconds))
            throw FoxError.rate(seconds)
        default: throw FoxError.server(http.statusCode)
        }
    }

    private func issue(_ request: URLRequest) async throws -> FoxToken {
        struct Response: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: TimeInterval
        }
        let data = try await send(request)
        let value = try JSONDecoder().decode(Response.self, from: data)
        try Task.checkCancellation()
        let new = FoxToken(access: value.access_token, refresh: value.refresh_token ?? token?.refresh,
                           expires: Date().addingTimeInterval(value.expires_in))
        try store(new)
        token = new
        return new
    }

    func login(_ request: URLRequest) async throws { _ = try await issue(request) }

    private func refresh() async throws -> FoxToken {
        if let refreshTask { return try await refreshTask.value }
        guard let refresh = token?.refresh else { try logout(); throw FoxError.login }
        let task = Task {
            try await issue(FoxAuthorization.request(["grant_type": "refresh_token", "refresh_token": refresh]))
        }
        refreshTask = task
        defer { refreshTask = nil }
        do { return try await task.value }
        catch FoxError.server(400), FoxError.login {
            try logout()
            throw FoxError.login
        }
    }

    private func get(_ path: String) async throws -> Data {
        guard var active = token else { throw FoxError.login }
        if active.expires.timeIntervalSinceNow < 60 { active = try await refresh() }
        var request = URLRequest(url: URL(string: "https://api.chartfox.org/v2/" + path)!)
        request.setValue("Bearer " + active.access, forHTTPHeaderField: "Authorization")
        do { return try await send(request) }
        catch FoxError.login {
            if token?.access == active.access { active = try await refresh() }
            else if let current = token { active = current }
            else { throw FoxError.login }
            request.setValue("Bearer " + active.access, forHTTPHeaderField: "Authorization")
            do { return try await send(request) }
            catch FoxError.login { try logout(); throw FoxError.login }
        }
    }

    func groups(for airport: String, reload: Bool) async throws -> [FoxGroup] {
        guard let code = Self.icao(airport) else { throw FoxError.missing }
        if !reload, let (date, groups) = cache[code], date.timeIntervalSinceNow > -900 { return groups }
        let data = try await get("airports/\(code)/charts/grouped")
        try Task.checkCancellation()
        guard connected else { throw FoxError.login }
        let groups = try FoxGroup.decode(data)
        cache = cache.filter { $0.value.0.timeIntervalSinceNow > -900 }
        cache[code] = (Date(), groups)
        return groups
    }

    func detail(_ id: UUID) async throws -> FoxDetail {
        let data = try await get("charts/" + id.uuidString.lowercased())
        try Task.checkCancellation()
        guard connected else { throw FoxError.login }
        struct Envelope: Decodable { let data: FoxDetail }
        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(Envelope.self, from: data) { return wrapped.data }
        return try decoder.decode(FoxDetail.self, from: data)
    }
}

// Local east/north to PDF page space (y increases upwards). Keep the
// two-point initializer for GeoPDF and previously saved calibrations.
struct ChartFix: Codable {
    let lat, lon: Double
    let point: CGPoint

    var valid: Bool {
        abs(lat) < 90 && abs(lon) <= 180 && point.x.isFinite && point.y.isFinite
    }

    func offset(lat: Double, lon: Double) -> CGPoint {
        let delta = (lon - self.lon).remainder(dividingBy: 360)
        return CGPoint(x: delta * cos(self.lat * .pi / 180), y: lat - self.lat)
    }
}

struct ChartTransform {
    let origin: ChartFix
    let a, b: Double
    let bounds: CGRect

    init?(_ first: ChartFix, _ second: ChartFix, bounds: CGRect) {
        guard first.valid, second.valid, !bounds.isEmpty else { return nil }
        let d = first.offset(lat: second.lat, lon: second.lon)
        let x = second.point.x - first.point.x
        let y = second.point.y - first.point.y
        let lengthSquared = d.x * d.x + d.y * d.y
        guard lengthSquared > 1e-8, hypot(x, y) > min(bounds.width, bounds.height) * 0.02 else { return nil }
        origin = first
        self.bounds = bounds
        a = (x * d.x + y * d.y) / lengthSquared
        b = (y * d.x - x * d.y) / lengthSquared
    }

    // Least-squares similarity around the two centroids. A full affine fit
    // would hide a bad tap by shearing the chart through all three points.
    init?(matches: [ChartFix], bounds: CGRect) {
        guard matches.count == 3, !bounds.isEmpty,
              matches.allSatisfy({ $0.valid && bounds.contains($0.point) }) else { return nil }
        let first = matches[0]
        let lat = matches.reduce(0.0) { $0 + $1.lat } / 3
        let delta = matches.reduce(0.0) { $0 + ($1.lon - first.lon).remainder(dividingBy: 360) }
        let lon = (first.lon + delta / 3).remainder(dividingBy: 360)
        let x = matches.reduce(0.0) { $0 + $1.point.x } / 3
        let y = matches.reduce(0.0) { $0 + $1.point.y } / 3
        let center = ChartFix(lat: lat, lon: lon, point: CGPoint(x: x, y: y))
        var dot = 0.0, cross = 0.0, energy = 0.0
        for (i, fix) in matches.enumerated() {
            for other in matches.prefix(i) {
                guard ChartTransform(other, fix, bounds: bounds) != nil else { return nil }
            }
            let d = center.offset(lat: fix.lat, lon: fix.lon)
            let u = fix.point.x - x, v = fix.point.y - y
            dot += u * d.x + v * d.y
            cross += v * d.x - u * d.y
            energy += d.x * d.x + d.y * d.y
        }
        guard energy > 0, hypot(dot, cross) > 0 else { return nil }
        origin = center
        self.bounds = bounds
        a = dot / energy
        b = cross / energy
    }

    func residualMeters(_ fix: ChartFix) -> Double {
        let predicted = project(lat: fix.lat, lon: fix.lon)
        return hypot(predicted.x - fix.point.x, predicted.y - fix.point.y) * 111195 / hypot(a, b)
    }

    func project(lat: Double, lon: Double) -> CGPoint {
        let d = origin.offset(lat: lat, lon: lon)
        return CGPoint(x: origin.point.x + a * d.x - b * d.y,
                       y: origin.point.y + b * d.x + a * d.y)
    }

    func marker(lat: Double, lon: Double, heading: Double) -> (center: CGPoint, nose: CGPoint)? {
        guard abs(lat) < 90, abs(lon) <= 180, heading.isFinite else { return nil }
        let center = project(lat: lat, lon: lon)
        guard bounds.contains(center) else { return nil }
        let angle = heading * .pi / 180 - atan2(b, a)
        return (center, CGPoint(x: center.x + sin(angle), y: center.y + cos(angle)))
    }
}
