import AppKit
import Foundation
import RealityKit
import SwiftUI
import simd

/// 실험실 3D 화면의 순수 로직. 시점 변환과 광선-박스 교차(장비 선택).
nonisolated enum LabRoomGeometry {
    /// 방 줌(궤도 반지름) 범위(m). 화면 쪽에서 BenchCamera.zoom 뒤에 클램프합니다.
    static let zoomRange: ClosedRange<Float> = 1...40

    /// 위치·목표 좌표를 궤도 카메라로 바꿉니다. phi가 BenchCamera.polar 밖이면 target.y를 옮겨
    /// 눈 위치를 유지하고 경계값으로 맞춥니다(시선이 조금 더 아래를 봅니다).
    @MainActor
    static func benchCamera(position: SIMD3<Float>, target: SIMD3<Float>) -> BenchCamera {
        var target = target
        var offset = position - target
        var radius = simd_length(offset)
        var phi = acos(max(-1, min(1, offset.y / max(radius, 1e-6))))
        let clamped = min(max(phi, BenchCamera.polar.lowerBound), BenchCamera.polar.upperBound)
        if clamped != phi {
            let h = hypot(offset.x, offset.z)
            target.y = position.y - h / tan(clamped)
            offset = position - target
            radius = simd_length(offset)
            phi = clamped
        }
        var camera = BenchCamera()
        camera.target = target
        camera.radius = radius
        camera.phi = phi
        camera.theta = atan2(offset.x, offset.z)
        return camera
    }

    /// 광선과 축 정렬 박스(slab 방식)의 진입 거리. 맞지 않으면 nil, 시작점이 박스 안이면 0.
    static func intersect(origin: SIMD3<Float>, direction: SIMD3<Float>, center: SIMD3<Float>, size: SIMD3<Float>) -> Float? {
        let lo = center - size / 2, hi = center + size / 2
        var near = -Float.infinity, far = Float.infinity
        for axis in 0..<3 {
            if abs(direction[axis]) < 1e-8 {
                // 축에 평행: slab 안에 있을 때만 통과.
                if origin[axis] < lo[axis] || origin[axis] > hi[axis] { return nil }
            } else {
                let t1 = (lo[axis] - origin[axis]) / direction[axis]
                let t2 = (hi[axis] - origin[axis]) / direction[axis]
                near = max(near, min(t1, t2))
                far = min(far, max(t1, t2))
            }
        }
        guard far >= 0, near <= far else { return nil }
        return max(near, 0)
    }

    /// 카메라가 바깥쪽(바깥면을 넘어선 쪽)에 있는 외벽 id. 눈높이 시점은 방 안이라 비어 있고, 조감처럼 바깥에서 내려다볼 때만 가까운 외벽이 나옵니다.
    static func hiddenExteriorWalls(camera: SIMD3<Float>, walls: [LabRoomLayout.Wall]) -> Set<String> {
        Set(walls.compactMap { wall in
            guard wall.kind == "exterior", let axis = wall.axis, let face = wall.outerFace, let side = wall.outerSide,
                  Float(side) * (camera[axis] - face) > 0 else { return nil }
            return wall.id
        })
    }

    enum Hit: Equatable {
        case equipment(String)
        case part(String)
    }

    struct PartBox {
        let key: String
        let center: SIMD3<Float>
        let size: SIMD3<Float>
        var hidden = false
    }

    static func resolveClick(origin: SIMD3<Float>, direction: SIMD3<Float>,
                             equipment: [LabRoomLayout.Equipment], parts: [PartBox]) -> Hit? {
        let nearest = equipment.compactMap { item in
            intersect(origin: origin, direction: direction, center: item.boxCenter, size: item.boxSize).map { (item.id, $0) }
        }.min { $0.1 < $1.1 }
        let part = parts.filter { !$0.hidden }.compactMap { box in
            intersect(origin: origin, direction: direction, center: box.center, size: box.size).map { (box.key, $0) }
        }.min { $0.1 < $1.1 }
        if let part, part.1 <= (nearest?.1 ?? .infinity) + 0.05 { return .part(part.0) }
        return nearest.map { .equipment($0.0) }
    }

    static func pick(origin: SIMD3<Float>, direction: SIMD3<Float>, equipment: [LabRoomLayout.Equipment]) -> LabRoomLayout.Equipment? {
        guard case .equipment(let id) = resolveClick(origin: origin, direction: direction, equipment: equipment, parts: []) else {
            return nil
        }
        return equipment.first { $0.id == id }
    }
}

// MARK: - 화면

extension View {
    /// 불투명한 시스템 창 배경을 쓰는 패널. 모서리 4 pt.
    func labPanel() -> some View {
        background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 4))
    }
}

/// 실험실 3D 화면. 보행(키보드 이동·드래그 둘러보기)과 조감(궤도 드래그·휠·핀치 확대) 두 모드이고, 클릭 선택은 같습니다.
/// 로직은 LabBenchScene3D의 구성(RealityView·DragGesture·MagnifyGesture·휠)을 따르되 공통 추출 없이 복사했습니다.
struct LabRoomScreen: View {
    private struct Loaded {
        let layout: LabRoomLayout
        let stage: LabRoomStage
        let failures: [String]
        let entities: Int
    }

    private enum Phase { case loading, failed, ready(Loaded) }

    private static let views: [(name: String, title: String, label: String, id: String)] = [
        ("CAM_aerial", "조감", "조감 시점", "lab-room-camera-aerial"),
        ("CAM_main_eye", "주 실험실 눈높이", "주 실험실 눈높이 시점", "lab-room-camera-main-eye"),
        ("CAM_anal_eye", "기기분석실 눈높이", "기기분석실 눈높이 시점", "lab-room-camera-anal-eye"),
    ]

    private struct Session {
        let apparatus: TitrationScene
        let previousCamera: BenchCamera
        let wasWalking: Bool
        let entities: Int
        var run: TitrationRun
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var session: Session?
    @State private var preparing = false
    @State private var preparationError: String?
    @State private var phase = Phase.loading
    @State private var camera = BenchCamera()
    @State private var isWalking = true
    @State private var showsHelp = false
    @State private var showsMap = false
    @State private var roomNotice: String?
    @State private var notice: Notice?
    private struct Notice: Equatable {
        let text: String
        let id = UUID()
    }
    @State private var controller = LabWalkController()
    @State private var openParts: Set<String> = []
    @State private var selectedID: String?
    @State private var blockedMessage: String?
    @State private var pinchRadius: Float?
    #if DEBUG
    @State private var frameStats = LabRoomFrameStats()
    @State private var frameText = ""
    #endif

    var body: some View {
        ZStack {
            switch phase {
            case .loading:
                ProgressView()
            case .failed:
                ContentUnavailableView("실험실 배치를 불러오지 못했습니다", systemImage: "exclamationmark.triangle",
                                       description: Text("배치 파일을 읽을 수 없습니다"))
            case .ready(let loaded):
                scene(loaded)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("실험실")
        .accessibilityIdentifier("destination-lab-room")
        .focusedSceneValue(\.labRoomActions, menuActions)
        .onChange(of: selectedID) { blockedMessage = nil }
        .task { await load() }
    }

    private func load() async {
        guard let layout = try? LabRoomLayout.load() else { phase = .failed; return }
        let stage = LabRoomStage()
        let failures = await stage.build(layout)
        guard !Task.isCancelled else { return }
        if let aerial = layout.cameras.first(where: { $0.name == Self.views[0].name }) {
            camera = LabRoomGeometry.benchCamera(position: aerial.position, target: aerial.target)
        }
        #if DEBUG
        let requested = ProcessInfo.processInfo.environment["LAB_SPACE_SELECT"]
        selectedID = layout.equipment.first { $0.id == requested }?.id
        if TitrationPanel.traceRequested, selectedID == TitrationScene.benchID {
            preparing = true
        }
        #endif
        openParts = stage.appliedOpenParts
        isWalking = controller.load(layout)
        phase = .ready(Loaded(layout: layout, stage: stage, failures: failures, entities: stage.entityCount))
    }

    private func scene(_ loaded: Loaded) -> some View {
        GeometryReader { proxy in
            let aspect = Float(proxy.size.width / max(proxy.size.height, 1))
            let selected = loaded.layout.equipment.first { $0.id == selectedID }
            ZStack(alignment: .topLeading) {
                RealityView { content in
                    content.camera = .virtual
                    content.add(loaded.stage.root)
                    loaded.stage.apply(camera: isWalking ? nil : camera, aspect: aspect, selection: session == nil ? selected : nil,
                                       openParts: openParts, reduceMotion: reduceMotion)
                    // 대상·방이 바뀔 때만 안내를 게시합니다. DEBUG 프레임 문자열은 120프레임마다 갱신합니다.
                    controller.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak walk = controller] event in
                        walk?.update(deltaTime: Float(event.deltaTime), stage: loaded.stage)
                        #if DEBUG
                        if let text = frameStats.add(event.deltaTime) { frameText = text }
                        #endif
                    }
                } update: { _ in
                    loaded.stage.apply(camera: isWalking ? nil : camera, aspect: aspect, selection: session == nil ? selected : nil,
                                       openParts: openParts, reduceMotion: reduceMotion)
                }
                .background(Color(nsColor: .windowBackgroundColor))
                .contentShape(.rect)
                .gesture(drag(in: proxy.size, loaded: loaded))
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { value in
                        // 보행 중 핀치는 상태를 바꾸지 않습니다. pinchRadius가 서면 드래그와 클릭이 막힙니다.
                        guard !isWalking, !showsMap else { return }
                        let start = pinchRadius ?? camera.radius
                        pinchRadius = start
                        zoom(by: 1 / Float(max(value.magnification, 0.01)), from: start)
                    }
                    .onEnded { _ in pinchRadius = nil })
                #if os(macOS)
                .background(LabRoomScrollWheel { event in
                    guard !showsMap else { return }
                    if isWalking { controller.scrollLook(event) }
                    else { zoom(by: 1 - Float(event.scrollingDeltaY) * 0.012) }
                })
                .background(LabWalkKeys(controller: controller, toggleMode: { toggleMode(stage: loaded.stage) },
                                        toggleMap: { toggleMap(loaded.stage) }, escape: { escape(loaded.stage) },
                                        interact: { interact(loaded) }, useBench: useBench,
                                        toggleHelp: { showsHelp.toggle() }))
                #endif
                .accessibilityHidden(true)
                overlay(loaded, selected: selected)
                    .accessibilityHidden(showsMap)
                    .task(id: preparing) {
                        if preparing, let selected { await startTitration(on: selected, stage: loaded.stage) }
                    }
            }
            .overlay(alignment: .bottomTrailing) {
                if isWalking && !showsMap {
                    Text("WASD 이동 · 드래그 둘러보기 · F 열기 · M 지도 · V 조감 · H 도움말")
                        .font(.callout)
                        .padding(10)
                        .labPanel()
                        .padding(15)
                }
            }
            .overlay { interactionOverlay(loaded, size: proxy.size) }
            .overlay(alignment: .top) {
                if let roomNotice, isWalking && !showsMap {
                    Text(roomNotice).font(.headline).padding(8).labPanel().padding(.top, 4)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: controller.guidance.room) { previous, next in
                if previous != nil, let next, isWalking {
                    roomNotice = next
                    AccessibilityNotification.Announcement(next).post()
                }
            }
            .task(id: roomNotice) {
                guard roomNotice != nil else { return }
                do { try await Task.sleep(for: .seconds(2)); roomNotice = nil } catch {}
            }
            .overlay {
                if showsMap, let walker = controller.walker {
                    ZStack {
                        Color.clear.contentShape(.rect).onTapGesture {}
                        LabRoomMap(layout: loaded.layout, walker: walker, room: controller.guidance.room,
                                   walking: isWalking, openParts: openParts, selection: selectedID) { toggleMap(loaded.stage) }
                            .aspectRatio(CGFloat((loaded.layout.walk.bounds.max.x - loaded.layout.walk.bounds.min.x)
                                         / (loaded.layout.walk.bounds.max.y - loaded.layout.walk.bounds.min.y)), contentMode: .fit)
                            .frame(width: proxy.size.width * 0.9, height: proxy.size.height * 0.9)
                    }
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if showsHelp { helpPanel.padding(15) }
            }
        }
    }

    private func toggleMap(_ stage: LabRoomStage) {
        guard session == nil else { return }
        controller.setMapOpen(!showsMap, stage: stage)
        notice = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { showsMap.toggle() }
    }

    private func escape(_ stage: LabRoomStage) -> Bool {
        if showsMap { toggleMap(stage); return true }
        if showsHelp { showsHelp = false; return true }
        return false
    }

    private func prepareBench() {
        preparationError = nil
        blockedMessage = nil
        preparing = true
    }

    private var acceptsInteraction: Bool {
        isWalking && !showsMap && session == nil && !preparing && controller.guidance.focus != nil
    }

    private func useBench() {
        guard acceptsInteraction, controller.guidance.focus?.nearBench == true else { return }
        selectedID = TitrationScene.benchID
        prepareBench()
    }

    private func interact(_ loaded: Loaded) {
        guard acceptsInteraction, let key = controller.guidance.focus?.key else { return }
        toggleTarget(key, in: loaded)
    }

    private func toggleTarget(_ key: String, in loaded: Loaded) {
        if let door = loaded.layout.doors.first(where: { $0.id == key }) {
            let leaves = LabInteraction.toggledLeaves(door, open: openParts)
            if leaves.allSatisfy(openParts.contains), let walker = controller.walker,
               LabInteraction.occupiesDoor(door, position: walker.position) {
                showNotice("문틀에서 벗어나야 닫을 수 있습니다")
                return
            }
            leaves.forEach(togglePart)
        } else {
            togglePart(key)
        }
    }

    private func showNotice(_ text: String) {
        notice = Notice(text: text)
        AccessibilityNotification.Announcement(text).post()
    }

    private func walkClick(_ ray: (origin: SIMD3<Float>, direction: SIMD3<Float>), loaded: Loaded) {
        let boxes = loaded.stage.interactionBoxes
        let hit = LabRoomGeometry.resolveClick(origin: ray.origin, direction: ray.direction,
                                               equipment: loaded.layout.equipment, parts: boxes)
        switch hit {
        case .part(let key):
            guard let walker = controller.walker, let box = boxes.first(where: { $0.key == key }) else { return }
            if LabRoomLayout.FloorRect(center: box.center, size: box.size).distance(to: walker.position) > LabInteraction.reach {
                selectedID = key.split(separator: "/").count == 2 ? key.components(separatedBy: "/").first : nil
                showNotice("가까이 가서 여세요")
            } else if LabInteraction.visible(box, from: walker.position, barriers: LabInteraction.barriers(loaded.layout, open: openParts)) {
                toggleTarget(key, in: loaded)
            }
        case .equipment(let id): selectedID = id
        case nil: selectedID = nil
        }
    }

    private func promptRows(_ loaded: Loaded) -> [LabInteractionRow] {
        guard acceptsInteraction, let focus = controller.guidance.focus else { return [] }
        var rows: [LabInteractionRow] = []
        if let key = focus.key {
            if let door = loaded.layout.doors.first(where: { $0.id == key }) {
                let closing = door.leaves.allSatisfy { openParts.contains("room/\($0.node)") }
                let blocked = closing && focus.doorwayOccupied
                rows.append(.init(key: "F", action: closing ? "문 닫기" : "문 열기",
                                  name: blocked ? "문틀에서 벗어나야 닫을 수 있습니다" : door.name, blocked: blocked))
            } else {
                let path = key.split(separator: "/", maxSplits: 1)
                if path.count == 2, let item = loaded.layout.equipment.first(where: { $0.id == path[0] }),
                   let model = item.model, let part = loaded.layout.models[model]?.parts.first(where: { $0.node == path[1] }) {
                    let blockers = loaded.layout.blockers(for: key, openParts: openParts)
                    let detail = blockers.isEmpty ? item.name : "먼저 닫을 부품: " + blockers.map(\.label).joined(separator: ", ")
                    rows.append(.init(key: "F", action: "\(part.label) " + (openParts.contains(key) ? "닫기" : "열기"),
                                      name: detail, blocked: !blockers.isEmpty))
                }
            }
        }
        if focus.nearBench { rows.append(.init(key: "E", action: "적정 시작", name: "중앙 실험대 B1")) }
        return rows
    }

    private func interactionOverlay(_ loaded: Loaded, size: CGSize) -> some View {
        let rows = promptRows(loaded)
        let showing = acceptsInteraction && (!rows.isEmpty || notice != nil)
        return ZStack(alignment: .top) {
            if isWalking, !showsMap, controller.guidance.focus != nil {
                Circle().fill(.primary).stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1)
                    .frame(width: 6, height: 6)
                    .position(x: size.width / 2, y: size.height / 2)
                    .accessibilityHidden(true)
            }
            if showing {
                Group {
                    if let notice { Text(notice.text).padding(10).labPanel() }
                    else { LabInteractionCard(rows: rows) }
                }
                .padding(.top, size.height / 2 + 40)
                .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: showing ? 0.15 : 0.1), value: showing)
        .task(id: rows) {
            guard !rows.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(500))
                AccessibilityNotification.Announcement(rows.map { "\($0.key), \($0.action), \($0.name)" }.joined(separator: ". ")).post()
            } catch {}
        }
        .task(id: notice) {
            guard notice != nil else { return }
            do { try await Task.sleep(for: .seconds(2)); notice = nil } catch {}
        }
    }

    private var helpPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("단축키").font(.headline)
            Text("보행 중").bold()
            Text("W A S D · ↑ ↓  이동")
            Text("← →  좌우 보기")
            Text("Page Up · Page Down  위아래 보기")
            Text("Shift  빠른 걸음")
            Text("C  몸 낮추기")
            Text("드래그 · 트랙패드 두 손가락  둘러보기")
            Text("F  열기·닫기     E  B1 적정 시작")
            Text("지도").bold()
            Text("M · Esc  지도 닫기")
            Text("장비 위에 포인터를 올려 이름 확인")
            Text("언제나").bold()
            Text("M  지도     V  보행·조감 전환 (적정 중 제외)")
            Text("Esc  지도 또는 도움말 닫기")
            Text("⌘0  처음 위치로 (적정 중 제외)")
            Text("H · ?  도움말 열고 닫기")
            Button("닫기") { showsHelp = false }
                .buttonStyle(.bordered)
        }
        .font(.callout)
        .padding(12)
        .labPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab-room-help")
    }

    private var menuActions: LabRoomActions? {
        guard case .ready(let loaded) = phase, session == nil else { return nil }
        return LabRoomActions(isWalking: isWalking, reduceMotion: reduceMotion, stage: ObjectIdentifier(loaded.stage),
                              hasTarget: !promptRows(loaded).isEmpty, guidance: controller.guidance,
                              toggleMap: { toggleMap(loaded.stage) }, interact: { interact(loaded) }, useBench: useBench,
                              toggleMode: { toggleMode(stage: loaded.stage) },
                              toggleHelp: { showsHelp.toggle() }, goToSpawn: { goToSpawn(stage: loaded.stage) })
    }

    private func toggleMode(stage: LabRoomStage) {
        guard session == nil else { return }
        if showsMap { toggleMap(stage) }
        setWalking(!isWalking, stage: stage)
    }

    private func goToSpawn(stage: LabRoomStage) {
        guard session == nil else { return }
        if showsMap { toggleMap(stage) }
        controller.moveToSpawn()
        setWalking(true, stage: stage)
    }

    /// 조감 → 보행 전환은 컨트롤러가, 보행 → 조감은 stage의 카메라 전환이 프레임마다 옮깁니다.
    private func setWalking(_ walking: Bool, stage: LabRoomStage) {
        guard walking != isWalking else { return }
        stage.nextCameraDuration = walking || reduceMotion ? nil : TimeInterval(LabWalkController.transitionSeconds)
        controller.clearFocus(stage)
        controller.releaseInput()
        notice = nil
        controller.setWalking(walking, animated: !reduceMotion)
        // 핀치 중에 모드가 바뀌어도 이전 핀치의 시작값을 남기지 않습니다.
        pinchRadius = nil
        isWalking = walking
    }

    private func overlay(_ loaded: Loaded, selected: LabRoomLayout.Equipment?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let session {
                TitrationPanel(run: Binding(get: { self.session?.run ?? session.run }, set: { next in
                    guard let session = self.session else { return }
                    let dispensed = next.readingCS > session.run.readingCS
                    session.apparatus.update(next, dispense: dispensed, reduceMotion: reduceMotion)
                    self.session?.run = next
                })) { endTitration(stage: loaded.stage) }
                    .labPanel()
            } else {
                roomControls(loaded, selected: selected)
            }
            if !loaded.failures.isEmpty {
                Label("일부 모델을 불러오지 못했습니다: \(loaded.failures.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .padding(10)
                    .labPanel()
            }
            VStack(alignment: .leading, spacing: 10) {
                if let preparationError { Text(preparationError) }
                let models = loaded.layout.equipment.filter { $0.model != nil }.count
                Text("장비 \(loaded.layout.equipment.count)대 · 모델 \(models) · 박스 \(loaded.layout.equipment.count - models)")
                    .font(.callout)
                    .accessibilityValue(Text(verbatim: "entities=\(session?.entities ?? loaded.entities)"))
                    .accessibilityIdentifier("lab-room-ready")
                #if DEBUG
                Text(frameText.isEmpty ? "frame -" : frameText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityValue(Text(verbatim: frameText))
                    .accessibilityIdentifier("lab-room-frame")
                #endif
            }
            .padding(10)
            .labPanel()
        }
        .padding(15)
    }

    private func roomControls(_ loaded: Loaded, selected: LabRoomLayout.Equipment?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ForEach(Self.views, id: \.name) { view in
                    let target = loaded.layout.cameras.first { $0.name == view.name }
                    Button(view.title) {
                        if let target {
                            setWalking(false, stage: loaded.stage)
                            camera = LabRoomGeometry.benchCamera(position: target.position, target: target.target)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(target == nil)
                    .accessibilityLabel(view.label)
                    .accessibilityIdentifier(view.id)
                }
                LabRoomDoorMenu(doors: loaded.layout.doors, openParts: openParts, preparing: preparing,
                                hasPart: loaded.stage.hasPart, toggle: togglePart)
                    .fixedSize()
                Button(LabWalkController.modeTitle(isWalking: isWalking)) { toggleMode(stage: loaded.stage) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(isWalking ? "조감 보기" : "걸어서 둘러보기")
                    .accessibilityValue(isWalking ? "보행" : "조감")
                    .accessibilityIdentifier("lab-room-mode")
                Button("지도 (M)") { toggleMap(loaded.stage) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("lab-room-map-button")
            }
            .font(.callout)
            .padding(10)
            .labPanel()
            if let selected {
                VStack(alignment: .leading) {
                    Text("\(selected.name) · \(selected.id) · \(loaded.layout.roomName(selected.room) ?? selected.room)")
                        .font(.body)
                    if selected.id == TitrationScene.benchID {
                        Button(preparing ? "기구 준비 중" : "적정 시작") {
                            prepareBench()
                        }
                        .disabled(preparing)
                        .accessibilityIdentifier("lab-room-titration-start")
                    }
                    if let blockedMessage {
                        Text(blockedMessage)
                            .font(.callout)
                            .accessibilityIdentifier("lab-room-part-blocked")
                    }
                    if selected.id == TitrationScene.benchID {
                        ScrollView {
                            VStack(alignment: .leading) { partButtons(loaded, selected: selected) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: 220, maxHeight: 168)
                    } else {
                        partButtons(loaded, selected: selected)
                    }
                }
                .padding(10)
                .labPanel()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("lab-room-selection")
            }
        }
    }

    private func partButtons(_ loaded: Loaded, selected: LabRoomLayout.Equipment) -> some View {
        ForEach(loaded.layout.models[selected.model ?? ""]?.parts ?? [], id: \.node) { part in
            let key = "\(selected.id)/\(part.node)"
            let status = openParts.contains(key) ? "열림" : "닫힘"
            Button("\(part.label) · \(status)") { togglePart(key) }
                .accessibilityLabel(part.label)
                .accessibilityValue(status)
                .accessibilityIdentifier("lab-room-part-\(selected.id)-\(part.node)")
                .disabled(preparing || !loaded.stage.hasPart(key))
        }
    }

    private func startTitration(on bench: LabRoomLayout.Equipment, stage: LabRoomStage) async {
        defer { preparing = false }
        do {
            let apparatus = try await TitrationScene(bench: bench)
            try Task.checkCancellation()
            let run = try TitrationRun(curve: TitrationRun.standardCurve.get())
            apparatus.update(run, dispense: false, reduceMotion: reduceMotion)
            if showsMap { toggleMap(stage) }
            controller.clearFocus(stage)
            stage.root.addChild(apparatus.root)
            session = Session(apparatus: apparatus, previousCamera: camera, wasWalking: isWalking,
                              entities: stage.entityCount, run: run)
            setWalking(false, stage: stage)
            changeModeCamera(to: apparatus.camera, stage: stage)
        } catch {
            if !Task.isCancelled { preparationError = error.localizedDescription }
        }
    }

    private func endTitration(stage: LabRoomStage) {
        guard let session else { return }
        session.apparatus.stopDrop()
        session.apparatus.root.removeFromParent()
        self.session = nil
        changeModeCamera(to: session.previousCamera, stage: stage)
        if session.wasWalking { setWalking(true, stage: stage) }
    }

    private func changeModeCamera(to next: BenchCamera, stage: LabRoomStage) {
        stage.nextCameraDuration = reduceMotion ? nil : 0.35
        camera = next
        #if DEBUG
        frameStats = LabRoomFrameStats()
        frameText = ""
        #endif
    }

    /// BenchCamera.zoom(by:)는 반경 상한이 4.5 m라 방 크기에 맞지 않아, 같은 방향·민감도로 방 범위(LabRoomGeometry.zoomRange)에 직접 클램프합니다.
    private func zoom(by factor: Float, from start: Float? = nil) {
        guard !isWalking, !showsMap else { return }
        let range = LabRoomGeometry.zoomRange
        camera.radius = min(max((start ?? camera.radius) * factor, range.lowerBound), range.upperBound)
    }

    private func togglePart(_ key: String) {
        guard session == nil, !preparing else { return }
        guard case .ready(let loaded) = phase else { return }
        if isWalking, openParts.contains(key), let walker = controller.walker,
           let door = loaded.layout.doors.first(where: { $0.leaves.contains { "room/\($0.node)" == key } }),
           LabInteraction.occupiesDoor(door, position: walker.position) {
            showNotice("문틀에서 벗어나야 닫을 수 있습니다")
            return
        }
        let blockers = loaded.layout.blockers(for: key, openParts: openParts)
        if !blockers.isEmpty {
            let message = "열 수 없습니다. 먼저 닫을 부품: " + blockers.map(\.label).joined(separator: ", ")
            blockedMessage = message
            AccessibilityNotification.Announcement(message).post()
            return
        }
        blockedMessage = nil
        if !openParts.insert(key).inserted { openParts.remove(key) }
    }

    private func drag(in size: CGSize, loaded: Loaded) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard pinchRadius == nil, !showsMap else { return }
                // 직전 위치는 컨트롤러에 둡니다. 보행 중 드래그는 SwiftUI 상태를 바꾸지 않습니다.
                let delta = controller.drag(to: value.translation)
                if !isWalking { camera.orbit(dx: delta.x, dy: delta.y) }
            }
            .onEnded { value in
                defer { controller.endDrag() }
                guard !showsMap, pinchRadius == nil, abs(value.translation.width) + abs(value.translation.height) <= 4 else { return }
                guard session == nil, !preparing else { return }
                guard let ray = isWalking ? controller.ray(through: value.location, in: size)
                        : camera.ray(through: value.location, in: size) else { return }
                if isWalking { walkClick(ray, loaded: loaded); return }
                let hit = LabRoomGeometry.resolveClick(origin: ray.origin, direction: ray.direction,
                                                       equipment: loaded.layout.equipment,
                                                       parts: loaded.stage.partBoxes(for: selectedID))
                switch hit {
                case .part(let key): togglePart(key)
                case .equipment(let id): selectedID = id
                case nil: selectedID = nil
                }
            }
    }
}

/// USDZ 원본 캐시(키 = USDZ 이름). 화면을 다시 열어도 다시 읽지 않습니다. 원본은 씬에 붙이지 않고 항상 clone을 붙입니다.
@MainActor
enum LabRoomModelCache {
    static var originals: [String: Entity] = [:]
}

/// 장면 엔티티. 모델 원본은 이름마다 한 번만 로드하고(LabRoomModelCache), 장비는 복제·박스로 놓습니다.
@MainActor
final class LabRoomStage {
    let root = Entity()
    /// 조감에서는 apply가, 보행에서는 LabWalkController가 움직입니다.
    let cameraEntity = PerspectiveCamera()
    private let highlight = ModelEntity(mesh: .generateBox(size: 1))
    private let targetHighlight = ModelEntity(mesh: .generateBox(size: 1))
    private var leafBoxes: [String: LabRoomGeometry.PartBox] = [:]
    private(set) var interactionBoxes: [LabRoomGeometry.PartBox] = []
    private var doors: [LabRoomLayout.Door] = []

    func highlightTarget(_ key: String?) {
        guard let key, let box = interactionBoxes.first(where: { $0.key == key }) else {
            targetHighlight.removeFromParent()
            return
        }
        targetHighlight.position = box.center
        targetHighlight.scale = box.size * 1.02
        if targetHighlight.parent == nil { root.addChild(targetHighlight) }
    }

    /// 다음 궤도 카메라 적용을 이 시간(초) 동안 옮깁니다. nil이면 바로 바꿉니다.
    var nextCameraDuration: TimeInterval?
    /// 화각이 달라지는 전환(보행 → 조감). move(to:)는 화각을 옮기지 않아 위치·방향·화각을 프레임마다 함께 보간합니다.
    private var cameraTransition: (start: LabCameraPose, end: LabCameraPose, duration: Float, elapsed: Float)?

    var cameraPose: LabCameraPose {
        get { LabCameraPose(transform: cameraEntity.transform, fov: cameraEntity.camera.fieldOfViewInDegrees) }
        set {
            cameraEntity.transform = newValue.transform
            cameraEntity.camera.fieldOfViewInDegrees = newValue.fov
        }
    }

    func advanceCameraTransition(_ deltaTime: Float) {
        guard var current = cameraTransition else { return }
        current.elapsed += deltaTime
        let progress = current.elapsed / current.duration
        cameraPose = .blend(current.start, current.end, progress: progress)
        cameraTransition = progress < 1 ? current : nil
    }
    private var ceiling: Entity?
    private var maxCeilingHeight: Float = 0
    private var walls: [LabRoomLayout.Wall] = []
    /// 벽 id -> 숨길 때 함께 끌 엔티티(벽 본체 + 그 벽 문의 `<문id>_leaf*`).
    private var wallParts: [String: [Entity]] = [:]
    private var last: (camera: BenchCamera, aspect: Float, selection: String?, hidden: Set<String>)?


    private struct MovingPart {
        let root: Entity
        let entity: Entity
        let motion: LabRoomPartMotion
        let wallID: String?
    }

    private var parts: [String: MovingPart] = [:]
    private(set) var appliedOpenParts: Set<String> = []
    private var animations: [String: AnimationPlaybackController] = [:]

    func hasPart(_ key: String) -> Bool { parts[key] != nil }

    func partBoxes(for selection: String?) -> [LabRoomGeometry.PartBox] {
        leafBoxes.values.filter { box in
            guard let part = parts[box.key] else { return false }
            if let wallID = part.wallID { return last?.hidden.contains(wallID) != true }
            return part.root.name == selection
        }
    }

    private func cacheBox(_ key: String, entity: Entity) {
        let box = entity.visualBounds(relativeTo: nil)
        leafBoxes[key] = .init(key: key, center: box.center, size: box.extents)
    }

    private func rebuildInteractionBoxes() {
        interactionBoxes = leafBoxes.values.filter { parts[$0.key]?.wallID == nil }.sorted { $0.key < $1.key }
        for door in doors {
            let leaves = door.leaves.compactMap { leafBoxes["room/\($0.node)"] }
            guard leaves.count == door.leaves.count, !leaves.isEmpty else { continue }
            var low = SIMD3<Float>(repeating: .infinity), high = -low
            for leaf in leaves {
                low = simd_min(low, leaf.center - leaf.size / 2)
                high = simd_max(high, leaf.center + leaf.size / 2)
            }
            interactionBoxes.append(.init(key: door.id, center: (low + high) / 2, size: high - low))
        }
    }

    var entityCount: Int {
        func count(_ entity: Entity) -> Int { entity.children.reduce(0) { $0 + 1 + count($1) } }
        return count(root)
    }

    /// 장면을 조립하고, 불러오지 못한 모델 이름을 돌려줍니다. 실패한 모델의 장비는 박스로 대신 그립니다.
    func build(_ layout: LabRoomLayout) async -> [String] {
        // far 100: 방 대각선(약 24 m)과 줌 상한(40 m)을 덮습니다.
        cameraEntity.camera = .init(near: 0.05, far: 100, fieldOfViewInDegrees: BenchCamera.fovDegrees,
                                    fieldOfViewOrientation: .vertical)
        root.addChild(cameraEntity)
        // 조명: sun·fill 값은 LabBenchScene3D.build에서 가져오되, 방에 맞게 sun 그림자를 끄고 아래쪽 보조광(bounce)을 더했습니다.
        // sun 그림자를 끈 이유: 눈높이 시점에서 천장 메시가 sun을 막아 방 전체가 어두웠습니다(그림자 끄면 평균 밝기 +10).
        let sun = DirectionalLight()
        sun.light.intensity = 3200
        sun.look(at: .zero, from: [1.1, 3, 1.9], relativeTo: nil)
        root.addChild(sun)
        let fill = DirectionalLight()
        fill.light.intensity = 1300
        fill.look(at: .zero, from: [-1.6, 1.4, 2.4], relativeTo: nil)
        root.addChild(fill)
        // 아래·-z쪽에서 위로 비추는 보조광(그림자 없음): 위에서만 오는 빛은 천장 밑면·-z를 향한 벽에 닿지 못해 어두운 회색이 됩니다.
        // 2000 = 1500(아래만)보다 -z 벽까지 밝히되 천장·바닥이 과노출되지 않는 값(측정: 과노출 비율 변화 없음).
        let bounce = DirectionalLight()
        bounce.light.intensity = 2000
        bounce.look(at: .zero, from: [0.5, -2, -3], relativeTo: nil)
        root.addChild(bounce)

        var failures: [String] = []
        for name in layout.models.keys.sorted() + layout.roomModels where LabRoomModelCache.originals[name] == nil {
            do { LabRoomModelCache.originals[name] = try await Entity(named: name, in: .main) } catch { failures.append(name) }
        }
        doors = layout.doors
        walls = layout.walls
        for name in layout.roomModels {
            guard let original = LabRoomModelCache.originals[name] else { continue }
            let entity = original.clone(recursive: true)
            root.addChild(entity)
            if name == "LabRoomCeiling" { ceiling = entity }
            if name == "LabRoomShell" {
                collectWallParts(in: entity)
                for door in layout.doors {
                    guard let wall = walls.first(where: { $0.doors.contains(door.id) }) else {
                        failures.append(door.id)
                        continue
                    }
                    for (index, leaf) in door.leaves.enumerated() {
                        let part = LabRoomLayout.Part(node: leaf.node, label: door.label(for: index), motion: .rotate,
                                                      axis: leaf.axis, closed: leaf.closed, open: leaf.open,
                                                      source: "labroom_spec.json doors[\(door.id)]")
                        if let failure = register(part, in: entity, owner: "room", wallID: wall.id) {
                            failures.append(failure)
                        }
                    }
                }
            }
        }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: NSColor(srgbRed: 0x9B / 255, green: 0x97 / 255, blue: 0x97 / 255, alpha: 1))
        material.roughness = 0.6
        material.blending = .transparent(opacity: .init(floatLiteral: 0.5))
        let boxMaterial = material
        for item in layout.equipment {
            if let name = item.model, let original = LabRoomModelCache.originals[name] {
                let model = original.clone(recursive: true)
                model.name = item.id
                model.position = item.origin
                model.orientation = simd_quatf(angle: Float(item.yawDegrees) * .pi / 180, axis: [0, 1, 0])
                root.addChild(model)
                for part in layout.models[name]?.parts ?? [] {
                    if let failure = register(part, in: model, owner: item.id) { failures.append(failure) }
                }
            } else {
                let box = ModelEntity(mesh: .generateBox(size: item.boxSize), materials: [boxMaterial])
                box.position = item.boxCenter
                root.addChild(box)
            }
        }

        var accent = UnlitMaterial(color: NSColor(srgbRed: 0x00 / 255, green: 0x88 / 255, blue: 0xB0 / 255, alpha: 1))
        accent.blending = .transparent(opacity: .init(floatLiteral: 0.35))
        highlight.model?.materials = [accent]
        highlight.isEnabled = false
        root.addChild(highlight)
        accent.blending = .transparent(opacity: .init(floatLiteral: 0.2))
        targetHighlight.model?.materials = [accent]
        rebuildInteractionBoxes()
        maxCeilingHeight = layout.rooms.map(\.ceilingHeight).max() ?? 0
        return failures
    }

    private func register(_ part: LabRoomLayout.Part, in root: Entity, owner: String, wallID: String? = nil) -> String? {
        let key = "\(owner)/\(part.node)"
        guard let entity = root.findEntity(named: part.node),
              let motion = LabRoomPartMotion(part: part, initial: Transform(matrix: entity.transformMatrix(relativeTo: root))) else {
            return key
        }
        parts[key] = MovingPart(root: root, entity: entity, motion: motion, wallID: wallID)
        cacheBox(key, entity: entity)
        if motion.initiallyOpen { appliedOpenParts.insert(key) }
        return nil
    }

    /// 셸을 한 번 순회해 벽 id별 엔티티를 모읍니다(이름이 벽 id와 같은 엔티티, 문은 이름이 `<문id>_leaf`로 시작하는 엔티티).
    private func collectWallParts(in shell: Entity) {
        var parts: [String: [Entity]] = [:]
        func visit(_ entity: Entity) {
            for wall in walls {
                if entity.name == wall.id || wall.doors.contains(where: { entity.name.hasPrefix("\($0)_leaf") }) {
                    parts[wall.id, default: []].append(entity)
                }
            }
            entity.children.forEach(visit)
        }
        visit(shell)
        wallParts = parts
    }

    /// camera가 nil이면 보행입니다. 외벽과 천장을 켜고 카메라 엔티티는 건드리지 않습니다.
    func apply(camera: BenchCamera?, aspect: Float, selection: LabRoomLayout.Equipment?,
               openParts: Set<String>, reduceMotion: Bool) {
        var changed = appliedOpenParts.symmetricDifference(openParts)
        if reduceMotion { changed.formUnion(animations.keys) }
        for key in changed {
            guard let part = parts[key] else { continue }
            let target = part.motion.transform(open: openParts.contains(key))
            animations.removeValue(forKey: key)?.stop()
            // 애니메이션 시작 자세를 보존하고 끝 자세에서 한 번만 월드 상자를 잽니다.
            let start = part.entity.transform
            part.entity.setTransformMatrix(target.matrix, relativeTo: part.root)
            cacheBox(key, entity: part.entity)
            if !reduceMotion {
                part.entity.transform = start
                animations[key] = part.entity.move(to: target, relativeTo: part.root, duration: 0.6, timingFunction: .easeInOut)
            }
        }
        if !changed.isEmpty { rebuildInteractionBoxes() }
        appliedOpenParts = openParts
        guard let camera else {
            // 캐시를 비워, 조감으로 돌아오면 같은 camera 값도 다시 적용합니다. partBoxes도 모든 문을 봅니다.
            last = nil
            cameraTransition = nil
            wallParts.values.joined().forEach { $0.isEnabled = true }
            ceiling?.isEnabled = true
            highlightSelection(selection)
            return
        }
        let hidden = LabRoomGeometry.hiddenExteriorWalls(camera: camera.position, walls: walls)
        guard last?.camera != camera || last?.aspect != aspect || last?.selection != selection?.id || last?.hidden != hidden else { return }
        let cameraMoved = last?.camera != camera
        last = (camera, aspect, selection?.id, hidden)
        // 바깥에서 볼 때 가까운 외벽(문 포함)을 숨깁니다. 칸막이는 그대로 둡니다.
        for (id, parts) in wallParts { parts.forEach { $0.isEnabled = !hidden.contains(id) } }
        let previous = cameraPose
        cameraEntity.stopAllAnimations()
        cameraEntity.look(at: camera.target, from: camera.position, relativeTo: nil)
        let target = LabCameraPose(transform: cameraEntity.transform, fov: BenchCamera.fovDegrees(aspect: aspect))
        if let duration = nextCameraDuration, previous.fov != target.fov {
            // 여기서는 출발 자세를 그대로 두고, 프레임 갱신이 옮깁니다.
            cameraTransition = (previous, target, Float(duration), 0)
            cameraPose = previous
        } else if nextCameraDuration == nil, !cameraMoved, cameraTransition != nil {
            // 전환 중에 창 크기나 선택만 바뀌면 진행은 두고 목표만 고칩니다.
            cameraTransition?.end = target
            cameraPose = previous
        } else {
            cameraTransition = nil
            cameraEntity.camera.fieldOfViewInDegrees = target.fov
            if let duration = nextCameraDuration {
                cameraEntity.transform = previous.transform
                cameraEntity.move(to: target.transform, relativeTo: root, duration: duration, timingFunction: .easeInOut)
            }
        }
        nextCameraDuration = nil
        // 천장 위에서 내려다볼 때만 천장을 숨깁니다.
        ceiling?.isEnabled = camera.position.y <= maxCeilingHeight
        highlightSelection(selection)
    }

    private func highlightSelection(_ selection: LabRoomLayout.Equipment?) {
        highlight.isEnabled = selection != nil
        if let selection {
            highlight.position = selection.boxCenter
            highlight.scale = selection.boxSize * 1.02
        }
    }
}

#if DEBUG
/// 최근 120프레임의 deltaTime 링 버퍼. 120프레임마다 "frameMs=평균;maxMs=최대" 문자열을 돌려줍니다(그때만 @State를 갱신).
final class LabRoomFrameStats {
    private var samples = [Double](repeating: 0, count: 120)
    private var count = 0

    func add(_ deltaTime: Double) -> String? {
        samples[count % samples.count] = deltaTime
        count += 1
        guard count % samples.count == 0 else { return nil }
        let mean = samples.reduce(0, +) / Double(samples.count) * 1000
        return String(format: "frameMs=%.1f;maxMs=%.1f", mean, (samples.max() ?? 0) * 1000)
    }
}
#endif

#if os(macOS)
/// 기본 누르기 동작으로 같은 NSMenu를 열어 마우스·키보드·VoiceOver 입력을 함께 지원합니다.
private struct LabRoomDoorMenu: NSViewRepresentable {
    let doors: [LabRoomLayout.Door]
    let openParts: Set<String>
    let preparing: Bool
    let hasPart: (String) -> Bool
    let toggle: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "실험실 문", target: context.coordinator, action: #selector(Coordinator.showMenu(_:)))
        button.bezelStyle = .push
        button.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        button.imagePosition = .imageTrailing
        button.setAccessibilityIdentifier("lab-room-doors")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.panel = self
        button.isEnabled = !preparing
    }

    @MainActor final class Coordinator: NSObject {
        var panel: LabRoomDoorMenu
        init(_ panel: LabRoomDoorMenu) { self.panel = panel }

        @objc func showMenu(_ button: NSButton) {
            guard !panel.preparing else { return }
            let menu = NSMenu(title: button.title)
            menu.autoenablesItems = false
            for door in panel.doors {
                for (index, leaf) in door.leaves.enumerated() {
                    let key = "room/\(leaf.node)"
                    let status = panel.openParts.contains(key) ? "열림" : "닫힘"
                    let item = menu.addItem(withTitle: "\(door.label(for: index)) · \(status)",
                                            action: #selector(choose(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = key
                    item.isEnabled = panel.hasPart(key)
                    item.setAccessibilityIdentifier("lab-room-door-\(leaf.node)")
                }
            }
            let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
            menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: bottom), in: button)
        }

        @objc func choose(_ item: NSMenuItem) {
            if let key = item.representedObject as? String { panel.toggle(key) }
        }
    }
}

/// 화면 위에 포인터가 있을 때 휠을 확대·축소로 받습니다. KHPBenchScene3D.ScrollWheel과 같은 로직이며,
/// 이 화면에는 떠 있는 창이 없어 BenchHover 검사는 뺐습니다.
private struct LabRoomScrollWheel: NSViewRepresentable {
    let scroll: (NSEvent) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view] event in
            guard let view, let window = view.window, event.window === window,
                  view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
            context.coordinator.scroll(event)
            return nil
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.scroll = scroll
    }

    func makeCoordinator() -> Coordinator { Coordinator(scroll: scroll) }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.monitor.map(NSEvent.removeMonitor)
    }

    final class Coordinator {
        var scroll: (NSEvent) -> Void
        var monitor: Any?
        init(scroll: @escaping (NSEvent) -> Void) { self.scroll = scroll }
    }
}
#endif
