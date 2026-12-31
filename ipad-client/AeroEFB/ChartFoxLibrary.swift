import AuthenticationServices
import PDFKit
import SwiftUI

struct ChartFoxLibrary: View {
    let route: Plan?
    let selectedAirport: String?
    @EnvironmentObject private var session: ChartFoxSession
    @Environment(\.webAuthenticationSession) private var web
    @AppStorage("chartfox.recent") private var recent = ""
    @SceneStorage("chartfox.airport") private var airport = ""
    @State private var input = ""
    @State private var search = ""
    @State private var groups: [FoxGroup] = []
    @State private var expanded: Set<Int> = []
    @State private var selected: FoxChart?
    @State private var request = UUID()
    @State private var reload = false
    @State private var loading = false
    @State private var loggingIn = false
    @State private var message: String?
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 10) {
            if !session.connected {
                Spacer()
                Image(systemName: "airplane.departure").font(.largeTitle).foregroundStyle(.cyan)
                Text("按机场浏览航图").font(.headline)
                Text("机场图、SID、STAR、进近及更多资料").font(.subheadline).foregroundStyle(.secondary)
                Button(loggingIn ? "正在登录…" : "登录 ChartFox") {
                    Task { await login() }
                }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(loggingIn)
                Spacer()
            } else if let selected {
                FoxReader(airport: airport, chart: selected) { self.selected = nil }
            } else {
                browser.task(id: request) { await load() }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.orange) }
            HStack {
                Link("航图由 ChartFox 提供", destination: URL(string: "https://chartfox.org")!)
                Text("仅供模拟飞行").foregroundStyle(.secondary)
                Spacer()
                Link("隐私政策", destination: URL(string: "https://chartfox.org/legal/privacy")!)
            }.font(.caption)
        }
        .onChange(of: session.connected) { _, connected in
            if !connected {
                groups = []
                selected = nil
                airport = ""
                recent = ""
                search = ""
                input = ""
            }
        }
    }

    private var shortcuts: [(code: String, label: String)] {
        let flight = [(route?.origin, "出发"), (route?.destination, "到达"), (route?.alternate, "备降"),
                      (selectedAirport, "地图")]
        var seen = Set<String>()
        return (flight + recent.split(separator: ",").map { (String($0), "") }).compactMap { value, prefix in
            guard let code = ChartFoxSession.icao(value ?? ""), seen.insert(code).inserted else { return nil }
            return (code, prefix.isEmpty ? code : "\(prefix) \(code)")
        }
    }

    private var browser: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("机场 ICAO，如 ZUCK", text: $input)
                    .autocorrectionDisabled().textInputAutocapitalization(.characters)
                    .textFieldStyle(.roundedBorder).submitLabel(.search).focused($editing)
                    .onSubmit { choose(input) }
                Button("查询") { choose(input) }.buttonStyle(.borderedProminent)
                    .foregroundStyle(ChartFoxSession.icao(input) == nil ? Color.secondary : Color.black)
                    .disabled(ChartFoxSession.icao(input) == nil)
                Menu {
                    Button("退出 ChartFox 登录", role: .destructive) {
                        do { try session.logout(); message = nil }
                        catch { message = error.localizedDescription }
                    }
                } label: { Image(systemName: "person.crop.circle").font(.title2) }
                .accessibilityLabel("ChartFox 账户")
            }
            if !shortcuts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(shortcuts, id: \.code) { item in
                            Button(item.label) { choose(item.code) }
                                .tint(item.code == airport ? .cyan : .white)
                        }
                    }.buttonStyle(.bordered).font(.subheadline.monospaced())
                }
            }
            if airport.isEmpty {
                ContentUnavailableView("选择机场", systemImage: "airplane.circle",
                                       description: Text("输入四位 ICAO 代码，或选择航班机场。"))
            } else {
                HStack {
                    Text(airport).font(.title3.monospaced().bold())
                    Text("\(groups.reduce(0) { $0 + $1.charts.count }) 张航图").foregroundStyle(.secondary)
                    Spacer()
                    Button { choose(airport, refresh: true) } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("刷新航图").disabled(loading)
                }
                if loading {
                    Spacer()
                    ProgressView("正在加载 \(airport)…")
                    Spacer()
                } else if groups.isEmpty {
                    ContentUnavailableView(message == nil ? "暂无航图" : "无法加载航图", systemImage: "doc.text")
                } else {
                    TextField("搜索图名、编号、跑道或分类", text: $search)
                        .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    groupList
                }
            }
        }
    }

    private var groupList: some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = groups.compactMap { group -> FoxGroup? in
            if query.isEmpty || group.title.localizedCaseInsensitiveContains(query) { return group }
            let charts = group.charts.filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.runways.localizedCaseInsensitiveContains(query)
            }
            return charts.isEmpty ? nil : FoxGroup(id: group.id, title: group.title, charts: charts)
        }
        return List(filtered) { group in
            DisclosureGroup(isExpanded: Binding(get: {
                !query.isEmpty || expanded.contains(group.id)
            }, set: { open in
                if open { expanded.insert(group.id) } else { expanded.remove(group.id) }
            })) {
                ForEach(group.charts) { chart in
                    Button { selected = chart } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(chart.title).multilineTextAlignment(.leading)
                                if !chart.runways.isEmpty {
                                    Text("RWY  " + chart.runways).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } label: {
                HStack {
                    Text(group.title).font(.headline)
                    Spacer()
                    Text("\(group.charts.count)").monospacedDigit().foregroundStyle(.secondary)
                }
            }.listRowBackground(Color.white.opacity(0.045))
        }.listStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.immediately)
            .overlay { if filtered.isEmpty { ContentUnavailableView.search(text: query) } }
    }

    private func login() async {
        message = nil
        loggingIn = true
        defer { loggingIn = false }
        let auth = FoxAuthorization()
        do {
            let callback = try await web.authenticate(using: auth.url, callbackURLScheme: FoxAuthorization.callback.scheme!)
            try await session.login(auth.exchange(callback))
        } catch ASWebAuthenticationSessionError.canceledLogin { }
        catch { message = error.localizedDescription }
    }

    private func choose(_ value: String, refresh: Bool = false) {
        guard let code = ChartFoxSession.icao(value) else { return }
        editing = false
        input = ""
        search = ""
        groups = []
        expanded = []
        message = nil
        loading = true
        airport = code
        reload = refresh
        request = UUID()
    }

    private func load() async {
        guard !airport.isEmpty else { return }
        let code = airport
        let id = request
        let refresh = reload
        reload = false
        loading = true
        defer { if request == id { loading = false } }
        do {
            let result = try await session.groups(for: code, reload: refresh)
            guard !Task.isCancelled, request == id, session.connected else { return }
            groups = result
            if result.count == 1 { expanded = [result[0].id] }
            let history = recent.split(separator: ",").map(String.init).filter { $0 != code }
            recent = ([code] + history.prefix(7)).joined(separator: ",")
            message = nil
        } catch {
            if !Task.isCancelled && request == id { message = error.localizedDescription }
        }
    }
}

private struct FoxReader: View {
    let airport: String
    let chart: FoxChart
    let back: () -> Void
    @EnvironmentObject private var session: ChartFoxSession
    @State private var document: PDFDocument?
    @State private var source: String?
    @State private var message: String?
    @State private var request = UUID()

    var body: some View {
        VStack {
            HStack {
                Button(action: back) { Label(airport, systemImage: "chevron.left") }
                Text(chart.title).font(.subheadline).lineLimit(2)
                Spacer()
                Link(destination: chart.webURL(airport: airport)) {
                    Image(systemName: "arrow.up.right.square")
                }.accessibilityLabel("在 ChartFox 打开")
            }
            if let document {
                FoxPDF(document: document)
            } else if let message {
                Spacer()
                Text(message).multilineTextAlignment(.center)
                Button("重试") { request = UUID() }
                Link("在 ChartFox 打开", destination: chart.webURL(airport: airport)).buttonStyle(.bordered)
                Spacer()
            } else {
                Spacer()
                ProgressView("正在打开航图…")
                Spacer()
            }
            if let source { Text(source).font(.caption).foregroundStyle(.secondary) }
        }.task(id: request) { await open() }
    }

    private func open() async {
        message = nil
        do {
            let detail = try await session.detail(chart.id)
            source = (detail.source?.copyright_statement_short ?? detail.source?.display_name)?
                .replacingOccurrences(of: "&#169;", with: "©")
            let files = URLSession(configuration: .ephemeral)
            defer { files.invalidateAndCancel() }
            for url in detail.candidates {
                try Task.checkCancellation()
                guard let (file, response) = try? await files.download(from: url),
                      let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
                try Task.checkCancellation()
                if data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil,
                   let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 {
                    document = pdf
                    return
                }
                if let image = UIImage(data: data), let page = PDFPage(image: image) {
                    let pdf = PDFDocument()
                    pdf.insert(page, at: 0)
                    document = pdf
                    return
                }
            }
            throw FoxError.unavailable
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}

private struct FoxPDF: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let pdf = PDFView()
        pdf.displayMode = .singlePageContinuous
        pdf.document = document
        pdf.autoScales = true
        return pdf
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}
