#if os(macOS)
import ChemCore
import Foundation
import Testing
@testable import LabSimulator

@MainActor
struct LocalProjectAccessTests {
    @Test func fileNameRules() {
        #expect(LocalProjectAccess.fileName(for: "KHP 적정") == "KHP 적정.labproj")
        #expect(LocalProjectAccess.fileName(for: "a/b:c") == "abc.labproj")
        #expect(LocalProjectAccess.fileName(for: "a\u{0}b\nc\td") == "abcd.labproj")
        #expect(LocalProjectAccess.fileName(for: "  .이름. ") == "이름.labproj")
        #expect(LocalProjectAccess.fileName(for: "") == "프로젝트.labproj")
        #expect(LocalProjectAccess.fileName(for: "...") == "프로젝트.labproj")
        #expect(LocalProjectAccess.fileName(for: "/:") == "프로젝트.labproj")
        #expect(LocalProjectAccess.fileName(for: String(repeating: "가", count: 81)) == String(repeating: "가", count: 80) + ".labproj")
        // 80자에서 잘린 뒤 끝이 공백·점이면 다시 다듬는다.
        #expect(LocalProjectAccess.fileName(for: String(repeating: "a", count: 79) + " b") == String(repeating: "a", count: 79) + ".labproj")
    }

    @Test func bookmarkRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LocalProjectAccessTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = try LocalProjectAccess.storage(folder: folder, fileName: "A.labproj")
        var project = ExperimentProject(title: "A")
        project.storage = storage
        let (url, refreshed) = try LocalProjectAccess.withPackageURL(project) { $0 }
        #expect(url.lastPathComponent == "A.labproj")
        #expect(url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path)
        #expect(refreshed == nil)
    }

    @Test func nonLocalProjectIsRejected() {
        #expect(throws: LocalProjectAccess.Failure.self) { try LocalProjectAccess.withPackageURL(ExperimentProject()) { $0 } }
        var cloud = ExperimentProject()
        cloud.storage = .cloud
        #expect(throws: LocalProjectAccess.Failure.self) { try LocalProjectAccess.withPackageURL(cloud) { $0 } }
    }

    @Test func currentProjectFromRoute() {
        #expect(LocalProjectNotice.projectID(of: .project("p")) == "p")
        #expect(LocalProjectNotice.projectID(of: .bench("p")) == "p")
        #expect(LocalProjectNotice.projectID(of: .analysis("p")) == "p")
        #expect(LocalProjectNotice.projectID(of: .reagentCabinet) == nil)
        #expect(LocalProjectNotice.projectID(of: .folder(UUID())) == nil)
        #expect(LocalProjectNotice.projectID(of: nil) == nil)
    }

    @Test func noticeText() {
        let engine = ChemCore.engineVersion
        let complete = ProjectContentResolver.Report(missingTemplateWeek: nil, missingReagentIDs: [])
        #expect(LocalProjectNotice.make(projectID: "p", missing: complete, writerEngine: engine, changedResults: 0) == nil)

        let missing = ProjectContentResolver.Report(missingTemplateWeek: 20, missingReagentIDs: ["x", "y"])
        let locked = LocalProjectNotice.make(projectID: "p", missing: missing, writerEngine: engine, changedResults: 0)
        #expect(locked?.locked == true)
        #expect(locked?.lines.count == 3)
        #expect(locked?.lines[0].contains("없는 실험 유형") == true)
        #expect(locked?.lines[1].contains("x, y") == true)
        #expect(locked?.lines[2].contains("앱을 업데이트한 뒤 여세요") == true)

        let other = LocalProjectNotice.make(projectID: "p", missing: complete, writerEngine: "9.9.9", changedResults: 2)
        #expect(other?.locked == false)
        #expect(other?.lines == ["이 파일은 다른 버전(엔진 9.9.9)에서 저장되어 계산 결과가 달라질 수 있습니다.",
                                 "분석 세션 2개의 계산 결과가 저장 당시와 다릅니다."])
    }

    @Test func openRuleDecisions() {
        typealias Rule = LocalProjectOpenRule
        #expect(Rule.decide(existingPath: nil, existingExists: false, pickedPath: "/a/x.labproj") == .add)
        #expect(Rule.decide(existingPath: "/a/x.labproj", existingExists: true, pickedPath: "/a/x.labproj") == .openExisting)
        #expect(Rule.decide(existingPath: "/a/x.labproj", existingExists: false, pickedPath: "/a/x.labproj") == .openExisting)
        #expect(Rule.decide(existingPath: "/a/x.labproj", existingExists: false, pickedPath: "/b/x.labproj") == .relink)
        #expect(Rule.decide(existingPath: "", existingExists: false, pickedPath: "/b/x.labproj") == .relink)
        #expect(Rule.decide(existingPath: "/a/x.labproj", existingExists: true, pickedPath: "/b/x.labproj") == .refuseOtherLocation)
        #expect(Rule.decide(existingPath: "", existingExists: true, pickedPath: "/b/x.labproj") == .refuseOtherLocation)
    }

    @Test func openRuleNormalizesPaths() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OpenRule-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("real"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appendingPathComponent("real"))
        let real = dir.appendingPathComponent("real/x.labproj").path
        #expect(LocalProjectOpenRule.decide(existingPath: real, existingExists: true,
                                            pickedPath: link.appendingPathComponent("x.labproj").path) == .openExisting)
        #expect(LocalProjectOpenRule.decide(existingPath: real, existingExists: true,
                                            pickedPath: dir.path + "/real/../real/./x.labproj") == .openExisting)
    }

    @Test func locationOfProject() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Location-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var project = ExperimentProject(title: "A")
        #expect(LocalProjectAccess.location(of: project) == ("", true))
        project.storage = try LocalProjectAccess.storage(folder: folder, fileName: "A.labproj")
        var place = LocalProjectAccess.location(of: project)
        #expect(place.path == LocalProjectOpenRule.normalized(folder.appendingPathComponent("A.labproj").path) && !place.exists)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("A.labproj"), withIntermediateDirectories: false)
        place = LocalProjectAccess.location(of: project)
        #expect(place.exists)
        project.storage = .local(bookmark: Data([1, 2, 3]), fileName: "A.labproj")
        #expect(LocalProjectAccess.location(of: project) == ("", false))
    }
}
#endif
