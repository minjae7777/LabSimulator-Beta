import Foundation
import Testing
@testable import LabSpace

@MainActor
struct LabSpaceBundleTests {
    @Test func bundledUSDZMatchesLayout() throws {
        let assets = Bundle.main.urls(forResourcesWithExtension: "usdz", subdirectory: nil) ?? []
        let layout = try LabRoomLayout.load()
        let expected = Set(layout.models.keys).union(layout.roomModels).union(TitrationScene.Instrument.allCases.map(\.rawValue))
        #expect(expected == Set(assets.map { $0.deletingPathExtension().lastPathComponent }))
    }
}
