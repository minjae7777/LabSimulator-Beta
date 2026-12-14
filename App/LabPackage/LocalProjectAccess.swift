// LocalProjectAccess.swift
// 로컬 .labproj의 보안 범위 북마크(부모 폴더)를 만들고 해석한다. 샌드박스에서 패키지 URL에 접근하는 유일한 통로.
#if os(macOS)
import Foundation
import UniformTypeIdentifiers

enum LocalProjectAccess {
    /// Info.plist에 Exported로 선언된 .labproj 패키지 타입. 열기 패널과 Finder 연결이 같은 타입을 쓴다.
    static let projectType = UTType("com.example.labsim.labproject")!

    enum Failure: LocalizedError {
        case notLocal
        var errorDescription: String? { "이 프로젝트는 이 Mac의 프로젝트 파일에 연결되어 있지 않습니다." }
    }

    static func storage(folder: URL, fileName: String) throws -> ProjectStorage {
        .local(bookmark: try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil),
               fileName: fileName)
    }

    /// 보안 범위 접근을 열고 닫는다. 범위가 없는 URL(앱 컨테이너 안 등)이면 start가 false여도 그대로 진행한다.
    static func withAccess<T>(_ folder: URL, _ body: () throws -> T) rethrows -> T {
        let started = folder.startAccessingSecurityScopedResource()
        defer { if started { folder.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    /// 북마크를 풀어 접근 범위 안에서 `body(패키지 URL)`을 실행한다. 북마크가 낡았으면 새 storage를 돌려주니 호출자가 목록에 저장한다.
    static func withPackageURL<T>(_ project: ExperimentProject,
                                  _ body: (URL) throws -> T) throws -> (T, refreshed: ProjectStorage?) {
        guard case .local(let bookmark, let fileName)? = project.storage else { throw Failure.notLocal }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil,
                             bookmarkDataIsStale: &stale)
        return try withAccess(folder) {
            let value = try body(folder.appendingPathComponent(fileName))
            return (value, stale ? try? storage(folder: folder, fileName: fileName) : nil)
        }
    }

    /// 목록 항목이 가리키는 패키지의 정규화 경로와 존재 여부. 북마크가 깨졌으면 ("", false), 로컬 파일 연결이 없는
    /// 항목(옛 앱 내부 프로젝트)이면 ("", true) — `LocalProjectOpenRule`이 이 값을 "다른 곳에 있는 같은 프로젝트"로 다룬다.
    static func location(of project: ExperimentProject) -> (path: String, exists: Bool) {
        guard case .local? = project.storage else { return ("", true) }
        let found = try? withPackageURL(project) { url in
            (path: LocalProjectOpenRule.normalized(url.path), exists: FileManager.default.fileExists(atPath: url.path))
        }
        return found?.0 ?? ("", false)
    }

    /// `<제목>.labproj`. 같은 이름이 있으면 번호를 붙이지 않는다(`PackageIssue.alreadyExists`가 그대로 알린다).
    nonisolated static func fileName(for title: String) -> String {
        let kept = title.unicodeScalars.filter { $0 != "/" && $0 != ":" && !CharacterSet.controlCharacters.contains($0) }
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        func clean(_ text: String) -> String { text.trimmingCharacters(in: trim) }
        var name = clean(String(String.UnicodeScalarView(kept)))
        name = clean(String(name.prefix(80)))
        return (name.isEmpty ? "프로젝트" : name) + ".labproj"
    }
}

/// 이미 있는 .labproj를 열 때 목록과 어떻게 맞출지 정한다. 같은 documentID의 파일 둘이 같은 작업 사본을 공유하면 어긋나므로 함께 열지 않는다.
nonisolated enum LocalProjectOpenRule {
    enum Decision: Equatable { case add, openExisting, relink, refuseOtherLocation }

    /// existingPath: 같은 documentID의 목록 항목이 가리키는 패키지 경로(없으면 nil). existingExists: 그 경로에 파일이 있는가(북마크가 깨졌으면 false).
    static func decide(existingPath: String?, existingExists: Bool, pickedPath: String) -> Decision {
        guard let existingPath else { return .add }
        if normalized(existingPath) == normalized(pickedPath) { return .openExisting }
        return existingExists ? .refuseOtherLocation : .relink
    }

    static func normalized(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        // 없는 파일은 resolvingSymlinksInPath가 /var → /private/var도 풀지 않으므로 부모 폴더를 풀고 이름을 붙인다.
        return url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).resolvingSymlinksInPath().standardizedFileURL.path
    }
}
#endif
