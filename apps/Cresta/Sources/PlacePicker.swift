import SwiftUI
import MapKit
import CrestaCore

/// One picker for every place in the app: ski resort, summit or pass,
/// locality/address (Apple Maps) or a point on the map.
struct PlacePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.m3) private var m3
    @Environment(\.dismiss) private var dismiss
    var title = "Scegli il luogo"
    let onPick: (PlaceRef) -> Void

    enum Mode: Hashable { case resort, summit, locality, map }

    @State private var mode: Mode = .summit
    @State private var query = ""
    @State private var summitKind: PeakKind? = nil
    @State private var results: [PlaceResult] = []
    @State private var searching = false
    @State private var resolving = false
    @State private var showMap = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Tipo di luogo", selection: $mode) {
                    Text("Comprensorio").tag(Mode.resort)
                    Text("Cima/Passo").tag(Mode.summit)
                    Text("Località").tag(Mode.locality)
                    Text("Mappa").tag(Mode.map)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16).padding(.vertical, 8)
                List {
                    switch mode {
                    case .resort: resortList
                    case .summit: summitList
                    case .locality: localityList
                    case .map:
                        Button { showMap = true } label: { Label("Apri la mappa e scegli un punto", systemImage: "map") }
                    }
                }
                .overlay { if resolving { ProgressView("Cerco la quota…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            .onAppear { mode = model.seasonKind == .winter ? .resort : .summit }
            .task(id: "\(mode)-\(query)") {
                guard mode == .locality, query.count >= 3 else { results = []; return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                searching = true
                results = await PlaceSearch.search(query)
                searching = false
            }
            .sheet(isPresented: $showMap) {
                MapPointPicker(start: nil) { c in resolve(kind: .point, name: "Punto sulla mappa", coordinate: c) }
            }
        }
    }

    private var prompt: String {
        switch mode {
        case .resort: return "Cerca un comprensorio"
        case .summit: return "Cerca una cima o un passo"
        case .locality: return "Es. Passo San Pellegrino, Falcade…"
        case .map: return "Cerca"
        }
    }

    @ViewBuilder
    private var resortList: some View {
        let list = Resort.search(query)
        ForEach(Resort.groups, id: \.self) { g in
            let items = list.filter { $0.group == g }
            if !items.isEmpty {
                Section(g) {
                    ForEach(items) { r in
                        Button { pick(PlaceRef(resort: r)) } label: {
                            HStack {
                                Image(systemName: "figure.skiing.downhill").foregroundStyle(m3.primary)
                                Text(r.name).foregroundStyle(m3.onSurface)
                                Spacer()
                                Text("\(Int(r.elevation)) m").foregroundStyle(m3.onSurfaceVariant)
                            }
                        }
                    }
                }
            }
        }
        Section {
            Text("Comprensori principali, con quota delle piste e zona del bollettino valanghe già impostate. Per gli altri usa «Località».")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var summitList: some View {
        Section {
            Picker("Mostra", selection: $summitKind) {
                Text("Tutto").tag(PeakKind?.none)
                Text("Cime").tag(PeakKind?.some(.peak))
                Text("Passi").tag(PeakKind?.some(.pass))
            }
            .pickerStyle(.segmented)
        }
        let items: [Peak] = query.isEmpty
            ? model.collectedPeaks.prefix(30).compactMap { model.peakIndex.peak(id: $0.peakID) }.filter { summitKind == nil || $0.kind == summitKind }
            : model.peakIndex.search(query, kind: summitKind)
        Section(query.isEmpty ? "Dove sei già stato" : "Risultati") {
            ForEach(items) { p in
                Button { pick(PlaceRef(peak: p, avalancheRegion: PlaceRef.guessAvalancheRegion(p.coordinate))) } label: {
                    HStack {
                        Image(systemName: p.kind.icon).foregroundStyle(m3.tertiary)
                        Text(p.name).foregroundStyle(m3.onSurface)
                        Spacer()
                        if let e = p.elevation { Text(Format.meters(e)).foregroundStyle(m3.onSurfaceVariant) }
                    }
                }
            }
            if items.isEmpty { Text(query.isEmpty ? "Cerca per nome." : "Nessun risultato.").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private var localityList: some View {
        if searching { HStack { ProgressView(); Text("Cerco…").foregroundStyle(.secondary) } }
        ForEach(results) { r in
            Button { resolve(kind: .locality, name: r.name, coordinate: r.coordinate) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.name).foregroundStyle(.primary)
                    if !r.subtitle.isEmpty { Text(r.subtitle).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        if !searching && results.isEmpty {
            Text(query.count < 3 ? "Scrivi almeno 3 lettere: località, passo, rifugio o indirizzo." : "Nessun risultato.")
                .foregroundStyle(.secondary)
        }
    }

    private func pick(_ p: PlaceRef) {
        onPick(p)
        dismiss()
    }

    /// Localities and map points: altitude from Open-Meteo (90 m terrain model).
    private func resolve(kind: PlaceRef.Kind, name: String, coordinate c: Coordinate) {
        resolving = true
        Task {
            var ele = 1500.0
            if let data = try? await Net.get(OpenMeteo.elevationURL(c)), let e = OpenMeteo.decodeElevation(data) { ele = e.rounded(to: 10) }
            resolving = false
            pick(PlaceRef(kind: kind, name: name, lat: c.lat, lon: c.lon, elevation: ele, avalancheRegion: PlaceRef.guessAvalancheRegion(c),
                          resortID: Resort.nearest(to: c, within: 5000)?.id))
        }
    }
}

/// Row showing a chosen place (or the button to choose one).
struct PlaceRow: View {
    @Environment(\.m3) private var m3
    let place: PlaceRef?
    var placeholder = "Scegli il luogo"

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(icon: place?.kind.icon ?? "mappin.and.ellipse", tones: m3.tertiaryTones, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(place?.name ?? placeholder).foregroundStyle(m3.onSurface).lineLimit(2)
                if let p = place {
                    Text("\(p.kind.title) · \(Int(p.elevation)) m").font(.footnote).foregroundStyle(m3.onSurfaceVariant)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(m3.onSurfaceVariant)
        }
    }
}
