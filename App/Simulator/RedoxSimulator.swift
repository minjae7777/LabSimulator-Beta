import ChemCore
import SwiftData
import SwiftUI

// 7주차 산화-환원 적정(과망간산칼륨법). 근거: 앱 예시 절차.

nonisolated enum RedoxPart: String, CaseIterable, Identifiable, Codable, Sendable {
    case standardization
    case peroxide

    var id: String { rawValue }
    var title: String { self == .standardization ? "KMnO₄ 표준화" : "H₂O₂ 정량" }

    var steps: [String] {
        switch self {
        case .standardization:
            ["Na₂C₂O₄ 칭량 후 증류수 50 mL와 3 M H₂SO₄ 10 mL에 녹이기", "60~70 ℃로 가열하기(끓이지 않음)",
             "뷰렛에 KMnO₄를 채우고 초기 눈금 기록", "연분홍색이 30초 지속되면 종말점 판정"]
        case .peroxide:
            ["3 % H₂O₂ 10.00 mL를 100 mL로 희석", "희석 시료 10.00 mL + 증류수 20 mL + 3 M H₂SO₄ 10 mL(가열 안 함)",
             "연분홍색이 30초 지속되면 종말점 판정"]
        }
    }

    var dosingStage: Int { steps.count - 1 }
    var procedureSource: String { self == .standardization ? "앱 예시 절차 · 표준화 단계" : "앱 예시 절차 · 정량 단계" }
    /// 플라스크 초기 부피(mL). 표준화(50 + 10)와 정량(10 + 20 + 10).
    var flaskML: Double { self == .standardization ? 60 : 40 }
}

nonisolated struct RedoxConditions: Codable, Equatable, Sendable {
    var oxalateMass = 0.166          // 예시 목표 0.166 g
    var permanganateMolarity = 0.020 // 0.02 M KMnO₄ (연습용 실제 농도)
    var peroxidePercent = 3.0        // 3 % H₂O₂
    var heated = true                // 60~70 ℃
    static let dilution = 10.0       // 10.00 mL → 100 mL
    static let aliquotML = 10.0      // 희석 시료 10.00 mL
    static let buretteML = 50.0      // 50 mL 뷰렛
}

/// 결정적 모델. 당량점 전에는 MnO₄⁻가 즉시(가열·자동촉매에 따라) 소모되고, 이후 과량이 색을 낸다.
nonisolated struct RedoxModel: Sendable {
    let part: RedoxPart
    let conditions: RedoxConditions
    let ratio: Double                // MnO₄⁻ : 환원제 = 2 : 5 → 0.4
    let oxalateMolarMass: Double
    let peroxideMolarMass: Double

    // 표시용 근사색. MnO₄⁻ 보라, 묽은 과량은 연분홍(일반적인 관찰).
    static let permanganate = IndicatorColor(red: 0.42, green: 0.05, blue: 0.45, opacity: 0.92)
    static let pink = IndicatorColor(red: 0.86, green: 0.27, blue: 0.62)

    /// 플라스크의 환원제 몰수.
    var reductantMoles: Double {
        switch part {
        case .standardization:
            return conditions.oxalateMass / oxalateMolarMass
        case .peroxide:
            // w/v % = g/100 mL → mol/L = % × 10 ÷ M. 10배 희석 후 10.00 mL 분취.
            let stock = conditions.peroxidePercent * 10 / peroxideMolarMass
            return stock / RedoxConditions.dilution * RedoxConditions.aliquotML / 1000
        }
    }

    var equivalenceML: Double { reductantMoles * ratio / conditions.permanganateMolarity * 1000 }

    func excessMolarity(at volumeML: Double) -> Double {
        let excessMoles = conditions.permanganateMolarity * max(0, volumeML - equivalenceML) / 1000
        return excessMoles / ((part.flaskML + volumeML) / 1000)
    }

    // ponytail: 색 농도 3×10⁻⁵ M 포화 상수는 앱 연습값(한 방울 과량이 연분홍으로 보이게), 측정 흡광도로 보정 가능
    func flaskColor(at volumeML: Double) -> IndicatorColor {
        let strength = 1 - exp(-excessMolarity(at: volumeML) / 3e-5)
        return IndicatorColor(red: Self.pink.red, green: Self.pink.green, blue: Self.pink.blue, opacity: 0.9 * strength)
    }

    func colorLabel(at volumeML: Double) -> String {
        let opacity = flaskColor(at: volumeML).opacity
        return opacity < 0.05 ? "무색" : opacity < 0.6 ? "연분홍" : "진한 분홍~보라"
    }

    // ponytail: 탈색 시간 계수는 앱 연습값. 일반적으로 「초기엔 느리고 Mn²⁺가 쌓이면 빨라짐」만 알려져 있음
    /// 떨어진 MnO₄⁻의 보라색이 사라지는 데 걸리는 시간(초). 당량점 이후에는 사라지지 않으므로 nil.
    func fadeSeconds(at volumeML: Double) -> Double? {
        guard volumeML < equivalenceML else { return nil }
        guard part == .standardization else { return 0.6 }
        let progress = volumeML / equivalenceML
        return (conditions.heated ? 1 : 4) * (0.6 + 5 * exp(-8 * progress))
    }
}

struct RedoxSimulator: View {
    @State private var flaskURL: URL?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @Environment(\.activeExperimentProject) private var project
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("simulation.dropML") private var preferredDropML = 0.05
    @AppStorage("simulation.maximumFlow") private var preferredMaximumFlow = 4.0
    @State private var part = RedoxPart.standardization
    @State private var conditions = RedoxConditions()
    @State private var flow = BuretteFlow()
    @State private var errors = TitrationErrors()
    @State private var stage = 0
    @State private var answer = false
    @State private var lens = true
    @State private var endpoint: Double?
    @State private var reading = ""
    @State private var savedReading: Double?
    @State private var standardizedMolarity: Double?
    @State private var problem: String?
    @FocusState private var readingFocused: Bool

    let catalog: ReagentCatalog

    init(catalog: ReagentCatalog, flaskURL: URL?) {
        self.catalog = catalog
        _flaskURL = State(initialValue: flaskURL)
    }

    private var capacity: Double { RedoxConditions.buretteML }
    private var dropML: Double { min(max(preferredDropML, 0.01), 0.20) }
    private var maximumFlow: Double { min(max(preferredMaximumFlow, 0.5), 8) }
    private var canDose: Bool { stage == part.dosingStage && endpoint == nil }

    private var model: RedoxModel? {
        let reagents = catalog.reagents
        guard let oxalate = reagents.first(where: { $0.id == "sodium-oxalate" })?.molarMass?.value,
              let peroxide = reagents.first(where: { $0.id == "hydrogen-peroxide" })?.molarMass?.value,
              let ratio = reagents.first(where: { $0.id == "kmno4" })?.properties["permanganateToReductantRatio"]?.value
        else { return nil }
        return RedoxModel(part: part, conditions: conditions, ratio: ratio,
                          oxalateMolarMass: oxalate, peroxideMolarMass: peroxide)
    }

    private func parsedReading(_ text: String) -> Double? {
        guard let value = AnalysisTemplate.Input.number(text), (0...capacity).contains(value) else { return nil }
        return value
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 3 * DS.Space.s4
            let wide = width >= DS.Layout.simTwoColumnWidth && !typeSize.isAccessibilitySize
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.s4))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s4))
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.s4) {
                    header
                    if let model {
                        layout {
                            bench(model).frame(width: wide ? width * 0.55 : nil)
                            controls(model).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ContentUnavailableView("과망간산칼륨 적정 시약 자료를 확인해 주세요", image: "triangle-alert")
                    }
                }
                .padding(DS.Space.s4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                progress.padding(.horizontal, DS.Space.s4).padding(.vertical, DS.Space.s2)
                    .background(DS.Palette.bg)
            }
        }
        .background(DS.Palette.bg)
        .navigationTitle("적정 리허설")
        .onDisappear { pauseDosing() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { pauseDosing() }
        }
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("확인", role: .cancel) {}
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack { title; Spacer(); resetButton }
            VStack(alignment: .leading) { title; resetButton }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text("과망간산칼륨 적정").dsFont(DS.TypeScale.h2)
                .accessibilityIdentifier("sim7-title")
            Picker("실험", selection: Binding(get: { part }, set: { newValue in
                guard newValue != part else { return }
                part = newValue
                resetDosing()
                stage = 0
            })) {
                ForEach(RedoxPart.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("sim7-part")
        }
    }

    private var resetButton: some View {
        Button("처음부터", image: .rotateCcw) {
            resetDosing()
            stage = 0
            answer = false
        }
        .buttonStyle(.bordered)
    }

    private func bench(_ model: RedoxModel) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("실험대").dsFont(DS.TypeScale.h4)
            TitrationBench(flaskURL: flaskURL, flow: flow, look: { total in
                               let fade = model.fadeSeconds(at: total)
                               return BenchLook(titrant: RedoxModel.permanganate, flask: model.flaskColor(at: total),
                                                flash: fade == nil ? nil : RedoxModel.permanganate,
                                                flashSeconds: fade ?? 1)
                           },
                           dropML: dropML, capacity: capacity, maximumFlow: maximumFlow, active: canDose,
                           magnified: lens, setRate: { flow.setRate($0, at: .now, limit: capacity) })
            TimelineView(.periodic(from: .now, by: 0.15)) { timeline in
                let volume = flow.totalVolume(at: timeline.date, capacity: capacity)
                Text("적가 \(simNumber(volume)) mL · 플라스크 \(model.colorLabel(at: volume))")
                    .dsFont(DS.TypeScale.cardTitle)
                    .accessibilityIdentifier("sim7-status")
            }
            Toggle("메니스커스 확대", isOn: $lens).toggleStyle(.switch)
            if stage >= part.dosingStage {
                TimelineView(.periodic(from: .now, by: 0.15)) { timeline in
                    let empty = flow.volume(at: timeline.date, limit: capacity) >= capacity
                    VStack(alignment: .leading, spacing: DS.Space.s2) {
                        ViewThatFits(in: .horizontal) {
                            HStack { doseActions(empty: empty) }
                            VStack(alignment: .leading) { doseActions(empty: empty) }
                        }
                        if canDose {
                            Slider(value: Binding(get: { flow.rate }, set: { flow.setRate($0, at: .now, limit: capacity) }),
                                   in: 0...maximumFlow) {
                                Text("유량 \(simNumber(flow.rate, 1)) mL/s")
                            }
                            .disabled(empty)
                            .accessibilityIdentifier("sim7-flow")
                            Text(part == .standardization
                                 ? "처음 몇 방울은 탈색이 느립니다. 색이 사라진 뒤 다음 방울을 넣고, 반응이 빨라지면 속도를 높이세요."
                                 : "가열하지 않습니다. 연분홍색이 30초 지속되면 종말점입니다.")
                                .font(.caption).foregroundStyle(DS.Palette.textLabel)
                        }
                    }
                    .onChange(of: empty) { _, empty in
                        if empty { flow.setRate(0, at: .now, limit: capacity) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func doseActions(empty: Bool) -> some View {
        Button("한 방울 · \(simNumber(dropML)) mL", image: .droplet) {
            flow.addDrop(dropML, at: .now, limit: capacity)
        }
        #if os(macOS)
        .keyboardShortcut(.space, modifiers: [])
        #endif
        .disabled(!canDose || empty)
        .accessibilityIdentifier("sim7-drop")
        Button("젓기", image: .rotateCw) {
            flow.stir(at: .now, limit: capacity)
        }
        .disabled(!canDose)
        Button("종말점 판정", image: .flag) {
            flow.setRate(0, at: .now, limit: capacity)
            guard flow.restingML > 0 else { return }
            endpoint = flow.totalVolume(at: .now, capacity: capacity)
        }
        .disabled(!canDose)
        .accessibilityIdentifier("sim7-endpoint")
    }

    private func controls(_ model: RedoxModel) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            Toggle("정답 보기", isOn: $answer).toggleStyle(.switch)
            if answer {
                Text("당량점 \(simNumber(model.equivalenceML)) mL")
                    .font(.caption).accessibilityIdentifier("sim7-equivalence")
            }
            if let endpoint {
                exercise(model, endpoint: endpoint)
            } else {
                conditionPanel
                TitrationErrorControls(errors: $errors, showsBalance: false)
            }
        }
    }

    private var conditionPanel: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("조건").dsFont(DS.TypeScale.h4)
            if part == .standardization {
                Stepper("Na₂C₂O₄ \(simNumber(conditions.oxalateMass, 3)) g",
                        value: condition(\.oxalateMass), in: 0.160...0.180, step: 0.001)
                    .accessibilityIdentifier("sim7-oxalate")
                handout("Na₂C₂O₄ 0.16~0.18 g (목표 0.166 g)")
                Toggle("60~70 ℃ 가열", isOn: condition(\.heated)).toggleStyle(.switch)
                    .accessibilityIdentifier("sim7-heat")
                handout("실온에서는 반응이 매우 느려 60~70 ℃로 가열")
            } else {
                Stepper("H₂O₂ 원액 \(simNumber(conditions.peroxidePercent, 1)) % (w/v)",
                        value: condition(\.peroxidePercent), in: 2.0...4.0, step: 0.1)
                handout("3 % H₂O₂를 10배 희석해 10.00 mL 분취")
                if let standardizedMolarity {
                    Text("KMnO₄ 표준화 결과 \(simNumber(standardizedMolarity, 5)) M을 계산에 사용합니다.")
                        .font(.caption)
                } else {
                    Text("KMnO₄ 표준화를 먼저 마치면 그 결과로 계산합니다. 지금은 공칭 농도를 씁니다.")
                        .font(.caption).foregroundStyle(DS.Palette.textLabel)
                }
            }
            Stepper("KMnO₄ 실제 \(simNumber(conditions.permanganateMolarity, 4)) M",
                    value: condition(\.permanganateMolarity), in: 0.0150...0.0250, step: 0.0005)
            handout("0.02 M KMnO₄ · 50 mL 뷰렛")
            Text("뷰렛의 KMnO₄는 진해서 메니스커스 윗면에서 읽습니다.")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    private func handout(_ detail: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                SourceBadge(source: .handout, needsConfirmation: false)
                Text("예시 절차 \(detail)").font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            VStack(alignment: .leading) {
                SourceBadge(source: .handout, needsConfirmation: false)
                Text("예시 절차 \(detail)").font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
        }
    }

    private func condition<Value: Equatable>(_ keyPath: WritableKeyPath<RedoxConditions, Value>) -> Binding<Value> {
        Binding(get: { conditions[keyPath: keyPath] }, set: { value in
            guard value != conditions[keyPath: keyPath] else { return }
            resetDosing()
            conditions[keyPath: keyPath] = value
        })
    }

    private func pauseDosing() {
        if flow.rate > 0 { flow.setRate(0, at: .now, limit: capacity) }
    }

    private func resetDosing() {
        flow = BuretteFlow()
        endpoint = nil
        savedReading = nil
        reading = ""
        readingFocused = false
        stage = min(stage, part.dosingStage)
    }

    @ViewBuilder private func exercise(_ model: RedoxModel, endpoint: Double) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("눈금 읽기").dsFont(DS.TypeScale.h4)
            if let savedReading {
                Label("리허설 완료", image: "circle-check").accessibilityIdentifier("sim7-completed")
                Text("실제 \(simNumber(endpoint)) mL · 판독 \(simNumber(savedReading)) mL")
                result(model, endpoint: endpoint, readML: savedReading)
            } else {
                Text("확대한 뷰렛에서 메니스커스 윗면을 읽으세요.").font(.caption)
                TextField("판독 부피 (mL)", text: $reading)
                    .textFieldStyle(.roundedBorder)
                    .focused($readingFocused)
                    .submitLabel(.done)
                    .onSubmit { submit(model, endpoint: endpoint) }
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .accessibilityIdentifier("sim7-reading")
                Button("판독 제출", image: .check) { submit(model, endpoint: endpoint) }
                    .buttonStyle(.borderedProminent)
                    .disabled(parsedReading(reading) == nil)
                    .accessibilityIdentifier("sim7-submit")
            }
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
        if savedReading != nil {
            TitrationErrorControls(errors: $errors, showsBalance: false)
            comparison(model, endpoint: endpoint)
        }
    }

    /// 판독 부피로 표준화·정량 식을 계산한다. 표준화는 M(KMnO₄), 정량은 원시료 M(H₂O₂)와 w/v %.
    private func outcome(_ model: RedoxModel, readML: Double) throws -> (molarity: Double, percent: Double?) {
        switch part {
        case .standardization:
            let molarity = try AnalysisFormula.redoxStandardization.evaluate(
                [conditions.oxalateMass, model.oxalateMolarMass, readML, model.ratio])
            return (molarity, nil)
        case .peroxide:
            let titrant = standardizedMolarity ?? conditions.permanganateMolarity
            let diluted = try AnalysisFormula.redoxSample.evaluate([titrant, readML, RedoxConditions.aliquotML, model.ratio])
            let stock = try AnalysisFormula.undiluted.evaluate([diluted, RedoxConditions.dilution])
            return (stock, try AnalysisFormula.massVolumePercent.evaluate([stock, model.peroxideMolarMass]))
        }
    }

    @ViewBuilder private func result(_ model: RedoxModel, endpoint: Double, readML: Double) -> some View {
        if let value = try? outcome(model, readML: readML) {
            if let percent = value.percent {
                Text("H₂O₂ \(simNumber(value.molarity, 4)) M · \(simNumber(percent, 2)) % (w/v)")
                Text("원액 설정 \(simNumber(conditions.peroxidePercent, 1)) %와 비교하세요.").font(.caption)
            } else {
                Text("KMnO₄ \(simNumber(value.molarity, 5)) M (실제 \(simNumber(conditions.permanganateMolarity, 4)) M)")
            }
        }
    }

    private func submit(_ model: RedoxModel, endpoint: Double) {
        guard savedReading == nil, let read = parsedReading(reading) else { return }
        struct Record: Codable {
            let part: RedoxPart
            let conditions: RedoxConditions
            let dropML: Double
            let titrantMolarity: Double?
        }
        do {
            let record = Record(part: part, conditions: conditions, dropML: dropML,
                                titrantMolarity: part == .peroxide ? standardizedMolarity : nil)
            let encoder = JSONEncoder()
            try SimulationRun.record(week: 7, scenarioRaw: part == .standardization ? "kmno4-standardization" : "h2o2-assay",
                                     conditionsData: encoder.encode(record), errorsData: encoder.encode(errors),
                                     endpointML: endpoint, userReadingML: read, projectID: project?.recordID, in: context)
            savedReading = read
            readingFocused = false
            if part == .standardization { standardizedMolarity = try? outcome(model, readML: read).molarity }
        } catch { problem = "리허설 기록을 저장하지 못했습니다." }
    }

    private func comparison(_ model: RedoxModel, endpoint: Double) -> some View {
        let volumes = try? errors.volumes(at: endpoint, dropML: dropML)
        let ideal = try? outcome(model, readML: endpoint)
        let applied = volumes.flatMap { try? outcome(model, readML: $0.readML) }
        let unit = part == .standardization ? "KMnO₄ 농도" : "H₂O₂ 농도"
        return VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("오차 비교").dsFont(DS.TypeScale.h4)
            if let volumes, let ideal, let applied {
                Grid(alignment: .leading, horizontalSpacing: DS.Space.s2, verticalSpacing: DS.Space.s1) {
                    GridRow { Text("항목"); Text("오차 없음"); Text("오차 적용") }.font(.caption.bold())
                    GridRow { Text("실제 배출"); Text("\(simNumber(endpoint)) mL"); Text("\(simNumber(volumes.deliveredML)) mL") }
                    GridRow { Text("시차 판독"); Text("\(simNumber(endpoint)) mL"); Text("\(simNumber(volumes.readML)) mL") }
                    GridRow { Text(unit); Text("\(simNumber(ideal.molarity, 5)) M"); Text("\(simNumber(applied.molarity, 5)) M") }
                }
                .font(.caption)
                if let change = try? AnalysisFormula.percentDifference.evaluate([applied.molarity, ideal.molarity]) {
                    Text("농도 변화 \(simNumber(abs(change))) %\(change < 0 ? " 낮음" : change > 0 ? " 높음" : "")")
                }
            } else {
                Text("오차를 적용한 판독 부피가 0 mL 이하입니다. 시차 또는 종말점을 조절하세요.")
            }
        }
        .accessibilityIdentifier("sim7-error-result")
    }

    private var progress: some View {
        let steps = part.steps
        let current = min(stage, steps.count - 1)
        return VStack(alignment: .leading, spacing: DS.Space.s2) {
            ProgressView(value: Double(current + 1), total: Double(steps.count))
                .accessibilityLabel("실험 진행")
            Text("\(current + 1) / \(steps.count) · \(steps[current])")
                .dsFont(DS.TypeScale.cardTitle)
            HStack {
                SourceBadge(source: .handout, needsConfirmation: false)
                Text(part.procedureSource).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            Label("보안경·장갑·실험복을 착용하세요. KMnO₄는 피부와 옷에 갈색 얼룩을 남깁니다.",
                  image: "shield-alert").font(.caption)
            if stage < part.dosingStage {
                Button("다음 단계", image: .arrowRight) { stage += 1 }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("sim7-next")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
