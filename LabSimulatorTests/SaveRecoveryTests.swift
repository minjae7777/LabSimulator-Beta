import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// F1: 저장 실패와 복구. 파일 기반 저장소를 쓰고, 저장 실패는 allowsSave: false 컨테이너로, 재실행은 같은 url의 새 컨테이너로 흉내 냅니다.
@MainActor
struct SaveRecoveryTests {
    private let definition = LabBenchDefinition.equilibrium

    /// 저장소가 열려 있는 동안 임시 폴더를 지우면 sqlite가 "vnode unlinked while in use" 경고를 냅니다. 폴더는 지우지 않고 시스템 임시 폴더에 맡깁니다.
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func open(_ url: URL, allowsSave: Bool = true) -> ModelContainer {
        let schema = Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self, SimulationRun.self])
        return try! ModelContainer(for: schema, configurations: [
            ModelConfiguration(url: url.appendingPathComponent("records.store"), allowsSave: allowsSave, cloudKitDatabase: .none)
        ])
    }

    private func runs(_ url: URL) -> [SimulationRun] { try! ModelContext(open(url)).fetch(FetchDescriptor<SimulationRun>()) }

    // MARK: A. 공통 실험대

    private func loadState(_ url: URL) throws -> (data: Data, savedAt: Date)? {
        try LabBenchRecords(container: open(url)).load(week: definition.week, projectID: nil)
    }

    private func bench(_ container: ModelContainer, project: UUID? = nil) -> LabBenchModel {
        LabBenchModel(definition: definition, container: container, projectID: project, title: "실험대")
    }

    private func completeSteps(_ model: LabBenchModel) {
        model.placeAll()
        for step in definition.steps where !step.optional {
            if case .choice(let choice) = step.control { model.draftChoice[choice.key] = choice.options[0] }
            model.fillDrops(step)
            model.perform(step)
        }
    }

    @Test func finishCommitsStateAndRunTogether() throws {
        let url = try directory()
        let container = open(url)
        let model = bench(container)
        completeSteps(model)
        #expect(model.complete && !model.state.recorded)
        model.finish()
        model.finish() // 연속 호출은 한 시도에 run 한 건
        #expect(model.state.recorded && model.state.attemptID != nil && !model.saveFailed)
        let saved = runs(url)
        #expect(saved.count == 1)
        #expect(try JSONDecoder().decode(LabBenchState.self, from: saved[0].conditionsData).attemptID == model.state.attemptID)
        // 화면이 읽는 mainContext에서도 ExperimentDetail과 같은 조건으로 보입니다.
        let week = definition.week
        let visible = FetchDescriptor<SimulationRun>(predicate: #Predicate { $0.week == week && $0.projectID == nil })
        #expect(try container.mainContext.fetch(visible).count == 1)
        let progress = try ModelContext(open(url)).fetch(FetchDescriptor<ExperimentProgress>())
        #expect(progress.count == 1 && progress[0].rehearsalCompletedAt != nil)
        #expect(bench(open(url)).state.recorded)
    }

    @Test func failedFinishLeavesNothingAndRetryRecordsOneRun() throws {
        let url = try directory()
        completeSteps(bench(open(url)))

        let readOnly = bench(open(url, allowsSave: false))
        #expect(readOnly.complete)
        let before = readOnly.state
        readOnly.finish()
        #expect(readOnly.state == before && !readOnly.state.recorded && readOnly.saveFailed)
        #expect(readOnly.toast?.text.contains("다시 시도") == true)
        #expect(runs(url).isEmpty)
        #expect(try ModelContext(open(url)).fetch(FetchDescriptor<ExperimentProgress>()).isEmpty)
        let disk = try #require(try loadState(url))
        #expect(try !JSONDecoder().decode(LabBenchState.self, from: disk.data).recorded)

        let retry = bench(open(url))
        retry.finish()
        #expect(retry.state.recorded && runs(url).count == 1)
    }

    @Test func restartThenFinishRecordsANewRun() throws {
        let url = try directory()
        let model = bench(open(url))
        completeSteps(model)
        model.finish()
        model.restart() // 다시 시작한 뒤의 완료는 새 리허설 시도이므로 새 run입니다.
        #expect(!model.state.recorded && model.state.attemptID == nil)
        completeSteps(model)
        model.finish()
        let all = runs(url)
        #expect(all.count == 2 && Set(all.compactMap { try? JSONDecoder().decode(LabBenchState.self, from: $0.conditionsData).attemptID }).count == 2)
    }

    @Test func mismatchedSavedStateOpensAsFinishable() throws {
        for attempt in [String?.none, "orphan"] {
            let url = try directory()
            let container = open(url)
            let writer = bench(container)
            completeSteps(writer)
            var stale = writer.state
            stale.recorded = true
            stale.attemptID = attempt
            try LabBenchRecords(container: container).save(JSONEncoder().encode(stale), week: definition.week, projectID: nil, title: "실험대")

            let reopened = bench(open(url))
            #expect(reopened.complete && !reopened.state.recorded)
            // 읽기만 했으므로 디스크는 그대로이고, 다음 성공 저장이 바로잡습니다.
            let disk = try #require(try loadState(url))
            #expect(try JSONDecoder().decode(LabBenchState.self, from: disk.data).recorded)
            reopened.finish()
            #expect(reopened.state.recorded && runs(url).count == 1)
            #expect(bench(open(url)).state.recorded)
        }
    }

    @Test func matchingRunKeepsRecordedAndOldJSONDecodes() throws {
        let url = try directory()
        let model = bench(open(url))
        completeSteps(model)
        model.finish()
        #expect(bench(open(url)).state.recorded)
        // 식별자가 없는 이전 저장본은 같은 주차·시나리오·프로젝트의 run이 있으면 기록된 것으로 봅니다.
        var old = model.state
        old.attemptID = nil
        try LabBenchRecords(container: open(url)).save(JSONEncoder().encode(old), week: definition.week, projectID: nil, title: "실험대")
        #expect(bench(open(url)).state.recorded)
        // 식별자가 있는데 다른 시도의 run뿐이면 기록되지 않은 것으로 봅니다.
        old.attemptID = "other"
        try LabBenchRecords(container: open(url)).save(JSONEncoder().encode(old), week: definition.week, projectID: nil, title: "실험대")
        #expect(!bench(open(url)).state.recorded)

        let legacy = try JSONDecoder().decode(LabBenchState.self, from: Data(#"{"placed":["a"],"done":["x"],"recorded":true}"#.utf8))
        #expect(legacy.recorded && legacy.attemptID == nil && legacy.done == ["x"])
        #expect(!String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self).contains("attemptID"))
    }

    @Test func projectRunSkipsProgress() throws {
        let url = try directory()
        let id = UUID()
        let model = bench(open(url), project: id)
        completeSteps(model)
        model.finish()
        let saved = runs(url)
        #expect(saved.count == 1 && saved[0].projectID == id.uuidString && model.state.recorded)
        #expect(try ModelContext(open(url)).fetch(FetchDescriptor<ExperimentProgress>()).isEmpty)
        #expect(bench(open(url), project: id).state.recorded)
    }

    // MARK: B·C. 4주차 실험대

    private func khp(_ container: ModelContainer, stored: String = "", project: UUID? = nil) -> (KHPBenchModel, String) {
        let model = KHPBenchModel(container: container, mode: .rehearsal)
        var id = stored
        model.start(stored: stored, projectID: project) { id = $0 }
        return (model, id)
    }

    private func set(_ model: KHPBenchModel, _ reading: String) {
        model.zoomEntry = reading
        model.applyZoomEntry()
    }

    /// 초기 눈금까지 기록하고 종말 눈금 후보(25.05)를 맞춰 둡니다. 종말 눈금은 아직 기록하지 않습니다.
    private func readyToFinish(_ model: KHPBenchModel) {
        model.prepare()
        set(model, "0.20")
        model.recordReading()
        set(model, "25.05")
    }

    @Test func firstFinalReadingAndRunAreOneSave() throws {
        let url = try directory()
        let (writer, id) = khp(open(url))
        readyToFinish(writer)

        let (failing, _) = khp(open(url, allowsSave: false), stored: id)
        let before = failing.saved, simulated = failing.simulated
        failing.recordReading()
        #expect(failing.saveFailed && failing.saved == before && failing.simulated == simulated)
        #expect(failing.recordedFinal == nil && runs(url).isEmpty)
        let (afterFailure, _) = khp(open(url), stored: id)
        #expect(afterFailure.recordedFinal == nil && afterFailure.saved == before)

        let (retry, _) = khp(open(url), stored: id)
        retry.recordReading()
        #expect(retry.recordedFinal == "25.05" && retry.saved.completions == [true, false, false])
        #expect(runs(url).count == 1)
        let (reopened, _) = khp(open(url), stored: id)
        set(reopened, "25.10")
        reopened.recordReading()
        #expect(reopened.recordedFinal == "25.10" && runs(url).count == 1)
    }

    /// 저장된 화면 상태 JSON을 고쳐 씁니다(이전 버전 저장본 재현).
    private func rewriteState(_ container: ModelContainer, id: String, _ edit: (inout [String: Any]) -> Void) throws {
        let records = KHPBenchRecords(container: container)
        let uuid = try #require(UUID(uuidString: id))
        let stored = try #require(try records.benchState(in: uuid))
        var object = try #require(JSONSerialization.jsonObject(with: stored.data) as? [String: Any])
        edit(&object)
        try records.saveBenchState(JSONSerialization.data(withJSONObject: object), in: uuid)
    }

    private func deleteRuns(_ url: URL) throws {
        let context = ModelContext(open(url))
        for run in try context.fetch(FetchDescriptor<SimulationRun>()) { context.delete(run) }
        try context.save()
    }

    @Test func legacyAndUnmarkedTrialsRecoverAsSpecified() throws {
        let url = try directory()
        let (writer, id) = khp(open(url))
        readyToFinish(writer)
        writer.recordReading()
        #expect(runs(url).count == 1)
        try deleteRuns(url)

        // 표지가 없는 이전 저장본: 종말 눈금이 있는 회차는 기록된 것으로 보고 run을 만들지 않습니다.
        try rewriteState(open(url), id: id) { $0["completions"] = nil }
        let (legacy, _) = khp(open(url), stored: id)
        #expect(legacy.saved.completions == [true, false, false])
        set(legacy, "25.10")
        legacy.recordReading()
        #expect(runs(url).isEmpty)

        // 표지가 false인데 종말 눈금이 있으면 다시 기록할 때 run을 함께 저장해 복구합니다.
        try rewriteState(open(url), id: id) { $0["completions"] = [false, false, false] }
        let (unmarked, _) = khp(open(url), stored: id)
        set(unmarked, "25.05")
        unmarked.recordReading()
        #expect(runs(url).count == 1 && unmarked.saved.completions[0])

        // 다시 시작하면 표지가 지워지고, 그 뒤의 종말 기록은 새 리허설로 남습니다.
        unmarked.restartTrial()
        #expect(!unmarked.saved.completions[0])
        readyToFinish(unmarked)
        unmarked.recordReading()
        #expect(runs(url).count == 2)
    }

    @Test func failedPrepKeepsScreenStateAndSuccessPersists() throws {
        let url = try directory()
        let (writer, id) = khp(open(url))

        let (failing, _) = khp(open(url, allowsSave: false), stored: id)
        let before = failing.saved, step = failing.step
        failing.rinse()
        #expect(!failing.prep.rinsed && failing.step == step && failing.saved == before && failing.saveFailed)
        #expect(failing.toast?.text == "저장하지 못했습니다. 이전 값은 그대로입니다")
        #expect(!khp(open(url), stored: id).0.prep.rinsed)

        writer.rinse()
        #expect(writer.prep.rinsed && writer.step == 2 && !writer.saveFailed)
        let (failFill, _) = khp(open(url, allowsSave: false), stored: id)
        let beforeFill = failFill.saved
        failFill.fill()
        #expect(!failFill.prep.filled && failFill.step == 2 && failFill.saved == beforeFill && failFill.saveFailed)
        #expect(!khp(open(url), stored: id).0.prep.filled)

        writer.fill()
        let (reopened, _) = khp(open(url), stored: id)
        #expect(reopened.prep == BenchPrep(rinsed: true, filled: true) && reopened.step > 2)
    }

    @Test func otherPersistingActionsLeaveScreenStateOnFailure() throws {
        let url = try directory()
        let (writer, id) = khp(open(url))
        writer.prepare()

        let (model, _) = khp(open(url, allowsSave: false), stored: id)
        let before = model.saved
        model.addDrop(fast: false)
        #expect(model.saved == before && model.saveFailed)
        model.zoomEntry = "1.00"
        model.applyZoomEntry()
        #expect(model.saved == before && model.zoomEntry == "1.00")
        model.drop("burette")
        model.arrange(onShelf: true)
        model.setTrial(2)
        #expect(model.saved == before && model.trial == 1)
        #expect(khp(open(url), stored: id).0.saved == before)
    }
}
