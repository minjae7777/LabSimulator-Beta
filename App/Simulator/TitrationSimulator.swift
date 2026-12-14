import Charts
import ChemCore
import SwiftData
import SwiftUI

struct TitrationSimulator: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @Environment(\.activeExperimentProject) private var project
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("simulation.dropML") private var preferredDropML = 0.05
    @AppStorage("simulation.maximumFlow") private var preferredMaximumFlow = 4.0
    @State private var flaskURL: URL?
    @State private var content: PublishedKHP?
    @State private var conditions: SimulationConditions
    @State private var curve: TitrationCurve?
    @State private var flow = BuretteFlow()
    @State private var indicator = SimulationIndicator.phenolphthalein
    @State private var errors = TitrationErrors()
    @State private var stage = 0
    @State private var answer = false
    @State private var lens = true
    @State private var endpoint: Double?
    @State private var firstReading = ""
    @State private var reading = ""
    @State private var savedReading: Double?
    @State private var problem: String?
    @FocusState private var readingFocused: Bool

    let scenario: SimulationScenario
    let catalog: ReagentCatalog

    init(scenario: SimulationScenario, catalog: ReagentCatalog, releaseCache: FlaskReleaseCache) {
        self.scenario = scenario
        self.catalog = catalog
        _flaskURL = State(initialValue: releaseCache.modelURL)
        let published = scenario == .standardization ? releaseCache.khp : nil
        _content = State(initialValue: published)
        _conditions = State(initialValue: (try? published?.package.simulationConditions()) ?? scenario.defaultConditions)
    }

    private var steps: [String] { content?.package.steps.map(\.instruction) ?? scenario.steps }
    private var baseSource: SourcedValue { content?.package.conditions.baseConcentration.sourced ?? scenario.baseSource }
    private var buretteSource: SourcedValue { content?.package.conditions.buretteCapacity.sourced ?? SimulationScenario.buretteSource }

    private var dropML: Double { min(max(preferredDropML, 0.01), 0.20) }
    private var maximumFlow: Double { min(max(preferredMaximumFlow, 0.5), 8) }
    private var activeCatalog: ReagentCatalog { content?.reagents ?? catalog }
    private var acid: Reagent? { activeCatalog.reagents.first { $0.id == scenario.acidID } }
    private var dye: SimulationIndicatorScale? {
        SimulationIndicatorScale(activeCatalog.reagents.first { $0.id == indicator.rawValue }?.indicator)
    }
    private var dosingStage: Int { scenario == .standardization ? 3 : 2 }
    private var canDose: Bool { stage == dosingStage && endpoint == nil }
    private var capacity: Double { conditions.buretteCapacity.milliliters }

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
                    if let curve, let dye {
                        layout {
                            bench(curve, dye: dye).frame(width: wide ? width * 0.55 : nil)
                            controls(curve, dye: dye).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ContentUnavailableView("적정곡선을 준비 중입니다", image: "chart-line")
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
        .task(id: conditions) {
            let requested = conditions
            let reagent = acid
            let scenario = scenario
            let calculated = await Task.detached(priority: .userInitiated) {
                reagent.flatMap { try? scenario.curve(requested, reagent: $0) }
            }.value
            guard !Task.isCancelled else { return }
            curve = calculated
            if calculated == nil { problem = "조건과 시약 자료를 확인해 주세요." }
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
            Text(scenario.title).dsFont(DS.TypeScale.h2)
                .accessibilityIdentifier("sim-title")
            if acid?.pKa?.needsConfirmation == true || dye?.needsConfirmation == true {
                Label("확인 필요 값 사용", image: "triangle-alert")
                    .foregroundStyle(DS.Palette.accent700)
                    .accessibilityIdentifier("sim-source-warning")
                if let source = acid?.pKa, source.needsConfirmation, let value = source.value {
                    Text("pKa \(simNumber(value, 4)) · Hamer & Acree (1945), 25℃")
                        .font(.caption).foregroundStyle(DS.Palette.textLabel)
                }
            }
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

    private func bench(_ curve: TitrationCurve, dye: SimulationIndicatorScale) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("실험대").dsFont(DS.TypeScale.h4)
            TitrationBench(flaskURL: flaskURL, sampleML: content == nil ? 50 : conditions.sampleML, flow: flow, look: { total in
                               let color = dye.color(at: curve.pH(at: total))
                               return BenchLook(flask: color, flash: indicator == .phenolphthalein && color.opacity < 0.15 ? dye.high : nil)
                           },
                           dropML: dropML, capacity: capacity, maximumFlow: maximumFlow, active: canDose, magnified: lens,
                           setRate: { flow.setRate($0, at: .now, limit: capacity) })
            TimelineView(.periodic(from: .now, by: 0.15)) { timeline in
                let volume = flow.totalVolume(at: timeline.date, capacity: capacity)
                let pH = curve.pH(at: volume)
                Text("pH \(simNumber(pH)) · \(dye.label(at: pH))")
                    .dsFont(DS.TypeScale.cardTitle)
                    .accessibilityIdentifier("sim-current-ph")
            }
            Toggle("메니스커스 확대", isOn: $lens).toggleStyle(.switch)
            if stage >= dosingStage {
                TimelineView(.periodic(from: .now, by: 0.15)) { timeline in
                    let empty = flow.volume(at: timeline.date, limit: capacity) >= capacity
                    VStack(alignment: .leading, spacing: DS.Space.s2) {
                        ViewThatFits(in: .horizontal) {
                            HStack { doseActions(empty: empty) }
                            VStack(alignment: .leading) { doseActions(empty: empty) }
                        }
                        if canDose && empty {
                            refillControls
                        } else if canDose {
                            Slider(value: Binding(get: { flow.rate }, set: { flow.setRate($0, at: .now, limit: capacity) }),
                                   in: 0...maximumFlow) {
                                Text("유량 \(simNumber(flow.rate, 1)) mL/s")
                            }
                            .accessibilityIdentifier("sim-flow")
                            Text("꼭지를 오른쪽으로 돌리거나 유량을 조절하세요. 색이 섞인 뒤 종말점을 판정합니다.")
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
        .accessibilityIdentifier("sim-drop")
        Button("젓기", image: .rotateCw) {
            flow.stir(at: .now, limit: capacity)
        }
        .disabled(!canDose)
        Button("종말점 판정", image: .flag) {
            flow.setRate(0, at: .now, limit: capacity)
            guard flow.restingML > 0 else { return }
            endpoint = flow.totalVolume(at: .now, capacity: capacity)
            if scenario == .indicatorComparison { stage = 3 }
        }
        .disabled(!canDose)
        .accessibilityIdentifier("sim-endpoint")
    }

    @ViewBuilder private var refillControls: some View {
        if flow.refilled {
            Text("두 구간의 적가를 마쳤습니다. 종말점을 판정하세요.")
        } else {
            Label("뷰렛을 다시 채우세요", image: "triangle-alert")
                .accessibilityIdentifier("sim-empty")
            Text("채우기 전에 첫 구간의 최종 눈금을 읽어 입력하세요.").font(.caption)
            readingField("첫 구간 최종 눈금 (mL)", text: $firstReading, identifier: "sim-first-reading", submit: refill)
            Button("다시 채우기", image: .refreshCw, action: refill)
                .buttonStyle(.borderedProminent)
                .disabled(parsedReading(firstReading) == nil)
                .accessibilityIdentifier("sim-refill")
        }
    }

    private func refill() {
        guard parsedReading(firstReading) != nil, flow.refill(at: .now, capacity: capacity) else { return }
        readingFocused = false
    }

    private func controls(_ curve: TitrationCurve, dye: SimulationIndicatorScale) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            Text("적정곡선").dsFont(DS.TypeScale.h4)
            Toggle("정답 보기", isOn: $answer).toggleStyle(.switch)
            TimelineView(.periodic(from: .now, by: 0.15)) { timeline in
                let volume = flow.totalVolume(at: timeline.date, capacity: capacity)
                TitrationPlot(curve: curve, volume: volume, band: dye.range, answer: answer)
            }
            if answer {
                Text("당량점 \(simNumber(curve.equivalenceML)) mL · pH \(simNumber(curve.equivalencePH))\n반당량점 pH \(simNumber(curve.halfEquivalencePH))")
                    .font(.caption).accessibilityIdentifier("sim-equivalence")
            }
            if let endpoint {
                exercise(endpoint)
            } else {
                conditionPanel(dye)
                TitrationErrorControls(errors: $errors, showsBalance: scenario == .standardization)
            }
        }
    }

    private func conditionPanel(_ dye: SimulationIndicatorScale) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("조건").dsFont(DS.TypeScale.h4)
            if scenario == .standardization {
                Text("KHP \(conditions.actualKHPMass.formatted()) g · 증류수 \(conditions.sampleML.formatted()) mL")
                conditionSource(content?.package.conditions.khpMass.sourced ?? SimulationScenario.khpMassSource)
                if let sample = content?.package.conditions.sampleVolume.sourced { conditionSource(sample) }
                Text("페놀프탈레인")
            } else {
                Stepper("아세트산 시료 \(simNumber(conditions.sampleML, 0)) mL",
                        value: condition(\.sampleML), in: 5...20, step: 1)
                if conditions.sampleML == scenario.sampleSource.value { conditionSource(scenario.sampleSource) }
                Stepper("아세트산 \(simNumber(conditions.acidMolarity)) M",
                        value: condition(\.acidMolarity), in: 0.05...0.20, step: 0.01)
                if conditions.acidMolarity == scenario.acidSource.value { conditionSource(scenario.acidSource) }
                Picker("지시약", selection: $indicator) {
                    ForEach(SimulationIndicator.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: indicator) { _, _ in resetDosing() }
                .accessibilityIdentifier("sim-indicator")
            }
            Stepper("NaOH \(simNumber(conditions.baseMolarity, 3)) M",
                    value: condition(\.baseMolarity),
                    in: scenario == .standardization ? KHPPackage.baseRange : 0.100...0.300, step: 0.001)
                .accessibilityIdentifier("sim-base-molarity")
            if conditions.baseMolarity == baseSource.value { conditionSource(baseSource) }
            Picker("뷰렛 용량", selection: condition(\.buretteCapacity)) {
                ForEach(BuretteCapacity.allCases, id: \.self) { capacity in
                    Text("\(capacity.rawValue) mL").tag(capacity)
                }
            }
            .accessibilityIdentifier("sim-capacity")
            if conditions.buretteCapacity.milliliters == buretteSource.value { conditionSource(buretteSource) }
            Text(verbatim: "변색 범위 pH \(simNumber(dye.range.lowerBound, 1))~\(simNumber(dye.range.upperBound, 1))")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
            if scenario == .indicatorComparison {
                Text("같은 조건에서 지시약을 바꿔 각각 적정하세요. 지시약을 바꾸면 적가량이 초기화됩니다.")
                    .font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    private func conditionSource(_ value: SourcedValue) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                SourceBadge(source: value.source, needsConfirmation: value.needsConfirmation)
                Text(value.sourceDetail).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            VStack(alignment: .leading) {
                SourceBadge(source: value.source, needsConfirmation: value.needsConfirmation)
                Text(value.sourceDetail).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
        }
    }

    private func condition<Value: Equatable>(_ keyPath: WritableKeyPath<SimulationConditions, Value>) -> Binding<Value> {
        Binding(get: { conditions[keyPath: keyPath] }, set: { value in
            guard value != conditions[keyPath: keyPath] else { return }
            resetDosing()
            curve = nil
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
        firstReading = ""
        reading = ""
        readingFocused = false
        stage = min(stage, dosingStage)
    }

    @ViewBuilder private func exercise(_ endpoint: Double) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("눈금 읽기").dsFont(DS.TypeScale.h4)
            if let savedReading {
                Label("리허설 완료", image: "circle-check").accessibilityIdentifier("sim-completed")
                Text("실제 \(simNumber(endpoint)) mL · 판독 \(simNumber(savedReading)) mL")
                if flow.refilled, let first = parsedReading(firstReading), let last = parsedReading(reading) {
                    Text("첫 구간 \(simNumber(first)) mL + 두 번째 구간 \(simNumber(last)) mL")
                }
                Text("판독 − 실제 \(simNumber(savedReading - endpoint)) mL")
            } else {
                Text("확대한 뷰렛에서 메니스커스의 가장 낮은 부분을 읽으세요.")
                    .font(.caption)
                if flow.refilled, let first = parsedReading(firstReading) {
                    Text("첫 구간 최종 눈금 \(simNumber(first)) mL")
                }
                readingField(flow.refilled ? "두 번째 구간 최종 눈금 (mL)" : "판독 부피 (mL)",
                             text: $reading, identifier: "sim-reading") { submitReading(endpoint) }
                Button("판독 제출", image: .check) { submitReading(endpoint) }
                .buttonStyle(.borderedProminent)
                .disabled(parsedReading(reading) == nil)
                .accessibilityIdentifier("sim-submit")
            }
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
        if savedReading != nil {
            TitrationErrorControls(errors: $errors, showsBalance: scenario == .standardization)
            comparison(endpoint)
        }
    }

    private func readingField(_ title: String, text: Binding<String>, identifier: String, submit: @escaping () -> Void) -> some View {
        TextField(title, text: text)
            .textFieldStyle(.roundedBorder)
            .focused($readingFocused)
            .submitLabel(.done)
            .onSubmit(submit)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
            .accessibilityIdentifier(identifier)
    }

    private func submitReading(_ endpoint: Double) {
        guard savedReading == nil, let last = parsedReading(reading) else { return }
        let first = flow.refilled ? parsedReading(firstReading) : nil
        do {
            try SimulationRun.finish(scenario: scenario, conditions: conditions, indicator: indicator,
                                     errors: errors, dropML: dropML, endpointML: endpoint,
                                     userReadingML: last, firstReadingML: first, content: content, projectID: project?.recordID, in: context)
            savedReading = (first ?? 0) + last
            readingFocused = false
        } catch { problem = "리허설 기록을 저장하지 못했습니다." }
    }

    private func comparison(_ endpoint: Double) -> some View {
        let data = try? SimulationComparison(scenario: scenario, conditions: conditions,
                                              molarMass: acid?.molarMass?.value ?? 0,
                                              errors: errors, endpointML: endpoint, dropML: dropML)
        return VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("오차 비교").dsFont(DS.TypeScale.h4)
            if let data {
                let concentration = scenario == .standardization ? "NaOH 농도" : "아세트산 농도"
                Grid(alignment: .leading, horizontalSpacing: DS.Space.s2, verticalSpacing: DS.Space.s1) {
                    GridRow { Text("항목"); Text("오차 없음"); Text("오차 적용") }.font(.caption.bold())
                    GridRow { Text("실제 배출"); Text("\(simNumber(endpoint)) mL"); Text("\(simNumber(data.volumes.deliveredML)) mL") }
                    GridRow { Text("기록 눈금"); Text("\(simNumber(endpoint)) mL"); Text("\(simNumber(data.volumes.indicatedML)) mL") }
                    GridRow { Text("시차 판독"); Text("\(simNumber(endpoint)) mL"); Text("\(simNumber(data.volumes.readML)) mL") }
                    GridRow { Text(concentration); Text("\(simNumber(data.idealMolarity, 4)) M"); Text("\(simNumber(data.apparentMolarity, 4)) M") }
                }
                .font(.caption)
                Text("농도 변화 \(simNumber(abs(data.molarityChange))) %\(data.molarityChange < 0 ? " 낮음" : data.molarityChange > 0 ? " 높음" : "")")
                if let mass = data.recordedMass, let range = data.balanceRange {
                    Text(verbatim: "\(simNumber(mass - 0.05))~\(simNumber(mass + 0.05)) g 범위에서 농도가 \(simNumber(range.lowerBound, 4))~\(simNumber(range.upperBound, 4)) M")
                }
            } else {
                Text("오차를 적용한 판독 부피가 0 mL 이하입니다. 시차 또는 종말점을 조절하세요.")
            }
        }
        .accessibilityIdentifier("sim-error-result")
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            ProgressView(value: Double(stage + 1), total: Double(steps.count))
                .accessibilityLabel("실험 진행")
            Text("\(stage + 1) / \(steps.count) · \(steps[stage])")
                .dsFont(DS.TypeScale.cardTitle)
            HStack {
                if content == nil { SourceBadge(source: .lecture, needsConfirmation: false) }
                Text(content?.package.procedureSource ?? scenario.procedureSource).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            if let safety = scenario.safety(at: stage) {
                Label(safety, image: "shield-alert").font(.caption)
            }
            if stage < dosingStage {
                Button("다음 단계", image: .arrowRight) { stage += 1 }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("sim-next")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TitrationPlot: View {
    let curve: TitrationCurve
    let volume: Double
    let band: ClosedRange<Double>
    let answer: Bool

    var body: some View {
        let end = min(curve.values.count - 1, Int(volume / TitrationCurve.intervalML))
        let samples = Array(stride(from: 0, through: end, by: 10))
        Chart {
            RectangleMark(yStart: .value("변색 시작", band.lowerBound), yEnd: .value("변색 끝", band.upperBound))
                .foregroundStyle(DS.Palette.accentFill)
                .accessibilityHidden(true)
            ForEach(samples, id: \.self) { index in
                LineMark(x: .value("NaOH (mL)", Double(index) * TitrationCurve.intervalML),
                         y: .value("pH", curve.values[index]))
                    .foregroundStyle(DS.Palette.accent700)
            }
            if volume > 0 {
                LineMark(x: .value("NaOH (mL)", volume), y: .value("pH", curve.pH(at: volume)))
                    .foregroundStyle(DS.Palette.accent700)
            }
            PointMark(x: .value("NaOH (mL)", volume), y: .value("pH", curve.pH(at: volume)))
                .foregroundStyle(DS.Palette.accent700)
            if answer {
                RuleMark(x: .value("당량점", curve.equivalenceML))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(DS.Palette.neutral600)
            }
        }
        .chartXScale(domain: 0...curve.maximumML)
        .chartYScale(domain: 0...14)
        .chartXAxisLabel("NaOH (mL)")
        .chartYAxisLabel("pH")
        .frame(height: DS.Layout.simChartHeight)
    }
}
