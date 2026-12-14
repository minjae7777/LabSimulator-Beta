import Foundation
import SwiftData
import Testing
@testable import LabSimulator

@MainActor
struct LabBenchCommonTests {
    private let definition = LabBenchDefinition.equilibrium

    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func model(_ definition: LabBenchDefinition? = nil, in container: ModelContainer,
                       project: UUID? = nil) -> LabBenchModel {
        LabBenchModel(definition: definition ?? self.definition, container: container, projectID: project, title: "실험대")
    }

    /// 사용자가 모든 단계를 순서대로 직접 수행한 것처럼 진행합니다. 수량·선택은 기본값과 첫 선택지를 씁니다.
    private func advance(_ state: LabBenchState, through last: String? = nil, optional: Bool = false,
                         in definition: LabBenchDefinition? = nil) throws -> LabBenchState {
        let definition = definition ?? self.definition
        var state = state
        for step in definition.steps where (optional || !step.optional) && !state.done.contains(step.id) {
            let input: LabBenchInput = switch step.control {
            case .perform, .dose: .none
            case .quantity(let quantity): .quantity(quantity.testValue(in: state))
            case .choice(let choice): .choice(choice.options[0])
            }
            state = try definition.fillingDrops(step, in: state)
            state = try definition.perform(step.id, input: input, in: state).get()
            if step.id == last { break }
        }
        return state
    }

    private var full: LabBenchState { .start(definition, isProject: false, stored: nil) }

    private func observation(_ state: LabBenchState, _ id: String) -> String? {
        definition.observe(state).first { $0.id == id }?.text
    }

    // MARK: 공통 규칙

    @Test func nothingIsDoneWithoutPerforming() throws {
        #expect(full.done.isEmpty && !definition.isComplete(full) && definition.observe(full).isEmpty)
        // 한 단계를 수행해도 다른 단계는 완료되지 않습니다.
        let one = try definition.perform("prep-mix", in: full).get()
        #expect(one.done == ["prep-mix"] && !one.done.contains("prep-split"))
        let before = try advance(full, through: "e1-hpo4-judge")
        // 5번 시험관 AgNO₃는 방울 단위로 넣고, 3 이상 5 이하의 방울 수에서만 기록할 수 있습니다.
        var dosing = before
        for n in 1...2 {
            dosing = try definition.addDose("e1-ag", in: dosing).get()
            if case .failure(.notReady) = definition.perform("e1-ag", in: dosing) { #expect(n < 3) } else { Issue.record("방울이 모자란데 기록됨") }
        }
        dosing = try (0..<2).reduce(dosing) { state, _ in try definition.addDose("e1-ag", in: state).get() }
        let withDrops = try definition.perform("e1-ag", in: dosing).get()
        #expect(withDrops.inputs["e1-ag-drops"] == 4 && !withDrops.done.contains("e1-ag-judge"))
        #expect(definition.progress(full) == (1, definition.steps.count))
    }

    @Test func blockedWithReasons() throws {
        var empty = full
        empty.placed = []
        let missing = definition.perform("prep-mix", in: empty)
        #expect(missing == .failure(.blocked([.missingItems(["100 mL 비커", "증류수", "0.1 M Fe(NO₃)₃", "0.1 M KSCN", "눈금 피펫", "유리막대"])])))

        let early = definition.perform("e1-fe", in: full)
        #expect(early == .failure(.blocked([.earlierStep("공통 준비: 혼합 용액 만들기")])))
        var both = empty
        both.done = []
        let reasons = definition.perform("e1-fe", in: both)
        #expect(reasons == .failure(.blocked([.earlierStep("공통 준비: 혼합 용액 만들기"), .missingItems(["스포이드", "0.1 M Fe(NO₃)₃"])])))
        // 거부하면 상태는 그대로입니다.
        #expect(full.done.isEmpty)
        #expect(definition.perform("prep-mix", in: try definition.perform("prep-mix", in: full).get()) == .failure(.alreadyDone))
        #expect(definition.perform("e1-ag", input: .quantity(9), in: try advance(full, through: "e1-hpo4-judge")) == .failure(.invalidInput))
        #expect(definition.perform("e1-ag", input: .none, in: try advance(full, through: "e1-hpo4-judge")) == .failure(.noDose))
        // 최대 5방울을 넘는 추가는 거부합니다.
        let five = try (0..<5).reduce(try advance(full, through: "e1-hpo4-judge")) { state, _ in try definition.addDose("e1-ag", in: state).get() }
        #expect(definition.addDose("e1-ag", in: five) == .failure(.overLimit(maximum: 5, unit: "방울")))
    }

    @Test func optionalStepsCanBeSkipped() throws {
        let state = try advance(full, through: "e2-water-judge")
        let skipped = try #require(definition.steps.first { $0.id == "e2-ag" })
        #expect(definition.status(of: skipped, in: state) == .pending)
        let next = try definition.perform("e3-make", in: state).get()
        #expect(definition.status(of: skipped, in: next) == .skipped && !next.done.contains("e2-ag"))
        let all = try advance(full)
        #expect(definition.isComplete(all) && definition.current(all) == nil && !all.done.contains("e2-ag"))
        let finalProgress = definition.progress(all)
        #expect(finalProgress.current == finalProgress.total)
    }

    @Test func removingItemsKeepsRecordButRequiresNeedsAgain() throws {
        var state = try advance(full, through: "prep-mix")
        state.placed.remove("pipette")
        #expect(state.done == ["prep-mix"])
        #expect(definition.perform("prep-split", in: state) == .failure(.blocked([.missingItems(["눈금 피펫"])])))
        state.placed.insert("pipette")
        #expect((try? definition.perform("prep-split", in: state).get()) != nil)
    }

    @Test func startStatesDiffer() throws {
        let builtIn = LabBenchState.start(definition, isProject: false, stored: nil)
        #expect(builtIn.placed == Set(definition.items.map(\.id)) && builtIn.done.isEmpty && builtIn.inputs.isEmpty)
        let project = LabBenchState.start(definition, isProject: true, stored: nil)
        #expect(project.placed.isEmpty && project.done.isEmpty)
        var stored = LabBenchState()
        stored.placed = ["tube"]
        stored.done = ["prep-mix"]
        #expect(LabBenchState.start(definition, isProject: true, stored: stored) == stored)
        #expect(LabBenchState.start(definition, isProject: false, stored: stored) == stored)
    }

    @Test func oldFormatStateStillDecodes() throws {
        let state = try JSONDecoder().decode(LabBenchState.self, from: Data(#"{"done":["prep-mix"]}"#.utf8))
        #expect(state.done == ["prep-mix"] && state.placed.isEmpty && state.inputs.isEmpty && !state.recorded)
        let roundTrip = try JSONDecoder().decode(LabBenchState.self, from: JSONEncoder().encode(full))
        #expect(roundTrip == full)
    }

    // MARK: 저장

    @Test func stateSurvivesReopenAndStaysSeparated() throws {
        let container = try container()
        let first = model(in: container)
        first.perform(try #require(definition.steps.first))
        #expect(first.state.done == ["prep-mix"] && first.savedAt != nil)
        #expect(model(in: container).state == first.state)

        let projectA = UUID(), projectB = UUID()
        let a = model(in: container, project: projectA)
        #expect(a.state.placed.isEmpty)
        a.placeAll()
        #expect(model(in: container, project: projectA).state == a.state)
        #expect(model(in: container, project: projectB).state.placed.isEmpty)
        #expect(model(in: container).state.done == ["prep-mix"] && a.state.done.isEmpty)

        // 같은 컨테이너의 다른 주차는 섞이지 않습니다.
        let other = LabBenchDefinition(week: 9, title: "다른 주차", scenarioRaw: "other", basis: .handout, basisDetail: "시험",
                                       estimated: true, items: definition.items, steps: definition.steps,
                                       observe: definition.observe, vessels: definition.vessels)
        #expect(model(other, in: container).state.done.isEmpty)
        let otherModel = model(other, in: container)
        otherModel.perform(try #require(definition.steps.first))
        #expect(model(in: container).state.done == ["prep-mix"])
        let sessions = try ModelContext(container).fetch(FetchDescriptor<MeasurementSession>())
        #expect(sessions.count == 3 && Set(sessions.map(\.week)) == [8, 9])
    }

    @Test func failedSaveKeepsPreviousState() throws {
        let container = try container()
        try LabBenchRecords(container: container).save(Data("깨진 값".utf8), week: 8, projectID: nil, title: "실험대")
        let broken = model(in: container)
        #expect(broken.saveFailed)
        let before = broken.state
        broken.perform(try #require(definition.steps.first))
        #expect(broken.state == before && broken.saveFailed && broken.toast != nil)
        // 읽지 못한 저장본은 덮어쓰지 않습니다.
        #expect(try LabBenchRecords(container: container).load(week: 8, projectID: nil)?.data == Data("깨진 값".utf8))
    }

    @Test func benchSessionsStayOutOfAnalysisAndSync() throws {
        let container = try container()
        let context = ModelContext(container)
        let ordinary = MeasurementSession(week: 8, title: "일반 세션")
        context.insert(ordinary)
        try context.save()
        let projectID = UUID()
        model(in: container).toggle(try #require(definition.items.first))
        model(in: container, project: projectID).placeAll()
        #expect(try context.fetchCount(FetchDescriptor<MeasurementSession>()) == 3)
        #expect(try context.fetch(RecordSyncStore.importableSessions).map(\.title) == ["일반 세션"])

        let benchVersion = KHPBenchRecords.sessionVersion, week = 8, id: String? = projectID.uuidString
        let analysis = FetchDescriptor<MeasurementSession>(predicate: #Predicate {
            $0.week == week && $0.projectID == id && ($0.templateVersion == nil || $0.templateVersion != benchVersion)
        })
        #expect(try context.fetch(analysis).isEmpty)
    }

    @Test func finishRecordsOneRunAndOnlyBuiltInMarksRehearsal() throws {
        let container = try container()
        let context = container.mainContext
        let builtIn = model(in: container)
        builtIn.finish()
        #expect(try context.fetchCount(FetchDescriptor<SimulationRun>()) == 0) // 필수 단계 미완료
        for step in definition.steps where !step.optional {
            switch step.control {
            case .perform: builtIn.perform(step)
            case .dose: builtIn.fillDrops(step); builtIn.perform(step)
            case .quantity: builtIn.perform(step)
            case .choice(let choice):
                builtIn.draftChoice[choice.key] = choice.options[0]
                builtIn.perform(step)
            }
        }
        #expect(builtIn.complete && !builtIn.state.recorded)
        builtIn.finish()
        builtIn.finish()
        let runs = try context.fetch(FetchDescriptor<SimulationRun>())
        #expect(runs.count == 1 && runs[0].week == 8 && runs[0].projectID == nil && runs[0].kindRaw == "simulated")
        #expect(builtIn.state.recorded && model(in: container).state.recorded)
        #expect(try context.fetch(FetchDescriptor<ExperimentProgress>()).first { $0.week == 8 }?.rehearsalCompletedAt != nil)

        let projectID = UUID()
        let project = model(in: container, project: projectID)
        project.placeAll()
        for step in definition.steps where !step.optional {
            if case .choice(let choice) = step.control { project.draftChoice[choice.key] = choice.options[0] }
            project.fillDrops(step)
            project.perform(step)
        }
        project.finish()
        let all = try context.fetch(FetchDescriptor<SimulationRun>())
        #expect(all.count == 2 && all.filter { $0.projectID == projectID.uuidString }.count == 1)
        #expect(try context.fetch(FetchDescriptor<ExperimentProgress>()).count == 1)
    }

    // MARK: 8주차 정의

    @Test func registryAndCatalog() throws {
        #expect(LabBenchDefinition.definition(week: 8)?.week == 8 && LabBenchDefinition.definition(week: 1) == nil)
        let experiments = try CatalogLoader.experiments(in: Bundle(for: CatalogBundleAnchor.self)).experiments
        #expect(try #require(experiments.first { $0.week == 8 }).engineImplemented)
        #expect(definition.basis == .handout && definition.basisDetail == "앱 예시 절차(정성 관찰)")
        #expect(definition.items.filter { $0.kind == .reagent }.count == 9 && definition.items.filter { $0.kind == .equipment }.count == 10)
        #expect(definition.items.filter { $0.kind == .reagent }.allSatisfy { $0.source == .handout })
    }

    @Test func experimentOneObservationsMatchReport() throws {
        let state = try advance(full, through: "e1-ag-judge")
        #expect(observation(state, "t1") == "주황색 · 침전 없음")
        #expect(observation(state, "t2") == "1번보다 진한 적색 · 침전 없음")
        #expect(observation(state, "t3") == "1번보다 진한 적색 · 침전 없음")
        let t4 = try #require(observation(state, "t4"))
        #expect(t4.contains("거의 사라짐") && t4.contains("무색에 가깝고") && t4.contains("약간 탁함") && t4.contains("흰색 고체"))
        let t5 = try #require(observation(state, "t5"))
        #expect(t5.contains("사라짐") && t5.contains("우윳빛 흰색") && t5.contains("흰색 침전") && t5.contains("전체가 탁함"))
        let tubes = definition.vessels(state)
        #expect(tubes.map(\.label) == ["1번 (대조군)", "2번", "3번", "4번", "5번"])
        #expect(tubes.map(\.colorName) == ["주황색", "진한 적색", "진한 적색", "무색에 가까움", "우윳빛 흰색"])
        #expect(tubes.map(\.precipitate) == [false, false, false, true, true] && tubes.map(\.cloudy) == [false, false, false, true, true])
    }

    @Test func cobaltObservationsFollowReport() throws {
        var state = try advance(full, through: "e2-co")
        #expect(observation(state, "co0") == "연분홍")
        // 많은 방울 → 파랑, 이어서 증류수를 충분히 → 분홍. 방울 수에 따른 중간색은 추정 모델입니다.
        func drip(_ id: String, _ count: Int, _ start: LabBenchState) throws -> LabBenchState {
            try (0..<count).reduce(start) { s, _ in try definition.addDose(id, in: s).get() }
        }
        // 파란색이 될 때까지(방울마다 색이 바뀌는 중에는) 기록할 수 없고, 파랑이 되면 기록할 수 있습니다.
        let mid = try drip("e2-hcl", Int(CobaltTransition.blueDrops / 2), state)
        #expect(definition.vessels(mid).map(\.colorName) == ["보라색"])
        if case .failure(.notReady) = definition.perform("e2-hcl", in: mid) {} else { Issue.record("파랑 전에 기록됨") }
        state = try definition.perform("e2-hcl", in: try drip("e2-hcl", 40, state)).get()
        #expect(observation(state, "co1") == "파랑")
        state = try advance(state, through: "e2-hcl-judge")
        if case .failure(.notReady) = definition.perform("e2-water", in: try drip("e2-water", 3, state)) {} else { Issue.record("분홍 전에 기록됨") }
        state = try definition.perform("e2-water", in: try drip("e2-water", 40, state)).get()
        #expect(observation(state, "co2") == "분홍")
        #expect(CobaltTransition.colorName(CobaltTransition.blueFraction(hclDrops: 1, waterDrops: nil)) == "분홍")
    }

    @Test func temperatureObservationsFollowReport() throws {
        var state = try advance(full, through: "e3-split")
        #expect(observation(state, "rt") == "보라빛이 약간 도는 연분홍")
        #expect(definition.vessels(state).map(\.colorName) == ["보라빛이 약간 도는 연분홍", "보라색", "보라색"])
        state = try advance(full, through: "e3-compare")
        #expect(observation(state, "hot") == "파랑" && observation(state, "cold") == "분홍")
        #expect(definition.vessels(state).map(\.colorName) == ["보라빛이 약간 도는 연분홍", "파랑", "분홍"])
        state = try advance(full, through: "e3-swap")
        #expect(observation(state, "swap-hot") == "분홍" && observation(state, "swap-cold") == "파랑")
        #expect(definition.vessels(state).map(\.colorName).suffix(2) == ["분홍", "파랑"])
    }

    @Test func referenceDirectionsComeFromRules() {
        let reference = Dictionary(uniqueKeysWithValues: definition.steps.compactMap { step in
            step.reference.map { (step.id, $0) }
        })
        #expect(reference == ["e1-fe-judge": "정반응", "e1-kscn-judge": "정반응", "e1-hpo4-judge": "역반응",
                              "e1-ag-judge": "역반응", "e2-hcl-judge": "정반응", "e2-water-judge": "역반응",
                              "e3-heat-judge": "정반응", "e3-cool-judge": "역반응", "e3-enthalpy-judge": "흡열"])
    }

    @Test func onlyCobaltInterpolationIsMarkedEstimated() throws {
        #expect(!definition.estimated)
        let state = try advance(full, optional: true)
        let rows = definition.observe(state)
        #expect(Set(rows.filter(\.estimated).map(\.id)) == ["co1", "co2"])
        #expect(definition.vessels(try advance(full, through: "e2-co")).allSatisfy { !$0.estimated })
        #expect(definition.vessels(try advance(full, through: "e2-hcl")).allSatisfy(\.estimated))
    }
}
