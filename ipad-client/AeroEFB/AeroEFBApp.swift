import SwiftUI

private enum Appearance: String, CaseIterable {
    case system = "跟随系统", light = "浅色", dark = "深色"

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@main
struct AeroEFBApp: App {
    @AppStorage("appearance") private var appearance = Appearance.system
    @StateObject private var bridge = Bridge()
    @StateObject private var chartFox = ChartFoxSession()
    var body: some Scene {
        WindowGroup {
            FlightDeck(bridge: bridge)
                .environmentObject(bridge)
                .environmentObject(chartFox)
                .preferredColorScheme(appearance.scheme)
        }
    }
}

private enum Panel: String, CaseIterable {
    case map = "地图", charts = "机场航图", settings = "设置"
    var icon: String {
        switch self {
        case .map: return "map"
        case .charts: return "doc.richtext"
        case .settings: return "gearshape"
        }
    }
}

struct FlightDeck: View {
    @ObservedObject var bridge: Bridge
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var panel: Panel
    @State private var openedPanels: Set<Panel>
    @State private var following = false
    @AppStorage("mapOrientation") private var orientation = Orientation.north
    @AppStorage("mapBasemap") private var basemap = MapBasemap.standard
    @AppStorage("mapTrail") private var trail = true
    @AppStorage("mapTraffic") private var showTraffic = true
    @State private var nearby = 0
    @AppStorage("showInstruments") private var showInstruments = true
    @AppStorage("indicatedAltitude") private var indicated = false
    @State private var fit = 0
    private var plane: Telemetry? { bridge.frame }
    private var route: Plan? { bridge.plan }

    init(bridge: Bridge) {
        self.bridge = bridge
        let initialPanel: Panel = bridge.pairing == nil ? .settings : .map
        _panel = State(initialValue: initialPanel)
        _openedPanels = State(initialValue: [initialPanel])
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            let compact = sizeClass == .compact
            let layout = compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                if !compact {
                    navigation(compact: false)
                    Divider()
                }
                ZStack {
                    ForEach(Panel.allCases, id: \.self) { tab in
                        // Keep each opened page mounted to preserve its view state.
                        if openedPanels.contains(tab) {
                            let isVisible = panel == tab
                            page(tab, isVisible: isVisible)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .opacity(isVisible ? 1 : 0)
                                .allowsHitTesting(isVisible)
                                .accessibilityHidden(!isVisible)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if compact {
                    Divider()
                    navigation(compact: true)
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    @ViewBuilder private func page(_ tab: Panel, isVisible: Bool) -> some View {
        switch tab {
        case .map:
            map(isVisible: isVisible)
        case .charts:
            ChartFoxLibrary(route: route, plane: isVisible ? plane : nil, isVisible: isVisible).padding(12)
        case .settings:
            SettingsPage(bridge: bridge, basemap: $basemap, orientation: $orientation,
                         trail: $trail, showTraffic: $showTraffic,
                         showInstruments: $showInstruments, indicated: $indicated, isVisible: isVisible)
        }
    }

    private func select(_ tab: Panel) {
        openedPanels.insert(tab)
        panel = tab
    }

    private var header: some View {
        Group {
            if showInstruments {
                ViewThatFits(in: .horizontal) {
                    headerRow(inlineInstruments: true)
                    headerRow(inlineInstruments: true, compactDetails: true)
                    VStack(spacing: 8) {
                        headerRow(inlineInstruments: false, compactDetails: true)
                        ViewThatFits(in: .horizontal) {
                            instruments.grid(columns: 8)
                            instruments.grid(columns: 4)
                            ScrollView(.horizontal) {
                                instruments.grid(columns: 4)
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                headerRow(inlineInstruments: false)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(.bar)
    }

    private var instruments: Instruments {
        Instruments(frame: plane, indicated: $indicated)
    }

    private func headerRow(inlineInstruments: Bool, compactDetails: Bool = false) -> some View {
        let connected = bridge.status != nil
        return HStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "airplane.circle.fill").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text(plane?.aircraft.callsign.nonblank ?? "AeroEFB").font(.headline)
                    if bridge.status?.mode == "demo" {
                        Text("DEMO · 加速").foregroundStyle(.orange).font(.caption.bold())
                    }
                }.lineLimit(1)
            }
            if inlineInstruments {
                instruments
                    .padding(.horizontal, compactDetails ? 4 : 16)
            } else {
                Spacer(minLength: 0)
            }
            if compactDetails {
                headerDetails.frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .trailing)
            } else {
                headerDetails
            }
            Button { select(.settings) } label: {
                Label(connected ? "已连接" : "未连接", systemImage: connected ? "wifi" : "wifi.slash")
                    .font(.caption.bold())
                    .fixedSize()
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.quaternary, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .tint(connected ? Color.green : .secondary)
            .accessibilityHint("打开连接设置")
        }
    }

    private var headerDetails: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                if let title = plane?.aircraft.title.nonblank { Text(title) }
                if let route { Text(route.routeTitle) }
                clock
            }.fixedSize()
            if let route { Text(route.routeTitle).fixedSize() }
            clock.fixedSize()
            EmptyView()
        }
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { Text($0.date.utc).monospacedDigit() }
    }

    private func navigation(compact: Bool) -> some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            ForEach(Panel.allCases, id: \.self) { tab in
                let selected = tab == panel
                if !compact && tab == .settings { Spacer(minLength: 0) }
                Button { select(tab) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon).font(.title3)
                            .symbolVariant(selected ? .fill : .none)
                        Text(tab.rawValue).font(.caption.weight(selected ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity, minHeight: compact ? 50 : 62)
                    .background(selected ? Color.accentColor.opacity(0.13) : .clear,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(compact ? 6 : 8)
        .frame(width: compact ? nil : 84)
        .background(.bar)
    }

    private func map(isVisible: Bool) -> some View {
        MovingMap(frame: plane, plan: route, following: $following,
                  orientation: orientation, basemap: basemap, fitRequest: fit, showTrail: trail,
                  traffic: bridge.traffic, showTraffic: showTraffic, nearbyRequest: nearby, isVisible: isVisible)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    if let a = plane?.avionics { Text(a.fcu).foregroundStyle(.tint).bold() }
                    if let nav = plane?.navigation {
                        Text("\(nav.ident)   \(nav.distanceNm, specifier: "%.1f") NM   \(nav.method)")
                            .foregroundStyle(.pink).bold()
                        Text("ETA   \(nav.eta)").monospacedDigit()
                    }
                    if let p = plane?.position {
                        Text("\(p.lat, specifier: "%.4f")°   \(p.lon, specifier: "%.4f")°")
                            .foregroundStyle(.tint).monospacedDigit()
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
                        }.foregroundStyle(.primary).buttonStyle(.bordered).controlSize(.large)
                    }
                    if plane == nil { Text(bridge.status?.label ?? bridge.message).foregroundStyle(.orange) }
                }.font(.subheadline).padding(14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.trailing, 72).padding(12)
            }
            .overlay(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    Menu {
                        Picker("底图", selection: $basemap) {
                            Text("标准地图").tag(MapBasemap.standard)
                            Text("卫星地图").tag(MapBasemap.satellite)
                        }
                    } label: { Image(systemName: "square.3.layers.3d").frame(width: 48, height: 48).contentShape(Rectangle()) }
                        .accessibilityLabel("切换底图")
                        .accessibilityValue(basemap == .satellite ? "卫星地图" : "标准地图")
                    Menu {
                        ForEach(Orientation.allCases, id: \.self) { mode in
                            Button(mode.rawValue) { orientation = mode; following = true }
                        }
                        Toggle("实际航迹", isOn: $trail)
                        Toggle("附近飞机（含 vPilot）", isOn: $showTraffic)
                    } label: { Image(systemName: "safari").frame(width: 48, height: 48).contentShape(Rectangle()) }.accessibilityLabel("朝向、航迹和附近飞机")
                    Button { following = false; fit += 1 } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 48, height: 48).contentShape(Rectangle())
                    }.disabled(route == nil).accessibilityLabel("全航路")
                    Button { following.toggle() } label: {
                        Image(systemName: following ? "location.fill" : "location").frame(width: 48, height: 48).contentShape(Rectangle())
                    }.accessibilityLabel("跟随飞机")
                    .accessibilityValue(following ? "已开启" : "已关闭")
                }
                .font(.title3.weight(.medium)).buttonStyle(.borderless)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                .padding(.bottom, 32).padding(.trailing, 12)
            }
    }
}

private extension String {
    var nonblank: String? { isEmpty ? nil : self }
}

private struct Instruments: View {
    private struct Reading {
        let title: String
        let value: Double?
        let unit: String
        var format = "%.0f"
        var action: (() -> Void)?
    }

    let frame: Telemetry?
    @Binding var indicated: Bool

    var body: some View {
        grid(columns: 8)
    }

    func grid(columns: Int) -> some View {
        let readings: [Reading] = [
            .init(title: "IAS", value: frame?.speed.iasKt, unit: "kt"),
            .init(title: "TAS", value: frame?.speed.tasKt, unit: "kt"),
            .init(title: "GS", value: frame?.speed.gsKt, unit: "kt"),
            .init(title: indicated ? "ALT IND" : "ALT MSL",
                  value: indicated ? frame?.position.indicatedFt : frame?.position.altitudeFt,
                  unit: "ft", action: { indicated.toggle() }),
            .init(title: "VS", value: frame?.speed.verticalFpm, unit: "fpm"),
            .init(title: "HDG", value: frame?.attitude.headingMagnetic, unit: "°M"),
            .init(title: "MACH", value: frame?.speed.mach, unit: "", format: "%.2f"),
            .init(title: "TRK", value: frame?.attitude.trackTrue, unit: "°T")
        ]
        return InstrumentGrid(columns: columns) {
            ForEach(readings, id: \.title) { reading in
                if let action = reading.action {
                    Button(action: action) { item(reading) }.buttonStyle(.plain)
                } else {
                    item(reading)
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private func item(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text(reading.title)
                if reading.action != nil { Image(systemName: "arrow.triangle.2.circlepath") }
            }
            .font(.caption2.bold())
            .foregroundStyle(reading.action == nil ? Color.secondary : .accentColor)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(reading.value.map { String(format: reading.format, $0) } ?? "—")
                    .font(.system(.headline, design: .rounded)).monospacedDigit()
                if !reading.unit.isEmpty { Text(reading.unit).font(.caption2).foregroundStyle(.secondary) }
            }
        }.frame(minHeight: 44).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

private struct InstrumentGrid: Layout {
    let columns: Int
    private let columnSpacing: CGFloat = 10
    private let rowSpacing: CGFloat = 6

    struct Cache {
        var columnWidths: [CGFloat]
        var rowHeights: [CGFloat]
    }

    func makeCache(subviews: Subviews) -> Cache {
        var widths = Array(repeating: CGFloat.zero, count: columns)
        var heights = Array(repeating: CGFloat.zero, count: (subviews.count + columns - 1) / columns)
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let column = index % columns
            let row = index / columns
            widths[column] = max(widths[column], size.width)
            heights[row] = max(heights[row], size.height)
        }
        return Cache(columnWidths: widths, rowHeights: heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let minimumWidth = cache.columnWidths.reduce(0, +) + columnSpacing * CGFloat(columns - 1)
        let proposedWidth = proposal.width ?? minimumWidth
        let height = cache.rowHeights.reduce(0, +) + rowSpacing * CGFloat(max(0, cache.rowHeights.count - 1))
        return CGSize(width: proposedWidth.isFinite ? max(minimumWidth, proposedWidth) : minimumWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var availableWidth = bounds.width - columnSpacing * CGFloat(columns - 1)
        var widths = cache.columnWidths
        // Reserve room for long readings before sharing the remaining width equally.
        for (offset, column) in widths.indices.sorted(by: { widths[$0] > widths[$1] }).enumerated() {
            widths[column] = max(widths[column], availableWidth / CGFloat(columns - offset))
            availableWidth -= widths[column]
        }

        var y = bounds.minY
        for (row, height) in cache.rowHeights.enumerated() {
            var x = bounds.minX
            for column in widths.indices {
                let index = row * columns + column
                guard index < subviews.count else { break }
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .unspecified)
                x += widths[column] + columnSpacing
            }
            y += height + rowSpacing
        }
    }
}

private struct SettingsPage: View {
    @AppStorage("appearance") private var appearance = Appearance.system
    @ObservedObject var bridge: Bridge
    @Binding var basemap: MapBasemap
    @Binding var orientation: Orientation
    @Binding var trail: Bool
    @Binding var showTraffic: Bool
    @Binding var showInstruments: Bool
    @Binding var indicated: Bool
    let isVisible: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 740 && !typeSize.isAccessibilitySize
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                                  : AnyLayout(VStackLayout(spacing: 20))
                ScrollView {
                    layout {
                        BridgeSettings(bridge: bridge, isVisible: isVisible)
                            .frame(maxWidth: .infinity)
                        preferences.frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: 1100)
                    .padding(wide ? 28 : 16)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var preferences: some View {
        VStack(spacing: 20) {
            GroupBox {
                Picker("外观", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).padding(.top, 10)
            } label: {
                Label("外观", systemImage: "circle.lefthalf.filled").foregroundStyle(.tint)
            }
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
                Label("地图", systemImage: "map").foregroundStyle(.tint)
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
                Label("飞行仪表", systemImage: "gauge.with.dots.needle.50percent").foregroundStyle(.tint)
            }
        }
    }
}

private struct BridgeSettings: View {
    private enum Field: Hashable {
        case ip, port
    }

    @ObservedObject var bridge: Bridge
    let isVisible: Bool
    @StateObject private var discovery = Discovery()
    @State private var ip = ""
    @State private var port = "8380"
    @FocusState private var focusedField: Field?
    private var destination: Pairing {
        Pairing(host: ip.trimmingCharacters(in: .whitespacesAndNewlines), port: Int(port) ?? 0,
                code: "")
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                Label(bridge.status?.label ?? bridge.message,
                      systemImage: bridge.status == nil ? "wifi.slash" : "checkmark.circle.fill")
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
                    Button {
                        ip = host.ip
                        port = String(host.port)
                        bridge.requestAccess(Pairing(host: host.ip, port: host.port, code: ""))
                    } label: {
                        HStack {
                            Image(systemName: "desktopcomputer").font(.title2)
                            VStack(alignment: .leading) {
                                Text(host.name).font(.headline)
                                Text(host.ip).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.right.circle.fill").font(.title2)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
                Divider()
                LabeledContent("IP 地址") {
                    TextField("电脑私网 IPv4", text: $ip).keyboardType(.decimalPad)
                        .focused($focusedField, equals: .ip)
                }
                LabeledContent("端口") {
                    TextField("端口", text: $port).keyboardType(.numberPad)
                        .focused($focusedField, equals: .port)
                }
                Button { bridge.requestAccess(destination) } label: {
                    Text("连接并记住此电脑").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!destination.validAddress)
                if bridge.saveFailed { Text("未能保存连接信息").foregroundStyle(.orange) }
                if bridge.pairing != nil {
                    Button("断开并忘记电脑", role: .destructive) {
                        bridge.disconnect()
                        Pairing.forget()
                    }
                }
                Text("打开 Windows 客户端，在同一局域网内点选电脑即可连接。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .textFieldStyle(.roundedBorder)
            .padding(.top, 10)
        } label: {
            Label("Windows Bridge", systemImage: "desktopcomputer").foregroundStyle(.tint)
        }
        .onChange(of: isVisible) { _, visible in
            if !visible { focusedField = nil }
        }
        .onAppear {
            if let previous = bridge.pairing {
                ip = previous.host
                port = String(previous.port)
            }
            discovery.start()
        }
        .onDisappear { discovery.stop() }
    }
}
