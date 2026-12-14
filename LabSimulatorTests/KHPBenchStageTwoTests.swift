import ChemCore
import CoreGraphics
import Foundation
import SwiftData
import Testing
import simd
@testable import LabSimulator

extension KHPBenchModel {
    /// 초기 눈금을 기록하기 전의 1·2단계 조작.
    func prepare() {
        rinse()
        fill()
    }
}

@MainActor
struct KHPBenchStageTwoTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func model(_ mode: BenchMode = .record, in container: ModelContainer? = nil,
                       stored: String = "") throws -> (KHPBenchModel, String) {
        let model = KHPBenchModel(container: try container ?? self.container(), mode: mode)
        var remembered = stored
        model.start(stored: stored) { remembered = $0 }
        return (model, remembered)
    }

    @Test func ordinaryRehearsalUsesFrozenConditionsAndRestoresColor() throws {
        let container = try container()
        let (model, id) = try self.model(.rehearsal, in: container)
        let endpoint = try #require(model.endpointAddedCS)
        let conditions = model.rehearsal
        let eq = try #require(conditions.equivalenceML)
        #expect(abs(eq - 24.4834) < 0.0001)
        #expect(Double(endpoint) / 100 != eq)
        let beforePH = try khpPH(massG: conditions.massG, titrantM: conditions.titrantM,
                                 volumeML: Double(endpoint - 1) / 100, waterML: conditions.waterML)
        let afterPH = try khpPH(massG: conditions.massG, titrantM: conditions.titrantM,
                                volumeML: Double(endpoint) / 100, waterML: conditions.waterML)
        #expect(beforePH < 8.2 && afterPH >= 8.2)
        model.prepare()
        model.recordReading()
        for (offset, band) in [(-16, BenchSampleBand.colorless), (-15, .fading), (-1, .fading),
                                (0, .endpoint), (9, .endpoint), (10, .over)] {
            set(model, BenchDrip.text(endpoint + offset))
            #expect(model.band == band)
            #expect(model.drip.log.first?.text.contains(band.label) == true)
            #expect(BenchScene.Snapshot(model, reduceMotion: true, aspect: 1).band == band)
        }
        try model.commit([.mass: "0.6000", .initial: "0.00", .final: "24.00"], trial: 1, source: .measured)
        #expect(model.rehearsal == conditions && model.endpointAddedCS == endpoint)
        model.recordReading()
        let state = model.drip
        model.setTrial(2)
        model.prepare()
        model.recordReading()
        #expect(model.band == .colorless)
        model.setTrial(1)
        #expect(model.band == .over && model.drip == state)
        let (reopened, _) = try self.model(in: container, stored: id)
        #expect(reopened.band == .over && reopened.drip == state && reopened.rehearsal == conditions)
    }

    // MARK: 적가

    @Test func dripUsesExactHundredths() {
        var drip = BenchDrip()
        for _ in 0..<100 { _ = drip.add(fast: false) }
        #expect(drip.readingCS == 500)
        #expect(BenchDrip.text(drip.readingCS) == "5.00")
        let fastAdded = drip.add(fast: true)
        #expect(fastAdded)
        #expect(drip.readingCS == 550)
        #expect(BenchDrip.text(5) == "0.05")
    }

    @Test func dripStopsAtFiftyWithoutChangingStateOrLog() {
        var atCap = BenchDrip(readingCS: 4995)
        #expect(!atCap.isLimited)
        let reachedCap = atCap.add(fast: false)
        #expect(reachedCap)
        #expect(atCap.readingCS == 5000)

        var limited = BenchDrip(readingCS: 4996)
        #expect(limited.isLimited)
        let before = limited
        let drop = limited.add(fast: false), burst = limited.add(fast: true)
        #expect(!drop && !burst)
        #expect(limited == before)

        var fast = BenchDrip(readingCS: 4960)
        let overCap = fast.add(fast: true)
        #expect(!overCap)
        #expect(fast.readingCS == 4960)
        #expect(fast.log.isEmpty)
    }

    @Test func onlyConsecutiveSingleDropsShareOneLogLine() {
        var drip = BenchDrip(readingCS: 2450)
        for _ in 0..<10 { _ = drip.add(fast: false, sampleLabel: "무색") }
        #expect(drip.log.count == 1)
        #expect(drip.log[0].text == "+0.05 ×10 → 25.00, 무색")

        _ = drip.add(fast: true)
        _ = drip.add(fast: false)
        drip.set(2600)
        _ = drip.add(fast: false)
        drip.note("기록", bold: true)
        _ = drip.add(fast: false)
        #expect(drip.log.map(\.text) == ["+0.05 → 26.10", "기록", "+0.05 → 26.05", "숫자 입력으로 맞춤 → 26.00",
                                         "+0.05 → 25.55", "빠르게 +0.50 → 25.50", "+0.05 ×10 → 25.00, 무색"])

        for index in 0..<40 { drip.note("\(index)") }
        #expect(drip.log.count == BenchDrip.logLimit)
    }

    @Test func directEntryValidatesInOrder() {
        func parse(_ raw: String, current: Int = 1200) -> Result<Int, BenchDirectEntry.Failure> {
            BenchDirectEntry.parse(raw, currentCS: current)
        }
        #expect(parse("12.3") == .success(1230))
        #expect(parse("12") == .success(1200))
        #expect(parse("50.00") == .success(5000))
        #expect(parse("0", current: 0) == .success(0))
        #expect(parse(".5", current: 0) == .success(50))
        #expect(parse("012.30") == .success(1230))
        #expect(parse("abc") == .failure(.notNumber))
        #expect(parse("") == .failure(.notNumber))
        #expect(parse(".") == .failure(.notNumber))
        #expect(parse("-1") == .failure(.notNumber))
        #expect(parse("1e1") == .failure(.notNumber))
        #expect(parse("12.345") == .failure(.precision))
        #expect(parse("50.01") == .failure(.overCap))
        #expect(parse("999999999999999999999") == .failure(.overCap))
        #expect(parse("11.99") == .failure(.belowCurrent(1200)))
        #expect(BenchDirectEntry.Failure.belowCurrent(1200).message
                == "적가하면 눈금은 커집니다. 12.00보다 작은 값은 측정 기록에서 고치세요")
    }

    // MARK: 시료 색과 누적 축

    @Test func sampleColorBoundaries() {
        func band(_ d: Int) -> BenchSampleBand? { BenchSampleBand(addedCS: 2485 + d, endpointCS: 2485) }
        #expect(band(-16) == .colorless)
        #expect(band(-15) == .fading)
        #expect(band(-1) == .fading)
        #expect(band(0) == .endpoint)
        #expect(band(9) == .endpoint)
        #expect(band(10) == .over)
        #expect(BenchSampleBand(addedCS: 2485, endpointCS: nil) == nil)
        #expect(BenchSampleBand(addedCS: nil, endpointCS: 2485) == nil)
        #expect(BenchSampleBand.endpoint.label == "옅은 분홍 (30초 유지)")
    }

    @Test func refillKeepsOneCumulativeAxis() {
        #expect(BenchDrip.addedCS(reading: 4998, initial: 2610, intermediate: nil, refill: nil) == 2388)
        #expect(BenchDrip.addedCS(reading: 10, initial: 2610, intermediate: 4998, refill: 10) == 2388)
        #expect(BenchDrip.addedCS(reading: 107, initial: 2610, intermediate: 4998, refill: 10) == 2485)
        #expect(BenchDrip.addedCS(reading: 107, initial: nil, intermediate: nil, refill: nil) == nil)
    }

    // MARK: 창

    @Test func windowOriginResolvesNegativeCoordinatesAndClamps() {
        let bench = CGSize(width: 1200, height: 800)
        #expect(BenchWindowLayout.origin(CGPoint(x: -346, y: 16), width: 330, bench: bench) == CGPoint(x: 854, y: 16))
        #expect(BenchWindowLayout.origin(CGPoint(x: 16, y: -380), width: 330, bench: bench) == CGPoint(x: 16, y: 420))
        #expect(BenchWindowLayout.origin(CGPoint(x: 5000, y: 5000), width: 330, bench: bench)
                == CGPoint(x: 862, y: 758))
        #expect(BenchWindowLayout.origin(CGPoint(x: 1, y: 2), width: 330, bench: bench) == CGPoint(x: 8, y: 8))

        let small = CGSize(width: 300, height: 30)
        #expect(BenchWindowLayout.width(.table, bench: small) == 276)
        #expect(BenchWindowLayout.origin(CGPoint(x: -316, y: -300), width: 276, bench: small) == CGPoint(x: 8, y: 8))
        #expect(BenchWindowLayout.bodyHeight(originY: 16, bench: bench) == 742)
        #expect(BenchWindowLayout.bodyHeight(originY: 8, bench: small) == 0)
    }

    @Test func narrowBenchCollapsesLowPriorityUntilUserExpands() throws {
        let (model, _) = try model(.rehearsal)
        #if os(macOS)
        #expect(model.openWindows == [.steps, .zoom])
        model.open(.props)
        #expect(model.openWindows.last == .props)
        #else
        #expect(model.openWindows == [.steps, .zoom, .props])
        #expect(BenchWindowLayout.collapsed(model.state(.props), id: .props, benchWidth: 1400))
        #endif
        #expect(BenchWindowLayout.collapsed(model.state(.steps), id: .steps, benchWidth: 979))
        #expect(!BenchWindowLayout.collapsed(model.state(.steps), id: .steps, benchWidth: 980))
        #expect(!BenchWindowLayout.collapsed(model.state(.zoom), id: .zoom, benchWidth: 979))

        model.toggleCollapse(.steps, benchWidth: 979)
        #expect(!BenchWindowLayout.collapsed(model.state(.steps), id: .steps, benchWidth: 979))
        model.toggleCollapse(.steps, benchWidth: 979)
        #expect(BenchWindowLayout.collapsed(model.state(.steps), id: .steps, benchWidth: 979))
        model.toggleCollapse(.steps, benchWidth: 979)
        model.apply(.rehearsal)
        #expect(BenchWindowLayout.collapsed(model.state(.steps), id: .steps, benchWidth: 979))
    }

    @Test func windowsCloseReopenStackAndDifferBetweenCollapseAllAndBenchOnly() throws {
        let (model, _) = try model(.design)
        #expect(model.openWindows == [.design, .cabinet, .props])
        model.front(.design)
        #expect(model.openWindows.last == .design)
        model.close(.cabinet)
        #expect(!model.state(.cabinet).open)
        model.toggle(.cabinet)
        #expect(model.openWindows.last == .cabinet)
        model.toggle(.zoom)
        #expect(model.state(.zoom).open)

        model.collapseAll()
        #expect(model.openWindows.count == 4)
        #expect(model.openWindows.allSatisfy { model.state($0).collapsed })
        model.closeAll()
        #expect(model.openWindows.isEmpty)

        model.apply(.record)
        #expect(model.openWindows == [.steps, .zoom, .table])
        #expect(BenchWindowID.allCases.map(\.shortcut) == Array(1...8))
    }

    // MARK: 배너

    @Test func bannerShowsFirstMatchingCondition() {
        func banner(_ mode: BenchMode, limited: Bool, recorded: Bool) -> BenchBanner {
            .resolve(mode: mode, placed: 3, limited: limited, recorded: recorded, trial: 2, step: 5)
        }
        #expect(banner(.design, limited: true, recorded: true) == .design(placed: 3))
        #expect(banner(.analysis, limited: true, recorded: true) == .analysis)
        #expect(banner(.record, limited: true, recorded: true) == .limit)
        #expect(banner(.record, limited: false, recorded: true) == .recorded(trial: 2))
        #expect(banner(.rehearsal, limited: false, recorded: false) == .step(5))
        #expect(BenchBanner.step(addedCS: nil, recorded: false) == 3)
        #expect(BenchBanner.step(addedCS: 2399, recorded: false) == 4)
        #expect(BenchBanner.step(addedCS: 2400, recorded: false) == 5)
        #expect(BenchBanner.step(addedCS: 0, recorded: true) == 7)
    }

    // MARK: 카메라와 배치

    @Test func cameraPresetsClampAndProject() throws {
        let front = BenchCamera.preset(.front, burette: [0, -0.12])
        #expect(front == BenchCamera(theta: 0, phi: 1.12, radius: 2.5, target: [0, 0.36, 0]))
        #expect(BenchCamera.preset(.top, burette: .zero).phi == 0.22)
        #expect(BenchCamera.preset(.burette, burette: [0.2, -0.12]).target == [0.25, 0.64, -0.12])
        #expect(BenchCamera.preset(.flask, burette: [0, -0.12]).radius == 0.75)

        var camera = front
        camera.zoom(by: 100)
        #expect(camera.radius == 4.5)
        camera.zoom(by: 0.0001)
        #expect(camera.radius == 0.45)
        camera.orbit(dx: 0, dy: 10_000)
        #expect(camera.phi == 0.18)
        camera.orbit(dx: 0, dy: -10_000)
        #expect(camera.phi == 1.52)

        // 화면 한가운데의 시선은 카메라 목표를 지나고, 상판에서는 목표 뒤쪽에 닿습니다.
        let size = CGSize(width: 1000, height: 800)
        let ray = front.ray(through: CGPoint(x: 500, y: 400), in: size)
        #expect(simd_distance(ray.origin + simd_dot(front.target - ray.origin, ray.direction) * ray.direction,
                              front.target) < 1e-4)
        let center = try #require(BenchPlacement.tabletop(ray))
        #expect(abs(center.x) < 1e-4 && center.y < 0)
        let right = try #require(BenchPlacement.tabletop(front.ray(through: CGPoint(x: 800, y: 600), in: size)))
        #expect(right.x > 0 && right.y > center.y)
        #expect(BenchCamera.fovDegrees(aspect: 1.6) == 32)
        #expect(BenchCamera.fovDegrees(aspect: 0.75) > 45)
        let level = BenchCamera(theta: 0, phi: 1.52, radius: 2.5, target: [0, 0.36, 0])
        #expect(BenchPlacement.tabletop(level.ray(through: CGPoint(x: 500, y: 0), in: size)) == nil)
    }

    @Test func placementSnapsWithinNineCentimetresAndStaysOnTheBench() {
        let target = SIMD2<Float>(0.4, 0.14)
        #expect(BenchPlacement.dropped([0.4, 0.229], target: target) == target)
        #expect(BenchPlacement.dropped([0.4, 0.231], target: target) == [0.4, 0.231])
        #expect(BenchPlacement.isPlaced([0.4, 0.151], target: target))
        #expect(!BenchPlacement.isPlaced([0.4, 0.153], target: target))
        #expect(BenchPlacement.clamped([9, -9]) == [1.2, -0.58])
        #expect(BenchPlacement.dropped([-9, 9], target: target) == [-1.2, 0.58])
    }

    @Test func pickFindsNearestItemUnderTheRay() {
        let items: [(id: String, center: SIMD2<Float>, radius: Float, height: Float)] =
            [("back", [0, -0.3], 0.1, 0.2), ("front", [0, 0.3], 0.1, 0.2)]
        let down: (origin: SIMD3<Float>, direction: SIMD3<Float>) = ([0, 1, 1.5], simd_normalize([0, -0.8, -1]))
        #expect(BenchPlacement.pick(down, items: items) == "front")
        #expect(BenchPlacement.pick(([0.5, 1, 1.5], [0, 0, -1]), items: items) == nil)
        #expect(BenchPlacement.pick(([0, 0.1, -1.5], [0, 0, 1]), items: items) == "back")
    }

    @Test func arrangingCountsPlacedItems() throws {
        let (model, _) = try model(.design)
        #expect(model.placedCount == 8)
        #expect(model.banner == .design(placed: 8))
        model.arrange(onShelf: true)
        #expect(model.placedCount == 0)
        model.finishDesign()
        #expect(model.mode == .design)
        #expect(model.toast?.text == "8개 항목이 아직 계획 위치에 없습니다")

        model.drag("khp", to: [-0.5, -0.3])
        model.drop("khp")
        #expect(model.positions["khp"] == BenchItem.find("khp")?.place?.target)
        #expect(model.placedCount == 1)
        model.arrange(onShelf: false)
        #expect(model.placedCount == 8)
        model.finishDesign()
        #expect(model.mode == .rehearsal)
        #expect(model.camera == BenchCamera.preset(.front, burette: .zero))
    }

    @Test func tappingBuretteOpensPropsInDesignAndZoomElsewhere() throws {
        let (model, _) = try model(.design)
        model.closeAll()
        model.tap("burette")
        #expect(model.state(.props).open && !model.state(.zoom).open)
        model.setMode(.record)
        model.closeAll()
        model.tap("burette")
        #expect(model.state(.zoom).open && !model.state(.props).open)
        model.tap("flask")
        #expect(model.state(.props).open)
        #expect(model.selection == "flask")
        #expect(!model.canMoveItems)
        model.tool = .move
        #expect(model.canMoveItems)
    }

    // MARK: 저장

    @Test func simulatedDrippingNeverTouchesMeasuredRecords() throws {
        let (model, _) = try model()
        try model.commit([.mass: "0.5021", .initial: "0.20"], trial: 1, source: .measured)
        model.zoomEntry = "0.20"
        model.applyZoomEntry()
        model.prepare()
        model.recordReading()
        #expect(model.simulatedTrial.readings == [.initial: "0.20"])
        model.zoomEntry = "25.00"
        model.applyZoomEntry()
        model.addDrop(fast: false)
        model.recordReading()
        #expect(model.recordedFinal == "25.05")
        #expect(model.banner == .recorded(trial: 1))
        #expect(model.measuredTrial.readings == [.mass: "0.5021", .initial: "0.20"])
        #expect(model.drip.log.first?.bold == true)

        // 다시 기록해도 최초값과 수정 이력이 남습니다.
        model.addDrop(fast: false)
        model.recordReading()
        #expect(model.recordedFinal == "25.10")
        #expect(model.simulatedTrial.originals[.final] == "25.05")
        #expect(model.simulatedTrial.edits.count == 3)
        #expect(model.band == .over)
    }

    @Test func directEntryErrorKeepsReading() throws {
        let (model, _) = try model()
        model.zoomEntry = "12.00"
        model.applyZoomEntry()
        model.zoomEntry = "11.00"
        model.applyZoomEntry()
        #expect(model.drip.readingCS == 1200)
        #expect(model.zoomEntry == "11.00")
        #expect(model.toast == nil)
        model.zoomEntry = "12.345"
        model.applyZoomEntry()
        #expect(model.drip.readingCS == 1200)
        model.clearZoomEntry()
        #expect(model.zoomEntry.isEmpty)
    }

    @Test func dripIsIgnoredOutsideRehearsalAndRecord() throws {
        let (model, _) = try model(.design)
        model.addDrop(fast: true)
        model.recordReading()
        #expect(model.drip.readingCS == 0)
        #expect(model.simulatedTrial.readings.isEmpty)
    }

    @Test func refillStoresBothReadingsAndRestartClearsOnlyThisSimulatedTrial() throws {
        let (model, _) = try model()
        model.setTrial(3)
        try model.commit([.mass: "0.5021", .initial: "26.10"], trial: 3, source: .measured)
        try model.commit([.initial: "0.20", .final: "24.00"], trial: 1, source: .simulated)
        model.zoomEntry = "26.10"
        model.applyZoomEntry()
        model.recordAndRefill()
        #expect(model.toast?.text == "초기 눈금을 먼저 기록하세요")
        model.prepare()
        model.recordReading()
        model.zoomEntry = "49.98"
        model.applyZoomEntry()
        #expect(model.drip.isLimited)
        #expect(model.banner == .limit)

        let drops = model.drops
        model.addDrop(fast: false)
        model.addDrop(fast: true)
        #expect(model.drip.readingCS == 4998)
        #expect(model.drops == drops)
        #expect(model.state(.zoom).open)

        model.recordAndRefill()
        #expect(model.simulatedTrial.readings == [.initial: "26.10", .intermediate: "49.98", .refill: "0.10"])
        #expect(model.drip.readingCS == 10)
        #expect(model.addedCS == 2388)
        model.zoomEntry = "1.07"
        model.applyZoomEntry()
        #expect(model.addedCS == 2485)
        model.recordReading()
        #expect(model.simulatedTrial.consumedML == 24.85)
        model.recordAndRefill()
        #expect(model.simulatedTrial.readings[.intermediate] == "49.98")

        model.restartTrial()
        #expect(model.simulatedTrial.readings.isEmpty)
        #expect(model.drip.readingCS == 0)
        #expect(model.measuredTrial.readings == [.mass: "0.5021", .initial: "26.10"])
        #expect(model.simulated[0].readings == [.initial: "0.20", .final: "24.00"])
    }

    @Test func sessionRestoresAfterRelaunchAndStaysSeparateFromOthers() throws {
        let container = try container()
        let (first, id) = try model(in: container)
        #expect(UUID(uuidString: id) == first.sessionID)
        first.setTrial(2)
        first.zoomEntry = "3.25"
        first.applyZoomEntry()
        first.prepare()
        first.recordReading()
        first.arrange(onShelf: true)
        let savedAt = try #require(first.savedAt)

        let (reopened, sameID) = try model(.rehearsal, in: container, stored: id)
        #expect(sameID == id)
        #expect(reopened.trial == 2)
        #expect(reopened.drip.readingCS == 325)
        #expect(reopened.drip.log == first.drip.log)
        #expect(reopened.simulatedTrial.readings == [.initial: "3.25"])
        #expect(reopened.placedCount == 0)
        #expect(reopened.savedAt == savedAt)

        let (other, otherID) = try model(in: container, stored: "not-a-uuid")
        #expect(otherID != id)
        #expect(other.drip.readingCS == 0)
        let untouched = other.simulated.allSatisfy { $0.readings.isEmpty }
        #expect(untouched)
        let (missing, replaced) = try model(in: container, stored: UUID().uuidString)
        #expect(replaced != id && missing.sessionID != first.sessionID)
        let firstID = try #require(first.sessionID)
        let stored = try KHPBenchRecords(container: container).trials(in: firstID, source: .simulated)
        #expect(stored[1].readings == [.initial: "3.25"])
    }

    @Test func savedTimeIsTheStoredRecordTime() throws {
        let container = try container()
        let records = KHPBenchRecords(container: container)
        let id = try records.createSession(title: "저장 시각")
        let saved = try records.save(1, source: .measured, in: id) { try $0.edit([.mass: "0.5000"]) }
        let time = try #require(saved.savedAt)
        let unchanged = try records.save(1, source: .measured, in: id) { try $0.edit([.mass: "0.5000"]) }
        #expect(unchanged.savedAt == nil)
        let stateTime = try records.saveBenchState(Data("{}".utf8), in: id)
        let state = try records.benchState(in: id)
        #expect(state?.savedAt == stateTime)

        let stored = try ModelContext(container).fetch(FetchDescriptor<LabSimulator.Measurement>())
        #expect(stored.count == 2)
        #expect(stored.first { $0.kind == .measured }?.recordedAt == time)
        // 진행 상태는 모의 종류로만 남아 보고서 값에 섞이지 않습니다.
        #expect(ReportBuilder.values(from: stored.filter { $0.kind == .simulated }).isEmpty)
        #expect(throws: KHPBenchRecords.StoreError.self) { try records.saveBenchState(Data(), in: UUID()) }
    }

    @Test func failedSaveKeepsPreviousValues() throws {
        let (model, _) = try model()
        model.zoomEntry = "10.00"
        model.applyZoomEntry()
        model.prepare()
        model.recordReading()
        model.recordReading()
        #expect(model.recordedFinal == nil)
        #expect(model.simulatedTrial.readings == [.initial: "10.00"])
        #expect(model.toast?.text == "종말 눈금은 초기 눈금보다 커야 합니다. 저장하지 않았습니다")
        #expect(throws: KHPBenchTrial.InputError.precision(.mass)) {
            try model.commit([.mass: "0.51234"], trial: 1, source: .measured)
        }
        #expect(model.measuredTrial.readings.isEmpty)
    }

    // MARK: 2단계 보완 — 회차별 상태, 단일 저장, 장면 준비 실패

    private func fileContainer(at url: URL, allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(url: url, allowsSave: allowsSave, cloudKitDatabase: .none)
        ])
    }

    private func set(_ model: KHPBenchModel, _ reading: String) {
        model.zoomEntry = reading
        model.applyZoomEntry()
    }

    @Test func eachTrialKeepsItsOwnReadingLogAndSegment() throws {
        let container = try container()
        let (model, id) = try self.model(in: container)
        model.setTrial(3)
        set(model, "26.10")
        model.prepare()
        model.recordReading()
        set(model, "49.98")
        let third = model.drip
        #expect(model.drip.isLimited && model.addedCS == 2388)

        // 새 회차는 시작 상태에서 출발하고, 3회차의 눈금·이력을 가져오지 않습니다.
        model.setTrial(1)
        #expect(model.drip == BenchDrip())
        #expect(model.addedCS == nil && !model.drip.isLimited && model.banner == .step(1))
        set(model, "0.20")
        model.prepare()
        model.recordReading()
        model.addDrop(fast: true)
        model.recordReading()
        #expect(model.recordedFinal == "0.70")
        let first = model.drip

        model.setTrial(3)
        #expect(model.drip == third)
        #expect(model.drip.readingCS == 4998 && model.banner == .limit)
        #expect(model.recordedFinal == nil)

        // 닫았다 다시 열어도 두 회차가 그대로입니다.
        let (reopened, _) = try self.model(in: container, stored: id)
        #expect(reopened.trial == 3 && reopened.drip == third)
        #expect(reopened.simulatedTrial.readings == [.initial: "26.10"])
        reopened.setTrial(1)
        #expect(reopened.drip == first)
        #expect(reopened.simulatedTrial.readings == [.initial: "0.20", .final: "0.70"])

        // 3회차만 다시 시작하면 1회차의 모의 상태와 실측은 남습니다.
        try reopened.commit([.mass: "0.5004"], trial: 1, source: .measured)
        reopened.setTrial(3)
        reopened.recordAndRefill()
        #expect(reopened.drip.readingCS == 10 && reopened.hasRefill)
        reopened.restartTrial()
        #expect(reopened.drip.readingCS == 0 && reopened.drip.log.count == 1)
        #expect(reopened.simulatedTrial.readings.isEmpty)
        reopened.setTrial(1)
        #expect(reopened.drip == first)
        #expect(reopened.simulatedTrial.readings == [.initial: "0.20", .final: "0.70"])
        #expect(reopened.measuredTrial.readings == [.mass: "0.5004"])
    }

    @Test func sessionWideStateFromBeforeBelongsToTheActiveTrialOnly() throws {
        let container = try container()
        let records = KHPBenchRecords(container: container)
        let id = try records.createSession(title: "이전 형식")
        try records.update(2, source: .simulated, in: id) { try $0.edit([.initial: "1.00"]) }
        try records.update(1, source: .measured, in: id) { try $0.edit([.mass: "0.5004"]) }
        let positions = try JSONEncoder().encode(KHPBenchModel.Saved().positions)
        let drip = try JSONEncoder().encode(BenchDrip(readingCS: 1234))
        let legacy = #"{"trial":2,"drip":\#(String(decoding: drip, as: UTF8.self)),"positions":\#(String(decoding: positions, as: UTF8.self))}"#
        try records.saveBenchState(Data(legacy.utf8), in: id)

        let (model, sameID) = try self.model(in: container, stored: id.uuidString)
        #expect(sameID == id.uuidString)
        #expect(model.trial == 2 && model.drip.readingCS == 1234)
        #expect(model.simulatedTrial.readings == [.initial: "1.00"])
        #expect(model.measured[0].readings == [.mass: "0.5004"])
        model.setTrial(1)
        #expect(model.drip == BenchDrip())
        model.setTrial(3)
        #expect(model.drip == BenchDrip())
    }

    @Test func refillRoundTripsBothSegmentsAfterReopen() throws {
        let container = try container()
        let (model, id) = try self.model(in: container)
        model.setTrial(3)
        set(model, "26.10")
        model.prepare()
        model.recordReading()
        set(model, "49.98")
        model.recordAndRefill()
        set(model, "1.07")
        model.recordReading()

        let (reopened, _) = try self.model(in: container, stored: id)
        #expect(reopened.simulatedTrial.readings
                == [.initial: "26.10", .intermediate: "49.98", .refill: "0.10", .final: "1.07"])
        #expect(reopened.simulatedTrial.consumedML == 24.85)
        #expect(reopened.drip.readingCS == 107 && reopened.addedCS == 2485)
        #expect(reopened.band == BenchSampleBand(addedCS: 2485, endpointCS: reopened.endpointAddedCS))
        #expect(reopened.drip.log.map(\.bold).filter { $0 }.count == 3)
    }

    @Test func failedStoreSaveChangesNeitherReadingsNorScreenState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("bench.store")

        let id: String
        do {
            let (writer, stored) = try self.model(in: try fileContainer(at: url))
            id = stored
            try writer.commit([.mass: "0.5021", .initial: "26.10"], trial: 3, source: .measured)
            writer.setTrial(1)
            set(writer, "0.20")
            writer.prepare()
            writer.recordReading()
            writer.setTrial(3)
            set(writer, "26.10")
            writer.prepare()
            writer.recordReading()
            set(writer, "49.98")
        }

        // 쓸 수 없는 저장소로 열어 저장 자체를 실패시킵니다.
        let (model, _) = try self.model(in: try fileContainer(at: url, allowsSave: false), stored: id)
        let saved = model.saved, simulated = model.simulated, measured = model.measured
        let savedAt = try #require(model.savedAt)
        #expect(model.drip.readingCS == 4998 && !model.saveFailed)

        model.recordAndRefill()
        #expect(model.saveFailed)
        #expect(model.toast?.text == "저장하지 못했습니다. 이전 값은 그대로입니다")
        #expect(model.saved == saved && model.simulated == simulated && model.savedAt == savedAt)
        #expect(!model.hasRefill && model.drip.readingCS == 4998)

        model.restartTrial()
        #expect(model.saved == saved && model.simulated == simulated && model.savedAt == savedAt)
        model.recordReading()
        #expect(model.recordedFinal == nil && model.saved == saved)
        #expect(model.measured == measured)

        // 파일을 다시 열어도 한쪽만 바뀐 값이 없습니다.
        let (reopened, _) = try self.model(in: try fileContainer(at: url), stored: id)
        #expect(reopened.saved == saved && reopened.simulated == simulated && reopened.measured == measured)
        #expect(reopened.savedAt == savedAt)
        reopened.recordAndRefill()
        #expect(reopened.hasRefill && reopened.drip.readingCS == 10 && !reopened.saveFailed)
    }

    @Test func sceneBuildsAllEightItemsAndReportsRealPreparationFailure() throws {
        let scene = BenchScene()
        try scene.build()
        #expect(scene.isReady)
        #expect(scene.itemIDs == Set(BenchItem.placed.map(\.id)) && scene.itemIDs.count == 8)

        #if DEBUG
        BenchScene.failsPreparation = true
        defer { BenchScene.failsPreparation = false }
        let failing = BenchScene()
        #expect(throws: BenchScene.PreparationError.self) { try failing.build() }
        #expect(!failing.isReady && failing.itemIDs.isEmpty)
        #endif
    }

    #if DEBUG
    @Test func scenariosUseAnIsolatedStoreAndSharedColourState() throws {
        let container = try container()
        let (model, id) = try self.model(in: container)
        model.load(.normal)
        #expect(model.sessionID != UUID(uuidString: id))
        let real = try ModelContext(container).fetch(FetchDescriptor<LabSimulator.Measurement>())
        #expect(real.isEmpty)
        #expect(model.trial == 3 && model.drip.readingCS == 2500)
        #expect(model.band == .fading)
        #expect(model.measured[2].readings == [.mass: "0.5021", .initial: "0.20"])

        model.addDrop(fast: false)
        #expect(model.band == .endpoint)
        #expect(model.drip.log.first?.text == "+0.05 → 25.05, 옅은 분홍 (30초 유지)")
        model.recordReading()
        #expect(model.recordedFinal == "25.05")
        #expect(model.measured[2].readings[.final] == nil)
        try model.commit([.final: "25.05"], trial: 3, source: .measured)
        #expect(KHPBenchStatistics.concentrationText(model.measured[2].concentration) == "0.09894")

        model.load(.limit)
        #expect(model.drip.remainingCS == 2 && model.banner == .limit)
        #expect(model.expectedEndpointCS == 5095)
        model.recordAndRefill()
        #expect(model.expectedEndpointCS == 107)
        model.load(.missing)
        #expect(model.measured[1].readings[.mass] == nil)
    }
    #endif

    // MARK: 절차 조작과 시작 상태

    @Test func stepsCompleteOnlyByTheirOwnOperation() throws {
        let (model, _) = try model(.rehearsal)
        #expect(model.step == 1 && model.banner == .step(1))
        model.fill()
        #expect(!model.prep.filled && model.toast?.text == "먼저 뷰렛을 NaOH로 헹구세요")
        model.recordReading()
        #expect(!model.hasInitial && model.step == 1)

        model.rinse()
        #expect(model.prep == BenchPrep(rinsed: true, filled: false) && model.step == 2)
        model.recordReading()
        #expect(!model.hasInitial && model.step == 2)
        model.fill()
        #expect(model.step == 3)
        model.recordReading()
        #expect(model.hasInitial && model.step == 4)

        // 뒤 단계의 기록이 있어도 앞 단계는 자동으로 완료되지 않습니다. 준비는 회차마다입니다.
        model.setTrial(2)
        #expect(model.step == 1)
        try model.commit([.initial: "0.20"], trial: 2, source: .simulated)
        #expect(model.step == 1 && !model.prep.rinsed)
        model.restartTrial()
        model.setTrial(1)
        model.restartTrial()
        #expect(model.prep == BenchPrep() && model.step == 1)
    }

    @Test func savedStateWithoutPrepsTreatsRecordedTrialsAsPrepared() throws {
        let container = try container()
        let records = KHPBenchRecords(container: container)
        let id = try records.createSession(title: "이전 형식")
        try records.update(2, source: .simulated, in: id) { try $0.edit([.initial: "1.00"]) }
        var state = KHPBenchModel.Saved()
        state.trial = 2
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        #expect(json["preps"] != nil)
        json["preps"] = nil
        try records.saveBenchState(JSONSerialization.data(withJSONObject: json), in: id)

        let (model, _) = try self.model(in: container, stored: id.uuidString)
        #expect(model.saved.preps == [BenchPrep(), BenchPrep(rinsed: true, filled: true), BenchPrep()])
        #expect(model.step == 4)
        model.setTrial(1) // 저장하면 이제 preps가 함께 기록됩니다
        #expect(model.step == 1)
        let (reopened, _) = try self.model(in: container, stored: id.uuidString)
        #expect(reopened.saved.preps == model.saved.preps && !reopened.saved.legacyPreps)
    }

    @Test func startStatesDifferForBuiltInProjectNewAndStored() throws {
        let container = try container()
        let (builtIn, _) = try model(.rehearsal, in: container)
        #expect(builtIn.placedCount == 8 && builtIn.benchReady && builtIn.step == 1)

        let project = KHPBenchModel(container: container, mode: .rehearsal)
        let projectID = UUID()
        project.start(stored: "", projectID: projectID) { _ in }
        #expect(project.placedCount == 0 && !project.benchReady)
        #expect(project.positions.count == 8 && project.banner == .unplaced(placed: 0))
        project.rinse()
        project.addDrop(fast: false)
        project.recordReading()
        #expect(!project.prep.rinsed && project.drip.readingCS == 0 && project.drops == 0)
        project.setMode(.design)
        project.finishDesign()
        #expect(project.mode == .design)

        project.drag("khp", to: BenchItem.find("khp")!.place!.target)
        project.drop("khp")
        #expect(project.placedCount == 1)
        let reopened = KHPBenchModel(container: container, mode: .rehearsal)
        reopened.start(stored: "", projectID: projectID) { _ in }
        #expect(reopened.placedCount == 1 && reopened.positions == project.positions)
        reopened.arrange(onShelf: false)
        let again = KHPBenchModel(container: container, mode: .rehearsal)
        again.start(stored: "", projectID: projectID) { _ in }
        #expect(again.benchReady && again.banner == .step(1))

        // 화면 상태는 없지만 실측 기록이 이미 있는 기존 프로젝트는 빈 실험대로 바뀌지 않습니다.
        let existingID = UUID()
        let records = KHPBenchRecords(container: container)
        _ = try records.projectSession(existingID, title: "기존 프로젝트")
        try records.update(1, source: .measured, in: existingID) { try $0.edit([.mass: "0.5004"]) }
        let existing = KHPBenchModel(container: container, mode: .rehearsal)
        existing.start(stored: "", projectID: existingID) { _ in }
        #expect(existing.benchReady && existing.measured[0].readings[.mass] == "0.5004")
    }

    @Test func firstSimulatedFinalRecordsOneRehearsalRun() throws {
        let container = try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self,
                                           SimulationRun.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let (model, _) = try model(.rehearsal, in: container)
        model.prepare()
        set(model, "0.20")
        model.recordReading()
        set(model, "25.05")
        #expect(try context.fetchCount(FetchDescriptor<SimulationRun>()) == 0)
        model.recordReading()
        let run = try #require(context.fetch(FetchDescriptor<SimulationRun>()).first)
        #expect(run.week == 4 && run.projectID == nil && run.kindRaw == "simulated")
        #expect(run.userReadingML == 24.85)
        #expect(try context.fetch(FetchDescriptor<ExperimentProgress>()).first { $0.week == 4 }?.rehearsalCompletedAt != nil)
        #expect(model.measured.allSatisfy { $0.readings.isEmpty })

        set(model, "25.10")
        model.recordReading()
        #expect(try context.fetchCount(FetchDescriptor<SimulationRun>()) == 1)

        let project = KHPBenchModel(container: container, mode: .rehearsal)
        let projectID = UUID()
        project.start(stored: "", projectID: projectID) { _ in }
        project.arrange(onShelf: false)
        project.prepare()
        set(project, "0.20")
        project.recordReading()
        set(project, "25.05")
        project.recordReading()
        let runs = try context.fetch(FetchDescriptor<SimulationRun>())
        #expect(runs.count == 2 && runs.contains { $0.projectID == projectID.uuidString })
        #expect(try context.fetch(FetchDescriptor<ExperimentProgress>()).count == 1)
    }
}
