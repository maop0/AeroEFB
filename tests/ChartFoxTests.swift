import Foundation

// Run with swiftc on macOS. No account, network or Keychain access is needed.
private let id = "55813afc-8119-4887-a0a3-f7f8ebb66609"
private let index = """
{"data":{
 "5":[{"id":"\(id)","name":"ARRIVAL","type":5,"type_key":"STAR",
       "meta":[{"type_key":"Runways","value":[" RWY 9l ","09L","26L"]}]}],
 "4":[{"id":"\(id)","name":"DEPARTURE","type":4,"code":"4-10"},
      {"id":"\(id)","name":"BOGNA1X","type":4,"code":"4-3",
       "meta":[{"type_key":"Runways","value":["26L","08R"]},{"type_key":"Other","value":1}]}],
 "3":[{"id":"\(id)","name":"LAYOUT","type":3,"code":null}],
 "6":[{"id":"\(id)","name":"ILS","type":6,"meta":[{"type_key":"Runways","value":["08R"," ","ALL"]}]}],
 "88":[{"id":"\(id)","name":"NEW","type":88,"type_key":"NewKind"}]
}}
"""

private final class MockAPI: URLProtocol {
    static var responses: [(path: String, status: Int, body: String, token: String?)] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let next = Self.responses.removeFirst()
        let url = request.url!
        precondition(url.absoluteString == "https://api.chartfox.org" + next.path)
        precondition(request.httpMethod == (next.token == nil ? "POST" : "GET"))
        precondition(request.value(forHTTPHeaderField: "Authorization") == next.token.map { "Bearer " + $0 })
        let response = HTTPURLResponse(url: url, statusCode: next.status, httpVersion: nil,
                                       headerFields: ["Retry-After": "35"])!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(next.body.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main
struct ChartFoxTests {
    static func testPosition() throws {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 800)
        let first = ChartFix(lat: 60, lon: 179.9, point: CGPoint(x: 300, y: 100))
        let east = ChartFix(lat: 60, lon: -179.9, point: CGPoint(x: 300, y: 300))
        let data = try JSONEncoder().encode([first, east])
        let saved = try JSONDecoder().decode([ChartFix].self, from: data)
        let rotated = ChartTransform(saved[0], saved[1], bounds: bounds)!
        // East points up on this chart, so north points left.
        let north = rotated.marker(lat: 60.05, lon: 180, heading: 0)!
        precondition(abs(north.center.x - 200) < 1e-6 && abs(north.center.y - 200) < 1e-6)
        precondition(abs(north.nose.x - 199) < 1e-6)
        let right = rotated.marker(lat: 60, lon: -179.9, heading: 90)!
        precondition(abs(right.nose.y - 301) < 1e-6)
        precondition(rotated.marker(lat: 61, lon: 180, heading: 0) == nil)
        precondition(rotated.marker(lat: 60, lon: 180, heading: .nan) == nil)
        precondition(ChartTransform(first, first, bounds: bounds) == nil)
        let close = ChartFix(lat: 60.1, lon: 179.9, point: CGPoint(x: 301, y: 101))
        precondition(ChartTransform(first, close, bounds: bounds) == nil)

        // Symmetric about the equator, across the date line, rotated 90 degrees.
        let trio = [
            ChartFix(lat: -0.01, lon: 179.99, point: CGPoint(x: 400, y: 200)),
            ChartFix(lat: -0.01, lon: -179.99, point: CGPoint(x: 400, y: 400)),
            ChartFix(lat: 0.02, lon: 180, point: CGPoint(x: 100, y: 300))
        ]
        let fit = ChartTransform(matches: trio, bounds: bounds)!
        precondition(trio.allSatisfy { fit.residualMeters($0) < 0.001 })
        let check = fit.marker(lat: 0, lon: 180, heading: 0)!
        precondition(abs(check.center.x - 300) < 1e-6 && abs(check.center.y - 300) < 1e-6)
        precondition(abs(check.nose.x - 299) < 1e-6)
        precondition(ChartTransform(matches: [first, east], bounds: bounds) == nil)
        precondition(ChartTransform(matches: [first, east, first], bounds: bounds) == nil)
        var noisy = trio
        noisy[2] = ChartFix(lat: 0.02, lon: 180, point: CGPoint(x: 106, y: 300))
        let adjusted = ChartTransform(matches: noisy, bounds: bounds)!
        precondition(abs(adjusted.project(lat: 0, lon: 180).x - 302) < 1e-6)
        precondition(noisy.allSatisfy { adjusted.residualMeters($0) > 1 })
    }

    @MainActor static func main() async throws {
        try testPosition()
        precondition(ChartFoxSession.icao(" egll ") == "EGLL")
        precondition(ChartFoxSession.icao("EG/L") == nil)
        precondition(ChartFoxSession.icao("ZUC") == nil)
        let auth = FoxAuthorization()
        let query = URLComponents(url: auth.url, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(query.contains(.init(name: "code_challenge_method", value: "S256")))
        precondition(!auth.url.absoluteString.contains(auth.verifier))
        let callback = FoxAuthorization.callback.absoluteString
        for bad in [callback + "?state=wrong&code=1", callback + "/bad?state=\(auth.state)&code=1"] {
            precondition((try? auth.exchange(URL(string: bad)!)) == nil)
        }
        let request = try auth.exchange(URL(string: callback + "?state=\(auth.state)&code=test%2Bcode")!)
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        precondition(body.contains("code=test%2Bcode") && body.contains("code_verifier=" + auth.verifier))
        precondition(!body.contains("client_secret"))

        for empty in [#"{"data":[]}"#, #"{"data":{}}"#] {
            let groups = try FoxGroup.decode(Data(empty.utf8))
            precondition(groups.isEmpty)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockAPI.self]
        var saved: FoxToken?
        let session = ChartFoxSession(configuration: configuration, token: nil) { saved = $0 }
        let path = "/v2/airports/EGLL/charts/grouped"
        MockAPI.responses = [
            ("/oauth/token", 200, #"{"access_token":"A","refresh_token":"R","expires_in":3600}"#, nil),
            (path, 401, "{}", "A"),
            ("/oauth/token", 200, #"{"access_token":"B","refresh_token":"R2","expires_in":3600}"#, nil),
            (path, 200, index, "B"),
            ("/v2/charts/" + id, 200, """
            {"files":[{"type":1,"url":"https://example.org/img"},{"type":0,"url":"https://example.org/pdf"}],
             "url":"https://example.org/pdf","source_url":"https://example.org/page","source_url_type":2}
            """, "B"),
            (path, 404, "", "B"),
            (path, 403, "", "B"),
            (path, 429, "", "B")
        ]
        try await session.login(request)
        let groups = try await session.groups(for: "egll", reload: false)
        precondition(groups.map(\.id) == [3, 4, 5, 6, 88] && groups.last?.title == "NewKind")
        precondition(groups[1].charts.first?.title == "4-3  BOGNA1X")
        precondition(groups[1].charts.first?.runways == "26L · 08R")
        precondition(groups.filter(\.isRunwayProcedure).map(\.id) == [4, 5, 6])
        let runways = FoxGroup.airportRunways(in: groups)
        precondition(runways == ["08R", "09L", "26L"])
        let departures = groups[1].runwayGroups(airportRunways: runways)
        precondition(departures.map(\.id) == ["08R", "09L", "26L", nil])
        precondition(departures.map { $0.charts.map(\.name) } == [["BOGNA1X"], [], ["BOGNA1X"], ["DEPARTURE"]])
        let arrivals = groups[2].runwayGroups(airportRunways: runways)
        precondition(arrivals.map { $0.charts.map(\.name) } == [[], ["ARRIVAL"], ["ARRIVAL"]])
        let approaches = groups[3].runwayGroups(airportRunways: runways)
        precondition(approaches.map { $0.charts.map(\.name) } == [["ILS"], [], []])
        let unmarked = FoxGroup(id: 6, title: "APP", charts: departures.last!.charts).runwayGroups(airportRunways: [])
        precondition(unmarked.count == 1 && unmarked[0].id == nil && unmarked[0].charts.count == 1)
        precondition(saved?.refresh == "R2")
        _ = try await session.groups(for: "EGLL", reload: false) // cache hit
        let detail = try await session.detail(UUID(uuidString: id)!)
        precondition(detail.candidates.map(\.path) == ["/pdf", "/img"])
        do { _ = try await session.groups(for: "EGLL", reload: true); fatalError() } catch FoxError.missing {}
        do { _ = try await session.groups(for: "EGLL", reload: true); fatalError() } catch FoxError.permission {}
        for _ in 0..<2 {
            do { _ = try await session.groups(for: "EGLL", reload: true); fatalError() }
            catch FoxError.rate(let seconds) { precondition((1...35).contains(seconds)) }
        }
        try session.logout()
        precondition(saved == nil && !session.connected && MockAPI.responses.isEmpty)
        print("ChartFox tests passed")
    }
}
