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
    case map = "地图", charts = "机场航图"
    var icon: String {
        switch self {
        case .map: return "map"
        case .charts: return "doc.richtext"
        }
    }
}

struct FlightDeck: View {
    @ObservedObject var bridge: Bridge
    @State private var panel = Panel.map
    @State private var following = false
    @AppStorage("mapOrientation") private var orientation = Orientation.north
    @AppStorage("mapBasemap") private var basemap = MapBasemap.standard
    @AppStorage("mapTrail") private var trail = true
    @AppStorage("mapTraffic") private var showTraffic = true
    @State private var nearby = 0
    @AppStorage("showInstruments") private var showInstruments = true
    @AppStorage("indicatedAltitude") private var indicated = false
    @State private var showingSettings = false
    @State private var fit = 0
    @State private var fullChart = false
    private var plane: Telemetry? { bridge.frame }
    private var route: Plan? { bridge.plan }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if showInstruments {
                Instruments(frame: plane, indicated: $indicated)
                Divider()
            }
            GeometryReader { geo in
                let narrow = geo.size.width < 720
                let hasMap = panel == .map || (!narrow && !fullChart)
                HStack(spacing: 0) {
                    if !narrow { rail }
                    if hasMap { map }
                    if panel == .charts {
                        if hasMap { Divider() }
                        chartPanel
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .frame(width: hasMap ? geo.size.width * 0.47 : nil)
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
        .disabled(showingSettings)
        .accessibilityHidden(showingSettings)
        .overlay {
            if showingSettings {
                SettingsPage(bridge: bridge, basemap: $basemap, orientation: $orientation,
                             trail: $trail, showTraffic: $showTraffic,
                             showInstruments: $showInstruments, indicated: $indicated) {
                    showingSettings = false
                }
            }
        }
        .onAppear { if bridge.pairing == nil { showingSettings = true } }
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
            Button { showingSettings = true } label: {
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
            Button { showingSettings = true } label: { Image(systemName: "gearshape").font(.title2) }
                .accessibilityLabel("设置")
        }.padding(.horizontal, 6).padding(.vertical)
    }

    private var map: some View {
        MovingMap(frame: plane, plan: route, following: $following,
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
                    Button { following = false; fit += 1 } label: {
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
                Text(Panel.charts.rawValue).font(.headline)
                Spacer()
                Button(fullChart ? "分屏" : "全屏") { fullChart.toggle() }
            }.padding(.horizontal).padding(.top, 10)
            ChartFoxLibrary(route: route)
                .padding(12)
        }
    }
}

private extension String {
    var nonblank: String? { isEmpty ? nil : self }
}

private struct Instruments: View {
    let frame: Telemetry?
    @Binding var indicated: Bool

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

private struct SettingsPage: View {
    @ObservedObject var bridge: Bridge
    @Binding var basemap: MapBasemap
    @Binding var orientation: Orientation
    @Binding var trail: Bool
    @Binding var showTraffic: Bool
    @Binding var showInstruments: Bool
    @Binding var indicated: Bool
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("设置", systemImage: "gearshape").font(.title2.bold())
                Spacer()
                Button("完成", action: close).buttonStyle(.borderedProminent)
                    .foregroundStyle(.black).keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            GeometryReader { geometry in
                let wide = geometry.size.width >= 800 && !typeSize.isAccessibilitySize
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                                  : AnyLayout(VStackLayout(spacing: 20))
                ScrollView {
                    layout {
                        BridgeSettings(bridge: bridge)
                            .frame(maxWidth: .infinity)
                        preferences.frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: 1100)
                    .padding(wide ? 28 : 16)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Color(red: 0.04, green: 0.08, blue: 0.13).ignoresSafeArea())
    }

    private var preferences: some View {
        VStack(spacing: 20) {
            GroupBox {
                VStack(spacing: 12) {
                    LabeledContent("底图") {
                        Picker("底图", selection: $basemap) {
                            Text("标准地图").tag(MapBasemap.standard)
                            Text("卫星地图").tag(MapBasemap.satellite)
                        }.labelsHidden()
                    }
                    Divider()
                    LabeledContent("地图朝向") {
                        Picker("地图朝向", selection: $orientation) {
                            ForEach(Orientation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden()
                    }
                    Divider()
                    Toggle("实际航迹", isOn: $trail)
                    Divider()
                    Toggle("附近飞机（含 vPilot）", isOn: $showTraffic)
                }.pickerStyle(.menu).padding(.top, 10)
            } label: {
                Label("地图", systemImage: "map").foregroundStyle(.cyan)
            }
            GroupBox {
                VStack(spacing: 12) {
                    Toggle("显示仪表栏", isOn: $showInstruments)
                    Divider()
                    LabeledContent("高度读数") {
                        Picker("高度读数", selection: $indicated) {
                            Text("海拔高度 (MSL)").tag(false)
                            Text("指示高度 (IND)").tag(true)
                        }.pickerStyle(.menu).disabled(!showInstruments).labelsHidden()
                    }
                }.padding(.top, 10)
            } label: {
                Label("飞行仪表", systemImage: "gauge.with.dots.needle.50percent").foregroundStyle(.cyan)
            }
        }
    }
}

private struct BridgeSettings: View {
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
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                Text(bridge.status?.label ?? bridge.message)
                    .font(.subheadline).foregroundStyle(.secondary)
                Divider()
                Text("同一局域网内的电脑").font(.headline)
                if discovery.hosts.isEmpty {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("搜索中… 也可以手动输入 IP").foregroundStyle(.secondary)
                    }
                }
                ForEach(discovery.hosts) { host in
                    Button("\(host.id)   \(host.ip)") { ip = host.ip; port = String(host.port) }
                }
                Divider()
                LabeledContent("IP 地址") {
                    TextField("电脑私网 IPv4", text: $ip).keyboardType(.decimalPad)
                }
                LabeledContent("端口") {
                    TextField("端口", text: $port).keyboardType(.numberPad)
                }
                LabeledContent("配对码") {
                    SecureField("控制台显示的 40 位配对码", text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                }
                Button { bridge.connect(destination) } label: {
                    Text("连接并记住此电脑").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).disabled(!destination.valid)
                if bridge.saveFailed { Text("未能保存配对码").foregroundStyle(.orange) }
                if bridge.pairing != nil {
                    Button("断开并忘记电脑", role: .destructive) {
                        bridge.disconnect()
                        Pairing.forget()
                        code = ""
                    }
                }
                Text("在 Windows 上用 --lan 和电脑的私网 IPv4 地址启动 Bridge，并允许本地网络访问。仅供模拟飞行。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .textFieldStyle(.roundedBorder)
            .padding(.top, 10)
        } label: {
            Label("Windows Bridge", systemImage: "desktopcomputer").foregroundStyle(.cyan)
        }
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
