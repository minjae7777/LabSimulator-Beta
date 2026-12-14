#if os(macOS)
import Foundation
import Testing
@testable import LabSimulator

struct LabPackageContainerTests {
    private let id = UUID().uuidString
    private let files = ["project.json": Data("project-1".utf8), "records.json": Data("records-1".utf8)]

    /// 시험마다 새 임시 디렉터리를 만들고 끝나면 지운다.
    private func withSandbox(_ body: (URL, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("labproj-test-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try body(dir, dir.appendingPathComponent("a.labproj", isDirectory: true))
    }

    private func entries(_ dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path)
    }

    private func rewriteManifest(_ url: URL, _ edit: (inout [String: Any]) -> Void) throws {
        let path = url.appendingPathComponent("manifest.json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        edit(&object)
        try JSONSerialization.data(withJSONObject: object).write(to: path)
    }

    @Test func roundTripReturnsSameFilesAndToken() throws {
        try withSandbox { _, url in
            let token = try PackageStore.write(files, documentID: id, to: url, expected: nil)
            let read = try PackageStore.read(url)
            #expect(read.files == files && read.documentID == id && read.token == token)
        }
    }

    @Test func replaceWithReadTokenChangesToken() throws {
        try withSandbox { _, url in
            let first = try PackageStore.write(files, documentID: id, to: url, expected: nil)
            let next = ["project.json": Data("project-2".utf8), "records.json": Data("records-2".utf8)]
            let second = try PackageStore.write(next, documentID: id, to: url, expected: PackageStore.read(url).token)
            let read = try PackageStore.read(url)
            #expect(read.files == next && read.token == second && second != first)
        }
    }

    @Test func corruptManifestIsRejected() throws {
        try withSandbox { _, url in
            try PackageStore.write(files, documentID: id, to: url, expected: nil)
            try Data("{not json".utf8).write(to: url.appendingPathComponent("manifest.json"))
            #expect(throws: PackageIssue.self) { try PackageStore.read(url) }
        }
    }

    @Test func tamperedMemberIsRejected() throws {
        try withSandbox { _, url in
            try PackageStore.write(files, documentID: id, to: url, expected: nil)
            try Data("tampered".utf8).write(to: url.appendingPathComponent("records.json"))
            #expect(throws: PackageIssue.hashMismatch("records.json")) { try PackageStore.read(url) }
        }
    }

    @Test(arguments: [0, 1, 3]) func unsupportedFormatVersionIsRejected(version: Int) throws {
        try withSandbox { _, url in
            try PackageStore.write(files, documentID: id, to: url, expected: nil)
            try rewriteManifest(url) { $0["formatVersion"] = version }
            #expect(throws: PackageIssue.unsupportedVersion(version)) { try PackageStore.read(url) }
        }
    }

    @Test func memberSetMismatchesAreRejected() throws {
        try withSandbox { _, url in
            try PackageStore.write(files, documentID: id, to: url, expected: nil)
            let manifest = url.appendingPathComponent("manifest.json")
            let original = try Data(contentsOf: manifest)

            // 멤버 파일 누락
            let records = url.appendingPathComponent("records.json")
            let saved = try Data(contentsOf: records)
            try FileManager.default.removeItem(at: records)
            #expect(throws: PackageIssue.self) { try PackageStore.read(url) }
            try saved.write(to: records)
            _ = try PackageStore.read(url)

            // manifest files 키 누락
            try rewriteManifest(url) { object in
                var listed = object["files"] as? [String: String] ?? [:]
                listed.removeValue(forKey: "records.json")
                object["files"] = listed
            }
            #expect(throws: PackageIssue.invalidMemberSet) { try PackageStore.read(url) }
            try original.write(to: manifest)

            // 허용되지 않은 키
            try rewriteManifest(url) { object in
                var listed = object["files"] as? [String: String] ?? [:]
                listed["extra.json"] = PackageCoding.digest(Data("x".utf8))
                object["files"] = listed
            }
            #expect(throws: PackageIssue.invalidMemberSet) { try PackageStore.read(url) }
            try original.write(to: manifest)

            // 추가 파일
            try Data("x".utf8).write(to: url.appendingPathComponent("extra.json"))
            #expect(throws: PackageIssue.invalidMemberSet) { try PackageStore.read(url) }
        }
    }

    @Test func staleWriterConflictsAndLeavesFirstResult() throws {
        try withSandbox { _, url in
            let base = try PackageStore.write(files, documentID: id, to: url, expected: nil)
            let first = ["project.json": Data("first".utf8), "records.json": Data("first".utf8)]
            let winner = try PackageStore.write(first, documentID: id, to: url, expected: base)
            let stale = ["project.json": Data("stale".utf8), "records.json": Data("stale".utf8)]
            #expect(throws: PackageIssue.conflict) { try PackageStore.write(stale, documentID: id, to: url, expected: base) }
            let read = try PackageStore.read(url)
            #expect(read.files == first && read.token == winner)
        }
    }

    @Test func newWriteOverExistingNameFailsAndKeepsOriginal() throws {
        try withSandbox { _, url in
            let token = try PackageStore.write(files, documentID: id, to: url, expected: nil)
            let other = ["project.json": Data("other".utf8), "records.json": Data("other".utf8)]
            #expect(throws: PackageIssue.alreadyExists) { try PackageStore.write(other, documentID: id, to: url, expected: nil) }
            let read = try PackageStore.read(url)
            #expect(read.files == files && read.token == token)
        }
    }

    @Test func injectedStagingFailureKeepsOriginalAndCleansStage() throws {
        try withSandbox { dir, url in
            let token = try PackageStore.write(files, documentID: id, to: url, expected: nil)
            let next = ["project.json": Data("n".utf8), "records.json": Data("n".utf8)]
            #expect(throws: (any Error).self) {
                try PackageStore.write(next, documentID: id, to: url, expected: token, failStaging: true)
            }
            #expect(try PackageStore.read(url).token == token)
            #expect(try entries(dir).allSatisfy { !$0.hasPrefix(".labproj-stage-") })
        }
    }

    @Test func readOnlyParentRejectsWriteAndKeepsOriginal() throws {
        try withSandbox { dir, url in
            let token = try PackageStore.write(files, documentID: id, to: url, expected: nil)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
            let next = ["project.json": Data("n".utf8), "records.json": Data("n".utf8)]
            #expect(throws: (any Error).self) { try PackageStore.write(next, documentID: id, to: url, expected: token) }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            let read = try PackageStore.read(url)
            #expect(read.files == files && read.token == token)
            #expect(try entries(dir).allSatisfy { !$0.hasPrefix(".labproj-stage-") })
        }
    }

    @Test func oversizedMemberIsRejected() throws {
        try withSandbox { _, url in
            let big = Data(count: 16 * 1024 * 1024 + 1)
            #expect(throws: PackageIssue.tooLarge("records.json")) {
                try PackageStore.write(["project.json": Data("p".utf8), "records.json": big],
                                       documentID: id, to: url, expected: nil)
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
            try PackageStore.write(files, documentID: id, to: url, expected: nil)
            try big.write(to: url.appendingPathComponent("records.json"))
            #expect(throws: PackageIssue.tooLarge("records.json")) { try PackageStore.read(url) }
        }
    }

    @Test func nonUUIDDocumentIDIsRejectedOnWrite() throws {
        try withSandbox { _, url in
            #expect(throws: PackageIssue.invalidDocumentID) {
                try PackageStore.write(files, documentID: "not-a-uuid", to: url, expected: nil)
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }
}
#endif
