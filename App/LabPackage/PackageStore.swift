// PackageStore.swift
// .labproj 패키지(폴더) 컨테이너. 앱의 다른 코드는 패키지 폴더를 직접 읽거나 쓰지 않는다.
// Tools/P04/PackageStore.swift에서 옮김(스테이징 + renamex_np 원자적 교체, sidecar flock, O_NOFOLLOW 멤버 읽기).
// 이 파일은 project.json·records.json의 내용을 해석하지 않는다(내용 검증은 PackageFormat).
#if os(macOS)
import Darwin
import Foundation

nonisolated struct PackageContents: Equatable, Sendable {
    let documentID: String
    let files: [String: Data]   // "project.json", "records.json"
    let token: String           // manifest.json 바이트의 SHA-256
}

// ponytail: 부모 폴더에 sidecar 잠금·스테이징이 생긴다(iCloud Drive에서는 동기화 잡음). 동기 I/O — 소형 파일 전제, 큰 파일·미다운로드 iCloud 파일은 3단계 전에 검토.
nonisolated enum PackageStore {
    private static let manifestName = "manifest.json"
    private static let maxMember = 16 * 1024 * 1024
    private static let maxTotal = 32 * 1024 * 1024
    private static let maxManifest = 1024 * 1024

    static func read(_ url: URL) throws -> PackageContents {
        // 읽기 전용 부모에서는 sidecar 잠금을 만들 수 없다. 고정한 디렉터리 fd와 멤버 해시가 불완전한 스냅샷을 거부한다.
        if access(url.deletingLastPathComponent().path, W_OK) != 0 { return try readPackage(url) }
        return try locked(url) { try readPackage(url) }
    }

    /// expected == nil: 새로 만들기(같은 이름이 있으면 실패). expected != nil: 현재 디스크 token과 같을 때만 교체.
    @discardableResult
    static func write(_ files: [String: Data], documentID: String, to url: URL,
                      expected: String?, failStaging: Bool = false) throws -> String {
        guard Set(files.keys) == PackageFormat.memberNames else { throw PackageIssue.invalidMemberSet }
        guard UUID(uuidString: documentID) != nil else { throw PackageIssue.invalidDocumentID }
        var total = 0
        for (name, data) in files {
            guard data.count <= maxMember else { throw PackageIssue.tooLarge(name) }
            total += data.count
        }
        guard total <= maxTotal else { throw PackageIssue.tooLarge("package") }

        return try locked(url) {
            if expected != nil && !isWritable(url) { throw posix("write package") }
            let stage = url.deletingLastPathComponent()
                .appendingPathComponent(".labproj-stage-\(UUID())", isDirectory: true)
            let manifest = PackageManifest(formatVersion: PackageFormat.version, documentID: documentID,
                                           files: files.mapValues(PackageCoding.digest))
            let manifestData = try PackageCoding.encode(manifest)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: stage) }
            try manifestData.write(to: stage.appendingPathComponent(manifestName))
            if failStaging {
                errno = ENOSPC
                throw posix("injected stage write")
            }
            for (name, data) in files { try data.write(to: stage.appendingPathComponent(name)) }
            let token = try readPackage(stage).token
            if let expected, (try? readPackage(url).token) != expected { throw PackageIssue.conflict }
            let flags = expected == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
            guard renamex_np(stage.path, url.path, flags) == 0 else {
                if errno == EEXIST { throw PackageIssue.alreadyExists }
                throw posix("publish package")
            }
            return token
        }
    }

    private static func isWritable(_ url: URL) -> Bool {
        access(url.deletingLastPathComponent().path, W_OK) == 0 && access(url.path, W_OK) == 0
    }

    private static func locked<T>(_ url: URL, operation: () throws -> T) throws -> T {
        // 패키지 교체·프로세스 간 협조에서 같은 inode를 유지하는 sidecar 잠금.
        let lockURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).labproj-lock")
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw posix("open package lock") }
        defer { _ = Darwin.close(fd) }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0 else { throw posix("stat package lock") }
        guard metadata.st_mode & S_IFMT == S_IFREG else { throw PackageIssue.invalidLock }
        while flock(fd, LOCK_EX) != 0 {
            guard errno == EINTR else { throw posix("lock package") }
        }
        return try operation()
    }

    private static func readPackage(_ url: URL) throws -> PackageContents {
        let directory = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw posix("open package directory") }
        defer { _ = Darwin.close(directory) }
        let manifestData = try member(manifestName, in: directory, limit: maxManifest)
        struct Version: Decodable { let formatVersion: Int }
        let version = try PackageCoding.decode(Version.self, manifestData, name: manifestName)
        guard version.formatVersion == PackageFormat.version else {
            throw PackageIssue.unsupportedVersion(version.formatVersion)
        }
        let manifest = try PackageCoding.decode(PackageManifest.self, manifestData, name: manifestName).validated()
        let actual = Set(try FileManager.default
            .contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .map(\.lastPathComponent)).subtracting([manifestName])
        guard actual == PackageFormat.memberNames else { throw PackageIssue.invalidMemberSet }

        var files: [String: Data] = [:]
        var bytes = 0
        for name in manifest.files.keys.sorted() {
            let data = try member(name, in: directory, limit: maxMember)
            bytes += data.count
            guard bytes <= maxTotal else { throw PackageIssue.tooLarge("package") }
            guard PackageCoding.digest(data) == manifest.files[name] else { throw PackageIssue.hashMismatch(name) }
            files[name] = data
        }
        return PackageContents(documentID: manifest.documentID, files: files,
                               token: PackageCoding.digest(manifestData))
    }

    private static func member(_ name: String, in directory: Int32, limit: Int) throws -> Data {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw posix("open \(name)") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var metadata = stat()
        guard fstat(fd, &metadata) == 0 else { throw posix("stat \(name)") }
        guard metadata.st_mode & S_IFMT == S_IFREG else { throw PackageIssue.invalidMember(name) }
        guard metadata.st_size <= limit else { throw PackageIssue.tooLarge(name) }
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit else {
            throw PackageIssue.tooLarge(name)
        }
        return data
    }

    private static func posix(_ operation: String) -> NSError {
        let code = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "\(operation): \(String(cString: strerror(code)))"
        ])
    }
}
#endif
