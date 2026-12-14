// ProjectSyncState.swift
// 파일과 작업 사본의 관계를 판정하는 순수 함수와 내용 digest.

import Foundation

nonisolated enum ProjectSyncAction: Equatable, Sendable { case adoptFile, clean, dirty, conflict }

nonisolated enum ProjectSyncState {
    /// 열 때의 규칙표. `clean`인데 baseline이 nil이었다면 호출자가 baseline을 채운다.
    static func decide(fileToken: String, fileDigest: String, baseline: SyncBaseline?,
                       localDigest: String, hasLocal: Bool) -> ProjectSyncAction {
        // 기록이 없어도 이 Mac에서 파일과 맞춘 적이 있으면(baseline) 메타 변경이 있을 수 있으므로 규칙표를 따른다.
        guard let baseline else { return !hasLocal ? .adoptFile : fileDigest == localDigest ? .clean : .conflict }
        switch (fileToken == baseline.token, localDigest == baseline.digest) {
        case (true, true): return .clean
        case (true, false): return .dirty
        case (false, true): return .adoptFile
        case (false, false): return .conflict
        }
    }

    private nonisolated struct Content: Encodable {
        var title: String
        var templateWeek: Int?
        var memo: String
        var scheduledDate: Double?
        var records: RecordsFile
    }

    /// 제목·주차·메모·실험일과 기록(resultDigest·snapshotSource 제외)의 SHA-256. writer·contentRefs는 넣지 않는다.
    static func digest(meta: ProjectFile, records: RecordsFile) throws -> String {
        var records = records
        records.sessions = records.sessions.map {
            var session = $0
            session.resultDigest = nil
            session.snapshotSource = nil
            return session
        }
        let content = Content(title: meta.title, templateWeek: meta.templateWeek, memo: meta.memo,
                              scheduledDate: meta.scheduledDate, records: records.canonical())
        return PackageCoding.digest(try PackageCoding.encode(content))
    }
}
