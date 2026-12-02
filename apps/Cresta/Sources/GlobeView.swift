import SwiftUI
import MapKit
import CrestaCore

extension Coordinate {
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

struct MapPlaceRoute: Hashable {
    let id: String
    let name: String
    let outingIDs: [UUID]
}

/// Albums opened from the globe's toolbar.
enum MapRoute: Hashable {
    case album(PeakKind)
    case allPeaks
}

/// What the sheet over the globe shows.
enum GlobeSheet: Identifiable {
    case cluster(MapCluster)
    case plan(UUID)

    var id: String {
        switch self {
        case .cluster(let c): return "c:" + c.id
        case .plan(let id): return "p:" + id.uuidString
        }
    }
}

/// The world of your outings, like the recipes globe: a satellite Earth that
/// turns by itself, glass bubbles (grouped when far, single places when
/// close), tap for a sheet with the outings. "Riproduci la stagione" flies
/// from place to place in date order while the dashed line draws itself.
struct GlobeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.m3) private var m3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum KindFilter: String, CaseIterable, Identifiable {
        case all, snow, foot, bike
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Tutte"
            case .snow: return "Neve"
            case .foot: return "A piedi"
            case .bike: return "Bici"
            }
        }
        var icon: String {
            switch self {
            case .all: return "line.3.horizontal.decrease"
            case .snow: return "snowflake"
            case .foot: return "figure.hiking"
            case .bike: return "bicycle"
            }
        }
        func includes(_ k: ActivityKind) -> Bool {
            switch self {
            case .all: return true
            case .snow: return k.isSnow
            case .foot: return [.hike, .walk, .run, .trailRun, .ferrata, .climbing].contains(k)
            case .bike: return k == .bike || k == .mtb
            }
        }
    }

    static let farDistance: Double = 24_000_000
    static let globeLatitude: Double = 38

    @State private var position: MapCameraPosition = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: GlobeView.globeLatitude, longitude: 11),
                                                                      distance: GlobeView.farDistance, heading: 0, pitch: 0))
    @State private var distance: Double = GlobeView.farDistance
    @State private var center = CLLocationCoordinate2D(latitude: GlobeView.globeLatitude, longitude: 11)
    @State private var spinning = true
    @State private var spinTask: Task<Void, Never>?
    @State private var didIntro = false
    @State private var season: Season?
    @State private var seasonChosen = false
    @State private var kindFilter: KindFilter = .all
    @State private var satellite = true
    @State private var places: [MapPlace] = []
    @State private var stops: [MapLogic.Stop] = []
    @State private var sheet: GlobeSheet?
    // Replay: a token makes every running replay stop as soon as it changes.
    @State private var replayToken = 0
    @State private var replaying = false
    @State private var drawn: [CLLocationCoordinate2D] = []
    @State private var runner: CLLocationCoordinate2D?
    @State private var replayDate: Date?
    @State private var replayPlace = ""
    @State private var dashPhase: CGFloat = 0

    private var seasons: [Season] { StatsBuilder.seasons(model.data.mountainOutings) }
    private var plans: [PlannedOuting] { PlanLogic.upcoming(model.data.plans).filter { !$0.place.name.isEmpty } }

    var body: some View {
        let cell = MapLogic.clusterCell(distance: distance)
        let clusters = MapLogic.cluster(places, cell: cell)
        Map(position: $position, interactionModes: .all) {
            if !drawn.isEmpty {
                MapPolyline(coordinates: drawn, contourStyle: .geodesic)
                    .stroke(Color.white.opacity(0.95), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round, dash: [2, 9], dashPhase: dashPhase))
            }
            ForEach(clusters) { c in
                Annotation(c.name, coordinate: c.coordinate.cl, anchor: .center) {
                    PlaceBubble(icon: icon(c), visits: c.visits, label: cell == 0 ? c.name : nil, tones: m3.tones(c.mainKind.colorHex),
                                maxVisits: clusters.map(\.visits).max() ?? 1)
                        .onTapGesture { open(c) }
                }
                .annotationTitles(.hidden)
            }
            ForEach(plans) { p in
                Annotation(p.place.name, coordinate: p.place.coordinate.cl, anchor: .center) {
                    PlanBubble(days: PlanLogic.daysUntil(p), tones: m3.primaryTones)
                        .onTapGesture { stopReplay(); stopSpin(); sheet = .plan(p.id) }
                }
                .annotationTitles(.hidden)
            }
            if let runner {
                Annotation("", coordinate: runner, anchor: .center) {
                    Circle().fill(.white).frame(width: 14, height: 14)
                        .shadow(color: .white.opacity(0.9), radius: 8)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(satellite ? .imagery(elevation: .realistic)
                  : .standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            distance = ctx.camera.distance
            center = ctx.camera.centerCoordinate
        }
        .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in userMoved() })
        .simultaneousGesture(MagnifyGesture().onChanged { _ in userMoved() })
        .animation(.m3Spatial, value: cell)
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) {
            if sheet == nil {
                if replaying { replayBanner } else { chips(clusters) }
            }
        }
        .navigationTitle("Mappa")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { replaying ? stopReplay() : startReplay() } label: {
                    Image(systemName: replaying ? "stop.fill" : "play.fill")
                }
                .disabled(!replaying && stops.count < 2)
                .accessibilityLabel(replaying ? "Ferma la riproduzione" : "Riproduci la stagione")
                Menu {
                    Button { model.mapPath.append(MapRoute.album(.peak)) } label: { Label("Album delle cime", systemImage: "mountain.2.fill") }
                    Button { model.mapPath.append(MapRoute.album(.pass)) } label: { Label("Album dei passi", systemImage: "road.lanes.curved.right") }
                    Button { model.mapPath.append(MapRoute.allPeaks) } label: { Label("Tutte le vette (download offline)", systemImage: "map") }
                    Divider()
                    Button { satellite.toggle() } label: { Label(satellite ? "Mappa standard" : "Satellite", systemImage: satellite ? "map.fill" : "globe.americas.fill") }
                    Button { spinning ? stopSpin() : resetAndSpin() } label: {
                        Label(spinning ? "Ferma la rotazione" : "Torna al globo", systemImage: spinning ? "pause.fill" : "globe.europe.africa.fill")
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .cluster(let c):
                    ClusterSheet(cluster: c, onPlace: { p in
                        focus(on: p.coordinate, distance: 40_000)
                        sheet = .cluster(MapCluster(places: [p]))
                    }) { target in
                        sheet = nil
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            switch target {
                            case .peak(let id): model.mapPath.append(id)
                            case .outing(let id): model.mapPath.append(id)
                            }
                        }
                    }
                case .plan(let id):
                    PlanSheet(planID: id) {
                        sheet = nil
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            model.mapPath.append(PlanRoute(id: id))
                        }
                    }
                }
            }
            .presentationDetents([.fraction(0.42), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
            .presentationCornerRadius(32)
        }
        .navigationDestination(for: MapRoute.self) { r in
            switch r {
            case .album(let kind): PeaksView(kind: kind)
            case .allPeaks: PeakMapView().navigationTitle("Tutte le vette").navigationBarTitleDisplayMode(.inline)
            }
        }
        .navigationDestination(for: String.self) { PeakDetailView(peakID: $0) }
        .navigationDestination(for: UUID.self) { OutingDetailView(outingID: $0) }
        .navigationDestination(for: PlanRoute.self) { PlanDetailView(planID: $0.id) }
        .navigationDestination(for: MapPlaceRoute.self) { MapPlaceView(route: $0) }
        .task(id: "\(season?.id ?? "all")-\(kindFilter.rawValue)-\(model.data.outings.count)-\(model.data.stamps.count)") { await reload() }
        .onAppear {
            if !seasonChosen {
                season = seasons.first(where: { $0 == Season.of(Date()) }) ?? seasons.first
                seasonChosen = true
            }
            if spinning { startSpin() }
        }
        .onDisappear {
            spinTask?.cancel()
            stopReplay()
        }
    }

    // MARK: Overlays

    private var header: some View {
        let visits = places.reduce(0) { $0 + $1.visits }
        let summits = places.filter { $0.kind == .peak || $0.kind == .pass }.count
        return VStack(spacing: 8) {
            HStack(spacing: 16) {
                stat("\(places.count)", places.count == 1 ? "luogo" : "luoghi")
                stat("\(visits)", visits == 1 ? "giornata" : "giornate")
                stat("\(summits)", "cime e passi")
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            .glassEffect(.regular, in: Capsule())
            HStack(spacing: 4) {
                Menu {
                    Button { season = nil } label: { Label("Tutte le stagioni", systemImage: season == nil ? "checkmark" : "calendar") }
                    ForEach(seasons) { s in
                        Button { season = s } label: { Label(s.title, systemImage: season == s ? "checkmark" : (s.kind == .winter ? "snowflake" : "sun.max")) }
                    }
                } label: {
                    Label(season?.title ?? "Tutte le stagioni", systemImage: season?.kind == .winter ? "snowflake" : "calendar")
                        .font(.m3LabelLarge).padding(.horizontal, 12).frame(height: 34)
                }
                Menu {
                    ForEach(KindFilter.allCases) { f in
                        Button { kindFilter = f } label: { Label(f.title, systemImage: kindFilter == f ? "checkmark" : f.icon) }
                    }
                } label: {
                    Label(kindFilter.title, systemImage: kindFilter.icon).font(.m3LabelLarge).padding(.horizontal, 12).frame(height: 34)
                }
            }
            .foregroundStyle(Color.primary)
            .padding(2)
            .glassEffect(.regular.interactive(), in: Capsule())
            if places.isEmpty && plans.isEmpty {
                Text("Nessun luogo per questa stagione e attività. Cambia filtro o importa le uscite.")
                    .font(.m3LabelLarge).multilineTextAlignment(.center)
                    .padding(14)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 24)
            }
        }
        .padding(.top, 4)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.m3TitleLarge).monospacedDigit().contentTransition(.numericText())
            Text(label).font(.m3LabelSmall).foregroundStyle(.secondary)
        }
    }

    private func chips(_ clusters: [MapCluster]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(plans.prefix(3)) { p in
                    Button { stopSpin(); sheet = .plan(p.id); focus(on: p.place.coordinate, distance: 60_000) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar")
                            Text(p.place.name).font(.m3LabelLarge).lineLimit(1)
                            Text(Format.dayMonth(p.date)).font(.m3LabelMedium).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(m3.primary.opacity(0.35)).interactive(), in: Capsule())
                }
                ForEach(places.sorted { $0.visits > $1.visits }.prefix(15)) { p in
                    Button { stopReplay(); focus(on: p.coordinate, distance: 40_000); sheet = .cluster(MapCluster(places: [p])) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: icon(p.kind, p.mainKind))
                            Text(p.name).font(.m3LabelLarge).lineLimit(1)
                            Text("\(p.visits)").font(.m3LabelLarge).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }

    private var replayBanner: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(replayDate.map { Format.dayMonthYear($0).capitalized } ?? " ").font(.m3TitleMedium).contentTransition(.numericText())
                Text(replayPlace).font(.m3BodySmall).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { stopReplay() } label: {
                Label("Ferma", systemImage: "stop.fill").font(.m3LabelLarge).padding(.horizontal, 14).frame(height: 38)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func icon(_ c: MapCluster) -> String { c.isSingle ? icon(c.kind, c.mainKind) : "mountain.2.fill" }

    private func icon(_ kind: PlaceRef.Kind, _ main: ActivityKind) -> String {
        switch kind {
        case .peak: return "flag.fill"
        case .pass: return "road.lanes.curved.right"
        case .resort: return "figure.skiing.downhill"
        default: return main.icon
        }
    }

    // MARK: Data

    private func reload() async {
        let outings = model.data.mountainOutings.filter { o in (season == nil || o.season == season) && kindFilter.includes(o.kind) }
        let stamps = model.data.stamps
        let index = model.peakIndex
        let result = await Task.detached(priority: .userInitiated) { () -> ([MapPlace], [MapLogic.Stop]) in
            let p = MapLogic.places(outings: outings, stamps: stamps) { c in
                Resort.nearest(to: c, within: 8000)?.name ?? index.nearest(to: c, within: 3000).first?.peak.name
            }
            return (p, MapLogic.route(p))
        }.value
        stopReplay()
        withAnimation(.m3Spatial) {
            places = result.0
            stops = result.1
        }
        if !didIntro {
            didIntro = true
            // A few seconds of spinning Earth, then down to the places.
            Task {
                try? await Task.sleep(for: .seconds(reduceMotion ? 0 : 3.5))
                if spinning { frameAll() }
            }
        }
    }

    private var routeCoordinates: [CLLocationCoordinate2D] {
        let byID = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0.coordinate) })
        return stops.compactMap { byID[$0.placeID]?.cl }
    }

    // MARK: Camera

    private func userMoved() {
        stopSpin()
    }

    private func open(_ c: MapCluster) {
        stopSpin()
        stopReplay()
        if c.isSingle {
            focus(on: c.coordinate, distance: 40_000)
        } else {
            // Group: zoom in on it; the sheet lists the places.
            let cs = c.places.map(\.coordinate)
            focus(on: c.coordinate, distance: min(MapLogic.cameraDistance(cs), distance * 0.4))
        }
        sheet = .cluster(c)
    }

    private func focus(on c: Coordinate, distance d: Double) {
        stopSpin()
        // Slightly south of the place: the sheet covers the lower part.
        let shift = d / 111_000 * 0.18
        let camera = MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: c.lat - shift, longitude: c.lon),
                               distance: d, heading: 0, pitch: d < 200_000 ? 50 : 20)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.3) : .easeInOut(duration: 1.8)) { position = .camera(camera) }
    }

    private func frameAll() {
        stopSpin()
        let cs = places.map(\.coordinate) + plans.map(\.place.coordinate)
        guard !cs.isEmpty else { return }
        let lats = cs.map(\.lat).sorted(), lons = cs.map(\.lon).sorted()
        // Median centre: far-away trips do not pull the camera away.
        let c = CLLocationCoordinate2D(latitude: lats[lats.count / 2], longitude: lons[lons.count / 2])
        withAnimation(.easeInOut(duration: 2.2)) {
            position = .camera(MapCamera(centerCoordinate: c, distance: min(MapLogic.cameraDistance(cs), 700_000), heading: 0, pitch: 35))
        }
    }

    private func resetAndSpin() {
        stopReplay()
        sheet = nil
        withAnimation(.easeInOut(duration: 1.5)) {
            position = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: Self.globeLatitude, longitude: center.longitude),
                                         distance: Self.farDistance, heading: 0, pitch: 0))
        }
        spinning = true
        startSpin(after: 1.6)
    }

    /// Slow rotation in long linear segments (30° every 6 s): the map stays
    /// free for gestures, unlike frame-by-frame camera updates.
    private func startSpin(after delay: Double = 0.6) {
        guard !reduceMotion else { spinning = false; return }
        spinTask?.cancel()
        spinning = true
        spinTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            var lon = center.longitude
            while !Task.isCancelled && spinning {
                lon += 30
                if lon > 180 { lon -= 360 }
                withAnimation(.linear(duration: 6)) {
                    position = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: Self.globeLatitude, longitude: lon),
                                                 distance: Self.farDistance, heading: 0, pitch: 0))
                }
                try? await Task.sleep(for: .seconds(6))
            }
        }
    }

    private func stopSpin() {
        guard spinning else { return }
        spinning = false
        spinTask?.cancel()
    }

    // MARK: Replay

    private func startReplay() {
        let coords = routeCoordinates
        guard coords.count > 1 else { return }
        stopSpin()
        sheet = nil
        replayToken += 1
        let token = replayToken
        replaying = true
        drawn = [coords[0]]
        runner = coords[0]
        dashPhase = 0
        let names = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0.name) })
        let route = stops
        Task { @MainActor in
            replayDate = route[0].date
            replayPlace = names[route[0].placeID] ?? ""
            focusReplay(coords[0], distance: 220_000, duration: 1.4)
            try? await Task.sleep(for: .seconds(1.5))
            for i in 1..<coords.count {
                guard token == replayToken else { return }
                let a = coords[i - 1], b = coords[i]
                replayDate = route[i].date
                replayPlace = names[route[i].placeID] ?? ""
                let span = Geo.distance(Coordinate(lat: a.latitude, lon: a.longitude), Coordinate(lat: b.latitude, lon: b.longitude))
                focusReplay(CLLocationCoordinate2D(latitude: (a.latitude + b.latitude) / 2, longitude: (a.longitude + b.longitude) / 2),
                            distance: max(120_000, span * 3), duration: 1.0)
                for s in 1...20 {
                    guard token == replayToken else { return }
                    let t = Double(s) / 20
                    let p = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t, longitude: a.longitude + (b.longitude - a.longitude) * t)
                    runner = p
                    drawn = Array(coords[0..<i]) + [p]
                    dashPhase -= 2
                    try? await Task.sleep(for: .milliseconds(45))
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard token == replayToken else { return }
            // Done: the whole route stays on the map until the next action.
            replaying = false
            runner = nil
            replayDate = nil
            frameAll()
        }
    }

    private func focusReplay(_ c: CLLocationCoordinate2D, distance d: Double, duration: Double) {
        withAnimation(.easeInOut(duration: duration)) {
            position = .camera(MapCamera(centerCoordinate: c, distance: d, heading: 0, pitch: 40))
        }
    }

    /// Stops any running replay at once (the token makes its loop end).
    private func stopReplay() {
        replayToken += 1
        guard replaying || !drawn.isEmpty else { return }
        replaying = false
        runner = nil
        replayDate = nil
        drawn = []
    }
}

/// Glass bubble with icon and number of days (bigger with more days), a
/// glowing dot under it; the name appears when zoomed in.
struct PlaceBubble: View {
    let icon: String
    let visits: Int
    let label: String?
    let tones: Tones
    let maxVisits: Int
    @State private var glow = false

    var body: some View {
        let share = Double(visits) / Double(max(1, maxVisits))
        let scale = 0.85 + 0.4 * share
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 14 * scale, weight: .bold)).foregroundStyle(tones.accent)
                Text("\(visits)").font(.system(size: 15 * scale, weight: .heavy, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                if let label {
                    Text(label).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                }
            }
            .padding(.horizontal, 10 * scale)
            .padding(.vertical, 6 * scale)
            .glassEffect(.regular.tint(Color.black.opacity(0.4)).interactive(), in: Capsule())
            Circle().fill(tones.accent).frame(width: 7, height: 7)
                .shadow(color: tones.accent.opacity(0.9), radius: glow ? 8 : 3)
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { glow = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label ?? "Luogo"): \(visits) giornate")
        .accessibilityAddTraits(.isButton)
    }
}

/// Planned outing: pulsing ring and days to go.
struct PlanBubble: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let days: Int
    let tones: Tones
    @State private var pulse = false

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle().stroke(tones.accent, lineWidth: 2).frame(width: 30, height: 30)
                    .scaleEffect(pulse ? 2 : 1).opacity(pulse ? 0 : 0.9)
                    .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: pulse)
            }
            HStack(spacing: 4) {
                Image(systemName: "calendar")
                Text(days == 0 ? "oggi" : days == 1 ? "domani" : "\(days) gg").monospacedDigit()
            }
            .font(.system(size: 12, weight: .heavy, design: .rounded))
            .foregroundStyle(tones.onAccent)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(tones.accent, in: Capsule())
            .overlay(Capsule().strokeBorder(.white, lineWidth: 1.5))
        }
        .onAppear { pulse = true }
        .accessibilityLabel("Uscita in programma")
    }
}

/// Sheet over the globe: a place (its outings) or a group of places.
struct ClusterSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.m3) private var m3
    let cluster: MapCluster
    let onPlace: (MapPlace) -> Void
    let onOpen: (Open) -> Void

    enum Open { case peak(String), outing(UUID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    IconBadge(icon: cluster.isSingle ? cluster.places[0].mainKind.icon : "mountain.2.fill",
                              tones: m3.tones(cluster.mainKind.colorHex), size: 48, cookie: true, filled: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cluster.isSingle ? cluster.places[0].name : "\(cluster.places.count) luoghi").font(.m3HeadlineSmall)
                        Text(subtitle).font(.m3LabelMedium).foregroundStyle(m3.onSurfaceVariant)
                    }
                    Spacer()
                }
                .padding(.top, 18)
                if cluster.isSingle {
                    let p = cluster.places[0]
                    if p.id.hasPrefix("peak:") {
                        Button { onOpen(.peak(String(p.id.dropFirst(5)))) } label: {
                            Label(p.kind == .pass ? "Apri il passo" : "Apri la cima", systemImage: "flag.fill")
                                .font(.m3LabelLarge).frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.bordered)
                    }
                    ForEach(p.outingIDs.compactMap { model.outing($0) }.sorted { $0.start > $1.start }) { o in
                        Button { onOpen(.outing(o.id)) } label: { OutingRow(outing: o) }.buttonStyle(PressableStyle())
                    }
                } else {
                    ForEach(cluster.places) { p in
                        Button { onPlace(p) } label: {
                            HStack(spacing: 12) {
                                IconBadge(icon: p.mainKind.icon, tones: m3.tones(p.mainKind.colorHex), size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.m3TitleSmall).foregroundStyle(m3.onSurface).lineLimit(1)
                                    Text(p.lastDate.map { "ultima volta \(Format.dayMonthYear($0))" } ?? "").font(.m3BodySmall).foregroundStyle(m3.onSurfaceVariant)
                                }
                                Spacer()
                                Text("\(p.visits)").font(.m3TitleMedium).foregroundStyle(m3.onSurface)
                            }
                            .padding(12)
                            .background(m3.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private var subtitle: String {
        var parts = [Format.plural(cluster.visits, "giornata", "giornate")]
        let dates = cluster.places.compactMap(\.firstDate)
        if let first = dates.min() { parts.append("dal \(Format.dayMonthYear(first))") }
        return parts.joined(separator: " · ")
    }
}

/// Sheet of a planned outing over the globe.
struct PlanSheet: View {
    @Environment(AppModel.self) private var model
    let planID: UUID
    let onOpen: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let p = model.data.plans.first(where: { $0.id == planID }) {
                    NextPlanHero(plan: p)
                    Button(action: onOpen) {
                        Label("Apri l'uscita in programma", systemImage: "arrow.up.right").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
        }
    }
}

/// Outings at one place of the globe.
struct MapPlaceView: View {
    @Environment(AppModel.self) private var model
    let route: MapPlaceRoute

    var body: some View {
        let outings = route.outingIDs.compactMap { model.outing($0) }.sorted { $0.start > $1.start }
        ScreenScroll {
            SectionTitle(Format.plural(outings.count, "uscita", "uscite"))
            ForEach(outings) { o in
                NavigationLink(value: o.id) { OutingRow(outing: o) }.buttonStyle(PressableStyle())
            }
        }
        .navigationTitle(route.name)
    }
}
