import AppKit
import RealityKit
import SwiftUI
import simd

/// 카메라 변환과 세로 화각.
struct LabCameraPose {
    var transform: Transform
    var fov: Float

    /// 위치·방향·화각을 같은 easeInOut 곡선으로 보간합니다. progress가 1 이상이면 end 그대로입니다.
    static func blend(_ start: LabCameraPose, _ end: LabCameraPose, progress: Float) -> LabCameraPose {
        guard progress < 1 else { return end }
        let clamped = max(progress, 0)
        let eased = clamped * clamped * (3 - 2 * clamped)
        return LabCameraPose(
            transform: Transform(
                rotation: simd_slerp(start.transform.rotation, end.transform.rotation, eased),
                translation: start.transform.translation + (end.transform.translation - start.transform.translation) * eased),
            fov: start.fov + (end.fov - start.fov) * eased)
    }
}

/// 프레임 사이에 의미가 달라진 값만 게시합니다.
@MainActor @Observable
final class LabWalkGuidance {
    struct Focus: Equatable {
        var key: String?
        var nearBench: Bool
        var doorwayOccupied: Bool
    }
    var focus: Focus?
    var room: String?
}

/// 보행 상태와 입력. SwiftUI 상태가 아니라서 프레임마다 바뀌어도 화면을 다시 그리지 않습니다.
@MainActor
final class LabWalkController {
    static let fovDegrees: Float = 60
    static let transitionSeconds: Float = 0.6
    /// 누르고 있는 동안 쓰는 키 코드: W A S D, ← → ↓ ↑, PageUp PageDown.
    static let holdKeys: Set<UInt16> = [13, 0, 1, 2, 123, 124, 125, 126, 116, 121]

    static func modeTitle(isWalking: Bool) -> String { isWalking ? "조감 보기 (V)" : "걸어서 둘러보기 (V)" }

    private struct Transition {
        var elapsed: Float = 0
        /// 첫 프레임에서 읽은 출발 카메라.
        var start: LabCameraPose?
    }

    var subscription: EventSubscription?
    var pressedKeys: Set<UInt16> = []
    var isShiftDown = false
    private(set) var isWalking = false
    /// 레이아웃을 읽기 전에는 nil이고, 그동안은 저장하지 않습니다.
    private(set) var walker: LabWalker?
    let guidance = LabWalkGuidance()
    private var lastAim: Aim?
    private var barriers: [LabInteraction.Barrier] = []
    private(set) var mapOpen = false

    private struct Aim: Equatable {
        let eye: SIMD3<Float>
        let yaw: Float
        let pitch: Float
    }

    func setMapOpen(_ open: Bool, stage: LabRoomStage) {
        mapOpen = open
        releaseInput()
        endDrag()
        clearFocus(stage)
    }

    func clearFocus(_ stage: LabRoomStage) {
        lastAim = nil
        if guidance.focus != nil { guidance.focus = nil }
        stage.highlightTarget(nil)
    }

    func scrollLook(_ event: NSEvent) {
        guard isWalking, !mapOpen, transition == nil else { return }
        look += LabInteraction.trackpadLook(delta: [Float(event.scrollingDeltaX), Float(event.scrollingDeltaY)],
                                           precise: event.hasPreciseScrollingDeltas,
                                           momentum: !event.momentumPhase.isEmpty, inverted: event.isDirectionInvertedFromDevice)
    }

    private var layout: LabRoomLayout?
    private var defaults: UserDefaults?
    private var obstacles: [LabRoomLayout.FloorRect] = []
    private var obstacleParts: Set<String>?
    private var look = SIMD2<Float>()
    private var lastTranslation = CGSize.zero
    private var transition: Transition?
    private var isUnsaved = false
    private var secondsSinceSave: Float = 0

    /// 시작 위치와 모드를 정합니다. 보행으로 시작하면 true.
    func load(_ layout: LabRoomLayout) -> Bool {
        self.layout = layout
        defaults = .standard
        obstacleParts = nil
        transition = nil
        isWalking = true
        var start = LabWalker(spawn: layout.walk.spawn)
        #if DEBUG
        if let requested = ProcessInfo.processInfo.environment["LAB_SPACE_START_MODE"] {
            // 테스트가 사용자의 저장 위치를 바꾸지 않게 읽지도 쓰지도 않습니다.
            defaults = nil
            isWalking = requested != "aerial"
            if ["CAM_main_eye", "CAM_anal_eye"].contains(requested),
               let camera = layout.cameras.first(where: { $0.name == requested }) {
                start = LabWalker(camera: camera)
            }
        }
        #endif
        walker = defaults.map { LabWalker.restore(from: $0, layout: layout) } ?? start
        guidance.room = walker.flatMap { LabMapProjection.room(at: $0.position, in: layout) }
        return isWalking
    }

    func setWalking(_ walking: Bool, animated: Bool) {
        isWalking = walking
        transition = walking && animated ? Transition() : nil
        look = .zero
        // 남은 속도를 버립니다.
        walker = walker.map { LabWalker(position: $0.position, yaw: $0.yaw, pitch: $0.pitch, isCrouched: $0.isCrouched) }
        save()
    }

    func moveToSpawn() {
        walker = layout.map { LabWalker(spawn: $0.walk.spawn) }
        look = .zero
        isUnsaved = true
    }

    func toggleCrouch() {
        guard transition == nil else { return }
        walker?.isCrouched.toggle()
        isUnsaved = true
    }

    /// 직전 위치부터의 드래그 변화량(pt)을 돌려주고, 보행이면 둘러보기에 쌓습니다.
    func drag(to translation: CGSize) -> SIMD2<Float> {
        let delta = SIMD2(Float(translation.width - lastTranslation.width),
                          Float(translation.height - lastTranslation.height))
        lastTranslation = translation
        if isWalking { look += delta }
        return delta
    }

    func endDrag() { lastTranslation = .zero }

    func releaseInput() {
        pressedKeys = []
        isShiftDown = false
        look = .zero
    }

    /// 보행 카메라의 시선. 전환 중에는 입력을 버리므로 nil입니다.
    func ray(through point: CGPoint, in size: CGSize) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard transition == nil, let walker else { return nil }
        return BenchCamera.ray(from: walker.eye, forward: walker.lookDirection, fovDegrees: Self.fovDegrees,
                               through: point, in: size)
    }

    func update(deltaTime: Float, stage: LabRoomStage) {
        guard !mapOpen else { return }
        guard isWalking else {
            stage.advanceCameraTransition(deltaTime)
            return
        }
        guard let layout, var walker else { return }
        if var current = transition {
            if current.start == nil {
                current.start = stage.cameraPose
                stage.cameraEntity.stopAllAnimations()
            }
            guard let start = current.start else { return }
            current.elapsed += deltaTime
            let progress = current.elapsed / Self.transitionSeconds
            stage.cameraPose = .blend(start, Self.pose(walker), progress: progress)
            transition = progress < 1 ? current : nil
            look = .zero
            return
        }
        let partsChanged = obstacleParts != stage.appliedOpenParts
        if partsChanged {
            barriers = LabInteraction.barriers(layout, open: stage.appliedOpenParts)
            obstacleParts = stage.appliedOpenParts
            obstacles = LabWalker.obstacles(in: layout, openParts: stage.appliedOpenParts)
        }
        let before = walker
        walker.step(input, dt: deltaTime, obstacles: obstacles, bounds: layout.walk.bounds)
        look = .zero
        self.walker = walker
        stage.cameraPose = Self.pose(walker)
        if walker.position != before.position || walker.yaw != before.yaw || walker.pitch != before.pitch {
            isUnsaved = true
        }
        let aim = Aim(eye: walker.eye, yaw: walker.yaw, pitch: walker.pitch)
        if lastAim != aim || partsChanged {
            lastAim = aim
            updateGuidance(walker, layout: layout, stage: stage, partsChanged: partsChanged)
        }
        secondsSinceSave += deltaTime
        if isUnsaved, secondsSinceSave >= 1 { save() }
    }

    private func updateGuidance(_ walker: LabWalker, layout: LabRoomLayout, stage: LabRoomStage, partsChanged: Bool) {
        let key = LabInteraction.target(for: walker, boxes: stage.interactionBoxes, barriers: barriers, previous: guidance.focus?.key)
        let bench = layout.equipment.first { $0.id == TitrationScene.benchID }
        let nearBench = bench.map { item in
            let floor = LabRoomLayout.FloorRect(center: item.boxCenter, size: item.boxSize)
            return floor.distance(to: walker.position) <= LabInteraction.reach
                && !barriers.contains { $0.rect.crosses(from: walker.position, to: simd_clamp(walker.position, floor.min, floor.max)) }
        } ?? false
        let occupied = layout.doors.first { $0.id == key }.map { LabInteraction.occupiesDoor($0, position: walker.position) } ?? false
        let next = LabWalkGuidance.Focus(key: key, nearBench: nearBench, doorwayOccupied: occupied)
        if guidance.focus?.key != key || partsChanged { stage.highlightTarget(key) }
        if guidance.focus != next { guidance.focus = next }
        if let room = LabMapProjection.room(at: walker.position, in: layout), room != guidance.room { guidance.room = room }
    }

    func save() {
        guard let walker, let defaults else { return }
        walker.save(to: defaults)
        isUnsaved = false
        secondsSinceSave = 0
    }

    private var input: LabInput {
        func axis(_ positive: Set<UInt16>, _ negative: Set<UInt16>) -> Float {
            (pressedKeys.isDisjoint(with: positive) ? 0 : 1) - (pressedKeys.isDisjoint(with: negative) ? 0 : 1)
        }
        return LabInput(move: [axis([2], [0]), axis([13, 126], [1, 125])],
                        turn: [axis([124], [123]), axis([116], [121])],
                        drag: look, isFast: isShiftDown)
    }

    /// 카메라는 -Z를 봅니다. yaw는 커지면 오른쪽이라 부호를 뒤집습니다.
    private static func pose(_ walker: LabWalker) -> LabCameraPose {
        LabCameraPose(
            transform: Transform(
                rotation: simd_quatf(angle: -walker.yaw, axis: [0, 1, 0]) * simd_quatf(angle: walker.pitch, axis: [1, 0, 0]),
                translation: walker.eye),
            fov: fovDegrees)
    }
}

/// 키 입력을 키 코드로 받습니다(한글 입력 상태에서도 동작). 창 키 상실과 앱 종료도 여기서 받습니다.
struct LabWalkKeys: NSViewRepresentable {
    let controller: LabWalkController
    let toggleMode: () -> Void
    let toggleMap: () -> Void
    let escape: () -> Bool
    let interact: () -> Void
    let useBench: () -> Void
    let toggleHelp: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        coordinator.view = view
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) {
            coordinator.handle($0)
        }
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.windowResignedKey(_:)),
                                               name: NSWindow.didResignKeyNotification, object: nil)
        // 창 끌기와 메뉴 추적 중에 뗀 키는 keyUp이 모니터에 오지 않을 수 있습니다.
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.windowResignedKey(_:)),
                                               name: NSWindow.willMoveNotification, object: nil)
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.menuBeganTracking),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.appWillTerminate),
                                               name: NSApplication.willTerminateNotification, object: nil)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.keys = self
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.monitor.map(NSEvent.removeMonitor)
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor final class Coordinator: NSObject {
        var keys: LabWalkKeys
        weak var view: NSView?
        var monitor: Any?
        init(_ keys: LabWalkKeys) { self.keys = keys }

        /// nil을 돌려주면 이벤트를 소비합니다.
        func handle(_ event: NSEvent) -> NSEvent? {
            let controller = keys.controller
            switch event.type {
            case .keyUp:
                // 창·초점·수식키와 무관하게 지워 키가 눌린 채 남지 않게 합니다.
                controller.pressedKeys.remove(event.keyCode)
            case .flagsChanged:
                controller.isShiftDown = event.modifierFlags.contains(.shift)
                // ⌘를 누른 동안에는 keyUp이 오지 않을 수 있습니다.
                if event.modifierFlags.contains(.command) { controller.pressedKeys = [] }
            case .keyDown:
                guard let window = view?.window, event.window === window, !(window.firstResponder is NSText),
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { break }
                switch event.keyCode {
                case 46: // M
                    if !event.isARepeat { keys.toggleMap() }
                case 53: // Esc
                    if !event.isARepeat, !keys.escape() { return event }
                case 9 where !controller.mapOpen: // V
                    if !event.isARepeat { keys.toggleMode() }
                case 3 where controller.isWalking && !controller.mapOpen: // F
                    if !event.isARepeat { keys.interact() }
                case 14 where controller.isWalking && !controller.mapOpen: // E
                    if !event.isARepeat { keys.useBench() }
                case 4: // H
                    if !event.isARepeat { keys.toggleHelp() }
                case 44 where event.modifierFlags.contains(.shift): // ?
                    if !event.isARepeat { keys.toggleHelp() }
                case 8 where controller.isWalking && !controller.mapOpen: // C
                    if !event.isARepeat { controller.toggleCrouch() }
                case let code where controller.isWalking && !controller.mapOpen && LabWalkController.holdKeys.contains(code):
                    controller.pressedKeys.insert(code)
                default:
                    return event
                }
                return nil
            default:
                break
            }
            return event
        }

        @objc func windowResignedKey(_ notification: Notification) {
            guard let window = view?.window, notification.object as? NSWindow === window else { return }
            keys.controller.releaseInput()
        }

        @objc func menuBeganTracking() { keys.controller.releaseInput() }

        @objc func appWillTerminate() { keys.controller.save() }
    }
}
