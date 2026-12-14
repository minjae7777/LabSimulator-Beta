import Foundation
import Testing
@testable import LabSimulator

struct ProjectSyncStateTests {
    private let base = SyncBaseline(token: "T", digest: "S")

    private func decide(file token: String = "T", baseline: SyncBaseline?, local: String = "S", hasLocal: Bool = true,
                        fileDigest: String = "F") -> ProjectSyncAction {
        ProjectSyncState.decide(fileToken: token, fileDigest: fileDigest, baseline: baseline, localDigest: local, hasLocal: hasLocal)
    }

    @Test func decisionTable() {
        #expect(decide(baseline: nil, hasLocal: false) == .adoptFile)                  // 0, 이 Mac에서 처음 엶
        // 기록이 없어도 baseline이 있으면 규칙표를 따른다(저장하지 않은 이름·메모 변경을 지키기 위해).
        #expect(decide(baseline: base, local: "A", hasLocal: false) == .dirty)
        #expect(decide(file: "T2", baseline: base, hasLocal: false) == .adoptFile)
        #expect(decide(baseline: base) == .clean)                                      // 1
        #expect(decide(baseline: base, local: "A") == .dirty)                          // 2
        #expect(decide(file: "T2", baseline: base) == .adoptFile)                      // 3
        #expect(decide(file: "T2", baseline: base, local: "A") == .conflict)           // 4
        #expect(decide(baseline: nil, local: "F") == .clean)                           // baseline 없음, 내용 같음
        #expect(decide(baseline: nil, local: "A") == .conflict)                        // baseline 없음, 내용 다름
    }

    private func meta(title: String = "제목", memo: String = "메모", date: Double? = 5, week: Int? = 4,
                      reagents: [String] = ["khp"], app: String = "1.0") -> ProjectFile {
        ProjectFile(title: title, templateWeek: week, memo: memo, scheduledDate: date, contentRefs: .init(reagentIDs: reagents),
                    writer: .init(formatVersion: 2, appVersion: app, appBuild: "1", engineVersion: "0.1.0", contentReleaseID: nil, contentVersion: nil))
    }

    private func records(value: Double = 1, digest: String? = nil, source: String? = nil) -> RecordsFile {
        let measurement = RecordsFile.Measurement(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, quantityKey: "k", trial: 1, value: value, unit: "g",
            kindRaw: "measured", recordedAt: 3, note: "", rawText: "", valueType: "numeric", textValue: nil, isEstimate: false,
            groupKey: nil, referenceSource: nil, derivedFrom: [])
        let session = RecordsFile.Session(
            syncID: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!, week: 4, title: "s", createdAt: 2, templateWeek: 4,
            templateVersion: 1, templateData: Data([1]), reagentData: Data([2]), releaseID: nil, contentVersion: nil,
            snapshotSource: source, resultDigest: digest, measurements: [measurement])
        return RecordsFile(sessions: [session], runs: [])
    }

    private func digest(_ meta: ProjectFile, _ records: RecordsFile) throws -> String {
        try ProjectSyncState.digest(meta: meta, records: records)
    }

    @Test func digestReactsOnlyToContent() throws {
        let reference = try digest(meta(), records())
        #expect(try digest(meta(), records()) == reference)
        #expect(try digest(meta(), records(value: 2)) != reference)
        #expect(try digest(meta(title: "다른"), records()) != reference)
        #expect(try digest(meta(memo: "다른"), records()) != reference)
        #expect(try digest(meta(date: 6), records()) != reference)
        #expect(try digest(meta(date: nil), records()) != reference)
        // writer·contentRefs·resultDigest·snapshotSource는 dirty 판정에 영향이 없다.
        #expect(try digest(meta(reagents: [], app: "9.9"), records()) == reference)
        #expect(try digest(meta(), records(digest: "abc", source: "bundled")) == reference)
    }

    @Test func resolverReportsMissingContent() throws {
        let experiments = try CatalogLoader.experiments(in: AnalysisFixtures.bundle).experiments
        let reagents = try CatalogLoader.reagents(in: AnalysisFixtures.bundle).reagents
        let ids = ProjectContentResolver.reagentIDs(templateWeek: 4, experiments: experiments)
        #expect(!ids.isEmpty && ids == ids.sorted())
        #expect(ProjectContentResolver.reagentIDs(templateWeek: nil, experiments: experiments).isEmpty)
        #expect(ProjectContentResolver.reagentIDs(templateWeek: 999, experiments: experiments).isEmpty)

        let complete = ProjectContentResolver.check(meta(reagents: ids), experiments: experiments, reagents: reagents)
        #expect(complete.isComplete)
        let partial = ProjectContentResolver.check(meta(reagents: ids + ["없는-시약"]), experiments: experiments, reagents: reagents)
        #expect(partial == .init(missingTemplateWeek: nil, missingReagentIDs: ["없는-시약"]))
        let noTemplate = ProjectContentResolver.check(meta(week: 999, reagents: []), experiments: experiments, reagents: reagents)
        #expect(noTemplate.missingTemplateWeek == 999 && !noTemplate.isComplete)
        #expect(ProjectContentResolver.check(meta(week: nil, reagents: []), experiments: experiments, reagents: []).isComplete)
        let none = ProjectContentResolver.check(meta(reagents: ids), experiments: experiments, reagents: [])
        #expect(none.missingReagentIDs == ids.sorted())
    }
}
