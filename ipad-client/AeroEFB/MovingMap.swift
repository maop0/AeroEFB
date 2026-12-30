import MapKit
import SwiftUI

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

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.overrideUserInterfaceStyle = .dark
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.pointOfInterestFilter = .excludingAll
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsScale = true
        map.setRegion(.init(center: .init(latitude: 26, longitude: 125),
                            latitudinalMeters: 1_700_000, longitudinalMeters: 3_500_000), animated: false)
        map.delegate = context.coordinator
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        map.addGestureRecognizer(pan)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) { context.coordinator.update(map, self) }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private final class TrafficPin: MKPointAnnotation {
            var heading = 0.0
            var icon: Traffic.Icon?
        }
        private var ownIcon: Traffic.Icon?
        private var images: [Traffic.Icon: UIImage] = [:]

        private func image(_ icon: Traffic.Icon?, own: Bool = false) -> UIImage? {
            guard let icon, icon.outline.count >= 6, icon.outline.count.isMultiple(of: 2) else {
                return UIImage(systemName: "airplane", withConfiguration:
                    UIImage.SymbolConfiguration(pointSize: own ? 31 : 20, weight: .bold))
            }
            if let cached = images[icon] { return cached }
            let p = icon.outline
            let format = UIGraphicsImageRendererFormat()
            format.scale = 5
            let result = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 50), format: format).image { renderer in
                let c = renderer.cgContext
                c.translateBy(x: 25, y: 25)
                c.rotate(by: .pi / 2) // Match the right-facing fallback symbol.
                c.move(to: CGPoint(x: 0, y: CGFloat(p[1]) / 10))
                for i in stride(from: 2, to: p.count, by: 2) {
                    c.addLine(to: CGPoint(x: CGFloat(p[i]) / 10, y: CGFloat(p[i+1]) / 10))
                }
                for i in stride(from: p.count-2, through: 0, by: -2) {
                    c.addLine(to: CGPoint(x: -CGFloat(p[i]) / 10, y: CGFloat(p[i+1]) / 10))
                }
                c.closePath()
                c.fillPath()
            }.withRenderingMode(.alwaysTemplate)
            images[icon] = result
            return result
        }

        private final class TrafficView: MKAnnotationView {
            let plane = UIImageView(frame: CGRect(x: 13, y: 18, width: 50, height: 50))
            let label = UILabel()

            override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
                super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
                bounds.size = CGSize(width: 76, height: 68)
                centerOffset = CGPoint(x: 0, y: -9)
                plane.tintColor = .systemYellow
                plane.contentMode = .center
                plane.layer.shadowOpacity = 0.9
                plane.layer.shadowRadius = 2
                label.frame = CGRect(x: 0, y: 0, width: 76, height: 18)
                label.textColor = .systemYellow
                label.backgroundColor = UIColor.black.withAlphaComponent(0.78)
                label.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
                label.textAlignment = .center
                label.adjustsFontSizeToFitWidth = true
                addSubview(plane)
                addSubview(label)
                canShowCallout = true
                displayPriority = MKFeatureDisplayPriority(rawValue: 900)
            }

            required init?(coder: NSCoder) { fatalError("Programmatic view") }
        }
        private var pins: [UInt32: TrafficPin] = [:]
        private var trafficTime: String?
        private var trafficVisible = true
        private var previousNearby = 0
        private let aircraft = MKPointAnnotation()
        private var activePlan: Plan?
        private var activeIndex: Int?
        private var isDirect = false
        private var directLine: MKGeodesicPolyline?
        private var directStart: CLLocationCoordinate2D?
        private var airportID: String?
        private var routeLines: [MKOverlay] = []
        private var fixLabels: [MKAnnotation] = []
        private var layoutLines: [MKOverlay] = []
        private var layoutLabels: [MKAnnotation] = []
        private var lastSequence: Int64?
        private var history: [CLLocationCoordinate2D] = []
        private var trail: MKPolyline?
        private var previousFit = 0
        private var selected: Plan.Fix?
        private var heading = 0.0
        private var onPan: (() -> Void)?
        private var hasAircraft = false
        private var lastTrackTime = Date.distantPast

        func update(_ map: MKMapView, _ view: MovingMap) {
            onPan = { if view.following { view.following = false } }
            let changed = activePlan != view.plan
            let direct = view.frame?.navigation?.method == "DIR EST"
            if changed || activeIndex != view.frame?.navigation?.index || isDirect != direct {
                activePlan = view.plan
                activeIndex = view.frame?.navigation?.index
                isDirect = direct
                drawRoute(map)
            }
            if isDirect, let i = activeIndex, let fixes = activePlan?.waypoints,
               fixes.indices.contains(i), let frame = view.frame, frame.navigation?.ident == fixes[i].ident {
                let p = frame.position.coordinate
                if directStart.map({ MKMapPoint($0).distance(to: MKMapPoint(p)) > 50 }) ?? true {
                    if let directLine { map.removeOverlay(directLine) }
                    let line = MKGeodesicPolyline(coordinates: [p, fixes[i].coordinate], count: 2)
                    line.title = "direct"
                    directLine = line
                    directStart = p
                    map.addOverlay(line)
                }
            }
            let newAirport = view.airport.map { $0.source + $0.icao }
            let layoutWasChanged = airportID != newAirport
            if layoutWasChanged {
                airportID = newAirport
                drawLayout(map, view.airport)
            }
            if previousFit != view.fitRequest || (changed && !view.following && view.airport == nil) {
                previousFit = view.fitRequest
                if newAirport == nil || !layoutWasChanged { fit(map) }
            }
            if view.centerFix != selected {
                selected = view.centerFix
                if let selected { map.setCenter(selected.coordinate, animated: false) }
            }
            updateTraffic(map, view.frame == nil ? nil : view.traffic, view.showTraffic)
            guard let value = view.frame else {
                if hasAircraft { map.removeAnnotation(aircraft) }
                hasAircraft = false
                lastSequence = nil
                history.removeAll()
                clearTrail(map)
                return
            }
            let p = value.position.coordinate
            if previousNearby != view.nearbyRequest {
                previousNearby = view.nearbyRequest
                let span = value.onGround ? 3704.0 : 92600.0
                map.setRegion(.init(center: p, latitudinalMeters: span, longitudinalMeters: span), animated: false)
            }
            heading = value.attitude.headingTrue
            aircraft.coordinate = p
            if !hasAircraft {
                map.addAnnotation(aircraft)
                hasAircraft = true
            }
            if lastSequence != value.sequence && Date().timeIntervalSince(lastTrackTime) >= 0.9 {
                lastSequence = value.sequence
                lastTrackTime = Date()
                if let last = history.last, MKMapPoint(last).distance(to: MKMapPoint(p)) > 80000 {
                    history.removeAll()
                }
                history.append(p)
                if history.count > 1800 { history.removeFirst() }
                clearTrail(map)
            }
            if !view.showTrail { clearTrail(map) }
            else if history.count >= 2 && trail == nil {
                let line = MKPolyline(coordinates: history, count: history.count)
                line.title = "track"
                trail = line
                map.addOverlay(line)
            }
            if view.following {
                let camera = map.camera.copy() as! MKMapCamera
                camera.centerCoordinate = p
                switch view.orientation {
                case .north: camera.heading = 0
                case .track: camera.heading = value.attitude.trackTrue
                case .heading: camera.heading = heading
                }
                map.setCamera(camera, animated: false)
            }
            rotate(map)
        }

        private func updateTraffic(_ map: MKMapView, _ traffic: Traffic?, _ visible: Bool) {
            guard trafficTime != traffic?.timestamp || trafficVisible != visible else { return }
            trafficVisible = visible
            trafficTime = traffic?.timestamp
            if ownIcon != traffic?.ownIcon {
                ownIcon = traffic?.ownIcon
                map.view(for: aircraft)?.image = image(ownIcon, own: true)
            }
            let targets = visible ? (traffic?.targets ?? []) : []
            let ids = Set(targets.map(\.id))
            for id in pins.keys where !ids.contains(id) {
                if let pin = pins.removeValue(forKey: id) { map.removeAnnotation(pin) }
            }
            for target in targets {
                let pin = pins[target.id] ?? TrafficPin()
                pin.coordinate = target.coordinate
                pin.heading = target.headingTrue
                pin.icon = target.icon
                pin.title = target.callsign
                pin.subtitle = target.detail
                if pins[target.id] == nil {
                    pins[target.id] = pin
                    map.addAnnotation(pin)
                } else if let view = map.view(for: pin) as? TrafficView {
                    view.label.text = target.callsign
                    view.plane.image = image(pin.icon)
                }
            }
        }

        // Measure along the screen, including in heading-up mode where the
        // axis-aligned visibleMapRect is wider than the viewport.
        private func pointsPerMeter(_ map: MKMapView) -> CGFloat? {
            guard airportID != nil, map.bounds.width > 0 else { return nil }
            let mid = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
            let a = CLLocation(latitude: map.centerCoordinate.latitude, longitude: map.centerCoordinate.longitude)
            let b = map.convert(CGPoint(x: mid.x + 50, y: mid.y), toCoordinateFrom: map)
            let meters = a.distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
            return meters > 0 && meters.isFinite ? 50 / CGFloat(meters) : nil
        }

        private func size(_ icon: Traffic.Icon?, _ ppm: CGFloat?, minimum: CGFloat = 14) -> (scale: CGFloat, radius: CGFloat) {
            guard let ppm, let icon, let span = icon.spanM, let length = icon.lengthM,
                  let maxPoint = icon.outline.max(), maxPoint > 0 else { return (1, 25) }
            let radius = max(minimum / 2, CGFloat(max(span, length)) * ppm / 2)
            return (radius * 10 / CGFloat(maxPoint), radius)
        }

        private func position(_ view: TrafficView, _ pin: TrafficPin, _ bearing: Double, _ ppm: CGFloat?,
                              minimum: CGFloat = 14) {
            let metrics = size(pin.icon, ppm, minimum: minimum)
            view.displayPriority = ppm == nil ? MKFeatureDisplayPriority(rawValue: 900) : .required
            view.plane.transform = CGAffineTransform(rotationAngle: (pin.heading - bearing - 90) * .pi / 180)
                .scaledBy(x: metrics.scale, y: metrics.scale)
            view.label.center.y = 43 - metrics.radius - 9
        }

        private func rotate(_ map: MKMapView) {
            let ppm = pointsPerMeter(map)
            let factor = size(ownIcon, ppm).scale
            map.view(for: aircraft)?.transform = CGAffineTransform(rotationAngle: (heading - map.camera.heading - 90) * .pi / 180)
                .scaledBy(x: factor, y: factor)
            let visible = pins.values.compactMap { pin -> (TrafficPin, TrafficView, CGPoint)? in
                guard let view = map.view(for: pin) as? TrafficView else { return nil }
                return (pin, view, map.convert(pin.coordinate, toPointTo: map))
            }
            var occupied: [CGRect] = []
            if ppm != nil {
                let own = map.convert(aircraft.coordinate, toPointTo: map)
                let r = size(ownIcon, ppm).radius
                occupied.append(CGRect(x: own.x-r, y: own.y-r, width: 2*r, height: 2*r))
            }
            for (pin, view, point) in visible {
                var minimum: CGFloat = 14
                if ppm != nil && size(pin.icon, ppm).radius <= 7 {
                    for (other, _, p) in visible where other !== pin {
                        minimum = min(minimum, max(8, hypot(p.x-point.x, p.y-point.y)-1))
                    }
                }
                position(view, pin, map.camera.heading, ppm, minimum: minimum)
                view.label.isHidden = false
                let r = size(pin.icon, ppm, minimum: minimum).radius
                occupied.append(CGRect(x: point.x-r, y: point.y-r, width: 2*r, height: 2*r))
            }
            if ppm != nil {
                for (_, view, point) in visible {
                    let rect = view.label.frame.offsetBy(dx: point.x-38, dy: point.y-43)
                    view.label.isHidden = occupied.contains { $0.intersects(rect.insetBy(dx: 0, dy: 1)) }
                    if !view.label.isHidden { occupied.append(rect) }
                }
            }
        }

        private func clearTrail(_ map: MKMapView) {
            if let trail { map.removeOverlay(trail) }
            trail = nil
        }

        private func fit(_ map: MKMapView) {
            guard let fixes = activePlan?.waypoints, let start = fixes.first else { return }
            let first = MKMapPoint(start.coordinate)
            var bounds = MKMapRect(x: first.x, y: first.y, width: 1, height: 1)
            let world = MKMapRect.world.width
            for fix in fixes.dropFirst() {
                var point = MKMapPoint(fix.coordinate)
                if point.x - first.x > world / 2 { point.x -= world }
                if point.x - first.x < -world / 2 { point.x += world }
                bounds = bounds.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            map.camera.heading = 0
            map.setVisibleMapRect(bounds, edgePadding: UIEdgeInsets(top: 90, left: 55, bottom: 90, right: 65), animated: false)
        }

        private func pin(_ text: String, at point: CLLocationCoordinate2D, style: String) -> MKPointAnnotation {
            let mark = MKPointAnnotation()
            mark.coordinate = point
            mark.title = text
            mark.subtitle = style
            return mark
        }

        private func drawRoute(_ map: MKMapView) {
            if let directLine { map.removeOverlay(directLine) }
            directLine = nil
            directStart = nil
            map.removeOverlays(routeLines)
            map.removeAnnotations(fixLabels)
            routeLines.removeAll()
            fixLabels.removeAll()
            guard let fixes = activePlan?.waypoints else { return }
            for (i, fix) in fixes.enumerated() {
                let name = (fix.breakBefore ? "// " : "") + fix.ident
                fixLabels.append(pin(name, at: fix.coordinate, style: fix.breakBefore ? "break" : "fix"))
                guard i > 0, !fix.breakBefore else { continue }
                if isDirect && i <= (activeIndex ?? 0) { continue }
                let line = MKGeodesicPolyline(coordinates: [fixes[i-1].coordinate, fix.coordinate], count: 2)
                line.title = i == activeIndex ? "active" : (i < (activeIndex ?? 0) ? "past" : "future")
                routeLines.append(line)
            }
            map.addOverlays(routeLines)
            map.addAnnotations(fixLabels)
        }

        private func drawLayout(_ map: MKMapView, _ airport: Airport?) {
            map.removeOverlays(layoutLines)
            map.removeAnnotations(layoutLabels)
            layoutLines.removeAll()
            layoutLabels.removeAll()
            guard let airport else { return }
            var groups: [String: [MKPolyline]] = [:]
            var seen = Set<String>()
            for feature in airport.features {
                let points = feature.geometry.points
                let kind = feature.properties.kind
                let label = feature.properties.name
                guard let point = points.first else { continue }
                if kind == "stand" {
                    layoutLabels.append(pin(label, at: point, style: kind))
                } else if points.count >= 2 {
                    groups[kind, default: []].append(MKPolyline(coordinates: points, count: points.count))
                    if !label.isEmpty && seen.insert(kind + label).inserted {
                        let mid = CLLocationCoordinate2D(latitude: (point.latitude + points[1].latitude) / 2,
                                                        longitude: (point.longitude + points[1].longitude) / 2)
                        layoutLabels.append(pin(label, at: mid, style: kind))
                    }
                }
            }
            for kind in ["taxi", "runway"] {
                guard let lines = groups[kind] else { continue }
                let overlay = MKMultiPolyline(lines)
                overlay.title = kind
                layoutLines.append(overlay)
            }
            map.addOverlays(layoutLines)
            map.addAnnotations(layoutLabels)
            map.setRegion(.init(center: airport.center.coordinate, latitudinalMeters: 6500, longitudinalMeters: 7500), animated: false)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let pen: MKOverlayPathRenderer
            if let lines = overlay as? MKMultiPolyline { pen = MKMultiPolylineRenderer(multiPolyline: lines) }
            else if let line = overlay as? MKPolyline { pen = MKPolylineRenderer(polyline: line) }
            else { return MKOverlayRenderer(overlay: overlay) }
            let style = (overlay as? MKShape)?.title
            switch style {
            case "runway": pen.strokeColor = .lightGray; pen.lineWidth = 9
            case "taxi": pen.strokeColor = .systemYellow; pen.lineWidth = 2
            case "track": pen.strokeColor = .cyan; pen.lineWidth = 2
            case "direct": pen.strokeColor = .systemPink; pen.lineWidth = 4; pen.lineDashPattern = [8, 4]
            case "past": pen.strokeColor = .gray; pen.lineWidth = 2
            default: pen.strokeColor = .systemPink; pen.lineWidth = style == "active" ? 5 : 2
            }
            pen.lineCap = .round
            return pen
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let point = annotation as? MKPointAnnotation else { return nil }
            if let pin = point as? TrafficPin {
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: "traffic") as? TrafficView ??
                    TrafficView(annotation: pin, reuseIdentifier: "traffic")
                view.annotation = pin
                view.label.text = pin.title
                view.plane.image = image(pin.icon)
                position(view, pin, mapView.camera.heading, pointsPerMeter(mapView))
                return view
            }
            if point === aircraft {
                let view = MKAnnotationView(annotation: point, reuseIdentifier: nil)
                view.tintColor = .cyan
                view.image = image(ownIcon, own: true)
                view.displayPriority = .required
                view.zPriority = .max
                view.layer.shadowOpacity = 0.85
                view.layer.shadowRadius = 3
                return view
            }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "mark") ??
                MKAnnotationView(annotation: point, reuseIdentifier: "mark")
            view.annotation = point
            let label = view.subviews.compactMap { $0 as? UILabel }.first ?? UILabel()
            if label.superview == nil { view.addSubview(label) }
            label.text = point.title
            label.textAlignment = .center
            label.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
            label.textColor = ["taxi","break"].contains(point.subtitle ?? "") ? .systemYellow : .white
            label.sizeToFit()
            view.frame.size = CGSize(width: label.bounds.width + 10, height: 20)
            label.frame = view.bounds
            view.centerOffset = CGPoint(x: 0, y: -11)
            view.backgroundColor = UIColor.black.withAlphaComponent(0.78)
            view.layer.cornerRadius = 4
            view.displayPriority = point.subtitle == "stand" ? .defaultLow : .defaultHigh
            return view
        }

        @objc func panned(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began { onPan?() }
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { rotate(mapView) }
    }
}
