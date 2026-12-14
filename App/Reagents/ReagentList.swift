import ChemCore
import SwiftUI

struct ReagentList: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: Reagent?
    @State private var room: ReagentCabinetRoom?
    @State private var search = ""
    @State private var confirmationOnly = false
    @State private var mode = DS.Layout.isPhone ? CabinetViewMode.list : .shelf
    let catalog: ReagentCatalog

    static func bottleImageName(for reagent: Reagent) -> String {
        switch reagent.id {
        case "hydrogen-peroxide": "CabinetBottlePeroxide"
        case "kmno4": "CabinetBottleAmber"
        case "sodium-oxalate": "CabinetBottleOxalate"
        case "methyl-orange": "CabinetBottleMethylOrange"
        case "acetic-acid": "CabinetBottleAceticAcid"
        case "naoh": "CabinetBottleSodiumHydroxide"
        case "sodium-acetate": "CabinetBottleSodiumAcetate"
        case "phenolphthalein": "CabinetBottlePhenolphthalein"
        default: "CabinetBottleGeneral"
        }
    }

    static func filtered(_ reagents: [Reagent], search: String, confirmationOnly: Bool) -> [Reagent] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return reagents.filter { reagent in
            let searchable = [reagent.nameKo, reagent.formula ?? "", reagent.displayFormula ?? ""] + reagent.aliasesKo
            return (!confirmationOnly || reagent.requiresConfirmation)
                && (query.isEmpty || searchable.contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    var body: some View {
        #if os(iOS)
        CabinetBrowseLayout(selected: $selected, browser: cabinet) { reagent in
            ReagentDetail(reagent: reagent, entry: entry(for: reagent), modelAvailable: true)
        }
        .onChange(of: search) { _, _ in selected = nil }
        .onChange(of: room) { _, _ in selected = nil }
        .onChange(of: confirmationOnly) { _, _ in selected = nil }
        #else
        cabinet(inline: false).searchable(text: $search, prompt: "이름, 별칭 또는 화학식")
        #endif
    }

    private func cabinet(inline: Bool) -> some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(spacing: 0) {
            #if os(iOS)
            CabinetSearchField(prompt: "이름, 별칭 또는 화학식", text: $search)
                .padding(.horizontal, DS.Space.s3)
                .padding(.top, DS.Space.s2)
            #endif
            if !DS.Layout.isPhone {
                HStack {
                    Text("실험 역할별 카탈로그")
                        .dsFont(DS.TypeScale.caption)
                        .foregroundStyle(DS.Palette.textLabel)
                    Spacer()
                    storageGuide
                }
                .padding(.horizontal, DS.Space.s3)
                .padding(.vertical, DS.Space.s2)
            }

            if !DS.Layout.isPhone, room == nil, query.isEmpty {
                ReagentCabinetChooser(reagents: catalog.reagents) { room in
                    withAnimation(reduceMotion ? nil : .timingCurve(0.25, 0.74, 0.22, 1, duration: 0.56)) {
                        self.room = room
                    }
                }
                .transition(reduceMotion ? .identity : .opacity)
            } else {
                let items = Self.filtered(catalog.reagents, search: search, confirmationOnly: confirmationOnly)
                    .filter { room?.contains($0) ?? true }
                roomContents(items, inline: inline)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .modifier(active: ReagentCabinetArrival(progress: 0),
                                             identity: ReagentCabinetArrival(progress: 1)),
                        removal: .opacity
                    ))
            }
        }
        .background(DS.Palette.bg)
        .accessibilityElement(children: .contain)
        .navigationTitle("시약장")
        #if os(iOS)
        .navigationBarTitleDisplayMode(DS.Layout.isPhone ? .inline : .automatic)
        #endif
        .accessibilityIdentifier("destination-reagents")
    }

    private func roomContents(_ reagents: [Reagent], inline: Bool) -> some View {
        VStack(spacing: 0) {
            if DS.Layout.isPhone {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        rolePicker.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: DS.Space.s2)
                        storageGuide.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading) {
                        rolePicker
                        storageGuide
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, DS.Space.s3)
            } else {
                HStack {
                    Button {
                        room = nil
                        search = ""
                    } label: {
                        Label("시약장 고르기", image: "chevron-left")
                    }
                    .accessibilityIdentifier("reagent-room-picker")
                    Spacer()
                    Text(room?.title ?? "전체 검색").dsFont(DS.TypeScale.h5)
                }
                .padding(.horizontal, DS.Space.s3)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s3) {
                    confirmationFilter.fixedSize()
                    CabinetViewPicker(mode: $mode)
                }
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    confirmationFilter
                    CabinetViewPicker(mode: $mode)
                }
            }
            .padding(DS.Space.s3)
            Divider()

            if reagents.isEmpty {
                if DS.Layout.isPhone {
                    ScrollView {
                        ContentUnavailableView {
                            Label("표시할 시약이 없습니다", image: "search")
                        } actions: {
                            VStack {
                                if !search.isEmpty { Button("검색어 지우기") { search = "" } }
                                if confirmationOnly || (room ?? .all) != .all {
                                    Button("필터 해제") {
                                        confirmationOnly = false
                                        room = .all
                                    }
                                }
                            }
                        }
                    }
                    .accessibilityIdentifier("cabinet-empty")
                } else {
                    ContentUnavailableView.search(text: search)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("cabinet-empty")
                }
            } else if mode == .shelf {
                CabinetShelf(sections: [CabinetSection(items: reagents)], scaleArtwork: inline && selected == nil) { reagent in
                    let tile = CabinetTile(name: reagent.nameKo, subtitle: reagent.displayFormula,
                                           needsConfirmation: reagent.requiresConfirmation,
                                           imageName: Self.bottleImageName(for: reagent), fallbackIcon: "flask-conical",
                                           showsBottleLabel: true)
                    reagentLink(reagent, inline: inline) { tile }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tile.spokenLabel)
                }
                .accessibilityIdentifier("cabinet-shelf")
            } else {
                List(reagents) { reagent in
                    reagentLink(reagent, inline: inline) { ReagentRow(reagent: reagent) }
                }
                .scrollDismissesKeyboard(.interactively)
                .accessibilityIdentifier("cabinet-list")
            }
        }
    }

    private var storageGuide: some View {
        NavigationLink("보관 관리") { ReagentStorageGuide(reagents: catalog.reagents) }
            .frame(minHeight: DS.Layout.isPhone ? DS.Layout.minimumTarget : nil)
            .accessibilityIdentifier("reagent-storage-guide")
    }

    private var rolePicker: some View {
        Picker("역할별 분류", selection: Binding(get: { room ?? .all }, set: { room = $0 })) {
            ForEach(ReagentCabinetRoom.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .frame(minHeight: DS.Layout.minimumTarget)
        .accessibilityIdentifier("reagent-role-picker")
    }

    private var confirmationFilter: some View {
        Toggle("확인 필요만 보기", isOn: $confirmationOnly)
            .toggleStyle(.switch)
            .dsFont(DS.TypeScale.body)
            .frame(minHeight: DS.Layout.isPhone ? DS.Layout.minimumTarget : nil)
            .accessibilityIdentifier("reagent-confirmation-filter")
    }

    private func entry(for reagent: Reagent) -> Int? {
        catalog.reagents.firstIndex { $0.id == reagent.id }.map { $0 + 1 }
    }

    @ViewBuilder private func reagentLink<Label: View>(
        _ reagent: Reagent, inline: Bool, @ViewBuilder label: () -> Label
    ) -> some View {
        if inline {
            Button { selected = reagent } label: {
                label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .background(selected?.id == reagent.id ? DS.Palette.accentTint : .clear)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected?.id == reagent.id ? .isSelected : [])
            .accessibilityIdentifier("reagent-\(reagent.id)")
        } else {
            NavigationLink {
                if DS.Layout.isPhone {
                    ReagentDetail(reagent: reagent, entry: entry(for: reagent))
                } else {
                    ReagentInspection(reagent: reagent, entry: entry(for: reagent))
                }
            } label: { label() }
            .accessibilityIdentifier("reagent-\(reagent.id)")
        }
    }

}

extension Reagent {
    var displayFormula: String? { formula.map { (try? formatChemicalFormula($0)) ?? $0 } }

    var requiresConfirmation: Bool {
        indicator?.needsConfirmation == true || values.contains { $0.value.needsConfirmation }
    }

    var values: [(label: String, value: SourcedValue, decimals: Int)] {
        var rows: [(String, SourcedValue, Int)] = []
        if let molarMass { rows.append(("몰질량", molarMass, 2)) }
        if let purity { rows.append(("순도", purity, 1)) }
        if let pKa { rows.append(("pKa", pKa, 2)) }
        for (key, value) in properties.sorted(by: { $0.key < $1.key }) {
            let details: (String, Int) = switch key {
            case "density": ("밀도", 5)
            case "concentration": ("농도", 0)
            case "solutionPercent": ("용액 농도", (value.value ?? 1) < 1 ? 1 : 0)
            case "labelConcentration": ("라벨 농도", 1)
            case "labelFactor": ("라벨 Factor", 3)
            case "permanganateToReductantRatio": ("과망간산 이온 : 환원제 몰비", 2)
            default: (key, 2)
            }
            rows.append((details.0, value, details.1))
        }
        return rows
    }
}

struct ReagentRow: View {
    let reagent: Reagent

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text(reagent.nameKo).dsFont(DS.TypeScale.cardTitle)
            if let formula = reagent.displayFormula {
                Text(formula).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
            }
            if let primary = reagent.values.first?.value {
                SourceBadge(source: primary.source, needsConfirmation: reagent.requiresConfirmation)
            } else if let indicator = reagent.indicator {
                SourceBadge(source: indicator.colorSource, needsConfirmation: indicator.needsConfirmation)
            }
        }
        .frame(minHeight: DS.Layout.isPhone ? DS.Layout.minimumTarget : nil)
    }
}

struct ReagentDetail: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsModel = false
    let reagent: Reagent
    var entry: Int? = nil
    var modelAvailable = false
    private static let experiments = (try? CatalogLoader.experiments().experiments) ?? []

    var body: some View {
        List {
            Section {
                if let entry {
                    let header = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s2))
                        : AnyLayout(HStackLayout(spacing: DS.Space.s2))
                    header {
                        Image(ReagentList.bottleImageName(for: reagent))
                            .resizable().scaledToFit()
                            .frame(width: DS.Space.s8 * 2, height: DS.Space.s8 * 2)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: DS.Space.s1) {
                            Text("시약 도감  /  No. \(entry.formatted(.number.precision(.integerLength(2))))")
                                .dsFont(DS.TypeScale.caption)
                                .foregroundStyle(DS.Palette.accent700)
                            ReagentRow(reagent: reagent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Space.s2)
                    .background(DS.Palette.accentTint, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
                } else {
                    ReagentRow(reagent: reagent)
                }
                NavigationLink { ReagentSafetyView(reagent: reagent) } label: {
                    Text("라벨 및 보관 기록").frame(minHeight: DS.Layout.isPhone ? DS.Layout.minimumTarget : nil)
                }
                .accessibilityIdentifier("reagent-safety-link")
            }
            if DS.Layout.isPhone || modelAvailable {
                Section {
                    Button(showsModel ? "시약병 3D 닫기" : "시약병 3D 열기", image: .box) {
                        showsModel.toggle()
                    }
                    .frame(minHeight: DS.Layout.minimumTarget)
                    .accessibilityIdentifier("reagent-show-model")
                    if showsModel { ReagentBottlePreview(reagent: reagent) }
                }
            }
            if !reagent.aliasesKo.isEmpty || reagent.cas != nil {
                Section {
                    if !reagent.aliasesKo.isEmpty {
                        Text("별칭 · " + reagent.aliasesKo.joined(separator: ", ")).dsFont(DS.TypeScale.body)
                    }
                    if let cas = reagent.cas { Text("CAS · \(cas)").dsFont(DS.TypeScale.body) }
                }
            }
            Section("물성 및 출처") {
                ForEach(Array(reagent.values.enumerated()), id: \.offset) { _, row in
                    ValueRow(label: row.label, value: row.value, decimals: row.decimals)
                }
                if let indicator = reagent.indicator {
                    IndicatorRow(indicator: indicator)
                }
                if !reagent.notes.isEmpty {
                    Text(reagent.notes).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
                }
            }
            Section("실험에서의 사용") {
                ForEach(Array(reagent.usages.enumerated()), id: \.offset) { _, usage in
                    VStack(alignment: .leading, spacing: DS.Space.s1) {
                        if let experiment = Self.experiments.first(where: { $0.week == usage.week }) {
                            Text(experiment.title).dsFont(DS.TypeScale.cardTitle)
                        }
                        Text(usage.description).dsFont(DS.TypeScale.body)
                    }
                }
            }
        }
        .navigationTitle(reagent.nameKo)
        .accessibilityIdentifier("reagent-detail")
    }
}

private func number(_ value: Double?, decimals: Int) -> String {
    guard let value else { return "미확인" }
    return (try? formatFixed(value, decimals: decimals)) ?? "\(value)"
}

private struct ValueRow: View {
    let label: String
    let value: SourcedValue
    let decimals: Int

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text(label).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
            Text(text).dsFont(DS.TypeScale.body)
            SourceBadge(source: value.source, needsConfirmation: value.needsConfirmation)
            Text(value.sourceDetail).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
            ForEach(value.alternatives, id: \.self) { alternative in
                let source = alternative.source.badgeTitle ?? "chemicals"
                Text("\(source) 대조값 · \(number(alternative.value, decimals: 4)) \(value.unit)")
                    .dsFont(DS.TypeScale.caption)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        var text = number(value.value, decimals: decimals)
        if let upper = value.upperValue { text += "~" + number(upper, decimals: decimals) }
        if value.value != nil { text += " " + value.unit }
        if value.qualifier == "이상" { text += " 이상" }
        return text
    }
}

private struct IndicatorRow: View {
    let indicator: Indicator

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            if let low = indicator.rangeLow, let high = indicator.rangeHigh {
                Text("변색 범위 · pH \(number(low, decimals: 1))~\(number(high, decimals: 1))")
                    .dsFont(DS.TypeScale.body)
                SourceBadge(source: indicator.source, needsConfirmation: indicator.needsConfirmation)
            }
            Text("색 · \(colorText)").dsFont(DS.TypeScale.body)
            SourceBadge(source: indicator.colorSource, needsConfirmation: indicator.needsConfirmation)
            if let detail = indicator.colorSourceDetail {
                Text(detail).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var colorText: String {
        if let table = indicator.colorTable {
            return table.map { "\($0.pH) \($0.color)" }.joined(separator: " · ")
        }
        return [indicator.colorLow, indicator.colorHigh].compactMap { $0 }.joined(separator: " → ")
    }
}
