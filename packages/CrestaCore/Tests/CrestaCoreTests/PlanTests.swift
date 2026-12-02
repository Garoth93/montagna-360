import XCTest
@testable import CrestaCore

final class PlanTests: XCTestCase {
    let place = PlaceRef(kind: .locality, name: "Località test", lat: 10, lon: 20, elevation: 1900)

    func testUpcomingPastAndWindow() {
        let cal = Synthetic.utc
        let now = ISOTime.parse("2025-01-15T10:00:00Z")!
        let tomorrow = PlannedOuting(date: ISOTime.parse("2025-01-16T07:00:00Z")!, place: place, kind: .resortSki)
        let later = PlannedOuting(date: ISOTime.parse("2025-01-30T07:00:00Z")!, place: place, kind: .hike)
        let old = PlannedOuting(date: ISOTime.parse("2025-01-10T07:00:00Z")!, place: place, kind: .hike)
        XCTAssertEqual(PlanLogic.upcoming([later, old, tomorrow], now: now, calendar: cal).map(\.id), [tomorrow.id, later.id])
        XCTAssertEqual(PlanLogic.past([later, old, tomorrow], now: now, calendar: cal).map(\.id), [old.id])
        XCTAssertEqual(PlanLogic.daysUntil(tomorrow, now: now, calendar: cal), 1)
        XCTAssertTrue(PlanLogic.hasForecast(tomorrow, now: now, calendar: cal))
        XCTAssertFalse(PlanLogic.hasForecast(later, now: now, calendar: cal))
        XCTAssertEqual(PlanLogic.window(tomorrow, now: now, calendar: cal).from, ISOTime.parse("2025-01-16T08:00:00Z"))
        XCTAssertEqual(PlanLogic.reminderDate(tomorrow, now: now, calendar: cal), ISOTime.parse("2025-01-15T19:00:00Z"))
        XCTAssertNil(PlanLogic.reminderDate(tomorrow, now: ISOTime.parse("2025-01-15T20:00:00Z")!, calendar: cal))
        XCTAssertEqual(tomorrow.goTarget.id, tomorrow.id)
        XCTAssertEqual(tomorrow.goTarget.elevation, 1900)
    }

    func testMatchAndAutoComplete() {
        let cal = Synthetic.utc
        let plan = PlannedOuting(date: Synthetic.t0, place: place, kind: .resortSki)
        let near = Outing(name: "n", kind: .resortSki, start: Synthetic.t0.addingTimeInterval(3600), stats: TrackStats(), hasTrack: true,
                          startCoordinate: Coordinate(lat: 10.05, lon: 20.0), source: .file)
        let far = Outing(name: "f", kind: .run, start: Synthetic.t0, stats: TrackStats(), hasTrack: true,
                         startCoordinate: Coordinate(lat: 11, lon: 20), source: .file)
        let otherDay = Outing(name: "d", kind: .run, start: Synthetic.t0.addingTimeInterval(2 * 86_400), stats: TrackStats(), hasTrack: true,
                              startCoordinate: place.coordinate, source: .file)
        XCTAssertEqual(PlanLogic.match(plan, outings: [far, near, otherDay], stamps: [], calendar: cal)?.id, near.id)
        XCTAssertNil(PlanLogic.match(plan, outings: [far, otherDay], stamps: [], calendar: cal))
        XCTAssertEqual(PlanLogic.autoComplete([plan], outings: [near], stamps: [], calendar: cal)[plan.id], near.id)
        XCTAssertEqual(PlanLogic.suggestedBackpack(for: .resortSki, backpacks: Backpack.defaults)?.name, "Sci in pista")
        XCTAssertEqual(PlanLogic.suggestedBackpack(for: .bike, backpacks: Backpack.defaults)?.name, "Escursione")
    }

    func testResortsAndRegions() {
        XCTAssertGreaterThanOrEqual(Resort.catalog.count, 30)
        XCTAssertEqual(Set(Resort.catalog.map(\.id)).count, Resort.catalog.count)
        XCTAssertEqual(Resort.catalog.filter { $0.group == "Dolomiti Superski" }.count, 12)
        XCTAssertTrue(Resort.search("pellegrino").contains { $0.id == "dss-trevalli" })
        XCTAssertTrue(Resort.search("superski").count == 12)
        let cortina = Resort.resort(id: "dss-cortina")!
        XCTAssertEqual(Resort.nearest(to: cortina.coordinate)?.id, "dss-cortina")
        XCTAssertNil(Resort.nearest(to: Coordinate(lat: 10, lon: 20)))
        XCTAssertEqual(PlaceRef(resort: cortina).goTarget(id: UUID()).avalancheRegion, "IT-34")
        // Region guess: nearest resort, then coarse boxes.
        XCTAssertEqual(PlaceRef.guessAvalancheRegion(Coordinate(lat: 46.50, lon: 11.35)), "IT-32-BZ")
        XCTAssertEqual(PlaceRef.guessAvalancheRegion(Coordinate(lat: 46.14, lon: 12.22)), "IT-34")
        XCTAssertEqual(PlaceRef.guessAvalancheRegion(Coordinate(lat: 46.07, lon: 11.12)), "IT-32-TN")
        XCTAssertEqual(PlaceRef.guessAvalancheRegion(Coordinate(lat: 45.74, lon: 7.32)), "IT-23")
        XCTAssertEqual(PlaceRef.guessAvalancheRegion(Coordinate(lat: 46.39, lon: 11.79)), "IT-32-TN")
    }

    func testLiftStatusParsing() {
        let html = """
        <table><tr><th>Lift name</th><th>Type</th><th>Status</th></tr>
        <tr><td>Cabinovia Uno</td><td>Gondola</td><td>Open</td></tr>
        <tr><td>Seggiovia Due</td><td>Chairlift</td><td><span>Closed</span></td></tr>
        <tr><td>Skilift Tre</td><td>T-bar</td><td>Aperto</td></tr></table>
        """
        let s = LiftStatus.parse(html)!
        XCTAssertEqual(s.open, 2)
        XCTAssertEqual(s.total, 3)
        XCTAssertEqual(s.openNames, ["cabinovia uno", "skilift tre"])
        let md = "| Lift | Typ | Status |\n|---|---|---|\n| Uno | Sessel | Offen |\n| Due | Kabine | Geschlossen |"
        XCTAssertEqual(LiftStatus.parse(md)?.open, 1)
        XCTAssertNil(LiftStatus.parse("<p>nessuna tabella</p>"))
    }

    func testMapPlacesAndRoute() {
        let peak = Synthetic.peak
        var hike = Outing(name: "h", kind: .hike, start: Synthetic.summer, stats: TrackStats(ascent: 900), hasTrack: true,
                          startCoordinate: Coordinate(lat: 10, lon: 20), source: .file)
        let stamp = SummitStamp(peak: peak, date: Synthetic.summer, mode: .foot, outingID: hike.id)
        hike.summitStampIDs = [stamp.id]
        var ski1 = Outing(name: "s1", kind: .resortSki, start: Synthetic.t0, stats: TrackStats(), hasTrack: true,
                          startCoordinate: Coordinate(lat: 10.5, lon: 20.5), source: .file)
        ski1.area = "Comprensorio Test"
        var ski2 = ski1
        ski2.id = UUID(); ski2.start = Synthetic.t0.addingTimeInterval(86_400); ski2.startCoordinate = Coordinate(lat: 10.52, lon: 20.5)
        let run1 = Outing(name: "r", kind: .run, start: Synthetic.t0.addingTimeInterval(3 * 86_400), stats: TrackStats(), hasTrack: true,
                          startCoordinate: Coordinate(lat: 11.001, lon: 21.001), source: .file)
        let run2 = Outing(name: "r2", kind: .run, start: Synthetic.t0.addingTimeInterval(4 * 86_400), stats: TrackStats(), hasTrack: true,
                          startCoordinate: Coordinate(lat: 11.002, lon: 21.002), source: .file)
        let places = MapLogic.places(outings: [hike, ski1, ski2, run1, run2], stamps: [stamp], name: { _ in "Zona nominata" })
        XCTAssertEqual(places.count, 3)
        let summit = places.first { $0.id == "peak:\(peak.id)" }!
        XCTAssertEqual(summit.name, "Cima Test")
        XCTAssertEqual(summit.coordinate, peak.coordinate)
        let area = places.first { $0.kind == .resort }!
        XCTAssertEqual(area.visits, 2)
        XCTAssertEqual(area.coordinate.lat, 10.51, accuracy: 1e-9)
        XCTAssertEqual(places.first { $0.kind == .locality }?.name, "Zona nominata")
        let route = MapLogic.route(places)
        XCTAssertEqual(route.map(\.placeID), ["area:Comprensorio Test", places.first { $0.kind == .locality }!.id, "peak:\(peak.id)"])
        XCTAssertGreaterThan(MapLogic.cameraDistance(places.map(\.coordinate)), 100_000)
        // Zoomed out: one bubble; close up: every place.
        XCTAssertEqual(MapLogic.cluster(places, cell: 10).count, 1)
        XCTAssertEqual(MapLogic.clusterCell(distance: 10_000_000), 3)
        XCTAssertEqual(MapLogic.cluster(places, cell: MapLogic.clusterCell(distance: 50_000)).count, 3)
        let all = MapLogic.cluster(places, cell: 10)[0]
        XCTAssertEqual(all.visits, places.reduce(0) { $0 + $1.visits })
        XCTAssertTrue(all.name.contains("e altri 2"))
        XCTAssertEqual(all.outingIDs.count, 5)
    }

    func testOldDataWithoutPlans() throws {
        let d = try JSONFileStore<AppData>.decoder.decode(AppData.self, from: Data("{}".utf8))
        XCTAssertTrue(d.plans.isEmpty)
    }
}
