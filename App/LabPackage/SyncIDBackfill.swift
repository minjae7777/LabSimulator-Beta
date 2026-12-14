import Foundation
import SwiftData

/// 식별자(syncID)가 없는 옛 기록에 파일 내보내기 전에 새 UUID를 부여합니다.
@MainActor enum SyncIDBackfill {
    /// 이 프로젝트의 세션·실행 중 syncID가 nil인 행에 새 UUID를 부여하고 저장합니다. 부여한 개수를 돌려줍니다.
    /// 동기화 큐에 넣지 않으려고 `RecordSyncStore.save`가 아니라 `context.save()`를 직접 호출합니다.
    @discardableResult
    static func run(projectID: String, in context: ModelContext) throws -> Int {
        var count = 0
        for session in try context.fetch(FetchDescriptor<MeasurementSession>(predicate: #Predicate { $0.projectID == projectID && $0.syncID == nil })) {
            session.syncID = UUID()
            count += 1
        }
        for run in try context.fetch(FetchDescriptor<SimulationRun>(predicate: #Predicate { $0.projectID == projectID && $0.syncID == nil })) {
            run.syncID = UUID()
            count += 1
        }
        if count > 0 { try context.save() }
        return count
    }
}
