import SwiftUI
import Foundation
import Darwin

final class Discovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    struct Host: Identifiable {
        let id: String
        let ip: String
        let port: Int
    }
    @Published var hosts: [Host] = []
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    func start() {
        browser.delegate = self
        browser.searchForServices(ofType: "_aeroefb._tcp.", inDomain: "local.")
    }
    func stop() {
        browser.stop()
        services.forEach { $0.stop() }
        services.removeAll()
        hosts.removeAll()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 6)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0.name == service.name }
        hosts.removeAll { $0.id == service.name }
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        for bytes in sender.addresses ?? [] where bytes.count >= MemoryLayout<sockaddr_in>.size {
            let address = bytes.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            guard address.sin_family == sa_family_t(AF_INET) else { continue }
            var ip = address.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &ip, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            hosts.removeAll { $0.id == sender.name }
            hosts.append(.init(id: sender.name, ip: String(cString: buffer), port: sender.port))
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
    @Published private(set) var airport: Airport?
    @Published private(set) var message = "请连接 Windows Bridge"
    @Published private(set) var layoutMessage = ""
    @Published private(set) var saveFailed = false
    private(set) var pairing: Pairing?
    private var worker: Task<Void, Never>?
    private var lookup: Task<Void, Never>?
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var lastReceived = Date.distantPast
    private let decoder = JSONDecoder()

    init() {
        if let stored = Pairing.saved() { connect(stored) }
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
        clearLayout()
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
                            if !value.connected && self.airport != nil { self.clearLayout() }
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
                        self.message = stored ? "通信中断，正在重连" : "未连接，请核对 IP 和配对码"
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

    func clearLayout() {
        lookup?.cancel()
        airport = nil
        layoutMessage = ""
    }

    func loadAirport(_ code: String) {
        clearLayout()
        let id = code.uppercased()
        guard id.count == 4, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let pairing, let session else { layoutMessage = "请连接 Bridge 并输入四位 ICAO"; return }
        layoutMessage = "读取 \(id)…"
        lookup = Task {
            do {
                let (data, response) = try await session.data(for: pairing.request("airports/\(id)/layout"))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.resourceUnavailable) }
                let result = try await Task.detached { try JSONDecoder().decode(Airport.self, from: data) }.value
                try Task.checkCancellation()
                airport = result
                layoutMessage = ""
            } catch {
                if !Task.isCancelled { layoutMessage = "\(id) 暂无机场数据" }
            }
        }
    }
}
