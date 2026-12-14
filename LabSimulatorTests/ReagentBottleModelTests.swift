import simd
import Testing
@testable import LabSimulator

struct ReagentBottleModelTests {
    @Test @MainActor func bottleSurfaceClosesTheRotationAndFacesOutward() {
        let mesh = ReagentBottleModel.surface([[0.4, -0.5], [0.4, 0.5]], segments: 8)
        #expect(mesh.positions.count == 18)
        #expect(mesh.triangles.count == 48)
        #expect(mesh.triangles.allSatisfy { $0 < mesh.positions.count })
        #expect(simd_distance(mesh.positions[0], mesh.positions[8]) < 0.0001)
        #expect(mesh.uv[0] == [0, 0])
        #expect(mesh.uv[17] == [1, 1])

        for triangle in stride(from: 0, to: mesh.triangles.count, by: 3) {
            let a = Int(mesh.triangles[triangle])
            let b = Int(mesh.triangles[triangle + 1])
            let c = Int(mesh.triangles[triangle + 2])
            let outward = simd_cross(mesh.positions[b] - mesh.positions[a], mesh.positions[c] - mesh.positions[a])
            #expect(simd_dot(outward, mesh.normals[a]) > 0)
        }
    }
}
