import Foundation
import SwiftData
import Testing
@testable import LabSimulator

@MainActor
@Suite("사용자 기록 모델")
struct LabRecordsTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: ExperimentProgress.self, MeasurementSession.self, Measurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    @Test func storesAndFetchesMeasuredAndSimulated() throws {
        let ctx = try makeContext()
        let s = MeasurementSession(week: 4, title: "KHP 표준화 1차")
        ctx.insert(s)
        let a = try Measurement.userEntered(quantityKey: "naohVolume", trial: 1, value: 23.17, unit: "mL", in: s)
        let b = Measurement(quantityKey: "naohVolume", trial: 1, value: 22.0, unit: "mL", kind: .simulated)
        b.session = s
        ctx.insert(a); ctx.insert(b)
        try ctx.save()
        #expect(try ctx.fetch(FetchDescriptor<LabSimulator.Measurement>()).count == 2)
    }

    @Test func reportExcludesSimulated() throws {
        let ctx = try makeContext()
        let s = MeasurementSession(week: 4, title: "t")
        let m = try Measurement.userEntered(quantityKey: "k", trial: 1, value: 1, unit: "mL", in: s)
        let sim = Measurement(quantityKey: "k", trial: 2, value: 2, unit: "mL", kind: .simulated)
        let calc = Measurement(quantityKey: "c", trial: 1, value: 3, unit: "M", kind: .calculated, derivedFrom: [m.id])
        let unknown = Measurement(quantityKey: "k", trial: 3, value: 4, unit: "mL", kind: .measured)
        unknown.kindRaw = "somethingNew"
        [m, sim, calc, unknown].forEach(ctx.insert)
        let values = ReportBuilder.values(from: [m, sim, calc, unknown])
        #expect(values.map(\.id) == [m.id, calc.id])
        #expect(values.map(\.kind) == [.measured, .calculated])
    }

    @Test func derivedFromSurvivesSave() throws {
        let ctx = try makeContext()
        let ids = [UUID(), UUID()]
        ctx.insert(Measurement(quantityKey: "c", trial: 1, value: 0.1, unit: "M", kind: .calculated, derivedFrom: ids))
        try ctx.save()
        #expect(try ctx.fetch(FetchDescriptor<LabSimulator.Measurement>()).first?.derivedFrom == ids)
    }

    @Test func userEnteredRejectsBadInput() throws {
        let s = MeasurementSession(week: 4, title: "t")
        #expect(throws: Measurement.InputError.self) {
            try Measurement.userEntered(quantityKey: "k", trial: 1, value: .nan, unit: "mL", in: s)
        }
        #expect(throws: Measurement.InputError.self) {
            try Measurement.userEntered(quantityKey: "k", trial: 1, value: .infinity, unit: "mL", in: s)
        }
        #expect(throws: Measurement.InputError.self) {
            try Measurement.userEntered(quantityKey: "k", trial: 0, value: 1, unit: "mL", in: s)
        }
        #expect(throws: Measurement.InputError.self) {
            try Measurement.userEntered(quantityKey: "", trial: 1, value: 1, unit: "mL", in: s)
        }
        #expect(throws: Measurement.InputError.self) {
            try Measurement.userEntered(quantityKey: "k", trial: 1, value: 1, unit: "", in: s)
        }
    }

    @Test func badgeTitles() {
        let titles = SourceKind.allCases.compactMap(\.badgeTitle)
        #expect(titles == ["실험 안내", "참고 자료", "지정값", "라벨", "예시 기록", "문헌", "가정", "앱 기본값"])
        #expect(SourceKind.chemicals.badgeTitle == nil)
    }
}

@MainActor
@Suite("UI 테스트 시드")
struct UITestSeedTests {
    @Test func parsesWeeksIgnoringNoiseAndRange() {
        #expect(UITestSeed.parse("2, 4,10") == [2, 4, 10])
        #expect(UITestSeed.parse("1,2,x,,14,13, 4.5") == [2, 13])
        #expect(UITestSeed.parse(nil).isEmpty)
        #expect(UITestSeed.weeks(["LAB_UI_TEST_BENCH": "record", "LAB_UI_TEST_SEED_WEEKS": "10"]) == [4, 10])
    }

    @Test func insertIsIdempotent() throws {
        let container = try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)
        UITestSeed.insertProgress(weeks: [4], into: ctx)
        UITestSeed.insertProgress(weeks: [4, 5], into: ctx)
        let rows = try ctx.fetch(FetchDescriptor<ExperimentProgress>())
        #expect(rows.map(\.week).sorted() == [4, 5])
        #expect(rows.allSatisfy { $0.scheduledDate == nil && $0.memo.isEmpty })
    }
}
