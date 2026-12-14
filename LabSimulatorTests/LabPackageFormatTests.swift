import Foundation
import Testing
@testable import LabSimulator

@MainActor
struct LabPackageFormatTests {
    private func measurement(_ id: UUID = UUID(), kind: String = "measured") -> RecordsFile.Measurement {
        .init(id: id, quantityKey: "mass", trial: 1, value: 0.5004, unit: "g", kindRaw: kind,
              recordedAt: 790_000_000.125, note: "n", rawText: "0.5004", valueType: "numeric", textValue: nil,
              isEstimate: false, groupKey: "g1", referenceSource: nil, derivedFrom: [UUID()])
    }

    private func session(_ syncID: UUID = UUID(), measurements: [RecordsFile.Measurement] = []) -> RecordsFile.Session {
        .init(syncID: syncID, week: 4, title: "표준화", createdAt: 790_000_001.5, templateWeek: 4, templateVersion: 2,
              templateData: Data([1, 2, 3]), reagentData: nil, releaseID: UUID(), contentVersion: 3,
              snapshotSource: "bench", resultDigest: "abc", measurements: measurements)
    }

    private func run(_ syncID: UUID = UUID(), kind: String = "simulated") -> RecordsFile.Run {
        .init(syncID: syncID, week: 4, scenarioRaw: "khp-naoh", kindRaw: kind, releaseID: nil, contentVersion: nil,
              engineVersion: 1, conditionsData: Data([9]), errorsData: Data(), endpointML: 20.1,
              userReadingML: 20.05, recordedAt: 790_000_002.75)
    }

    @Test func kindConstantsMatchModel() {
        #expect(PackageFormat.kinds == Set(MeasurementKind.allCases.map(\.rawValue)))
    }

    @Test func recordsRoundTripIsDeterministic() throws {
        let ms = (0..<5).map { _ in measurement() }
        let sessions = [session(measurements: ms), session(), session()]
        let runs = [run(), run(), run()]
        let a = RecordsFile(sessions: sessions, runs: runs)
        let shuffled = RecordsFile(sessions: sessions.reversed().map { var s = $0; s.measurements.reverse(); return s },
                                   runs: runs.reversed())
        let bytes = try a.encoded()
        #expect(try shuffled.encoded() == bytes)
        #expect(try RecordsFile.decode(bytes) == a.canonical())
    }

    @Test func kindRawKeepsThreeValuesAndRejectsOthers() throws {
        let ok = RecordsFile(sessions: [session(measurements: ["measured", "calculated", "simulated"].map { measurement(kind: $0) })],
                             runs: [run(kind: "measured"), run(kind: "calculated"), run(kind: "simulated")])
        let restored = try RecordsFile.decode(ok.encoded())
        #expect(Set(restored.sessions[0].measurements.map(\.kindRaw)) == ["measured", "calculated", "simulated"])
        for bad in ["unknown", ""] {
            #expect(throws: PackageIssue.self) { try RecordsFile(sessions: [session(measurements: [measurement(kind: bad)])], runs: []).encoded() }
            #expect(throws: PackageIssue.self) { try RecordsFile(sessions: [], runs: [run(kind: bad)]).encoded() }
            // 인코딩을 거치지 않은 JSON도 디코딩에서 거부해야 한다.
            let json = try PackageCoding.encode(RecordsFile(sessions: [session(measurements: [measurement(kind: bad)])], runs: []))
            #expect(throws: PackageIssue.self) { try RecordsFile.decode(json) }
        }
    }

    @Test func duplicatesLimitsAndMissingFieldsAreRejected() throws {
        let sid = UUID()
        #expect(throws: PackageIssue.self) { try RecordsFile(sessions: [session(sid), session(sid)], runs: []).validated() }
        #expect(throws: PackageIssue.self) { try RecordsFile(sessions: [], runs: [run(sid), run(sid)]).validated() }
        let mid = UUID()
        #expect(throws: PackageIssue.self) {
            try RecordsFile(sessions: [session(measurements: [measurement(mid), measurement(mid)])], runs: []).validated()
        }
        // 같은 id라도 서로 다른 세션이면 허용
        _ = try RecordsFile(sessions: [session(measurements: [measurement(mid)]), session(measurements: [measurement(mid)])], runs: []).validated()

        let atLimit = RecordsFile(sessions: [], runs: (0..<20_000).map { _ in run() })
        _ = try atLimit.validated()
        let over = RecordsFile(sessions: [], runs: (0..<20_001).map { _ in run() })
        #expect(throws: PackageIssue.self) { try over.validated() }
        let mixed = RecordsFile(sessions: [session(measurements: (0..<19_999).map { _ in measurement() })], runs: [run(), run()])
        #expect(throws: PackageIssue.self) { try mixed.validated() }

        #expect(throws: PackageIssue.self) { try RecordsFile.decode(Data(#"{"sessions":[{"week":1}],"runs":[]}"#.utf8)) }
        #expect(throws: PackageIssue.self) { try RecordsFile.decode(Data(#"{"sessions":[]}"#.utf8)) }
    }

    @Test func projectFileValidation() throws {
        let writer = ProjectFile.Writer(formatVersion: 2, appVersion: "1.0", appBuild: "1", engineVersion: "1",
                                        contentReleaseID: nil, contentVersion: nil)
        func file(title: String = "프로젝트", memo: String = "") -> ProjectFile {
            ProjectFile(title: title, templateWeek: 4, memo: memo, scheduledDate: 790_000_000.5,
                        contentRefs: .init(reagentIDs: ["khp"]), writer: writer)
        }
        #expect(throws: PackageIssue.self) { try file(title: "").encoded() }
        #expect(throws: PackageIssue.self) { try file(title: "  \n ").encoded() }
        #expect(throws: PackageIssue.self) { try file(title: String(repeating: "가", count: 201)).encoded() }
        #expect(throws: PackageIssue.self) { try file(memo: String(repeating: "가", count: 3_334)).encoded() }  // 10,002바이트
        _ = try file(title: String(repeating: "가", count: 200), memo: String(repeating: "a", count: 10_000)).encoded()
        let ok = file(memo: "메모")
        #expect(try ProjectFile.decode(ok.encoded()) == ok)
        #expect(try file().encoded() == file().encoded())
    }

    // 실제 앱이 AppStorage "experimentProjects.v1"에 쓰는 ProjectLibrary 인코딩(1단계 시점, storage·baseline 키 없음).
    private static let legacyLibrary = """
    {"savedProjects":[{"id":"6F1B9D0E-0000-4000-8000-000000000001","title":"원액 검증","templateWeek":4,\
    "memo":"조건 확인","scheduledDate":790000000.5}],\
    "folders":[{"id":"6F1B9D0E-0000-4000-8000-000000000002","name":"표준화"}],\
    "lastOpened":{"catalog-4":790000001}}
    """

    @Test func legacyProjectLibraryStillDecodesAndStorageRoundTrips() throws {
        let experiments = try CatalogLoader.experiments(in: Bundle(for: CatalogBundleAnchor.self)).experiments
        var library = try JSONDecoder().decode(ProjectLibrary.self, from: Data(Self.legacyLibrary.utf8))
        var project = try #require(library.projects(for: experiments, recordedWeeks: []).first { $0.id == "6F1B9D0E-0000-4000-8000-000000000001" })
        #expect(project.storage == nil && project.baseline == nil)
        #expect(project.title == "원액 검증" && project.templateWeek == 4 && project.memo == "조건 확인")
        #expect(project.scheduledDate == Date(timeIntervalSinceReferenceDate: 790_000_000.5))
        #expect(library.folders.first?.name == "표준화")

        let storage = ProjectStorage.local(bookmark: Data([1, 2, 3]), fileName: "시료 A.labproj")
        let baseline = SyncBaseline(token: "t", digest: "d")
        project.storage = storage
        project.baseline = baseline
        library.save(project)
        let restored = try JSONDecoder().decode(ProjectLibrary.self, from: JSONEncoder().encode(library))
        let again = try #require(restored.projects(for: experiments, recordedWeeks: []).first { $0.id == project.id })
        #expect(again.storage == storage && again.baseline == baseline)
        #expect(ExperimentProject(title: "x", templateWeek: 1).storage == nil)
    }
}
