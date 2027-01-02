import SwiftUI
import Foundation
import Darwin

final class Discovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published private var resolved: [String: BridgeHost] = [:]
    var hosts: [BridgeHost] { BridgeHost.unique(resolved) }
    private let browser = NetServiceBrowser()
    private var services: [String: NetService] = [:]
    func start() {
        browser.delegate = self
        browser.searchForServices(ofType: "_aeroefb._tcp.", inDomain: "local.")
    }
    func stop() {
        browser.stop()
        services.values.forEach { $0.stop() }
        services.removeAll()
        resolved.removeAll()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.updateValue(service, forKey: service.name)?.stop()
        service.delegate = self
        service.resolve(withTimeout: 6)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeValue(forKey: service.name)?.stop()
        resolved.removeValue(forKey: service.name)
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services[sender.name] === sender else { return }
        for bytes in sender.addresses ?? [] where bytes.count >= MemoryLayout<sockaddr_in>.size {
            let address = bytes.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            guard address.sin_family == sa_family_t(AF_INET) else { continue }
            var ip = address.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &ip, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            resolved[sender.name] = BridgeHost(name: sender.name, ip: String(cString: buffer), port: sender.port)
            break
        }
    }
}

@MainActor
final class Bridge: ObservableObject {
    private struct Envelope: Decodable { let type: String; let version: Int; let plan: Plan? }
    @Published private(set) var frame: Telemetry?
    @Published private(set) var traffic: Traffic?
    @Published private(set) var status: Status?
    @Published private(set) var plan: Plan?
    @Published private(set) var message = "请连接 Windows Bridge"
    @Published private(set) var saveFailed = false
    private(set) var pairing: Pairing?
    private var worker: Task<Void, Never>?
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var lastReceived = Date.distantPast
    private let decoder = JSONDecoder()

    init() {
        if let stored = Pairing.saved() { connect(stored) }
    }

    struct ChartCenter: Decodable {
        let lat, lon: Double
    }

    struct ChartAirport {
        let center: ChartCenter
        let bounds: [ChartCenter]
    }

    func chartAirport(at airport: String) async -> ChartAirport? {
        struct Airport: Decodable {
            struct Feature: Decodable {
                struct Geometry: Decodable {
                    let coordinates: [[Double]]
                    enum CodingKeys: CodingKey { case coordinates }

                    init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        if let line = try? container.decode([[Double]].self, forKey: .coordinates) {
                            coordinates = line
                        } else if let point = try? container.decode([Double].self, forKey: .coordinates) {
                            coordinates = [point]
                        } else {
                            coordinates = []
                        }
                    }
                }
                let geometry: Geometry
            }
            let icao, source: String
            let center: ChartCenter
            let features: [Feature]?
        }
        guard let session, let pairing, status?.mode == "msfs",
              let code = ChartFoxSession.icao(airport),
              let (data, response) = try? await session.data(for: pairing.request("airports/\(code)")),
              (response as? HTTPURLResponse)?.statusCode == 200, session === self.session,
              let result = try? JSONDecoder().decode(Airport.self, from: data),
              result.source == "MSFS", result.icao == code,
              abs(result.center.lat) < 90, abs(result.center.lon) <= 180 else { return nil }
        let center = result.center
        var south = center.lat, north = center.lat
        var west = center.lon, east = center.lon
        for feature in result.features ?? [] {
            for point in feature.geometry.coordinates {
                guard point.count >= 2, abs(point[0]) <= 180, abs(point[1]) <= 85 else { continue }
                // Keep both sides of the date line in the same airport extent.
                var lon = point[0]
                if lon - center.lon > 180 { lon -= 360 }
                if center.lon - lon > 180 { lon += 360 }
                west = min(west, lon)
                east = max(east, lon)
                south = min(south, point[1])
                north = max(north, point[1])
            }
        }
        let bounds: [ChartCenter] = south < north || west < east
            ? [.init(lat: south, lon: west), .init(lat: north, lon: east)] : []
        return ChartAirport(center: center, bounds: bounds)
    }

    func disconnect() {
        worker?.cancel()
        worker = nil
        socket?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        session = nil
        pairing = nil
        reset()
        message = "未连接"
    }

    private func reset() {
        frame = nil
        traffic = nil
        status = nil
        plan = nil
    }

    func requestAccess(_ address: Pairing) {
        guard address.validAddress, address.code.isEmpty else { return }
        if let saved = Pairing.saved(), saved.host == address.host, saved.port == address.port {
            connect(saved)
            return
        }
        disconnect()
        message = "正在连接电脑…"
        let client = URLSession(configuration: .ephemeral, delegate: PinnedBridge(address), delegateQueue: nil)
        session = client
        worker = Task { [weak self] in
            defer { client.finishTasksAndInvalidate() }
            do {
                let (data, response) = try await client.data(for: address.request("connect"))
                guard !Task.isCancelled else { return }
                let target = Pairing(host: address.host, port: address.port, code: String(decoding: data, as: UTF8.self))
                guard (response as? HTTPURLResponse)?.statusCode == 200, target.valid else {
                    self?.message = "连接失败，请检查电脑地址和客户端版本"
                    return
                }
                self?.connect(target)
            } catch {
                if !Task.isCancelled { self?.message = "连接超时或电脑不可用，请检查局域网设置" }
            }
        }
    }

    func connect(_ destination: Pairing) {
        guard destination.valid else { return }
        disconnect()
        pairing = destination
        saveFailed = false
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let newSession = URLSession(configuration: config, delegate: PinnedBridge(destination), delegateQueue: nil)
        session = newSession
        message = "连接中…"
        worker = Task { [weak self] in
            var backoff = 1
            var stored = false
            while let self, !Task.isCancelled {
                let task = newSession.webSocketTask(with: destination.request("stream", socket: true))
                self.socket = task
                self.lastReceived = Date()
                task.resume()
                let watchdog = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        guard let self, !Task.isCancelled else { return }
                        if Date().timeIntervalSince(self.lastReceived) > 4 {
                            task.cancel(with: .goingAway, reason: nil)
                            return
                        }
                    }
                }
                do {
                    while !Task.isCancelled {
                        let item = try await task.receive()
                        try Task.checkCancellation()
                        guard case .string(let text) = item else { continue }
                        let data = Data(text.utf8)
                        let envelope = try self.decoder.decode(Envelope.self, from: data)
                        guard envelope.version == 1 else { throw URLError(.cannotParseResponse) }
                        self.lastReceived = Date()
                        switch envelope.type {
                        case "status":
                            let value = try self.decoder.decode(Status.self, from: data)
                            self.status = value
                            if !value.valid { self.frame = nil; self.traffic = nil }
                            if !stored {
                                self.saveFailed = !destination.save()
                                stored = true
                            }
                            backoff = 1
                        case "flightplan": self.plan = envelope.plan
                        case "traffic":
                            let value = try self.decoder.decode(Traffic.self, from: data)
                            self.traffic = value.timestamp == nil ? nil : value
                        case "telemetry": self.frame = try self.decoder.decode(Telemetry.self, from: data)
                        default: break
                        }
                    }
                } catch {
                    if !Task.isCancelled {
                        self.reset()
                        self.message = stored ? "通信中断，正在重连" : "未连接，请检查地址，或忘记电脑后重新连接"
                    }
                }
                watchdog.cancel()
                task.cancel(with: .goingAway, reason: nil)
                if Task.isCancelled { return }
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(8, backoff * 2)
            }
        }
    }
}
