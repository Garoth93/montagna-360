import Foundation

/// Any place the user can pick: ski resort, summit, pass, locality/address
/// or a point on the map. Used by plans, Go/No-Go and the map.
public struct PlaceRef: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case resort, peak, pass, locality, point

        public var title: String {
            switch self {
            case .resort: return "Comprensorio"
            case .peak: return "Cima"
            case .pass: return "Passo"
            case .locality: return "Località"
            case .point: return "Punto sulla mappa"
            }
        }

        public var icon: String {
            switch self {
            case .resort: return "figure.skiing.downhill"
            case .peak: return "mountain.2.fill"
            case .pass: return "road.lanes.curved.right"
            case .locality: return "mappin.and.ellipse"
            case .point: return "mappin"
            }
        }
    }

    public var kind: Kind
    public var name: String
    public var lat: Double
    public var lon: Double
    /// Reference altitude for weather and bulletin (slopes for resorts).
    public var elevation: Double
    public var avalancheRegion: String
    public var peakID: String?
    public var resortID: String?

    public init(kind: Kind, name: String, lat: Double, lon: Double, elevation: Double, avalancheRegion: String = "IT-34",
                peakID: String? = nil, resortID: String? = nil) {
        self.kind = kind; self.name = name; self.lat = lat; self.lon = lon; self.elevation = elevation
        self.avalancheRegion = avalancheRegion; self.peakID = peakID; self.resortID = resortID
    }

    public var coordinate: Coordinate { Coordinate(lat: lat, lon: lon) }

    public init(peak: Peak, avalancheRegion: String = "IT-34") {
        self.init(kind: peak.kind == .pass ? .pass : .peak, name: peak.name, lat: peak.lat, lon: peak.lon,
                  elevation: peak.elevation ?? 2000, avalancheRegion: avalancheRegion, peakID: peak.id)
    }

    public init(resort: Resort) {
        self.init(kind: .resort, name: resort.name, lat: resort.lat, lon: resort.lon, elevation: resort.elevation,
                  avalancheRegion: resort.avalancheRegion, resortID: resort.id)
    }

    /// Go/No-Go target for this place (same id as the owner, e.g. a plan).
    public func goTarget(id: UUID) -> GoTarget {
        GoTarget(id: id, name: name, coordinate: coordinate, elevation: elevation, avalancheRegion: avalancheRegion, peakID: peakID)
    }

    /// Best guess of the avalanche bulletin region from the coordinates
    /// (coarse boxes; the user can change it).
    public static func guessAvalancheRegion(_ c: Coordinate) -> String {
        if let r = Resort.nearest(to: c, within: 15_000) { return r.avalancheRegion }
        if c.lat > 46.35 && c.lon > 10.4 && c.lon < 12.48 && !(c.lat < 46.6 && c.lon > 11.8) { return "IT-32-BZ" }
        if c.lon > 12.48 && c.lat > 45.9 { return c.lon > 12.7 ? "IT-36" : "IT-34" }
        if c.lon > 11.75 && c.lat > 45.7 { return "IT-34" }
        if c.lon > 10.45 && c.lon <= 11.95 && c.lat > 45.75 { return "IT-32-TN" }
        if c.lon > 9.0 && c.lon <= 10.45 && c.lat > 45.6 { return "IT-25" }
        if c.lon <= 7.95 && c.lat > 45.45 { return "IT-23" }
        if c.lon <= 9.0 { return "IT-21" }
        return "IT-34"
    }
}

/// Main ski resorts (curated). Coordinates are the centre of the area,
/// `elevation` a typical altitude of the slopes; `statusURL` is the page with
/// the lifts open (when known).
public struct Resort: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var group: String
    public var lat: Double
    public var lon: Double
    public var elevation: Double
    public var avalancheRegion: String
    public var statusURL: String?

    public var coordinate: Coordinate { Coordinate(lat: lat, lon: lon) }

    static func dss(_ id: String, _ name: String, _ lat: Double, _ lon: Double, _ ele: Double, _ region: String, slug: String? = nil) -> Resort {
        Resort(id: id, name: name, group: "Dolomiti Superski", lat: lat, lon: lon, elevation: ele, avalancheRegion: region,
               statusURL: slug.map { "https://www.dolomitisuperski.com/en/widgets/\($0)/lifts" } ?? "https://www.dolomitisuperski.com/en/live-info")
    }

    static func other(_ id: String, _ name: String, _ group: String, _ lat: Double, _ lon: Double, _ ele: Double, _ region: String) -> Resort {
        Resort(id: id, name: name, group: group, lat: lat, lon: lon, elevation: ele, avalancheRegion: region, statusURL: nil)
    }

    public static let catalog: [Resort] = [
        dss("dss-cortina", "Cortina d'Ampezzo", 46.537, 12.136, 2000, "IT-34", slug: "cortina-d-ampezzo"),
        dss("dss-kronplatz", "Plan de Corones", 46.737, 11.958, 2000, "IT-32-BZ"),
        dss("dss-altabadia", "Alta Badia", 46.549, 11.873, 2000, "IT-32-BZ", slug: "Alta-badia"),
        dss("dss-gardena", "Val Gardena / Alpe di Siusi", 46.557, 11.758, 2000, "IT-32-BZ", slug: "Val-gardena"),
        dss("dss-fassa", "Val di Fassa / Carezza", 46.477, 11.772, 2100, "IT-32-TN", slug: "Val-di-fassa"),
        dss("dss-arabba", "Arabba / Marmolada", 46.497, 11.874, 2100, "IT-34"),
        dss("dss-3cime", "3 Cime Dolomiti", 46.700, 12.360, 1900, "IT-32-BZ"),
        dss("dss-fiemme", "Val di Fiemme / Obereggen", 46.380, 11.530, 2000, "IT-32-TN"),
        dss("dss-sanmartino", "San Martino di Castrozza / Passo Rolle", 46.262, 11.801, 2000, "IT-32-TN"),
        dss("dss-isarco", "Valle Isarco (Plose)", 46.690, 11.720, 2000, "IT-32-BZ"),
        dss("dss-trevalli", "Tre Valli (San Pellegrino, Falcade, Alpe Lusia)", 46.380, 11.790, 2000, "IT-32-TN"),
        dss("dss-civetta", "Civetta (Alleghe, Zoldo)", 46.410, 12.030, 1800, "IT-34"),
        other("campiglio", "Madonna di Campiglio", "Trentino", 46.229, 10.826, 2000, "IT-32-TN"),
        other("folgaria", "Folgaria / Lavarone", "Trentino", 45.918, 11.170, 1600, "IT-32-TN"),
        other("paganella", "Paganella (Andalo)", "Trentino", 46.165, 11.004, 1700, "IT-32-TN"),
        other("tonale", "Pontedilegno-Tonale", "Trentino / Lombardia", 46.259, 10.584, 2200, "IT-32-TN"),
        other("livigno", "Livigno", "Lombardia", 46.538, 10.136, 2300, "IT-25"),
        other("bormio", "Bormio", "Lombardia", 46.467, 10.371, 2000, "IT-25"),
        other("aprica", "Aprica", "Lombardia", 46.153, 10.150, 1800, "IT-25"),
        other("cervinia", "Cervinia", "Valle d'Aosta", 45.934, 7.631, 2800, "IT-23"),
        other("monterosa", "Monterosa Ski", "Valle d'Aosta", 45.832, 7.725, 2200, "IT-23"),
        other("courmayeur", "Courmayeur", "Valle d'Aosta", 45.790, 6.970, 2000, "IT-23"),
        other("lathuile", "La Thuile", "Valle d'Aosta", 45.714, 6.952, 2000, "IT-23"),
        other("pila", "Pila", "Valle d'Aosta", 45.680, 7.310, 2100, "IT-23"),
        other("vialattea", "Via Lattea (Sestriere)", "Piemonte", 44.957, 6.879, 2200, "IT-21"),
        other("bardonecchia", "Bardonecchia", "Piemonte", 45.075, 6.700, 1800, "IT-21"),
        other("asiago", "Altopiano di Asiago", "Veneto", 45.870, 11.510, 1500, "IT-34"),
        other("nevegal", "Nevegal", "Veneto", 46.100, 12.290, 1300, "IT-34"),
        other("piancavallo", "Piancavallo", "Friuli Venezia Giulia", 46.105, 12.520, 1500, "IT-36"),
        other("sellanevea", "Sella Nevea", "Friuli Venezia Giulia", 46.390, 13.480, 1500, "IT-36"),
        other("tarvisio", "Tarvisio", "Friuli Venezia Giulia", 46.505, 13.585, 1300, "IT-36"),
        other("merano2000", "Merano 2000", "Alto Adige", 46.680, 11.240, 2000, "IT-32-BZ")
    ]

    public static func resort(id: String?) -> Resort? { id.flatMap { i in catalog.first { $0.id == i } } }

    public static var groups: [String] {
        catalog.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    public static func search(_ q: String) -> [Resort] {
        let f = Search.fold(q)
        guard !f.isEmpty else { return catalog }
        return catalog.filter { Search.fold($0.name).contains(f) || Search.fold($0.group).contains(f) }
    }

    /// Nearest resort to a point (within `meters`).
    public static func nearest(to c: Coordinate, within meters: Double = 15_000) -> Resort? {
        catalog.map { ($0, Geo.distance(c, $0.coordinate)) }.filter { $0.1 <= meters }.min { $0.1 < $1.1 }?.0
    }
}

/// Lifts open / total, read from a resort's lift table page.
public struct LiftStatus: Codable, Equatable, Sendable {
    public var open: Int
    public var total: Int
    public var openNames: [String]
    public var fetchedAt: Date

    public var fraction: Double { total > 0 ? Double(open) / Double(total) : 0 }

    /// Reads an HTML table (or markdown-like rows) and counts the rows whose
    /// status says open / closed in Italian, English or German.
    public static func parse(_ html: String, fetchedAt: Date = Date()) -> LiftStatus? {
        let openWords = ["aperto", "open", "offen", "geöffnet", "in funzione"]
        let closedWords = ["chiuso", "closed", "geschlossen", "fuori servizio"]
        var open = 0, closed = 0
        var names: [String] = []
        // Rows: <tr>…</tr> in HTML, otherwise lines.
        let rows: [String]
        if html.range(of: "<tr", options: .caseInsensitive) != nil {
            rows = html.components(separatedBy: "<tr").dropFirst().map { String($0) }
        } else {
            rows = html.components(separatedBy: "\n")
        }
        for raw in rows {
            let marked = raw.replacingOccurrences(of: "</td>", with: "|", options: .caseInsensitive)
                .replacingOccurrences(of: "</th>", with: "|", options: .caseInsensitive)
            let cells = AvalancheBulletin.stripHTML(marked).split(separator: "|")
                .map { Search.fold(String($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard cells.count >= 2 else { continue }
            // Header rows ("status") are skipped.
            if cells.contains(where: { $0 == "status" || $0 == "stato" }) { continue }
            func has(_ words: [String]) -> Bool { cells.contains { c in words.contains { c == $0 || c.hasPrefix($0 + " ") } } }
            if has(closedWords) {
                closed += 1
            } else if has(openWords) {
                open += 1
                names.append(cells[0])
            }
        }
        guard open + closed > 0 else { return nil }
        return LiftStatus(open: open, total: open + closed, openNames: names, fetchedAt: fetchedAt)
    }
}

/// A planned outing: "on the 20th I'll be at San Pellegrino".
public struct PlannedOuting: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case planned, done, skipped }

    public var id: UUID
    public var date: Date
    public var place: PlaceRef
    public var kind: ActivityKind
    public var note: String
    public var backpackID: UUID?
    public var status: Status
    public var outingID: UUID?
    public var createdAt: Date

    public init(id: UUID = UUID(), date: Date, place: PlaceRef, kind: ActivityKind, note: String = "",
                backpackID: UUID? = nil, status: Status = .planned, outingID: UUID? = nil, createdAt: Date = Date()) {
        self.id = id; self.date = date; self.place = place; self.kind = kind; self.note = note
        self.backpackID = backpackID; self.status = status; self.outingID = outingID; self.createdAt = createdAt
    }

    public var goTarget: GoTarget { place.goTarget(id: id) }
}

public enum PlanLogic {
    public static func daysUntil(_ p: PlannedOuting, now: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: p.date)).day ?? 0
    }

    /// Planned and not in the past (today included).
    public static func upcoming(_ plans: [PlannedOuting], now: Date = Date(), calendar: Calendar = .current) -> [PlannedOuting] {
        plans.filter { $0.status == .planned && daysUntil($0, now: now, calendar: calendar) >= 0 }.sorted { $0.date < $1.date }
    }

    public static func past(_ plans: [PlannedOuting], now: Date = Date(), calendar: Calendar = .current) -> [PlannedOuting] {
        plans.filter { $0.status != .planned || daysUntil($0, now: now, calendar: calendar) < 0 }.sorted { $0.date > $1.date }
    }

    /// Go/No-Go window for the plan's day (8–16).
    public static func window(_ p: PlannedOuting, now: Date = Date(), calendar: Calendar = .current) -> GoDayWindow {
        GoDayWindow.forDay(offset: daysUntil(p, now: now, calendar: calendar), now: now, calendar: calendar)
    }

    /// The forecast covers 7 days: before that the score is not meaningful.
    public static func hasForecast(_ p: PlannedOuting, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        (0...6).contains(daysUntil(p, now: now, calendar: calendar))
    }

    /// Evening before at 19:00 (or nil if already past).
    public static func reminderDate(_ p: PlannedOuting, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let day = calendar.startOfDay(for: p.date)
        guard let eve = calendar.date(byAdding: .day, value: -1, to: day),
              let at = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: eve), at > now else { return nil }
        return at
    }

    /// The outing that fulfilled a plan: same day and near the place (or
    /// a stamp of the same summit/pass, or the same ski area).
    public static func match(_ p: PlannedOuting, outings: [Outing], stamps: [SummitStamp], calendar: Calendar = .current) -> Outing? {
        let sameDay = outings.filter { calendar.isDate($0.start, inSameDayAs: p.date) }
        if let peak = p.place.peakID,
           let s = stamps.first(where: { $0.peakID == peak && calendar.isDate($0.date, inSameDayAs: p.date) }),
           let o = sameDay.first(where: { $0.id == s.outingID }) { return o }
        return sameDay.min { a, b in distance(a, p) < distance(b, p) }.flatMap { distance($0, p) <= 20_000 ? $0 : nil }
    }

    static func distance(_ o: Outing, _ p: PlannedOuting) -> Double {
        o.startCoordinate.map { Geo.distance($0, p.place.coordinate) } ?? .infinity
    }

    /// Plans whose day has come with a matching outing → done.
    public static func autoComplete(_ plans: [PlannedOuting], outings: [Outing], stamps: [SummitStamp], calendar: Calendar = .current) -> [UUID: UUID] {
        var out: [UUID: UUID] = [:]
        for p in plans where p.status == .planned {
            if let o = match(p, outings: outings, stamps: stamps, calendar: calendar) { out[p.id] = o.id }
        }
        return out
    }

    /// Backpack template that fits the kind of outing.
    public static func suggestedBackpack(for kind: ActivityKind, backpacks: [Backpack]) -> Backpack? {
        let names: [String]
        switch kind {
        case .skiTouring, .nordicSki: names = ["scialpinismo"]
        case .resortSki, .snowboard: names = ["sci in pista"]
        case .snowshoe: names = ["ciaspole"]
        case .ferrata, .climbing: names = ["ferrata"]
        case .trailRun, .run: names = ["corsa"]
        default: names = ["escursione"]
        }
        return backpacks.first { b in names.contains { Search.fold(b.name).contains($0) } }
    }
}
