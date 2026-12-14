// LabBenchLogic.swift
// 공통 실험대의 순수 로직. 실험별 차이는 LabBenchDefinition 값과 클로저로만 표현합니다. UI에 의존하지 않습니다.

import ChemCore
import Foundation

// MARK: - 정의

struct LabBenchColor: Equatable {
    let r: Int, g: Int, b: Int

    init(_ r: Int, _ g: Int, _ b: Int) { (self.r, self.g, self.b) = (r, g, b) }

    func mixed(with other: LabBenchColor, _ t: Double) -> LabBenchColor {
        let t = min(max(t, 0), 1)
        func mix(_ a: Int, _ b: Int) -> Int { Int((Double(a) + (Double(b) - Double(a)) * t).rounded()) }
        return .init(mix(r, other.r), mix(g, other.g), mix(b, other.b))
    }
}

struct LabBenchItem: Identifiable, Equatable {
    enum Thumbnail: Equatable { case asset(String), symbol(String) }

    let id: String
    let name: String
    let kind: BenchItem.Kind
    let thumbnail: Thumbnail
    var source: SourceKind?
    var detail: String?
    /// 출처 배지에 "확인 필요"를 함께 표시합니다(카탈로그의 needsConfirmation 값).
    var needsConfirmation = false
    /// 자동 배치가 우선하는 상판 좌표(x, 앞뒤). 정의가 핵심 기구를 의미 있는 자리에 두게 합니다. 없으면 종류별 줄 규칙으로 놓습니다.
    var preferred: LabBenchPoint?

    /// 3D 실험대에서 불러올 모델 이름(App/Resources/Models의 usdz 파일명). 썸네일 이름이 기구장 카탈로그 id와 같을 때만 있고,
    /// 없으면 장면이 종류별 단순 도형으로 그립니다.
    var modelName: String? {
        guard case .asset(let name) = thumbnail else { return nil }
        return Self.modelNames.contains(name) ? name : nil
    }

    private static let modelNames = Set(EquipmentItem.catalog.flatMap { $0.items.map(\.id) })

    /// 선호 위치(상판 좌표 x, 앞뒤 z)를 준 사본.
    func at(_ x: Double, _ z: Double) -> LabBenchItem {
        var item = self
        item.preferred = LabBenchPoint(x: x, y: z)
        return item
    }
}

struct LabBenchStep: Identifiable {
    struct Quantity {
        let key: String, label: String, unit: String
        let range: ClosedRange<Double>
        let step: Double, defaultValue: Double
        /// 있으면 "크게" 조절 단위로 한 번 더 보여 줍니다(예: 1 mL와 한 방울 0.05 mL).
        var coarseStep: Double?
        /// true이면 아직 수행하지 않은 입력값을 반영한 용기 미리보기를 보여 줍니다. 관찰 기록·저장 상태에는 넣지 않습니다.
        var previews = false
        /// 있으면 값이 이 출처의 값과 같을 때 출처 배지를 보여 줍니다(구형 조건 조절의 기본값 표기).
        var source: SourcedValue?
        /// true이면 Stepper 누적 오차를 1e-6 단위로 정리합니다.
        var tidy = false
        /// 같은 단계에서 함께 정해져 inputs에 남는 값(예: 2주차 시선 높이). 조절 화면은 계기가 그립니다. 초안이 없으면 기본값을 씁니다.
        var companions: [Companion] = []
        /// 있으면 수량 입력 대신 초시계 판독입니다(9주차). 모델 시간(hiddenAfter) 전에는 정지(기록)할 수 없습니다.
        var stopwatch: Stopwatch?
        /// 있으면 계기(온도계·눈금실린더)가 지금 보여 주는 값입니다. 사용자가 그 값을 읽어 입력해야 기록되며(분해능의 절반 이내),
        /// 이후 계산은 사용자가 기록한 값을 씁니다. 계기 표시가 아직 정해지지 않았으면 nil이고 그때는 기록할 수 없습니다.
        var reading: ((LabBenchState) -> Double?)?
        /// reading 계기의 분해능(예: 온도계 0.1 ℃).
        var resolution = 0.1
    }

    /// 사용자가 혼합을 시작하고 표시가 사라지는 순간 직접 멈추는 초시계. 판독값만 inputs[key]에 저장하고 경과 시간은 저장하지 않습니다.
    struct Stopwatch {
        /// 표시가 사라지는 모의 시간(s). 모델의 반응시간입니다.
        let hiddenAfter: Double
        var speeds: [Double] = [1, 4, 8]
    }

    struct Companion {
        let key: String
        let range: ClosedRange<Double>
        let defaultValue: Double
    }

    struct Choice {
        let key: String, label: String
        let options: [String]
        /// false이면 사용자의 판정이 아니라 조건을 고르는 선택지입니다(기록 창의 판정 구획에 넣지 않음).
        var judgment = true
    }

    /// 한 번 조작할 때마다 정해진 양을 inputs[key]에 더해 가는 누적 적가. "기록"(= 그 단계 수행)을 눌러 완료합니다.
    struct Dose {
        let key: String, label: String, unit: String
        /// 한 번의 조작(한 방울)으로 더해지는 양.
        let amount: Double
        /// 있으면 "큰 단위" 조작의 양.
        var bigAmount: Double?
        /// 누적 최대값. 넘는 추가는 거부합니다.
        let maximum: Double
        /// 있으면 기록할 수 있는 조건을 확인해 아니면 사유를 돌려줍니다(예: 정해진 방울 수, 파란색이 될 때까지).
        var ready: ((LabBenchState) -> String?)?
        /// 있으면 꼭지 유량·재충전이 있는 뷰렛 적가입니다(구형 BuretteFlow와 같은 계산). 누적(inputs[key])은 재충전을 합친 총량입니다.
        var burette: Burette?

        /// 한 방울씩 더하는 방울 적가. count 범위의 방울 수에서만 기록할 수 있습니다(5주차 2~3방울처럼 범위일 수 있음).
        static func drops(key: String, label: String, count: ClosedRange<Int>) -> Dose {
            var dose = Dose(key: key, label: label, unit: "방울", amount: 1, maximum: Double(count.upperBound))
            dose.ready = { state in
                let n = Int(state.inputs[key] ?? 0)
                if count.contains(n) { return nil }
                let need = count.lowerBound == count.upperBound ? "\(count.lowerBound)방울" : "\(count.lowerBound)~\(count.upperBound)방울"
                return "\(label) \(need)을 넣어야 기록할 수 있습니다 (지금 \(n)방울)"
            }
            return dose
        }

        struct Burette {
            /// 뷰렛 용량(mL). 조건 설정 단계의 값에 따라 정해집니다.
            let capacity: (LabBenchState) -> Double
            /// 구형 규칙: 1회 한정, 용량에 닿은 뒤 첫 구간 최종 눈금을 읽어야 합니다.
            var refillable = true
        }
    }

    /// 조작 창에 끼워 넣는 주차·단계별 추가 계기. 화면은 View 계층이 그립니다.
    enum Instrument {
        case titrationPlot(indicator: String), equivalence, errors, fade
        /// 2주차: 구형 확대 렌즈와 액면·시선 조절(trial은 회차 id).
        case volumetricLens(trial: String)
        /// 2주차: 저울 표시(빈 비커 → 영점 → 판독).
        case volumetricBalance
        /// 2주차: 구형 조건 패널(수온·밀도·저울 분해능·관 안지름·기구 편차·시차와 출처).
        case volumetricConditions(tool: String)
        /// 3주차: 오차 3종(옮길 때 손실·거름종이 통과·건조 불충분)의 독립 조절.
        case precipitationErrors
        /// 3주차: 몰질량(구형 문구·출처)과 순도.
        case molarMasses
        /// 3주차: 오차 없음 | 오차 적용 비교(구형 Grid)와 100 % 초과 경고.
        case precipitationCompare
        /// 6주차: 1 : 1·4 : 1 프리셋.
        case bufferPresets
        /// 6주차: 구형 색 대응표(출처·확인 필요 표기)와 안전 문구.
        case bufferColors
        /// 6주차: 적가로 돌아가기(되돌리기).
        case bufferRewind
    }

    enum Control {
        case perform
        case quantity(Quantity)
        case choice(Choice)
        case dose(Dose)
    }

    let id: String
    let title: String
    var detail = ""
    /// 수행하려면 실험대에 놓여 있어야 하는 item id.
    var needs: [String] = []
    /// 이 단계에서 손이 가는 실험대 항목(item id). 있으면 needs에 없어도 놓여 있어야 수행할 수 있고, 조작은 그 항목의 조작 창에서 합니다.
    var target: String?
    /// 절차상 "선택" 단계. 건너뛸 수 있고 건너뛰면 "미실시"로 남습니다.
    var optional = false
    var control = Control.perform
    /// 조작 버튼에 쓰는 동작 이름(예: 칭량, 혼합). 없으면 LabBenchDefinition.actionName이 정합니다.
    var action: String?
    /// 판정 단계에서 규칙(ChemCore)으로 계산한 참고 방향. 사용자의 판정과 나란히만 보여 줍니다.
    var reference: String?
    var instruments: [Instrument] = []
    /// 수행에 성공했을 때 상태에 함께 남길 값(예: 2주차 저울 판독). 그 단계가 이미 정한 값만 계산해 넣습니다.
    var onPerform: ((inout LabBenchState) -> Void)?
}

struct LabBenchObservation: Identifiable, Equatable {
    let id: String
    let title: String
    let text: String
    /// true이면 값이 아니라 교육용 추정 모델로 만든 표시입니다(앱 기본값 배지).
    var estimated = false
    /// true이면 모의 관찰이 아니라 ChemCore로 계산한 참고값입니다(ƒ 계산 배지).
    var computed = false
}

struct LabBenchVessel: Identifiable, Equatable {
    /// burette: level은 지금까지 흘려보낸 비율(눈금 위 메니스커스 위치)입니다.
    enum Shape { case testTube, beaker, burette }

    let id: String
    var label: String
    var shape = Shape.testTube
    let color: LabBenchColor
    /// 색을 글자로도 전하기 위한 이름.
    let colorName: String
    var cloudy = false
    var precipitate = false
    var estimated = false
    /// 아직 수행하지 않은 입력값으로 그린 미리보기 용기.
    var preview = false
    /// 이 용액이 담긴 실험대 항목(item id). 3D 장면은 그 항목 위치에 그립니다. 없으면 글자 목록에만 나옵니다.
    var itemID: String?
    /// 액면 비율(0~1). 없으면 장면이 기본값을 씁니다.
    var level: Double?
    /// false이면 3D 장면에 용액을 그리지 않고 글자 목록(용기 상태 줄)에만 나옵니다(예: 저울 표시, 피펫 액면).
    var drawsLiquid = true
    /// 혼합 후 탁도(0~1). 있으면 장면이 용액의 불투명도에, 글자가 "탁도 N %"에 씁니다.
    var turbidity: Double?
    /// 용기 아래 표시(×)가 보이는 정도(1 = 뚜렷, 0 = 가려짐). 있으면 장면이 용기 밑에 표시를 그립니다.
    var mark: Double?

    var turbidityText: String {
        if let turbidity {
            return "탁도 \(LabBenchDefinition.fixed(turbidity * 100, 0)) %" + (precipitate ? " · 침전" : "")
        }
        return switch (cloudy, precipitate) {
        case (true, true): "탁함 · 침전"
        case (true, false): "탁함"
        case (false, true): "침전"
        case (false, false): "맑음 · 침전 없음"
        }
    }
}

struct LabBenchDefinition {
    let week: Int
    let title: String
    let scenarioRaw: String
    let basis: SourceKind
    let basisDetail: String
    /// 양·농도·모의 결과가 교육용 추정값인 실험.
    let estimated: Bool
    let items: [LabBenchItem]
    let steps: [LabBenchStep]
    let observe: (LabBenchState) -> [LabBenchObservation]
    let vessels: (LabBenchState) -> [LabBenchVessel]
    /// 완료 기록(SimulationRun)의 대표값(endpointML, userReadingML). 기록 화면이 정한 의미를 따르며 기본은 0입니다.
    var record: (LabBenchState) -> (endpointML: Double, userReadingML: Double) = { _ in (0, 0) }

    /// 유형 미지정 빈 프로젝트의 자유 실험대. 절차·시약이 없고 보관함에 전체 기구만 있으며 완료 기록(SimulationRun)을 만들지 않습니다.
    /// week 0은 실험 주차(2~13)와 겹치지 않는 저장 세션 표지이며, 분석 템플릿이 없어 분석 목록에 나오지 않습니다.
    static let freeWeek = 0
    static let free = LabBenchDefinition(
        week: freeWeek, title: "자유 실험대", scenarioRaw: "free-bench",
        basis: .appDefault, basisDetail: "절차 없이 기구만 놓아 보는 실험대", estimated: false,
        items: EquipmentItem.catalog.flatMap(\.items).map { LabBenchItem(id: $0.id, name: $0.name, kind: .equipment, thumbnail: .asset($0.id)) },
        steps: [], observe: { _ in [] }, vessels: { _ in [] })

    var hasProcedure: Bool { !steps.isEmpty }

    /// 실험 상세의 시약 목록용. 출처가 .handout·.lecture이고 확인 필요 표시가 없는 시약은 "확인된", 나머지(앱 기본값·가정·확인 필요 등)는 "추정·미확정"입니다.
    var reagentGroups: (confirmed: [LabBenchItem], estimated: [LabBenchItem]) {
        let reagents = items.filter { $0.kind == .reagent }
        func confirmed(_ item: LabBenchItem) -> Bool { [.handout, .lecture].contains(item.source) && !item.needsConfirmation }
        return (reagents.filter(confirmed), reagents.filter { !confirmed($0) })
    }

    /// 주차 → 정의. 새 실험은 여기에만 등록합니다.
    static func definition(week: Int) -> LabBenchDefinition? {
        [LabBenchDefinition.volumetric, .stoichiometry, .indicatorTitration, .buffer, .redox,
         .equilibrium, .kinetics, .calorimetry, .recrystallization, .metalReactivity, .gasLaw]
            .first { $0.week == week }
    }
}

// MARK: - 상태

struct LabBenchState: Codable, Equatable {
    var placed: Set<String> = []
    /// 사용자가 직접 수행한 단계, 수행 순서.
    var done: [String] = []
    var inputs: [String: Double] = [:]
    var choices: [String: String] = [:]
    var recorded = false
    /// 완료 시도마다 새로 만드는 식별자. 같은 값이 SimulationRun.conditionsData에도 들어가, 저장본과 기록의 일치를 확인합니다.
    /// 이 필드가 없던 이전 저장본은 nil입니다.
    var attemptID: String?
    /// 놓인 항목의 실험대 평면 좌표. 이 필드가 없던 이전 저장본은 nil이며, 열 때 자동 배치 위치를 받습니다(opened).
    var positions: [String: LabBenchPoint]?
    /// 재충전한 뷰렛 적가(dose 키) → 첫 구간 최종 눈금(사용자가 읽은 값). 있으면 재충전한 것입니다. 이 필드가 없던 이전 저장본은 비어 있습니다.
    var refills: [String: Double] = [:]

    init(placed: Set<String> = [], positions: [String: LabBenchPoint]? = nil) {
        self.placed = placed
        self.positions = positions
    }

    private enum CodingKeys: String, CodingKey { case placed, done, inputs, choices, recorded, attemptID, positions, refills }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        placed = Set(try values.decodeIfPresent([String].self, forKey: .placed) ?? [])
        done = try values.decodeIfPresent([String].self, forKey: .done) ?? []
        inputs = try values.decodeIfPresent([String: Double].self, forKey: .inputs) ?? [:]
        choices = try values.decodeIfPresent([String: String].self, forKey: .choices) ?? [:]
        recorded = try values.decodeIfPresent(Bool.self, forKey: .recorded) ?? false
        attemptID = try values.decodeIfPresent(String.self, forKey: .attemptID)
        positions = try values.decodeIfPresent([String: LabBenchPoint].self, forKey: .positions)
        refills = try values.decodeIfPresent([String: Double].self, forKey: .refills) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(placed.sorted(), forKey: .placed)
        try values.encode(done, forKey: .done)
        try values.encode(inputs, forKey: .inputs)
        try values.encode(choices, forKey: .choices)
        try values.encode(recorded, forKey: .recorded)
        try values.encodeIfPresent(attemptID, forKey: .attemptID)
        try values.encodeIfPresent(positions, forKey: .positions)
        try values.encodeIfPresent(refills.isEmpty ? nil : refills, forKey: .refills)
    }

    /// 기본 제공 실험의 첫 실행은 모든 항목이 놓인 실험대, 사용자 프로젝트의 첫 실행은 빈 실험대, 저장본이 있으면 그대로.
    static func start(_ definition: LabBenchDefinition, isProject: Bool, stored: LabBenchState?) -> LabBenchState {
        stored ?? (isProject ? LabBenchState(positions: [:])
                   : LabBenchState(placed: Set(definition.items.map(\.id)), positions: LabBenchLayout.autoPositions(definition.items)))
    }

    /// 절차·입력·완료 기록만 비우고 실험대의 배치(놓임·위치)는 유지합니다.
    func restarted() -> LabBenchState { LabBenchState(placed: placed, positions: positions) }
}

// MARK: - 규칙

enum LabBenchInput: Equatable {
    case none, quantity(Double), choice(String)
}

nonisolated enum LabBenchBlock: Equatable {
    case missingItems([String])
    case earlierStep(String)

    var message: String {
        switch self {
        case .missingItems(let names): "실험대에 놓이지 않음: \(names.joined(separator: ", "))"
        case .earlierStep(let title): "먼저 할 단계: \(title)"
        }
    }
}

nonisolated enum LabBenchError: Error, Equatable {
    case unknownStep, alreadyDone, alreadyRecorded, invalidInput, noDose
    case notReady(String)
    case refill(String)
    case overLimit(maximum: Double, unit: String)
    case blocked([LabBenchBlock])

    var message: String {
        switch self {
        case .unknownStep: "알 수 없는 단계입니다"
        case .alreadyDone: "이미 수행한 단계입니다"
        case .alreadyRecorded: "리허설 완료를 기록했습니다. 절차를 다시 시작하면 고칠 수 있습니다"
        case .invalidInput: "입력값을 확인하세요"
        case .noDose: "먼저 적가한 뒤 기록하세요"
        case .notReady(let message): message
        case .refill(let message): message
        case .overLimit(let maximum, let unit): "최대 \(maximum.formatted()) \(unit)를 넘을 수 없습니다"
        case .blocked(let reasons): reasons.map { $0.message }.joined(separator: " · ")
        }
    }
}

enum LabBenchStepStatus: Equatable { case done, skipped, pending }

extension LabBenchDefinition {
    func item(_ id: String) -> LabBenchItem? { items.first { $0.id == id } }

    private var requiredSteps: [LabBenchStep] { steps.filter { !$0.optional } }

    func isComplete(_ state: LabBenchState) -> Bool {
        requiredSteps.allSatisfy { state.done.contains($0.id) }
    }

    /// 첫 미완료 필수 단계. 모두 끝났으면 nil.
    func current(_ state: LabBenchState) -> LabBenchStep? {
        requiredSteps.first { !state.done.contains($0.id) }
    }

    /// 화면의 "단계 n/N". 모두 끝나면 N/N.
    func progress(_ state: LabBenchState) -> (current: Int, total: Int) {
        let index = current(state).flatMap { step in steps.firstIndex { $0.id == step.id } }
        return ((index ?? steps.count - 1) + 1, steps.count)
    }

    func status(of step: LabBenchStep, in state: LabBenchState) -> LabBenchStepStatus {
        if state.done.contains(step.id) { return .done }
        guard step.optional, let index = steps.firstIndex(where: { $0.id == step.id }) else { return .pending }
        return steps[(index + 1)...].contains { state.done.contains($0.id) } ? .skipped : .pending
    }

    /// 수행할 수 없는 이유. 비어 있으면 수행할 수 있습니다.
    func blocks(_ step: LabBenchStep, in state: LabBenchState) -> [LabBenchBlock] {
        var reasons: [LabBenchBlock] = []
        if let earlier = steps.prefix(while: { $0.id != step.id })
            .first(where: { !$0.optional && !state.done.contains($0.id) }) {
            reasons.append(.earlierStep(earlier.title))
        }
        var required = step.needs
        if let target = step.target, !required.contains(target) { required.append(target) }
        let missing = required.filter { !state.placed.contains($0) }.map { item($0)?.name ?? $0 }
        if !missing.isEmpty { reasons.append(.missingItems(missing)) }
        return reasons
    }

    /// 사용자가 그 단계를 직접 수행한 경우에만 완료로 기록합니다. 다른 단계는 건드리지 않습니다.
    func perform(_ id: String, input: LabBenchInput = .none, companions: [String: Double] = [:],
                 in state: LabBenchState) -> Result<LabBenchState, LabBenchError> {
        guard let step = steps.first(where: { $0.id == id }) else { return .failure(.unknownStep) }
        guard !state.recorded else { return .failure(.alreadyRecorded) }
        guard !state.done.contains(id) else { return .failure(.alreadyDone) }
        let reasons = blocks(step, in: state)
        guard reasons.isEmpty else { return .failure(.blocked(reasons)) }
        var next = state
        switch (step.control, input) {
        case (.perform, .none): break
        case (.quantity(let quantity), .quantity(let value)):
            guard value.isFinite, quantity.range.contains(value) else { return .failure(.invalidInput) }
            if let stopwatch = quantity.stopwatch, value < stopwatch.hiddenAfter { return .failure(.notReady("아직 표시가 보입니다")) }
            if let reading = quantity.reading {
                guard let shown = reading(state) else { return .failure(.notReady("계기 표시를 아직 읽을 수 없습니다")) }
                if abs(value - shown) > quantity.resolution / 2 + 1e-9 { return .failure(.notReady("계기가 보여 주는 값과 다릅니다. 표시를 다시 읽으세요")) }
            }
            next.inputs[quantity.key] = value
            for companion in quantity.companions {
                let extra = companions[companion.key] ?? companion.defaultValue
                guard extra.isFinite, companion.range.contains(extra) else { return .failure(.invalidInput) }
                next.inputs[companion.key] = extra
            }
        case (.choice(let choice), .choice(let option)):
            guard choice.options.contains(option) else { return .failure(.invalidInput) }
            next.choices[choice.key] = option
        case (.dose(let dose), .none):
            guard (state.inputs[dose.key] ?? 0) > 0 else { return .failure(.noDose) }
            if let reason = dose.ready?(state) { return .failure(.notReady(reason)) }
            // 구형 종말점 판정: 지금 구간에 적가한 양이 있어야 합니다(재충전 직후 0 mL에서는 판정하지 않음).
            if let burette = LabBenchBurette(step, in: state), burette.segment(state) <= 0 { return .failure(.noDose) }
        default: return .failure(.invalidInput)
        }
        next.done.append(id)
        step.onPerform?(&next)
        return .success(next)
    }

    /// 그 단계와 그 뒤에 수행한 단계를 되돌립니다(입력값은 그대로). 완료를 기록한 뒤에는 되돌릴 수 없습니다(6주차 "적가로 돌아가기").
    func rewind(to id: String, in state: LabBenchState) -> Result<LabBenchState, LabBenchError> {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return .failure(.unknownStep) }
        guard !state.recorded else { return .failure(.alreadyRecorded) }
        let later = Set(steps[index...].map(\.id))
        var next = state
        next.done.removeAll { later.contains($0) }
        return .success(next)
    }

    private func doseStep(_ id: String) -> Result<(step: LabBenchStep, dose: LabBenchStep.Dose), LabBenchError> {
        guard let step = steps.first(where: { $0.id == id }), case .dose(let dose) = step.control else { return .failure(.invalidInput) }
        return .success((step, dose))
    }

    /// 누적 적가 한 번: 정해진 양(한 방울 또는 큰 단위)을 더합니다. 최대값을 넘으면 거부하고 상태는 그대로입니다.
    func addDose(_ id: String, big: Bool = false, amount override: Double? = nil, in state: LabBenchState) -> Result<LabBenchState, LabBenchError> {
        switch doseStep(id) {
        case .failure(let error): return .failure(error)
        case .success(let (step, dose)):
            guard !state.recorded else { return .failure(.alreadyRecorded) }
            guard !state.done.contains(id) else { return .failure(.alreadyDone) }
            let reasons = blocks(step, in: state)
            guard reasons.isEmpty else { return .failure(.blocked(reasons)) }
            guard let amount = big ? dose.bigAmount : (override ?? dose.amount) else { return .failure(.invalidInput) }
            if let burette = LabBenchBurette(step, in: state) { return burette.addDrop(amount, unit: dose.unit, in: state) }
            // 부동소수 누적 오차를 정리합니다(1e-6 단위).
            let total = (((state.inputs[dose.key] ?? 0) + amount) * 1e6).rounded() / 1e6
            guard total <= dose.maximum else { return .failure(.overLimit(maximum: dose.maximum, unit: dose.unit)) }
            var next = state
            next.inputs[dose.key] = total
            return .success(next)
        }
    }

    /// 완료 전에는 누적값을 0으로 되돌릴 수 있습니다.
    func clearDose(_ id: String, in state: LabBenchState) -> Result<LabBenchState, LabBenchError> {
        switch doseStep(id) {
        case .failure(let error): return .failure(error)
        case .success(let (_, dose)):
            guard !state.recorded else { return .failure(.alreadyRecorded) }
            guard !state.done.contains(id) else { return .failure(.alreadyDone) }
            var next = state
            next.inputs[dose.key] = nil
            next.refills[dose.key] = nil
            return .success(next)
        }
    }
}

// MARK: - 실험대 배치

extension LabBenchState {
    /// 위치 필드가 없는 이전 저장본은 놓인 항목에 자동 배치 위치를 받아 열립니다(디스크는 다음 성공 저장 때 바뀝니다).
    func opened(_ definition: LabBenchDefinition) -> LabBenchState {
        guard positions == nil else { return self }
        var next = self
        next.positions = LabBenchLayout.autoPositions(definition.items).filter { placed.contains($0.key) }
        return next
    }

    /// 놓인 항목의 위치. 저장된 위치가 없으면 자동 배치 위치입니다.
    func position(of id: String, in definition: LabBenchDefinition) -> LabBenchPoint? {
        guard placed.contains(id) else { return nil }
        return positions?[id] ?? LabBenchLayout.autoPositions(definition.items)[id]
    }

    /// 보관함에서 실험대로 놓습니다. 좌표를 주지 않으면 겹치지 않는 빈 자리를 고릅니다.
    func placing(_ id: String, at point: LabBenchPoint? = nil, in definition: LabBenchDefinition) -> LabBenchState {
        guard definition.item(id) != nil else { return self }
        var next = self.opened(definition)
        let others = next.placed.subtracting([id]).compactMap { next.position(of: $0, in: definition) }
        next.placed.insert(id)
        next.positions?[id] = point.map(LabBenchLayout.clamped)
            ?? LabBenchLayout.freeSpot(for: id, in: definition.items, avoiding: others)
        return next
    }

    func removing(_ id: String) -> LabBenchState {
        var next = self
        next.placed.remove(id)
        next.positions?[id] = nil
        return next
    }

    /// 놓인 항목만 옮길 수 있고, 상판 범위로 맞춥니다.
    func moving(_ id: String, to point: LabBenchPoint, in definition: LabBenchDefinition) -> LabBenchState {
        guard placed.contains(id) else { return self }
        var next = self.opened(definition)
        next.positions?[id] = LabBenchLayout.clamped(point)
        return next
    }

    /// 아직 놓이지 않은 항목을 모두 빈 자리에 놓습니다. 이미 놓인 항목의 위치는 그대로 둡니다.
    func placingAll(in definition: LabBenchDefinition) -> LabBenchState {
        definition.items.filter { !placed.contains($0.id) }.reduce(self) { $0.placing($1.id, in: definition) }
    }
}
