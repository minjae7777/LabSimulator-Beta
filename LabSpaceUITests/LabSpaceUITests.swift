import XCTest

final class LabSpaceUITests: XCTestCase {
    @MainActor
    func testLabRoomOpensAndReportsEntities() {
        let clock = ContinuousClock()
        let start = clock.now
        let app = launchLabSpace()
        XCTAssertTrue(element("destination-lab-room", in: app).waitForExistence(timeout: 5))
        let ready = element("lab-room-ready", in: app)
        XCTAssertTrue(ready.waitForExistence(timeout: 60))
        let elapsed = start.duration(to: clock.now)
        let value = ready.value as? String ?? ""
        let entities = Int(value.replacingOccurrences(of: "entities=", with: "")) ?? 0
        XCTContext.runActivity(named: "lab-room ready: \(elapsed), \(value)") { _ in }
        print("LABROOM_METRIC elapsed=\(elapsed) value=\(value)")
        XCTAssertGreaterThan(entities, 0, "lab-room-ready value: \(value)")
    }

    @MainActor
    func testLabRoomFrameTime() {
        let app = launchLabSpace()
        let window = app.windows.firstMatch
        let frame = element("lab-room-frame", in: app)
        XCTAssertTrue(frame.waitForExistence(timeout: 10), "lab-room-frame 없음(DEBUG 빌드 필요)")
        // S2 기록에서만 두 시점의 회전 입력을 20초 이상 유지합니다.
        let orbitDuration: TimeInterval = ProcessInfo.processInfo.environment["LAB_SPACE_TRACE_ORBIT"] == "1" ? 12 : 2
        for (id, name) in [("lab-room-camera-aerial", "aerial"), ("lab-room-camera-main-eye", "main-eye")] {
            element(id, in: app).click()
            let end = Date().addingTimeInterval(orbitDuration)
            var flip = false
            while Date() < end {
                let from = window.coordinate(withNormalizedOffset: CGVector(dx: flip ? 0.7 : 0.3, dy: 0.5))
                let to = window.coordinate(withNormalizedOffset: CGVector(dx: flip ? 0.3 : 0.7, dy: 0.5))
                from.press(forDuration: 0.1, thenDragTo: to)
                flip.toggle()
            }
            // 값은 120프레임이 쌓여야 채워지므로 최대 10초 기다린다.
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'frameMs='"), object: frame)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, "\(name): 10초 안에 frameMs 값이 채워지지 않음")
            let value = frame.value as? String ?? ""
            print("LABROOM_FRAME: \(name) \(value)")
            XCTAssertFalse(value.isEmpty, "\(name): lab-room-frame 값이 비어 있음")
        }
    }

    @MainActor
    func testLabRoomAccessibilityAudit() throws {
        let app = launchLabSpace()
        try auditRoom(app)
    }

    @MainActor
    private func auditRoom(_ app: XCUIApplication) throws {
        let room = element("destination-lab-room", in: app)
        XCTAssertTrue(room.exists)
        let roomFrame = room.frame
        // 툴바 아이콘 클릭 뒤 남은 툴팁(HelpTag)이 실험실 영역과 겹쳐 INSIDE로 분류되므로, 포인터를 3D 영역 위로 옮겨 툴팁을 없앤다.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).hover()
        Thread.sleep(forTimeInterval: 1)
        try app.performAccessibilityAudit(for: .all) { issue in
            // lab-room-frame은 DEBUG 계측 값("frameMs=…")이라 사람이 읽는 레이블이 아니다. 테스트가 읽어야 하므로 이 요소 하나만 예외로 둔다.
            if issue.element?.identifier == "lab-room-frame" { return true }
            let frame = issue.element?.frame ?? .null
            let description = issue.element?.debugDescription ?? "(요소 없음)"
            // 실행 중인 앱의 접근성 트리(AX 덤프)에서 roomFrame과 같은 프레임의 이 요소는 AXGroup/AXHostingView(= window.contentView,
            // SwiftUI 루트 호스팅 뷰)이며 destination-lab-room의 부모이고, 홈 등 모든 화면에 같은 프레임으로 존재한다.
            // 실험실이 창 콘텐츠 전체를 덮어 roomFrame.contains(frame)에 걸리는 분류 오류이지 실험실 화면의 결함이 아니므로 무시한다.
            // 컨테이너 자신(destination-lab-room)은 식별자 조건으로 제외해 계속 INSIDE로 잡는다.
            func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 1 }
            if !frame.isNull, issue.element?.identifier != "destination-lab-room",
               near(frame.origin.x, roomFrame.origin.x), near(frame.origin.y, roomFrame.origin.y),
               near(frame.size.width, roomFrame.size.width), near(frame.size.height, roomFrame.size.height) {
                print("LABROOM_AUDIT_OUTSIDE: (window root) \(issue.auditType) \(description)")
                return true
            }
            if !frame.isNull, roomFrame.contains(frame) {
                print("LABROOM_AUDIT_INSIDE: \(issue.auditType) \(description)")
                let identifier = issue.element?.identifier ?? "(요소 없음)"
                if identifier == "lab-room-ready", let png = issue.element?.screenshot().pngRepresentation {
                    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                    attachment.name = "lab-room-ready"
                    attachment.lifetime = .keepAlways
                    self.add(attachment)
                }
                let fields = ["\(issue.auditType)", issue.compactDescription, issue.detailedDescription, identifier, "\(frame)"]
                let detail = fields.joined(separator: " · ").components(separatedBy: .newlines).joined(separator: " ")
                print("LABROOM_AUDIT_FAIL: \(detail)")
                return false
            }
            print("LABROOM_AUDIT_OUTSIDE: \(issue.auditType) \(description)")
            return true
        }
    }

    @MainActor
    func testSelectedCabinetDrawer() throws {
        let app = launchLabSpace(select: "E47")
        let button = element("lab-room-part-E47-U1_Drawer_Root", in: app)
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertEqual(button.value as? String, "닫힘")
        button.click()
        XCTAssertEqual(button.value as? String, "열림")
        button.click()
        XCTAssertEqual(button.value as? String, "닫힘")
        try auditRoom(app)
    }

    @MainActor
    func testRoomDoorMenu() {
        let app = launchLabSpace()
        let menu = element("lab-room-doors", in: app)
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        for (index, status) in ["닫힘", "열림", "닫힘"].enumerated() {
            menu.click()
            let door = app.menuItems["lab-room-door-D3_hinge_1"]
            XCTAssertTrue(door.waitForExistence(timeout: 3))
            XCTAssertTrue(door.title.contains(status), door.debugDescription)
            if index < 2 { door.click() } else { app.typeKey(.escape, modifierFlags: []) }
        }
    }

    @MainActor
    func testSelectedBenchParts() throws {
        let app = launchLabSpace(select: "E56a")
        let drawer = element("lab-room-part-E56a-front_m1_drawer1_Root", in: app)
        let door = element("lab-room-part-E56a-front_m2_door_Root", in: app)
        let message = element("lab-room-part-blocked", in: app)
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        XCTAssertEqual(drawer.value as? String, "닫힘")
        drawer.click()
        XCTAssertEqual(drawer.value as? String, "열림")
        door.click()
        XCTAssertEqual(door.value as? String, "닫힘")
        XCTAssertTrue(message.waitForExistence(timeout: 3))
        XCTAssertTrue((message.value as? String ?? message.label).contains("앞 서랍 m1-1"))
        try auditRoom(app)
        drawer.click()
        XCTAssertEqual(drawer.value as? String, "닫힘")
        door.click()
        XCTAssertEqual(door.value as? String, "열림")
        XCTAssertFalse(message.exists)
        door.click()
        XCTAssertEqual(door.value as? String, "닫힘")
    }

    @MainActor
    func testB1Titration() throws {
        let app = launchLabSpace(select: "E56a")
        func control(_ suffix: String) -> XCUIElement { element("lab-titration-" + suffix, in: app) }
        let ready = element("lab-room-ready", in: app)
        let roomCount = ready.value as? String
        XCTAssertEqual(roomCount, "entities=3123")
        element("lab-room-titration-start", in: app).click()
        XCTAssertTrue(control("fill").waitForExistence(timeout: 10))
        XCTAssertFalse(element("lab-room-doors", in: app).exists)
        let activeCount = ready.value as? String
        XCTAssertNotEqual(roomCount, activeCount)
        try auditRoom(app)
        control("fill").click()
        for _ in 0..<48 { control("fast").click() }
        XCTAssertEqual(control("reading").value as? String, "24.00 mL")
        let color = control("color")
        for _ in 0..<20 {
            if color.value as? String == "옅은 분홍 (30초 유지)" { break }
            control("drop").click()
        }
        XCTAssertEqual(color.value as? String, "옅은 분홍 (30초 유지)")
        control("record").click()
        XCTAssertTrue((control("result").value as? String)?.contains("M (모의)") == true)
        let frame = element("lab-room-frame", in: app)
        let sampled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'frameMs='"), object: frame)
        XCTAssertEqual(XCTWaiter.wait(for: [sampled], timeout: 10), .completed)
        let stats = try XCTUnwrap(frame.value as? String)
        print("LABSPACE_TITRATION \(activeCount ?? "") \(stats)")
        let mean = try XCTUnwrap(Double(stats.components(separatedBy: ";")[0].replacingOccurrences(of: "frameMs=", with: "")))
        XCTAssertLessThanOrEqual(mean, 17)
        control("reset").click()
        XCTAssertTrue(control("fill").isEnabled)
        XCTAssertFalse(control("drop").isEnabled)
        control("exit").click()
        XCTAssertEqual(ready.value as? String, roomCount)
        XCTAssertTrue(element("lab-room-titration-start", in: app).exists)
    }

    @MainActor
    func testLabRoomScreenshots() {
        let app = launchLabSpace()
        func shot(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        for (id, name) in [("lab-room-camera-aerial", "aerial"), ("lab-room-camera-main-eye", "main-eye"),
                           ("lab-room-camera-anal-eye", "anal-eye")] {
            let button = element(id, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: 5), id)
            button.click()
            Thread.sleep(forTimeInterval: 1)  // 카메라 반영 후 캡처
            shot(name)
        }
        element("lab-room-camera-aerial", in: app).click()
        Thread.sleep(forTimeInterval: 1)
        let window = app.windows.firstMatch
        let candidates = [(0.5, 0.5), (0.5, 0.6), (0.4, 0.5), (0.6, 0.5), (0.5, 0.4), (0.4, 0.6), (0.6, 0.6), (0.3, 0.5), (0.7, 0.5)]
        var tried: [String] = []
        let selection = element("lab-room-selection", in: app)
        for (x, y) in candidates {
            tried.append("(\(x), \(y))")
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).click()
            if selection.waitForExistence(timeout: 1.5) { break }
        }
        print("LABROOM_SELECT tried=\(tried.joined(separator: " ")) selected=\(selection.exists)")
        Thread.sleep(forTimeInterval: 0.5)
        shot("selected")
        XCTAssertTrue(selection.exists, "선택 실패, 시도한 좌표: \(tried.joined(separator: " "))")
    }

    @MainActor
    func testWalkModeCommands() throws {
        let app = launchLabSpace(startMode: "walk")
        let mode = element("lab-room-mode", in: app)
        func expectMode(_ value: String, _ step: String) {
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: mode)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "\(step): \(mode.debugDescription)")
        }
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        expectMode("보행", "시작")
        app.typeKey("v", modifierFlags: [])
        expectMode("조감", "V")
        app.typeKey("v", modifierFlags: [])
        expectMode("보행", "V 다시")
        // 시스템 보기 메뉴의 제목은 앱 언어를 따릅니다.
        let korean = app.menuBars.menuBarItems["보기"]
        (korean.exists ? korean : app.menuBars.menuBarItems["View"]).click()
        app.menuBars.menuItems["조감 보기 (V)"].click()
        expectMode("조감", "메뉴")
        app.typeKey("0", modifierFlags: .command)
        expectMode("보행", "⌘0")
        let map = element("lab-room-map", in: app)
        app.typeKey("m", modifierFlags: [])
        XCTAssertTrue(map.waitForExistence(timeout: 3))
        XCTAssertTrue(map.label.contains("복도") && map.label.contains("북쪽") && map.label.contains("D1 닫힘"), map.debugDescription)
        app.typeKey("v", modifierFlags: [])
        XCTAssertTrue(map.exists)
        try auditRoom(app)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(map.waitForNonExistence(timeout: 3))
        expectMode("보행", "지도 닫기")
        let help = element("lab-room-help", in: app)
        app.typeKey("h", modifierFlags: [])
        XCTAssertTrue(help.waitForExistence(timeout: 3))
        app.typeKey("h", modifierFlags: [])
        XCTAssertTrue(help.waitForNonExistence(timeout: 3))
        try auditRoom(app)
    }

    @MainActor
    func testPreciseScrollTurnsWalkingView() {
        let app = launchLabSpace(startMode: "walk")
        let prompt = element("lab-room-prompt", in: app)
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.scroll(byDeltaX: 350, deltaY: 0)
        app.typeKey("m", modifierFlags: [])
        let map = element("lab-room-map", in: app)
        XCTAssertTrue(map.waitForExistence(timeout: 3))
        XCTAssertTrue(map.label.contains("현재 위치: 복도") && map.label.contains("쪽을 봄"), map.debugDescription)
        XCTAssertFalse(map.label.contains("· 북쪽을 봄"), map.debugDescription)
    }

    @MainActor
    func testDoorPrompt() throws {
        let app = launchLabSpace(startMode: "walk")
        let prompt = element("lab-room-prompt", in: app)
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.value as? String, "문 열기")
        try auditRoom(app)
        app.typeKey("f", modifierFlags: [])
        let closedAction = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "문 닫기"), object: prompt)
        XCTAssertEqual(XCTWaiter.wait(for: [closedAction], timeout: 3), .completed)
        element("lab-room-doors", in: app).click()
        for index in 1...2 {
            let leaf = app.menuItems["lab-room-door-D1_hinge_\(index)"]
            XCTAssertTrue(leaf.waitForExistence(timeout: 3))
            XCTAssertTrue(leaf.title.contains("열림"), leaf.debugDescription)
        }
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("f", modifierFlags: [])
        let openAction = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "문 열기"), object: prompt)
        XCTAssertEqual(XCTWaiter.wait(for: [openAction], timeout: 3), .completed)
    }

    @MainActor
    func testWalkLookFrameTime() throws {
        let app = launchLabSpace(startMode: "CAM_main_eye")
        let window = app.windows.firstMatch
        let frame = element("lab-room-frame", in: app)
        XCTAssertTrue(frame.waitForExistence(timeout: 10), "lab-room-frame 없음(DEBUG 빌드 필요)")
        // 값은 120프레임마다 바뀝니다. 드래그를 시작한 뒤 두 번 바뀌어야 드래그 중의 프레임만 담긴 값입니다.
        // 같은 문자열이 이어질 수 있어 10초(여러 구간)가 지나면 멈춥니다.
        var value = frame.value as? String ?? ""
        var changes = 0
        var flip = false
        let start = Date()
        repeat {
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: flip ? 0.7 : 0.3, dy: 0.5))
            let to = window.coordinate(withNormalizedOffset: CGVector(dx: flip ? 0.3 : 0.7, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: to)
            flip.toggle()
            let next = frame.value as? String ?? ""
            if next != value { changes += 1; value = next }
        } while Date().timeIntervalSince(start) < 2 || (changes < 2 && Date().timeIntervalSince(start) < 10)
        print("LABROOM_FRAME: walk \(value)")
        let text = try XCTUnwrap(value.components(separatedBy: ";").first)
        let mean = try XCTUnwrap(Double(text.replacingOccurrences(of: "frameMs=", with: "")), "frameMs 값 없음: \(value)")
        XCTAssertLessThanOrEqual(mean, 17)
    }

    @MainActor
    private func launchLabSpace(select id: String? = nil, startMode: String = "aerial") -> XCUIApplication {
        let app = XCUIApplication()
        let appearance = ProcessInfo.processInfo.environment["LAB_SPACE_APPEARANCE"]
        app.launchEnvironment["LAB_SPACE_APPEARANCE"] = appearance
        print("LABSPACE_APPEARANCE \(appearance ?? "system")")
        app.launchEnvironment["LAB_SPACE_SELECT"] = id
        app.launchEnvironment["LAB_SPACE_START_MODE"] = startMode
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 3) {
            app.typeKey("n", modifierFlags: [.command, .shift])
        }
        XCTAssertTrue(element("lab-room-ready", in: app).waitForExistence(timeout: 60))
        return app
    }

    @MainActor
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
