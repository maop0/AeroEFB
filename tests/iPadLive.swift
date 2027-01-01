import Foundation

// Exercise the iPad wire models against a real LAN Bridge, without writing to Keychain.
@main
struct IPadLive {
    struct Event: Decodable {
        let type: String
        let version: Int
        let plan: Plan?
    }

    struct Route: Decodable {
        struct Leg: Decodable { let ident: String }
        let origin, destination: String
        let legs: [Leg]
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    static func fetch<T: Decodable>(_ type: T.Type, _ path: String, _ bridge: Pairing,
                                    _ session: URLSession) async throws -> T {
        let (data, response) = try await session.data(for: bridge.request(path))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failure("No live data at " + path)
        }
        return try JSONDecoder().decode(type, from: data)
    }

    static func run() async throws {
        let args = CommandLine.arguments
        guard (2...3).contains(args.count) else { throw Failure("Usage: iPadLive IP [port]") }
        let address = Pairing(host: args[1], port: args.count == 3 ? Int(args[2]) ?? 0 : 8380, code: "")
        guard address.validAddress else { throw Failure("Expected a private IPv4 address and port") }

        let setup = URLSession(configuration: .ephemeral, delegate: PinnedBridge(address), delegateQueue: nil)
        defer { setup.invalidateAndCancel() }
        let (data, response) = try await setup.data(for: address.request("connect"))
        let bridge = Pairing(host: address.host, port: address.port, code: String(decoding: data, as: UTF8.self))
        guard (response as? HTTPURLResponse)?.statusCode == 200, bridge.valid else {
            throw Failure("Bridge pairing failed")
        }

        let session = URLSession(configuration: .ephemeral, delegate: PinnedBridge(bridge), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let status = try await fetch(Status.self, "status", bridge, session)
        guard status.mode == "msfs", status.connected, status.valid else {
            throw Failure("Load a flight in MSFS before testing")
        }
        let snapshot = try await fetch(Telemetry.self, "telemetry", bridge, session)
        let plan = try await fetch(Plan.self, "flightplan", bridge, session)
        print(status.mode, status.state, plan.source, plan.routeTitle)
        print("Departure", plan.departureRunway ?? "-", plan.sid ?? "-", "Arrival",
              plan.arrivalRunway ?? "-", plan.star ?? "-", plan.approach ?? "-")
        print(plan.waypoints.count, "fixes:", plan.waypoints.map(\.ident).joined(separator: " "))
        if plan.source == "MSFS AVIONICS" {
            let route = try await fetch(Route.self, "avionics/route", bridge, session)
            guard route.origin == plan.origin, route.destination == plan.destination,
                  route.legs.map(\.ident) == plan.reportedLegs else {
                throw Failure("Raw avionics legs and reported route disagree")
            }
            print("Matched avionics legs:", route.legs.map(\.ident).joined(separator: " "))
        }

        let socket = session.webSocketTask(with: bridge.request("stream", socket: true))
        socket.resume()
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer {
            timeout.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }

        let decoder = JSONDecoder()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let wholeSeconds = ISO8601DateFormatter()
        var frames = 0, scans = 0, statuses = 0
        var matchedPlan = false
        var previous: Telemetry?
        var lastScanTime = Date.distantPast
        var targetCount = 0
        let start = ContinuousClock.now
        repeat {
            guard case .string(let string) = try await socket.receive() else { throw Failure("Expected JSON text") }
            let bytes = Data(string.utf8)
            let event = try decoder.decode(Event.self, from: bytes)
            guard event.version == 1 else { throw Failure("Unexpected protocol version") }
            switch event.type {
            case "status":
                let value = try decoder.decode(Status.self, from: bytes)
                guard value.mode == "msfs", value.connected, value.valid else { throw Failure(value.state) }
                statuses += 1
            case "flightplan":
                guard event.plan == plan else { throw Failure("Plan changed or HTTPS and WSS disagree") }
                matchedPlan = true
            case "telemetry":
                let value = try decoder.decode(Telemetry.self, from: bytes)
                guard previous.map({ value.sequence > $0.sequence }) ?? true,
                      abs(value.position.lat) <= 90, abs(value.position.lon) <= 180 else {
                    throw Failure("Invalid telemetry position or sequence")
                }
                if let nav = value.navigation {
                    guard plan.waypoints.indices.contains(nav.index), plan.waypoints[nav.index].ident == nav.ident
                    else { throw Failure("Navigation target missing from plan") }
                }
                previous = value
                frames += 1
            case "traffic":
                let value = try decoder.decode(Traffic.self, from: bytes)
                guard let stamp = value.timestamp else { continue }
                guard let time = fractional.date(from: stamp) ?? wholeSeconds.date(from: stamp),
                      time > lastScanTime, Set(value.targets.map(\.id)).count == value.targets.count else {
                    throw Failure("Invalid traffic timestamp or duplicate target")
                }
                lastScanTime = time
                targetCount = value.targets.count
                scans += 1
            default: break
            }
        } while start.duration(to: .now) < .seconds(5)

        print(frames, "frames,", statuses, "status updates,", scans, "traffic scans")
        guard matchedPlan, statuses >= 2, scans >= 2, frames >= 2, let last = previous,
              last.sequence > snapshot.sequence else { throw Failure("Incomplete live stream") }
        print(last.aircraft.callsign, last.aircraft.title, "on ground:", last.onGround, "traffic:", targetCount)
        print(String(format: "%.4f° %.4f°  MSL %.0f ft  IND %.0f ft  GS %.0f kt  HDG %.0f°M  VS %.3f fpm",
                     last.position.lat, last.position.lon, last.position.altitudeFt, last.position.indicatedFt,
                     last.speed.gsKt, last.attitude.headingMagnetic, last.speed.verticalFpm))
    }

    static func main() async {
        do {
            try await run()
            print("iPad live protocol checks passed")
        } catch {
            print("iPad live check failed:", error)
            exit(1)
        }
    }
}
