import PDFKit
import PencilKit
import SwiftUI
import UniformTypeIdentifiers

struct Chart: Codable, Identifiable {
    let id: UUID
    let title: String
    let airport: String
    let category: String
    var favorite = false

    var file: URL { Self.folder.appendingPathComponent(id.uuidString + ".pdf") }
    static let folder = URL.documentsDirectory.appendingPathComponent("Charts", isDirectory: true)
}

struct Charts: View {
    let route: Plan?
    let selectedAirport: String?
    @SceneStorage("charts.online") private var online = true
    @State private var charts: [Chart] = []
    @State private var open: [UUID] = []
    @State private var current: UUID?
    @State private var importing = false
    @State private var category = "APP"
    @State private var search = ""
    @State private var airport = ""
    @State private var error: String?
    @State private var erasing = false
    @State private var favoritesOnly = false
    @State private var library = true
    private let index = Chart.folder.appendingPathComponent("charts.json")

    var body: some View {
        VStack(spacing: 8) {
            Picker("航图来源", selection: $online) {
                Text("ChartFox").tag(true)
                Text("本地 PDF").tag(false)
            }.pickerStyle(.segmented)
            if online {
                ChartFoxLibrary(route: route, selectedAirport: selectedAirport)
            } else {
                localLibrary
            }
        }.padding(12)
    }

    private var localLibrary: some View {
        VStack(spacing: 8) {
            HStack {
                Button { library.toggle() } label: {
                    Label(library && current != nil ? "返回阅读" : "航图库", systemImage: "books.vertical")
                }.disabled(current == nil)
                Spacer()
                if !library {
                    Picker("Apple Pencil", selection: $erasing) {
                        Image(systemName: "pencil.tip").tag(false)
                        Image(systemName: "eraser").tag(true)
                    }.pickerStyle(.segmented).frame(width: 110)
                }
            }
            if let error { Text(error).foregroundStyle(.orange).font(.caption) }
            if library { catalog }
            else if let chart = charts.first(where: { $0.id == current }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(open, id: \.self) { id in
                            if let tab = charts.first(where: { $0.id == id }) {
                                HStack {
                                    Button(tab.title) { current = id }
                                        .foregroundStyle(id == current ? Color.cyan : .secondary)
                                    Button { close(id) } label: { Image(systemName: "xmark") }
                                }.padding(8).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                ChartReader(chart: chart, erasing: erasing, error: $error).id(chart.id)
                Text("双指缩放 · Apple Pencil 批注仅保存在本机").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            do {
                try FileManager.default.createDirectory(at: Chart.folder, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: index.path) {
                    charts = try JSONDecoder().decode([Chart].self, from: Data(contentsOf: index))
                }
            } catch { self.error = "无法读取航图库" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            do { try add(try result.get()) }
            catch { self.error = "无法导入，请选择未加密的 PDF" }
        }
    }

    private var catalog: some View {
        VStack {
            HStack {
                TextField("机场 ICAO", text: $airport)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                Picker("分类", selection: $category) {
                    ForEach(["APT","TAXI","SID","STAR","ILS","APP","OFP","其他"], id: \.self) { Text($0) }
                }
                Button("导入 PDF") { importing = true }.buttonStyle(.borderedProminent)
            }
            HStack {
                TextField("查找机场、航图或类型", text: $search).textFieldStyle(.roundedBorder)
                Button { favoritesOnly.toggle() } label: {
                    Image(systemName: favoritesOnly ? "star.fill" : "star")
                }
            }
            List {
                ForEach(charts.filter {
                    (!favoritesOnly || $0.favorite) && (search.isEmpty ||
                        "\($0.airport) \($0.category) \($0.title)".localizedCaseInsensitiveContains(search))
                }) { chart in
                    HStack {
                        Button { select(chart) } label: {
                            VStack(alignment: .leading) {
                                Text(chart.airport + "  ·  " + chart.category).font(.caption).foregroundStyle(.cyan)
                                Text(chart.title).lineLimit(2)
                            }
                        }
                        Spacer()
                        Button {
                            if let i = charts.firstIndex(where: { $0.id == chart.id }) {
                                charts[i].favorite.toggle()
                                do { try save() } catch { charts[i].favorite.toggle(); self.error = "收藏保存失败" }
                            }
                        } label: { Image(systemName: chart.favorite ? "star.fill" : "star") }
                    }.buttonStyle(.borderless)
                }
            }.listStyle(.plain)
        }
    }

    private func save() throws {
        try JSONEncoder().encode(charts).write(to: index, options: .atomic)
    }

    private func add(_ url: URL) throws {
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let chart = Chart(id: UUID(), title: url.deletingPathExtension().lastPathComponent,
                          airport: airport.uppercased(), category: category)
        try FileManager.default.copyItem(at: url, to: chart.file)
        charts.insert(chart, at: 0)
        do { try save() }
        catch {
            charts.removeFirst()
            try? FileManager.default.removeItem(at: chart.file)
            throw error
        }
        select(chart)
    }

    private func select(_ chart: Chart) {
        error = nil
        if !open.contains(chart.id) { open.append(chart.id) }
        current = chart.id
        library = false
    }

    private func close(_ id: UUID) {
        open.removeAll { $0 == id }
        if current == id { current = open.last }
        if current == nil { library = true }
    }
}

private struct ChartReader: UIViewRepresentable {
    let chart: Chart
    let erasing: Bool
    @Binding var error: String?

    func makeCoordinator() -> Inks { Inks(chart.id, error: $error) }
    func makeUIView(context: Context) -> PDFView {
        let pdf = PDFView()
        pdf.pageOverlayViewProvider = context.coordinator
        pdf.displayMode = .singlePageContinuous
        pdf.isInMarkupMode = true
        pdf.document = PDFDocument(url: chart.file)
        pdf.autoScales = true
        if pdf.document == nil { DispatchQueue.main.async { error = "PDF 文件不可用" } }
        return pdf
    }
    func updateUIView(_ pdf: PDFView, context: Context) {
        context.coordinator.erasing = erasing
    }

    final class Inks: NSObject, PDFPageOverlayViewProvider, PKCanvasViewDelegate {
        private let id: UUID
        private let error: Binding<String?>
        private var visible: [Int: PKCanvasView] = [:]
        var erasing = false {
            didSet { if erasing != oldValue { visible.values.forEach { $0.tool = tool } } }
        }
        private var tool: PKTool {
            if erasing { return PKEraserTool(.vector) }
            return PKInkingTool(.pen, color: .systemRed, width: 2)
        }
        init(_ id: UUID, error: Binding<String?>) { self.id = id; self.error = error }
        private func file(_ page: Int) -> URL {
            Chart.folder.appendingPathComponent("\(id.uuidString)-\(page).drawing")
        }
        func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
            guard let index = view.document?.index(for: page) else { return nil }
            if let cached = visible[index] { return cached }
            let canvas = PKCanvasView()
            canvas.isOpaque = false
            canvas.backgroundColor = .clear
            canvas.drawingPolicy = .pencilOnly
            canvas.isScrollEnabled = false
            canvas.tool = tool
            canvas.tag = index
            if let data = try? Data(contentsOf: file(index)), let drawing = try? PKDrawing(data: data) {
                canvas.drawing = drawing
            }
            canvas.delegate = self
            visible[index] = canvas
            return canvas
        }
        func pdfView(_ view: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
            visible.removeValue(forKey: overlayView.tag)
        }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            do { try canvasView.drawing.dataRepresentation().write(to: file(canvasView.tag), options: .atomic) }
            catch { self.error.wrappedValue = "批注未能保存" }
        }
    }
}
