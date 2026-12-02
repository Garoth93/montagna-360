import SwiftUI
import CrestaCore

/// "Programma": planned outings ("on the 20th I'll be at San Pellegrino").
struct PlansView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.m3) private var m3
    @State private var editing: PlannedOuting?
    @State private var showPast = false

    var body: some View {
        let upcoming = PlanLogic.upcoming(model.data.plans)
        let past = PlanLogic.past(model.data.plans)
        ScreenScroll {
            if upcoming.isEmpty {
                EmptyStateView(icon: "calendar.badge.plus", title: "Nessuna uscita in programma",
                               message: "Scegli una data e un luogo: comprensorio, cima, passo o località. Cresta ti mostra il Go/No-Go di quel giorno, la sera prima ti avvisa e ti fa preparare lo zaino giusto.")
            } else {
                if let next = upcoming.first {
                    NavigationLink(value: PlanRoute(id: next.id)) { NextPlanHero(plan: next) }.buttonStyle(PressableStyle())
                }
                let rest = Array(upcoming.dropFirst())
                if !rest.isEmpty {
                    SectionTitle("Più avanti", trailing: "\(rest.count)")
                    ForEach(rest) { p in
                        NavigationLink(value: PlanRoute(id: p.id)) { PlanRowView(plan: p) }.buttonStyle(PressableStyle())
                    }
                }
            }
            PillButton(title: "Programma un'uscita", icon: "plus", tones: m3.primaryTones, filled: upcoming.isEmpty) {
                editing = PlanEditor.newPlan(model: model)
            }
            if !past.isEmpty {
                Button { withAnimation(.m3Spatial) { showPast.toggle() } } label: {
                    HStack {
                        Text("Passate").font(.m3TitleMedium).foregroundStyle(m3.onSurface)
                        Spacer()
                        Text("\(past.count)").font(.m3LabelLarge).foregroundStyle(m3.onSurfaceVariant)
                        Image(systemName: showPast ? "chevron.up" : "chevron.down").foregroundStyle(m3.onSurfaceVariant)
                    }
                    .padding(.top, 10)
                }
                .buttonStyle(.plain)
                if showPast {
                    ForEach(past) { p in
                        NavigationLink(value: PlanRoute(id: p.id)) { PlanRowView(plan: p) }.buttonStyle(PressableStyle())
                    }
                }
            }
        }
        .navigationTitle("Programma")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = PlanEditor.newPlan(model: model) } label: { Image(systemName: "plus") }
            }
            ToolbarItem(placement: .topBarLeading) { SettingsButton() }
        }
        .navigationDestination(for: PlanRoute.self) { PlanDetailView(planID: $0.id) }
        .navigationDestination(for: UUID.self) { OutingDetailView(outingID: $0) }
        .sheet(item: $editing) { PlanEditor(plan: $0).presentationCornerRadius(32) }
        .refreshable { await model.refreshPlans() }
        .task { await model.refreshPlans() }
    }
}

struct PlanRoute: Hashable { let id: UUID }

/// Big card of the next planned outing (also on the home screen).
struct NextPlanHero: View {
    @Environment(AppModel.self) private var model
    @Environment(\.m3) private var m3
    let plan: PlannedOuting

    var body: some View {
        let days = PlanLogic.daysUntil(plan)
        let w = PlanLogic.window(plan)
        let r = model.goResult(for: plan.goTarget, from: w.from, to: w.to, winter: Season.isWinter(date: plan.date))
        let hasData = PlanLogic.hasForecast(plan) && model.goCache[plan.id]?.forecast != nil
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(days == 0 ? "Oggi" : days == 1 ? "Domani" : "Tra \(days) giorni").font(.m3LabelLarge).opacity(0.85)
                    Text(plan.place.name).font(.m3HeadlineMedium).lineLimit(2)
                    Text("\(Format.dayMonth(plan.date).capitalized) · \(plan.kind.title)").font(.m3BodyMedium).opacity(0.85)
                }
                Spacer()
                if hasData {
                    ScoreGauge(score: r.score, tones: r.tones(m3), size: 84)
                } else {
                    IconBadge(icon: plan.kind.icon, tones: m3.primaryTones, size: 64, cookie: true, filled: true)
                }
            }
            if hasData {
                Text("Go/No-Go: \(r.verdictTitle)").font(.m3TitleSmall)
            } else if !PlanLogic.hasForecast(plan) {
                Text("Il Go/No-Go arriva 7 giorni prima, con le previsioni.").font(.m3BodySmall).opacity(0.85)
            }
        }
        .foregroundStyle(m3.onPrimaryContainer)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(m3.primaryContainer, in: ExpressiveShape(corner: 40))
    }
}

struct PlanRowView: View {
    @Environment(\.m3) private var m3
    let plan: PlannedOuting

    var body: some View {
        let days = PlanLogic.daysUntil(plan)
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text("\(Calendar.current.component(.day, from: plan.date))").font(.m3TitleLarge)
                Text(String(Format.monthName(Calendar.current.component(.month, from: plan.date)).prefix(3))).font(.m3LabelSmall)
            }
            .foregroundStyle(m3.onSecondaryContainer)
            .frame(width: 52, height: 52)
            .background(m3.secondaryContainer, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.place.name).font(.m3TitleSmall).foregroundStyle(m3.onSurface).lineLimit(1)
                Text("\(plan.kind.title) · \(plan.place.kind.title)").font(.m3BodySmall).foregroundStyle(m3.onSurfaceVariant)
            }
            Spacer()
            switch plan.status {
            case .done: TagLabel(text: "fatta", icon: "checkmark", tones: m3.successTones)
            case .skipped: TagLabel(text: "saltata", icon: "xmark", tones: m3.neutral)
            case .planned:
                if days < 0 { TagLabel(text: "da confermare", icon: "questionmark", tones: m3.warningTones) }
                else { Text(days == 0 ? "oggi" : days == 1 ? "domani" : "tra \(days) gg").font(.m3LabelLarge).foregroundStyle(m3.onSurfaceVariant) }
            }
        }
        .padding(12)
        .background(m3.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct PlanEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var plan: PlannedOuting
    @State private var hasPlace: Bool
    @State private var showPicker = false

    init(plan: PlannedOuting) {
        _plan = State(initialValue: plan)
        _hasPlace = State(initialValue: !plan.place.name.isEmpty)
    }

    /// Empty plan for tomorrow, kind from the season.
    @MainActor static func newPlan(model: AppModel) -> PlannedOuting {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
        let date = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        return PlannedOuting(date: date, place: PlaceRef(kind: .locality, name: "", lat: 0, lon: 0, elevation: 0),
                             kind: model.seasonKind == .winter ? .resortSki : .hike)
    }

    var body: some View {
        let exists = model.data.plans.contains { $0.id == plan.id }
        NavigationStack {
            Form {
                Section {
                    DatePicker("Quando", selection: $plan.date, in: Calendar.current.startOfDay(for: Date())...)
                    Button { showPicker = true } label: { PlaceRow(place: hasPlace ? plan.place : nil, placeholder: "Dove vai?") }
                }
                Section {
                    Picker("Attività", selection: $plan.kind) {
                        ForEach(ActivityKind.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                    }
                    Picker("Zaino", selection: Binding(get: { plan.backpackID ?? PlanLogic.suggestedBackpack(for: plan.kind, backpacks: model.data.backpacks)?.id },
                                                     set: { plan.backpackID = $0 })) {
                        Text("Nessuno").tag(UUID?.none)
                        ForEach(model.data.backpacks) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
                Section("Note") {
                    TextField("Con chi, cosa portare, piano B…", text: $plan.note, axis: .vertical).lineLimit(2...6)
                }
                if exists {
                    Section {
                        Button("Elimina", role: .destructive) { model.deletePlan(plan.id); dismiss() }
                    }
                }
            }
            .navigationTitle(exists ? "Modifica uscita" : "Nuova uscita")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        if plan.backpackID == nil { plan.backpackID = PlanLogic.suggestedBackpack(for: plan.kind, backpacks: model.data.backpacks)?.id }
                        model.savePlan(plan)
                        dismiss()
                    }
                    .disabled(!hasPlace)
                }
            }
            .sheet(isPresented: $showPicker) {
                PlacePicker(title: "Dove vai?") { p in
                    plan.place = p
                    hasPlace = true
                    // Sensible activity for the place, if still the default.
                    switch p.kind {
                    case .resort: plan.kind = .resortSki
                    case .pass: if !Season.isWinter(date: plan.date) { plan.kind = .bike }
                    case .peak: plan.kind = Season.isWinter(date: plan.date) ? .skiTouring : .hike
                    default: break
                    }
                }
            }
        }
    }
}

struct PlanDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.m3) private var m3
    @Environment(\.dismiss) private var dismiss
    let planID: UUID
    @State private var editing: PlannedOuting?
    @State private var openBackpack: UUID?
    @State private var loading = false

    var body: some View {
        if let p = model.data.plans.first(where: { $0.id == planID }) {
            ScreenScroll {
                NextPlanHero(plan: p)
                goSection(p)
                if let r = Resort.resort(id: p.place.resortID) { LiftStatusCard(resort: r) }
                actions(p)
                if !p.note.isEmpty {
                    M3Card { Text(p.note).font(.m3BodyMedium).foregroundStyle(m3.onSurface) }
                }
                statusSection(p)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button { editing = p } label: { Image(systemName: "pencil.circle") } }
            }
            .task(id: p.id) {
                if PlanLogic.hasForecast(p), (model.goCache[p.id]?.fetchedAt.timeIntervalSinceNow ?? -99_999) < -1800 {
                    loading = true
                    await model.refreshGo(p.goTarget, quiet: true)
                    loading = false
                }
            }
            .refreshable { await model.refreshGo(p.goTarget) }
            .sheet(item: $editing) { PlanEditor(plan: $0).presentationCornerRadius(32) }
            .navigationDestination(item: $openBackpack) { BackpackDetailView(backpackID: $0) }
        } else {
            EmptyStateView(icon: "calendar", title: "Uscita non trovata", message: "")
        }
    }

    @ViewBuilder
    private func goSection(_ p: PlannedOuting) -> some View {
        if PlanLogic.hasForecast(p) {
            let w = PlanLogic.window(p)
            let r = model.goResult(for: p.goTarget, from: w.from, to: w.to, winter: Season.isWinter(date: p.date))
            SectionTitle("Go/No-Go di \(w.label)", trailing: loading ? "aggiorno…" : nil)
            ForEach(r.factors) { f in
                HStack(spacing: 12) {
                    Image(systemName: f.factor.icon).frame(width: 24).foregroundStyle(m3.primary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.factor.title).font(.m3TitleSmall).foregroundStyle(m3.onSurface)
                        Text(f.detail).font(.m3BodySmall).foregroundStyle(m3.onSurfaceVariant).lineLimit(2)
                    }
                    Spacer()
                    if let s = f.score { Text(Format.number(s, decimals: 1)).font(.m3TitleMedium).foregroundStyle(m3.onSurface) }
                }
                .padding(10)
                .background(m3.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            if let a = model.goCache[p.id]?.avalanche, Season.isWinter(date: p.date) { AvalancheCard(report: a) }
        }
    }

    @ViewBuilder
    private func actions(_ p: PlannedOuting) -> some View {
        HStack(spacing: 10) {
            Button { openBackpack = model.prepareBackpack(for: p)?.id } label: {
                Label("Zaino", systemImage: "backpack.fill").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            if let peakID = p.place.peakID {
                NavigationLink { LastLightView(initialPeakID: peakID) } label: {
                    Label("Ultima Luce", systemImage: "sunset.fill").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private func statusSection(_ p: PlannedOuting) -> some View {
        switch p.status {
        case .done:
            if let oid = p.outingID, model.outing(oid) != nil {
                SectionTitle("Com'è andata")
                NavigationLink(value: oid) { OutingRow(outing: model.outing(oid)!) }.buttonStyle(PressableStyle())
            } else {
                Label("Fatta", systemImage: "checkmark.circle.fill").foregroundStyle(m3.success)
            }
            Button("Segna come da fare") { model.setPlanStatus(.planned, plan: p.id) }.frame(maxWidth: .infinity)
        case .skipped:
            Label("Saltata", systemImage: "xmark.circle").foregroundStyle(m3.onSurfaceVariant)
            Button("Segna come da fare") { model.setPlanStatus(.planned, plan: p.id) }.frame(maxWidth: .infinity)
        case .planned:
            if PlanLogic.daysUntil(p) <= 0 {
                HStack(spacing: 10) {
                    Button { model.setPlanStatus(.done, plan: p.id) } label: { Label("Fatta", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(.borderedProminent)
                    Button { model.setPlanStatus(.skipped, plan: p.id) } label: { Label("Saltata", systemImage: "xmark").frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(.bordered)
                }
                Text("Quando l'uscita arriva da Strava o da un file, viene collegata da sola.").font(.m3BodySmall).foregroundStyle(m3.onSurfaceVariant)
            }
        }
    }
}

/// Lifts open at a resort (Dolomiti Superski pages, when available).
struct LiftStatusCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.m3) private var m3
    @Environment(\.openURL) private var openURL
    let resort: Resort
    @State private var loading = false

    var body: some View {
        if let s = resort.statusURL {
            let status = model.liftStatus[resort.id]
            M3Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Impianti", systemImage: "cablecar.fill").font(.m3TitleSmall).foregroundStyle(m3.onSurface)
                        Spacer()
                        if loading { ProgressView() }
                    }
                    if let st = status {
                        Text("\(st.open) aperti su \(st.total)").font(.m3HeadlineSmall).foregroundStyle(m3.onSurface)
                        M3Progress(value: st.fraction, tones: st.open > 0 ? m3.successTones : m3.neutral)
                        Text("Aggiornato \(Format.dayMonth(st.fetchedAt)) alle \(Format.time(st.fetchedAt))").font(.m3LabelSmall).foregroundStyle(m3.onSurfaceVariant)
                    } else if !loading {
                        Text("Stato non disponibile da qui: apri la pagina ufficiale.").font(.m3BodySmall).foregroundStyle(m3.onSurfaceVariant)
                    }
                    Button { if let u = URL(string: s) { openURL(u) } } label: { Label("Pagina impianti aperti", systemImage: "safari") }
                        .font(.m3LabelLarge)
                }
            }
            .task(id: resort.id) {
                if (status?.fetchedAt.timeIntervalSinceNow ?? -99_999) < -1800 {
                    loading = true
                    await model.refreshLifts(resort)
                    loading = false
                }
            }
        }
    }
}

/// Gear button that opens the settings (they left the tab bar).
struct SettingsButton: View {
    @State private var show = false

    var body: some View {
        Button { show = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel("Impostazioni")
            .sheet(isPresented: $show) {
                NavigationStack {
                    SettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine") { show = false } } }
                }
            }
    }
}
