import Foundation
import CoreLocation

struct Location: Decodable {
    let lat, lon: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

struct Status: Decodable {
    let mode, state: String
    let connected: Bool
    let valid: Bool
    let planError: String?

    var label: String {
        switch state {
        case "running": return "已连接"
        case "paused": return "暂停"
        case "menu": return "模拟器菜单"
        case "stale": return "数据过期"
        case "sdkMissing": return "缺少 SDK"
        default: return "等待模拟器"
        }
    }
}

struct Traffic: Decodable {
    struct Icon: Decodable, Hashable {
        let model: String
        let outline: [Int]
        let spanM, lengthM: Double?
    }
    let ownIcon: Icon?
    struct Target: Decodable {
        let icon: Icon?
        let id: UInt32
        let callsign: String
        let lat, lon, altitudeFt, headingTrue, gsKt: Double
        let onGround: Bool
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
        var detail: String {
            let altitude = onGround ? "地面" : String(format: "%.0f ft", altitudeFt)
            return (icon.map { $0.model + " · " } ?? "") + altitude +
                String(format: " · %.0f kt · %03d°T", gsKt, Int(headingTrue.rounded()) % 360)
        }
    }
    let timestamp: String?
    let targets: [Target]
}

struct Telemetry: Decodable {
    struct Avionics: Decodable {
        struct Guidance: Decodable {
            let localizer, glideslope: String
        }
        let guidance: Guidance?
        let departureIcao, arrivalIcao, alternateIcao, routeState: String?
        let temporaryPlan, holdActive: Bool?
        var routeLabel: String {
            let labels = [
                "waiting":"等待连接", "connected":"插件已连接", "requested":"等待机载应答",
                "resolving":"正在解析机载航点", "received":"已收到航电航路", "partial":"应答仅含部分可定位航点",
                "noPlugin":"插件未连接", "notReady":"请求接口未就绪", "noReply":"未收到机载应答",
                "unsupported":"接口不可用", "invalid":"无效应答", "mismatch":"与机载机场不符",
                "empty":"应答无航路", "expired":"应答已过期", "unresolved":"机场解析失败",
                "temporary":"临时计划待确认"
            ]
            return labels[routeState ?? ""] ?? "未知"
        }
        let checkProcedures: Bool?
        var approachModes: String {
            func label(_ mode: String?) -> String {
                switch mode {
                case "armed": return "预位"
                case "captured": return "截获"
                default: return "未知"
                }
            }
            return "模拟器 AP · LOC " + label(guidance?.localizer) + " / G/S " + label(guidance?.glideslope)
        }
        let source, selector: String
        let from, to: Int
        let managed, dashed, autoTune: Bool
        let selectedDegrees, ilsMhz, planDistanceNm: Double?
        let localizerDots, glideslopeDots: Double
        var fcu: String {
            let value = selectedDegrees.map { String(format: "%03.0f°", $0) } ?? "---"
            return selector + " " + value + (managed ? "  ·  管理 ●" : dashed ? "" : "  ·  选择")
        }
    }
    let avionics: Avionics?
    struct Aircraft: Decodable { let title, callsign: String }
    struct Position: Decodable {
        let lat, lon, altitudeFt, indicatedFt, aglFt: Double
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    }
    struct Speed: Decodable { let iasKt, tasKt, gsKt, mach, verticalFpm: Double }
    struct Attitude: Decodable { let headingTrue, headingMagnetic, trackTrue, pitch, bank: Double }
    struct Weather: Decodable { let windDirection, windSpeedKt, temperatureC: Double }
    struct Navigation: Decodable {
        let ident, method: String
        let index: Int
        let distanceNm: Double
        let etaUtc: String?

        var eta: String {
            guard let etaUtc else { return "—" }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let time = iso.date(from: etaUtc) ?? ISO8601DateFormatter().date(from: etaUtc) else { return "—" }
            return time.utc
        }
    }
    let sequence: Int64
    let aircraft: Aircraft
    let position: Position
    let speed: Speed
    let attitude: Attitude
    let environment: Weather
    let navigation: Navigation?
    let paused, onGround: Bool
}

struct Plan: Decodable, Equatable {
    struct Fix: Decodable, Equatable {
        let ident: String
        let lat, lon: Double
        let breakBefore: Bool
        let segment: String?
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    }
    let source, origin, destination: String
    let endpointsOnly: Bool?
    let departureRunway, arrivalRunway: String?
    let sid, star, approach: String?
    let procedureChanges: [String]?
    let reportedLegs: [String]?
    let trailingDiscontinuity: Bool?
    var routeTitle: String { origin + " → " + (destination.isEmpty ? "未设目的地" : destination) }
    var sourceLabel: String { endpointsOnly == true ? source + " · 仅起降点" : source }
    let waypoints: [Fix]
    let cruise, alternate, airac: String?
}

struct Airport: Decodable {
    struct Frequency: Decodable { let name: String; let mhz: Double }
    struct Feature: Decodable {
        struct Properties: Decodable { let kind, name: String }
        struct Geometry: Decodable {
            enum CodingKeys: String, CodingKey { case type, coordinates }
            let points: [CLLocationCoordinate2D]
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                let type = try c.decode(String.self, forKey: .type)
                let coords = type == "Point"
                    ? [try c.decode([Double].self, forKey: .coordinates)]
                    : try c.decode([[Double]].self, forKey: .coordinates)
                points = coords.compactMap { p in
                    guard p.count == 2, abs(p[0]) <= 180, abs(p[1]) <= 90 else { return nil }
                    return CLLocationCoordinate2D(latitude: p[1], longitude: p[0])
                }
            }
        }
        let properties: Properties
        let geometry: Geometry
    }
    let icao, name, source: String
    let center: Location
    let frequencies: [Frequency]
    let features: [Feature]
}

extension Date {
    var utc: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return String(format: "%02d:%02d:%02d Z", calendar.component(.hour, from: self),
                      calendar.component(.minute, from: self), calendar.component(.second, from: self))
    }
}
