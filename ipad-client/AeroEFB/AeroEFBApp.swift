import SwiftUI

@main
struct AeroEFBApp: App {
    @StateObject private var bridge = Bridge()
    var body: some Scene {
        WindowGroup {
            FlightDeck(bridge: bridge)
                .preferredColorScheme(.dark)
                .tint(.cyan)
        }
    }
}

private enum Panel: String, CaseIterable {
    case map = "地图", route = "航路", airports = "机场", charts = "航图"
    var icon: String {
        switch self {
        case .map: return "map"
        case .route: return "point.topleft.down.to.point.bottomright.curvepath"
        case .airports: return "airplane.departure"
        case .charts: return "doc.richtext"
        }
    }
}

struct FlightDeck: View {
    @ObservedObject var bridge: Bridge
    @State private var panel = Panel.map
    @State private var following = true
    @State private var orientation = Orientation.north
    @State private var trail = true
    @State private var showTraffic = true
    @State private var nearby = 0
    @State private var pairing = false
    @State private var fit = 0
    @State private var selection: Plan.Fix?
    @State private var airportCode = ""
    @State private var fullChart = false
    private var plane: Telemetry? { bridge.frame }
    private var route: Plan? { bridge.plan }

    var body: some View {
        VStack(spacing: 0) {
            header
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
                            case .route: legs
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
            Divider()
            Instruments(frame: plane)
        }
        .background(Color(red: 0.04, green: 0.08, blue: 0.13))
        .sheet(isPresented: $pairing) { PairingView(bridge: bridge) }
        .onAppear { if bridge.pairing == nil { pairing = true } }
        .onChange(of: bridge.airport?.icao) { _, value in
            if value != nil { following = false; selection = nil; panel = .map }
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
                  orientation: orientation, fitRequest: fit, centerFix: selection, showTrail: trail,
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
                    if let plan = route { Text(plan.sourceLabel) }
                    if let traffic = bridge.traffic, showTraffic {
                        Button("附近飞机 \(traffic.targets.count) · 近场") {
                            selection = nil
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
                        ForEach(Orientation.allCases, id: \.self) { mode in
                            Button(mode.rawValue) { orientation = mode; following = true; selection = nil }
                        }
                        Toggle("实际航迹", isOn: $trail)
                        Toggle("附近飞机（含 vPilot）", isOn: $showTraffic)
                    } label: { Image(systemName: "safari") }.accessibilityLabel("朝向、航迹和附近飞机")
                    Button { bridge.clearLayout(); following = false; selection = nil; fit += 1 } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }.disabled(route == nil).accessibilityLabel("全航路")
                    Button { following.toggle(); selection = nil } label: {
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
            Charts()
        }
    }

    private var legs: some View {
        List {
            if let a = plane?.avionics {
                Section("机载数据 · \(a.source)") {
                    Text(a.fcu).foregroundStyle(.cyan).bold()
                    Text("航电 · " + a.routeLabel)
                    if a.departureIcao != nil || a.arrivalIcao != nil {
                        Text("\(a.departureIcao ?? "—") → \(a.arrivalIcao ?? "—")")
                    }
                    if a.holdActive == true { Text("HOLD").foregroundStyle(.orange) }
                    if let n = plane?.navigation {
                        Text("\(n.method == "DIR EST" ? "直飞目标" : "下一航点")   \(n.ident) · \(n.method == "TRACK EST" ? "航迹推算" : "推算")")
                            .foregroundStyle(.pink)
                    }
                    if let mhz = a.ilsMhz {
                        Text("ILS   \(mhz, specifier: "%.2f") MHz \(a.autoTune ? "AUTO" : "")")
                    }
                    Text(a.approachModes)
                    if a.checkProcedures == true {
                        Text("机载跑道航向或进近类型变化，请核对程序").foregroundStyle(.orange)
                    }
                    Text("FMGS 序号   \(a.from) → \(a.to)")
                    if let distance = a.planDistanceNm {
                        Text("机载计划距离   \(distance, specifier: "%.1f") NM")
                    }
                }
            }
            if let error = bridge.status?.planError { Text(error).foregroundStyle(.orange) }
            if let route {
                Section("\(route.routeTitle) · \(route.sourceLabel)") {
                    if let runway = route.departureRunway { Text("起飞跑道   \(runway)") }
                    if let runway = route.arrivalRunway { Text("到达跑道   \(runway)") }
                    if let sid = route.sid { Text("离场   \(sid)") }
                    if let star = route.star { Text("到达   \(star)") }
                    if let approach = route.approach { Text("进近   \(approach)") }
                    if let legs = route.reportedLegs {
                        DisclosureGroup("航电返回的航路段 · \(legs.count)") {
                            Text(legs.isEmpty ? "未返回中间航点" : legs.joined(separator: " → "))
                        }
                    }
                    if let changes = route.procedureChanges, !changes.isEmpty {
                        Text("计划变化 · " + changes.joined(separator: " · ")).foregroundStyle(.orange)
                    }
                    if let cruise = route.cruise?.nonblank { Text("巡航   \(cruise) ft") }
                    if let alternate = route.alternate?.nonblank { Text("备降   \(alternate)") }
                    if let cycle = route.airac?.nonblank { Text("AIRAC   \(cycle)") }
                }
                ForEach(route.waypoints.indices, id: \.self) { i in
                    let fix = route.waypoints[i]
                    let active = i == plane?.navigation?.index
                    Button {
                        bridge.clearLayout()
                        selection = fix
                        following = false
                        panel = .map
                    } label: {
                        VStack(alignment: .leading) {
                            if fix.breakBefore && route.endpointsOnly != true { Text("// 航路中断").font(.caption).foregroundStyle(.orange) }
                            HStack {
                                Label(fix.ident, systemImage: active ? "diamond.fill" : "diamond")
                                    .strikethrough(plane?.navigation?.method == "DIR EST" && i > 0 && i < (plane?.navigation?.index ?? 0))
                                Spacer()
                                if let segment = fix.segment { Text(segment).font(.caption).foregroundStyle(.secondary) }
                            }
                            Text("\(fix.lat, specifier: "%.4f")°   \(fix.lon, specifier: "%.4f")°").font(.caption)
                        }
                    }.foregroundStyle(active ? Color.pink : .primary)
                }
                if route.trailingDiscontinuity == true {
                    Text("// 航路中断").font(.caption).foregroundStyle(.orange)
                }
            } else { Text("等待 MSFS、PLN 或 SimBrief 航路") }
        }.listStyle(.plain)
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
        selection = nil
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
