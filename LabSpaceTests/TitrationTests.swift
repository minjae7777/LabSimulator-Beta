import AppKit
import ChemCore
import RealityKit
import Testing
@testable import LabSpace

@MainActor
struct TitrationTests {
    @Test func curveAndFirstEndpoint() throws {
        let curve = try TitrationRun.standardCurve.get()
        #expect(curve.pH.count == 2501)
        #expect(zip(curve.pH, curve.pH.dropFirst()).allSatisfy { $0 <= $1 })
        let first = try khpPH(massG: 0.5, titrantM: 0.100, volumeML: 0, waterML: 50)
        let eq = try khpEquivalenceML(massG: 0.5, titrantM: 0.100)
        #expect(curve.pH[0] == first)
        #expect(abs(Double(curve.endpointCS) / 100 - eq) <= 0.30)
        #expect(curve.pH[curve.endpointCS] >= 8.2)
        #expect(curve.pH[curve.endpointCS - 1] < 8.2)
    }

    @Test func bandBoundaries() {
        let bands = [-16, -15, -1, 0, 9, 10].map(SampleBand.init)
        #expect(bands == [.colorless, .fading, .fading, .endpoint, .endpoint, .over])
    }

    @Test func dispenseAndRecord() throws {
        var run = try TitrationRun(curve: TitrationRun.standardCurve.get())
        run.add(50)
        #expect(run.initialCS == nil && run.readingCS == 0)
        run.fill()
        #expect(run.initialCS == 0 && !run.canRecord)
        run.add(5)
        #expect(run.readingCS == 5)
        while run.band != .endpoint && run.canAdd(5) { run.add(5) }
        #expect(run.band == .endpoint)
        run.record()
        let result = try #require(run.resultM)
        #expect(abs(result - 0.100) <= 0.001)
        #expect(!run.canAdd(5) && !run.canRecord)
    }

    @Test func fixtureAndCapacity() throws {
        var run = try TitrationRun(curve: TitrationRun.standardCurve.get())
        run.fill()
        for _ in 0..<49 { run.add(50) }
        #expect(run.readingCS == 2450)
        var fixture = run
        fixture.record()
        let concentration = try #require(fixture.resultM)
        #expect(abs(concentration - 0.5 / 204.22 / 0.0245) < 1e-12)
        #expect((concentration * 10000).rounded() == 999)
        run.add(5)
        run.fill()
        run.add(50)
        #expect(run.readingCS == 2455)
        for _ in 0..<9 { run.add(5) }
        run.add(5)
        #expect(run.readingCS == 2500 && !run.canAdd(50) && !run.canAdd(5))
    }

    @Test func authoredPlacementAndImmediateLiquids() async throws {
        let bench = try #require(try LabRoomLayout.load().equipment.first { $0.id == "E56a" })
        let scene = try await TitrationScene(bench: bench)
        let stage = LabRoomStage()
        let failures = await stage.build(try LabRoomLayout.load())
        #expect(failures.isEmpty)
        #expect(stage.root.findEntity(named: bench.id) != nil)
        let roomCount = stage.entityCount
        stage.root.addChild(scene.root)
        let titrationCount = stage.entityCount
        #expect(roomCount == 3123 && titrationCount > roomCount)
        print("TITRATION_ENTITIES room=\(roomCount) active=\(titrationCount)")
        let bounds = scene.root.visualBounds(relativeTo: nil)
        let half = bench.boxSize / 2
        let top = bench.boxCenter.y + half.y
        for node in ["WeightedBase", "GlassBody"] {
            let part = try #require(scene.root.findEntity(named: node))
            #expect(abs(part.visualBounds(relativeTo: nil).min.y - top) <= 0.002)
        }
        #expect(bounds.min.x >= bench.boxCenter.x - half.x && bounds.max.x <= bench.boxCenter.x + half.x)
        #expect(bounds.min.z >= bench.boxCenter.z - half.z && bounds.max.z <= bench.boxCenter.z + half.z)
        let inset = bench.boxCenter.z + half.z - (scene.root.position.z + scene.nozzle.z)
        #expect((0.25...0.35).contains(inset))
        #expect(simd_length(SIMD2(scene.mouth.x - scene.nozzle.x, scene.mouth.z - scene.nozzle.z)) <= 0.005)
        #expect(scene.nozzle.y > scene.mouth.y)
        #expect(scene.mark0.y > scene.markFullY && scene.markFullY > scene.bottomY)
        var run = try TitrationRun(curve: TitrationRun.standardCurve.get())
        run.fill()
        scene.update(run, dispense: false, reduceMotion: true)
        let initial = scene.flaskLiquid.visualBounds(relativeTo: scene.root)
        #expect(abs(scene.buretteLiquid.position.y + scene.buretteLiquid.scale.y / 2 - scene.mark0.y) < 0.0001)
        for _ in 0..<49 { run.add(50) }
        scene.update(run, dispense: true, reduceMotion: true)
        let liquid = scene.flaskLiquid.visualBounds(relativeTo: scene.root)
        #expect(liquid.max.y > initial.max.y && abs(liquid.min.y - initial.min.y) < 0.0001)
        #expect(!scene.drop.isEnabled)
        let surface = scene.buretteLiquid.position.y + scene.buretteLiquid.scale.y / 2
        #expect(abs(surface - (scene.mark0.y + 0.98 * (scene.markFullY - scene.mark0.y))) < 0.0001)
        let material = try #require(scene.flaskLiquid.model?.materials.first as? PhysicallyBasedMaterial)
        let color = try #require(material.baseColor.tint.usingColorSpace(.sRGB))
        #expect(run.band == .endpoint)
        #expect(abs(Float(color.greenComponent) - SampleBand.endpoint.rgba.y) < 0.001)
        scene.root.removeFromParent()
        #expect(stage.entityCount == roomCount)
    }
}
