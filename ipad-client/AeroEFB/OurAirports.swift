import Foundation
import TabularData

struct Airport: Identifiable, Sendable {
    let id, name, type, city, country, region: String
    let icao, iata, gps, local, elevation: String
    let lat, lon: Double
    let scheduled: Bool

    var kind: String {
        switch type {
        case "large_airport": return "大型机场"
        case "medium_airport": return "中型机场"
        case "small_airport": return "小型机场"
        case "heliport": return "直升机场"
        case "seaplane_base": return "水上机场"
        case "balloonport": return "气球起降场"
        case "closed", "closed_airport": return "已关闭"
        default: return type
        }
    }

    struct Runway: Identifiable, Sendable {
        let id, low, high, length, width, surface: String
        let lighted, closed: Bool
    }
    struct Frequency: Identifiable, Sendable {
        let id, type, description, mhz: String
    }
    struct Details: Sendable {
        let airport: Airport
        let runways: [Runway]
        let frequencies: [Frequency]
    }
}

private extension DataFrame.Row {
    func text(_ column: String) -> String { self[column, String.self] ?? "" }
}

// Keep CSV parsing and searches off the main actor, even on first use.
actor OurAirports {
    static let shared = OurAirports()
    private var airports: [Airport] = []
    private var byIdent: [String: Int] = [:]
    private var searchText: [String] = []
    private var runways: [String: [Airport.Runway]] = [:]
    private var frequencies: [String: [Airport.Frequency]] = [:]

    private func read(_ name: String, _ columns: [String]) throws -> DataFrame {
        guard let url = Bundle.main.url(forResource: name, withExtension: "csv", subdirectory: "ourairports")
        else { throw CocoaError(.fileNoSuchFile) }
        // Preserve leading zeros on runway identifiers and local codes.
        let types = Dictionary(uniqueKeysWithValues: columns.map { ($0, CSVType.string) })
        return try DataFrame(contentsOfCSVFile: url, columns: columns, types: types,
                             options: CSVReadingOptions(nilEncodings: [""]))
    }

    private func load() throws {
        guard airports.isEmpty else { return }
        let data = try read("airports", ["ident", "type", "name", "latitude_deg", "longitude_deg", "elevation_ft",
                                         "iso_country", "iso_region", "municipality", "scheduled_service",
                                         "icao_code", "iata_code", "gps_code", "local_code", "keywords"])
        for row in data.rows {
            guard let lat = Double(row.text("latitude_deg")), let lon = Double(row.text("longitude_deg")) else { continue }
            let a = Airport(id: row.text("ident"), name: row.text("name"), type: row.text("type"),
                            city: row.text("municipality"), country: row.text("iso_country"), region: row.text("iso_region"),
                            icao: row.text("icao_code"), iata: row.text("iata_code"), gps: row.text("gps_code"),
                            local: row.text("local_code"), elevation: row.text("elevation_ft"),
                            lat: lat, lon: lon, scheduled: row.text("scheduled_service") == "yes")
            byIdent[a.id] = airports.count
            airports.append(a)
            searchText.append([a.name, a.city, row.text("keywords")].joined(separator: "\n").uppercased())
        }
    }

    func search(_ query: String) throws -> [Airport] {
        try load()
        let key = query.uppercased()
        guard !key.isEmpty else { return [] }
        var matches = [[Airport]](repeating: [], count: 5)
        for (i, a) in airports.enumerated() {
            if i % 1024 == 0 { try Task.checkCancellation() }
            let rank: Int
            if a.id == key || a.icao == key { rank = 0 }
            else if a.iata == key || a.gps == key || a.local == key { rank = 1 }
            else if a.id.hasPrefix(key) || a.icao.hasPrefix(key) || a.iata.hasPrefix(key) { rank = 2 }
            else if searchText[i].contains(key) { rank = a.scheduled ? 3 : 4 }
            else { continue }
            if matches[rank].count < 60 { matches[rank].append(a) }
        }
        return Array(matches.joined().prefix(60))
    }

    func details(_ code: String) throws -> Airport.Details? {
        try load()
        guard let index = byIdent[code] ?? airports.firstIndex(where: { $0.icao == code || $0.gps == code })
        else { return nil }
        let airport = airports[index]
        if runways.isEmpty {
            let data = try read("runways", ["id", "airport_ident", "le_ident", "he_ident", "length_ft", "width_ft",
                                            "surface", "lighted", "closed"])
            for row in data.rows {
                let runway = Airport.Runway(id: row.text("id"), low: row.text("le_ident"), high: row.text("he_ident"),
                                            length: row.text("length_ft"), width: row.text("width_ft"),
                                            surface: row.text("surface"), lighted: row.text("lighted") == "1",
                                            closed: row.text("closed") == "1")
                runways[row.text("airport_ident"), default: []].append(runway)
            }
        }
        if frequencies.isEmpty {
            let data = try read("airport-frequencies", ["id", "airport_ident", "type", "description", "frequency_mhz"])
            for row in data.rows {
                let frequency = Airport.Frequency(id: row.text("id"), type: row.text("type"),
                                                  description: row.text("description"), mhz: row.text("frequency_mhz"))
                frequencies[row.text("airport_ident"), default: []].append(frequency)
            }
        }
        return .init(airport: airport, runways: runways[airport.id] ?? [], frequencies: frequencies[airport.id] ?? [])
    }
}
