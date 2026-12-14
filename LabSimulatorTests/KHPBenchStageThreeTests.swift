import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// 3단계: 측정 기록 표와 두 그래프가 같은 실측 원본을 읽는지 확인합니다.
@MainActor
struct KHPBenchStageThreeTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// 정상 예시: 1회 0.5004/0.50/25.30, 2회 0.4987/0.35/25.00, 3회 0.5021/0.20/빈 값.
    private func normal(in container: ModelContainer? = nil, stored: String = "") throws -> (KHPBenchModel, String) {
        let model = KHPBenchModel(container: try container ?? self.container(), mode: .record)
        var id = stored
        model.start(stored: stored) { id = $0 }
        if stored.isEmpty {
            try model.commit([.mass: "0.5004", .initial: "0.50", .final: "25.30"], trial: 1, source: .measured)
            try model.commit([.mass: "0.4987", .initial: "0.35", .final: "25.00"], trial: 2, source: .measured)
            try model.commit([.mass: "0.5021", .initial: "0.20"], trial: 3, source: .measured)
            model.setTrial(3)
        }
        return (model, id)
    }

    private func edit(_ model: KHPBenchModel, _ row: KHPBenchCell.Row, trial: Int, _ text: String) -> Bool {
        model.select(.init(trial: trial, row: row))
        model.beginEdit(replacing: text)
        return model.commitEdit(rows: 1)
    }

    private func text(_ row: KHPBenchCell.Row, _ trial: Int, in model: KHPBenchModel) -> String? {
        KHPBenchOutput.text(row, in: model.measured[trial - 1])
    }

    // MARK: 인수 기준 수치와 한 흐름

    @Test func normalExampleMatchesTheAcceptanceNumbers() throws {
        let (model, _) = try normal()
        let statistics = model.output.statistics
        #expect(text(.concentration, 1, in: model) == "0.09880")
        #expect(text(.concentration, 2, in: model) == "0.09907")
        #expect(text(.consumed, 1, in: model) == "24.80")
        #expect(KHPBenchStatistics.concentrationText(statistics.mean) == "0.09893")
        #expect(KHPBenchStatistics.deviationText(statistics.standardDeviation) == "0.00019")
        #expect(KHPBenchStatistics.fixedText(statistics.rsd) == "0.19")
        #expect(statistics.reportTrials.map(\.number) == [1, 2])
        #expect(model.output.statisticsLine == "평균 0.09893 M, s = 0.00019 M, RSD 0.19 % (n = 2)")
        #expect(model.trialInProgress == 3)
        #expect(model.output.missingNotice(inProgress: model.trialInProgress) == nil)
    }

    @Test func editingAMeasuredCellUpdatesRowsStatisticsAndCharts() throws {
        let (model, _) = try normal()
        #expect(model.output.points.map(\.trial) == [1, 2])
        #expect(model.output.endpoints.map(\.trial) == [1, 2])

        #expect(edit(model, .final, trial: 3, "25.05"))
        #expect(model.draft == nil && model.cellError == nil)
        #expect(model.cell == .init(trial: 3, row: .consumed)) // 저장 후 아래 칸
        #expect(text(.consumed, 3, in: model) == "24.85")
        #expect(text(.concentration, 3, in: model) == "0.09894")
        #expect(model.toast?.text == "3회차 종말 눈금 수정 · 소비 부피 → 농도 → 평균 · 그래프 2개에 반영")

        let output = model.output
        #expect(output.statistics.reportTrials.count == 3)
        #expect(output.points.map(\.trial) == [1, 2, 3])
        #expect(output.endpoints.map { KHPBenchStatistics.fixedText($0.value) } == ["24.80", "24.65", "24.85"])
        #expect(output.band != nil && !output.titrant.simulatedInput)
        #expect(output.statisticsLine.contains("(n = 3)"))

        // 그래프의 점에서 원본으로: 닫히거나 접힌 창도 열어 그 칸을 고릅니다.
        model.close(.table)
        model.reveal(.init(trial: 3, row: .final))
        #expect(model.state(.table).open && !model.state(.table).collapsed)
        #expect(model.cell == .init(trial: 3, row: .final))
        #expect(model.output.formula(for: model.cell!) == "실측 원본 → ƒ 소비 부피 → ƒ 농도 → 평균·s → 그래프 2개")
    }

    // MARK: 입력과 검증

    @Test func invalidInputKeepsTheDraftAndTheStoredValue() throws {
        let (model, _) = try normal()
        let before = model.measured

        #expect(!edit(model, .final, trial: 3, "0.10"))
        #expect(model.cellError == "종말 눈금은 초기 눈금 0.20보다 커야 합니다")
        #expect(model.draft == "0.10" && model.cell == .init(trial: 3, row: .final))
        #expect(!edit(model, .initial, trial: 1, "30"))
        #expect(model.cellError == "초기 눈금은 종말 눈금 25.30보다 작아야 합니다")
        #expect(!edit(model, .mass, trial: 1, "abc"))
        #expect(model.cellError == "숫자만 입력할 수 있습니다")
        #expect(!edit(model, .mass, trial: 1, "0.50045"))
        #expect(model.cellError == "KHP 질량은 소수 4자리까지 읽습니다 (저울 0.0001 g)")
        #expect(!edit(model, .final, trial: 1, "25.305"))
        #expect(model.cellError == "종말 눈금은 소수 2자리까지 읽습니다 (뷰렛 0.01 mL)")
        #expect(!edit(model, .final, trial: 1, "50.01"))
        #expect(model.cellError == "뷰렛 눈금은 0.00–50.00 mL 사이입니다")
        #expect(model.measured == before && !model.saveFailed)

        model.cancelEdit()
        #expect(model.draft == nil && model.cellError == nil)
        // 계산 행은 고르고 식만 봅니다.
        model.select(.init(trial: 1, row: .concentration))
        model.beginEdit(replacing: "1")
        #expect(model.draft == nil)
        #expect(model.output.formula(for: model.cell!) == "= (0.5004 g ÷ 204.22) ÷ (24.80 mL ÷ 1000)")
        #expect(model.output.formula(for: .init(trial: 1, row: .consumed)) == "= 종말 25.30 − 초기 0.50")
    }

    @Test func rangeWarningComesAfterASuccessfulSaveAndHistoryKeepsTheOriginal() throws {
        let (model, _) = try normal()
        #expect(edit(model, .mass, trial: 1, "0.6104"))
        #expect(model.toast?.text == "계획 범위 0.4–0.6 g 밖입니다. 값은 저장했습니다")
        #expect(model.measured[0].readings[.mass] == "0.6104")
        #expect(edit(model, .mass, trial: 1, "0.5140"))

        let trial = model.measured[0]
        #expect(trial.originals[.mass] == "0.5004")
        #expect(trial.edits.filter { $0.field == .mass }.map(\.current) == ["0.5004", "0.6104", "0.5140"])
        #expect(model.output.formula(for: .init(trial: 1, row: .mass))
            == "실측 원본 (원래 0.5004) → ƒ 농도 → 평균·s → 그래프 2개")
        // 빈 값 편집(Backspace)으로 지우면 계산 행도 비워집니다.
        #expect(edit(model, .mass, trial: 1, ""))
        #expect(text(.concentration, 1, in: model) == nil)
        #expect(model.output.formula(for: .init(trial: 1, row: .concentration)) == "KHP 질량과 소비 부피가 있어야 계산합니다")
    }

    @Test func cellMovementStaysInsideTheTable() throws {
        let (model, _) = try normal()
        #expect(model.tableRows == [.mass, .initial, .final, .consumed, .concentration])
        model.select(.init(trial: 1, row: .mass))
        model.moveCell(rows: -1, columns: -1)
        #expect(model.cell == .init(trial: 1, row: .mass))
        model.moveCell(rows: 9, columns: 9)
        #expect(model.cell == .init(trial: 3, row: .concentration))
        model.moveCell(rows: -1, columns: -1)
        #expect(model.cell == .init(trial: 2, row: .consumed))

        // Tab 저장은 오른쪽, ⇧Return 저장은 위로 옮깁니다.
        model.select(.init(trial: 1, row: .initial))
        model.beginEdit()
        #expect(model.draft == "0.50")
        model.draft = "0.60"
        #expect(model.commitEdit(columns: 1))
        #expect(model.cell == .init(trial: 2, row: .initial))
        model.beginEdit(replacing: "0.40")
        #expect(model.commitEdit(rows: -1))
        #expect(model.cell == .init(trial: 2, row: .mass))
        #expect(model.measured[0].readings[.initial] == "0.60" && model.measured[1].readings[.initial] == "0.40")
    }

    // MARK: 제외·누락·모의

    @Test func exclusionAndMissingValuesChangeEveryOutputAtOnce() throws {
        let (model, _) = try normal()
        model.setExcluded(true, trial: 2)
        #expect(model.measured[1].excluded)
        var output = model.output
        #expect(output.statistics.reportTrials.map(\.number) == [1])
        #expect(output.band == nil) // 표본 하나면 평균만
        #expect(output.statisticsLine == "평균 0.09880 M, s = — M, RSD — % (n = 1)")
        #expect(output.points.map(\.trial) == [1])
        #expect(output.endpoints.map(\.trial) == [1, 2]) // 제외 회차도 위치는 보입니다

        model.setExcluded(false, trial: 2)
        #expect(model.output.statistics.reportTrials.count == 2)

        // 2회 질량을 비우면 계산 불가 회차가 됩니다.
        #expect(edit(model, .mass, trial: 2, ""))
        output = model.output
        let notice = try #require(output.missingNotice(inProgress: model.trialInProgress))
        #expect(notice.text == "2회차 KHP 질량 — 농도를 계산할 수 없어 평균은 나머지 회차로만 냅니다")
        #expect(notice.cell == .init(trial: 2, row: .mass))
        #expect(output.statistics.reportTrials.map(\.number) == [1])
        #expect(model.output.statistics.reportTrials.map(\.number) == [1])
    }

    @Test func simulatedRecordsNeverReachMeasuredCellsStatisticsOrExports() throws {
        let (model, _) = try normal()
        model.zoomEntry = "0.20"
        model.applyZoomEntry()
        model.prepare()
        model.recordReading()
        model.zoomEntry = "25.05"
        model.applyZoomEntry()
        model.close(.table)
        model.recordReading()

        #expect(model.simulated[2].readings[.final] == "25.05")
        #expect(model.measured[2].readings[.final] == nil)
        #expect(text(.concentration, 3, in: model) == nil)
        // 모의 종말 기록 뒤 측정 기록 창이 열립니다. 칸은 고르지 않아 ⏎는 계속 눈금 기록입니다.
        #expect(model.state(.table).open && model.cell == nil)

        let mixed = KHPBenchOutput(trials: model.simulated + model.measured)
        #expect(mixed.trials.allSatisfy { $0.source == .measured })
        #expect(mixed.statistics.reportTrials.map(\.number) == [1, 2])
        #expect(mixed.points.count == 2 && mixed.endpoints.count == 2)
    }

    @Test func splitTitrationShowsBothSegmentsAndUsesCumulativeVolume() throws {
        let (model, _) = try normal()
        try model.commit([.initial: "26.10"], trial: 3, source: .measured)
        #expect(!model.saveSplit(intermediate: "49.98", refill: "", trial: 3))
        #expect(model.cellError == "중간 눈금과 재충전 눈금은 함께 적어야 합니다")
        #expect(model.saveSplit(intermediate: "49.98", refill: "0.10", trial: 3))
        #expect(edit(model, .final, trial: 3, "1.07"))

        #expect(model.tableRows.contains(.intermediate) && model.tableRows.contains(.refill))
        #expect(text(.consumed, 3, in: model) == "24.85")
        #expect(model.output.formula(for: .init(trial: 3, row: .consumed))
            == "= (중간 49.98 − 초기 26.10) + (종말 1.07 − 재충전 0.10) = 24.85 mL · 분할 적정")
        #expect(model.output.endpoints.last.map { KHPBenchStatistics.fixedText($0.value) } == "24.85")
        #expect(KHPBenchCell.Row.intermediate.editable == nil)
        #expect(model.saveSplit(intermediate: "", refill: "", trial: 3) == false) // 종말 1.07 ≤ 초기 26.10
        #expect(model.measured[2].readings[.refill] == "0.10")
    }

    // MARK: 곡선과 저장

    @Test func simulatedCurveUsesTheMeasuredMeanOrAMarkedFallback() throws {
        let (model, _) = try normal()
        #expect(model.output.titrant.simulatedInput == false)
        let empty = KHPBenchOutput(trials: [])
        #expect(empty.titrant.molarity == 0.1009 && empty.titrant.simulatedInput)

        let curve = KHPBenchOutput.curve(massG: 0.5021, titrantM: 0.09893)
        #expect(curve.count == 121 && curve.first?.volume == 0 && curve.last?.volume == 30)
        #expect(zip(curve, curve.dropFirst()).allSatisfy { $0.pH < $1.pH })
        #expect(KHPBenchOutput.curve(massG: 0, titrantM: 0.09893).isEmpty) // 누락·범위 밖 입력
        #expect(KHPBenchOutput.markerPH == 8.6)
    }

    @Test func failedStoreSaveKeepsTheEditAndThePreviousValue() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("bench.store")
        func open(allowsSave: Bool) throws -> ModelContainer {
            let schema = Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self])
            return try ModelContainer(for: schema, configurations: [
                ModelConfiguration(url: url, allowsSave: allowsSave, cloudKitDatabase: .none)
            ])
        }

        let id: String
        do { id = try normal(in: try open(allowsSave: true)).1 }

        let (model, _) = try normal(in: try open(allowsSave: false), stored: id)
        let before = model.measured
        #expect(before[0].readings[.mass] == "0.5004") // 다시 열어도 값이 남아 있습니다
        #expect(!edit(model, .final, trial: 3, "25.05"))
        #expect(model.cellError == "저장하지 못했습니다. 이전 값은 그대로입니다")
        #expect(model.saveFailed && model.draft == "25.05")
        model.setExcluded(true, trial: 1)
        #expect(model.toast?.text == "저장하지 못했습니다. 이전 값은 그대로입니다")
        #expect(model.measured == before)
        #expect(try normal(in: try open(allowsSave: true), stored: id).0.measured == before)
    }

    #if DEBUG
    @Test func missingScenarioOpensInAnalysisWithTheThreeOutputWindows() throws {
        let (model, _) = try normal()
        model.load(.missing)
        #expect(model.mode == .analysis && model.banner == .analysis)
        #expect(model.openWindows == [.table, .trend, .ph])
        #expect(model.output.statisticsLine == "평균 0.09880 M, s = — M, RSD — % (n = 1)")
        #expect(model.output.missingNotice(inProgress: model.trialInProgress)?.trial.number == 2)
        #expect(BenchWindowID.exposed.count == 8 && BenchMode.exposed.count == 4 && BenchPreset.exposed.count == 4)
    }
    #endif
}
