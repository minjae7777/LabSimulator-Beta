import Foundation
import RealityKit
import Testing
#if os(macOS)
import AppKit
#else
import UIKit
#endif
@testable import LabSpace

@MainActor
struct ReagentCabinetModelTests {
    private let bundle = Bundle.main

    private func load() async throws -> (Entity, Duration) {
        let clock = ContinuousClock()
        var model: Entity?
        let elapsed = try await clock.measure { model = try await Entity(named: "ReagentCabinet", in: bundle) }
        return (try #require(model), elapsed)
    }

    private func descendants(of entity: Entity) -> [Entity] {
        [entity] + entity.children.flatMap(descendants(of:))
    }

    // RealityKit puts the USD opacity in the base-color tint alpha; .transparent's own scale stays 1.
    private func glassOpacities(under root: Entity) -> [Float] {
        descendants(of: root).flatMap { entity in
            (entity.components[ModelComponent.self]?.materials ?? []).compactMap { material in
                guard let pbr = material as? PhysicallyBasedMaterial,
                      case .transparent(let opacity) = pbr.blending, opacity.texture == nil else { return nil }
                return opacity.scale * Float(pbr.baseColor.tint.cgColor.alpha)
            }
        }
    }

    @Test func cabinetLoadsWithDrawersBoundsAndGlass() async throws {
        let (model, elapsed) = try await load()
        print("ReagentCabinet load time: \(elapsed)")

        for index in 1...5 {
            _ = try #require(model.findEntity(named: "U\(index)_Drawer_Root"), "U\(index)_Drawer_Root")
        }

        let bounds = model.visualBounds(relativeTo: nil)
        print("ReagentCabinet bounds min=\(bounds.min) max=\(bounds.max) extents=\(bounds.extents)")
        #expect(abs(bounds.extents.x - 2.27) <= 0.01)
        #expect(abs(bounds.extents.y - 2.015) <= 0.01)
        #expect(abs(bounds.extents.z - 0.635) <= 0.01)
        #expect(abs(bounds.max.z - 0.005) <= 0.01)
        #expect(abs(bounds.min.z - -0.63) <= 0.01)

        // Both glass materials are pinned to 0.85 transmission (opacity 0.15) by Tools/export_lab_space.py.
        let opacities = glassOpacities(under: model)
        print("ReagentCabinet untextured transparent opacities: \(Set(opacities).sorted())")
        #expect(!opacities.isEmpty)
        #expect(opacities.allSatisfy { abs($0 - 0.15) <= 0.05 })

        // One node per glass material (bottle Xforms hold glass + opaque caps; caps are filtered out as non-.transparent).
        for name in ["U4_bottle_T2_lab_2L_01" /* glass_clear */, "U4_bottle_T1_win_2_5L_01" /* glass_amber */] {
            let node = try #require(model.findEntity(named: name), "\(name)")
            let nodeOpacities = glassOpacities(under: node)
            print("\(name) transparent opacities: \(nodeOpacities)")
            #expect(!nodeOpacities.isEmpty, "\(name)")
            #expect(nodeOpacities.allSatisfy { abs($0 - 0.15) <= 0.05 }, "\(name)")
        }
    }
}
