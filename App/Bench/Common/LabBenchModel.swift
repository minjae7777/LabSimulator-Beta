// LabBenchModel.swift
// 공통 실험대의 화면 상태: 정의·저장 상태·창 배치·입력 초안. 상태는 저장에 성공한 뒤에만 바뀝니다.

import ChemCore
import Foundation
import Observation
import SwiftData

enum LabBenchWindow: String, CaseIterable, Identifiable {
    case cabinet, steps, operate, record

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cabinet: "보관함"
        case .steps: "절차"
        case .operate: "조작"
        case .record: "관찰 기록 (모의)"
        }
    }

    var identifier: String { self == .operate ? "lab-bench-operate-window" : "lab-bench-window-\(rawValue)" }

    /// 폭·접힘 우선순위는 4주차 창 배치 로직(BenchWindowLayout)의 값을 그대로 씁니다.
    var layoutID: BenchWindowID {
        switch self {
        case .cabinet: .cabinet
        case .steps: .steps
        case .operate: .props
        case .record: .table
        }
    }
}

@Observable @MainActor
final class LabBenchModel {
    let definition: LabBenchDefinition
    private let records: LabBenchRecords
    private let projectID: UUID?
    private let title: String
    private(set) var state: LabBenchState
    private(set) var savedAt: Date?
    private(set) var saveFailed = false
    private(set) var toast: (id: Int, text: String)?
    private(set) var windows: [LabBenchWindow: BenchWindowState] = [:]
    /// 저장본을 읽지 못했으면 덮어쓰지 않도록 저장을 막습니다.
    private var canSave = true
    private var topZ = 0
    var focusedStepID: String?
    /// 실험대에서 고른 항목. 조작 창이 이 항목을 보여 줍니다.
    private(set) var selection: String?
    /// 끌고 있는 동안의 임시 위치. 저장하지 않고 놓을 때 한 번 저장합니다.
    private(set) var liveDrag: [String: LabBenchPoint] = [:]
    private(set) var dragging: String?
    /// 공통 실험대의 기본 시점: 항목이 화면을 채우도록 4주차 기본 시점보다 가깝게 봅니다(화면용 값).
    static let frontCamera = BenchCamera(theta: 0, phi: 1.14, radius: 2.0, target: [0, 0.27, -0.02])
    var camera = LabBenchModel.frontCamera
    /// 마지막으로 누른 시점 버튼. 모두 놓기 직후 같은 시점으로 다시 맞춥니다(사용자가 직접 돌린 뒤에는 건드리지 않습니다).
    private var lookPreset = BenchCamera.Preset.front
    /// 값이 바뀌면 장면이 카메라를 애니메이션합니다.
    private(set) var cameraMoves = 0
    var sceneFailed = false
    var draftQuantity: [String: Double] = [:]
    var draftChoice: [String: String] = [:]
    /// 정답 보기(당량점 표시). 구형처럼 기본은 숨기며 저장하지 않습니다.
    var showAnswer = false
    /// 유량이 0이 아닌 동안의 뷰렛 흐름(BuretteFlow). 멈출 때·한 방울·기록 때만 상태에 저장합니다.
    private(set) var running: (step: LabBenchStep, flow: BuretteFlow)?
    /// 마지막으로 방울을 더한 시각(탈색 표시용, 저장하지 않음).
    private(set) var lastDropAt: Date?
    /// 3주차 혼합을 수행한 시각. 탁도가 올라가는 동안에만 값이 있고 저장하지 않습니다(다시 열면 완료 상태 100 %).
    private(set) var mixedAt: Date?
    /// 탁도가 100 %에 닿고 나서 시계를 멈추는 여유(precipitationTurbidity가 양자화 후 1에 닿는 약 12.4 s 뒤).
    static let turbiditySeconds = 15.0
    /// 9주차 초시계: 혼합을 시작한 시각과 화면 배속(화면용 값). 경과 시간은 저장하지 않고 정지 때 판독값만 inputs에 저장합니다.
    private(set) var timer: (step: LabBenchStep, start: Date, speed: Double)?
    /// 고른 배속(×1·×4·×8). 모의 시간 = 실제 경과 × 배속이며 저장하는 판독값은 모의 시간입니다.
    var timerSpeed = 1.0
    /// 동작 줄이기: 탁도를 단계적으로만 바꿉니다(시간 글자는 계속 갱신).
    var stepwiseMotion = false

    init(definition: LabBenchDefinition, container: ModelContainer, projectID: UUID?, title: String) {
        self.definition = definition
        self.projectID = projectID
        self.title = title
        records = LabBenchRecords(container: container)
        var stored: LabBenchState?
        var failed = false
        var migrated = false
        do {
            if let loaded = try records.load(week: definition.week, projectID: projectID?.uuidString) {
                stored = try JSONDecoder().decode(LabBenchState.self, from: loaded.data)
                savedAt = loaded.savedAt
            }
        } catch {
            failed = true
        }
        // 이전 버전이 남긴 불일치(완료 표시만 있고 기록이 없음)는 읽기만 해서 완료 가능 상태로 봅니다. 디스크는 다음 성공 저장 때 바로잡힙니다.
        if var open = stored, open.recorded, !Self.hasRun(for: open, definition: definition, projectID: projectID, container: container) {
            open.recorded = false
            stored = open
        }
        // 절차가 개편되어 현재 정의에 없는 단계 id가 완료 목록에 있으면 그 값이 어느 새 단계에 해당하는지 알 수 없으므로 절차를 다시 시작합니다(배치는 유지).
        if let open = stored, open.done.contains(where: { id in !definition.steps.contains { $0.id == id } }) {
            stored = open.restarted()
            migrated = true
        }
        state = LabBenchState.start(definition, isProject: projectID != nil, stored: stored).opened(definition)
        camera = LabBenchCameraFit.camera(.front, points: placedPoints)
        if migrated { show("실험 절차가 개편되어 절차를 처음부터 다시 시작했습니다. 실험대 배치는 그대로입니다") }
        if failed {
            canSave = false
            saveFailed = true
            show("저장된 기록을 열지 못했습니다. 이번 조작은 저장되지 않습니다")
        }
        // 모두 놓인 채로 시작하면 보관함이 용기를 가리지 않도록 절차 창만 엽니다.
        let allPlaced = definition.items.allSatisfy { state.placed.contains($0.id) }
        let stepsX = -(BenchWindowID.steps.width + 16)
        for (window, x) in allPlaced ? [(LabBenchWindow.steps, stepsX)] : [(.steps, stepsX), (.cabinet, 16)] {
            topZ += 1
            windows[window] = .init(open: true, userExpanded: true, origin: CGPoint(x: x, y: 16), z: topZ)
        }
    }

    /// 이 저장본의 완료 기록(SimulationRun)이 있는지. 식별자가 있으면 같은 식별자의 run, 없으면 같은 주차·시나리오·프로젝트의 run이 하나라도 있는지 봅니다.
    /// 읽지 못하면 있는 것으로 보고 저장본을 그대로 둡니다.
    private static func hasRun(for stored: LabBenchState, definition: LabBenchDefinition, projectID: UUID?,
                               container: ModelContainer) -> Bool {
        let week = definition.week, scenario = definition.scenarioRaw, project = projectID?.uuidString
        let request = FetchDescriptor<SimulationRun>(predicate: #Predicate {
            $0.week == week && $0.scenarioRaw == scenario && $0.projectID == project
        })
        guard let runs = try? ModelContext(container).fetch(request) else { return true }
        guard let attempt = stored.attemptID else { return !runs.isEmpty }
        return runs.contains { (try? JSONDecoder().decode(LabBenchState.self, from: $0.conditionsData))?.attemptID == attempt }
    }

    // MARK: 파생 값

    var progress: (current: Int, total: Int) { definition.progress(state) }
    var complete: Bool { definition.isComplete(state) }
    var currentStep: LabBenchStep? { definition.current(state) }
    var focusedStep: LabBenchStep? {
        focusedStepID.flatMap { id in definition.steps.first { $0.id == id } } ?? currentStep
    }
    var placedItems: [LabBenchItem] { definition.items.filter { state.placed.contains($0.id) } }
    private var placedPoints: [LabBenchPoint] { placedItems.compactMap { point(of: $0.id) } }

    /// 이 항목을 쓰는 단계가 이미 수행되었는지. 치우면 진행한 절차와 어긋납니다.
    func hasProgress(on id: String) -> Bool {
        definition.steps.contains { state.done.contains($0.id) && ($0.target == id || $0.needs.contains(id)) }
    }

    /// 끄는 중이면 임시 위치, 아니면 저장된 위치.
    func point(of id: String) -> LabBenchPoint? { liveDrag[id] ?? state.position(of: id, in: definition) }

    /// 현재 단계가 손대는 실험대 항목. 장면이 형태로 구분해 표시합니다.
    var targetItemID: String? { currentStep?.target }

    /// 보고 있는 단계의 target이 선택한 항목이면 그 단계(조작 창이 컨트롤을 보여 줍니다).
    var operateStep: LabBenchStep? {
        guard let selection, let step = focusedStep, step.target == selection else { return nil }
        return step
    }

    /// 선택한 단계가 미리보기 수량 단계이면, 지금 draft 값으로 수행했을 때의 상태. 저장·기록에는 쓰지 않고 용기 표시에만 씁니다.
    var previewState: LabBenchState? {
        guard let step = focusedStep, case .quantity(let quantity) = step.control, quantity.previews,
              !state.done.contains(step.id),
              case .success(let next) = definition.perform(step.id, input: .quantity(draftQuantity[quantity.key] ?? quantity.defaultValue),
                                                           companions: draftCompanions(quantity), in: state)
        else { return nil }
        return next
    }

    /// 수량 단계와 함께 정해지는 값(2주차 시선)의 초안.
    func draftCompanions(_ quantity: LabBenchStep.Quantity) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: quantity.companions.map { ($0.key, draftQuantity[$0.key] ?? $0.defaultValue) })
    }

    var displayVessels: [LabBenchVessel] { vessels(at: .now) }

    /// 유량이 흐르는 동안에는 그 시각의 누적을 반영한 용기.
    func vessels(at date: Date) -> [LabBenchVessel] {
        guard let previewState else { return definition.vessels(liveState(at: date)) }
        return definition.vessels(previewState).map { var vessel = $0; vessel.preview = true; return vessel }
    }

    // MARK: 뷰렛 유량

    var flowRunning: Bool { running != nil }
    var flowRate: Double { running?.flow.rate ?? 0 }

    /// 설정(simulation.dropML, 0.01…0.20 mL)의 한 방울 부피. AppStorage와 같은 키·기본값입니다.
    var dropML: Double { min(max(UserDefaults.standard.object(forKey: "simulation.dropML") as? Double ?? 0.05, 0.01), 0.20) }
    /// 설정(simulation.maximumFlow, 0.5…8 mL/s)의 최대 유량.
    var maximumFlow: Double { state.inputs[LabBenchTitrationErrors.flowKey] ?? settingsMaximumFlow }
    private var settingsMaximumFlow: Double { min(max(UserDefaults.standard.object(forKey: "simulation.maximumFlow") as? Double ?? 4.0, 0.5), 8) }

    /// 시계가 필요한 동안(꼭지가 열려 있거나 탁도가 올라가는 중)만 화면의 TimelineView가 돕니다.
    var animating: Bool { flowRunning || mixedAt != nil || timer != nil }

    /// 흐르는 중이면 그 시각의 누적을, 혼합 직후면 그 시각의 탁도를 inputs에 넣은 화면용 상태. 저장하지 않습니다.
    func liveState(at date: Date) -> LabBenchState {
        var live = state
        if let mixedAt, state.done.contains("mix") {
            // 구형 갱신 단위(30단계)로 양자화한 탁도(PrecipitationSimulator의 TimelineView와 같은 값).
            live.inputs[StoichiometryBench.turbidityKey] = (precipitationTurbidity(elapsed: date.timeIntervalSince(mixedAt)) * 30).rounded() / 30
        }
        if let timer, let hidden = Self.stopwatch(timer.step)?.hiddenAfter {
            live.inputs[KineticsModel.turbidityKey] = KineticsModel.turbidity(
                elapsed: simulatedElapsed(at: date) ?? 0, hiddenAfter: hidden, stepwise: stepwiseMotion)
        }
        guard let running, let burette = LabBenchBurette(running.step, in: state) else { return live }
        live.inputs[burette.key] = running.flow.totalVolume(at: date, capacity: burette.capacity)
        return live
    }

    /// 그 단계의 누적(총량)과 지금 구간 눈금. 흐르는 중이면 그 시각의 값입니다.
    func readout(_ step: LabBenchStep, at date: Date) -> (total: Double, segment: Double, capacity: Double, refilled: Bool)? {
        let live = liveState(at: date)
        guard let burette = LabBenchBurette(step, in: live) else { return nil }
        return (burette.total(live), burette.segment(live), burette.capacity, burette.refilled(state))
    }

    private func canDose(_ step: LabBenchStep) -> Bool {
        let reasons = definition.blocks(step, in: state)
        if state.recorded { show(LabBenchError.alreadyRecorded.message); return false }
        if state.done.contains(step.id) { show(LabBenchError.alreadyDone.message); return false }
        if !reasons.isEmpty { show(reasons.map(\.message).joined(separator: " · ")); return false }
        return true
    }

    /// 첫 뷰렛 조작 때 설정의 한 방울 부피를 상태에 남겨, 오차 비교가 같은 값으로 계산되게 합니다.
    private func withDrop(_ base: LabBenchState) -> LabBenchState {
        var next = base
        if next.inputs[LabBenchTitrationErrors.dropKey] == nil { next.inputs[LabBenchTitrationErrors.dropKey] = dropML }
        if next.inputs[LabBenchTitrationErrors.flowKey] == nil { next.inputs[LabBenchTitrationErrors.flowKey] = settingsMaximumFlow }
        return next
    }

    /// 꼭지 유량(mL/s). 0이면 닫고 저장합니다. 용량에 닿으면 자동으로 멈춥니다(tick).
    func setRate(_ step: LabBenchStep, _ rate: Double, at time: Date = .now) {
        guard let burette = LabBenchBurette(step, in: state) else { return }
        guard rate > 0 else { settle(at: time); return }
        guard canDose(step) else { return }
        var flow = running?.step.id == step.id ? running!.flow : burette.flow(state, at: time)
        guard flow.volume(at: time, limit: burette.capacity) < burette.capacity else {
            show(burette.refillable && !burette.refilled(state) ? "뷰렛이 비었습니다. 첫 구간 눈금을 읽고 다시 채우세요" : "뷰렛이 비었습니다")
            return
        }
        flow.setRate(min(rate, maximumFlow), at: time, limit: burette.capacity)
        running = (step, flow)
    }

    // MARK: 9주차 초시계

    private static func stopwatch(_ step: LabBenchStep) -> LabBenchStep.Stopwatch? {
        if case .quantity(let quantity) = step.control { return quantity.stopwatch }
        return nil
    }

    var timerRunning: Bool { timer != nil }

    /// 지금까지의 모의 경과 시간(s). 실제 경과 × 배속입니다.
    func simulatedElapsed(at date: Date) -> Double? {
        timer.map { max(date.timeIntervalSince($0.start), 0) * $0.speed }
    }

    /// 혼합을 시작하고 초시계를 켭니다. 배속은 시작할 때 정해 도는 동안 바꾸지 않습니다.
    func startTimer(_ step: LabBenchStep, at time: Date = .now) {
        guard Self.stopwatch(step) != nil, canDose(step) else { return }
        settle()
        timer = (step, time, timerSpeed)
    }

    /// "표시가 사라짐 · 정지": 모의 경과 시간을 0.1 s 올림해 판독값으로 수행합니다. 표시가 사라지기 전이면 거부되고 시계는 계속 돕니다.
    func stopTimer(_ step: LabBenchStep, at time: Date = .now) {
        guard let timer, timer.step.id == step.id, case .quantity(let quantity) = step.control,
              let elapsed = simulatedElapsed(at: time) else { return }
        draftQuantity[quantity.key] = (elapsed * 10).rounded(.up) / 10
        perform(step)
        if state.done.contains(step.id) { self.timer = nil }
    }

    /// 흐름을 멈추고 누적을 저장합니다(매 틱 저장하지 않습니다).
    func settle(at time: Date = .now) {
        guard let running else { return }
        self.running = nil
        guard let burette = LabBenchBurette(running.step, in: state) else { return }
        var flow = running.flow
        let before = flow.volume(at: time, limit: burette.capacity)
        flow.setRate(0, at: time, limit: burette.capacity)
        if before > burette.segment(state) { lastDropAt = time }
        commit(burette.settled(flow, at: time, in: withDrop(state)))
    }

    /// 화면의 시계 틱: 용량에 닿았으면 멈추고 저장합니다.
    func tick(at date: Date) {
        if let mixedAt, date.timeIntervalSince(mixedAt) > Self.turbiditySeconds { self.mixedAt = nil }
        guard let running, let burette = LabBenchBurette(running.step, in: state),
              running.flow.volume(at: date, limit: burette.capacity) >= burette.capacity else { return }
        settle(at: date)
    }

    /// 화면을 떠나거나 앱이 비활성화될 때.
    func pauseFlow() {
        settle()
        timer = nil
    }

    func stir(_ step: LabBenchStep) {
        settle()
        show("저어서 색을 섞었습니다")
    }

    /// 구형 규칙대로 첫 구간 최종 눈금을 읽어 입력한 뒤 다시 채웁니다.
    func refill(_ step: LabBenchStep, firstReading: Double?) {
        settle()
        guard let burette = LabBenchBurette(step, in: state), canDose(step) else { return }
        switch burette.refill(firstReading: firstReading, in: withDrop(state)) {
        case .success(let next): if commit(next) { show("뷰렛을 다시 채웠습니다. 두 번째 구간을 적가하세요") }
        case .failure(let error): show(error.message)
        }
    }

    /// 오차 원인(구형 TitrationErrorControls의 값)을 바꿉니다. 완료 기록 전까지 고칠 수 있습니다.
    func setErrors(_ errors: TitrationErrors) {
        guard !state.recorded else { return }
        commit(LabBenchTitrationErrors.setting(errors, in: withDrop(state)))
    }

    // MARK: 저장

    /// 저장에 성공하면 화면 상태를 바꾸고, 실패하면 직전 확정값을 그대로 둡니다.
    @discardableResult
    private func commit(_ next: LabBenchState) -> Bool {
        guard canSave, let data = try? JSONEncoder().encode(next),
              let time = try? records.save(data, week: definition.week, projectID: projectID?.uuidString, title: title)
        else {
            saveFailed = true
            show("저장하지 못했습니다. 이전 값은 그대로입니다")
            return false
        }
        state = next
        savedAt = time
        saveFailed = false
        return true
    }

    // MARK: 조작

    func toggle(_ item: LabBenchItem) {
        if state.placed.contains(item.id) { remove(item) } else { commit(state.placing(item.id, in: definition)) }
    }

    func remove(_ item: LabBenchItem) {
        if commit(state.removing(item.id)), selection == item.id { selection = nil }
    }

    func placeAll() {
        let next = state.opened(definition).placingAll(in: definition)
        if next != state, commit(next) { look(lookPreset) }
    }

    // MARK: 장면

    func select(_ id: String?) {
        selection = id
        if id != nil { open(.operate) }
    }

    /// 절차 창의 "대상 선택": 그 단계의 항목을 고르고 조작 창을 엽니다(3D를 직접 누를 수 없을 때의 같은 경로).
    func selectTarget(of step: LabBenchStep) {
        guard let id = step.target, state.placed.contains(id) else {
            show("먼저 보관함에서 \(step.target.flatMap { definition.item($0)?.name } ?? "항목")을(를) 실험대에 놓으세요")
            return
        }
        focusedStepID = step.id
        select(id)
    }

    /// 정면·위 시점은 놓인 항목의 범위(없으면 상판 전체)에 맞춥니다. 시점 버튼을 누를 때와 모두 놓은 직후에만 맞춥니다.
    func look(_ preset: BenchCamera.Preset) {
        if preset == .front || preset == .top { lookPreset = preset }
        camera = preset == .front || preset == .top ? LabBenchCameraFit.camera(preset, points: placedPoints) : .preset(preset, burette: .zero)
        cameraMoves += 1
    }

    func drag(_ id: String, to point: LabBenchPoint) {
        guard state.placed.contains(id) else { return }
        dragging = id
        selection = id
        liveDrag[id] = LabBenchLayout.clamped(point)
    }

    /// 놓을 때 한 번 저장합니다. 저장에 실패하면 끌기 전 위치로 돌아갑니다.
    func drop(_ id: String) {
        defer { dragging = nil; liveDrag[id] = nil }
        guard let point = liveDrag[id] else { return }
        commit(state.moving(id, to: point, in: definition))
        open(.operate)
    }

    func addDose(_ step: LabBenchStep, big: Bool = false) {
        let isBurette = LabBenchBurette(step, in: state) != nil
        if isBurette { settle() }
        switch definition.addDose(step.id, big: big, amount: isBurette ? dropML : nil, in: isBurette ? withDrop(state) : state) {
        case .success(let next): if commit(next) && isBurette { lastDropAt = .now }
        case .failure(let error): show(error.message)
        }
    }

    func clearDose(_ step: LabBenchStep) {
        running = nil
        switch definition.clearDose(step.id, in: state) {
        case .success(let next): commit(next)
        case .failure(let error): show(error.message)
        }
    }

    func perform(_ step: LabBenchStep) {
        settle()
        let input: LabBenchInput = switch step.control {
        case .perform, .dose: .none
        case .quantity(let quantity): .quantity(draftQuantity[quantity.key] ?? quantity.defaultValue)
        case .choice(let choice): draftChoice[choice.key].map(LabBenchInput.choice) ?? .none
        }
        var extras: [String: Double] = [:]
        if case .quantity(let quantity) = step.control { extras = draftCompanions(quantity) }
        switch definition.perform(step.id, input: input, companions: extras, in: state) {
        case .success(let next):
            if commit(next) {
                focusedStepID = nil
                if step.id == StoichiometryBench.mixStep, definition.week == 3 { mixedAt = .now }
            }
        case .failure(.invalidInput):
            if case .choice(let choice) = step.control { show(choice.judgment ? "판정을 먼저 고르세요" : "선택지를 먼저 고르세요") } else { show(LabBenchError.invalidInput.message) }
        case .failure(let error):
            show(error.message)
        }
    }

    /// 6주차 "적가로 돌아가기": 그 단계와 뒤 단계를 다시 수행할 수 있게 되돌립니다(누적 적가는 그대로).
    func rewind(to id: String) {
        switch definition.rewind(to: id, in: state) {
        case .success(let next): if commit(next) { focusedStepID = id }
        case .failure(let error): show(error.message)
        }
    }

    /// 3주차 오차 3종(옮길 때 손실·거름종이 통과·건조 불충분)을 바꿉니다. 오차 설정 단계를 수행하기 전까지만 고칠 수 있습니다.
    func setPrecipitationErrors(_ errors: PrecipitationErrors) {
        guard !state.recorded, !state.done.contains(StoichiometryBench.errorsStep) else { return }
        commit(StoichiometryBench.setting(errors, in: state))
    }

    func restart() {
        running = nil
        timer = nil
        mixedAt = nil
        if commit(state.restarted()) {
            focusedStepID = nil
            draftQuantity = [:]
            draftChoice = [:]
        }
    }

    /// 모든 필수 단계를 끝낸 뒤 한 번만 모의 기록(SimulationRun)을 남깁니다. 실측 기록과 보고서는 읽지 않는 별도 기록입니다.
    /// 완료 상태와 run(기본 제공이면 progress·동기화 기록 포함)은 한 context의 한 번의 저장으로 확정됩니다.
    /// 절차를 다시 시작한 뒤의 완료는 새 리허설 시도이므로 새 run으로 남습니다(restarted()가 recorded·attemptID를 비웁니다).
    func finish() {
        guard definition.hasProcedure, complete, !state.recorded else { return }
        var next = state
        next.recorded = true
        next.attemptID = UUID().uuidString
        let representative = definition.record(next)
        do {
            guard canSave else { throw KHPBenchRecords.StoreError.invalidRecord }
            let data = try JSONEncoder().encode(next)
            let week = definition.week, scenario = definition.scenarioRaw, project = projectID?.uuidString
            let time = try records.save(data, week: week, projectID: project, title: title) { context in
                try SimulationRun.stage(week: week, scenarioRaw: scenario, conditionsData: data,
                                        endpointML: representative.endpointML, userReadingML: representative.userReadingML,
                                        projectID: project, in: context)()
            }
            state = next
            savedAt = time
            saveFailed = false
            show("리허설 완료를 기록했습니다 · 실측 기록은 그대로입니다")
        } catch {
            saveFailed = true
            show("리허설 완료 기록을 저장하지 못했습니다. 아무것도 바뀌지 않았으니 다시 시도하세요")
        }
    }

    // MARK: 창

    func windowState(_ id: LabBenchWindow) -> BenchWindowState { windows[id] ?? .init() }

    var openWindows: [LabBenchWindow] {
        LabBenchWindow.allCases.filter { windowState($0).open }.sorted { windowState($0).z < windowState($1).z }
    }

    func open(_ id: LabBenchWindow) {
        var window = windowState(id)
        if !window.open && windows[id] == nil {
            // 조작 창은 절차 창(오른쪽 끝) 바로 왼쪽에 엽니다.
            let steps = windowState(.steps).open ? BenchWindowID.steps.width + 16 : 0
            window.origin = id == .operate ? CGPoint(x: -(BenchWindowID.props.width + 16 + steps), y: 16) : CGPoint(x: 16, y: 60)
        }
        window.open = true
        window.collapsed = false
        window.userExpanded = true
        windows[id] = window
        front(id)
    }

    func toggleWindow(_ id: LabBenchWindow) {
        if windowState(id).open { windows[id]?.open = false } else { open(id) }
    }

    func close(_ id: LabBenchWindow) { windows[id]?.open = false }

    func front(_ id: LabBenchWindow) {
        guard let window = windows[id], window.z != topZ else { return }
        topZ += 1
        windows[id]?.z = topZ
    }

    func toggleCollapse(_ id: LabBenchWindow, benchWidth: CGFloat) {
        guard var window = windows[id] else { return }
        let collapsed = BenchWindowLayout.collapsed(window, id: id.layoutID, benchWidth: benchWidth)
        window.collapsed = !collapsed
        window.userExpanded = collapsed
        windows[id] = window
    }

    func move(_ id: LabBenchWindow, to origin: CGPoint) { windows[id]?.origin = origin }

    func show(_ text: String) { toast = ((toast?.id ?? 0) + 1, text) }

    func clearToast(_ id: Int) { if toast?.id == id { toast = nil } }
}
