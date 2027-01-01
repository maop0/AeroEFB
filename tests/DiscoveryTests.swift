@main
struct DiscoveryTests {
    static func main() {
        let name = "AeroEFB-ThinkBook16p"
        let ip = "192.168.31.239"
        var services: [String: BridgeHost] = [:]
        for index in 1...6 {
            let alias = "\(name)(\(index))"
            services[alias] = BridgeHost(name: alias, ip: ip, port: 8380)
        }
        services[name] = BridgeHost(name: name, ip: ip, port: 8380)
        let hosts = BridgeHost.unique(services)
        precondition(hosts.map(\.name) == [name])

        services[name] = nil
        precondition(BridgeHost.unique(services).map(\.id) == hosts.map(\.id))

        services["Other"] = BridgeHost(name: "Other", ip: "192.168.31.240", port: 8380)
        services["Second"] = BridgeHost(name: "Second", ip: ip, port: 8381)
        precondition(BridgeHost.unique(services).count == 3)
        for index in 1...6 { services["\(name)(\(index))"] = nil }
        precondition(BridgeHost.unique(services).map(\.name) == ["Other", "Second"])
    }
}
