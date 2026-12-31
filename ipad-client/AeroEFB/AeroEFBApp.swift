import SwiftUI

@main
struct AeroEFBApp: App {
    @StateObject private var bridge = Bridge()
    @StateObject private var chartFox = ChartFoxSession()
    var body: some Scene {
        WindowGroup {
            FlightDeck(bridge: bridge)
                .environmentObject(chartFox)
                .preferredColorScheme(.dark)
                .tint(.cyan)
        }
    }
}

private enum Panel: String, CaseIterable {
    case map = "地图", airports = "机场", charts = "航图"
    var icon: String {
        switch self {
        case .map: return "map"
        case .airports: return "airplane.departure"
        case .charts: return "doc.richtext"
        }
    }
}

struct FlightDeck: View {
    @ObservedObject var bridge: Bridge
    @State private var panel = Panel.map
    @State private var following = false
    @State private var orientation = Orientation.north
    @AppStorage("mapBasemap") private var basemap = MapBasemap.standard
    @State private var trail = true
    @State private var showTraffic = true
    @State private var nearby = 0
    @State private var pairing = false
    @State private var fit = 0
    @State private var airportCode = ""
    @State private var fullChart = false
    private var plane: Telemetry? { bridge.frame }
    private var route: Plan? { bridge.plan }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Instruments(frame: plane)
            Divider()
            GeometryReader { geo in
                let narrow = geo.size.width < 720
                let hasMap = panel == .map || (!narrow && !(panel == .charts && fullChart))
                HStack(spacing: 0) {
                    if !narrow { rail }
                    if hasMap { map }
                    if panel != .map {
                        Divider()
                        Group {
                            switch panel {
                            case .airports: airports
                            case .charts: chartPanel
                            case .map: EmptyView()
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .frame(width: hasMap ? (panel == .charts ? geo.size.width * 0.47 : 306) : nil)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if narrow {
                        Picker("页面", selection: $panel) {
                            ForEach(Panel.allCases, id: \.self) { Text($0.rawValue) }
                        }.pickerStyle(.segmented).padding(5).background(.ultraThinMaterial)
                    }
                }
            }
        }
        .background(Color(red: 0.04, green: 0.08, blue: 0.13))
        .sheet(isPresented: $pairing) { PairingView(bridge: bridge) }
        .onAppear { if bridge.pairing == nil { pairing = true } }
        .onChange(of: bridge.airport?.icao) { _, value in
            if value != nil { following = false; panel = .map }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "airplane.circle.fill").font(.title).foregroundStyle(.cyan)
            VStack(alignment: .leading) {
                Text(plane?.aircraft.callsign.nonblank ?? "AeroEFB").font(.headline)
                Text("仅供模拟飞行").font(.caption2).foregroundStyle(.secondary)
            }
            if bridge.status?.mode == "demo" { Text("DEMO · 加速").foregroundStyle(.orange).font(.caption.bold()) }
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    Text(plane?.aircraft.title ?? "")
                    Text(route?.routeTitle ?? "")
                    TimelineView(.periodic(from: .now, by: 1)) { Text($0.date.utc).monospacedDigit() }
                }.fixedSize()
                Text(route?.routeTitle ?? "").fixedSize()
                EmptyView()
            }
            Button { pairing = true } label: {
                Label(bridge.status?.label ?? bridge.message, systemImage: "wifi")
                    .lineLimit(2).font(.caption.bold()).foregroundStyle(plane == nil ? Color.orange : .cyan)
            }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var rail: some View {
        VStack(spacing: 18) {
            ForEach(Panel.allCases, id: \.self) { tab in
                Button { panel = panel == tab ? .map : tab } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.icon).font(.title2)
                        Text(tab.rawValue).font(.caption2)
                    }.frame(width: 56, height: 54)
                        .background(tab == panel ? Color.cyan.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 12))
                }.foregroundStyle(tab == panel ? Color.cyan : .secondary)
            }
            Spacer()
            Button { pairing = true } label: { Image(systemName: "gearshape").font(.title2) }
        }.padding(.horizontal, 6).padding(.vertical)
    }

    private var map: some View {
        MovingMap(frame: plane, plan: route, airport: bridge.airport, following: $following,
                  orientation: orientation, basemap: basemap, fitRequest: fit, showTrail: trail,
                  traffic: bridge.traffic, showTraffic: showTraffic, nearbyRequest: nearby)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    if let a = plane?.avionics { Text(a.fcu).foregroundStyle(.cyan).bold() }
                    if let nav = plane?.navigation {
                        Text("\(nav.ident)   \(nav.distanceNm, specifier: "%.1f") NM   \(nav.method)")
                            .foregroundStyle(.pink).bold()
                        Text("ETA   \(nav.eta)").monospacedDigit()
                    }
                    if let p = plane?.position {
                        Text("\(p.lat, specifier: "%.4f")°   \(p.lon, specifier: "%.4f")°")
                            .foregroundStyle(.cyan).monospacedDigit()
                    }
                    if let route {
                        Text(route.sourceLabel)
                        if route.trailingDiscontinuity == true {
                            Text("航路末尾中断").foregroundStyle(.orange)
                        }
                    }
                    if let error = bridge.status?.planError {
                        Text(error).foregroundStyle(.orange)
                    }
                    if let traffic = bridge.traffic, showTraffic {
                        Button("附近飞机 \(traffic.targets.count) · 近场") {
                            following = true
                            nearby += 1
                        }.foregroundStyle(.yellow)
                    }
                    if let layout = bridge.airport {
                        Button("\(layout.icao) · \(layout.source)   ×") { bridge.clearLayout() }
                    }
                    if plane == nil { Text(bridge.status?.label ?? bridge.message).foregroundStyle(.orange) }
                }.font(.caption).padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12)).padding()
            }
            .overlay(alignment: .bottomTrailing) {
                VStack(spacing: 12) {
                    Menu {
                        Picker("底图", selection: $basemap) {
                            Text("标准地图").tag(MapBasemap.standard)
                            Text("卫星地图").tag(MapBasemap.satellite)
                        }
                    } label: { Image(systemName: "square.3.layers.3d") }
                        .accessibilityLabel("切换底图")
                        .accessibilityValue(basemap == .satellite ? "卫星地图" : "标准地图")
                    Menu {
                        ForEach(Orientation.allCases, id: \.self) { mode in
                            Button(mode.rawValue) { orientation = mode; following = true }
                        }
                        Toggle("实际航迹", isOn: $trail)
                        Toggle("附近飞机（含 vPilot）", isOn: $showTraffic)
                    } label: { Image(systemName: "safari") }.accessibilityLabel("朝向、航迹和附近飞机")
                    Button { bridge.clearLayout(); following = false; fit += 1 } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }.disabled(route == nil).accessibilityLabel("全航路")
                    Button { following.toggle() } label: {
                        Image(systemName: following ? "location.fill" : "location")
                    }.accessibilityLabel("跟随飞机")
                }.font(.title2).buttonStyle(.bordered).padding(8)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14)).padding(.bottom, 32).padding(.trailing)
            }
    }

    private var chartPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("航图").font(.headline)
                Spacer()
                Button(fullChart ? "分屏" : "全屏") { fullChart.toggle() }
            }.padding(.horizontal).padding(.top, 10)
            ChartFoxLibrary(route: route, selectedAirport: bridge.airport?.icao)
                .padding(12)
        }
    }

    private var airports: some View {
        List {
            HStack {
                TextField("ICAO", text: $airportCode).autocorrectionDisabled().textInputAutocapitalization(.characters)
                Button("查看布局") { loadLayout(airportCode) }
            }
            if let route {
                Button("出发   \(route.origin)") { loadLayout(route.origin) }
                if !route.destination.isEmpty {
                    Button("到达   \(route.destination)") { loadLayout(route.destination) }
                }
            }
            if !bridge.layoutMessage.isEmpty { Text(bridge.layoutMessage).foregroundStyle(.orange) }
            if let airport = bridge.airport {
                Section("\(airport.icao) · \(airport.source)") {
                    if airport.source == "DEMO" {
                        Text("在线显示 OpenStreetMap，离线使用虚构示意图").foregroundStyle(.orange)
                    } else { Text(airport.name) }
                    ForEach(airport.frequencies.indices, id: \.self) { i in
                        let f = airport.frequencies[i]
                        Text("\(f.name)   \(f.mhz, specifier: "%.3f") MHz")
                    }
                    Button("隐藏布局") { bridge.clearLayout() }
                }
            }
        }.listStyle(.plain)
    }

    private func loadLayout(_ id: String) {
        following = false
        bridge.loadAirport(id)
    }
}

private extension String {
    var nonblank: String? { isEmpty ? nil : self }
}

private struct Instruments: View {
    let frame: Telemetry?
    @State private var indicated = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                item("IAS", frame?.speed.iasKt, "kt")
                item("TAS", frame?.speed.tasKt, "kt")
                item("GS", frame?.speed.gsKt, "kt")
                Button { indicated.toggle() } label: {
                    item(indicated ? "ALT IND" : "ALT MSL",
                         indicated ? frame?.position.indicatedFt : frame?.position.altitudeFt, "ft")
                }.buttonStyle(.plain)
                item("VS", frame?.speed.verticalFpm, "fpm")
                item("HDG", frame?.attitude.headingMagnetic, "°M")
                item("MACH", frame?.speed.mach, "", "%.2f")
                item("TRK", frame?.attitude.trackTrue, "°T")
                item("WIND", frame?.environment.windSpeedKt, "kt")
                item("WDIR", frame?.environment.windDirection, "°T")
                item("OAT", frame?.environment.temperatureC, "°C")
                item("AGL", frame?.position.aglFt, "ft")
            }
        }
    }

    private func item(_ title: String, _ value: Double?, _ unit: String, _ format: String = "%.0f") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2.bold()).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.map { String(format: format, $0) } ?? "—").font(.title3.bold()).monospacedDigit()
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
        }.frame(minWidth: 84, alignment: .leading).padding(10)
    }
}

private struct PairingView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var bridge: Bridge
    @StateObject private var discovery = Discovery()
    @State private var ip = ""
    @State private var port = "8380"
    @State private var code = ""
    private var destination: Pairing {
        Pairing(host: ip.trimmingCharacters(in: .whitespacesAndNewlines), port: Int(port) ?? 0,
                code: code.filter { !$0.isWhitespace }.uppercased())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("同一局域网内的电脑") {
                    if discovery.hosts.isEmpty { Text("搜索中… 也可以手动输入 IP").foregroundStyle(.secondary) }
                    ForEach(discovery.hosts) { host in
                        Button("\(host.id)   \(host.ip)") { ip = host.ip; port = String(host.port) }
                    }
                }
                Section("Windows Bridge") {
                    TextField("电脑私网 IPv4", text: $ip).keyboardType(.decimalPad)
                    TextField("端口", text: $port).keyboardType(.numberPad)
                    SecureField("控制台显示的 40 位配对码", text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button("连接并记住此电脑") { bridge.connect(destination) }.disabled(!destination.valid)
                    Text(bridge.status?.label ?? bridge.message)
                    if bridge.saveFailed { Text("未能保存配对码").foregroundStyle(.orange) }
                    if bridge.pairing != nil {
                        Button("断开并忘记电脑", role: .destructive) {
                            bridge.disconnect()
                            Pairing.forget()
                            code = ""
                        }
                    }
                }
                Text("请在 Windows 上以 --lan 加电脑的私网 IPv4 启动 Bridge，并允许本地网络访问。仅供模拟飞行。")
            }
            .navigationTitle("连接 AeroEFB")
            .toolbar { Button("完成") { dismiss() } }
            .onAppear {
                if let previous = bridge.pairing {
                    ip = previous.host
                    port = String(previous.port)
                    code = previous.code
                }
                discovery.start()
            }
            .onDisappear { discovery.stop() }
        }
    }
}
