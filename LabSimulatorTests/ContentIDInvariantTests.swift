import Foundation
import Testing
@testable import LabSimulator

/// 콘텐츠 ID 불변식. 내용 잠금(해시)은 Tools/content_lock.py가 맡는다.
@MainActor
struct ContentIDInvariantTests {
    private let bundle = Bundle(for: CatalogBundleAnchor.self)

    @Test func reagentIDsAreNonEmptyAndUnique() throws {
        let ids = try CatalogLoader.reagents(in: bundle).reagents.map(\.id)
        #expect(!ids.isEmpty && ids.allSatisfy { !$0.isEmpty })
        #expect(Set(ids).count == ids.count)
    }

    @Test func experimentAndTemplateWeeksAreUnique() throws {
        let weeks = try CatalogLoader.experiments(in: bundle).experiments.map(\.week)
        #expect(Set(weeks).count == weeks.count)

        struct Weeks: Decodable {
            struct Item: Decodable { let week: Int }
            let templates: [Item]
        }
        let url = try #require(bundle.url(forResource: "templates", withExtension: "json"))
        let templateWeeks = try JSONDecoder().decode(Weeks.self, from: Data(contentsOf: url)).templates.map(\.week)
        #expect(!templateWeeks.isEmpty && Set(templateWeeks).count == templateWeeks.count)
    }
}
