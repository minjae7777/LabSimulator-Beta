import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import LabSimulator

/// 4단계: iPhone 현장 기록의 키패드·저장·재열기.
@MainActor
struct KHPFieldLogTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func log(in container: ModelContainer, stored: String = "") -> (KHPFieldLog, String) {
        let log = KHPFieldLog(container: container)
        var id = stored
        log.start(stored: stored) { id = $0 }
        return (log, id)
    }

    private func enter(_ text: String, in log: KHPFieldLog) {
        text.forEach(log.press)
    }

    @Test func keypadLimitsLengthAndDecimalPoint() throws {
        let (log, _) = log(in: try container())
        enter("0.5.0.04", in: log)
        #expect(log.draft == "0.5004") // 소수점은 한 번만
        enter("99999", in: log)
        #expect(log.draft == "0.50049" && log.draft.count == KHPFieldLog.maxLength)
        log.press("a")
        log.erase()
        log.erase()
        #expect(log.draft == "0.500" && log.typing)
    }

    @Test func savingMovesToTheNextFieldAndStaysOnFinal() throws {
        let (log, _) = log(in: try container())
        #expect(log.field == .mass && log.stored(.mass) == nil)
        enter("0.5004", in: log)
        #expect(log.save())
        #expect(log.field == .initial && log.draft.isEmpty && !log.typing)
        #expect(log.notice?.text == "1회 저장됨" && log.savedAt != nil)
        enter("0.50", in: log)
        #expect(log.save() && log.field == .final)
        enter("25.30", in: log)
        #expect(log.save() && log.field == .final) // 종말에서 머뭅니다
        #expect(log.current.readings == [.mass: "0.5004", .initial: "0.50", .final: "25.30"])
        #expect(KHPBenchStatistics.concentrationText(log.current.concentration) == "0.09880")
        #expect(log.current.source == .measured)

        log.select(trial: 2)
        #expect(log.trial == 2 && log.field == .mass && log.stored(.mass) == nil)
        enter("0.7", in: log)
        #expect(log.save())
        #expect(log.notice?.text == "계획 범위 0.4–0.6 g 밖입니다. 값은 저장했습니다")
    }

    @Test func invalidInputKeepsTheFieldTheDraftAndTheStoredValue() throws {
        let (log, _) = log(in: try container())
        enter("0.5004", in: log); log.save()
        enter("0.50", in: log); log.save()
        enter("0.40", in: log)
        #expect(!log.save())
        #expect(log.error == "종말 눈금은 초기 눈금 0.50보다 커야 합니다")
        #expect(log.field == .final && log.draft == "0.40" && log.stored(.final) == nil)
        (0..<4).forEach { _ in log.erase() }
        enter("50.01", in: log)
        #expect(!log.save() && log.error == "뷰렛 눈금은 0.00–50.00 mL 사이입니다")
        (0..<5).forEach { _ in log.erase() }
        enter("25.305", in: log)
        #expect(!log.save() && log.error == "종말 눈금은 소수 2자리까지 읽습니다 (뷰렛 0.01 mL)")
        log.erase()
        #expect(log.save() && log.stored(.final) == "25.30" && log.error == nil)
    }

    @Test func emptySaveDoesNotEraseUnlessTheValueWasEditedAway() throws {
        let (log, _) = log(in: try container())
        enter("0.5004", in: log); log.save()
        log.select(.mass)
        #expect(!log.save()) // 입력 없이 저장을 눌러도 값이 지워지지 않습니다
        #expect(log.error == "입력한 값이 없습니다" && log.stored(.mass) == "0.5004")
        log.erase() // 저장된 값을 불러와 고칩니다
        #expect(log.draft == "0.5004" && log.typing)
        (0..<6).forEach { _ in log.erase() }
        #expect(log.draft.isEmpty)
        #expect(log.save() && log.stored(.mass) == nil && log.notice?.text == "1회 값을 지웠습니다")
        #expect(log.current.originals[.mass] == "0.5004") // 최초값과 이력은 남습니다
    }

    @Test func reopeningTheStoreRestoresTrialsAndSharesTheBenchSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("field.store")
        func open(allowsSave: Bool = true) throws -> ModelContainer {
            let schema = Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self])
            return try ModelContainer(for: schema, configurations: [
                ModelConfiguration(url: url, allowsSave: allowsSave, cloudKitDatabase: .none)
            ])
        }

        let id: String
        do {
            let (log, stored) = log(in: try open())
            id = stored
            log.select(trial: 2)
            enter("0.4987", in: log); log.save()
            enter("0.35", in: log); log.save()
        }
        // 앱을 다시 연 것처럼 저장소를 새로 열면 회차와 값이 그대로입니다.
        let (reopened, same) = log(in: try open(), stored: id)
        #expect(same == id)
        #expect(reopened.trials[1].readings == [.mass: "0.4987", .initial: "0.35"])
        // 같은 세션을 실험대 모델로 열면 측정 기록 표에 같은 실측값이 보입니다.
        let bench = KHPBenchModel(container: try open(), mode: .record)
        bench.start(stored: id) { _ in }
        #expect(bench.measured[1].readings[.mass] == "0.4987")

        // 쓰기 불가 저장소: 오류를 보이고 입력과 이전 값을 유지합니다.
        let (locked, _) = log(in: try open(allowsSave: false), stored: id)
        locked.select(trial: 2)
        locked.select(.final)
        enter("25.00", in: locked)
        #expect(!locked.save())
        #expect(locked.error == "저장하지 못했습니다. 이전 값은 그대로입니다")
        #expect(locked.draft == "25.00" && locked.stored(.final) == nil)
    }
}
