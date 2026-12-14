import XCTest
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif

/// 4주차 실험대 2단계. 격리 저장소와 DEBUG 시나리오로만 실행합니다.
final class KHPBenchUITests: XCTestCase {
    @MainActor
    func testDripRecordAndWindowManagement() throws {
        try skipOnPhone()
        let app = launch(scenario: "normal")
        XCTAssertTrue(text("bench-zoom-reading", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(label("bench-zoom-color", in: app), "시료 색 · 흔들면 사라지는 분홍")

        tap("bench-drop", in: app)
        XCTAssertEqual(label("bench-status-reading", in: app), "눈금 25.05 mL")
        XCTAssertEqual(label("bench-zoom-color", in: app), "시료 색 · 옅은 분홍 (30초 유지)")
        tap("bench-record", in: app)
        XCTAssertTrue(app.buttons["bench-record"].label.contains("다시 기록 (현재 25.05)"))

        let entry = app.textFields["bench-zoom-entry"]
        #if os(macOS)
        entry.click()
        #else
        entry.tap()
        #endif
        entry.typeText("24.00\n")
        XCTAssertTrue(text("bench-zoom-error", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(label("bench-status-reading", in: app), "눈금 25.05 mL")

        tap("bench-window-close-zoom", in: app)
        XCTAssertFalse(app.buttons["bench-drop"].exists)
        #if os(macOS)
        app.typeKey("5", modifierFlags: .option)
        XCTAssertTrue(app.buttons["bench-drop"].waitForExistence(timeout: 5))
        #endif
        attach("bench-normal", app: app)
    }

    @MainActor
    func testLimitRefillAndDesignArrangement() throws {
        try skipOnPhone()
        let app = launch(scenario: "limit")
        XCTAssertTrue(app.buttons["bench-refill"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["bench-drop"].isEnabled)
        attach("bench-limit", app: app)
        tap("bench-refill", in: app)
        XCTAssertEqual(label("bench-status-reading", in: app), "눈금 0.10 mL")
        XCTAssertTrue(app.buttons["bench-drop"].isEnabled)

        tap("bench-mode-design", in: app)
        XCTAssertEqual(label("bench-placed-count", in: app), "배치 8/8")
        tap("bench-shelve", in: app)
        XCTAssertEqual(label("bench-placed-count", in: app), "배치 0/8")
        XCTAssertFalse(app.buttons["bench-finish-design"].isEnabled)
        tap("bench-auto-arrange", in: app)
        XCTAssertEqual(label("bench-placed-count", in: app), "배치 8/8")
        attach("bench-design", app: app)
        tap("bench-finish-design", in: app)
        XCTAssertTrue(app.buttons["bench-drop"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSceneFailureKeepsControls() throws {
        try skipOnPhone()
        let app = launch(scenario: "normal", failScene: true)
        XCTAssertTrue(app.staticTexts["3D 실험대를 불러오지 못했습니다"].waitForExistence(timeout: 10))
        tap("bench-drop", in: app)
        XCTAssertEqual(label("bench-status-reading", in: app), "눈금 25.05 mL")
        XCTAssertEqual(label("bench-zoom-color", in: app), "시료 색 · 옅은 분홍 (30초 유지)")
        tap("bench-record", in: app)
        XCTAssertTrue(app.buttons["bench-record"].label.contains("다시 기록 (현재 25.05)"))
        tap("bench-window-close-zoom", in: app)
        XCTAssertFalse(app.buttons["bench-drop"].exists)
        tap("bench-mode-record", in: app)
        XCTAssertTrue(app.buttons["bench-drop"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3D 실험대를 불러오지 못했습니다"].exists)
        attach("bench-scene-failed", app: app)
    }

    /// 3단계: 실측 칸 수정 → 계산 행·통계 갱신 → 그래프에서 원본으로 복귀.
    @MainActor
    func testMeasuredEditFlowsToStatisticsAndBack() throws {
        try skipOnPhone()
        let app = launch(scenario: "normal")
        XCTAssertTrue(text("bench-table-stats", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(label("bench-table-stats", in: app).contains("평균 0.09893 M · s 0.00019 M · RSD 0.19 % · n = 2"))
        XCTAssertTrue(label("bench-cell-concentration-1", in: app).contains("0.09880"))
        XCTAssertTrue(label("bench-cell-concentration-2", in: app).contains("0.09907"))

        // 검증 실패: 편집과 이전 값이 남고 오류가 보입니다.
        tap("bench-cell-final-3", in: app)
        tap("bench-cell-final-3", in: app)
        type("0.10\n", in: app)
        XCTAssertTrue(label("bench-cell-error", in: app).contains("종말 눈금은 초기 눈금 0.20보다 커야 합니다"))
        XCTAssertTrue(app.textFields["bench-cell-editor"].exists)
        // 고쳐서 저장하면 계산 행과 통계가 바로 바뀝니다.
        type("5", in: app, replacing: 3)
        XCTAssertTrue(label("bench-cell-concentration-3", in: app).contains("0.09894"))
        XCTAssertTrue(label("bench-table-stats", in: app).contains("n = 3"))
        // 모의 조작은 실측 칸을 바꾸지 않습니다.
        XCTAssertTrue(label("bench-cell-final-3", in: app).contains("25.05"))
        attach("bench-table-edited", app: app)

        tap("bench-mode-analysis", in: app)
        tap("bench-trend-trial-1", in: app)
        XCTAssertTrue(label("bench-trend-summary", in: app).contains("0.09880 M = KHP 0.5004 g, 부피 24.80 mL (25.30 − 0.50)"))
        tap("bench-trend-open", in: app)
        XCTAssertTrue(label("bench-formula", in: app).contains("실측 원본"))
        XCTAssertTrue(text("bench-ph-conditions", in: app).exists)
        attach("bench-analysis", app: app)
    }

    /// 측정값 누락 상황: 분석 모드로 열리고, 빈 칸 이동과 제외가 통계에 반영됩니다.
    @MainActor
    func testMissingValueScenarioInAnalysisMode() throws {
        try skipOnPhone()
        let app = launch(scenario: "missing")
        XCTAssertTrue(text("bench-missing-text", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(label("bench-missing-text", in: app).contains("2회차 KHP 질량 — 농도를 계산할 수 없어"))
        XCTAssertTrue(label("bench-table-stats", in: app).contains("평균 0.09880 M · s — M · RSD — % · n = 1"))
        attach("bench-missing", app: app)
        tap("bench-missing-exclude", in: app)
        XCTAssertTrue(label("bench-missing-text", in: app).contains("평균에서 제외됨"))
        tap("bench-missing-exclude", in: app)
        tap("bench-fill-missing", in: app)
        type("0.4987\n", in: app)
        XCTAssertTrue(label("bench-table-stats", in: app).contains("평균 0.09893 M · s 0.00019 M · RSD 0.19 % · n = 2"))
        XCTAssertFalse(text("bench-missing-text", in: app).exists)
    }

    // MARK: 4단계 — 기기 대응

    /// iPhone은 3D 실험대 대신 현장 기록 화면을 엽니다.
    @MainActor
    func testPhoneFieldLogSavesMovesOnAndKeepsInvalidInput() throws {
        #if os(iOS)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone 전용 화면입니다")
        let app = launch(scenario: "normal", portrait: true)
        let mass = app.buttons["field-row-mass"], initial = app.buttons["field-row-initial"]
        let final = app.buttons["field-row-final"]
        XCTAssertTrue(mass.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["bench-drop"].exists)
        XCTAssertEqual(mass.value as? String, "비어 있음, —, 실측")
        attach("phone-empty", app: app)

        press("0.5004", in: app)
        XCTAssertEqual(mass.value as? String, "입력 중, 0.5004 g, 실측")
        tap("field-save", in: app)
        XCTAssertEqual(label("field-notice", in: app), "1회 저장됨")
        XCTAssertEqual(mass.value as? String, "저장됨, 0.5004 g, 실측")
        XCTAssertTrue(initial.isSelected)
        press("0.50", in: app)
        tap("field-save", in: app)
        XCTAssertTrue(final.isSelected)

        // 오류: 현재 필드와 입력이 남습니다.
        press("0.40", in: app)
        tap("field-save", in: app)
        XCTAssertTrue(label("field-error", in: app).contains("종말 눈금은 초기 눈금 0.50보다 커야 합니다"))
        XCTAssertEqual(final.value as? String, "입력 중, 0.40 mL, 실측")
        XCTAssertTrue(final.isSelected)
        attach("phone-error", app: app)
        for _ in 0..<4 { tap("field-key-erase", in: app) }
        press("25.30", in: app)
        tap("field-save", in: app)
        XCTAssertEqual(final.value as? String, "저장됨, 25.30 mL, 실측")
        XCTAssertTrue(app.buttons["field-trial-1"].label.contains("농도 0.09880 M"))

        tap("field-trial-2", in: app)
        XCTAssertTrue(app.buttons["field-trial-2"].isSelected)
        XCTAssertEqual(mass.value as? String, "비어 있음, —, 실측")
        XCTAssertTrue(app.buttons["field-trial-2"].label.contains("미완료"))
        attach("phone-saved", app: app)
        #else
        throw XCTSkip("iPhone 전용 화면입니다")
        #endif
    }

    @MainActor
    func testPhoneRecordReopensAfterRelaunch() throws {
        #if os(iOS)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone 전용 화면입니다")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["LAB_UI_TEST_BENCH"] = "record"
        // 4주차 기록이 있어야 catalog-4가 열리므로 재실행에도 남는 파일 저장소에 시드합니다.
        app.launchEnvironment["LAB_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["LAB_UI_TEST_SEED_WEEKS"] = "4"
        app.launch()
        let mass = app.buttons["field-row-mass"]
        let initial = app.buttons["field-row-initial"]
        let final = app.buttons["field-row-final"]
        guard mass.waitForExistence(timeout: 10) else { return XCTFail("현장 기록을 열지 못했습니다") }

        for (row, value) in [(mass, "0.5004"), (initial, "0.50"), (final, "25.30")] {
            row.tap()
            press(value, in: app)
            tap("field-save", in: app)
            XCTAssertTrue((row.value as? String)?.contains(value) == true)
        }
        app.terminate()
        app.launch()
        guard mass.waitForExistence(timeout: 10) else { return XCTFail("재실행 후 현장 기록을 열지 못했습니다") }
        tap("field-trial-1", in: app)
        XCTAssertTrue((mass.value as? String)?.contains("0.5004") == true)
        XCTAssertTrue((initial.value as? String)?.contains("0.50") == true)
        XCTAssertTrue((final.value as? String)?.contains("25.30") == true)
        final.tap()
        press("0.40", in: app)
        tap("field-save", in: app)
        XCTAssertTrue(label("field-error", in: app).contains("종말 눈금은 초기 눈금"))
        mass.tap()
        XCTAssertTrue((final.value as? String)?.contains("25.30") == true)
        attach("phone-reopened", app: app)
        #else
        throw XCTSkip("iPhone 전용 화면입니다")
        #endif
    }

    /// iPad 세로: 3D 실험대를 유지하고 경로를 줄입니다. 큰 글자에서도 표와 안내가 화면에 남습니다.
    @MainActor
    func testPadPortraitKeepsBenchShortensPathAndScalesText() throws {
        #if os(iOS)
        try skipOnPhone()
        let app = launch(scenario: "missing", portrait: true, largeText: true)
        XCTAssertTrue(text("bench-table-stats", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(label("bench-path", in: app), "KHP–NaOH")
        XCTAssertTrue(label("bench-missing-text", in: app).contains("2회차 KHP 질량"))
        XCTAssertTrue(app.buttons["bench-cell-mass-2"].isHittable)
        let banner = app.buttons["bench-banner-action"]
        XCTAssertTrue(banner.isHittable)
        XCTAssertFalse(banner.frame.intersects(app.buttons["bench-cell-mass-2"].frame))
        tap("bench-banner-action", in: app)
        XCTAssertTrue(text("bench-table-stats", in: app).waitForExistence(timeout: 5))
        attach("pad-portrait-large-text", app: app)
        #else
        throw XCTSkip("iPad 전용 확인입니다")
        #endif
    }

    /// Mac 하드웨어 키보드: 표 이동·편집 키, Space, V/M, Esc 순서, ⏎ 기록.
    @MainActor
    func testHardwareKeyboardOnMac() throws {
        #if os(macOS)
        let app = launch(scenario: "normal")
        XCTAssertTrue(app.buttons["bench-cell-mass-1"].waitForExistence(timeout: 10))
        let editor = app.textFields["bench-cell-editor"]
        func address() -> String { label("bench-cell-address", in: app) }
        func key(_ key: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = []) { app.typeKey(key, modifierFlags: flags) }

        tap("bench-cell-mass-1", in: app)
        XCTAssertTrue(address().contains("1회 KHP 질량"))
        key(.rightArrow)
        XCTAssertTrue(address().contains("2회 KHP 질량"))
        key(.downArrow)
        XCTAssertTrue(address().contains("2회 초기 눈금"))

        // F2 편집 → Esc는 편집만 취소합니다.
        key(.F2)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "0.35")
        key(.escape)
        XCTAssertFalse(editor.exists)
        XCTAssertTrue(address().contains("2회 초기 눈금"))

        // 숫자로 바로 편집 시작, ⇧⏎는 저장 후 위 칸.
        app.typeKey("0", modifierFlags: [])
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText(".45")
        XCTAssertEqual(editor.value as? String, "0.45")
        key(.return, .shift)
        XCTAssertTrue(address().contains("2회 KHP 질량"))
        XCTAssertTrue(app.buttons["bench-cell-initial-2"].label.contains("0.45"))

        // Backspace는 빈 값으로 편집 시작, Tab은 저장 후 오른쪽 회차.
        key(.delete)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String ?? "", "")
        editor.typeText("0.5090\t")
        XCTAssertTrue(address().contains("3회 KHP 질량"))
        XCTAssertTrue(app.buttons["bench-cell-mass-2"].label.contains("0.5090"))

        // 표가 쓰지 않는 키는 실험대로: Space 한 방울, M·V 도구.
        key(.space)
        XCTAssertEqual(label("bench-status-reading", in: app), "눈금 25.05 mL")
        // 입력 소스가 한글이면 같은 자리의 글자(ㅡ·ㅍ)로 눌러야 실제 키가 전달됩니다.
        func toolKey(_ latin: String, _ hangul: String, expects prefix: String) {
            app.typeKey(latin, modifierFlags: [])
            if !label("bench-status-hint", in: app).hasPrefix(prefix) { app.typeKey(hangul, modifierFlags: []) }
            XCTAssertTrue(label("bench-status-hint", in: app).hasPrefix(prefix), "\(latin) 키")
        }
        toolKey("m", "ㅡ", expects: "끌어서 옮기기")
        toolKey("v", "ㅍ", expects: "클릭 선택")

        // Esc 순서: 열린 메뉴 닫기 → 칸 선택 해제. 한 번에 하나만.
        text("bench-views", in: app).click()
        key(.escape)
        XCTAssertTrue(address().contains("3회 KHP 질량"))
        key(.escape)
        XCTAssertFalse(text("bench-cell-address", in: app).exists)

        // 칸을 고르지 않았으면 ⏎는 눈금 기록입니다.
        key(.return)
        XCTAssertTrue(app.buttons["bench-record"].label.contains("다시 기록 (현재 25.05)"))
        XCTAssertFalse(editor.exists)
        // ⌥7 창 토글.
        XCTAssertFalse(text("bench-window-trend", in: app).exists)
        app.typeKey("7", modifierFlags: .option)
        XCTAssertTrue(text("bench-window-trend", in: app).waitForExistence(timeout: 5))
        attach("mac-keyboard", app: app)
        #else
        throw XCTSkip("Mac 하드웨어 키보드 확인입니다")
        #endif
    }

    @MainActor
    private func press(_ keys: String, in app: XCUIApplication) {
        for key in keys { tap("field-key-\(key == "." ? "dot" : String(key))", in: app) }
    }

    @MainActor
    private func type(_ value: String, in app: XCUIApplication, replacing count: Int = 0) {
        let editor = app.textFields["bench-cell-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        if count > 0 {
            // 끝의 글자를 지우고 이어 씁니다: 0.10 → 25.05
            editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "25.0" + value + "\n")
        } else {
            editor.typeText(value)
        }
    }

    private func skipOnPhone() throws {
        #if os(iOS)
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone, "iPhone 현장 기록 화면은 다음 단계에서 검증합니다")
        #endif
    }

    @MainActor
    private func launch(scenario: String, failScene: Bool = false, portrait: Bool = false,
                        largeText: Bool = false) -> XCUIApplication {
        #if os(iOS)
        XCUIDevice.shared.orientation = portrait ? .portrait : .landscapeLeft
        #endif
        let app = XCUIApplication()
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["LAB_UI_TEST_APPEARANCE"] = "light"
        app.launchEnvironment["LAB_UI_TEST_BENCH"] = "record"
        app.launchEnvironment["LAB_UI_TEST_BENCH_SCENARIO"] = scenario
        if failScene { app.launchEnvironment["LAB_UI_TEST_BENCH3D_FAIL"] = "1" }
        app.launch()
        #if os(macOS)
        if !app.windows.firstMatch.waitForExistence(timeout: 2) { app.typeKey("n", modifierFlags: [.command, .shift]) }
        #endif
        return app
    }

    @MainActor
    private func text(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func label(_ id: String, in app: XCUIApplication) -> String {
        let element = text(id, in: app)
        XCTAssertTrue(element.waitForExistence(timeout: 5), id)
        // macOS는 Text의 내용을 label이 아니라 value로 내보냅니다.
        return element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    @MainActor
    private func tap(_ id: String, in app: XCUIApplication) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5), id)
        #if os(macOS)
        button.click()
        #else
        button.tap()
        #endif
    }

    @MainActor
    private func attach(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private extension XCUIElement {
    @MainActor
    func tapOrClick() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}
