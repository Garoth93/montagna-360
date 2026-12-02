import Foundation

/// A place on the 3D map: where you went, how often, when.
public struct MapPlace: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: PlaceRef.Kind
    public var coordinate: Coordinate
    public var outingIDs: [UUID]
    public var dates: [Date]
    public var mainKind: ActivityKind

    public var visits: Int { Set(dates.map { Int($0.timeIntervalSince1970 / 86_400) }).count }
    public var lastDate: Date? { dates.max() }
    public var firstDate: Date? { dates.min() }
}

/// One bubble on the globe: a place, or several close places when zoomed out.
public struct MapCluster: Identifiable, Equatable, Sendable {
    public var places: [MapPlace]

    public init(places: [MapPlace]) {
        self.places = places.sorted { $0.visits > $1.visits }
    }

    public var id: String { places.map(\.id).sorted().joined(separator: "|") }
    public var isSingle: Bool { places.count == 1 }
    public var visits: Int { places.reduce(0) { $0 + $1.visits } }
    /// The most visited place names the bubble.
    public var name: String { isSingle ? places[0].name : "\(places[0].name) e altri \(places.count - 1)" }
    public var mainKind: ActivityKind { places[0].mainKind }
    public var kind: PlaceRef.Kind { places[0].kind }
    public var outingIDs: [UUID] { places.flatMap(\.outingIDs) }
    public var coordinate: Coordinate {
        // Weighted by visits: the bubble sits where you go most.
        let w = Double(max(1, visits))
        return Coordinate(lat: places.reduce(0) { $0 + $1.coordinate.lat * Double(max(1, $1.visits)) } / w,
                          lon: places.reduce(0) { $0 + $1.coordinate.lon * Double(max(1, $1.visits)) } / w)
    }
}

public enum MapLogic {
    /// Groups outings by place: the highest summit or pass stamped, else the
    /// ski area, else a ~3 km grid cell around the start. `name(for:)`
    /// names grid cells (nearest resort/peak, …).
    public static func places(outings: [Outing], stamps: [SummitStamp],
                              name: (Coordinate) -> String? = { _ in nil }) -> [MapPlace] {
        let stampByID = Dictionary(stamps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var groups: [String: (name: String, kind: PlaceRef.Kind, coords: [Coordinate], fixed: Coordinate?, ids: [UUID], dates: [Date], kinds: [ActivityKind])] = [:]
        for o in outings {
            let own = o.summitStampIDs.compactMap { stampByID[$0] }
            let key: String, label: String, kind: PlaceRef.Kind
            var fixed: Coordinate?
            if let top = own.max(by: { ($0.elevation ?? 0) < ($1.elevation ?? 0) }) {
                key = "peak:\(top.peakID)"; label = top.peakName; kind = top.kind == .pass ? .pass : .peak; fixed = top.coordinate
            } else if let area = o.area, o.kind == .resortSki || o.kind == .snowboard {
                key = "area:\(area)"; label = area; kind = .resort
            } else if let c = o.startCoordinate {
                key = "grid:\(Int(floor(c.lat / 0.03))):\(Int(floor(c.lon / 0.03)))"; label = ""; kind = .locality
            } else { continue }
            guard let c = fixed ?? o.startCoordinate else { continue }
            var g = groups[key] ?? (name: label, kind: kind, coords: [], fixed: fixed, ids: [], dates: [], kinds: [])
            g.coords.append(c); g.ids.append(o.id); g.dates.append(o.start); g.kinds.append(o.kind)
            groups[key] = g
        }
        return groups.map { key, g in
            let c = g.fixed ?? Coordinate(lat: g.coords.map(\.lat).reduce(0, +) / Double(g.coords.count),
                                          lon: g.coords.map(\.lon).reduce(0, +) / Double(g.coords.count))
            let main = Dictionary(grouping: g.kinds, by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? .other
            let label = g.name.isEmpty ? (name(c) ?? "Zona \(main.title.lowercased())") : g.name
            return MapPlace(id: key, name: label, kind: g.kind, coordinate: c, outingIDs: g.ids, dates: g.dates.sorted(), mainKind: main)
        }.sorted { ($0.lastDate ?? .distantPast) > ($1.lastDate ?? .distantPast) }
    }

    public struct Stop: Equatable, Sendable {
        public var placeID: String
        public var date: Date
    }

    /// The season in date order, one stop per change of place.
    public static func route(_ places: [MapPlace]) -> [Stop] {
        var all: [Stop] = []
        for p in places { for d in p.dates { all.append(Stop(placeID: p.id, date: d)) } }
        all.sort { $0.date < $1.date }
        var out: [Stop] = []
        for s in all where out.last?.placeID != s.placeID { out.append(s) }
        return out
    }

    /// Grid cell (degrees) used to group nearby places at a camera
    /// distance: far away one bubble per area, close up every place.
    public static func clusterCell(distance: Double) -> Double {
        switch distance {
        case 4_000_000...: return 3
        case 1_500_000...: return 1
        case 500_000...: return 0.3
        case 150_000...: return 0.08
        default: return 0
        }
    }

    /// Places merged per grid cell; a cell with one place keeps it as is.
    public static func cluster(_ places: [MapPlace], cell: Double) -> [MapCluster] {
        guard cell > 0 else { return places.map { MapCluster(places: [$0]) } }
        let groups = Dictionary(grouping: places) { p in "\(Int(floor(p.coordinate.lat / cell))):\(Int(floor(p.coordinate.lon / cell)))" }
        return groups.values.map { MapCluster(places: $0) }.sorted { $0.visits > $1.visits }
    }

    /// Camera distance (m) that frames all the coordinates.
    public static func cameraDistance(_ cs: [Coordinate]) -> Double {
        guard let box = BoundingBox(coordinates: cs) else { return 3_000_000 }
        let span = Geo.distance(Coordinate(lat: box.minLat, lon: box.minLon), Coordinate(lat: box.maxLat, lon: box.maxLon))
        return min(12_000_000, max(30_000, span * 2.2))
    }
}
