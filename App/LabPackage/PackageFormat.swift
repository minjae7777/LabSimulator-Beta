// PackageFormat.swift
// .labproj 형식 v2의 Codable 모델과 검증(fail-closed). SwiftData·UI에 의존하지 않는다.
// records.json은 MeasurementSession/Measurement(App/Data/LabRecords.swift)와 SimulationRun(App/Simulator/SimulationRun.swift)을
// 손실 없이 옮긴다. projectID는 쓰지 않는다(파일 안의 기록은 모두 그 프로젝트의 것).

import Foundation

nonisolated enum PackageFormat {
    static let version = 2
    static let projectName = "project.json"
    static let recordsName = "records.json"
    static let memberNames: Set<String> = [projectName, recordsName]
    /// MeasurementKind의 rawValue와 같아야 한다(시험이 대조). nonisolated에서 MainActor 열거형을 읽지 않으려고 복제.
    static let kinds: Set<String> = ["measured", "calculated", "simulated"]
    static let maxRecords = 20_000
}

nonisolated struct PackageManifest: Codable, Equatable, Sendable {
    var formatVersion: Int
    var documentID: String
    var files: [String: String]

    @discardableResult
    func validated() throws -> Self {
        guard formatVersion == PackageFormat.version else { throw PackageIssue.unsupportedVersion(formatVersion) }
        guard UUID(uuidString: documentID) != nil else { throw PackageIssue.invalidDocumentID }
        guard Set(files.keys) == PackageFormat.memberNames else { throw PackageIssue.invalidMemberSet }
        return self
    }
}

nonisolated struct ProjectFile: Codable, Equatable, Sendable {
    nonisolated struct ContentRefs: Codable, Equatable, Sendable {
        var reagentIDs: [String]
    }

    nonisolated struct Writer: Codable, Equatable, Sendable {
        var formatVersion: Int
        var appVersion: String
        var appBuild: String
        var engineVersion: String
        var contentReleaseID: String?
        var contentVersion: Int?
    }

    var title: String
    var templateWeek: Int?
    var memo: String
    var scheduledDate: Double?   // timeIntervalSinceReferenceDate
    var contentRefs: ContentRefs
    var writer: Writer

    @discardableResult
    func validated() throws -> Self {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(trimmed.count) else { throw PackageIssue.invalidContent("제목은 1~200자여야 합니다.") }
        guard memo.utf8.count <= 10_000 else { throw PackageIssue.invalidContent("메모가 10,000바이트를 넘습니다.") }
        return self
    }

    static func decode(_ data: Data) throws -> Self {
        try PackageCoding.decode(Self.self, data, name: PackageFormat.projectName).validated()
    }

    func encoded() throws -> Data {
        try PackageCoding.encode(validated())
    }
}

nonisolated struct RecordsFile: Codable, Equatable, Sendable {
    nonisolated struct Measurement: Codable, Equatable, Sendable {
        var id: UUID
        var quantityKey: String
        var trial: Int
        var value: Double
        var unit: String
        var kindRaw: String
        var recordedAt: Double
        var note: String
        var rawText: String
        var valueType: String
        var textValue: String?
        var isEstimate: Bool
        var groupKey: String?
        var referenceSource: String?
        var derivedFrom: [UUID]
    }

    nonisolated struct Session: Codable, Equatable, Sendable {
        var syncID: UUID
        var week: Int
        var title: String
        var createdAt: Double
        var templateWeek: Int?
        var templateVersion: Int?
        var templateData: Data?
        var reagentData: Data?
        var releaseID: UUID?
        var contentVersion: Int?
        var snapshotSource: String?
        var resultDigest: String?
        var measurements: [Measurement]
    }

    nonisolated struct Run: Codable, Equatable, Sendable {
        var syncID: UUID
        var week: Int
        var scenarioRaw: String
        var kindRaw: String
        var releaseID: UUID?
        var contentVersion: Int?
        var engineVersion: Int?
        var conditionsData: Data
        var errorsData: Data
        var endpointML: Double
        var userReadingML: Double
        var recordedAt: Double
    }

    var sessions: [Session]
    var runs: [Run]

    @discardableResult
    func validated() throws -> Self {
        var total = sessions.count + runs.count
        for session in sessions {
            total += session.measurements.count
            guard Set(session.measurements.map(\.id)).count == session.measurements.count else {
                throw PackageIssue.invalidContent("측정 id 중복")
            }
            guard session.measurements.allSatisfy({ PackageFormat.kinds.contains($0.kindRaw) }) else {
                throw PackageIssue.invalidContent("알 수 없는 측정 종류")
            }
        }
        guard total <= PackageFormat.maxRecords else { throw PackageIssue.invalidContent("기록 수가 상한을 넘습니다.") }
        guard Set(sessions.map(\.syncID)).count == sessions.count else { throw PackageIssue.invalidContent("세션 syncID 중복") }
        guard Set(runs.map(\.syncID)).count == runs.count else { throw PackageIssue.invalidContent("실행 syncID 중복") }
        guard runs.allSatisfy({ PackageFormat.kinds.contains($0.kindRaw) }) else {
            throw PackageIssue.invalidContent("알 수 없는 실행 종류")
        }
        return self
    }

    /// 같은 내용이면 같은 바이트가 나오도록 정렬한 사본.
    func canonical() -> Self {
        var copy = self
        copy.sessions = sessions.map { session in
            var s = session
            s.measurements.sort { $0.id.uuidString < $1.id.uuidString }
            return s
        }.sorted { $0.syncID.uuidString < $1.syncID.uuidString }
        copy.runs.sort { $0.syncID.uuidString < $1.syncID.uuidString }
        return copy
    }

    static func decode(_ data: Data) throws -> Self {
        try PackageCoding.decode(Self.self, data, name: PackageFormat.recordsName).validated()
    }

    func encoded() throws -> Data {
        try PackageCoding.encode(validated().canonical())
    }
}
