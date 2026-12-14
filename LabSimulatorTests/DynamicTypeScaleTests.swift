import SwiftUI
import Testing
@testable import LabSimulator

@Suite("Dynamic Type 배율")
struct DynamicTypeScaleTests {
    @Test func anchors() {
        #expect(DynamicTypeSize.large.dsScale == 1)
        #expect(DynamicTypeSize.xSmall.dsScale == 14.0 / 17)
        #expect(DynamicTypeSize.accessibility5.dsScale == 53.0 / 17)
    }

    @Test func monotonicNonDecreasing() {
        let scales = DynamicTypeSize.allCases.sorted().map(\.dsScale)
        #expect(zip(scales, scales.dropFirst()).allSatisfy { $0 <= $1 })
    }

    @MainActor
    @Test func analysisTrialFormFollowsWidthAndAccessibility() {
        let fullWidth = DS.Layout.analysisEditorWidth + 2 * DS.Space.s4
        #expect(AnalysisEditor.usesTrialForm(width: fullWidth - 1, typeSize: .large))
        #expect(!AnalysisEditor.usesTrialForm(width: fullWidth, typeSize: .large))
        #expect(AnalysisEditor.usesTrialForm(width: 1_200, typeSize: .accessibility3))
    }

    @MainActor
    @Test func cabinetColumnsFollowAvailableWidth() {
        typealias Shelf = CabinetShelf<EquipmentItem, EmptyView>
        #expect(Shelf.columns(for: 280, typeSize: .large) == 2)
        #expect(Shelf.columns(for: 420, typeSize: .large) == 3)
        #expect(Shelf.columns(for: 700, typeSize: .large) == 5)
        #expect(Shelf.columns(for: 1_200, typeSize: .large) == 6)
        #expect(Shelf.columns(for: 1_200, typeSize: .accessibility3) == 1)
    }
}

#if canImport(UIKit)
@MainActor
struct DynamicColorConcurrencyTests {
    @Test func paletteResolvesOffMainThread() async {
        let color = UIColor(DS.Palette.surface)
        let result = await Task.detached {
            let light = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            let dark = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
            return light != dark
        }.value
        #expect(result)
    }
}
#endif
