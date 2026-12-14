import ChemCore
import Foundation
import Testing
@testable import LabSimulator

/// F3-2: 8~13주차 실험 상세의 시약 목록(실험대 정의 기반)과 출처별 묶음.
@MainActor
struct BenchReagentListTests {
    @Test func weeksEightToThirteenFallBackToDefinitionAndSplitBySource() throws {
        let experiments = try CatalogLoader.experiments().experiments
        let reagents = try CatalogLoader.reagents()
        for week in 8...13 {
            let experiment = try #require(experiments.first { $0.week == week })
            let listed = experiment.reagentIds.compactMap { id in reagents.reagents.first { $0.id == id } }
            #expect(listed.isEmpty, "\(week)주차는 reagents.json 목록이 비어 있어야 정의로 채웁니다")
            let groups = try #require(LabBenchDefinition.definition(week: week)).reagentGroups
            #expect(!(groups.confirmed + groups.estimated).isEmpty)
            #expect(groups.confirmed.allSatisfy { [.handout, .lecture].contains($0.source) && !$0.needsConfirmation })
            #expect(groups.estimated.allSatisfy { ![.handout, .lecture].contains($0.source) || $0.needsConfirmation })
            let definition = try #require(LabBenchDefinition.definition(week: week))
            #expect(groups.confirmed.count + groups.estimated.count == definition.items.filter { $0.kind == .reagent }.count)
        }
    }

    @Test func splitCountsPerWeek() throws {
        func counts(_ week: Int) throws -> [Int] {
            let groups = try #require(LabBenchDefinition.definition(week: week)).reagentGroups
            return [groups.confirmed.count, groups.estimated.count]
        }
        #expect(try counts(8) == [9, 0])
        #expect(try counts(9) == [2, 1])
        #expect(try counts(10) == [3, 0])
        #expect(try counts(11) == [0, 2])
        #expect(try counts(12) == [6, 0])
        #expect(try counts(13) == [2, 0])
    }

    @Test func weeksTwoToSevenKeepCatalogList() throws {
        let experiments = try CatalogLoader.experiments().experiments
        let reagents = try CatalogLoader.reagents()
        for week in [2, 3, 5, 6, 7] {
            let experiment = try #require(experiments.first { $0.week == week })
            #expect(!experiment.reagentIds.compactMap { id in reagents.reagents.first { $0.id == id } }.isEmpty, "\(week)주차")
        }
    }
}
