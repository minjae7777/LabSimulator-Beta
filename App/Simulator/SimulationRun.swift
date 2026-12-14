import ChemCore
import Foundation
import SwiftData

@Model final class SimulationRun {
    var projectID: String?
    var syncID: UUID?
    var week: Int = 0
    var scenarioRaw: String = ""
    var kindRaw: String = MeasurementKind.simulated.rawValue
    var releaseID: UUID?
    var contentVersion: Int?
    var engineVersion: Int?
    var conditionsData: Data = Data()
    var errorsData: Data = Data()
    var endpointML: Double = 0
    var userReadingML: Double = 0
    var recordedAt: Date = Date.now

    init(week: Int, scenarioRaw: String, conditionsData: Data, errorsData: Data,
                 endpointML: Double, userReadingML: Double, recordedAt: Date) {
        syncID = UUID()
        self.week = week
        self.scenarioRaw = scenarioRaw
        self.conditionsData = conditionsData
        self.errorsData = errorsData
        self.endpointML = endpointML
        self.userReadingML = userReadingML
        self.recordedAt = recordedAt
    }

    private struct Configuration: Codable {
        let sampleML: Double
        let khpMass: Double?
        let acidMolarity: Double?
        let baseMolarity: Double
        let indicator: SimulationIndicator
        let dropML: Double
        let buretteCapacityML: Int
        let firstReadingML: Double?
        let lastReadingML: Double
        let packageSnapshot: KHPPackage?
        let reagentSnapshot: [Reagent]?
    }

    @MainActor static func finish(scenario: SimulationScenario, conditions: SimulationConditions, indicator: SimulationIndicator,
                       errors: TitrationErrors, dropML: Double, endpointML: Double, userReadingML: Double, firstReadingML: Double? = nil,
                       content: PublishedKHP? = nil, projectID: String? = nil, at date: Date = .now, in context: ModelContext) throws {
        let capacity = conditions.buretteCapacity.milliliters
        let endpointRange = firstReadingML == nil ? 0...capacity : capacity...(2 * capacity)
        guard endpointML > 0, endpointRange.contains(endpointML),
              (0...capacity).contains(userReadingML),
              (0...capacity).contains(firstReadingML ?? 0) else {
            throw ChemCoreError.invalidInput("종말점·눈금 판독")
        }
        let encoder = JSONEncoder()
        let config = Configuration(sampleML: conditions.sampleML,
                                   khpMass: scenario == .standardization ? conditions.actualKHPMass : nil,
                                   acidMolarity: scenario == .indicatorComparison ? conditions.acidMolarity : nil,
                                   baseMolarity: conditions.baseMolarity, indicator: indicator, dropML: dropML,
                                   buretteCapacityML: conditions.buretteCapacity.rawValue,
                                   firstReadingML: firstReadingML, lastReadingML: userReadingML, packageSnapshot: content?.package,
                                   reagentSnapshot: content?.reagents.reagents.filter { ["khp", "phenolphthalein"].contains($0.id) })
        try record(week: scenario.rawValue, scenarioRaw: scenario == .standardization ? "khp-naoh" : "acetic-naoh",
                   conditionsData: encoder.encode(config), errorsData: encoder.encode(errors), endpointML: endpointML,
                   userReadingML: (firstReadingML ?? 0) + userReadingML, content: content, projectID: projectID, at: date, in: context)
    }

    /// 모든 주차 시뮬레이터의 공통 저장 경로. `simulated` 기록을 남기고 리허설 완료일을 갱신한다.
    /// endpointML·userReadingML은 시나리오의 대표 결과값(적정이 아니면 각 화면이 정한 값)이다.
    @MainActor static func record(week: Int, scenarioRaw: String, conditionsData: Data, errorsData: Data = Data(),
                       endpointML: Double, userReadingML: Double, content: PublishedKHP? = nil,
                       projectID: String? = nil, at date: Date = .now,
                       in context: ModelContext) throws {
        try stage(week: week, scenarioRaw: scenarioRaw, conditionsData: conditionsData, errorsData: errorsData,
                  endpointML: endpointML, userReadingML: userReadingML, content: content,
                  projectID: projectID, at: date, in: context)()
    }

    /// `record`의 저장 없는 절반. run(과 기본 제공이면 progress)을 context에 넣기만 하고, 확정 저장은 돌려준 클로저가 합니다.
    /// 호출자가 같은 context에 다른 변경을 함께 넣은 뒤 클로저를 한 번 불러 한 번의 저장으로 묶을 수 있습니다.
    /// 클로저는 실패하면 context를 rollback하고 던집니다. 기본 제공은 동기화 기록(progress, run)도 같은 저장에 남깁니다.
    @MainActor static func stage(week: Int, scenarioRaw: String, conditionsData: Data, errorsData: Data = Data(),
                       endpointML: Double, userReadingML: Double, content: PublishedKHP? = nil,
                       projectID: String? = nil, at date: Date = .now,
                       in context: ModelContext) throws -> () throws -> Void {
        guard endpointML.isFinite, userReadingML.isFinite else { throw ChemCoreError.invalidInput("시뮬레이션 결과") }
        let run = SimulationRun(week: week, scenarioRaw: scenarioRaw, conditionsData: conditionsData,
                                errorsData: errorsData, endpointML: endpointML,
                                userReadingML: userReadingML, recordedAt: date)
        run.releaseID = content?.releaseID
        run.contentVersion = content?.package.experimentVersion
        run.engineVersion = content?.package.engineVersion ?? 1
        run.projectID = projectID
        if projectID != nil {
            context.insert(run)
            return {
                do { try context.save() }
                catch { context.rollback(); throw error }
            }
        }
        var query = FetchDescriptor<ExperimentProgress>(predicate: #Predicate { $0.week == week })
        query.fetchLimit = 1
        let existing = try context.fetch(query).first
        let progress = existing ?? ExperimentProgress(week: week)
        if existing == nil { context.insert(progress) }
        context.insert(run)
        progress.rehearsalCompletedAt = date
        return { try RecordSyncStore.save(in: context) { [try SyncRecord.progress(progress), try SyncRecord.run(run)] } }
    }
}
