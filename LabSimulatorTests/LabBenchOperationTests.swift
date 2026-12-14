import Foundation
import simd
import SwiftData
import Testing
@testable import LabSimulator

/// 조작이 실제 실험대 상태에 반영되는지: 방울 적가·동작 이름·9주차 초시계·카메라 맞춤.
@MainActor
struct LabBenchOperationTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func start(_ d: LabBenchDefinition, through last: String) throws -> LabBenchState {
        var state = LabBenchState.start(d, isProject: false, stored: nil)
        for step in d.steps {
            if step.id == last { break }
            guard !step.optional else { continue }
            let input: LabBenchInput = switch step.control {
            case .perform, .dose: .none
            case .quantity(let q): .quantity(q.testValue(in: state))
            case .choice(let c): .choice(c.options[0])
            }
            state = try d.fillingDrops(step, in: state)
            state = try d.perform(step.id, input: input, in: state).get()
        }
        return state
    }

    private func drip(_ d: LabBenchDefinition, _ id: String, _ count: Int, _ state: LabBenchState) throws -> LabBenchState {
        try (0..<count).reduce(state) { s, _ in try d.addDose(id, in: s).get() }
    }

    private func notReady(_ result: Result<LabBenchState, LabBenchError>) -> Bool {
        if case .failure(.notReady) = result { return true }
        return false
    }

    // MARK: 방울 적가

    @Test func bufferIndicatorIsDroppedOneByOne() throws {
        let d = LabBenchDefinition.buffer
        var state = try start(d, through: "indicator")
        var colors: [LabBenchColor] = []
        for n in 1...3 {
            state = try d.addDose("indicator", in: state).get()
            #expect(state.inputs["indicator-drops"] == Double(n))
            colors.append(d.vessels(state)[0].color)
            #expect(notReady(d.perform("indicator", in: state)) == (n < 3))
        }
        // 방울마다 색이 진해지고 3방울에서 완성됩니다(색 이름은 글자로도 전합니다).
        #expect(colors[0] != colors[1] && colors[1] != colors[2])
        #expect(d.vessels(state)[0].colorName == UniversalIndicatorColor.name(at: BufferBench.pH(.buffer, BufferBench.conditions(state)) ?? 0))
        #expect(d.addDose("indicator", in: state) == .failure(.overLimit(maximum: 3, unit: "방울")))
        let done = try d.perform("indicator", in: state).get()
        #expect(done.done.contains("indicator") && d.observe(done).contains { $0.id == "indicator" })
        // 비우기는 완료 전에만 됩니다.
        #expect(try d.clearDose("indicator", in: state).get().inputs["indicator-drops"] == nil)
        #expect(d.clearDose("indicator", in: done) == .failure(.alreadyDone))
    }

    @Test func oldSavedBufferIndicatorStillReadsAsDone() throws {
        let d = LabBenchDefinition.buffer
        // 방울 수 키가 없던 이전 저장본: 단계만 완료이며 완전한 색(3방울)으로 읽습니다.
        var old = try start(d, through: "indicator")
        old.done.append("indicator")
        #expect(old.inputs["indicator-drops"] == nil)
        #expect(BufferBench.indicatorCount(old) == 3 && d.isComplete(old) == false && d.current(old)?.id == "titrant")
        #expect(d.vessels(old)[0].colorName != "무색 (지시약 넣기 전)")
        let decoded = try JSONDecoder().decode(LabBenchState.self, from: JSONEncoder().encode(old))
        #expect(decoded == old)
    }

    @Test func indicatorTitrationDropsAreTwoToThree() throws {
        let d = LabBenchDefinition.indicatorTitration
        var state = try start(d, through: "p-indicator")
        state = try drip(d, "p-indicator", 1, state)
        #expect(notReady(d.perform("p-indicator", in: state)))
        state = try drip(d, "p-indicator", 1, state)
        #expect(try d.perform("p-indicator", in: state).get().done.contains("p-indicator"))
        state = try drip(d, "p-indicator", 1, state)
        #expect(d.addDose("p-indicator", in: state) == .failure(.overLimit(maximum: 3, unit: "방울")))
        // 이전 저장본(방울 수 키 없이 완료)도 지시약이 들어간 것으로 읽습니다.
        var old = try start(d, through: "p-initial")
        old.inputs["p-indicator-drops"] = nil
        #expect(old.done.contains("p-indicator"))
        #expect(d.observe(old).contains { $0.id == "p-indicator" })
    }

    @Test func equilibriumReddeningFollowsDrops() throws {
        let d = LabBenchDefinition.equilibrium
        var state = try start(d, through: "e1-fe")
        var names: [String] = []
        for n in 1...5 {
            state = try d.addDose("e1-fe", in: state).get()
            names.append(d.vessels(state)[1].colorName)
            #expect(notReady(d.perform("e1-fe", in: state)) == (n < 5))
        }
        #expect(names[0] == "주황색에서 적색으로 (1/5방울)" && names[4] == "진한 적색")
        #expect(d.observe(try d.perform("e1-fe", in: state).get()).first { $0.id == "t2" }?.text == "1번보다 진한 적색 · 침전 없음")
    }

    @Test func cobaltColorFollowsEachDropAndNeedsBlueThenPink() throws {
        let d = LabBenchDefinition.equilibrium
        var state = try start(d, through: "e2-hcl")
        var seen: [String] = []
        for _ in 0..<20 {
            state = try d.addDose("e2-hcl", in: state).get()
            let name = d.vessels(state)[0].colorName
            if seen.last != name { seen.append(name) }
        }
        #expect(seen == ["분홍", "보라색", "파랑"])
        let recorded = try d.perform("e2-hcl", in: state).get()
        #expect(d.observe(recorded).first { $0.id == "co1" }?.text == "파랑" && recorded.inputs["e2-hcl-drops"] == 20)
        #expect(d.observe(recorded).first { $0.id == "co1" }?.title == "진한 HCl 20방울 후")   // 방울 수가 관찰로 남습니다
        // 증류수: 분홍으로 돌아올 때까지.
        var water = try start(d, through: "e2-water")
        water = try drip(d, "e2-water", 5, water)
        #expect(notReady(d.perform("e2-water", in: water)))
        water = try drip(d, "e2-water", 20, water)
        #expect(try d.perform("e2-water", in: water).get().done.contains("e2-water"))
        #expect(try d.clearDose("e2-water", in: water).get().inputs["e2-water-drops"] == nil)
    }

    @Test func oldSavedQuantityDropsOpenAsDone() throws {
        let d = LabBenchDefinition.equilibrium
        // 이전 저장본: 수량 입력으로 e1-ag-drops=4가 저장되고 단계가 완료된 상태.
        let state = try start(d, through: "e1-ag-judge")
        var old = state
        old.inputs["e1-ag-drops"] = 4
        old.inputs["e1-fe-drops"] = nil
        old.inputs["e1-kscn-drops"] = nil
        let tubes = d.vessels(old)
        #expect(tubes.map(\.colorName) == ["주황색", "진한 적색", "진한 적색", "무색에 가까움", "우윳빛 흰색"])
        #expect(d.observe(old).first { $0.id == "t5" }?.title == "5번 시험관 (AgNO₃ 4방울)")
        #expect(d.analysisValues(old).contains { $0.key == "addition" && $0.text == "AgNO₃ 4방울" })
        let decoded = try JSONDecoder().decode(LabBenchState.self, from: JSONEncoder().encode(old))
        #expect(decoded == old && d.current(decoded)?.id == "e1-ag-judge")
    }

    // MARK: 동작 이름

    @Test func everyPerformStepHasAnActionName() {
        for d in [LabBenchDefinition.volumetric, .stoichiometry, .indicatorTitration, .buffer, .redox,
                  .equilibrium, .kinetics, .calorimetry, .recrystallization, .metalReactivity, .gasLaw] {
            for step in d.steps {
                guard case .perform = step.control else { continue }
                #expect(d.actionName(step) != "수행" && !d.actionName(step).isEmpty, "\(d.week)주차 \(step.id)")
            }
        }
        let d = LabBenchDefinition.stoichiometry
        #expect(d.actionName(d.steps.first { $0.id == "ca-weigh" }!) == "수행")   // 수량 단계는 perform이 아니므로 대상이 아님
        #expect(LabBenchDefinition.volumetric.actionName(LabBenchDefinition.volumetric.steps[0]) == "영점 맞추기")
    }

    // MARK: 9주차 초시계

    @Test func stopwatchRejectsEarlyStopAndStoresReading() throws {
        let d = LabBenchDefinition.kinetics
        let step = try #require(d.steps.first { $0.id == "c1" })
        guard case .quantity(let q) = step.control, let watch = q.stopwatch else { Issue.record("초시계 단계가 아님"); return }
        let hidden = try KineticsModel.time(KineticsModel.concentrationRuns[0])
        #expect(watch.hiddenAfter == hidden && q.key == "c1-reading")
        let state = LabBenchState.start(d, isProject: false, stored: nil)
        #expect(d.perform("c1", input: .quantity(hidden - 0.1), in: state) == .failure(.notReady("아직 표시가 보입니다")))
        let done = try d.perform("c1", input: .quantity(hidden + 3.2), in: state).get()
        #expect(done.inputs["c1-reading"] == hidden + 3.2)
        // 관찰: 모델의 반응시간과 사용자가 멈춘 판독이 나란히 있습니다. 계산(차수·Ea)은 모델 시간만 씁니다.
        let text = try #require(d.observe(done).first { $0.id == "c1" }?.text)
        #expect(text.hasPrefix("반응시간 40.0 s") && text.contains("내가 멈춘 판독 43.2 s"))
        #expect(abs(try KineticsModel.arrhenius().activationKJ - 50) < 1e-6)
    }

    @Test func stopwatchSpeedDoesNotChangeSimulatedReading() throws {
        let d = LabBenchDefinition.kinetics
        let step = try #require(d.steps.first { $0.id == "c1" })
        let hidden = try KineticsModel.time(KineticsModel.concentrationRuns[0])
        let t0 = Date(timeIntervalSinceReferenceDate: 5000)
        var readings: [Double] = []
        for speed in [1.0, 4, 8] {
            let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
            model.timerSpeed = speed
            model.startTimer(step, at: t0)
            #expect(model.timerRunning && model.animating)
            // 표시가 사라지기 전에는 정지가 거부되고 시계는 계속 돕니다.
            model.stopTimer(step, at: t0.addingTimeInterval(hidden / speed * 0.5))
            #expect(model.timerRunning && !model.state.done.contains("c1"))
            let live = model.vessels(at: t0.addingTimeInterval(hidden / speed * 0.5))[0]
            #expect(live.turbidity != nil && live.turbidity! > 0.4 && live.turbidity! < 0.6)
            model.stopTimer(step, at: t0.addingTimeInterval(hidden / speed))
            #expect(!model.timerRunning && model.state.done.contains("c1"))
            readings.append(try #require(model.state.inputs["c1-reading"]))
        }
        #expect(readings.allSatisfy { $0 == readings[0] && $0 >= hidden && $0 < hidden + 0.1 })
        // 경과 시간은 저장하지 않고 판독값만 남습니다.
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        model.startTimer(step, at: t0)
        #expect(model.state.inputs.keys.filter { $0.hasPrefix("kinetics-") }.isEmpty)
    }

    @Test func turbidityRisesUntilMarkVanishes() {
        #expect(KineticsModel.turbidity(elapsed: 0, hiddenAfter: 40) == 0)
        #expect(KineticsModel.turbidity(elapsed: 40, hiddenAfter: 40) == 1 && KineticsModel.turbidity(elapsed: 90, hiddenAfter: 40) == 1)
        #expect(KineticsModel.turbidity(elapsed: 21, hiddenAfter: 40, stepwise: true) == 0.5)
        #expect(KineticsModel.turbidity(elapsed: 39, hiddenAfter: 40, stepwise: true) == 0.75)
    }

    // MARK: 카메라

    /// 시점의 화면 안(가로세로비 aspect)에 점이 들어오는지.
    private func visible(_ camera: BenchCamera, _ x: Double, _ y: Double, _ z: Double, aspect: Double) -> Bool {
        func sub(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { a - b }
        let position = camera.position
        let forward = simd_normalize(sub(camera.target, position))
        let right = simd_normalize(simd_cross(forward, [0, 1, 0]))
        let up = simd_cross(right, forward)
        let v = sub([Float(x), Float(y), Float(z)], position)
        let depth = simd_dot(v, forward)
        guard depth > 0.05 else { return false }
        let tanV = Double(tan(BenchCamera.fovDegrees * .pi / 360))
        return abs(Double(simd_dot(v, right) / depth)) <= tanV * aspect && abs(Double(simd_dot(v, up) / depth)) <= tanV
    }

    @Test func kineticsVesselShowsMarkUntilTurbid() {
        let d = LabBenchDefinition.kinetics
        func vessel(_ turbidity: Double) -> LabBenchVessel? {
            var state = LabBenchState.start(d, isProject: false, stored: nil)
            state.inputs[KineticsModel.turbidityKey] = turbidity
            return d.vessels(state).first
        }
        let clear = vessel(0), half = vessel(0.5), milky = vessel(1)
        #expect(clear?.mark == 1 && half?.mark == 0.5 && milky?.mark == 0)
        // 맑음·중간·우윳빛이 색으로도 구별되고, 맑을 때는 우윳빛 혼합물 색이 아닙니다.
        #expect(clear?.color != half?.color && half?.color != milky?.color)
        #expect(milky?.color == LabBenchColor(246, 245, 240) && clear?.color != LabBenchColor(246, 245, 240))
        // 측정이 끝난 혼합물에는 표시를 그리지 않습니다.
        var done = LabBenchState.start(d, isProject: false, stored: nil)
        done.done = ["c1"]
        #expect(d.vessels(done).first?.mark == nil)
    }

    @Test func cameraFitsPlacedItems() {
        let sets: [[LabBenchPoint]] = [
            [],                                                                    // 비어 있으면 상판 전체
            [.init(x: -0.98, y: 0.2), .init(x: 0.98, y: 0.2), .init(x: 0, y: -0.4)],  // 자유 실험대: 양 끝
            [.init(x: -0.7, y: 0.1)],                                              // 왼쪽 한 개
            [.init(x: 0.1, y: 0.1), .init(x: 0.3, y: 0.1)],                        // 한쪽에 모임
        ]
        for points in sets {
            let box = LabBenchCameraFit.bounds(points)
            for preset in [BenchCamera.Preset.front, .top] {
                let camera = LabBenchCameraFit.camera(preset, points: points)
                for x in [box.x.lowerBound, box.x.upperBound] {
                    for z in [box.z.lowerBound, box.z.upperBound] {
                        for y in preset == .top ? [0.0] : [0.0, 0.4] {
                            #expect(visible(camera, x, y, z, aspect: 1.5), "\(preset) \(points.count)개 (\(x), \(y), \(z))")
                        }
                    }
                }
            }
        }
        // 모인 항목은 상판 전체 시점보다 가까이 맞춥니다.
        #expect(LabBenchCameraFit.camera(.front, points: sets[3]).radius < LabBenchCameraFit.camera(.front, points: []).radius)
    }

    @Test func cameraIsOnlyRefitOnLookOrPlaceAll() throws {
        let model = LabBenchModel(definition: .free, container: try container(), projectID: UUID(), title: "자유")
        for item in LabBenchDefinition.free.items.prefix(3) { model.toggle(item) }
        let before = model.camera
        model.camera.zoom(by: 0.7)                       // 사용자가 직접 확대
        let zoomed = model.camera
        model.toggle(LabBenchDefinition.free.items[5])   // 놓아도 시점은 그대로
        #expect(model.camera == zoomed && zoomed != before)
        model.look(.top)
        #expect(model.camera == LabBenchCameraFit.camera(.top, points: model.placedItems.compactMap { model.point(of: $0.id) }))
        model.placeAll()
        #expect(model.camera.phi == LabBenchCameraFit.camera(.top, points: []).phi)   // 마지막으로 누른 시점(위)으로 맞춤
    }

    @Test func removingItemWithProgressNeedsConfirmation() throws {
        let d = LabBenchDefinition.volumetric
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        #expect(!model.hasProgress(on: "balance"))
        model.perform(d.steps[0])
        #expect(model.hasProgress(on: "balance") && !model.hasProgress(on: "flask"))
    }
}
