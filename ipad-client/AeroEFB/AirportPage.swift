import SwiftUI

struct AirportPage: View {
    let route: Plan?
    let isVisible: Bool
    @Binding var selection: String?
    let showMap: (Double, Double) -> Void
    @AppStorage("airports.last") private var last = ""
    @State private var input = ""
    @State private var submitted: String?
    @State private var results: [Airport] = []
    @State private var details: Airport.Details?
    @State private var loading = false
    @State private var message: String?
    @FocusState private var focused: Bool

    private var shortcuts: [(label: String, code: String)] {
        let choices = [("出发", route?.origin), ("到达", route?.destination), ("备降", route?.alternate)]
        return choices.compactMap { label, code in
            guard let code, !code.isEmpty else { return nil }
            return (label, code.uppercased())
        }
    }
    private var query: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var current: String { last.isEmpty ? shortcuts.first?.code ?? "" : last }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("机场代码、名称或城市，如 ZUCK、HKG", text: $input)
                    .textFieldStyle(.plain).autocorrectionDisabled().textInputAutocapitalization(.characters)
                    .focused($focused).submitLabel(.search)
                    .onSubmit {
                        if loading { submitted = query }
                        else if let match = results.first { choose(match.id) }
                    }
                if !input.isEmpty {
                    Button { input = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("清除搜索")
                }
            }
            .padding(.leading, 14).frame(minHeight: 46)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            if !shortcuts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(shortcuts, id: \.label) { item in
                            Button("\(item.label) \(item.code)") { choose(item.code) }
                                .tint(item.code == current ? Color.accentColor : .secondary)
                        }
                    }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
            Group {
                if loading {
                    ProgressView("正在读取本地机场资料…")
                } else if let message {
                    ContentUnavailableView(message, systemImage: "airplane.circle")
                } else if !query.isEmpty {
                    matches
                } else if let details {
                    information(details).id(details.airport.id)
                } else {
                    ContentUnavailableView("选择机场", systemImage: "airplane.circle",
                                           description: Text("输入机场代码、名称或城市，或轻点地图上的机场标记。"))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Link("OurAirports", destination: URL(string: "https://ourairports.com/data/")!)
                Text("离线数据 · 仅供模拟飞行").foregroundStyle(.secondary)
                Spacer()
            }.font(.caption)
        }
        .frame(maxWidth: 960)
        .onChange(of: isVisible) { _, visible in if !visible { focused = false } }
        .onChange(of: selection, initial: true) { _, value in
            if let value { choose(value); selection = nil }
        }
        .task(id: [query, current]) { await lookup() }
    }

    private func choose(_ code: String) {
        focused = false
        input = ""
        last = code
    }

    private func lookup() async {
        if submitted != query { submitted = nil }
        loading = true
        message = nil
        results = []
        details = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            if !query.isEmpty {
                try await Task.sleep(for: .milliseconds(160))
                let found = try await OurAirports.shared.search(query)
                try Task.checkCancellation()
                results = found
                if submitted == query, let match = found.first { choose(match.id) }
                if found.isEmpty { message = "未找到匹配的机场" }
            } else if !current.isEmpty {
                let value = try await OurAirports.shared.details(current)
                try Task.checkCancellation()
                details = value
                if value == nil { message = "本地数据未收录 \(current)" }
            }
        } catch {
            if !Task.isCancelled { message = "无法读取本地机场资料" }
        }
    }

    private var matches: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(results) { a in
                    Button { choose(a.id) } label: {
                        HStack(spacing: 12) {
                            Text(a.id).font(.headline.monospaced()).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(a.name).font(.headline)
                                Text([a.iata, a.city, a.country, a.kind].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }.padding(14).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }.scrollDismissesKeyboard(.interactively)
    }

    private func information(_ info: Airport.Details) -> some View {
        let a = info.airport
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text([a.id, a.iata].filter { !$0.isEmpty }.joined(separator: " / "))
                            .font(.title.bold().monospaced()).foregroundStyle(.tint)
                        Spacer()
                        Button { showMap(a.lat, a.lon) } label: {
                            Label("在地图查看", systemImage: "map")
                        }.buttonStyle(.bordered)
                    }
                    Text(a.name).font(.title3.bold())
                    Text([a.city, a.region, Locale.current.localizedString(forRegionCode: a.country) ?? a.country]
                        .filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
                    Divider()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 142), alignment: .leading)], alignment: .leading, spacing: 12) {
                        field("机场类型", a.kind)
                        field("ICAO", a.icao)
                        field("IATA", a.iata)
                        field("标高", a.elevation.isEmpty ? "" : a.elevation + " ft")
                        field("纬度", String(format: "%.6f°", a.lat))
                        field("经度", String(format: "%.6f°", a.lon))
                        field("定期航班", a.scheduled ? "有" : "无")
                        if !a.local.isEmpty { field("本地代码", a.local) }
                        if !a.gps.isEmpty && a.gps != a.icao { field("GPS", a.gps) }
                    }
                }.airportCard()
                VStack(alignment: .leading, spacing: 12) {
                    Label("跑道 · \(info.runways.count)", systemImage: "airplane.departure").font(.headline)
                    if info.runways.isEmpty { Text("暂无跑道数据").foregroundStyle(.secondary) }
                    ForEach(info.runways) { r in
                        Divider()
                        let ends = [r.low, r.high].filter { !$0.isEmpty }.joined(separator: " / ")
                        HStack {
                            Text(ends.isEmpty ? "未标注编号" : ends).font(.headline.monospaced())
                            if r.closed { Text("已关闭").foregroundStyle(.red) }
                            Spacer()
                            Text("\(r.length.isEmpty ? "—" : r.length) × \(r.width.isEmpty ? "—" : r.width) ft")
                                .monospacedDigit()
                        }
                        Text("\(r.surface.isEmpty ? "道面未知" : r.surface) · \(r.lighted ? "有灯光" : "无灯光")")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }.airportCard()
                VStack(alignment: .leading, spacing: 12) {
                    Label("通信频率 · \(info.frequencies.count)", systemImage: "antenna.radiowaves.left.and.right").font(.headline)
                    if info.frequencies.isEmpty { Text("暂无频率数据").foregroundStyle(.secondary) }
                    ForEach(info.frequencies) { f in
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.type).font(.headline)
                                if !f.description.isEmpty && f.description != f.type {
                                    Text(f.description).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            let mhz = Double(f.mhz).map { String(format: "%.3f", $0) } ?? f.mhz
                            Text("\(mhz) MHz").font(.headline.monospacedDigit()).foregroundStyle(.tint)
                        }
                    }
                }.airportCard()
            }.textSelection(.enabled)
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.isEmpty ? "—" : value).font(.body.monospacedDigit())
        }
    }
}

private extension View {
    func airportCard() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
