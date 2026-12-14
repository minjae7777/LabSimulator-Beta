import Foundation
import simd

/// LabSpace/Resources/LabRoomLayout.json (Tools/make_lab_layout.py 산출물). 좌표는 m, RealityKit 축(Y-up, 정면 +Z).
nonisolated struct LabRoomLayout: Codable {
    /// 바닥 평면의 축 정렬 사각형. 좌표는 [x, z](m).
    nonisolated struct FloorRect: Codable {
        let min: SIMD2<Float>
        let max: SIMD2<Float>
    }

    nonisolated struct Walk: Codable {
        nonisolated struct Spawn: Codable {
            /// 눈 아래 바닥 점.
            let position: SIMD2<Float>
            /// 처음 바라보는 방향(단위 벡터).
            let facing: SIMD2<Float>
        }

        /// 걸을 수 있는 바깥 경계.
        let bounds: FloorRect
        let corridor: FloorRect
        let spawn: Spawn
    }

    struct Camera: Codable {
        let name: String
        let position: SIMD3<Float>
        let target: SIMD3<Float>
        let hidesCeiling: Bool
    }

    struct Equipment: Codable, Identifiable {
        let id: String
        let name: String
        let room: String
        let mount: String
        let model: String?
        let origin: SIMD3<Float>
        let yawDegrees: Int
        let boxCenter: SIMD3<Float>
        let boxSize: SIMD3<Float>
    }

    struct Room: Codable, Identifiable {
        let id: String
        let name: String
        /// 천장 높이(m).
        let ceilingHeight: Float
        let floor: FloorRect
    }

    struct Model: Codable {
        /// 폭(x) · 높이(y) · 깊이(z).
        let envelopeSize: SIMD3<Float>
        let requiredNodes: [String]
        let parts: [Part]
    }

    struct Part: Codable {
        enum Motion: String, Codable { case slide, rotate }
        let node: String
        let label: String
        let motion: Motion
        let axis: SIMD3<Float>
        let closed: Float
        let open: Float
        var interlocks: [String]? = nil
        let source: String
    }

    struct Door: Codable, Identifiable {
        struct Leaf: Codable {
            let node: String
            let axis: SIMD3<Float>
            let closed: Float
            let open: Float
            /// 닫혔을 때 막는 부분.
            let closedRect: FloorRect
        }

        let id: String
        let name: String
        let leaves: [Leaf]

        func label(for index: Int) -> String {
            leaves.count == 1 ? "\(id) \(name)" : "\(id) \(name) · \(index + 1)번 문짝"
        }
    }

    struct Wall: Codable, Identifiable {
        let id: String
        /// "exterior" · "partition" · "glass_partition".
        let kind: String
        let boxCenter: SIMD3<Float>
        let boxSize: SIMD3<Float>
        /// 이 벽에 달린 문 id.
        let doors: [String]
        /// 외벽만: 얇은 두께 방향의 RK 축 인덱스(0=x, 2=z), 바깥면 좌표(m), 바깥이 +축이면 +1.
        let axis: Int?
        let outerFace: Float?
        let outerSide: Int?
        /// 문 개구부를 뺀 벽 조각.
        let solids: [FloorRect]
    }

    let cameras: [Camera]
    let equipment: [Equipment]
    let models: [String: Model]
    let roomModels: [String]
    let rooms: [Room]
    let doors: [Door]
    let walls: [Wall]
    let walk: Walk

    func roomName(_ id: String) -> String? { rooms.first { $0.id == id }?.name }

    func blockers(for key: String, openParts: Set<String>) -> [Part] {
        guard !openParts.contains(key) else { return [] }
        let path = key.split(separator: "/", maxSplits: 1)
        guard path.count == 2, let model = equipment.first(where: { $0.id == path[0] })?.model,
              let parts = models[model]?.parts,
              let partners = parts.first(where: { $0.node == path[1] })?.interlocks else { return [] }
        return parts.filter { partners.contains($0.node) && openParts.contains("\(path[0])/\($0.node)") }
    }

    static func load(in bundle: Bundle = .main) throws -> LabRoomLayout {
        guard let url = bundle.url(forResource: "LabRoomLayout", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(LabRoomLayout.self, from: Data(contentsOf: url))
    }
}
