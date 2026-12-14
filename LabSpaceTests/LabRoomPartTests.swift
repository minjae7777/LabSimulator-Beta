import RealityKit
import Testing
@testable import LabSpace

@MainActor
struct LabRoomPartTests {
    @Test func dataAndInitialStates() async throws {
        let layout = try LabRoomLayout.load()
        let counts = ["ReagentCabinet": 5, "FumeHood": 1, "GlasswareCabinet": 4, "DistillationUnit": 4,
                      "AbsorptionTower": 3, "HeatExchangerUnit": 6, "FlowUnit": 5, "LabBench": 27]
        #expect(layout.models.mapValues { $0.parts.count } == counts)
        for spec in layout.models.values {
            #expect(Set(spec.parts.map(\.node)) == Set(spec.requiredNodes))
            #expect(spec.parts.allSatisfy { abs(simd_length($0.axis) - 1) < 0.0001 && !$0.source.isEmpty })
        }
        let stage = LabRoomStage()
        let failures = await stage.build(layout)
        #expect(failures.isEmpty)
        let open = stage.appliedOpenParts
        #expect(open.contains("E46a/Sash_Root") && open.contains("E46b/Sash_Root"))
        #expect(!open.contains("E47/U1_Drawer_Root"))
        #expect(!open.contains { $0.hasPrefix("E56a/") })
        print("LABROOM_INITIAL_OPEN \(open.sorted())")
    }

    @Test func benchInterlocks() throws {
        let layout = try LabRoomLayout.load()
        let pairs = [("front_m2_door", "front_m1_drawer1"), ("front_m4_door", "front_m3_drawer1"),
                     ("front_m6_door", "front_m5_drawer1"), ("back_m2_door", "back_m3_drawer1"),
                     ("back_m4_door", "back_m5_drawer1")]
        var expected: [String: [String]] = [:]
        for (door, drawer) in pairs {
            for (a, b) in [(door, drawer), (drawer, door)] {
                let node = a + "_Root", other = b + "_Root"
                expected[node] = [other]
                let key = "E56a/" + node, blockedBy = "E56a/" + other
                #expect(layout.blockers(for: key, openParts: [blockedBy]).map(\.node) == [other])
                #expect(layout.blockers(for: key, openParts: [key, blockedBy]).isEmpty)
                #expect(layout.blockers(for: key, openParts: []).isEmpty)
            }
        }
        for (name, model) in layout.models {
            for part in model.parts {
                #expect(part.interlocks == (name == "LabBench" ? expected[part.node] : nil))
            }
        }
        #expect(layout.blockers(for: "E56a/front_m1_drawer2_Root",
                                openParts: Set(expected.keys.map { "E56a/" + $0 })).isEmpty)
    }

    @Test func actualBoundsAtBothYaws() async throws {
        let layout = try LabRoomLayout.load()
        let stage = LabRoomStage()
        let failures = await stage.build(layout)
        try #require(failures.isEmpty, "\(failures)")
        let camera = BenchCamera()
        var open = stage.appliedOpenParts
        for item in layout.equipment {
            guard let model = item.model, let spec = layout.models[model], !spec.parts.isEmpty else { continue }
            let root = try #require(stage.root.findEntity(named: item.id))
            for yaw: Float in [0, .pi / 2] {
                root.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
                for part in spec.parts {
                    let key = "\(item.id)/\(part.node)"
                    let entity = try #require(root.findEntity(named: part.node))
                    open.remove(key)
                    stage.apply(camera: camera, aspect: 1, selection: item, openParts: open, reduceMotion: true)
                    let closed = entity.visualBounds(relativeTo: nil)
                    let closedPose = Transform(matrix: entity.transformMatrix(relativeTo: root))
                    let pivotBefore = entity.position(relativeTo: nil)
                    let frontName = String(part.node.dropLast("_Root".count))
                    let benchChild = model == "LabBench" ? try #require(entity.findEntity(
                        named: frontName + (part.motion == .slide ? "_body" : ""))) : nil
                    let before = benchChild?.visualBounds(relativeTo: nil)
                    if part.motion == .slide, let body = benchChild {
                        let box = body.visualBounds(relativeTo: root)
                        let envelope = spec.envelopeSize
                        #expect(box.min.x >= 0 && box.max.x <= envelope.x && box.min.y >= 0 && box.max.y <= envelope.y)
                        #expect(box.min.z >= -envelope.z && box.max.z <= 0)
                    }
                    open.insert(key)
                    stage.apply(camera: camera, aspect: 1, selection: item, openParts: open, reduceMotion: true)
                    let opened = entity.visualBounds(relativeTo: nil)
                    if let before, let benchChild {
                        let outward = root.orientation.act([0, 0, part.node.hasPrefix("front_") ? 1 : -1])
                        let moved = benchChild.visualBounds(relativeTo: nil).center - before.center
                        if part.motion == .slide {
                            #expect(simd_distance(moved, outward * 0.375) <= 0.005)
                        } else {
                            #expect(simd_distance(entity.position(relativeTo: nil), pivotBefore) <= 0.005)
                            #expect(simd_dot(moved, outward) > 0)
                        }
                    }
                    let axis = root.orientation.act(part.axis)
                    let delta = part.open - part.closed
                    if part.motion == .slide {
                        #expect(simd_distance(opened.center - closed.center, axis * delta) < 0.005, "\(key) yaw=\(yaw)")
                    } else {
                        let q = simd_quatf(angle: delta * .pi / 180, axis: axis)
                        let pivot = entity.position(relativeTo: nil)
                        #expect(simd_distance(opened.center, pivot + q.act(closed.center - pivot)) < 0.005, "\(key)")
                        let extent = abs(q.act(closed.extents))
                        #expect(simd_distance(opened.extents, extent) < 0.005, "\(key) extents")
                        #expect(abs(simd_dot(axis, opened.extents - closed.extents)) < 0.002, "\(key) axis")
                        let wanted = simd_quatf(angle: delta * .pi / 180, axis: part.axis) * closedPose.rotation
                        let actual = Transform(matrix: entity.transformMatrix(relativeTo: root)).rotation
                        #expect(abs(simd_dot(wanted.vector, actual.vector)) >= cos(.pi / 360), "\(key) angle")
                    }
                    open.remove(key)
                    stage.apply(camera: camera, aspect: 1, selection: item, openParts: open, reduceMotion: true)
                    if let before, let benchChild {
                        #expect(simd_distance(before.center, benchChild.visualBounds(relativeTo: nil).center) < 0.001)
                    }
                    let again = entity.visualBounds(relativeTo: nil)
                    #expect(simd_distance(again.min, closed.min) < 0.001 && simd_distance(again.max, closed.max) < 0.001, "\(key)")
                }
            }
        }
    }

    @Test func roomDoorsPivotIntoTheirDestinations() async throws {
        let layout = try LabRoomLayout.load()
        #expect(layout.doors.map(\.id) == ["D1", "D2", "D3", "D4", "D5"])
        #expect(layout.doors.map { $0.leaves.count } == [2, 2, 1, 1, 1])
        let stage = LabRoomStage()
        let failures = await stage.build(layout)
        try #require(failures.isEmpty, "\(failures)")
        let first = try #require(stage.root.findEntity(named: "D1_hinge_1"))
        // 모든 경첩의 공통 부모인 셸을 실제 USDZ 구조에서 찾는다.
        var shell = first
        while let parent = shell.parent, parent !== stage.root { shell = parent }
        let view = try #require(layout.cameras.first { $0.name == "CAM_main_eye" })
        let camera = LabRoomGeometry.benchCamera(position: view.position, target: view.target)
        let closed = stage.appliedOpenParts
        let doors = layout.doors.flatMap { $0.leaves.map { "room/\($0.node)" } }
        #expect(closed.isDisjoint(with: doors))
        stage.apply(camera: camera, aspect: 1, selection: nil, openParts: closed, reduceMotion: true)
        #expect(Set(stage.partBoxes(for: nil).map(\.key)) == Set(doors))

        // 독립 기준값은 사양의 벽면과 opening 끝점이다. 목적지 방향은 RK 좌표계.
        let pivots: [SIMD3<Float>] = [[17.4,0,0.2], [18.9,0,0.2], [14.6,0,-1.2], [14.6,0,-2.7],
                                      [21.4,0,-4.7], [14.6,0,-5.1], [0.6,0,0.2]]
        let normals: [SIMD3<Float>] = [[0,0,1], [0,0,1], [1,0,0], [1,0,0], [0,0,1], [1,0,0], [0,0,1]]
        for yaw: Float in [0, .pi / 2] {
            shell.orientation = simd_quatf(angle: yaw, axis: [0,1,0])
            for (index, leaf) in layout.doors.flatMap(\.leaves).enumerated() {
                let hinge = try #require(shell.findEntity(named: leaf.node))
                let pivot = shell.convert(position: pivots[index], to: nil)
                let before = hinge.visualBounds(relativeTo: nil)
                #expect(simd_distance(pivot, hinge.position(relativeTo: nil)) <= 0.005)
                stage.apply(camera: camera, aspect: 1, selection: nil, openParts: closed.union([doors[index]]), reduceMotion: true)
                let after = hinge.visualBounds(relativeTo: nil)
                #expect(simd_distance(pivot, hinge.position(relativeTo: nil)) <= 0.005)
                #expect(simd_dot(after.center - before.center, shell.orientation.act(normals[index])) > 0)
                let turn = simd_quatf(angle: leaf.open * .pi / 180, axis: [0,1,0])
                #expect(abs(abs(leaf.open) - 90) < 1)
                #expect(simd_distance(after.center, pivot + turn.act(before.center - pivot)) < 0.005)
                stage.apply(camera: camera, aspect: 1, selection: nil, openParts: closed, reduceMotion: true)
                let again = hinge.visualBounds(relativeTo: nil)
                #expect(simd_distance(again.min, before.min) < 0.001 && simd_distance(again.max, before.max) < 0.001)
            }
        }
        let outside = LabRoomGeometry.benchCamera(position: [10,5,5], target: [10,1,-5])
        stage.apply(camera: outside, aspect: 1, selection: nil, openParts: closed, reduceMotion: true)
        let visible = Set(stage.partBoxes(for: nil).map(\.key))
        #expect(visible == Set(doors.filter { !$0.hasPrefix("room/D1_") && !$0.hasPrefix("room/D5_") }))
        #expect(stage.root.findEntity(named: "D1_leaf_1")?.isEnabled == false)
    }

    @Test func clicksRespectOcclusionAndHiddenDoors() {
        let equipment = LabRoomLayout.Equipment(id: "E", name: "", room: "", mount: "", model: nil,
                                              origin: .zero, yawDegrees: 0, boxCenter: [0,0,2], boxSize: [1,1,1])
        func hit(_ offset: Float, hidden: Bool = false) -> LabRoomGeometry.Hit? {
            let box = LabRoomGeometry.PartBox(key: "part", center: [0,0,2 + offset], size: [1,1,1], hidden: hidden)
            return LabRoomGeometry.resolveClick(origin: .zero, direction: [0,0,1], equipment: [equipment], parts: [box])
        }
        #expect(hit(-0.1) == .part("part"))
        #expect(hit(0.05) == .part("part"))
        #expect(hit(0.051) == .equipment("E"))
        #expect(hit(-0.1, hidden: true) == .equipment("E"))
    }
}
