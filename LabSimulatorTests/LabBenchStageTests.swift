import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// F2a: 공통 3D 실험대의 토대(배치·조작 대상·누적 적가·용기 연결)의 순수 로직과 저장.
@MainActor
struct LabBenchStageTests {
    private static let weeks = [2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13]
    private var definitions: [LabBenchDefinition] { Self.weeks.compactMap(LabBenchDefinition.definition(week:)) }

    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// 누적 적가 단계를 가진 시험용 정의. 기존 정의는 dose를 쓰지 않습니다.
    private let dosing = LabBenchDefinition(
        week: 99, title: "적가", scenarioRaw: "dose-test", basis: .appDefault, basisDetail: "시험", estimated: true,
        items: [.init(id: "burette", name: "뷰렛", kind: .equipment, thumbnail: .asset("Burette")),
                .init(id: "flask", name: "플라스크", kind: .equipment, thumbnail: .asset("Erlenmeyer250mL")),
                .init(id: "naoh", name: "NaOH", kind: .reagent, thumbnail: .symbol("droplet"))],
        steps: [.init(id: "dose", title: "적가", needs: ["flask"], target: "burette",
                      control: .dose(.init(key: "vol", label: "NaOH", unit: "mL", amount: 0.05, bigAmount: 1, maximum: 1.1))),
                .init(id: "judge", title: "판정")],
        observe: { _ in [] },
        vessels: { state in [.init(id: "f", label: "플라스크", color: .init(1, 2, 3), colorName: "무색",
                                   itemID: "flask", level: (state.inputs["vol"] ?? 0) / 1.1)] })

    // MARK: 배치

    @Test func autoLayoutIsInsideAndSeparated() {
        for definition in definitions {
            let positions = LabBenchLayout.autoPositions(definition.items)
            #expect(positions.count == definition.items.count)
            for point in positions.values {
                #expect(LabBenchLayout.xRange.contains(point.x) && LabBenchLayout.zRange.contains(point.y))
            }
            // 정의가 선호 위치를 준 항목끼리는 일부러 겹칠 수 있고(뷰렛과 스탠드·플라스크), 그 밖의 짝은 서로 떨어집니다.
            let items = definition.items
            for (i, a) in items.enumerated() {
                for b in items[(i + 1)...] where a.preferred == nil || b.preferred == nil {
                    #expect(LabBenchLayout.distance(positions[a.id]!, positions[b.id]!) >= LabBenchLayout.minimumGap)
                }
            }
            // 선호 위치는 그대로(상판 범위 안이면) 반영됩니다.
            for item in items { if let preferred = item.preferred { #expect(positions[item.id] == LabBenchLayout.clamped(preferred)) } }
            // 시약은 상판 뒤쪽 줄, 선호 위치가 없는 기구는 가운데 앞쪽 줄.
            let reagents = items.filter { $0.kind == .reagent }.compactMap { positions[$0.id]?.y }
            let equipment = items.filter { $0.kind == .equipment }.compactMap { positions[$0.id]?.y }
            if let r = reagents.max(), let e = equipment.min() { #expect(r < e) }
        }
    }

    /// 정의가 준 선호 위치: 5·7주차는 삼각플라스크가 뷰렛 바로 아래(같은 위치)이고 스탠드가 곁에, 2주차는 저울·비커가 가운데, 6주차는 비커가 가운데,
    /// 8·12주차 시험관대, 10주차 열량계가 가운데, 13주차는 플라스크·고무관·수조·실린더가 한 줄로 이어집니다.
    @Test func preferredPositionsFollowDefinitions() throws {
        func at(_ week: Int, _ id: String) throws -> LabBenchPoint {
            let d = try #require(LabBenchDefinition.definition(week: week))
            return try #require(LabBenchLayout.autoPositions(d.items)[id])
        }
        for week in [5, 7] {
            let burette = try at(week, "burette"), flask = try at(week, "flask"), stand = try at(week, "stand")
            #expect(flask == burette && abs(stand.x - burette.x) < 0.1 && stand.y == burette.y)
        }
        let near2 = [try at(2, "balance").x, try at(2, "beaker").x], middle = [try at(6, "beaker").x, try at(8, "rack").x, try at(12, "rack").x, try at(10, "calorimeter").x]
        #expect(near2.allSatisfy { abs($0) < 0.2 } && middle.allSatisfy { abs($0) < 0.05 })
        let chain = try ["flask", "tubing", "trough", "cylinder"].map { try at(13, $0).x }
        let rows = try ["flask", "tubing", "trough", "cylinder"].map { try at(13, $0).y }
        #expect(chain == chain.sorted() && Set(rows).count == 1)
        // 저장된 위치는 바꾸지 않습니다. 선호 위치가 있어도 저장본의 위치가 우선입니다.
        let d = LabBenchDefinition.indicatorTitration
        let saved = LabBenchState(placed: ["burette", "flask"], positions: ["burette": .init(x: 0.5, y: 0.3), "flask": .init(x: -0.5, y: 0.3)])
        #expect(LabBenchState.start(d, isProject: false, stored: saved).positions == saved.positions)
        #expect(saved.opened(d).position(of: "burette", in: d) == .init(x: 0.5, y: 0.3))
        // 선호 위치가 이미 놓인 항목과 겹치는 사용자 배치는 기존 빈 자리 규칙으로 보정합니다.
        let blocked = LabBenchState(placed: ["pipette"], positions: ["pipette": try at(5, "dropper")])
        let spot = try #require(blocked.placing("dropper", in: d).position(of: "dropper", in: d))
        #expect(LabBenchLayout.distance(spot, try at(5, "dropper")) >= LabBenchLayout.minimumGap)
    }

    /// 선호 위치 필드가 없던 이전 정의와 새 필드가 없는 이전 저장본(LabBenchState JSON)은 그대로 열립니다.
    @Test func oldSavedStateDecodes() throws {
        let json = #"{"placed":["burette"],"done":["fill"],"inputs":{"p-vol":3.5},"choices":{},"recorded":false,"positions":{"burette":{"x":0.1,"y":0.2}}}"#
        let state = try JSONDecoder().decode(LabBenchState.self, from: Data(json.utf8))
        #expect(state.positions?["burette"] == .init(x: 0.1, y: 0.2) && state.inputs["p-vol"] == 3.5)
        #expect(try JSONDecoder().decode(LabBenchState.self, from: JSONEncoder().encode(state)) == state)
    }

    @Test func startStatesAndLegacyOpen() throws {
        let definition = LabBenchDefinition.equilibrium
        let builtIn = LabBenchState.start(definition, isProject: false, stored: nil)
        #expect(builtIn.placed.count == definition.items.count && builtIn.positions?.count == definition.items.count && builtIn.done.isEmpty)
        let project = LabBenchState.start(definition, isProject: true, stored: nil)
        #expect(project.placed.isEmpty && project.positions?.isEmpty == true)
        // 위치 필드가 없는 이전 저장본은 놓인 항목에만 자동 배치 위치를 받아 열립니다. 디스크 형식은 그대로 읽힙니다.
        let legacy = try JSONDecoder().decode(LabBenchState.self, from: Data(#"{"placed":["tube","rack"],"done":["prep-mix"]}"#.utf8))
        let encoded = String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self)
        #expect(legacy.positions == nil && !encoded.contains("positions"))
        let opened = legacy.opened(definition)
        #expect(Set(opened.positions?.keys ?? [:].keys) == ["tube", "rack"] && opened.done == ["prep-mix"])
        #expect(LabBenchState.start(definition, isProject: false, stored: legacy) == legacy)
        // 모델이 열 때 같은 규칙을 적용합니다.
        let container = try container()
        try LabBenchRecords(container: container).save(JSONEncoder().encode(legacy), week: definition.week, projectID: nil, title: "실험대")
        let model = LabBenchModel(definition: definition, container: container, projectID: nil, title: "실험대")
        #expect(model.state.positions?.count == 2 && model.point(of: "tube") != nil)
        // 새 필드는 저장 뒤 그대로 복원됩니다.
        let roundTrip = try JSONDecoder().decode(LabBenchState.self, from: JSONEncoder().encode(builtIn))
        #expect(roundTrip == builtIn)
    }

    @Test func placeRemoveMoveClamp() {
        let definition = dosing
        var state = LabBenchState.start(definition, isProject: true, stored: nil)
        state = state.placing("flask", in: definition)
        #expect(state.placed == ["flask"] && state.position(of: "flask", in: definition) != nil)
        // 지정 좌표는 상판 범위로 맞춥니다.
        state = state.placing("burette", at: .init(x: 9, y: -9), in: definition)
        let corner = state.position(of: "burette", in: definition)
        #expect(corner?.x == LabBenchLayout.xRange.upperBound && corner?.y == LabBenchLayout.zRange.lowerBound)
        // 자리가 겹치면 빈 자리를 고릅니다.
        let auto = LabBenchLayout.autoPositions(definition.items)["naoh"]!
        state = state.placing("naoh", at: auto, in: definition).removing("naoh")
        #expect(state.position(of: "naoh", in: definition) == nil)
        let blocked = LabBenchState(placed: ["flask"], positions: ["flask": LabBenchLayout.autoPositions(definition.items)["naoh"]!])
        let spot = blocked.placing("naoh", in: definition).position(of: "naoh", in: definition)!
        #expect(LabBenchLayout.distance(spot, blocked.positions!["flask"]!) >= LabBenchLayout.minimumGap)
        // 옮기기는 놓인 항목만, clamp 됩니다.
        let moved = state.moving("flask", to: .init(x: -50, y: 50), in: definition)
        #expect(moved.position(of: "flask", in: definition) == LabBenchLayout.clamped(.init(x: -50, y: 50)))
        #expect(state.moving("naoh", to: .init(x: 0, y: 0), in: definition) == state)
        // 모두 놓기는 이미 놓인 항목의 위치를 바꾸지 않습니다.
        let all = moved.placingAll(in: definition)
        #expect(all.placed.count == 3 && all.positions?["flask"] == moved.positions?["flask"])
    }

    // MARK: 조작 대상

    @Test func targetMustBePlaced() {
        let definition = dosing
        var state = LabBenchState.start(definition, isProject: false, stored: nil)
        state.placed.remove("burette")
        #expect(definition.perform("dose", in: state) == .failure(.blocked([.missingItems(["뷰렛"])])))
        #expect(definition.blocks(definition.steps[0], in: state).first?.message == "실험대에 놓이지 않음: 뷰렛")
        state.placed.insert("burette")
        #expect(definition.blocks(definition.steps[0], in: state).isEmpty)
    }

    // MARK: 누적 적가

    @Test func doseAccumulatesAndCompletesOnlyByRecord() throws {
        let definition = dosing
        var state = LabBenchState.start(definition, isProject: false, stored: nil)
        #expect(definition.perform("dose", in: state) == .failure(.noDose) && state.done.isEmpty)
        state = try definition.addDose("dose", in: state).get()
        state = try definition.addDose("dose", in: state).get()
        #expect(state.inputs["vol"] == 0.1 && state.done.isEmpty && definition.vessels(state)[0].level == 0.1 / 1.1)
        state = try definition.addDose("dose", big: true, in: state).get()
        #expect(state.inputs["vol"] == 1.1)
        // 최대값을 넘는 추가는 거부하고 상태는 그대로입니다.
        #expect(definition.addDose("dose", in: state) == .failure(.overLimit(maximum: 1.1, unit: "mL")))
        #expect(LabBenchError.overLimit(maximum: 1.1, unit: "mL").message == "최대 1.1 mL를 넘을 수 없습니다")
        // 비우기는 0으로 되돌립니다.
        let cleared = try definition.clearDose("dose", in: state).get()
        #expect(cleared.inputs["vol"] == nil && cleared.done.isEmpty)
        state = try definition.perform("dose", in: state).get()
        #expect(state.done == ["dose"])
        #expect(definition.addDose("dose", in: state) == .failure(.alreadyDone) && definition.clearDose("dose", in: state) == .failure(.alreadyDone))
        // 단계 순서·놓임 규칙은 적가에도 적용됩니다.
        var missing = LabBenchState.start(definition, isProject: false, stored: nil)
        missing.placed.remove("flask")
        #expect(definition.addDose("dose", in: missing) == .failure(.blocked([.missingItems(["플라스크"])])))
    }

    @Test func doseIsSavedAndRestored() throws {
        let container = try container()
        let first = LabBenchModel(definition: dosing, container: container, projectID: nil, title: "실험대")
        let step = dosing.steps[0]
        first.addDose(step)
        first.addDose(step, big: true)
        #expect(first.state.inputs["vol"] == 1.05 && first.savedAt != nil)
        let reopened = LabBenchModel(definition: dosing, container: container, projectID: nil, title: "실험대")
        #expect(reopened.state.inputs["vol"] == 1.05 && reopened.state.done.isEmpty)
        first.addDose(step, big: true) // 한도 초과
        #expect(first.state.inputs["vol"] == 1.05 && first.toast != nil)
        reopened.perform(step)
        #expect(reopened.state.done == ["dose"])
    }

    @Test func dragIsNotSavedUntilDrop() throws {
        let container = try container()
        let model = LabBenchModel(definition: dosing, container: container, projectID: nil, title: "실험대")
        let before = model.state
        model.drag("flask", to: .init(x: 0.3, y: 0.1))
        #expect(model.state == before && model.point(of: "flask") == .init(x: 0.3, y: 0.1) && model.dragging == "flask")
        model.drop("flask")
        #expect(model.state.positions?["flask"] == .init(x: 0.3, y: 0.1) && model.dragging == nil)
        #expect(LabBenchModel(definition: dosing, container: container, projectID: nil, title: "실험대").state.positions?["flask"] == .init(x: 0.3, y: 0.1))
    }

    // MARK: 정의 검사

    @Test func definitionsReferenceRealItemsAndModels() throws {
        let usdz = Set(EquipmentItem.catalog.flatMap { $0.items.map(\.id) })
        let modelDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources/Models")
        for definition in definitions {
            let ids = Set(definition.items.map(\.id))
            #expect(ids.count == definition.items.count, "\(definition.week)주차 item id 중복")
            for step in definition.steps {
                if let target = step.target { #expect(ids.contains(target), "\(definition.week)주차 \(step.id): \(target)") }
            }
            for item in definition.items {
                if let name = item.modelName {
                    #expect(usdz.contains(name))
                    #expect(FileManager.default.fileExists(atPath: modelDir.appendingPathComponent("\(name).usdz").path), "\(name).usdz")
                }
            }
            // 끝까지 수행하며 나오는 모든 용기의 itemID가 그 정의의 항목이어야 합니다.
            var state = LabBenchState.start(definition, isProject: false, stored: nil)
            for step in definition.steps {
                let input: LabBenchInput = switch step.control {
                case .perform, .dose: .none
                case .quantity(let quantity): .quantity(quantity.testValue(in: state))
                case .choice(let choice): .choice(choice.options[0])
                }
                // 적가 단계(뷰렛·6주차 방울)는 실제로 한 번 적가해야 기록할 수 있습니다.
                if case .dose(let dose) = step.control {
                    state = dose.burette == nil ? try definition.fillingDrops(step, in: state) : try definition.addDose(step.id, big: true, in: state).get()
                }
                state = try definition.perform(step.id, input: input, in: state).get()
                for vessel in definition.vessels(state) {
                    #expect(vessel.itemID.map(ids.contains) == true, "\(definition.week)주차 용기 \(vessel.id)")
                }
            }
        }
    }
}
