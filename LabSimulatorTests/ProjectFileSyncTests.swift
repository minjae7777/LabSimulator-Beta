#if os(macOS)
import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// 2c: 파일 ↔ 작업 사본 종단 시험. 컨테이너를 "Mac"으로 본다.
@MainActor
struct ProjectFileSyncTests {
    private let id = UUID().uuidString

    private func catalog() throws -> ProjectFileSync.Catalog {
        .init(experiments: try CatalogLoader.experiments(in: AnalysisFixtures.bundle).experiments,
              reagents: try ProjectFixtures.reagents(),
              templates: try AnalysisTemplateCatalog.load(in: AnalysisFixtures.bundle).templates)
    }

    private func project(_ id: String? = nil) -> ExperimentProject {
        ExperimentProject(id: id ?? self.id, title: "내 프로젝트", templateWeek: 4, memo: "메모")
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("labproj-sync-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func export(_ container: ModelContainer, _ projectID: String? = nil) throws -> RecordsFile {
        try ProjectRecords.export(projectID: projectID ?? id, in: ModelContext(container))
    }

    /// 새 컨테이너에서 파일을 연다(다른 Mac 모사). baseline 없는 같은 프로젝트 항목.
    private func openElsewhere(_ url: URL, _ cat: ProjectFileSync.Catalog) throws -> (ModelContainer, ProjectFileSync.Opened) {
        let container = try ProjectFixtures.container()
        return (container, try ProjectFileSync.open(project(), at: url, catalog: cat, in: ModelContext(container)))
    }

    private func edit(_ container: ModelContainer, naoh: String = "21") throws {
        let context = ModelContext(container)
        try ProjectFixtures.analysisSession(id, title: "추가 \(naoh)", naoh: naoh, in: context)
    }

    @Test func createSaveAndRestoreFromFileAlone() throws {
        try withDirectory { dir in
            let url = dir.appendingPathComponent("a.labproj")
            let cat = try catalog()
            let container = try ProjectFixtures.container()
            try ProjectFixtures.fill(container, project: id)
            var current = try ProjectFileSync.create(project(), at: url, catalog: cat, in: ModelContext(container))
            #expect(current.baseline != nil)
            #expect(try !ProjectFileSync.isDirty(current, in: ModelContext(container)))
            try edit(container)
            #expect(try ProjectFileSync.isDirty(current, in: ModelContext(container)))
            current = try ProjectFileSync.save(current, at: url, catalog: cat, in: ModelContext(container))
            #expect(try !ProjectFileSync.isDirty(current, in: ModelContext(container)))

            let (other, opened) = try openElsewhere(url, cat)
            #expect(opened.action == .adoptFile && opened.missing.isComplete && opened.changedResults.isEmpty)
            #expect(opened.project.title == "내 프로젝트" && opened.project.baseline == current.baseline)
            #expect(try export(other).encoded() == export(container).encoded())
            #expect(try !ProjectFileSync.isDirty(opened.project, in: ModelContext(other)))
            #expect(opened.writer.formatVersion == 2 && opened.writer.engineVersion == "0.1.0")
        }
    }

    @Test func inspectAndAddFlowOpensFileInEmptyContainer() throws {
        try withDirectory { dir in
            let url = dir.appendingPathComponent("a.labproj")
            let cat = try catalog()
            let container = try ProjectFixtures.container()
            try ProjectFixtures.fill(container, project: id)
            let created = try ProjectFileSync.create(project(), at: url, catalog: cat, in: ModelContext(container))

            let info = try ProjectFileSync.inspect(url)
            #expect(info.documentID == id && info.title == "내 프로젝트")
            // 열기 흐름의 add: 목록 항목만 만들고 baseline은 nil. 작업 사본은 진입 시 파일에서 채택한다.
            let other = try ProjectFixtures.container()
            let added = ExperimentProject(id: info.documentID, title: info.title)
            let opened = try ProjectFileSync.open(added, at: url, catalog: cat, in: ModelContext(other))
            #expect(opened.action == .adoptFile && opened.project.baseline == created.baseline)
            #expect(opened.project.templateWeek == 4 && opened.project.memo == "메모")
            #expect(try export(other).encoded() == export(container).encoded())
        }
    }

    @Test func inspectRefusesDamagedAndForeignVersionPackages() throws {
        try withDirectory { dir in
            let url = dir.appendingPathComponent("a.labproj")
            let container = try ProjectFixtures.container()
            _ = try ProjectFileSync.create(project(), at: url, catalog: try catalog(), in: ModelContext(container))
            let manifest = url.appendingPathComponent("manifest.json")
            let good = try Data(contentsOf: manifest)
            try Data("{\"formatVersion\":99}".utf8).write(to: manifest)
            #expect(throws: PackageIssue.self) { try ProjectFileSync.inspect(url) }
            try good.write(to: manifest)
            _ = try ProjectFileSync.inspect(url)
            try Data("broken".utf8).write(to: url.appendingPathComponent("records.json"))
            #expect(throws: (any Error).self) { try ProjectFileSync.inspect(url) }
            #expect(throws: (any Error).self) { try ProjectFileSync.inspect(dir.appendingPathComponent("none.labproj")) }
        }
    }

    @Test func dirtyAdoptAndConflictFlows() throws {
        try withDirectory { dir in
            let url = dir.appendingPathComponent("a.labproj")
            let copyURL = dir.appendingPathComponent("copy.labproj")
            let cat = try catalog()
            let a = try ProjectFixtures.container()
            try ProjectFixtures.fill(a, project: id)
            var pa = try ProjectFileSync.create(project(), at: url, catalog: cat, in: ModelContext(a))

            // 1: clean
            var opened = try ProjectFileSync.open(pa, at: url, catalog: cat, in: ModelContext(a))
            #expect(opened.action == .clean)
            // 2: 파일 불변 + 로컬 변경 -> dirty, 작업 사본 유지
            try edit(a, naoh: "20")
            let localEdit = try export(a)
            opened = try ProjectFileSync.open(pa, at: url, catalog: cat, in: ModelContext(a))
            #expect(opened.action == .dirty && opened.project.baseline == pa.baseline)
            #expect(try export(a).encoded() == localEdit.encoded())
            pa = try ProjectFileSync.save(pa, at: url, catalog: cat, in: ModelContext(a))

            // 3: 다른 Mac이 저장해 파일만 바뀜 -> adoptFile
            let (b, first) = try openElsewhere(url, cat)
            try edit(b, naoh: "19")
            let pb = try ProjectFileSync.save(first.project, at: url, catalog: cat, in: ModelContext(b))
            opened = try ProjectFileSync.open(pa, at: url, catalog: cat, in: ModelContext(a))
            #expect(opened.action == .adoptFile && opened.project.baseline == pb.baseline)
            #expect(try export(a).encoded() == export(b).encoded())
            pa = opened.project

            // 4: 양쪽 변경 -> conflict, 양쪽 불변
            try edit(a, naoh: "18")
            let mine = try export(a)
            try edit(b, naoh: "17")
            let pb2 = try ProjectFileSync.save(pb, at: url, catalog: cat, in: ModelContext(b))
            opened = try ProjectFileSync.open(pa, at: url, catalog: cat, in: ModelContext(a))
            #expect(opened.action == .conflict && opened.project.baseline == pa.baseline)
            #expect(try export(a).encoded() == mine.encoded())
            #expect(try PackageStore.read(url).token == pb2.baseline?.token)

            // 해결 2: 사본 보존
            let copy = try ProjectFileSync.saveCopy(of: pa, title: "내 수정안", at: copyURL, catalog: cat, in: ModelContext(a))
            #expect(copy.id != id && copy.title == "내 수정안" && copy.baseline != nil)
            #expect(try export(a).encoded() == mine.encoded())
            let c = try ProjectFixtures.container()
            let restored = try ProjectFileSync.open(ExperimentProject(id: copy.id, title: "x"), at: copyURL, catalog: cat, in: ModelContext(c))
            #expect(restored.action == .adoptFile && restored.project.title == "내 수정안")
            func values(_ records: RecordsFile) -> [String] {
                records.sessions.flatMap { $0.measurements.map { "\($0.quantityKey)\($0.trial)=\($0.value)\($0.kindRaw)" } }.sorted()
            }
            #expect(try values(export(c, copy.id)) == values(mine))
            #expect(try Set(export(c, copy.id).sessions.map(\.syncID)).isDisjoint(with: mine.sessions.map(\.syncID)))
            #expect(try ProjectRecords.hasLocal(projectID: id, in: ModelContext(a)))

            // 해결 1: 파일 사용
            opened = try ProjectFileSync.adoptFile(pa, at: url, catalog: cat, in: ModelContext(a))
            #expect(opened.action == .adoptFile && opened.project.baseline == pb2.baseline)
            #expect(try export(a).encoded() == export(b).encoded())
        }
    }

    @Test func staleSaveIsRejectedWithoutTouchingFile() throws {
        try withDirectory { dir in
            let url = dir.appendingPathComponent("a.labproj")
            let cat = try catalog()
            let a = try ProjectFixtures.container()
            try ProjectFixtures.fill(a, project: id)
            let pa = try ProjectFileSync.create(project(), at: url, catalog: cat, in: ModelContext(a))
            let (b, first) = try openElsewhere(url, cat)
            try edit(b)
            let pb = try ProjectFileSync.save(first.project, at: url, catalog: cat, in: ModelContext(b))
            try edit(a, naoh: "16")
            #expect(throws: PackageIssue.conflict) { try ProjectFileSync.save(pa, at: url, catalog: cat, in: ModelContext(a)) }
            #expect(try PackageStore.read(url).token == pb.baseline?.token)
            #expect(throws: PackageIssue.conflict) { // baseline 없는 항목도 덮어쓰지 않는다
                try ProjectFileSync.save(project(), at: url, catalog: cat, in: ModelContext(a))
            }
        }
    }

    @Test func foreignFileAndNonUUIDIDsAreRefused() throws {
        try withDirectory { dir in
            let url = dir.appendingPathComponent("a.labproj")
            let cat = try catalog()
            let a = try ProjectFixtures.container()
            try ProjectFixtures.fill(a, project: id)
            _ = try ProjectFileSync.create(project(), at: url, catalog: cat, in: ModelContext(a))
            let otherID = UUID().uuidString
            let b = try ProjectFixtures.container()
            try ProjectFixtures.fill(b, project: otherID)
            let before = try export(b, otherID)
            #expect(throws: PackageIssue.invalidDocumentID) { try ProjectFileSync.open(project(otherID), at: url, catalog: cat, in: ModelContext(b)) }
            #expect(try export(b, otherID).encoded() == before.encoded())
            #expect(throws: PackageIssue.invalidDocumentID) {
                try ProjectFileSync.create(project("catalog-4"), at: dir.appendingPathComponent("b.labproj"), catalog: cat, in: ModelContext(a))
            }
            #expect(throws: PackageIssue.alreadyExists) { try ProjectFileSync.create(project(), at: url, catalog: cat, in: ModelContext(a)) }
        }
    }

    @Test func resultDigestsAreWrittenAndVerified() throws {
        try withDirectory { dir in
            let url = dir.appendingPathComponent("a.labproj")
            let cat = try catalog()
            let a = try ProjectFixtures.container()
            try ProjectFixtures.fill(a, project: id)
            let pa = try ProjectFileSync.create(project(), at: url, catalog: cat, in: ModelContext(a))
            let contents = try PackageStore.read(url)
            var records = try RecordsFile.decode(try #require(contents.files["records.json"]))
            let analysis = records.sessions.filter { $0.templateVersion != -1 }
            #expect(analysis.count == 1 && analysis.allSatisfy { $0.resultDigest?.count == 64 })
            #expect(records.sessions.filter { $0.templateVersion == -1 }.allSatisfy { $0.resultDigest == nil })
            #expect(try ProjectFileSync.open(pa, at: url, catalog: cat, in: ModelContext(a)).changedResults.isEmpty)
            #expect(try openElsewhere(url, cat).1.changedResults.isEmpty)

            // 파일의 digest를 바꿔 두면(= 다른 계산 결과가 저장돼 있었다면) 그 세션이 잡힌다. 열기는 막지 않는다.
            let index = try #require(records.sessions.firstIndex { $0.resultDigest != nil })
            records.sessions[index].resultDigest = String(repeating: "0", count: 64)
            let tampered = try PackageStore.write(["project.json": try #require(contents.files["project.json"]), "records.json": records.encoded()],
                                                  documentID: id, to: url, expected: contents.token)
            let (_, opened) = try openElsewhere(url, cat)
            #expect(opened.action == .adoptFile && opened.changedResults == [records.sessions[index].syncID])
            #expect(opened.project.baseline?.token == tampered)
        }
    }
}
#endif
