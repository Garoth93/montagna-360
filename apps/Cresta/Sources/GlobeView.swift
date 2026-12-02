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

/// The 3D globe: every place you went (summits, passes, ski areas, zones),
/// planned outings pulsing, and "Riproduci la stagione": the camera flies from
/// place to place in date order while a dashed line draws itself.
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
        func includes(_ k: ActivityKind) -> Bool {
            switch self {
            case .all: return true
            case .snow: return k.isSnow
            case .foot: return [.hike, .walk, .run, .trailRun, .ferrata, .climbing].contains(k)
            case .bike: return k == .bike || k == .mtb
            }
        }
    }

    @State private var season: Season?
    @State private var kindFilter: KindFilter = .all
    @State private var places: [MapPlace] = []
    @State private var stops: [MapLogic.Stop] = []
    @State private var position: MapCameraPosition = .camera(GlobeView.globeCamera(longitude: 11))
    @State private var selectedID: String?
    @State private var spinTask: Task<Void, Never>?
    @State private var didIntro = false
    @State private var loading = false
    @State private var satellite = false
    // Replay of the season.
    @State private var playTask: Task<Void, Never>?
    @State private var playing = false
    @State private var drawn: [CLLocationCoordinate2D] = []
    @State private var runner: CLLocationCoordinate2D?
    @State private var replayDate: Date?
    @State private var dashPhase: CGFloat = 0
    @State private var bottomHeight: CGFloat = 150
    @Namespace private var mapScope

    static func globeCamera(longitude: Double, latitude: Double = 30) -> MapCamera {
        MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), distance: 22_000_000, heading: 0, pitch: 0)
    }

    private var seasons: [Season] { StatsBuilder.seasons(model.data.mountainOutings) }
    private var plans: [PlannedOuting] { PlanLogic.upcoming(model.data.plans).filter { !$0.place.name.isEmpty } }

    var body: some View {
        ZStack {
            map
                .safeAreaPadding(.bottom, bottomHeight + 8)
            VStack(spacing: 8) {
                filters
                HStack { Spacer(); sideButtons }
                Spacer(minLength: 0)
                bottomPanel
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomHeight = $0 }
            }
        }
        .mapScope(mapScope)
        .task(id: "\(season?.id ?? "all")-\(kindFilter.rawValue)-\(model.data.outings.count)-\(model.data.stamps.count)") { await reload() }
        .onAppear {
            if season == nil { season = seasons.first(where: { $0 == Season.of(Date()) }) ?? seasons.first }
        }
        .onDisappear { stopSpin(); stopReplay() }
        .sensoryFeedback(.selection, trigger: selectedID)
    }

    // MARK: Map

    private var map: some View {
        Map(position: $position, selection: $selectedID, scope: mapScope) {
            if playing || !drawn.isEmpty {
                MapPolyline(coordinates: drawn, contourStyle: .geodesic)
                    .stroke(LinearGradient(colors: [m3.primary, m3.tertiary], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [2, 10], dashPhase: dashPhase))
            } else if stops.count > 1 {
                MapPolyline(coordinates: routeCoordinates, contourStyle: .geodesic)
                    .stroke(m3.primary.opacity(0.7), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [1, 9]))
            }
            ForEach(places) { p in
                Annotation(p.name, coordinate: p.coordinate.cl, anchor: .bottom) {
                    PlacePin(icon: icon(p), tones: m3.tones(p.mainKind.colorHex), visits: p.visits, selected: selectedID == p.id, planned: false)
                }
                .tag(p.id)
                .annotationTitles(.hidden)
            }
            ForEach(plans) { plan in
                Annotation(plan.place.name, coordinate: plan.place.coordinate.cl, anchor: .bottom) {
                    PlacePin(icon: "calendar", tones: m3.primaryTones, visits: 0, selected: selectedID == "plan:\(plan.id)", planned: true)
                }
                .tag("plan:\(plan.id)")
                .annotationTitles(.hidden)
            }
            if let runner {
                Annotation("", coordinate: runner) {
                    Circle().fill(m3.tertiary).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .shadow(color: m3.tertiary.opacity(0.6), radius: 8)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(satellite ? .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
                  : .standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapScaleView() }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in stopSpin() })
        .onChange(of: selectedID) { _, id in
            guard let id, !playing else { return }
            if let p = places.first(where: { $0.id == id }) { fly(to: p.coordinate, distance: 60_000) }
            if id.hasPrefix("plan:"), let plan = plans.first(where: { "plan:\($0.id)" == id }) { fly(to: plan.place.coordinate, distance: 60_000) }
        }
    }

    private var routeCoordinates: [CLLocationCoordinate2D] {
        let byID = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0.coordinate) })
        return stops.compactMap { byID[$0.placeID]?.cl }
    }

    private func icon(_ p: MapPlace) -> String {
        switch p.kind {
        case .peak: return "flag.fill"
        case .pass: return "road.lanes.curved.right"
        case .resort: return "figure.skiing.downhill"
        default: return p.mainKind.icon
        }
    }

    // MARK: Data

    private func reload() async {
        loading = true
        let outings = model.data.mountainOutings.filter { o in (season == nil || o.season == season) && kindFilter.includes(o.kind) }
        let stamps = model.data.stamps
        let index = model.peakIndex
        let result = await Task.detached(priority: .userInitiated) { () -> ([MapPlace], [MapLogic.Stop]) in
            let p = MapLogic.places(outings: outings, stamps: stamps) { c in
                Resort.nearest(to: c, within: 8000)?.name ?? index.nearest(to: c, within: 3000).first?.peak.name
            }
            return (p, MapLogic.route(p))
        }.value
        withAnimation(.m3Spatial) {
            places = result.0
            stops = result.1
        }
        loading = false
        if !didIntro { intro() } else if !playing { frameAll() }
    }

    // MARK: Camera

    private func intro() {
        didIntro = true
        guard !reduceMotion else { frameAll(); return }
        startSpin()
        Task {
            try? await Task.sleep(for: .seconds(3))
            frameAll()
        }
    }

    private func startSpin() {
        spinTask?.cancel()
        spinTask = Task { @MainActor in
            var lon = position.camera?.centerCoordinate.longitude ?? 11
            while !Task.isCancelled {
                lon += 0.3
                if lon > 180 { lon -= 360 }
                position = .camera(Self.globeCamera(longitude: lon))
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func stopSpin() {
        spinTask?.cancel()
        spinTask = nil
    }

    private func frameAll() {
        stopSpin()
        let cs = places.map(\.coordinate) + plans.map(\.place.coordinate)
        guard !cs.isEmpty else { return }
        let lats = cs.map(\.lat).sorted(), lons = cs.map(\.lon).sorted()
        // Median centre: far-away trips do not pull the camera away.
        let c = CLLocationCoordinate2D(latitude: lats[lats.count / 2], longitude: lons[lons.count / 2])
        withAnimation(.smooth(duration: 2.2)) {
            position = .camera(MapCamera(centerCoordinate: c, distance: min(MapLogic.cameraDistance(cs), 900_000), heading: 0, pitch: 45))
        }
    }

    private func fly(to c: Coordinate, distance: Double, duration: Double = 2) {
        stopSpin()
        withAnimation(.smooth(duration: duration)) {
            position = .camera(MapCamera(centerCoordinate: c.cl, distance: distance, heading: 0, pitch: 55))
        }
    }

    // MARK: Replay

    private func startReplay() {
        let coords = routeCoordinates
        guard coords.count > 1 else { return }
        stopSpin()
        playing = true
        selectedID = nil
        drawn = [coords[0]]
        runner = coords[0]
        playTask = Task { @MainActor in
            fly(to: Coordinate(lat: coords[0].latitude, lon: coords[0].longitude), distance: 120_000, duration: 1.5)
            try? await Task.sleep(for: .seconds(1.6))
            for i in 1..<coords.count {
                guard !Task.isCancelled else { return }
                let a = coords[i - 1], b = coords[i]
                replayDate = stops[i].date
                let mid = Coordinate(lat: (a.latitude + b.latitude) / 2, lon: (a.longitude + b.longitude) / 2)
                let span = Geo.distance(Coordinate(lat: a.latitude, lon: a.longitude), Coordinate(lat: b.latitude, lon: b.longitude))
                fly(to: mid, distance: max(80_000, span * 2.5), duration: 1.4)
                // The dashed line grows from a to b while the dashes move.
                let steps = 28
                for s in 1...steps {
                    guard !Task.isCancelled else { return }
                    let t = Double(s) / Double(steps)
                    let p = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t, longitude: a.longitude + (b.longitude - a.longitude) * t)
                    runner = p
                    drawn = Array(coords[0..<i]) + [p]
                    dashPhase -= 1.5
                    try? await Task.sleep(for: .milliseconds(45))
                }
                selectedID = stops[i].placeID
                try? await Task.sleep(for: .milliseconds(500))
            }
            playing = false
            runner = nil
            replayDate = nil
            frameAll()
        }
    }

    private func stopReplay() {
        playTask?.cancel()
        playTask = nil
        playing = false
        runner = nil
        replayDate = nil
        drawn = []
    }

    // MARK: Overlays

    private var filters: some View {
        HStack(spacing: 6) {
            Menu {
                Button { season = nil } label: { Label("Tutte le stagioni", systemImage: season == nil ? "checkmark" : "calendar") }
                ForEach(seasons) { s in
                    Button { season = s } label: { Label(s.title, systemImage: season == s ? "checkmark" : (s.kind == .winter ? "snowflake" : "sun.max")) }
                }
            } label: {
                Label(season?.title ?? "Tutte le stagioni", systemImage: season?.kind == .winter ? "snowflake" : "calendar")
                    .font(.m3LabelLarge).padding(.horizontal, 14).frame(height: 38)
            }
            Menu {
                ForEach(KindFilter.allCases) { f in
                    Button { kindFilter = f } label: { Label(f.title, systemImage: kindFilter == f ? "checkmark" : "circle") }
                }
            } label: {
                Label(kindFilter.title, systemImage: "line.3.horizontal.decrease").font(.m3LabelLarge).padding(.horizontal, 14).frame(height: 38)
            }
            if loading { ProgressView().padding(.horizontal, 6) }
        }
        .foregroundStyle(Color.primary)
        .padding(4)
        .glassEffect(.regular, in: Capsule())
        .padding(.top, 4)
    }

    private var sideButtons: some View {
        VStack(spacing: 10) {
            MapCompass(scope: mapScope).mapControlVisibility(.automatic)
            roundButton(playing ? "stop.fill" : "play.fill", label: playing ? "Ferma" : "Riproduci la stagione", on: playing) {
                if playing { stopReplay(); frameAll() } else { startReplay() }
            }
            .disabled(stops.count < 2)
            roundButton("scope", label: "Inquadra tutto", on: false) { stopReplay(); frameAll() }
            roundButton(satellite ? "map.fill" : "globe.americas.fill", label: satellite ? "Mappa standard" : "Satellite", on: false) { satellite.toggle() }
        }
        .padding(.trailing, 12)
    }

    private func roundButton(_ icon: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(on ? m3.primary : Color.primary)
                .frame(width: 48, height: 48)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var bottomPanel: some View {
        if playing, let d = replayDate {
            HStack(spacing: 12) {
                Image(systemName: "play.circle.fill").font(.system(size: 28)).foregroundStyle(m3.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.dayMonthYear(d).capitalized).font(.m3TitleMedium).contentTransition(.numericText())
                    Text(places.first { $0.id == selectedID }?.name ?? " ").font(.m3BodySmall).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(16)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 16).padding(.bottom, 8)
        } else if places.isEmpty && plans.isEmpty {
            HStack(spacing: 14) {
                IconBadge(icon: "mappin.slash", tones: m3.primaryTones, size: 48, cookie: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nessun luogo per questo filtro").font(.m3TitleSmall)
                    Text("Importa le uscite o cambia stagione e tipo.").font(.m3BodySmall).foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 16).padding(.bottom, 8)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(plans) { plan in
                            NavigationLink(value: PlanRoute(id: plan.id)) {
                                MapCard(icon: "calendar", title: plan.place.name, subtitle: "In programma · \(Format.dayMonth(plan.date))",
                                        value: "\(max(0, PlanLogic.daysUntil(plan)))", caption: "giorni", tones: m3.primaryTones,
                                        selected: selectedID == "plan:\(plan.id)")
                            }
                            .buttonStyle(.plain)
                            .id("plan:\(plan.id)")
                        }
                        ForEach(places) { p in
                            NavigationLink(value: MapPlaceRoute(id: p.id, name: p.name, outingIDs: p.outingIDs)) {
                                MapCard(icon: icon(p), title: p.name,
                                        subtitle: [p.kind.title, p.lastDate.map { "ultima \(Format.dayMonthYear($0))" }].compactMap { $0 }.joined(separator: " · "),
                                        value: "\(p.visits)", caption: p.visits == 1 ? "volta" : "volte", tones: m3.tones(p.mainKind.colorHex),
                                        selected: selectedID == p.id)
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(TapGesture().onEnded { selectedID = p.id })
                            .id(p.id)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled()
                .padding(.bottom, 8)
                .onChange(of: selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(.m3Spatial) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }
}

/// Pin: activity colour, size by visits; planned outings pulse.
/// Everything is passed in (MapKit annotations do not get app environment objects reliably).
struct PlacePin: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    let tones: Tones
    let visits: Int
    let selected: Bool
    let planned: Bool
    @State private var pulse = false

    var body: some View {
        let size: CGFloat = planned ? 36 : min(44, 26 + CGFloat(visits) * 2)
        ZStack {
            if planned && !reduceMotion {
                Circle().fill(tones.accent.opacity(0.45)).frame(width: size, height: size)
                    .scaleEffect(pulse ? 2.2 : 1).opacity(pulse ? 0 : 0.9)
                    .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: pulse)
            }
            Circle().fill(tones.accent).frame(width: size, height: size)
                .overlay { Image(systemName: icon).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(tones.onAccent) }
                .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                .shadow(color: tones.accent.opacity(0.5), radius: 6, y: 3)
            if visits > 1 {
                Text("\(visits)").font(.system(size: 10, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .foregroundStyle(tones.onContainer).background(tones.container, in: Capsule())
                    .offset(x: size * 0.45, y: -size * 0.45)
            }
        }
        .scaleEffect(selected ? 1.3 : 1, anchor: .bottom)
        .animation(.m3Spatial, value: selected)
        .onAppear { pulse = true }
    }
}

struct MapCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let value: String
    let caption: String
    let tones: Tones
    let selected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                IconBadge(icon: icon, tones: tones, size: 32, filled: true)
                Text(title).font(.m3TitleMedium).lineLimit(2).foregroundStyle(Color.primary)
                Text(subtitle).font(.m3BodySmall).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                Text(value).font(.system(size: 34, weight: .black, design: .rounded)).foregroundStyle(tones.accent)
                Text(caption).font(.m3LabelSmall).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 280, height: 132, alignment: .topLeading)
        .glassEffect(selected ? .regular.tint(tones.accent.opacity(0.25)) : .regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(selected ? tones.accent : Color.clear, lineWidth: 2))
        .animation(.m3Spatial, value: selected)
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
