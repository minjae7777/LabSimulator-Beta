// KHPBenchModel.swift
// 실험대의 창·도구·카메라·선택·모의 액면·이력·활성 회차를 한곳에서 관리합니다.

import Foundation
import Observation
import SwiftData
import simd

@Observable @MainActor
final class KHPBenchModel {
    /// 세션마다 한 건 저장하는 진행 중 모의 상태. 화면 눈금·이력은 회차마다, 장비 배치는 세션에 하나 둡니다.
    struct Saved: Codable, Equatable {
        var trial = 1
        var drips = [BenchDrip(), BenchDrip(), BenchDrip()]
        var rehearsals = [BenchRehearsal(), BenchRehearsal(), BenchRehearsal()]
        var positions = Dictionary(uniqueKeysWithValues: BenchItem.placed.map { ($0.id, $0.place!.target) })
        /// 회차마다 뷰렛 헹굼·채우기를 직접 수행했는지. 인코딩하지 않는 legacyPreps는 이 필드가 없던 저장본의 표시입니다.
        var preps = [BenchPrep(), BenchPrep(), BenchPrep()]
        var legacyPreps = false
        /// 회차마다 리허설 완료 기록(SimulationRun)을 남겼는지. 인코딩하지 않는 legacyCompletions는 이 필드가 없던 저장본의 표시입니다.
        var completions = [false, false, false]
        var legacyCompletions = false

        init() {}

        private enum CodingKeys: String, CodingKey { case trial, drips, drip, positions, rehearsals, preps, completions }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            trial = try values.decode(Int.self, forKey: .trial)
            guard (1...3).contains(trial) else { throw KHPBenchRecords.StoreError.invalidRecord }
            if let drips = try values.decodeIfPresent([BenchDrip].self, forKey: .drips) {
                guard drips.count == 3 else { throw KHPBenchRecords.StoreError.invalidRecord }
                self.drips = drips
            } else if let drip = try values.decodeIfPresent(BenchDrip.self, forKey: .drip) {
                // 세션 전체에 눈금이 하나였던 이전 저장값은 그때의 활성 회차에만 둡니다.
                drips[trial - 1] = drip
            }
            if let rehearsals = try values.decodeIfPresent([BenchRehearsal].self, forKey: .rehearsals) {
                guard rehearsals.count == 3, rehearsals.allSatisfy(\.valid) else {
                    throw KHPBenchRecords.StoreError.invalidRecord
                }
                self.rehearsals = rehearsals
            }
            if let preps = try values.decodeIfPresent([BenchPrep].self, forKey: .preps) {
                guard preps.count == 3 else { throw KHPBenchRecords.StoreError.invalidRecord }
                self.preps = preps
            } else {
                legacyPreps = true
            }
            if let completions = try values.decodeIfPresent([Bool].self, forKey: .completions) {
                guard completions.count == 3 else { throw KHPBenchRecords.StoreError.invalidRecord }
                self.completions = completions
            } else {
                legacyCompletions = true
            }
            positions = try values.decode([String: SIMD2<Float>].self, forKey: .positions)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(trial, forKey: .trial)
            try values.encode(drips, forKey: .drips)
            try values.encode(rehearsals, forKey: .rehearsals)
            try values.encode(preps, forKey: .preps)
            try values.encode(completions, forKey: .completions)
            try values.encode(positions, forKey: .positions)
        }
    }

    enum Tool { case select, move }
    enum CabinetTab: String, CaseIterable { case all = "전체", equipment = "기구", reagent = "시약" }

    private(set) var records: KHPBenchRecords
    private(set) var sessionID: UUID?
    private(set) var projectID: UUID?
    private(set) var saved = Saved()
    private(set) var simulated = (1...3).map { KHPBenchTrial(number: $0, source: .simulated) }
    private(set) var measured = (1...3).map { KHPBenchTrial(number: $0, source: .measured) }
    private(set) var savedAt: Date?
    private(set) var saveFailed = false
    var rehearsal: BenchRehearsal { saved.rehearsals[trial - 1] }
    var endpointAddedCS: Int? { rehearsal.endpointCS }

    private(set) var mode: BenchMode
    private(set) var preset: BenchPreset
    private(set) var windows: [BenchWindowID: BenchWindowState] = [:]
    var tool = Tool.select
    var selection: String?
    var dragging: String?
    var camera = BenchCamera()
    /// 값이 바뀌면 장면이 카메라·기구 이동·방울을 애니메이션합니다.
    private(set) var cameraMoves = 0
    private(set) var arrangeMoves = 0
    private(set) var drops = 0
    var cabinetTab = CabinetTab.all
    var search = ""
    var zoomEntry = ""
    private(set) var zoomError: String?
    private(set) var toast: (id: Int, text: String)?
    var sceneFailed = false
    private var topZ = 0

    init(container: ModelContainer, mode: BenchMode) {
        records = KHPBenchRecords(container: container)
        self.mode = mode
        preset = mode.preset
        apply(mode.preset)
    }

    // MARK: 파생 값

    var trial: Int { saved.trial }
    var drip: BenchDrip { saved.drips[saved.trial - 1] }
    var positions: [String: SIMD2<Float>] { saved.positions }
    var simulatedTrial: KHPBenchTrial { simulated[trial - 1] }
    var measuredTrial: KHPBenchTrial { measured[trial - 1] }

    private func reading(_ field: KHPBenchTrial.Field) -> Int? {
        simulatedTrial.readings[field].flatMap(BenchDirectEntry.cs)
    }

    var addedCS: Int? {
        BenchDrip.addedCS(reading: drip.readingCS, initial: reading(.initial),
                          intermediate: reading(.intermediate), refill: reading(.refill))
    }

    var band: BenchSampleBand? { BenchSampleBand(addedCS: addedCS, endpointCS: endpointAddedCS) }
    var recordedFinal: String? { simulatedTrial.readings[.final] }
    var recordedInitial: String? { simulatedTrial.readings[.initial] }
    var hasInitial: Bool { simulatedTrial.readings[.initial] != nil }
    var hasRefill: Bool { simulatedTrial.readings[.refill] != nil }
    var prep: BenchPrep { saved.preps[trial - 1] }
    /// 1·2단계는 그 단계의 조작을 한 회차에서만 지나갑니다. 이후 단계는 눈금 기록으로 정해집니다.
    var step: Int {
        let later = BenchBanner.step(addedCS: addedCS, recorded: recordedFinal != nil)
        return later == 7 || prep.filled ? later : prep.rinsed ? 2 : 1
    }

    /// 지금 구간의 눈금으로 본 예상 종말점. 뷰렛 한도 안내에만 씁니다.
    var expectedEndpointCS: Int? {
        guard let endpointAddedCS, let addedCS else { return nil }
        return drip.readingCS + endpointAddedCS - addedCS
    }

    var placedCount: Int {
        BenchItem.placed.count { isPlaced($0) }
    }

    func isPlaced(_ item: BenchItem) -> Bool {
        guard let place = item.place, let position = positions[item.id] else { return false }
        return BenchPlacement.isPlaced(position, target: place.target)
    }

    var benchReady: Bool { placedCount == BenchItem.placed.count }

    var banner: BenchBanner {
        if mode.allowsDrip && !benchReady { return .unplaced(placed: placedCount) }
        return .resolve(mode: mode, placed: placedCount, limited: drip.isLimited,
                 recorded: recordedFinal != nil, trial: trial, step: step)
    }

    var canMoveItems: Bool { mode == .design || tool == .move }
    var storedValueCount: Int { (simulated + measured).reduce(0) { $0 + $1.readings.count } }

    // MARK: 세션

    /// 저장된 세션을 다시 열고, 없거나 열 수 없으면 새 세션을 만듭니다.
    /// 저장 상태가 없을 때 기본 제공 실험은 필요한 기구가 놓인 실험대로, 사용자 프로젝트는 모두 선반에 둔 빈 실험대로 시작합니다.
    func start(stored: String, projectID: UUID? = nil, title: String = "KHP–NaOH 실험대 기록", remember: (String) -> Void) {
        self.projectID = projectID
        if let id = UUID(uuidString: stored), (try? load(id)) != nil { return }
        do {
            let id = if let projectID { try records.projectSession(projectID, title: title) }
            else { try records.createSession(title: title) }
            try load(id)
            remember(id.uuidString)
        } catch {
            saveFailed = true
            show("기록 저장소를 열지 못했습니다. 조작은 저장되지 않습니다")
        }
    }

    private func load(_ id: UUID) throws {
        let simulated = try records.trials(in: id, source: .simulated)
        let measured = try records.trials(in: id, source: .measured)
        if let state = try records.benchState(in: id) {
            saved = try JSONDecoder().decode(Saved.self, from: state.data)
            savedAt = state.savedAt
        } else {
            saved = Saved()
            // 화면 상태만 없고 판독값이 이미 있는 기존 프로젝트는 빈 실험대로 바꾸지 않습니다.
            let hasReadings = (simulated + measured).contains { !$0.readings.isEmpty }
            if projectID != nil && !hasReadings {
                for item in BenchItem.placed { saved.positions[item.id] = item.place!.shelf }
            }
            savedAt = nil
        }
        if saved.legacyPreps {
            // 이전 저장본은 이 조작을 기록하지 못했으므로, 초기 눈금이 이미 있는 회차만 수행한 것으로 봅니다.
            for index in 0..<3 where simulated[index].readings[.initial] != nil {
                saved.preps[index] = BenchPrep(rinsed: true, filled: true)
            }
            saved.legacyPreps = false
        }
        if saved.legacyCompletions {
            // 이전 버전은 완료 기록 여부를 남기지 않았습니다. 종말 눈금이 이미 있는 회차는 기록된 것으로 보고, 과거 데이터의 run을 뒤늦게 만들지 않습니다.
            for index in 0..<3 where simulated[index].readings[.final] != nil { saved.completions[index] = true }
            saved.legacyCompletions = false
        }
        self.simulated = simulated
        self.measured = measured
        sessionID = id
        saveFailed = false
    }

    /// 화면 상태(saved)를 바꾸는 모든 조작의 단일 저장 경로. 변경을 복사본에 적용해 저장하고, 성공했을 때만 saved에 반영합니다.
    /// 실패하면 saved는 그대로이고 saveFailed와 안내만 남깁니다.
    @discardableResult
    private func persist(_ change: (inout Saved) -> Void) -> Bool {
        guard let sessionID else {
            show("기록 저장소를 열지 못했습니다. 저장하지 않았습니다")
            return false
        }
        var next = saved
        change(&next)
        do {
            savedAt = try records.saveBenchState(JSONEncoder().encode(next), in: sessionID)
            saved = next
            saveFailed = false
            return true
        } catch {
            saveFailed = true
            show("저장하지 못했습니다. 이전 값은 그대로입니다")
            return false
        }
    }

    /// 회차 기록을 저장합니다. 실패하면 이전 확정값이 그대로 남습니다.
    @discardableResult
    func commit(_ fields: [KHPBenchTrial.Field: String], trial number: Int,
                source: KHPBenchTrial.Source) throws -> KHPBenchTrial {
        guard let sessionID else { throw KHPBenchRecords.StoreError.invalidSession }
        let result = try records.save(number, source: source, in: sessionID) { try $0.edit(fields) }
        if source == .measured { measured[number - 1] = result.value } else { simulated[number - 1] = result.value }
        if let time = result.savedAt { savedAt = time }
        saveFailed = false
        return result.value
    }

    /// 모의 판독값과 그 회차의 화면 상태를 한 번에 저장합니다. `completing`이면 이 회차의 리허설 완료 기록(SimulationRun)도 같은 저장에 넣습니다.
    /// 성공한 뒤에만 화면·저장 시각을 바꾸고, 실패하면 직전 확정값을 그대로 둡니다.
    private func commitSimulated(_ fields: [KHPBenchTrial.Field: String], resettingPrep: Bool = false,
                                 completing finalValue: String? = nil,
                                 then change: (inout BenchDrip) -> Void) -> Bool {
        guard let sessionID else {
            show("기록 저장소를 열지 못했습니다. 저장하지 않았습니다")
            return false
        }
        var next = saved
        change(&next.drips[trial - 1])
        // 다시 시작은 완료 표지도 지워, 그 뒤의 종말 기록이 새 리허설로 남게 합니다.
        if resettingPrep { next.preps[trial - 1] = BenchPrep(); next.completions[trial - 1] = false }
        var commit: ((ModelContext) throws -> Void)?
        if let finalValue {
            next.completions[trial - 1] = true
            commit = rehearsalCommit(final: finalValue)
        }
        do {
            let result = try records.save(trial, source: .simulated, in: sessionID, state: JSONEncoder().encode(next),
                                          commit: commit) { try $0.edit(fields) }
            simulated[trial - 1] = result.value
            saved = next
            if let time = result.savedAt { savedAt = time }
            saveFailed = false
            return true
        } catch KHPBenchTrial.InputError.readingsOutOfOrder {
            show("종말 눈금은 초기 눈금보다 커야 합니다. 저장하지 않았습니다")
        } catch {
            saveFailed = true
            show("저장하지 못했습니다. 이전 값은 그대로입니다")
        }
        return false
    }

    // MARK: 적가와 기록

    /// 기구가 모두 놓이기 전에는 적가·기록을 받지 않습니다.
    private func requireBench() -> Bool {
        if !benchReady { show("기구 \(placedCount)/8만 배치됨 · 실험 설계에서 모두 배치하세요") }
        return benchReady
    }

    func rinse() {
        guard mode.allowsDrip, !prep.rinsed, requireBench() else { return }
        let index = trial - 1
        persist {
            $0.preps[index].rinsed = true
            $0.drips[index].note("뷰렛을 NaOH로 헹굼 · 폐액은 비커에 받음")
        }
    }

    func fill() {
        guard mode.allowsDrip, !prep.filled, requireBench() else { return }
        guard prep.rinsed else { return show("먼저 뷰렛을 NaOH로 헹구세요") }
        let index = trial - 1
        persist {
            $0.preps[index].filled = true
            $0.drips[index].note("NaOH를 채우고 꼭지 아래 기포를 뺌")
        }
    }

    func addDrop(fast: Bool) {
        guard mode.allowsDrip, requireBench() else { return }
        let delta = fast ? BenchDrip.fastCS : BenchDrip.dropCS
        let label = BenchSampleBand(addedCS: addedCS.map { $0 + delta }, endpointCS: endpointAddedCS)?.label
        var next = drip
        guard next.add(fast: fast, sampleLabel: label) else {
            show("뷰렛 한도 50.00 mL를 넘습니다. 확대 눈금 창에서 다음 행동을 고르세요")
            open(.zoom)
            return
        }
        let index = trial - 1
        if persist({ $0.drips[index] = next }) { drops += 1 }
    }

    func applyZoomEntry() {
        switch BenchDirectEntry.parse(zoomEntry, currentCS: drip.readingCS) {
        case .failure(let failure):
            zoomError = failure.message
        case .success(let value):
            let added = BenchDrip.addedCS(reading: value, initial: reading(.initial),
                                         intermediate: reading(.intermediate), refill: reading(.refill))
            let label = BenchSampleBand(addedCS: added, endpointCS: endpointAddedCS)?.label
            let index = trial - 1
            guard persist({ $0.drips[index].set(value, sampleLabel: label) }) else { return }
            zoomEntry = ""
            zoomError = nil
            focusBench()
        }
    }

    func clearZoomEntry() {
        zoomEntry = ""
        zoomError = nil
        focusBench()
    }

    /// 초기 눈금이 없으면 초기 눈금을, 있으면 종말 눈금을 모의 기록으로 저장합니다.
    func recordReading() {
        guard mode.allowsDrip, requireBench() else { return }
        let value = BenchDrip.text(drip.readingCS), trial = trial
        let color = band?.label ?? "무색"
        if hasInitial {
            // 완료 표지가 없는 회차의 종말 기록은 리허설 완료 기록(run)과 한 번의 저장으로 묶입니다. 표지가 있으면 run을 늘리지 않습니다.
            guard commitSimulated([.final: value], completing: saved.completions[trial - 1] ? nil : value, then: {
                $0.note("\(trial)회차 모의 종말 눈금 \(value) mL 기록 · \(color)", bold: true)
            }) else { return }
            show("\(trial)회차 모의 종말 눈금 \(value) mL 저장 · 실측 기록은 그대로입니다")
            open(.table) // 칸은 고르지 않습니다. 고르면 ⏎가 실측 편집으로 바뀝니다.
        } else if !prep.filled {
            show(prep.rinsed ? "먼저 NaOH를 채우고 기포를 빼세요" : "먼저 뷰렛을 헹구고 NaOH를 채우세요")
        } else {
            _ = commitSimulated([.initial: value]) {
                $0.note("\(trial)회차 모의 초기 눈금 \(value) mL 기록 · 무색", bold: true)
            }
        }
    }

    private struct RehearsalRecord: Codable {
        let trial: Int
        let massG: Double, waterML: Double, titrantM: Double, endpointPH: Double
        let initialML: String, finalML: String
    }

    /// 모의 회차 하나가 끝나면 다른 주차와 같은 경로로 리허설 완료를 남깁니다. 실측 기록과 분석은 읽지 않는 별도 기록입니다.
    /// SimulationRun 스키마가 없는 컨테이너에서는 남길 것이 없으므로 nil을 돌려줍니다.
    private func rehearsalCommit(final: String) -> ((ModelContext) throws -> Void)? {
        guard records.container.schema.entities.contains(where: { $0.name == "SimulationRun" }) else { return nil }
        let conditions = RehearsalRecord(trial: trial, massG: rehearsal.massG, waterML: rehearsal.waterML,
                                         titrantM: rehearsal.titrantM, endpointPH: rehearsal.endpointPH,
                                         initialML: recordedInitial ?? "", finalML: final)
        let endpointML = Double(endpointAddedCS ?? 0) / 100, userReadingML = Double(addedCS ?? 0) / 100
        let project = projectID?.uuidString
        return { context in
            try SimulationRun.stage(week: 4, scenarioRaw: "khp-naoh-bench", conditionsData: JSONEncoder().encode(conditions),
                                    endpointML: endpointML, userReadingML: userReadingML,
                                    projectID: project, in: context)()
        }
    }

    /// 중간 눈금과 새 구간의 시작 0.10 mL, 옮겨진 액면을 함께 저장합니다.
    func recordAndRefill() {
        guard hasInitial else { return show("초기 눈금을 먼저 기록하세요") }
        guard !hasRefill else { return show("이 회차는 이미 한 번 다시 채웠습니다. 회차를 다시 시작하세요") }
        let value = BenchDrip.text(drip.readingCS), trial = trial
        let color = band?.label ?? "—"
        _ = commitSimulated([.intermediate: value, .refill: BenchDrip.text(BenchDrip.refillCS)]) {
            $0.refill()
            $0.note("중간 눈금 \(value) mL 기록 · 재충전 → 0.10 mL. \(trial)회차는 분할 적정으로 표시됨 · \(color)", bold: true)
        }
    }

    /// 이 회차의 진행 중인 모의 상태만 지웁니다. 실측과 다른 회차는 그대로 둡니다.
    func restartTrial() {
        let cleared = Dictionary(uniqueKeysWithValues: KHPBenchTrial.Field.allCases.map { ($0, "") })
        let trial = trial
        _ = commitSimulated(cleared, resettingPrep: true) {
            $0 = BenchDrip()
            $0.note("\(trial)회차 다시 시작 · 모의 기록을 비움", bold: true)
        }
    }

    func setTrial(_ number: Int) {
        guard (1...3).contains(number), number != trial else { return }
        persist { $0.trial = number }
    }

    // MARK: 측정 기록 표 (⌥6)

    /// 표·그래프가 함께 쓰는 선택 칸.
    private(set) var cell: KHPBenchCell?
    /// 편집 중인 글자. nil이면 편집 중이 아닙니다.
    var draft: String?
    /// 글자를 쳐서 편집을 시작했으면 입력칸이 전체 선택 없이 끝에서 이어 받습니다.
    private(set) var draftContinues = false
    private(set) var cellError: String?
    var output: KHPBenchOutput { .init(trials: measured) }
    var tableRows: [KHPBenchCell.Row] { KHPBenchCell.Row.visible(split: measured.contains { $0.readings[.refill] != nil }) }
    /// 활성 회차가 종말 눈금만 남겨 둔 상태면 "측정 중"으로 봅니다.
    var trialInProgress: Int? { measuredTrial.missing == [.final] ? trial : nil }

    func select(_ cell: KHPBenchCell?) {
        draft = nil
        cellError = nil
        self.cell = cell
    }

    /// 닫혀 있거나 접힌 측정 기록 창을 열어 그 칸을 보여 줍니다.
    func reveal(_ cell: KHPBenchCell) {
        open(.table)
        select(cell)
    }

    func moveCell(rows: Int, columns: Int) {
        guard let cell else { return }
        select(cell.moved(rows: rows, columns: columns, in: tableRows))
    }

    /// 실측 칸만 편집합니다. text를 주면 그 글자로 새로 시작합니다.
    func beginEdit(replacing text: String? = nil) {
        guard let cell, let field = cell.row.editable else { return }
        cellError = nil
        draftContinues = text != nil
        draft = text ?? measured[cell.trial - 1].readings[field] ?? ""
    }

    func cancelEdit() {
        draft = nil
        cellError = nil
        focusBench()
    }

    /// 편집 중인 값을 실측으로 저장하고 칸을 옮깁니다. 검증·저장에 실패하면 편집과 이전 값이 그대로 남습니다.
    @discardableResult
    func commitEdit(rows: Int = 0, columns: Int = 0) -> Bool {
        guard let cell, let field = cell.row.editable, let draft else { return false }
        return saveMeasured([field: draft.trimmingCharacters(in: .whitespaces)], trial: cell.trial, editing: field) {
            self.moveCell(rows: rows, columns: columns)
        }
    }

    /// 분할 적정의 중간 눈금과 재충전 뒤 눈금은 함께 저장합니다. 둘 다 비우면 분할 기록을 지웁니다.
    @discardableResult
    func saveSplit(intermediate: String, refill: String, trial number: Int) -> Bool {
        saveMeasured([.intermediate: intermediate, .refill: refill], trial: number, editing: .intermediate) {}
    }

    private func saveMeasured(_ fields: [KHPBenchTrial.Field: String], trial number: Int,
                              editing field: KHPBenchTrial.Field, then finish: () -> Void) -> Bool {
        let before = measured[number - 1]
        do {
            let saved = try commit(fields, trial: number, source: .measured)
            draft = nil
            cellError = nil
            if saved != before {
                // 범위 경고는 저장에 성공한 뒤에만 알립니다.
                show(field == .mass && saved.massOutsidePlan ? "계획 범위 0.4–0.6 g 밖입니다. 값은 저장했습니다"
                     : "\(number)회차 \(KHPBenchCell.Row(rawValue: field.rawValue)!.title) 수정 · 소비 부피 → 농도 → 평균 · 그래프 2개에 반영")
            }
            finish()
            focusBench()
            return true
        } catch {
            if !(error is KHPBenchTrial.InputError) { saveFailed = true }
            cellError = KHPBenchOutput.message(for: error, editing: field, in: before)
            return false
        }
    }

    func setExcluded(_ excluded: Bool, trial number: Int) {
        guard let sessionID else { return show("기록 저장소를 열지 못했습니다. 저장하지 않았습니다") }
        do {
            let result = try records.save(number, source: .measured, in: sessionID) { $0.excluded = excluded }
            measured[number - 1] = result.value
            if let time = result.savedAt { savedAt = time }
            saveFailed = false
            show(excluded ? "\(number)회차를 평균과 그래프에서 제외했습니다" : "\(number)회차 제외를 취소했습니다")
        } catch {
            saveFailed = true
            show("저장하지 못했습니다. 이전 값은 그대로입니다")
        }
    }

    // MARK: 모드와 창

    func setMode(_ mode: BenchMode) {
        self.mode = mode
        apply(mode.preset)
    }

    func apply(_ preset: BenchPreset) {
        self.preset = preset
        windows = [:]
        for entry in preset.windows {
            topZ += 1
            windows[entry.id] = .init(open: true, collapsed: entry.collapsed,
                                      origin: CGPoint(x: entry.x, y: entry.y), z: topZ)
        }
        if preset == .rehearsal { look(.front) }
    }

    func state(_ id: BenchWindowID) -> BenchWindowState { windows[id] ?? .init() }

    var openWindows: [BenchWindowID] {
        BenchWindowID.exposed.filter { state($0).open }.sorted { state($0).z < state($1).z }
    }

    func open(_ id: BenchWindowID) {
        var window = state(id)
        if !window.open {
            window.open = true
            if windows[id] == nil {
                window.origin = CGPoint(x: 16, y: 60)
            }
        }
        window.collapsed = false
        window.userExpanded = true
        windows[id] = window
        front(id)
    }

    func toggle(_ id: BenchWindowID) {
        if state(id).open { windows[id]?.open = false } else { open(id) }
    }

    func close(_ id: BenchWindowID) { windows[id]?.open = false }

    func front(_ id: BenchWindowID) {
        guard let window = windows[id], window.z != topZ else { return }
        topZ += 1
        windows[id]?.z = topZ
    }

    func toggleCollapse(_ id: BenchWindowID, benchWidth: CGFloat) {
        guard var window = windows[id] else { return }
        let collapsed = BenchWindowLayout.collapsed(window, id: id, benchWidth: benchWidth)
        window.collapsed = !collapsed
        window.userExpanded = collapsed
        windows[id] = window
    }

    func move(_ id: BenchWindowID, to origin: CGPoint) { windows[id]?.origin = origin }

    func collapseAll() {
        for id in windows.keys {
            windows[id]?.collapsed = true
            windows[id]?.userExpanded = false
        }
    }

    func closeAll() {
        for id in windows.keys { windows[id]?.open = false }
    }

    func showCabinet(_ tab: CabinetTab) {
        cabinetTab = tab
        open(.cabinet)
    }

    /// 입력란에서 벗어나 실험대 단축키를 다시 받게 합니다.
    /// 입력칸에 글자를 넣는 중이면 실험대 단축키(Space·⏎ 등)를 받지 않습니다.
    var typing = false
    private(set) var focusRequests = 0
    func focusBench() { focusRequests += 1 }

    // MARK: 장면

    func look(_ preset: BenchCamera.Preset) {
        camera = .preset(preset, burette: positions["burette"] ?? .zero)
        cameraMoves += 1
    }

    func tap(_ id: String?) {
        selection = id
        guard let id else { return }
        open(id == "burette" && mode != .design ? .zoom : .props)
    }

    func blockedMove() {
        show("기구를 옮기려면 왼쪽 도구에서 「이동」(M)을 고르세요")
    }

    func drag(_ id: String, to point: SIMD2<Float>) {
        saved.positions[id] = BenchPlacement.clamped(point)
    }

    func drop(_ id: String) {
        guard let item = BenchItem.find(id), let place = item.place, let position = positions[id] else { return }
        let dropped = BenchPlacement.dropped(position, target: place.target)
        if persist({ $0.positions[id] = dropped }) { arrangeMoves += 1 }
    }

    func arrange(onShelf: Bool) {
        let stored = persist { next in
            for item in BenchItem.placed {
                next.positions[item.id] = onShelf ? item.place!.shelf : item.place!.target
            }
        }
        guard stored else { return }
        arrangeMoves += 1
        show(onShelf ? "모든 기구를 선반으로 돌렸습니다. 끌어서 점선 원에 놓으세요" : "계획에 맞춰 8개 항목을 배치합니다")
    }

    func finishDesign() {
        let left = BenchItem.placed.count - placedCount
        if left == 0 { setMode(.rehearsal) } else { show("\(left)개 항목이 아직 계획 위치에 없습니다") }
    }

    func show(_ text: String) {
        toast = ((toast?.id ?? 0) + 1, text)
    }

    func clearToast(_ id: Int) {
        if toast?.id == id { toast = nil }
    }

    #if DEBUG
    /// 검증 시나리오. 격리된 메모리 저장소로 바꿔 실제 기록에 닿지 않습니다.
    func load(_ scenario: BenchScenario) {
        do {
            let schema = Schema([ExperimentProgress.self, MeasurementSession.self, Measurement.self])
            records = KHPBenchRecords(container: try ModelContainer(
                for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
            let id = try records.createSession(title: "검증 시나리오 · \(scenario.label)")
            try load(id)
            for (index, fields) in scenario.measured.enumerated() {
                try commit(fields, trial: index + 1, source: .measured)
            }
            try commit([.initial: scenario.simulatedInitial], trial: 3, source: .simulated)
            saved = Saved()
            saved.trial = 3
            saved.preps[2] = BenchPrep(rinsed: true, filled: true)
            saved.drips[2] = BenchDrip(readingCS: scenario.readingCS)
            saved.rehearsals[2].sampleEndpointCS = scenario.endpointAddedCS
            persist { _ in }
            setMode(scenario == .missing ? .analysis : .record)
        } catch {
            show("시나리오를 준비하지 못했습니다")
        }
    }
    #endif
}
