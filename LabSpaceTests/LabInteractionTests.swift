import Testing
import simd
import SwiftUI
@testable import LabSpace

struct LabInteractionTests {
    private let walker = LabWalker(position: .zero)
    private func point(_ key: String, x: Float = 0, z: Float, height: Float = 1.6) -> LabInteraction.Box {
        .init(key: key, center: [x, height, z], size: .zero)
    }

    @Test func acquisitionAndRetentionBoundaries() {
        func sees(_ box: LabInteraction.Box, keeping: Bool = false) -> Bool {
            LabInteraction.target(for: walker, boxes: [box], barriers: [], previous: keeping ? box.key : nil) == box.key
        }
        #expect(sees(point("a", z: -1.5)))
        #expect(!sees(point("a", z: -1.501)))
        #expect(sees(point("a", z: -1.8), keeping: true))
        #expect(!sees(point("a", z: -1.801), keeping: true))
        func angled(_ degrees: Float) -> LabInteraction.Box {
            let angle = degrees * .pi / 180
            return point("a", x: sin(angle), z: -cos(angle))
        }
        #expect(sees(angled(45)))
        #expect(!sees(angled(45.1)))
        #expect(sees(angled(55), keeping: true))
        #expect(!sees(angled(55.1), keeping: true))
    }

    @Test func aimPrioritizesNearestRayHitAndKeepsPreviousOtherwise() {
        let centered = point("a", z: -1, height: 0.5)
        let hit = LabInteraction.Box(key: "b", center: [0.1, 1.6, -1], size: [0.3, 0.1, 0.1])
        let far = point("c", z: -1.4)
        #expect(LabInteraction.target(for: walker, boxes: [centered, far, hit], barriers: [], previous: "a") == "b")
        let side = point("d", x: 0.2, z: -1, height: 0.5)
        #expect(LabInteraction.target(for: walker, boxes: [centered, side], barriers: [], previous: "d") == "d")
        #expect(LabInteraction.target(for: walker, boxes: [centered, side], barriers: [], previous: nil) == "a")
    }

    @Test func wallsAndOtherClosedDoorsBlockReach() {
        let rect = LabRoomLayout.FloorRect(min: [-1, -0.6], max: [1, -0.5])
        let door = point("D1", z: -1)
        func target(_ owner: String?) -> String? {
            LabInteraction.target(for: walker, boxes: [door], barriers: [.init(doorID: owner, rect: rect)], previous: "D1")
        }
        #expect(target(nil) == nil)
        #expect(target("D2") == nil)
        #expect(target("D1") == "D1")
    }

    @Test func doubleDoorAndOccupiedThreshold() throws {
        let layout = try LabRoomLayout.load()
        for door in layout.doors.prefix(2) {
            let keys = door.leaves.map { "room/\($0.node)" }
            #expect(LabInteraction.toggledLeaves(door, open: []) == keys)
            #expect(LabInteraction.toggledLeaves(door, open: [keys[0]]) == [keys[1]])
            #expect(LabInteraction.toggledLeaves(door, open: Set(keys)) == keys)
            for leaf in door.leaves {
                #expect(LabInteraction.occupiesDoor(door, position: (leaf.closedRect.min + leaf.closedRect.max) / 2))
            }
            #expect(!LabInteraction.occupiesDoor(door, position: layout.walk.spawn.position))
        }
    }

    @MainActor @Test func spawnAimsAtBothDoorLeavesBeforeAndAfterOpening() async throws {
        let layout = try LabRoomLayout.load()
        let stage = LabRoomStage()
        let failures = await stage.build(layout)
        try #require(failures.isEmpty)
        let walker = LabWalker(spawn: layout.walk.spawn)
        let door = try #require(layout.doors.first { $0.id == "D1" })
        #expect(stage.interactionBoxes.count == 65) // 문 5개(문짝 7개), 장비 부품 60개
        let closed = stage.appliedOpenParts
        for open in [closed, closed.union(LabInteraction.toggledLeaves(door, open: closed))] {
            stage.apply(camera: nil, aspect: 2, selection: nil, openParts: open, reduceMotion: true)
            let target = LabInteraction.target(for: walker, boxes: stage.interactionBoxes,
                                               barriers: LabInteraction.barriers(layout, open: open), previous: nil)
            #expect(target == "D1")
            let leaves = stage.partBoxes(for: nil).filter { $0.key.hasPrefix("room/D1_") }
            try #require(leaves.count == 2)
            let box = try #require(stage.interactionBoxes.first { $0.key == "D1" })
            for leaf in leaves {
                #expect(all(box.center - box.size / 2 .<= leaf.center - leaf.size / 2 + 0.0001))
                #expect(all(box.center + box.size / 2 .>= leaf.center + leaf.size / 2 - 0.0001))
            }
        }
    }

    @Test func mapProjectionRoomsAndHover() throws {
        let layout = try LabRoomLayout.load()
        let map = LabMapProjection(bounds: layout.walk.bounds, size: CGSize(width: 800, height: 300))
        let zero = map.point(.zero), east = map.point([1, 0]), north = map.point([0, -1])
        #expect(abs(east.x - zero.x - (zero.y - north.y)) < 0.0001 && north.y < zero.y)
        #expect(abs(map.rect(layout.walk.bounds).height - 300) < 0.001)
        #expect(LabMapProjection.room(at: [1, -1], in: layout) == "주 실험실")
        #expect(LabMapProjection.room(at: [16, -1], in: layout) == "전실")
        #expect(LabMapProjection.room(at: [16, -6], in: layout) == "기기분석실")
        #expect(LabMapProjection.room(at: layout.walk.spawn.position, in: layout) == "복도")
        #expect(LabMapProjection.room(at: [14.5, -1], in: layout) == nil)
        let item = try #require(layout.equipment.last)
        #expect(map.equipment(at: map.point([item.boxCenter.x, item.boxCenter.z]), in: layout)?.id == item.id)
        #expect(map.equipment(at: map.point(layout.walk.spawn.position), in: layout) == nil)
        for (i, name) in ["북", "북동", "동", "남동", "남", "남서", "서", "북서"].enumerated() {
            #expect(LabMapProjection.direction(yaw: Float(i - 8) * .pi / 4) == name)
        }
    }

    @Test func trackpadFollowsPhysicalMotionOnly() {
        let delta = SIMD2<Float>(6, -4), drag = SIMD2<Float>(6, -4)
        #expect(LabInteraction.trackpadLook(delta: delta, precise: true, momentum: false, inverted: true) == drag)
        #expect(LabInteraction.trackpadLook(delta: -delta, precise: true, momentum: false, inverted: false) == drag)
        #expect(LabInteraction.trackpadLook(delta: delta, precise: true, momentum: true, inverted: true) == .zero)
        #expect(LabInteraction.trackpadLook(delta: delta, precise: false, momentum: false, inverted: true) == .zero)
    }
}
