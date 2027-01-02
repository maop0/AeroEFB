import AuthenticationServices
import PDFKit
import CryptoKit
import SwiftUI

struct ChartFoxLibrary: View {
    private enum Field: Hashable {
        case airport, search
    }

    private enum ProcedurePage {
        case runways(Int)
        case charts(Int, String?)

        var groupID: Int {
            switch self {
            case .runways(let groupID), .charts(let groupID, _): groupID
            }
        }
    }

    let route: Plan?
    let plane: Telemetry?
    let isVisible: Bool
    @EnvironmentObject private var session: ChartFoxSession
    @Environment(\.webAuthenticationSession) private var web
    @AppStorage("chartfox.recent") private var recent = ""
    @SceneStorage("chartfox.airport") private var airport = ""
    @State private var input = ""
    @State private var search = ""
    @State private var groups: [FoxGroup] = []
    @State private var expanded: Set<Int> = []
    @State private var procedurePage: ProcedurePage?
    @State private var selected: FoxChart?
    @State private var request = UUID()
    @State private var reload = false
    @State private var loading = false
    @State private var loggingIn = false
    @State private var message: String?
    @FocusState private var focusedField: Field?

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
                FoxReader(airport: airport, chart: selected, backTitle: readerBackTitle, plane: plane) { self.selected = nil }
            } else {
                browser
            }
            if let message { Text(message).font(.caption).foregroundStyle(.orange) }
            HStack {
                Link("航图由 ChartFox 提供", destination: URL(string: "https://chartfox.org")!)
                Text("仅供模拟飞行").foregroundStyle(.secondary)
                Spacer()
                Link("隐私政策", destination: URL(string: "https://chartfox.org/legal/privacy")!)
            }.font(.caption)
        }
        .task(id: request) { await load() }
        .onChange(of: isVisible) { _, visible in
            if !visible { focusedField = nil }
        }
        .onChange(of: session.connected) { _, connected in
            if connected {
                request = UUID()
            } else {
                groups = []
                procedurePage = nil
                selected = nil
                airport = ""
                recent = ""
                search = ""
                input = ""
            }
        }
    }

    private var shortcuts: [(code: String, label: String)] {
        let flight = [(route?.origin, "出发"), (route?.destination, "到达"), (route?.alternate, "备降")]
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
                    .textFieldStyle(.roundedBorder).submitLabel(.search).focused($focusedField, equals: .airport)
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
                        .focused($focusedField, equals: .search)
                    catalog
                }
            }
        }
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var readerBackTitle: String {
        if case .charts(_, let runway) = procedurePage { return FoxRunwayGroup.title(for: runway) }
        return airport
    }

    private var catalog: some View {
        Group {
            if let page = procedurePage, let group = groups.first(where: { $0.id == page.groupID }) {
                procedureCatalog(group, page: page)
            } else {
                groupList
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.immediately)
    }

    private func matchingCharts(_ charts: [FoxChart], category: String) -> [FoxChart] {
        let query = self.query
        if query.isEmpty || category.localizedCaseInsensitiveContains(query) { return charts }
        return charts.filter { chart in
            chart.title.localizedCaseInsensitiveContains(query) || chart.runways.localizedCaseInsensitiveContains(query) ||
                chart.runwayDesignators.contains { FoxRunwayGroup.title(for: $0).localizedCaseInsensitiveContains(query) }
        }
    }

    private var groupList: some View {
        let filtered = groups.compactMap { group -> FoxGroup? in
            let charts = matchingCharts(group.charts, category: group.title)
            return charts.isEmpty ? nil : FoxGroup(id: group.id, title: group.title, charts: charts)
        }
        return List(filtered) { group in
            Group {
                if group.isRunwayProcedure {
                    Button {
                        procedurePage = .runways(group.id)
                    } label: {
                        countedRow(group.title, count: group.charts.count, opensPage: true)
                    }.buttonStyle(.plain)
                } else {
                    DisclosureGroup(isExpanded: Binding(get: {
                        !query.isEmpty || expanded.contains(group.id)
                    }, set: { open in
                        if open { expanded.insert(group.id) } else { expanded.remove(group.id) }
                    })) {
                        ForEach(group.charts, content: chartRow)
                    } label: {
                        countedRow(group.title, count: group.charts.count)
                    }
                }
            }.listRowBackground(Color.white.opacity(0.045))
        }.overlay { if filtered.isEmpty { ContentUnavailableView.search(text: query) } }
    }

    private func procedureCatalog(_ group: FoxGroup, page: ProcedurePage) -> some View {
        let runways = group.runwayGroups(airportRunways: FoxGroup.airportRunways(in: groups))
        return VStack(spacing: 8) {
            switch page {
            case .runways:
                HStack {
                    Button { procedurePage = nil } label: { Label("分类", systemImage: "chevron.left") }
                    Spacer()
                    Text(group.title).font(.headline)
                }
                List(runways) { runway in
                    Button {
                        procedurePage = .charts(group.id, runway.id)
                    } label: {
                        countedRow(runway.title, count: matchingCharts(runway.charts, category: group.title).count,
                                   opensPage: true)
                    }.buttonStyle(.plain).listRowBackground(Color.white.opacity(0.045))
                }
            case .charts(_, let runway):
                let charts = runways.first { $0.id == runway }?.charts ?? []
                let filtered = matchingCharts(charts, category: group.title)
                HStack {
                    Button { procedurePage = .runways(group.id) } label: { Label("跑道", systemImage: "chevron.left") }
                    Spacer()
                    Text(FoxRunwayGroup.title(for: runway)).font(.headline)
                }
                List(filtered, rowContent: chartRow).overlay {
                    if charts.isEmpty {
                        ContentUnavailableView("该跑道暂无此类航图", systemImage: "doc.text")
                    } else if filtered.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
        }
    }

    private func countedRow(_ title: String, count: Int, opensPage: Bool = false) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            if opensPage { Image(systemName: "chevron.right").font(.caption) }
        }.contentShape(Rectangle())
    }

    private func chartRow(_ chart: FoxChart) -> some View {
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
        focusedField = nil
        input = ""
        search = ""
        groups = []
        expanded = []
        procedurePage = nil
        message = nil
        loading = true
        airport = code
        reload = refresh
        request = UUID()
    }

    private func load() async {
        guard session.connected, !airport.isEmpty else { return }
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
            if let only = result.first, result.count == 1, !only.isRunwayProcedure { expanded = [only.id] }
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
    let backTitle: String
    let plane: Telemetry?
    let back: () -> Void
    @State private var fileID = ""
    @EnvironmentObject private var session: ChartFoxSession
    @State private var document: PDFDocument?
    @State private var source: String?
    @State private var message: String?
    @State private var request = UUID()

    var body: some View {
        VStack {
            HStack {
                Button(action: back) { Label(backTitle, systemImage: "chevron.left") }
                Text(chart.title).font(.subheadline).lineLimit(2)
                Spacer()
                Link(destination: chart.webURL(airport: airport)) {
                    Image(systemName: "arrow.up.right.square")
                }.accessibilityLabel("在 ChartFox 打开")
            }
            if let document {
                ChartPositionView(document: document, fileID: fileID, airport: airport, plane: plane)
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
                    fileID = Data(SHA256.hash(data: data)).base64EncodedString()
                    document = pdf
                    return
                }
                if let image = UIImage(data: data), let page = PDFPage(image: image) {
                    let pdf = PDFDocument()
                    pdf.insert(page, at: 0)
                    fileID = Data(SHA256.hash(data: data)).base64EncodedString()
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


private struct ChartPositionView: View {
    let document: PDFDocument
    let fileID: String
    let airport: String
    @EnvironmentObject private var bridge: Bridge
    @State private var layout: [Bridge.ChartLine] = []
    @State private var loading = false
    @State private var draft: [ChartFix] = []
    private var ends: [Bridge.RunwayEnd] {
        layout.filter { $0.runway }.flatMap { [$0.start, $0.end] }
            .filter { !$0.name.isEmpty }.sorted { $0.name < $1.name }
    }
    private var preview: ChartTransform? {
        guard draft.count == 2, let page else { return nil }
        return ChartTransform(draft[0], draft[1], bounds: page.bounds(for: .mediaBox))
    }
    let plane: Telemetry?
    @MainActor private final class Reader: ObservableObject {
        let view = PDFView()
    }
    @StateObject private var reader = Reader()
    private var pdf: PDFView { reader.view }
    @State private var index = 0
    @State private var transform: ChartTransform?
    @State private var manual = false
    @State private var calibrating = false
    @State private var first: ChartFix?
    @State private var target = CGPoint.zero
    @State private var editing = false
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var error: String?

    private var key: String { "chart.position.\(fileID).\(index)" }
    private var page: PDFPage? { document.page(at: index) }
    private var status: String {
        guard let transform else { return "本页未校准" }
        guard let plane else { return "等待模拟器位置" }
        guard transform.marker(lat: plane.position.lat, lon: plane.position.lon,
                               heading: plane.attitude.headingTrue) != nil else { return "飞机在图外" }
        return manual ? "本机位置 · 手动校准" : "本机位置 · PDF 定位"
    }

    var body: some View {
        HStack {
            if preview != nil {
                Text(loading ? "读取 MSFS 布局…" : layout.isEmpty ? "无 MSFS 布局，无法核对" : "紫色跑道 · 青色滑行道")
                Spacer()
                Button("取消") { cancel() }
                Button("重选") { draft = []; first = nil }
                Button("保存") { saveDraft() }.disabled(loading)
            } else if calibrating {
                Text("点选第\(first == nil ? 1 : 2)个参考点，或用十字对准")
                Spacer()
                Button("取消") { cancel() }
                Button("选取中心") { selectPoint(CGPoint(x: pdf.bounds.midX, y: pdf.bounds.midY)) }.buttonStyle(.bordered)
            } else {
                Label(status, systemImage: "airplane")
                Spacer()
                if manual {
                    Button("核对") {
                        if let data = UserDefaults.standard.data(forKey: key),
                           let saved = try? JSONDecoder().decode([ChartFix].self, from: data) {
                            draft = saved
                            calibrating = true
                        }
                    }
                    Button("清除校准") {
                        UserDefaults.standard.removeObject(forKey: key)
                        loadPage()
                    }
                }
                Button("两点校准") { calibrating = true }
            }
        }.font(.subheadline)
        if let error { Text(error).font(.caption).foregroundStyle(.orange) }
        if calibrating {
            Text(draft.isEmpty ? "放大后选跑道中线与端边的交点，避开编号、内移入口和防吹坪。也可选已知坐标点。" :
                 "放大核对远处的滑行道交叉口和其他跑道。若线条错位，请重选参考点。")
                .font(.caption)
        }
        FoxPDF(pdf: pdf, document: document, page: page, transform: preview ?? transform,
               lines: draft.isEmpty ? [] : layout,
               plane: calibrating ? nil : plane)
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                if calibrating && draft.isEmpty { selectPoint(tap.location) }
            })
            .task(id: calibrating) {
                layout = []
                guard calibrating else { return }
                loading = true
                let result = await bridge.chartLayout(at: airport)
                if !Task.isCancelled { layout = result; loading = false }
            }
            .overlay {
                if calibrating && draft.isEmpty {
                    Image(systemName: "plus").font(.title).foregroundStyle(.red)
                        .shadow(color: .white, radius: 1).allowsHitTesting(false)
                }
            }
            .onAppear { loadPage() }
            .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: pdf)) { _ in
                guard let current = pdf.currentPage else { return }
                let next = document.index(for: current)
                if next != index {
                    index = next
                    cancel()
                    loadPage()
                }
            }
            .sheet(isPresented: $editing) {
                NavigationStack {
                    Form {
                        if !ends.isEmpty {
                            Section("MSFS · \(airport) 跑道几何端点（编号仅用于区分方向）") {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))]) {
                                    ForEach(ends.indices, id: \.self) { i in
                                        Button(ends[i].name) {
                                            latitude = String(ends[i].lat)
                                            longitude = String(ends[i].lon)
                                        }.buttonStyle(.bordered)
                                    }
                                }
                            }
                        }
                        Section("十进制度 · 南纬和西经用负数") {
                            TextField("纬度", text: $latitude)
                            TextField("经度", text: $longitude)
                        }.keyboardType(.numbersAndPunctuation)
                        if let plane {
                            Button("填入模拟器当前位置") {
                                latitude = String(plane.position.lat)
                                longitude = String(plane.position.lon)
                            }
                        }
                        Text("请选择同一比例尺下相距较远的两点。勿用于示意图或局部放大图。")
                        if let error { Text(error).foregroundStyle(.orange) }
                    }
                    .navigationTitle(first == nil ? "第一个参考点" : "第二个参考点")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("返回") { editing = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("确认") { savePoint() } }
                    }
                }.presentationDetents([.medium, .large])
            }
    }

    private func loadPage() {
        manual = false
        transform = page?.geoTransform
        if let page, let data = UserDefaults.standard.data(forKey: key),
           let fixes = try? JSONDecoder().decode([ChartFix].self, from: data), fixes.count == 2,
           let saved = ChartTransform(fixes[0], fixes[1], bounds: page.bounds(for: .mediaBox)) {
            transform = saved
            manual = true
        }
    }

    private func cancel() {
        draft = []
        first = nil
        editing = false
        calibrating = false
        error = nil
    }

    private func selectPoint(_ location: CGPoint) {
        guard let page else { return }
        target = pdf.convert(location, to: page)
        guard page.bounds(for: .mediaBox).contains(target) else {
            error = "请缩放或移动航图，让十字落在本页内"
            return
        }
        error = nil
        latitude = ""
        longitude = ""
        editing = true
    }

    private func saveDraft() {
        guard let result = preview, let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: key)
        transform = result
        manual = true
        cancel()
    }

    private func savePoint() {
        guard let page, let lat = Double(latitude), let lon = Double(longitude),
              abs(lat) < 90, abs(lon) <= 180 else {
            error = "请输入有效经纬度"
            return
        }
        let fix = ChartFix(lat: lat, lon: lon, point: target)
        if let first {
            guard ChartTransform(first, fix, bounds: page.bounds(for: .mediaBox)) != nil else {
                error = "两点过近，请重新选点或检查坐标"
                return
            }
            draft = [first, fix]
            editing = false
            error = nil
        } else {
            self.first = fix
            editing = false
            error = nil
        }
    }
}

private struct FoxPDF: UIViewRepresentable {
    let pdf: PDFView
    let document: PDFDocument
    let page: PDFPage?
    let transform: ChartTransform?
    let lines: [Bridge.ChartLine]
    let plane: Telemetry?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PDFView {
        pdf.displayMode = .singlePageContinuous
        pdf.document = document
        pdf.autoScales = true
        pdf.clipsToBounds = true
        pdf.layer.addSublayer(context.coordinator.taxi)
        pdf.layer.addSublayer(context.coordinator.runways)
        pdf.addSubview(context.coordinator.icon)
        return pdf
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        coordinator.link?.invalidate()
        coordinator.taxi.removeFromSuperlayer()
        coordinator.runways.removeFromSuperlayer()
        coordinator.icon.removeFromSuperview()
    }

    @MainActor final class Coordinator: NSObject {
        let icon = UIImageView(image: UIImage(systemName: "airplane"))
        let taxi = CAShapeLayer()
        let runways = CAShapeLayer()
        var link: CADisplayLink?
        private weak var pdf: PDFView?
        private weak var page: PDFPage?
        private var marker: (center: CGPoint, nose: CGPoint)?

        override init() {
            super.init()
            icon.bounds.size = CGSize(width: 32, height: 32)
            icon.tintColor = .systemBlue
            icon.layer.shadowColor = UIColor.white.cgColor
            icon.layer.shadowOpacity = 1
            icon.layer.shadowRadius = 2
            icon.layer.shadowOffset = .zero
            icon.isHidden = true
            icon.isUserInteractionEnabled = false
        }

        func update(_ reader: FoxPDF) {
            pdf = reader.pdf
            page = reader.page
            marker = reader.plane.flatMap {
                reader.transform?.marker(lat: $0.position.lat, lon: $0.position.lon,
                                         heading: $0.attitude.headingTrue)
            }
            // Leaving the preview clears both paths before a new pair is selected.
            if reader.lines.isEmpty || reader.transform == nil {
                taxi.path = nil
                runways.path = nil
            } else if taxi.path == nil, let fit = reader.transform {
                let apron = CGMutablePath()
                let strips = CGMutablePath()
                for line in reader.lines {
                    let path = line.runway ? strips : apron
                    path.move(to: fit.project(lat: line.start.lat, lon: line.start.lon))
                    path.addLine(to: fit.project(lat: line.end.lat, lon: line.end.lon))
                }
                taxi.path = apron
                runways.path = strips
            }
            icon.isHidden = marker == nil
            if marker == nil && taxi.path == nil {
                link?.invalidate()
                link = nil
                icon.isHidden = true
            } else if link == nil {
                let timer = CADisplayLink(target: self, selector: #selector(drawMarker))
                timer.preferredFramesPerSecond = 30
                timer.add(to: .main, forMode: .common)
                link = timer
            }
        }

        // PDFKit can pan and pinch between telemetry updates.
        @objc private func drawMarker() {
            guard let pdf, let page else { icon.isHidden = true; return }
            if taxi.path != nil {
                // Apply PDFKit's page rotation, pan and zoom without rebuilding the paths.
                let p = pdf.convert(CGPoint.zero, from: page)
                let x = pdf.convert(CGPoint(x: 1, y: 0), from: page)
                let y = pdf.convert(CGPoint(x: 0, y: 1), from: page)
                let matrix = CGAffineTransform(a: x.x-p.x, b: x.y-p.y, c: y.x-p.x, d: y.y-p.y, tx: p.x, ty: p.y)
                let scale = max(0.001, hypot(matrix.a, matrix.b))
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for layer in [taxi, runways] {
                    layer.fillColor = nil
                    layer.strokeColor = (layer === taxi ? UIColor.systemTeal : UIColor.systemPurple).cgColor
                    layer.opacity = 0.72
                    layer.lineWidth = (layer === taxi ? 1.5 : 3) / scale
                    layer.setAffineTransform(matrix)
                }
                CATransaction.commit()
            }
            guard let marker else { return }
            let center = pdf.convert(marker.center, from: page)
            let nose = pdf.convert(marker.nose, from: page)
            icon.isHidden = !pdf.bounds.contains(center)
            guard !icon.isHidden else { return }
            icon.center = center
            icon.transform = CGAffineTransform(rotationAngle: atan2(nose.y - center.y, nose.x - center.x))
            if pdf.subviews.last !== icon { pdf.bringSubviewToFront(icon) }
        }
    }
}

// Accept a single WGS84 GEO viewport. Reject ambiguous insets, non-rectangular
// neatlines and projections that disagree with the local fit.
private extension PDFPage {
    var geoTransform: ChartTransform? {
        func numbers(_ dictionary: CGPDFDictionaryRef, _ key: String) -> [Double]? {
            var array: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dictionary, key, &array), let array,
                  CGPDFArrayGetCount(array) <= 64 else { return nil }
            var result: [Double] = []
            for i in 0..<CGPDFArrayGetCount(array) {
                var value: CGPDFReal = 0
                guard CGPDFArrayGetNumber(array, i, &value), value.isFinite else { return nil }
                result.append(Double(value))
            }
            return result
        }

        var views: CGPDFArrayRef?
        var viewport, measure, crs: CGPDFDictionaryRef?
        var subtype: UnsafePointer<CChar>?
        var epsg: CGPDFInteger = 0
        guard let dictionary = pageRef?.dictionary,
              CGPDFDictionaryGetArray(dictionary, "VP", &views), let views,
              CGPDFArrayGetCount(views) == 1,
              CGPDFArrayGetDictionary(views, 0, &viewport), let viewport,
              CGPDFDictionaryGetDictionary(viewport, "Measure", &measure), let measure,
              CGPDFDictionaryGetName(measure, "Subtype", &subtype), let subtype,
              String(cString: subtype) == "GEO",
              CGPDFDictionaryGetDictionary(measure, "GCS", &crs), let crs,
              CGPDFDictionaryGetInteger(crs, "EPSG", &epsg), epsg == 4326,
              let box = numbers(viewport, "BBox"), box.count == 4,
              let local = numbers(measure, "LPTS"), let geo = numbers(measure, "GPTS"),
              local.count == geo.count, geo.count >= 6, geo.count.isMultiple(of: 2)
        else { return nil }

        let rect = CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1])
        guard bounds(for: .mediaBox).contains(rect), !rect.isEmpty else { return nil }
        if let edges = numbers(measure, "Bounds") {
            guard edges.count == 8, edges.allSatisfy({ $0 == 0 || $0 == 1 }) else { return nil }
        }
        var fixes: [ChartFix] = []
        for i in stride(from: 0, to: geo.count, by: 2) {
            let point = CGPoint(x: rect.minX + rect.width * local[i],
                                y: rect.minY + rect.height * local[i + 1])
            let fix = ChartFix(lat: geo[i], lon: geo[i + 1], point: point)
            guard fix.valid else { return nil }
            fixes.append(fix)
        }
        let first = fixes[0]
        func distance(_ fix: ChartFix) -> CGFloat {
            hypot(fix.point.x - first.point.x, fix.point.y - first.point.y)
        }
        guard let far = fixes.max(by: { distance($0) < distance($1) }),
              let fit = ChartTransform(first, far, bounds: rect) else { return nil }
        for fix in fixes {
            let p = fit.project(lat: fix.lat, lon: fix.lon)
            guard hypot(p.x - fix.point.x, p.y - fix.point.y) < min(rect.width, rect.height) * 0.005
            else { return nil }
        }
        return fit
    }
}
