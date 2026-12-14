// LabBenchPathUITests.swift
// 감독 지시(2026-11-15) 「실제 UI 경로 검증」용 드라이버. 시뮬레이터에서 앱을 실제로 눌러 공통 실험대의
// 열기 → 초기 배치 → 조작 → 완료 기록 → 닫기·재열기 경로를 걷고, 단계별 로그와 스크린샷을 LAB_SHOT_DIR에 남깁니다.
// 실행: TEST_RUNNER_LAB_SHOT_DIR=<폴더> xcodebuild test -only-testing:LabSimulatorUITests/LabBenchPathUITests/testWeek05

import XCTest
#if os(iOS)
import UIKit
#endif

final class LabBenchPathUITests: XCTestCase {
    private var lines: [String] = []
    private var tag = "run"
    private var shotIndex = 0
    private var app: XCUIApplication!

    private var outDir: URL? {
        ProcessInfo.processInfo.environment["LAB_SHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    override func setUp() {
        continueAfterFailure = true
    }

    override func tearDown() {
        guard let outDir else { return }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: outDir.appending(path: "\(tag).log"), atomically: true, encoding: .utf8)
    }

    // MARK: 주차별 경로 (4주차는 전용 실험대라 testWeek04가 따로 걷습니다)

    @MainActor func testWeek02() throws { try weekPath(2) }
    @MainActor func testWeek03() throws { try weekPath(3) }
    @MainActor func testWeek05() throws { try weekPath(5) }
    @MainActor func testWeek06() throws { try weekPath(6) }
    @MainActor func testWeek07() throws { try weekPath(7) }
    @MainActor func testWeek08() throws { try weekPath(8) }
    @MainActor func testWeek09() throws { try weekPath(9) }
    @MainActor func testWeek10() throws { try weekPath(10) }
    @MainActor func testWeek11() throws { try weekPath(11) }
    @MainActor func testWeek12() throws { try weekPath(12) }
    @MainActor func testWeek13() throws { try weekPath(13) }

    @MainActor
    private func weekPath(_ week: Int) throws {
        try XCTSkipUnless(isPad, "공통 실험대는 iPad·Mac용")
        tag = String(format: "week%02d", week)
        let store = UUID(), library = UUID().uuidString
        let portrait = ProcessInfo.processInfo.environment["LAB_PORTRAIT"] == "1"
        setOrientation(portrait: portrait)
        note("기기 \(deviceNote) · \(portrait ? "세로" : "가로")")
        launch(store: store, library: library, seedWeeks: [week])
        guard openWeek(week) else { return }
        let title = element("lab-bench-title")
        XCTAssertTrue(!text(title).isEmpty && !text(title).contains("주차"), "제목: \(text(title))")
        note("열림: \(text(title)) · \(status()) · \(placedText())")
        XCTAssertTrue(status().contains("단계 1/"), "기본 실험은 1단계에서 시작해야 합니다: \(status())")
        let placed = placedCounts()
        XCTAssertTrue(placed.total > 0 && placed.placed == placed.total, "기본 실험은 모든 항목이 놓여 있어야 합니다: \(placedText())")
        shot("open")
        dragCheck()

        // 두 단계를 수행한 뒤 닫고 다시 열어 진행 중 저장본이 그대로인지 봅니다.
        walk(limit: 2)
        let midway = status()
        closeBench()
        XCTAssertTrue(reopen(week), "닫은 뒤 다시 열지 못했습니다")
        XCTAssertEqual(status(), midway, "닫기·재열기 뒤 진행 상태가 달라졌습니다")
        note("진행 중 닫기·재열기: \(midway) → \(status())")

        walk(limit: 200)
        XCTAssertTrue(status().contains("필수 단계 완료"), "필수 단계를 끝내지 못했습니다: \(status())")
        shot("steps-done")
        finish()

        closeBench()
        XCTAssertTrue(reopen(week))
        verifyRecorded("닫기·재열기")
        app.terminate()
        launch(store: store, library: library, seedWeeks: [week])
        guard openWeek(week) else { return }
        verifyRecorded("앱 재실행")
        shot("relaunch")
        note("끝")
    }

    /// 4주차 전용 실험대: 배너의 단계 안내를 따라 헹굼 → 채우기 → 초기 눈금 → 적가 → 종말 눈금 기록까지 갑니다.
    @MainActor
    func testWeek04() throws {
        try XCTSkipUnless(isPad, "실험대는 iPad·Mac용")
        tag = "week04"
        let store = UUID(), library = UUID().uuidString
        setOrientation(portrait: ProcessInfo.processInfo.environment["LAB_PORTRAIT"] == "1")
        note("기기 \(deviceNote)")
        launch(store: store, library: library, seedWeeks: [4])
        guard openWeek(4, bench: "bench-banner") else { return }
        XCTAssertTrue(element("bench-mode-rehearsal").isSelected, "리허설 모드로 열려야 합니다")
        note("열림: 배너 「\(bannerText())」 · \(text(element("bench-status-save")))")
        XCTAssertTrue(bannerText().contains("단계 1/7"), "기본 실험은 기구가 놓인 채 1단계에서 시작해야 합니다: \(bannerText())")
        shot("open")
        // 채우기 전에 초기 눈금을 기록하면 거부되어야 합니다.
        element("bench-record").hit()
        note("채우기 전 초기 눈금 기록 시도: 배너 「\(bannerText())」 · 토스트 「\(text(element("bench-toast")))」")
        XCTAssertTrue(bannerText().contains("단계 1/7"), "채우기 전 기록이 받아들여졌습니다")
        let action = element("bench-banner-action")
        var guardCount = 0
        while action.exists, !bannerText().contains("한 방울씩"), guardCount < 80 {
            guardCount += 1
            let before = bannerText()
            action.hit()
            if bannerText() != before { note("「\(before)」 → 「\(bannerText())」 · \(text(element("bench-status-reading")))") }
        }
        // 닫고 다시 열어 진행 중 저장본을 확인합니다.
        let midway = text(element("bench-status-reading"))
        closeBench4()
        guard reopen4() else { return }
        XCTAssertEqual(text(element("bench-status-reading")), midway, "닫기·재열기 뒤 눈금이 달라졌습니다")
        note("진행 중 닫기·재열기: \(midway) → \(text(element("bench-status-reading"))) · 배너 「\(bannerText())」")
        let color = element("bench-zoom-color")
        guardCount = 0
        while !text(color).contains("옅은 분홍"), guardCount < 60 {
            guardCount += 1
            element("bench-drop").hit()
        }
        note("한 방울 × \(guardCount): \(text(element("bench-status-reading"))) · \(text(color))")
        shot("endpoint")
        element("bench-record").hit()
        XCTAssertTrue(bannerText().contains("기록 완료"), "종말 눈금 기록 뒤 배너: \(bannerText())")
        note("종말 눈금 기록: 배너 「\(bannerText())」 · \(text(element("bench-status-save")))")
        shot("recorded")
        closeBench4()
        guard reopen4() else { return }
        XCTAssertTrue(bannerText().contains("기록 완료"), "닫기·재열기: \(bannerText())")
        note("닫기·재열기 뒤: 배너 「\(bannerText())」")
        app.terminate()
        launch(store: store, library: library, seedWeeks: [4])
        guard openWeek(4, bench: "bench-banner") else { return }
        XCTAssertTrue(bannerText().contains("기록 완료"), "앱 재실행: \(bannerText())")
        note("앱 재실행 뒤: 배너 「\(bannerText())」 · \(text(element("bench-status-save")))")
        shot("relaunch")
    }

    /// 4주차 다시 열기: iPad는 상세 화면의 「리허설 시작」, Mac은 문서 탭에 남아 있는 실험대를 확인합니다.
    @MainActor
    private func reopen4() -> Bool {
        #if os(macOS)
        return element("bench-banner").waitForExistence(timeout: 8)
        #else
        return tapRehearse(bench: "bench-banner")
        #endif
    }

    @MainActor
    private func bannerText() -> String {
        let texts = element("bench-banner").staticTexts
        return (0..<min(texts.count, 2)).map { text(texts.element(boundBy: $0)) }.joined(separator: " · ")
    }

    // MARK: 프로젝트 경로

    /// 유형 지정 새 프로젝트: 빈 실험대에서 시작하고, 기본 제공 실험과 저장이 분리되며, 다시 열면 그대로입니다.
    @MainActor
    func testTypedProject() throws {
        try XCTSkipUnless(isPad)
        tag = "project-typed"
        setOrientation(portrait: false)
        let store = UUID(), library = UUID().uuidString
        launch(store: store, library: library, seedWeeks: [10])
        let template = element("project-template-10")
        for _ in 0..<4 where !template.isHittable { app.scrollUp() }
        guard template.waitForExistence(timeout: 5) else { return XCTFail("10주차 유형 카드를 찾지 못했습니다") }
        template.hit()
        let name = app.textFields["project-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        note("새 프로젝트 이름 기본값: \(name.value as? String ?? "")")
        shot("new-sheet")
        element("project-save").hit()
        XCTAssertTrue(element("experiment-detail").waitForExistence(timeout: 5))
        shot("detail")
        guard tapRehearse() else { return }
        note("열림: \(text(element("lab-bench-title"))) · \(status()) · \(placedText())")
        XCTAssertEqual(placedCounts().placed, 0, "새 프로젝트는 빈 실험대에서 시작해야 합니다")
        XCTAssertTrue(element("lab-bench-empty-open").exists, "빈 실험대 안내가 없습니다")
        shot("empty-bench")
        // 놓지 않은 채 수행을 시도하면 거부되어야 합니다.
        tapIfHittable(element("lab-bench-target-select"))
        note("빈 실험대에서 대상 선택: 토스트 「\(toast())」")
        element("lab-bench-empty-open").hit()
        let all = element("lab-bench-place-all")
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        shot("cabinet")
        all.hit()
        let counts = placedCounts()
        XCTAssertEqual(counts.placed, counts.total, "모두 놓기 뒤: \(placedText())")
        note("모두 놓기: \(placedText())")
        tapIfHittable(element("lab-bench-window-close-cabinet"))
        shot("placed-all")
        walk(limit: 2)
        let midway = status()
        closeBench()
        // 같은 주차의 기본 제공 실험은 따로 1단계에서 시작합니다.
        guard openWeek(10) else { return }
        XCTAssertTrue(status().contains("단계 1/"), "기본 제공 10주차가 프로젝트 진행에 영향을 받았습니다: \(status())")
        note("기본 제공 10주차: \(status()) · \(placedText())")
        app.terminate()
        launch(store: store, library: library, seedWeeks: [10])
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES %@", "project-[0-9A-Fa-f-]{36}")).firstMatch
        if !row.waitForExistence(timeout: 5) { shot("home-after-relaunch") }
        guard row.exists else { return fail("저장된 프로젝트를 홈에서 찾지 못했습니다") }
        row.hit()
        guard tapRehearse() else { return }
        XCTAssertEqual(status(), midway, "프로젝트 저장본 재열기")
        note("앱 재실행 뒤 프로젝트 재열기: \(status()) · \(placedText())")
        shot("reopened")
    }

    /// 유형 미지정 자유 실험대: 절차·완료 기록 없이 기구만 놓고 옮깁니다.
    @MainActor
    func testFreeBench() throws {
        try XCTSkipUnless(isPad)
        tag = "project-free"
        setOrientation(portrait: false)
        let store = UUID(), library = UUID().uuidString
        launch(store: store, library: library)
        element("project-new").hit()
        let name = app.textFields["project-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.hit()
        name.typeText("Free Bench Check")
        element("project-save").hit()
        let open = element("project-open-free-bench")
        guard open.waitForExistence(timeout: 5) else { return XCTFail("실험대 열기 버튼이 없습니다") }
        shot("blank-project")
        let guide = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '자유 실험대' OR value CONTAINS '자유 실험대'")).firstMatch
        XCTAssertTrue(guide.exists, "빈 프로젝트 안내 문구")
        note("빈 프로젝트 문구: \(guide.exists ? text(guide) : "없음")")
        open.hit()
        let title = element("lab-bench-title")
        guard title.waitForExistence(timeout: 10) else { return XCTFail("자유 실험대가 열리지 않았습니다") }
        note("열림: \(text(title)) · \(status()) · \(placedText())")
        XCTAssertEqual(text(title), "자유 실험대")
        XCTAssertEqual(status(), "절차 없음")
        XCTAssertFalse(element("lab-bench-finish").exists, "자유 실험대에 완료 기록 버튼이 있습니다")
        shot("free-open")
        tapIfHittable(element("lab-bench-empty-open"))
        for id in ["Beaker", "Erlenmeyer250mL"] {
            let item = element("lab-bench-item-\(id)")
            for _ in 0..<6 where !item.isHittable { element("lab-bench-window-cabinet").scrollUp() }
            guard item.waitForExistence(timeout: 5) else { XCTFail("보관함에 \(id)가 없습니다"); continue }
            item.hit()
        }
        XCTAssertEqual(placedCounts().placed, 2, placedText())
        tapIfHittable(element("lab-bench-window-close-cabinet"))
        shot("free-placed")
        dragCheck()
        let before = placedText()
        closeBench()
        app.terminate()
        launch(store: store, library: library)
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES %@", "project-[0-9A-Fa-f-]{36}")).firstMatch
        #if os(macOS)
        // Mac 목록은 일부 행만 보이므로 이름으로 좁힙니다.
        let search = app.textFields["project-search"]
        if search.waitForExistence(timeout: 5) { search.hit(); search.typeText("Free Bench") }
        #endif
        if !row.waitForExistence(timeout: 5) { shot("home-after-relaunch") }
        guard row.exists else {
            let ids = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'project-' OR identifier BEGINSWITH 'experiment-' OR identifier BEGINSWITH 'destination-'")).allElementsBoundByIndex.map(\.identifier)
            return fail("저장된 빈 프로젝트를 홈에서 찾지 못했습니다 · 보이는 식별자 \(ids)")
        }
        row.hit()
        guard open.waitForExistence(timeout: 5) else { return XCTFail("실험대 열기 버튼이 없습니다") }
        open.hit()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(placedText(), before, "자유 실험대 저장본 재열기")
        note("앱 재실행 뒤: \(placedText())")
        shot("free-reopened")
    }

    // MARK: 걷기

    /// 현재 단계를 사용자가 하듯이 조작해 limit 단계만큼 진행합니다.
    @MainActor
    private func walk(limit: Int) {
        var performed = 0
        while performed < limit, !status().contains("필수 단계 완료") {
            let id = currentStepID() ?? "?"
            let before = status()
            tapIfHittable(element("lab-bench-target-select"))
            var action = ""
            if element("lab-bench-stopwatch-start").exists {
                action = stopwatch(id)
            } else if app.sliders["lab-bench-flow"].exists {
                action = burette(id)
            } else if element("lab-bench-dose-drop").exists {
                action = drops(before: before)
            } else {
                if element("lab-bench-reading-shown").exists { action = readInstrument() + " · " }
                if element("lab-bench-choice").exists { action = choose(id) }
                let perform = element("lab-bench-step-perform")
                guard perform.waitForExistence(timeout: 5) else {
                    fail("\(before) [\(id)] 수행 버튼이 없습니다")
                    shot("stuck-\(id)")
                    return
                }
                action += "「\(perform.label)」 누름"
                if !perform.isEnabled { action += " (비활성)" }
                perform.hit()
            }
            guard changed(from: before) else {
                fail("\(before) [\(id)] \(action) → 진행하지 않음 · 토스트 「\(toast())」")
                shot("stuck-\(id)")
                return
            }
            note("\(before) [\(id)] \(action) → \(status())")
            if tag == "week03", id == "mix" { turbidity() }
            performed += 1
        }
    }


    /// 계기 표시(「계기 표시 20.0 ℃ …」)를 읽고, 큰 단위·작은 단위 조절 버튼으로 그 값에 맞춥니다.
    @MainActor
    private func readInstrument() -> String {
        let shown = number(in: text(element("lab-bench-reading-shown"))) ?? .nan
        let fine = element("lab-bench-quantity"), coarse = element("lab-bench-quantity-coarse")
        func current() -> Double { number(in: fine.value.map { "\($0)" } ?? "") ?? .nan }  // Mac은 숫자(25), iPad는 문자열(「25 ℃」)로 내보냅니다
        func click(_ stepper: XCUIElement, up: Bool) {
            #if os(macOS)
            let arrow = up ? stepper.incrementArrows.firstMatch : stepper.decrementArrows.firstMatch
            #else
            let arrow = stepper.buttons[up ? "Increment" : "Decrement"]
            #endif
            arrow.hit()
        }
        let start = current()
        if start.isNaN { note("  스테퍼 진단: type \(fine.elementType.rawValue) exists \(fine.exists) value \(String(describing: fine.value)) label \(fine.label) 트리 \(fine.debugDescription.prefix(700))") }
        var guardCount = 0
        while abs(shown - current()) >= 1, guardCount < 120 { guardCount += 1; click(coarse, up: shown > current()) }
        while abs(shown - current()) > 0.05, guardCount < 240 { guardCount += 1; click(fine, up: shown > current()) }
        return "계기 표시 \(shown) · 입력 \(start) → \(current()) (조작 \(guardCount)번)"
    }

    /// 9주차 초시계: 배속을 고르고 혼합을 시작한 뒤, 표시가 사라질 때까지 정지를 눌러 봅니다(사라지기 전에는 거부되어야 합니다).
    @MainActor
    private func stopwatch(_ id: String) -> String {
        let before = status()
        let speed = app.segmentedControls["lab-bench-stopwatch-speed"]
        if speed.exists { speed.buttons["×8"].hit() }
        element("lab-bench-stopwatch-start").hit()
        Thread.sleep(forTimeInterval: 1.2)
        let running = stopwatchText()
        Thread.sleep(forTimeInterval: 1.0)
        let later = stopwatchText()
        if id == "c1" { shot("stopwatch-running") }
        let stop = element("lab-bench-stopwatch-stop")
        var early = ""
        var taps = 0
        let start = Date()
        while Date().timeIntervalSince(start) < 150 {
            stop.hit()
            taps += 1
            if changed(from: before, timeout: 0.6) { break }
            if early.isEmpty { early = toast() }
            Thread.sleep(forTimeInterval: 1.5)
        }
        if id == "c1" { shot("stopwatch-stopped") }
        return "초시계 ×8: 진행 표시 「\(running)」 → 「\(later)」, 이른 정지 거부 「\(early)」, 정지 \(taps)번째에 기록"
    }

    @MainActor
    private func stopwatchText() -> String {
        let q = staticText(prefix: "경과 ")
        return q.exists ? text(q) : "(없음)"
    }

    /// 5·7주차 뷰렛: 꼭지 유량을 열어 누적이 실시간으로 오르는지 보고, 정답 보기의 당량점 근처까지 적가한 뒤 기록합니다.
    @MainActor
    private func burette(_ id: String) -> String {
        let slider = app.sliders["lab-bench-flow"]
        let t0 = total()
        slider.adjust(toNormalizedSliderPosition: 0.12)
        Thread.sleep(forTimeInterval: 0.5)
        let t1 = total()
        shot("flow-\(id)")
        Thread.sleep(forTimeInterval: 0.8)
        let t2 = total()
        element("lab-bench-flow-close").hit()
        let t3 = total()
        Thread.sleep(forTimeInterval: 0.7)
        let t4 = total()
        XCTAssertTrue(t1 > t0 && t2 > t1, "유량을 연 동안 누적이 실시간으로 올라야 합니다: \(t0) → \(t1) → \(t2)")
        XCTAssertEqual(t3, t4, accuracy: 1e-9, "꼭지를 닫은 뒤에는 누적이 멈춰야 합니다")
        var out = "유량: 누적 \(t0) → \(t1) → \(t2) mL, 닫은 뒤 \(t3) → \(t4) mL"

        // 7주차 탈색: 한 방울 뒤의 탈색 표시가 시간에 따라 바뀌는지 봅니다.
        let fade = element("lab-bench-fade")
        if fade.exists {
            element("lab-bench-dose-drop").hit()
            let f0 = text(fade)
            shot("fade-\(id)-0")
            Thread.sleep(forTimeInterval: 2.5)
            let f1 = text(fade)
            shot("fade-\(id)-1")
            out += " · 탈색 표시 「\(f0)」 → 「\(f1)」"
        }

        let answer = element("lab-bench-answer")
        if answer.exists, !element("lab-bench-equivalence").exists { answer.hit() }
        let equivalence = element("lab-bench-equivalence")
        let goal = equivalence.waitForExistence(timeout: 2) ? number(in: text(equivalence)) : nil
        out += " · 정답 보기 「\(equivalence.exists ? text(equivalence) : "없음")」"
        let big = element("lab-bench-dose-big"), drop = element("lab-bench-dose-drop")
        var guardCount = 0
        if let goal {
            while total() < goal - 1, guardCount < 80 {
                guardCount += 1
                if refillIfNeeded() { out += " · 재충전" }
                big.hit()
            }
            while total() < goal + 0.04, guardCount < 160 {
                guardCount += 1
                if refillIfNeeded() { out += " · 재충전" }
                drop.hit()
            }
        } else {
            for _ in 0..<3 { big.hit() }
        }
        element("lab-bench-stir").hit()
        shot("endpoint-\(id)")
        out += " · 종말점에서 누적 \(total()) mL · 용기 「\(vesselText())」"
        element("lab-bench-dose-record").hit()
        return out
    }

    /// 뷰렛이 비면 첫 구간 눈금을 읽어 입력하고 다시 채웁니다.
    @MainActor
    private func refillIfNeeded() -> Bool {
        let refill = element("lab-bench-refill")
        guard refill.exists else { return false }
        let reading = staticText(prefix: "현재 눈금 ")
        let value = reading.exists ? number(in: text(reading)) ?? 0 : 0
        let field = app.textFields["lab-bench-first-reading"]
        field.hit()
        field.typeText(String(format: "%.2f", value))
        shot("refill")
        refill.hit()
        note("  재충전: 첫 구간 판독 \(value) mL 입력 · 토스트 「\(toast())」")
        return true
    }

    /// 방울 적가: 한 방울씩 넣으며 기록을 시도해, 정해진 방울 수(또는 색 변화)에 닿아야 기록되는지 봅니다.
    @MainActor
    private func drops(before: String) -> String {
        let drop = element("lab-bench-dose-drop"), record = element("lab-bench-dose-record")
        var refused = ""
        for count in 1...60 {
            drop.hit()
            record.hit()
            if changed(from: before, timeout: 0.8) { return "한 방울 × \(count) 뒤 기록" + (refused.isEmpty ? "" : " (그 전 기록 거부 「\(refused)」)") }
            if refused.isEmpty { refused = toast() }
        }
        return "한 방울 × 60 (기록되지 않음)"
    }

    /// 선택·판정: 첫 선택지를 고릅니다(경로 검증이 목적이라 정답 여부는 보지 않습니다).
    @MainActor
    private func choose(_ id: String) -> String {
        let segmented = app.segmentedControls["lab-bench-choice"]
        if segmented.exists {
            let first = segmented.buttons.element(boundBy: 0)
            first.hit()
            return "선택 「\(first.label)」 · "
        }
        // 고르지 않고 기록하면 거부되어야 합니다.
        let perform = element("lab-bench-step-perform")
        var refused = ""
        if perform.exists {
            perform.hit()
            refused = toast()
        }
        let picker = element("lab-bench-choice")
        let wheel = app.pickerWheels.firstMatch
        if wheel.exists {
            let shown = wheel.value as? String ?? ""
            wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).hit()
            return "휠 선택(처음 표시 「\(shown)」 → 「\(wheel.value as? String ?? "")」, 미선택 기록 거부 「\(refused)」) · "
        }
        let option = picker.buttons.firstMatch.exists ? picker.buttons.firstMatch : picker.descendants(matching: .any).element(boundBy: 1)
        let label = option.label
        option.hit()
        return "목록 선택 「\(label)」 (미선택 기록 거부 「\(refused)」) · "
    }

    /// 3주차 탁도: 혼합 직후 시간에 따라 탁도 글자가 오르는지 봅니다.
    @MainActor
    private func turbidity() {
        var seen: [String] = []
        for (index, wait) in [0.3, 3.0, 5.0, 6.0].enumerated() {
            Thread.sleep(forTimeInterval: wait)
            seen.append(vesselText())
            shot("turbidity-\(index)")
        }
        note("  3주차 탁도 경과: " + seen.joined(separator: " → "))
    }

    /// 3D 실험대를 직접 눌러 항목을 고르고 끌어 놓습니다. 장면은 접근성 요소가 아니어서 좌표로 누릅니다.
    @MainActor
    private func dragCheck() {
        let window = app.windows.firstMatch
        let saveBefore = text(element("lab-bench-status-save"))
        var hit: CGVector?
        search: for y in [0.50, 0.58, 0.44, 0.66] {
            for x in [0.20, 0.28, 0.36, 0.44, 0.52, 0.12] {
                window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).hit()
                if element("lab-bench-remove").waitForExistence(timeout: 0.6) {
                    hit = CGVector(dx: x, dy: y)
                    break search
                }
            }
        }
        guard let hit else {
            fail("3D 실험대를 눌러 항목을 고르지 못했습니다")
            shot("drag-nohit")
            return
        }
        let name = operateTitle()
        shot("drag-before")
        let from = window.coordinate(withNormalizedOffset: hit)
        let to = window.coordinate(withNormalizedOffset: CGVector(dx: hit.dx + 0.07, dy: hit.dy + 0.10))
        from.drag(to: to)
        Thread.sleep(forTimeInterval: 0.6)
        shot("drag-after")
        let saveAfter = text(element("lab-bench-status-save"))
        note("3D 누르기 (\(hit.dx), \(hit.dy)) → 조작 창 「\(name)」 · 끌어 놓기 뒤 저장 「\(saveBefore)」 → 「\(saveAfter)」 · 여전히 선택 「\(operateTitle())」")
        XCTAssertNotEqual(saveBefore, saveAfter, "끌어 놓은 뒤 위치가 저장되지 않았습니다")
    }

    @MainActor
    private func operateTitle() -> String {
        let texts = element("lab-bench-operate-window").staticTexts
        return (0..<min(texts.count, 3)).map { text(texts.element(boundBy: $0)) }.joined(separator: " / ")
    }

    @MainActor
    private func finish() {
        let button = element("lab-bench-finish")
        guard button.waitForExistence(timeout: 5) else { return fail("완료 기록 버튼이 없습니다") }
        XCTAssertTrue(button.isEnabled, "필수 단계를 끝냈는데 완료 기록이 비활성입니다")
        button.hit()
        let message = toast()
        XCTAssertTrue(message.contains("리허설 완료를 기록했습니다"), "완료 토스트: \(message)")
        XCTAssertFalse(button.isEnabled, "완료 기록 뒤에도 버튼이 활성입니다")
        note("완료 기록: 토스트 「\(message)」 · \(text(element("lab-bench-status-save")))")
        shot("finished")
        tapIfHittable(element("lab-bench-record"))
        if element("lab-bench-window-record").waitForExistence(timeout: 3) { shot("record-window") }
        tapIfHittable(element("lab-bench-window-close-record"))
    }

    @MainActor
    private func verifyRecorded(_ label: String) {
        XCTAssertTrue(status().contains("필수 단계 완료"), "\(label): \(status())")
        let button = element("lab-bench-finish")
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertFalse(button.isEnabled, "\(label): 완료 기록이 다시 활성입니다(중복 기록 가능)")
        let done = staticText(prefix: "완료를 기록했습니다")
        XCTAssertTrue(done.exists, "\(label): 완료 기록 문구가 없습니다")
        let counts = placedCounts()
        XCTAssertEqual(counts.placed, counts.total, "\(label): \(placedText())")
        note("\(label) 뒤: \(status()) · \(placedText()) · 완료 문구 \(done.exists ? "있음" : "없음") · 완료 버튼 \(button.isEnabled ? "활성" : "비활성")")
    }

    // MARK: 이동

    @MainActor
    private func launch(store: UUID, library: String, seedWeeks: [Int] = []) {
        let app = XCUIApplication()
        app.launchEnvironment["LAB_UI_TEST_APPEARANCE"] = "light"
        app.launchEnvironment["LAB_UI_TEST_STORE"] = store.uuidString
        app.launchEnvironment["LAB_UI_TEST_PROJECT_LIBRARY"] = library
        if !seedWeeks.isEmpty { app.launchEnvironment["LAB_UI_TEST_SEED_WEEKS"] = seedWeeks.map(String.init).joined(separator: ",") }
        if let size = ProcessInfo.processInfo.environment["LAB_CONTENT_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        #if os(macOS)
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        #endif
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 3) { app.typeKey("n", modifierFlags: [.command, .shift]) }
        #endif
        self.app = app
        XCTAssertTrue(element("destination-home").waitForExistence(timeout: 10), "홈이 열리지 않았습니다")
    }

    @MainActor
    private func openWeek(_ week: Int, bench: String = "lab-bench-title") -> Bool {
        #if os(macOS)
        element("workspace-nav-flask").hit()
        #else
        let tab = app.buttons.matching(NSPredicate(format: "label == '실험' OR identifier == '실험'")).firstMatch
        guard tab.waitForExistence(timeout: 5) else { fail("실험 탭이 없습니다"); return false }
        if !tab.isSelected { tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).hit() }
        #endif
        let row = element("experiment-week-\(week)")
        // 한 화면씩 넘기면 가운데 주차를 지나칠 수 있어 짧게 끌어 올립니다.
        #if os(macOS)
        // Mac의 목록은 일부 행만 접근성 트리에 나타나므로 검색창으로 주차를 좁힙니다.
        let search = app.textFields["project-search"]
        if search.waitForExistence(timeout: 5) {
            search.hit()
            search.typeText([2: "부피측정", 3: "화학양론", 4: "표준용액", 5: "미지 시료", 6: "완충용액", 7: "과망간산", 8: "르샤틀리에",
                             9: "반응속도", 10: "열량계", 11: "재결정", 12: "금속의 반응성", 13: "기체 법칙"][week] ?? "\(week)주차")
        }
        #endif
        var attempt = 0
        // Mac은 클릭할 때 화면 밖의 행도 자동으로 스크롤해 주므로 행이 트리에 있으면 충분합니다.
        func reachable() -> Bool {
            #if os(macOS)
            return row.exists
            #else
            return row.exists && row.isHittable
            #endif
        }
        while !reachable(), attempt < 24 {
            attempt += 1
            #if os(macOS)
            // 한쪽으로만 밀면 지나치므로 아래로 8번, 위로 4번씩 번갈아 훑습니다.
            app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: (attempt / 8) % 2 == 0 ? -120 : 120)
            #else
            app.scrollUp(short: true)
            #endif
        }
        guard row.waitForExistence(timeout: 5) else {
            let ids = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'experiment-week-'")).allElementsBoundByIndex.map(\.identifier)
            fail("\(week)주차 실험이 목록에 없습니다 · 보이는 주차 행: \(ids)"); shot("no-week-row"); return false
        }
        row.hit()
        return tapRehearse(bench: bench)
    }

    @MainActor
    private func tapRehearse(bench: String = "lab-bench-title") -> Bool {
        let rehearse = element("experiment-rehearse")
        for _ in 0..<4 where !rehearse.isHittable { app.scrollUp() }
        guard rehearse.waitForExistence(timeout: 5), rehearse.isHittable else { fail("리허설 시작 버튼을 누를 수 없습니다"); return false }
        rehearse.hit()
        guard element(bench).waitForExistence(timeout: 12) else {
            fail("실험대가 열리지 않았습니다")
            shot("not-opened")
            return false
        }
        Thread.sleep(forTimeInterval: 1.0)
        return true
    }

    @MainActor
    private func closeBench() {
        #if os(macOS)
        // Mac은 문서 탭 구조라 실험대를 닫는 대신 다른 문서(데이터)로 갔다가 돌아옵니다. 화면 상태는 메모리에 남으므로
        // 저장 후 다시 여는 검증은 앱 재실행으로 합니다.
        element("workspace-document-data").hit()
        Thread.sleep(forTimeInterval: 0.8)
        element("workspace-document-experiment").hit()
        #else
        let back = element("lab-bench-back")
        guard back.waitForExistence(timeout: 5) else { return fail("닫기 버튼이 없습니다") }
        back.hit()
        XCTAssertTrue(element("experiment-rehearse").waitForExistence(timeout: 5) || element("project-open-free-bench").waitForExistence(timeout: 2),
                      "실험대를 닫아도 상세 화면으로 돌아오지 않았습니다")
        #endif
    }

    @MainActor
    private func reopen(_ week: Int) -> Bool {
        #if os(macOS)
        return element("lab-bench-title").waitForExistence(timeout: 8)
        #else
        return tapRehearse()
        #endif
    }

    // MARK: 읽기

    @MainActor
    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func text(_ element: XCUIElement) -> String {
        guard element.exists else { return "(없음)" }
        return element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    @MainActor
    private func status() -> String { text(element("lab-bench-status-step")) }

    /// Mac의 Text는 내용을 label이 아니라 value로 내보내므로 둘 다 봅니다.
    @MainActor
    private func staticText(prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", prefix, prefix)).firstMatch
    }

    @MainActor
    private func placedText() -> String {
        let q = staticText(prefix: "실험대 ")
        return q.exists ? text(q) : "(실험대 개수 표시 없음)"
    }

    @MainActor
    private func placedCounts() -> (placed: Int, total: Int) {
        let numbers = placedText().split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        return numbers.count >= 2 ? (numbers[0], numbers[1]) : (-1, -1)
    }

    @MainActor
    private func currentStepID() -> String? {
        let q = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'lab-bench-step-' AND label ENDSWITH ', 현재'")).firstMatch
        return q.exists ? String(q.identifier.dropFirst("lab-bench-step-".count)) : nil
    }

    @MainActor
    private func toast() -> String {
        let toast = element("lab-bench-toast")
        return toast.waitForExistence(timeout: 1.2) ? text(toast) : ""
    }

    @MainActor
    private func total() -> Double { number(in: text(element("lab-bench-dose-total"))) ?? -1 }

    @MainActor
    private func vesselText() -> String {
        let texts = element("lab-bench-vessels").staticTexts
        return (0..<min(texts.count, 6)).map { text(texts.element(boundBy: $0)) }.joined(separator: " | ")
    }

    private func number(in string: String) -> Double? {
        let parts = string.replacingOccurrences(of: ",", with: "").split(whereSeparator: { !($0.isNumber || $0 == ".") })
        return parts.compactMap { Double($0) }.first
    }

    @MainActor
    private func changed(from before: String, timeout: TimeInterval = 3) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if status() != before { return true }
            Thread.sleep(forTimeInterval: 0.15)
        } while Date() < end
        return false
    }

    @MainActor
    private func tapIfHittable(_ element: XCUIElement) {
        if element.exists, element.isHittable { element.hit() }
    }

    // MARK: 기록

    private func note(_ line: String) { lines.append(line); print("LABNOTE[\(tag)] \(line)") }

    private func fail(_ line: String) {
        lines.append("실패: \(line)")
        print("LABNOTE[\(tag)] 실패: \(line)")
        XCTFail(line)
    }

    @MainActor
    private func shot(_ name: String) {
        #if os(macOS)
        guard ProcessInfo.processInfo.environment["LAB_SHOTS"] == "1" else { return }
        #endif
        shotIndex += 1
        #if os(macOS)
        let screenshot = app.windows.firstMatch.screenshot()
        #else
        let screenshot = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(tag)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let outDir else { return }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: outDir.appending(path: String(format: "%@-%02d-%@.png", tag, shotIndex, name)))
    }
}

// MARK: - 플랫폼 헬퍼

@MainActor
extension LabBenchPathUITests {
    var isPad: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }

    var deviceNote: String {
        #if os(iOS)
        "\(UIDevice.current.name) · \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        #else
        "Mac · \(ProcessInfo.processInfo.operatingSystemVersionString)"
        #endif
    }

    func setOrientation(portrait: Bool) {
        #if os(iOS)
        XCUIDevice.shared.orientation = portrait ? .portrait : .landscapeLeft
        #endif
    }

    /// 4주차 실험대 닫기: iPad는 뒤로 버튼, Mac은 ⌘[.
    @MainActor
    func closeBench4() {
        let element = { (id: String) in self.app.descendants(matching: .any).matching(identifier: id).firstMatch }
        #if os(macOS)
        element("workspace-document-data").hit()
        Thread.sleep(forTimeInterval: 0.8)
        element("workspace-document-experiment").hit()
        #else
        let back = app.descendants(matching: .any).matching(identifier: "bench-back").firstMatch
        if back.waitForExistence(timeout: 5) { back.hit() }
        #endif
    }
}

extension XCUIElement {
    /// iPad는 탭, Mac은 클릭.
    func hit() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }

    func scrollUp(short: Bool = false) {
        #if os(macOS)
        let target = (self as? XCUIApplication)?.windows.firstMatch ?? self
        target.scroll(byDeltaX: 0, deltaY: short ? -150 : -400)
        #else
        if short {
            coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        } else {
            swipeUp()
        }
        #endif
    }
}

extension XCUICoordinate {
    func hit() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }

    func drag(to other: XCUICoordinate) {
        #if os(macOS)
        click(forDuration: 0.15, thenDragTo: other)
        #else
        press(forDuration: 0.15, thenDragTo: other, withVelocity: .slow, thenHoldForDuration: 0.2)
        #endif
    }
}
