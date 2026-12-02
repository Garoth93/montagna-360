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

    /// Camera distance (m) that frames all the coordinates.
    public static func cameraDistance(_ cs: [Coordinate]) -> Double {
        guard let box = BoundingBox(coordinates: cs) else { return 3_000_000 }
        let span = Geo.distance(Coordinate(lat: box.minLat, lon: box.minLon), Coordinate(lat: box.maxLat, lon: box.maxLon))
        return min(12_000_000, max(30_000, span * 2.2))
    }
}
