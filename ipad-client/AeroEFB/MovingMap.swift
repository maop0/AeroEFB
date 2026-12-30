import SwiftUI
import WebKit

enum Orientation: String, CaseIterable {
    case north = "北向上", track = "航迹向上", heading = "机头向上"
}

struct MovingMap: UIViewRepresentable {
    var frame: Telemetry?
    var plan: Plan?
    var airport: Airport?
    @Binding var following: Bool
    var orientation: Orientation
    var fitRequest: Int
    var centerFix: Plan.Fix?
    var showTrail: Bool
    var traffic: Traffic?
    var showTraffic: Bool
    var nearbyRequest: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "panned")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false
        context.coordinator.load(web)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.update(web, self)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "panned")
        web.navigationDelegate = nil
    }

    // The bundled map uses the same renderer as the Windows panel. The paired
    // connection and its credentials stay in Bridge, outside the web view.
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private var current: MovingMap?
        private var ready = false
        private var sentPlan: Plan?
        private var airportID: String?
        private var trafficTime: String?

        func load(_ web: WKWebView) {
            ready = false
            sentPlan = nil
            airportID = nil
            trafficTime = nil
            guard let page = Bundle.main.url(forResource: "ipad", withExtension: "html", subdirectory: "map") else {
                assertionFailure("Missing bundled map")
                return
            }
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load(webView) }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            if let url = Bundle.main.url(forResource: "land", withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let rings = try? JSONSerialization.jsonObject(with: data) {
                webView.callAsyncJavaScript("setLand(rings)", arguments: ["rings": rings], in: nil, in: .page,
                                            completionHandler: nil)
            }
            if let current { update(webView, current) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            if action.navigationType == .linkActivated, let url, url.scheme == "https" {
                UIApplication.shared.open(url)
            }
            decisionHandler(url?.isFileURL == true ? .allow : .cancel)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "panned" { current?.following = false }
        }

        private func json<T: Encodable>(_ value: T?) throws -> Any {
            guard let value else { return NSNull() }
            return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        }

        func update(_ web: WKWebView, _ view: MovingMap) {
            current = view
            guard ready else { return }
            let airport = view.airport.map { $0.source + $0.icao }
            let bearing: Double
            switch view.orientation {
            case .north: bearing = 0
            case .track: bearing = view.frame?.attitude.trackTrue ?? 0
            case .heading: bearing = view.frame?.attitude.headingTrue ?? 0
            }
            do {
                var state: [String: Any] = [
                    "frame": try json(view.frame), "following": view.following,
                    "bearing": bearing,
                    "fit": view.fitRequest, "nearby": view.nearbyRequest,
                    "fix": try json(view.centerFix), "showTrail": view.showTrail, "showTraffic": view.showTraffic
                ]
                // Omit unchanged, potentially large arrays on telemetry updates.
                if sentPlan != view.plan { state["plan"] = try json(view.plan) }
                if airportID != airport { state["airport"] = try json(view.airport) }
                if trafficTime != view.traffic?.timestamp { state["traffic"] = try json(view.traffic) }
                sentPlan = view.plan
                airportID = airport
                trafficTime = view.traffic?.timestamp
                web.callAsyncJavaScript("updateMap(state)", arguments: ["state": state], in: nil, in: .page) { result in
                    if case let .failure(error) = result { print("Map update failed", error) }
                }
            } catch {
                print("Map encoding failed", error)
            }
        }
    }
}
