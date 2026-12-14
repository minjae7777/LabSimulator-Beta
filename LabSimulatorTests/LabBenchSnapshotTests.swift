import CoreGraphics
import Foundation
import ImageIO
import Metal
import RealityKit
import SwiftData
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LabSimulator

/// 화면 점검용 스냅샷. 환경변수 LAB_BENCH_SNAPSHOT_DIR가 있을 때만 PNG를 만들고, 없으면 즉시 통과합니다.
/// 실행: xcodebuild test ... -only-testing:LabSimulatorTests/LabBenchSnapshotTests TEST_RUNNER_LAB_BENCH_SNAPSHOT_DIR=<경로>
/// 3D는 RealityRenderer(화면 밖)로, 2D는 ImageRenderer로 그립니다. UI 테스트·시뮬레이터·앱 조작은 쓰지 않습니다.
@MainActor
struct LabBenchSnapshotTests {
    private static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["LAB_BENCH_SNAPSHOT_DIR"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        } catch {
            // 샌드박스 때문에 쓸 수 없으면 임시 폴더로 대신하고 경로를 출력합니다.
            let fallback = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lab-bench-snapshots")
            try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
            print("SNAPSHOT_DIR_FALLBACK \(fallback.path)")
            return fallback
        }
    }

    /// 환경변수 LAB_BENCH_SNAPSHOT_TAG가 있으면 파일 이름 앞에 붙여 조정 전후를 구분합니다.
    private static var tag: String {
        let value = ProcessInfo.processInfo.environment["LAB_BENCH_SNAPSHOT_TAG"] ?? ""
        return value.isEmpty ? "" : value + "-"
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// 사용자가 단계를 순서대로 수행한 것처럼 모델을 진행합니다(수량은 기본값, 적가는 큰 단위로 몇 번).
    private func advance(_ model: LabBenchModel, through last: String?, drops: Int = 4) {
        for step in model.definition.steps where !step.optional {
            if step.id == last, case .dose(let dose) = step.control {
                if dose.burette == nil { model.fillDrops(step) } else { for _ in 0..<drops { model.addDose(step, big: true) } }
                return
            }
            switch step.control {
            case .perform: break
            case .dose(let dose):
                if dose.burette == nil { model.fillDrops(step) } else { for _ in 0..<drops { model.addDose(step, big: true) } }
            case .quantity(let q): model.draftQuantity[q.key] = q.testValue(in: model.state)
            case .choice(let c): model.draftChoice[c.key] = c.options[0]
            }
            model.perform(step)
            if step.id == last { return }
        }
    }

    /// 특정 단계에서 방울을 n번만 넣은 진행 중 상태(기록 전).
    private func partial(_ id: String, _ count: Int) -> (LabBenchModel) -> Void {
        { model in
            guard let step = model.definition.steps.first(where: { $0.id == id }) else { return }
            for _ in 0..<count { model.addDose(step) }
        }
    }

    /// 9주차 첫 측정: 혼합을 시작해 모델 시간의 절반이 지난 모습(배속 ×8), 또는 표시가 사라진 순간에 멈춘 뒤.
    private func timer(stopped: Bool) -> (LabBenchModel) -> Void {
        { model in
            guard let step = model.definition.steps.first(where: { $0.id == "c1" }),
                  let hidden = try? KineticsModel.time(KineticsModel.concentrationRuns[0]) else { return }
            model.timerSpeed = 8
            if stopped {
                let start = Date.now.addingTimeInterval(-hidden / 8 - 0.4)
                model.startTimer(step, at: start)
                model.stopTimer(step, at: .now)
                model.focusedStepID = "c1"
            } else {
                model.startTimer(step, at: Date.now.addingTimeInterval(-hidden / 8 * 0.6))
            }
        }
    }

    // MARK: 3D

    /// 지정 경로에 쓸 수 없으면(앱 샌드박스) PNG를 base64 한 줄로 출력합니다. 출력에서 SNAPSHOT_B64 줄을 디코딩해 파일로 복원합니다.
    private static func png(_ image: CGImage, to url: URL) throws {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        do { try (data as Data).write(to: url) } catch {
            print("SNAPSHOT_B64 \(url.lastPathComponent) \((data as Data).base64EncodedString())")
        }
    }

    /// 장면을 텍스처에 그려 CGImage로 돌려줍니다. 비어 있거나 검은 화면이면 nil.
    private func render(_ stage: LabBenchStage, width: Int, height: Int) async throws -> CGImage? {
        let renderer = try RealityRenderer()
        renderer.entities.append(stage.root)
        renderer.activeCamera = stage.cameraEntity
        renderer.cameraSettings.colorBackground = .color(CGColor(red: 0.96, green: 0.96, blue: 0.95, alpha: 1))
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        // 재질·그림자 준비를 위해 몇 프레임을 그립니다.
        for _ in 0..<4 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                do {
                    try renderer.updateAndRender(deltaTime: 0.1, cameraOutput: output, onComplete: { _ in continuation.resume() })
                } catch {
                    continuation.resume()
                }
            }
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard bytes.contains(where: { $0 != 0 }),
              let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        return context.makeImage()
    }

    /// 한 주차·상태의 정면과 위 시점을 저장하고 저장한 파일 경로를 돌려줍니다.
    private func snapshot3D(week: Int, label: String, through last: String?, select: String? = nil,
                            setup: ((LabBenchModel) -> Void)? = nil, in directory: URL) async throws -> [String] {
        let definition = try #require(LabBenchDefinition.definition(week: week))
        let model = LabBenchModel(definition: definition, container: try container(), projectID: nil, title: "t")
        if let last { advance(model, through: last, drops: week == 7 ? 24 : 19) }
        setup?(model)
        if let select { model.select(select) }
        var written: [String] = []
        for (name, preset) in [("front", BenchCamera.Preset.front), ("top", .top)] {
            model.look(preset)
            let stage = LabBenchStage()
            let snapshot = LabBenchStage.Snapshot(model, reduceMotion: true, aspect: 1200 / 700)
            try await stage.prepare(snapshot)
            guard let image = try await render(stage, width: 1200, height: 700) else {
                Issue.record("\(week)주차 \(label) \(name): 렌더링 결과가 비었거나 검습니다")
                continue
            }
            let url = directory.appendingPathComponent("\(Self.tag)3d-w\(week)-\(label)-\(name).png")
            try Self.png(image, to: url)
            written.append(url.path)
        }
        return written
    }

    @Test func snapshot3DScenes() async throws {
        guard let directory = Self.directory else { return }
        var all: [String] = []
        typealias Setup = (LabBenchModel) -> Void
        let plan: [(week: Int, label: String, last: String?, select: String?, setup: Setup?)] = [
            (2, "start", nil, nil, nil), (2, "adjust", "adjust-pipette-1", "pipette", nil),
            (3, "start", nil, nil, nil), (3, "mix", "mix", "beaker", nil),
            (5, "start", nil, nil, nil), (5, "dosing", "p-dose", "burette", nil),
            (6, "start", nil, nil, nil), (6, "indicator-partial", "mix", "dropper", partial("indicator", 1)),
            (6, "dosed", "dose-hcl", "hcl", nil),
            (7, "start", nil, nil, nil), (7, "dosing", "s-dose", "burette", nil),
            (8, "start", nil, nil, nil), (8, "fe-partial", "prep-split", "dropper", partial("e1-fe", 3)),
            (8, "tubes", "e1-ag", nil, nil), (8, "hcl-partial", "e2-co", "dropper", partial("e2-hcl", 10)),
            (9, "start", nil, nil, nil), (9, "running", nil, "flask", timer(stopped: false)), (9, "after", "c2", "flask", nil),
            (10, "start", nil, nil, nil), (10, "mid", "mix", "calorimeter", nil),
            (11, "start", nil, nil, nil), (11, "mid", "vacuum", "vacuum", nil),
            (12, "start", nil, nil, nil), (12, "mid", "zn-agno3", "zn", nil),
            (13, "start", nil, nil, nil), (13, "mid", "setup", "flask", nil),
        ]
        // 환경변수 LAB_BENCH_SNAPSHOT_WEEKS(예: "2,13")가 있으면 그 주차만 그립니다.
        let only = (ProcessInfo.processInfo.environment["LAB_BENCH_SNAPSHOT_WEEKS"] ?? "").split(separator: ",").compactMap { Int($0) }
        for item in plan where only.isEmpty || only.contains(item.week) {
            guard let definition = LabBenchDefinition.definition(week: item.week) else { continue }
            if let last = item.last, !definition.steps.contains(where: { $0.id == last }) { Issue.record("\(item.week)주차 단계 \(last) 없음"); continue }
            all += try await snapshot3D(week: item.week, label: item.label, through: item.last, select: item.select, setup: item.setup, in: directory)
        }
        print("SNAPSHOT_FILES\n" + all.joined(separator: "\n"))
    }

    // MARK: 2D

    /// 조작 창·절차 창·기록 창·하단 용기 상태 줄의 내용을 ImageRenderer로 그립니다(라이트). ImageRenderer는 ScrollView 안을 그리지 못하므로
    /// 창 틀(스크롤) 없이 내용 뷰만 창 폭(조작·절차 300, 기록 520)으로 그립니다. touch는 iPad 가로(손가락 크기 배치)와 Mac(포인터)의 차이입니다.
    private func snapshot2D(week: Int, label: String, through last: String?, drops: Int, select: String?,
                            setup: ((LabBenchModel) -> Void)? = nil, in directory: URL) throws -> [String] {
        let definition = try #require(LabBenchDefinition.definition(week: week))
        let model = LabBenchModel(definition: definition, container: try container(), projectID: nil, title: "t")
        if let last { advance(model, through: last, drops: drops) }
        setup?(model)
        if let select { model.select(select) }
        var written: [String] = []
        for (device, touch) in [("ipad", true), ("mac", false)] {
            let windows: [(String, AnyView, CGFloat)] = [
                ("operate", AnyView(LabBenchOperateWindow(model: model)), 300),
                ("steps", AnyView(LabBenchStepsWindow(model: model)), 300),
                ("record", AnyView(LabBenchRecordWindow(model: model)), 520),
                ("status", AnyView(LabBenchVesselStatusRow(vessels: model.displayVessels)), 760),
            ]
            for (name, content, width) in windows {
                let view = content
                    .padding(12)
                    .frame(width: width, alignment: .topLeading)
                    .background(Color.white)
                    .foregroundStyle(BenchTone.text)
                    .environment(\.colorScheme, .light)
                    .environment(\.benchTouch, touch)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
                guard let image = renderer.cgImage else { Issue.record("\(week)주차 \(label) \(name) 렌더링 실패"); continue }
                let url = directory.appendingPathComponent("\(Self.tag)2d-w\(week)-\(label)-\(name)-\(device).png")
                try Self.png(image, to: url)
                written.append(url.lastPathComponent)
            }
        }
        return written
    }

    @Test func snapshot2DWindows() throws {
        guard let directory = Self.directory else { return }
        var all: [String] = []
        typealias Setup = (LabBenchModel) -> Void
        let plan: [(week: Int, label: String, last: String?, drops: Int, select: String?, setup: Setup?)] = [
            (2, "lens", "fill-pipette-1", 0, "pipette", nil), (3, "errors", nil, 0, "beaker", nil), (6, "colors", "mix", 0, "dropper", nil),
            (5, "start", nil, 0, "burette", nil), (5, "dosing", "p-dose", 19, "burette", nil), (5, "errors", "m-final", 20, nil, nil),
            (6, "indicator-partial", "mix", 0, "dropper", partial("indicator", 1)),
            (7, "dosing", "s-dose", 24, "burette", nil), (7, "errors", "h-calc", 24, nil, nil),
            (8, "hcl-partial", "e2-co", 0, "dropper", partial("e2-hcl", 8)), (8, "ag", "e1-hpo4-judge", 0, "dropper", nil),
            (8, "hcl-done", "e2-hcl", 0, nil, nil),
            (9, "running", nil, 0, "flask", timer(stopped: false)), (9, "stopped", nil, 0, "flask", timer(stopped: true)),
            (10, "read", "cold-fill", 0, "thermometer", nil), (12, "dip", "prep-agno3", 0, "zn", nil), (13, "connect", "setup-cylinder", 0, "flask", nil),
        ]
        let only = (ProcessInfo.processInfo.environment["LAB_BENCH_SNAPSHOT_WEEKS"] ?? "").split(separator: ",").compactMap { Int($0) }
        for item in plan where only.isEmpty || only.contains(item.week) {
            guard let definition = LabBenchDefinition.definition(week: item.week) else { continue }
            if let last = item.last, !definition.steps.contains(where: { $0.id == last }) { Issue.record("\(item.week)주차 단계 \(last) 없음"); continue }
            all += try snapshot2D(week: item.week, label: item.label, through: item.last, drops: item.drops, select: item.select, setup: item.setup, in: directory)
        }
        print("SNAPSHOT_FILES\n" + all.joined(separator: "\n"))
    }

    // MARK: F3·F4 화면

    private func render2D<V: View>(_ content: V, width: CGFloat, name: String, in directory: URL) throws -> String {
        let view = content
            .padding(12)
            .frame(width: width, alignment: .topLeading)
            .background(Color.white)
            .foregroundStyle(BenchTone.text)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.cgImage else { Issue.record("\(name) 렌더링 실패"); return name }
        try Self.png(image, to: directory.appendingPathComponent("\(Self.tag)\(name).png"))
        return name
    }

    @Test func snapshotFreeBenchAndStartStates() async throws {
        guard let directory = Self.directory else { return }
        var all: [String] = []
        // 자유 실험대: 빈 상태와 기구 몇 개를 놓은 상태(3D), 보관함·절차·기록 창(2D).
        let free = LabBenchModel(definition: .free, container: try container(), projectID: UUID(), title: "자유")
        let freeItems = LabBenchDefinition.free.items
        for item in stride(from: 0, to: freeItems.count, by: max(1, freeItems.count / 6)).prefix(6).map({ freeItems[$0] }) { free.toggle(item) }
        for (label, model) in [("free-placed", free)] {
            model.look(.front)
            let stage = LabBenchStage()
            try await stage.prepare(LabBenchStage.Snapshot(model, reduceMotion: true, aspect: 1200 / 700))
            if let image = try await render(stage, width: 1200, height: 700) {
                let url = directory.appendingPathComponent("\(Self.tag)3d-\(label)-front.png")
                try Self.png(image, to: url)
                all.append(url.lastPathComponent)
            } else { Issue.record("\(label) 렌더링 실패") }
        }
        let emptyFree = LabBenchModel(definition: .free, container: try container(), projectID: UUID(), title: "자유")
        all.append(try render2D(LabBenchCabinetWindow(model: emptyFree), width: 300, name: "2d-free-cabinet", in: directory))
        all.append(try render2D(LabBenchStepsWindow(model: emptyFree), width: 300, name: "2d-free-steps", in: directory))
        all.append(try render2D(LabBenchRecordWindow(model: emptyFree), width: 520, name: "2d-free-record", in: directory))
        // 유형을 선택한 새 프로젝트(8주차)는 빈 실험대에서 시작하고, 기본 제공은 모두 놓인 실험대입니다.
        for (label, project) in [("new-project", UUID() as UUID?), ("built-in", nil)] {
            let model = LabBenchModel(definition: .equilibrium, container: try container(), projectID: project, title: "t")
            // 기본 제공의 3D 시작 장면은 snapshot3DScenes(8주차 start)가 이미 그립니다. 한 테스트에서 장면을 세 번 만들면 호스트가 종료되어 새 프로젝트만 그립니다.
            if project != nil {
                model.look(.front)
                let stage = LabBenchStage()
                try await stage.prepare(LabBenchStage.Snapshot(model, reduceMotion: true, aspect: 1200 / 700))
                if let image = try await render(stage, width: 1200, height: 700) {
                    let url = directory.appendingPathComponent("\(Self.tag)3d-w8-\(label)-front.png")
                    try Self.png(image, to: url)
                    all.append(url.lastPathComponent)
                } else { Issue.record("8주차 \(label) 렌더링 실패") }
            }
            all.append(try render2D(LabBenchCabinetWindow(model: model), width: 300, name: "2d-w8-\(label)-cabinet", in: directory))
        }
        print("SNAPSHOT_FILES\n" + all.joined(separator: "\n"))
    }

    @Test func snapshotReagentListsAndAnalysisSections() throws {
        guard let directory = Self.directory else { return }
        var all: [String] = []
        for week in [8, 9, 11] {
            let groups = try #require(LabBenchDefinition.definition(week: week)).reagentGroups
            all.append(try render2D(VStack(alignment: .leading, spacing: 8) { BenchReagentList(confirmed: groups.confirmed, estimated: groups.estimated) },
                                    width: 420, name: "2d-reagents-w\(week)", in: directory))
        }
        // 분석 세션: 완료 기록에서 불러온 모의 결과 구획, 9주차 회귀 표와 회귀 결과.
        let container = try container()
        let context = ModelContext(container)
        for week in [8, 9] {
            let definition = try #require(LabBenchDefinition.definition(week: week))
            let model = LabBenchModel(definition: definition, container: container, projectID: nil, title: "t")
            model.placeAll()
            for step in definition.steps where !step.optional {
                switch step.control {
                case .quantity(let q): model.draftQuantity[q.key] = q.testValue(in: model.state)
                case .choice(let c): model.draftChoice[c.key] = c.options[0]
                case .dose: model.fillDrops(step)
                default: break
                }
                model.perform(step)
            }
            model.finish()
            let template = try AnalysisFixtures.template(week)
            let session = MeasurementSession(week: week, title: "세션")
            context.insert(session)
            try SimulatedAnalysisImport.load(into: session, template: template, in: context)
            let rows = SimulatedAnalysisImport.rows(in: session, template: template)
            all.append(try render2D(AnalysisSimulatedContent(rows: rows, loadedAt: SimulatedAnalysisImport.simulated(in: session).map(\.recordedAt).max(),
                                                             estimatedNotice: definition.estimated),
                                    width: 560, name: "2d-analysis-simulated-w\(week)", in: directory))
        }
        let template = try AnalysisFixtures.template(9)
        let rows: [(String, String, [String])] = [("temperature", "temperature", ["20", "30", "40", "50"]),
                                                   ("temperature", "time", ["40", "22.1", "12.6", "7.4"])]
        let result = try AnalysisFixtures.result(template, AnalysisFixtures.records(rows, for: template))
        let spec = try #require(template.tables.first { $0.kind == .regression })
        all.append(try render2D(AnalysisTableView(report: result.reportTable(spec, number: 2, combinedStats: false)), width: 560,
                                name: "2d-analysis-regression-w9", in: directory))
        let (_, short) = (template, try AnalysisFixtures.result(template, AnalysisFixtures.records([("temperature", "time", ["40"])], for: template)))
        all.append(try render2D(AnalysisTableView(report: short.reportTable(spec, number: 2, combinedStats: false)), width: 560,
                                name: "2d-analysis-regression-w9-short", in: directory))
        print("SNAPSHOT_FILES\n" + all.joined(separator: "\n"))
    }
}
