import XCTest
#if os(iOS)
import UIKit
#endif

final class HomeNavigationTests: XCTestCase {
    @MainActor
    func testDestinationsAndExperimentDetail() {
        let app = launchHome(seedWeeks: [2])
        openDestination("flask", in: app)
        XCTAssertTrue(element("destination-experiments", in: app).waitForExistence(timeout: 5))

        openDestination("chart.xyaxis.line", in: app)
        XCTAssertTrue(element("destination-data", in: app).waitForExistence(timeout: 5))

        openDestination("book", in: app)
        XCTAssertTrue(element("destination-reagents", in: app).waitForExistence(timeout: 5))

        openDestination("gearshape", in: app)
        XCTAssertTrue(element("destination-settings", in: app).waitForExistence(timeout: 5))

        #if os(macOS)
        app.typeKey("1", modifierFlags: .command)
        #else
        openDestination("house", in: app)
        #endif
        XCTAssertTrue(element("destination-home", in: app).waitForExistence(timeout: 5))
        let card = element("experiment-week-2", in: app)
        #if os(iOS)
        if !card.isHittable { app.swipeUp() }
        #endif
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        activate(card)
        XCTAssertTrue(element("experiment-detail", in: app).waitForExistence(timeout: 5))
    }

    #if os(iOS)
    @MainActor
    func testPhoneTabsAndSettings() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = launchHome(dark: nil, seedWeeks: [4])
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        XCTAssertEqual(tabBar.buttons.count, 5)

        openDestination("shippingbox", in: app)
        XCTAssertTrue(element("destination-equipment", in: app).waitForExistence(timeout: 5))
        openDestination("book", in: app)
        XCTAssertTrue(element("destination-reagents", in: app).waitForExistence(timeout: 5))

        openDestination("gearshape", in: app)
        XCTAssertTrue(app.navigationBars["설정"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["버전"].exists)
        XCTAssertFalse(app.staticTexts["적정 시뮬레이터"].exists)
        let appearance = app.segmentedControls.firstMatch
        let original = appearance.buttons.allElementsBoundByIndex.first(where: \.isSelected)
        let changed = appearance.buttons[original?.label == "다크" ? "라이트" : "다크"]
        activate(changed)
        XCTAssertTrue(changed.isSelected)
        defer { if let original { activate(original) } }

        openDestination("flask", in: app)
        let project = element("experiment-week-4", in: app)
        for _ in 0..<4 where !project.isHittable { app.swipeUp() }
        activate(project)
        let data = element("experiment-data", in: app)
        for _ in 0..<4 where !data.isHittable { app.swipeUp() }
        activate(data)
        XCTAssertTrue(app.navigationBars["표준용액의 제조와 표준화 · 분석 세션"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabBar.buttons["데이터"].isSelected)
        openDestination("flask", in: app)
        XCTAssertTrue(app.navigationBars["표준용액의 제조와 표준화"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        openDestination("gearshape", in: app)
        XCTAssertTrue(changed.isSelected)
        capture("iphone-settings", app: app, terminate: false)
    }
    #endif

    @MainActor
    func testProjectFolderAndRenameSurviveRelaunch() throws {
        #if os(iOS)
        try XCTSkipUnless(isPad)
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        let app = launchHome(projectLibrary: UUID().uuidString)
        XCTAssertFalse(app.staticTexts["실험 목록"].exists)
        XCTAssertFalse(app.staticTexts["다음 실험"].exists)
        activate(element("project-new-folder", in: app))
        let folderName = app.textFields["project-folder-name"].firstMatch
        XCTAssertTrue(folderName.waitForExistence(timeout: 5))
        activate(folderName)
        folderName.typeText("Pilot Studies")
        activate(element("project-folder-save", in: app))
        let folder = projectRow("Pilot Studies", in: app)
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        activate(folder)

        activate(element("project-new", in: app))
        let name = app.textFields["project-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        activate(name)
        name.typeText("Titration Pilot")
        activate(element("project-save", in: app))
        let detail = element("experiment-detail", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, "Titration Pilot")

        activate(element("project-edit", in: app))
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        activate(name)
        name.typeText(" B")
        activate(element("project-save", in: app))
        XCTAssertEqual(detail.label, "Titration Pilot B")
        app.terminate()
        app.launch()
        openDestination("house", in: app)
        XCTAssertTrue(element("destination-home", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        activate(folder)
        let reopened = projectRow("Titration Pilot B", in: app)
        XCTAssertTrue(reopened.waitForExistence(timeout: 5))
        capture("project-folder-reopened", app: app, terminate: false)
        activate(reopened)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, "Titration Pilot B")
    }

    #if os(macOS)
    #if os(macOS)
    /// 로컬 프로젝트: 이름을 바꾸면 「저장 안 됨」, 저장하면 사라지고, 앱을 다시 열어도 유지됩니다(저장 위치는 UI 테스트 모드가 미리 채웁니다).
    @MainActor
    func testLocalProjectSaveAndReopen() throws {
        let app = launchHome(projectLibrary: UUID().uuidString)
        activate(element("project-new", in: app))
        let name = app.textFields["project-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(element("project-storage-path", in: app).exists)
        activate(name)
        name.typeText("Local Save")
        activate(element("project-save", in: app))
        let detail = element("experiment-detail", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let save = element("project-file-save", in: app)
        let unsaved = element("project-file-unsaved", in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(unsaved.exists)

        activate(element("project-edit", in: app))
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        activate(name)
        name.typeText(" B")
        activate(element("project-save", in: app))
        XCTAssertTrue(unsaved.waitForExistence(timeout: 5))
        activate(save)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: unsaved)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)

        app.terminate()
        app.launch()
        openDestination("house", in: app)
        // 목록이 길어 화면 밖의 행은 그려지지 않으므로 검색으로 찾습니다.
        let search = app.textFields["project-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        activate(search)
        search.typeText("Local Save")
        let reopened = projectRow("Local Save B", in: app)
        XCTAssertTrue(reopened.waitForExistence(timeout: 5))
        activate(reopened)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, "Local Save B")
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(unsaved.exists)
    }
    #endif

    @MainActor
    func testSettingsPersistAndControlWorkspace() {
        let app = launchHome(projectLibrary: UUID().uuidString, useSystemAppearance: true)
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(element("destination-settings", in: app).waitForExistence(timeout: 5))
        let dark = app.radioButtons["다크"]
        XCTAssertTrue(dark.exists)
        activate(dark)
        XCTAssertEqual(dark.value as? Int, 1)

        let templates = element("settings-show-templates", in: app)
        XCTAssertTrue(templates.exists)
        activate(templates)
        openDestination("house", in: app)
        XCTAssertFalse(element("project-template-4", in: app).exists)
        XCTAssertTrue(element("project-new", in: app).isHittable)

        app.terminate()
        app.launch()
        openDestination("house", in: app)
        XCTAssertFalse(element("project-template-4", in: app).exists)
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        XCTAssertEqual(dark.value as? Int, 1)
        capture("settings-dark", app: app, terminate: false)

        let reset = element("settings-reset-titration", in: app)
        XCTAssertFalse(reset.isEnabled)
        activate(element("settings-drop-increase", in: app))
        XCTAssertTrue(displayedText(element("settings-drop-value", in: app)).contains("0.06"))
        XCTAssertTrue(reset.isEnabled)
        activate(reset)
        XCTAssertFalse(reset.isEnabled)

        activate(templates)
        openDestination("house", in: app)
        XCTAssertTrue(element("project-template-4", in: app).waitForExistence(timeout: 5))
    }

    #endif

    @MainActor
    func testProjectTemplateSearchAndRecent() throws {
        #if os(iOS)
        try XCTSkipUnless(isPad)
        XCUIDevice.shared.orientation = .portrait
        #endif
        let app = launchHome(dark: true, projectLibrary: UUID().uuidString, seedWeeks: [2, 4])
        activate(element("project-template-4", in: app))
        let name = app.textFields["project-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "표준용액의 제조와 표준화")
        activate(element("project-save", in: app))
        let detail = element("experiment-detail", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let bench = element("experiment-bench", in: app)
        #if os(iOS)
        for _ in 0..<4 where !bench.isHittable { app.swipeUp() }
        #endif
        XCTAssertTrue(bench.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        openDestination("house", in: app)
        let search = app.textFields["project-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        activate(search)
        search.typeText("KHP")
        XCTAssertFalse(element("experiment-week-2", in: app).exists)
        XCTAssertTrue(element("experiment-week-4", in: app).exists)

        activate(app.buttons["검색 지우기"].firstMatch)
        let recent = element("project-scope", in: app).descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR title == %@", "최근에 열기", "최근에 열기")).firstMatch
        activate(recent)
        XCTAssertTrue(projectRow("표준용액의 제조와 표준화", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("experiment-week-4", in: app).exists)
        capture("project-home-recent-dark", app: app)
    }

    #if os(iOS)
    @MainActor
    func testMobileSettingsOpens() {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        let app = launchHome()
        openDestination("gearshape", in: app)
        XCTAssertTrue(element("destination-settings", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("settings-theme", in: app).exists)
        XCTAssertEqual(element("settings-drop-increase", in: app).exists, UIDevice.current.userInterfaceIdiom == .pad)
        capture("settings-mobile", app: app)
    }
    #endif

    @MainActor
    func testEquipmentAndReagentCabinets() {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        #endif
        let app = launchHome()
        openDestination("book", in: app)
        XCTAssertTrue(element("destination-reagents", in: app).waitForExistence(timeout: 5))
        #if os(iOS)
        XCTAssertTrue(app.navigationBars["시약장"].exists)
        #endif
        if phone {
            XCTAssertTrue(element("cabinet-list", in: app).waitForExistence(timeout: 5))
        } else {
            XCTAssertTrue(element("reagent-cabinet-chooser", in: app).waitForExistence(timeout: 5))
            let all = element("reagent-room-all", in: app)
            #if os(iOS)
            XCTAssertGreaterThan(all.frame.height, 160)
            capture("ipad-reagent-chooser", app: app, terminate: false)
            #endif
            activate(all)
            XCTAssertTrue(element("cabinet-shelf", in: app).waitForExistence(timeout: 5))
        }
        #if os(iOS)
        let missing = "zzznomatch"
        guard searchCabinet(missing, in: app) else { return }
        XCTAssertTrue(element("cabinet-empty", in: app).waitForExistence(timeout: 5))
        let erase = String(repeating: XCUIKeyboardKey.delete.rawValue, count: missing.count)
        guard searchCabinet(erase, in: app) else { return }
        #endif
        XCTAssertTrue(element("reagent-water", in: app).waitForExistence(timeout: 5))
        guard searchCabinet("KHP", in: app) else { return }
        let khp = element("reagent-khp", in: app)
        XCTAssertTrue(khp.waitForExistence(timeout: 5))
        let filter = element("reagent-confirmation-filter", in: app)
        let previousFilter = String(describing: filter.value)
        #if os(iOS)
        filter.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        #else
        activate(filter)
        #endif
        let enabledFilter = String(describing: filter.value)
        XCTAssertNotEqual(previousFilter, enabledFilter)
        activate(element("목록", in: app))
        XCTAssertTrue(element("cabinet-list", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(cabinetSearch(in: app).value as? String, "KHP")
        XCTAssertEqual(String(describing: filter.value), enabledFilter)
        XCTAssertTrue(khp.exists)
        activate(element("선반", in: app))
        XCTAssertTrue(element("cabinet-shelf", in: app).waitForExistence(timeout: 5))
        capture("reagent-shelf-search", app: app, terminate: false)
        if phone { capture("iphone-reagent-search", app: app, terminate: false) }
        let sideDetail = element("cabinet-side-detail", in: app)
        XCTAssertFalse(sideDetail.exists)
        let fullSearchWidth = cabinetSearch(in: app).frame.width
        activate(khp)
        let closeDetail = app.buttons["상세 닫기"].firstMatch
        let inline = !phone && closeDetail.waitForExistence(timeout: 2)
        if !phone && !inline {
            XCTAssertTrue(element("reagent-inspection", in: app).waitForExistence(timeout: 5))
            let details = element("reagent-inspection-detail", in: app)
            #if os(iOS)
            if !details.isHittable { element("reagent-inspection", in: app).swipeUp() }
            #endif
            activate(details)
        }
        if !inline { XCTAssertTrue(element("reagent-detail", in: app).waitForExistence(timeout: 5)) }
        let safety = element("reagent-safety-link", in: app)
        XCTAssertTrue(safety.waitForExistence(timeout: 5))
        if phone || inline {
            if inline {
                XCTAssertTrue(khp.isSelected)
                XCTAssertTrue(khp.isHittable)
                XCTAssertLessThan(cabinetSearch(in: app).frame.width, fullSearchWidth)
                capture("ipad-reagent-side-detail", app: app, terminate: false)
            }
            activate(safety)
            XCTAssertTrue(app.navigationBars["라벨 및 보관"].waitForExistence(timeout: 5))
            if phone { capture("iphone-reagent-safety", app: app, terminate: false) }
            back(in: app)
        } else {
            #if os(iOS)
            back(in: app)
            #endif
        }
        #if os(iOS)
        if inline {
            activate(closeDetail)
            XCTAssertFalse(closeDetail.exists)
            XCTAssertEqual(cabinetSearch(in: app).frame.width, fullSearchWidth, accuracy: 1)
            capture("ipad-reagent-full-width", app: app, terminate: false)
        } else {
            back(in: app)
        }
        XCTAssertTrue(element("destination-reagents", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(khp.exists)
        XCTAssertEqual(cabinetSearch(in: app).value as? String, "KHP")
        XCTAssertEqual(String(describing: filter.value), enabledFilter)
        #endif
        openDestination("shippingbox", in: app)
        XCTAssertTrue(element("destination-equipment", in: app).waitForExistence(timeout: 5))
        #if os(macOS)
        app.activate()
        #endif
        guard searchCabinet("25ml", in: app) else { return }
        let burette = element("equipment-Burette", in: app)
        XCTAssertTrue(burette.waitForExistence(timeout: 5))
        #if os(iOS)
        activate(element("목록", in: app))
        XCTAssertTrue(element("cabinet-list", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(burette.exists)
        XCTAssertEqual(cabinetSearch(in: app).value as? String, "25ml")
        activate(element("선반", in: app))
        XCTAssertTrue(element("cabinet-shelf", in: app).waitForExistence(timeout: 5))
        capture("equipment-cabinet", app: app, terminate: false)
        #endif
        #if os(macOS)
        app.activate()
        #endif
        activate(burette)
        if phone { activate(element("equipment-show-model", in: app)) }
        let preview = inline ? app.staticTexts["드래그해서 기구를 여러 방향에서 살펴보세요."]
            : element("equipment-preview-ready", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        if inline {
            XCTAssertTrue(burette.isSelected && burette.isHittable)
            activate(app.buttons["오른쪽으로 회전"].firstMatch)
            XCTAssertEqual(element("equipment-rotation", in: app).value as? String, "45도")
        }
        capture("equipment-burette-preview", app: app)
    }

    @MainActor
    func testFlaskPreviewInDarkMode() {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        #endif
        let app = launchHome(dark: true)
        openDestination("shippingbox", in: app)
        guard searchCabinet("250ml", in: app) else { return }
        let flask = element("equipment-Erlenmeyer250mL", in: app)
        XCTAssertTrue(flask.waitForExistence(timeout: 5))
        activate(flask)
        if phone { activate(element("equipment-show-model", in: app)) }
        XCTAssertTrue(element("equipment-preview-ready", in: app).waitForExistence(timeout: 10))
        capture("equipment-flask-dark", app: app)
    }

    @MainActor
    func testScheduleDateFromProject() {
        let app = launchHome(seedWeeks: [8])
        guard openExperiment(8, in: app) else { return }
        let schedule = element("detail-schedule-date", in: app)
        XCTAssertTrue(schedule.waitForExistence(timeout: 5))
        activate(schedule)
        let save = element("date-save", in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        activate(save)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "yyyy. MM. dd.(EEE)"
        let today = formatter.string(from: .now)
        let date = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR value == %@ OR title == %@", today, today, today
        )).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testCaptureHome() {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = launchHome(seedWeeks: [2, 4])
            verifyIPadTopBar(in: landscape)
            capture("ipad-landscape-light", app: landscape)
            capture("ipad-landscape-dark", app: launchHome(dark: true, seedWeeks: [2, 4]))
            XCUIDevice.shared.orientation = .portrait
            let portrait = launchHome(seedWeeks: [2, 4])
            verifyIPadTopBar(in: portrait)
            openDestination("flask", in: portrait)
            let project = element("experiment-week-4", in: portrait)
            for _ in 0..<4 where !project.isHittable { portrait.swipeUp() }
            activate(project)
            let data = element("experiment-data", in: portrait)
            for _ in 0..<4 where !data.isHittable { portrait.swipeUp() }
            activate(data)
            XCTAssertTrue(portrait.navigationBars.containing(NSPredicate(format: "identifier CONTAINS %@", "분석 세션")).firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(systemTab("chart.xyaxis.line", in: portrait).isSelected)
            openDestination("flask", in: portrait)
            XCTAssertTrue(portrait.navigationBars["표준용액의 제조와 표준화"].waitForExistence(timeout: 5))
            openDestination("house", in: portrait)
            capture("ipad-portrait", app: portrait)
        } else {
            let phone = launchHome(seedWeeks: [2, 4])
            if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
                let card = element("experiment-week-2", in: phone)
                for _ in 0..<6 where !card.isHittable { phone.swipeUp() }
                XCTAssertTrue(card.isHittable)
                XCTAssertTrue(card.label.contains("부피측정 기구의 검정"))
            }
            capture("iphone", app: phone)
        }
        #else
        let app = launchHome()
        let toolbarItems = [
            "workspace-nav-house", "workspace-nav-flask", "workspace-nav-chart.xyaxis.line",
            "workspace-document-experiment", "workspace-document-data",
            "workspace-nav-shippingbox", "workspace-nav-book", "workspace-nav-gearshape"
        ].map { element($0, in: app) }
        guard toolbarItems.allSatisfy(\.isHittable) else {
            return XCTFail("툴바 메뉴와 작업 탭이 모두 표시되어야 합니다.")
        }
        let title = element("workspace-toolbar-title", in: app)
        XCTAssertTrue(title.exists)
        XCTAssertEqual(toolbarItems[3].label, "실험 작업공간")
        XCTAssertEqual(toolbarItems[4].label, "데이터 · 분석 세션")
        let frames = toolbarItems.map(\.frame)
        XCTAssertLessThanOrEqual(title.frame.maxX, frames[0].minX)
        XCTAssertTrue(frames.allSatisfy { abs($0.midY - title.frame.midY) <= 4 })
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThanOrEqual(left.maxX, right.minX)
        }
        capture("mac-light", app: app)
        capture("mac-dark", app: launchHome(dark: true))
        #endif
    }

    #if os(iOS)
    @MainActor
    private func verifyIPadTopBar(in app: XCUIApplication) {
        let home = systemTab("house", in: app)
        let tabs = ["house", "flask", "chart.xyaxis.line", "shippingbox", "book", "gearshape"]
            .map { systemTab($0, in: app) }
        XCTAssertTrue(home.isSelected)
        XCTAssertFalse(element("sidebar-house", in: app).exists)
        for tab in tabs {
            XCTAssertTrue(tab.isHittable)
            XCTAssertEqual(tab.frame.midY, home.frame.midY, accuracy: 1)
        }
        for (left, right) in zip(tabs, tabs.dropFirst()) {
            XCTAssertLessThan(left.frame.midX, right.frame.midX)
        }
        XCTAssertLessThan(home.frame.maxY, app.frame.midY)
    }
    #endif

    @MainActor
    func testAnalysisSessionAndLivePreview() {
        #if os(iOS)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        #endif
        let app = launchHome(store: phone ? UUID() : nil, seedWeeks: [4])
        fillAnalysisSession(in: app)
        #if os(macOS)
        capture("analysis-mac-light", app: app)
        let dark = launchHome(dark: true, seedWeeks: [4])
        fillAnalysisSession(in: dark)
        capture("analysis-mac-dark", app: dark)
        #else
        if isPad { capture("analysis-ipad-landscape", app: app) }
        #endif
    }

    #if os(iOS)
    @MainActor
    func testIPadTrialFormPreservesDraftAcrossWidths() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .landscapeLeft }
        let app = launchHome(portraitWidth: "570", seedWeeks: [4])
        openDestination("chart.xyaxis.line", in: app)
        activate(element("analysis-week-4", in: app))
        activate(element("analysis-new-session", in: app))
        activate(app.buttons["만들기"].firstMatch)

        let gridField = app.textFields["input-main-khpMass-2"]
        XCTAssertTrue(gridField.waitForExistence(timeout: 5))
        activate(gridField)
        gridField.typeText("-")
        XCTAssertTrue(element("analysis-input-issue", in: app).exists)
        XCUIDevice.shared.orientation = .portrait
        let page = element("analysis-page", in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(gridField.value as? String, "-")
        XCTAssertFalse(app.textFields["input-main-khpMass-1"].exists)
        activate(gridField)
        gridField.typeText("0.50")
        activate(element("analysis-keyboard-done", in: app))
        capture("ipad-narrow-trial-form", app: app, terminate: false)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.textFields["input-main-khpMass-1"].waitForExistence(timeout: 5))
        XCTAssertEqual(gridField.value as? String, "-0.50")
        activate(gridField)
        gridField.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        let water = app.textFields["input-main-waterVolume-2"]
        water.typeText("50")
        XCTAssertEqual(water.value as? String, "50")
        water.typeKey(XCUIKeyboardKey.tab, modifierFlags: .shift)
        gridField.typeText("0")
        XCTAssertEqual(gridField.value as? String, "-0.500")
    }

    /// 공통 실험대로 옮긴 5주차 적정: 한 단계를 수행한 뒤 탭을 오가도 진행 상태가 유지되는지 확인합니다.
    @MainActor
    func testIPadTabSwitchKeepsBenchProgress() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchHome(seedWeeks: [5])
        openTitration(in: app, week: 5)
        guard element("lab-bench-title", in: app).waitForExistence(timeout: 10) else { return XCTFail("5주차 실험대를 열지 못했습니다") }
        let status = element("lab-bench-status-step", in: app)
        XCTAssertTrue(displayedText(status).contains("단계 1/"))
        performCurrentStep(in: app)
        XCTAssertTrue(displayedText(status).contains("단계 2/"))
        openDestination("house", in: app)
        openDestination("flask", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(displayedText(status).contains("단계 2/"))
    }
    #endif

    /// 정상 메뉴 경로, 시나리오 주입 없이 새 회차의 색과 모의·실측 분리를 확인합니다.
    @MainActor
    func testOrdinaryBenchFromExperimentMenu() throws {
        #if os(iOS)
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("실험대는 iPad·Mac용") }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        let app = launchHome(seedWeeks: [4])
        openTitration(in: app, week: 4)
        let rehearsal = element("bench-mode-rehearsal", in: app)
        guard rehearsal.waitForExistence(timeout: 10) else { return XCTFail("4주차 실험대를 열지 못했습니다") }
        XCTAssertTrue(rehearsal.isSelected)
        activate(element("bench-record", in: app))
        let color = element("bench-zoom-color", in: app)
        XCTAssertTrue(displayedText(color).contains("무색"))
        let entry = app.textFields["bench-zoom-entry"]
        activate(entry)
        entry.typeText("24.30\n")
        XCTAssertTrue(displayedText(color).contains("사라지는 분홍"))
        for _ in 0..<3 { activate(element("bench-drop", in: app)) }
        XCTAssertTrue(displayedText(color).contains("옅은 분홍"))
        capture("ordinary-rehearsal-endpoint", app: app, terminate: false)
        activate(element("bench-record", in: app))
        XCTAssertTrue(element("bench-record", in: app).label.contains("24.45"))
    }

    #if os(macOS)
    @MainActor
    func testMacRibbonDockAndDocumentTabsPreserveBench() {
        let app = launchHome(seedWeeks: [4])
        openTitration(in: app, week: 4)
        let ribbon = element("bench-ribbon-toggle", in: app)
        XCTAssertTrue(ribbon.waitForExistence(timeout: 8))
        XCTAssertFalse(element("sidebar-house", in: app).exists)

        let drop = element("bench-ribbon-drop", in: app)
        if !drop.exists { activate(ribbon) }
        activate(ribbon)
        XCTAssertFalse(drop.exists)
        activate(ribbon)
        XCTAssertTrue(drop.isHittable)

        activate(element("bench-ribbon-record", in: app))
        activate(drop)
        let reading = element("bench-status-reading", in: app)
        XCTAssertEqual(displayedText(reading), "눈금 0.05 mL")

        let dock = element("bench-dock-toggle", in: app)
        let mass = element("bench-cell-mass-1", in: app)
        XCTAssertFalse(mass.exists)
        activate(dock)
        XCTAssertTrue(mass.isHittable)
        activate(mass)
        activate(mass)
        let editor = app.textFields["bench-cell-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText("0.5004\n")
        XCTAssertTrue(mass.label.contains("0.5004"))
        XCTAssertEqual(displayedText(reading), "눈금 0.05 mL")
        capture("mac-ribbon-dock", app: app, terminate: false)

        let data = element("workspace-document-data", in: app)
        let experiment = element("workspace-document-experiment", in: app)
        activate(data)
        let week = element("analysis-week-4", in: app)
        XCTAssertTrue(week.waitForExistence(timeout: 5))
        activate(week)
        let newSession = element("analysis-new-session", in: app)
        XCTAssertTrue(newSession.waitForExistence(timeout: 5))

        activate(experiment)
        XCTAssertTrue(element("bench-mode-rehearsal", in: app).isSelected)
        XCTAssertEqual(displayedText(reading), "눈금 0.05 mL")
        XCTAssertTrue(mass.label.contains("0.5004"))
        activate(dock)
        XCTAssertFalse(mass.exists)

        activate(data)
        XCTAssertTrue(newSession.waitForExistence(timeout: 5))
        activate(experiment)
        XCTAssertFalse(mass.exists)
        XCTAssertEqual(displayedText(reading), "눈금 0.05 mL")
    }
    #endif

    @MainActor
    func testMeasurementBenchFromExperimentMenu() {
        #if os(iOS)
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        XCUIDevice.shared.orientation = phone ? .portrait : .landscapeLeft
        #else
        let phone = false
        #endif
        let app = launchHome(seedWeeks: [4])
        guard openExperiment(4, in: app) else { return }
        let record = element("experiment-bench", in: app)
        #if os(iOS)
        for _ in 0..<4 where !record.isHittable { app.swipeUp() }
        #endif
        guard record.waitForExistence(timeout: 5) else { return XCTFail("측정 기록 시작을 찾을 수 없습니다") }
        activate(record)
        #if os(iOS)
        let destination = element(phone ? "field-row-mass" : "bench-mode-record", in: app)
        let shot = phone ? "phone-measurement-menu" : "bench-measurement-menu"
        #else
        let destination = element("bench-mode-record", in: app)
        let shot = "bench-measurement-menu"
        #endif
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        if !phone { XCTAssertTrue(destination.isSelected) }
        capture(shot, app: app)
    }

    /// 5주차 지시약 비교: 시료 준비·지시약·초기 눈금 단계를 수행하고 미리보기 적가 단계에서 종말점을 기록합니다.
    @MainActor
    func testTitrationRehearsal() throws {
        #if os(iOS)
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("공통 실험대 리허설은 iPad·Mac용") }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        let app = launchHome(seedWeeks: [5])
        openTitration(in: app, week: 5)
        let title = element("lab-bench-title", in: app)
        guard title.waitForExistence(timeout: 10) else { return XCTFail("5주차 지시약 비교를 열지 못했습니다") }
        XCTAssertTrue(displayedText(title).contains("산-염기 적정"))
        // 뷰렛 채우기, 시료 분취, 지시약, 초기 눈금.
        for _ in 0..<4 { performCurrentStep(in: app) }
        XCTAssertTrue(element("lab-bench-vessels", in: app).waitForExistence(timeout: 5))
        selectTargetIfNeeded(in: app)
        XCTAssertTrue(element("lab-bench-quantity", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("lab-bench-quantity-coarse", in: app).exists)
        performCurrentStep(in: app)
        XCTAssertTrue(element("lab-bench-step-p-final", in: app).waitForExistence(timeout: 5))
        capture("week5-rehearsal-operation", app: app)
    }

    /// 2·3·6·7주차가 공통 실험대에서 열리고 첫 단계를 수행하면 진행 상태가 바뀌는지 캡처한다.
    @MainActor
    func testWeeklySimulatorsOpen() {
        #if os(iOS)
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        for week in [2, 3, 6, 7] {
            let app = launchHome(seedWeeks: [week])
            openTitration(in: app, week: week)
            guard element("lab-bench-title", in: app).waitForExistence(timeout: 8) else {
                return XCTFail("\(week)주차 실험대가 열리지 않았습니다")
            }
            XCTAssertTrue(!displayedText(element("lab-bench-title", in: app)).isEmpty && !displayedText(element("lab-bench-title", in: app)).contains("주차"))
            performCurrentStep(in: app)
            XCTAssertTrue(displayedText(element("lab-bench-status-step", in: app)).contains("단계 2/"))
            capture("week\(week)-simulator-operation", app: app)
        }
    }

    /// 현재 단계에 조작 대상이 있으면 절차 창의 "대상 선택"으로 조작 창을 엽니다(조작은 조작 창의 컨트롤에서 합니다).
    @MainActor
    private func selectTargetIfNeeded(in app: XCUIApplication) {
        let select = element("lab-bench-target-select", in: app)
        if select.waitForExistence(timeout: 2) { activate(select) }
    }

    /// 현재 단계의 "수행"(또는 "판정 기록") 버튼을 눌러 직접 수행합니다.
    @MainActor
    private func performCurrentStep(in app: XCUIApplication) {
        selectTargetIfNeeded(in: app)
        let perform = element("lab-bench-step-perform", in: app)
        guard perform.waitForExistence(timeout: 5) else { return XCTFail("수행 버튼을 찾을 수 없습니다") }
        activate(perform)
    }

    @MainActor
    private func openExperiment(_ number: Int, in app: XCUIApplication) -> Bool {
        openDestination("flask", in: app)
        let week = element("experiment-week-\(number)", in: app)
        #if os(iOS)
        for _ in 0..<4 where !week.isHittable { app.swipeUp() }
        #endif
        guard week.waitForExistence(timeout: 5) else {
            XCTFail("\(number)주차 실험을 찾을 수 없습니다")
            return false
        }
        activate(week)
        return true
    }

    @MainActor
    private func openTitration(in app: XCUIApplication, week number: Int) {
        guard openExperiment(number, in: app) else { return }
        let rehearse = element("experiment-rehearse", in: app)
        #if os(macOS)
        let list = app.scrollViews.containing(.button, identifier: "experiment-rehearse").firstMatch
        if list.exists { list.scroll(byDeltaX: 0, deltaY: -500) }
        #else
        for _ in 0..<4 where !rehearse.isHittable { app.swipeUp() }
        #endif
        guard rehearse.waitForExistence(timeout: 5), rehearse.isHittable else {
            return XCTFail("리허설 시작 버튼을 누를 수 없습니다")
        }
        activate(rehearse)
    }

    @MainActor
    private func projectRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR title == %@", title, title)).firstMatch
    }

    @MainActor
    private func displayedText(_ element: XCUIElement) -> String {
        element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    @MainActor
    private func fillAnalysisSession(in app: XCUIApplication) {
        openDestination("chart.xyaxis.line", in: app)
        let week = element("analysis-week-4", in: app)
        guard week.waitForExistence(timeout: 5) else { return XCTFail("4주차 데이터 화면을 열 수 없습니다") }
        activate(week)
        let new = element("analysis-new-session", in: app)
        guard new.waitForExistence(timeout: 5) else { return XCTFail("새 세션 버튼을 찾을 수 없습니다") }
        activate(new)
        let create = app.buttons["만들기"].firstMatch
        guard create.waitForExistence(timeout: 5) else { return XCTFail("새 세션 대화상자가 열리지 않았습니다") }
        activate(create)
        guard element("analysis-editor", in: app).waitForExistence(timeout: 5) else {
            return XCTFail("세션 편집기가 열리지 않았습니다")
        }
        if phone {
            let volumes = ["24.5", "22", "23"]
            XCTAssertFalse(element("analysis-trials-prep", in: app).exists)
            for trial in 1...3 {
                selectTrial(trial, group: "main", in: app)
                enter(trial == 1 ? "0.50" : "0.5", key: "khpMass", trial: trial, in: app)
                if trial == 1 {
                    capture("iphone-analysis-keyboard", app: app, terminate: false)
                    activate(element("analysis-next", in: app))
                    app.textFields["input-main-waterVolume-1"].typeText("50")
                    activate(element("analysis-previous", in: app))
                    XCTAssertEqual(app.textFields["input-main-khpMass-1"].value as? String, "0.50")
                    activate(element("analysis-next", in: app))
                } else {
                    activate(element("analysis-next", in: app))
                    app.textFields["input-main-waterVolume-\(trial)"].typeText("50")
                }
                activate(element("analysis-next", in: app))
                app.textFields["input-main-naohVolume-\(trial)"].typeText(volumes[trial - 1])
                activate(element("analysis-keyboard-done", in: app))
            }
            showAnalysisPage("결과", in: app)
            XCTAssertTrue(app.staticTexts["평균 0.106 M"].firstMatch.waitForExistence(timeout: 5))
            capture("iphone-analysis-result", app: app, terminate: false)
            let preview = app.segmentedControls["analysis-preview"]
            for _ in 0..<5 where !preview.isHittable { app.swipeUp(velocity: .slow) }
            let copyTable = app.buttons["Word용 표 복사"].firstMatch
            for _ in 0..<4 where !copyTable.isHittable { app.swipeUp(velocity: .slow) }
            activate(copyTable)
            XCTAssertTrue(app.buttons["복사됨"].firstMatch.exists)
            for _ in 0..<4 where !preview.isHittable { app.swipeDown(velocity: .slow) }
            activate(preview.buttons["그래프"])
            let graphSave = app.buttons["그래프 PNG 저장"].firstMatch
            for _ in 0..<4 where !graphSave.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(graphSave.isHittable)
            capture("iphone-analysis-graph", app: app, terminate: false)
            for _ in 0..<4 where !preview.isHittable { app.swipeDown(velocity: .slow) }
            activate(preview.buttons["계산 과정"])
            let copyCalculation = app.buttons["계산 과정 복사"].firstMatch
            for _ in 0..<4 where !copyCalculation.isHittable { app.swipeUp(velocity: .slow) }
            activate(copyCalculation)
            showAnalysisPage("입력", in: app)
            XCTAssertEqual(app.textFields["input-main-naohVolume-3"].value as? String, "23")
            back(in: app)
            app.terminate()
            app.launch()
            openDestination("chart.xyaxis.line", in: app)
            let week = element("analysis-week-4", in: app)
            if week.isHittable { activate(week) }
            let session = element("analysis-session", in: app)
            XCTAssertTrue(session.waitForExistence(timeout: 5))
            activate(session)
            XCTAssertEqual(app.textFields["input-main-khpMass-1"].value as? String, "0.50")
            showAnalysisPage("결과", in: app)
            XCTAssertTrue(app.staticTexts["평균 0.106 M"].firstMatch.waitForExistence(timeout: 5))
            return
        }
        for trial in 1...3 { enter("0.5", key: "khpMass", trial: trial, in: app) }
        for trial in 1...3 { enter("50", key: "waterVolume", trial: trial, in: app) }
        for (index, value) in ["24.5", "22", "23"].enumerated() {
            enter(value, key: "naohVolume", trial: index + 1, in: app)
        }
        #if os(macOS)
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        #else
        app.textFields["input-main-naohVolume-3"].typeText("\n")
        #endif
        XCTAssertTrue(app.staticTexts["평균 0.106 M"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    private func enter(_ raw: String, key: String, trial: Int, group: String = "main", in app: XCUIApplication) {
        let input = app.textFields["input-\(group)-\(key)-\(trial)"].firstMatch
        #if os(iOS)
        if phone {
            for _ in 0..<6 where !input.isHittable {
                if input.exists, input.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) }
                else { app.swipeUp(velocity: .slow) }
            }
        }
        #endif
        guard input.waitForExistence(timeout: 5) else { return XCTFail("측정값 입력칸 \(key) \(trial)회를 찾을 수 없습니다") }
        activate(input)
        input.typeText(raw)
    }

    #if os(iOS)
    @MainActor
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    #endif

    @MainActor
    private var phone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    @MainActor
    private func back(in app: XCUIApplication) {
        #if os(macOS)
        app.typeKey("[", modifierFlags: .command)
        #else
        let back = app.navigationBars.buttons.matching(identifier: "BackButton").firstMatch
        activate(back.exists ? back : app.navigationBars.buttons.firstMatch)
        #endif
    }

    @MainActor
    private func selectTrial(_ trial: Int, group: String, in app: XCUIApplication) {
        #if os(iOS)
        let picker = app.segmentedControls["analysis-trials-\(group)"]
        for _ in 0..<5 where !picker.isHittable {
            if picker.exists, picker.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) }
            else { app.swipeUp(velocity: .slow) }
        }
        let option = picker.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
                                                          "\(trial)회", "\(trial)회 ·")).firstMatch
        activate(option)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: option)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 3), .completed)
        #endif
    }

    @MainActor
    private func showAnalysisPage(_ title: String, in app: XCUIApplication) {
        #if os(iOS)
        let picker = app.segmentedControls["analysis-page"]
        for _ in 0..<5 where !picker.isHittable { app.swipeDown() }
        activate(picker.buttons[title])
        #endif
    }

    #if os(iOS)
    @MainActor
    func testPhoneHomeDetailAndMemo() throws {
        try XCTSkipUnless(phone)
        let octoberFirst = ISO8601DateFormatter().date(from: "2026-10-01T12:00:00+09:00")
        let app = launchHome(date: octoberFirst, seedWeeks: [4])
        capture("iphone-home", app: app, terminate: false)
        activate(element("home-next-experiment", in: app))
        XCTAssertTrue(app.navigationBars["표준용액의 제조와 표준화"].waitForExistence(timeout: 5))
        capture("iphone-experiment-detail", app: app, terminate: false)
        let record = element("experiment-data", in: app)
        for _ in 0..<3 where !record.isHittable { app.swipeUp(velocity: .slow) }
        activate(record)
        XCTAssertTrue(app.navigationBars["표준용액의 제조와 표준화 · 분석 세션"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["데이터"].isSelected)
        openDestination("house", in: app)
        guard app.navigationBars["표준용액의 제조와 표준화"].waitForExistence(timeout: 5) else {
            return XCTFail("홈 탭에서 4주차 상세가 복원되지 않았습니다")
        }
        let writeMemo = app.buttons["메모 쓰기"].firstMatch
        for _ in 0..<4 where !writeMemo.isHittable { app.swipeUp(velocity: .slow) }
        activate(writeMemo)
        let memo = app.textViews["experiment-memo-field"].firstMatch
        activate(memo)
        memo.typeText("Lab notes")
        activate(element("memo-save", in: app))
        XCTAssertTrue(app.staticTexts["Lab notes"].waitForExistence(timeout: 5))
        activate(app.buttons["메모 편집"].firstMatch)
        activate(memo)
        memo.typeText(" draft")
        activate(element("experiment-edit-cancel", in: app))
        activate(app.buttons["메모 편집"].firstMatch)
        XCTAssertEqual(memo.value as? String, "Lab notes")
        activate(element("experiment-edit-cancel", in: app))
        if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
            openDestination("gearshape", in: app)
            XCTAssertTrue(app.buttons["시스템"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["라이트"].exists)
            XCTAssertTrue(app.buttons["다크"].exists)
            capture("iphone-large-settings", app: app, terminate: false)
        }
    }

    @MainActor
    func testPhoneMeasurementGroupsAndTypes() throws {
        try XCTSkipUnless(phone)
        let app = launchHome(store: UUID(), seedWeeks: [2, 3, 7])
        openDestination("chart.xyaxis.line", in: app)

        func openWeek(_ week: Int) {
            let row = element("analysis-week-\(week)", in: app)
            for _ in 0..<3 where !row.isHittable { app.swipeUp(velocity: .slow) }
            activate(row)
        }

        func create() {
            activate(element("analysis-new-session", in: app))
            activate(app.buttons["만들기"].firstMatch)
        }

        func expect(_ value: String, in field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
            for _ in 0..<6 where !field.isHittable {
                if field.exists, field.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) }
                else { app.swipeUp(velocity: .slow) }
            }
            XCTAssertEqual(field.value as? String, value, file: file, line: line)
        }

        openWeek(2)
        create()
        XCTAssertFalse(element("analysis-trials-setup", in: app).exists)
        XCTAssertEqual(app.segmentedControls["analysis-trials-pipette"].buttons.count, 5)
        selectTrial(5, group: "pipette", in: app)
        enter("10.1", key: "mass", trial: 5, group: "pipette", in: app)
        activate(element("analysis-keyboard-done", in: app))
        XCTAssertEqual(app.segmentedControls["analysis-trials-burette"].buttons.count, 5)
        XCTAssertEqual(app.segmentedControls["analysis-trials-flask"].buttons.count, 3)
        selectTrial(3, group: "flask", in: app)
        enter("50.0", key: "mass", trial: 3, group: "flask", in: app)
        activate(element("analysis-keyboard-done", in: app))
        back(in: app)
        activate(element("analysis-session", in: app))
        selectTrial(5, group: "pipette", in: app)
        expect("10.1", in: app.textFields["input-pipette-mass-5"])
        selectTrial(3, group: "flask", in: app)
        expect("50.0", in: app.textFields["input-flask-mass-3"])
        back(in: app)
        back(in: app)

        openWeek(3)
        create()
        enter("0.5", key: "calciumConcInput", trial: 1, in: app)
        activate(element("analysis-next", in: app))
        let source = app.textFields["source-main-calciumConcInput-1"]
        source.typeText("Lab handout")
        activate(element("analysis-keyboard-done", in: app))
        let observation = element("input-main-filtrate-1", in: app)
        for _ in 0..<6 where !observation.isHittable { app.swipeUp(velocity: .slow) }
        activate(observation)
        observation.typeText("Clear")
        activate(element("analysis-keyboard-done", in: app))
        back(in: app)
        activate(element("analysis-session", in: app))
        expect("Lab handout", in: source)
        expect("Clear", in: observation)
        back(in: app)
        back(in: app)

        openWeek(7)
        create()
        let choice = element("input-sample-include-1", in: app)
        for _ in 0..<8 where !choice.isHittable { app.swipeUp(velocity: .slow) }
        activate(choice)
        activate(app.buttons["제외"].firstMatch)
        back(in: app)
        back(in: app)
        app.terminate()
        app.launch()
        openDestination("chart.xyaxis.line", in: app)
        openWeek(7)
        activate(element("analysis-session", in: app))
        for _ in 0..<8 where !choice.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(choice.label.contains("제외") || String(describing: choice.value).contains("제외"))
    }

    @MainActor
    func testPhoneMeasurementDraftAndSaveFailure() throws {
        try XCTSkipUnless(phone)
        let store = UUID()
        let app = launchHome(store: store, seedWeeks: [4])
        openDestination("chart.xyaxis.line", in: app)
        activate(element("analysis-week-4", in: app))
        activate(element("analysis-new-session", in: app))
        activate(app.buttons["만들기"].firstMatch)
        enter("0.50", key: "khpMass", trial: 1, in: app)
        activate(element("analysis-keyboard-done", in: app))
        let mass = app.textFields["input-main-khpMass-1"]
        activate(mass)
        mass.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + ".")
        XCTAssertTrue(element("analysis-input-issue", in: app).exists)
        activate(element("analysis-keyboard-done", in: app))
        showAnalysisPage("결과", in: app)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "미완성 또는 잘못된 입력")).firstMatch.exists)
        showAnalysisPage("입력", in: app)
        XCTAssertEqual(mass.value as? String, ".")
        activate(mass)
        mass.typeText("50")
        activate(element("analysis-keyboard-done", in: app))
        XCTAssertEqual(mass.value as? String, ".50")
        activate(mass)
        let symbols = element("analysis-number-symbols", in: app)
        activate(symbols)
        activate(app.buttons["음수 부호"].firstMatch)
        XCTAssertEqual(mass.value as? String, "−.50")
        activate(symbols)
        activate(app.buttons["양수 부호"].firstMatch)
        XCTAssertEqual(mass.value as? String, "+.50")
        activate(symbols)
        activate(app.buttons["부호 지우기"].firstMatch)
        XCTAssertEqual(mass.value as? String, ".50")
        activate(element("analysis-keyboard-done", in: app))
        back(in: app)
        app.terminate()
        app.launchEnvironment["LAB_UI_TEST_FAIL_MEASUREMENT_SAVE"] = "1"
        app.launch()
        openDestination("chart.xyaxis.line", in: app)
        if element("analysis-week-4", in: app).isHittable { activate(element("analysis-week-4", in: app)) }
        activate(element("analysis-session", in: app))
        activate(mass)
        mass.typeText("1")
        XCTAssertTrue(app.staticTexts["저장 실패 · 확정값: .50"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["재시도"].exists)
    }
    #endif

    /// 기록이 없는 새 저장소에서는 「이전 기록」 없이 빈 상태가 보이고, 시드한 주차만 catalog 행으로 나타납니다.
    @MainActor
    func testEmptyStartAndSeededPreviousRecords() throws {
        #if os(iOS)
        try XCTSkipUnless(isPad)
        XCUIDevice.shared.orientation = .portrait
        #endif
        let empty = launchHome(projectLibrary: UUID().uuidString)
        XCTAssertTrue(empty.staticTexts["아직 프로젝트가 없습니다"].waitForExistence(timeout: 5))
        XCTAssertEqual(empty.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'experiment-week-'")).count, 0)
        XCTAssertTrue(element("project-new-empty", in: empty).exists)
        #if os(macOS)
        XCTAssertTrue(element("project-open-file-empty", in: empty).exists)
        #endif
        empty.terminate()

        let seeded = launchHome(projectLibrary: UUID().uuidString, seedWeeks: [4])
        XCTAssertTrue(seeded.staticTexts["이전 기록"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("experiment-week-4", in: seeded).waitForExistence(timeout: 5))
        XCTAssertFalse(element("experiment-week-2", in: seeded).exists)
    }

    @MainActor
    private func launchHome(dark: Bool? = false, store: UUID? = nil, date: Date? = nil,
                            portraitWidth: String? = nil, projectLibrary: String? = nil,
                            useSystemAppearance: Bool = false, seedWeeks: [Int] = []) -> XCUIApplication {
        let app = XCUIApplication()
        #if os(macOS)
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        #endif
        if !useSystemAppearance {
            app.launchEnvironment["LAB_UI_TEST_APPEARANCE"] = dark.map { $0 ? "dark" : "light" } ?? "system"
        }
        app.launchEnvironment["LAB_UI_TEST_STORE"] = store?.uuidString
        app.launchEnvironment["LAB_UI_TEST_DATE"] = date.map { String($0.timeIntervalSince1970) }
        app.launchEnvironment["LAB_UI_TEST_PORTRAIT_WIDTH"] = portraitWidth
        app.launchEnvironment["LAB_UI_TEST_PROJECT_LIBRARY"] = projectLibrary
        if !seedWeeks.isEmpty { app.launchEnvironment["LAB_UI_TEST_SEED_WEEKS"] = seedWeeks.map(String.init).joined(separator: ",") }
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 3) {
            app.typeKey("n", modifierFlags: [.command, .shift])
        }
        #endif
        if !element("destination-home", in: app).waitForExistence(timeout: 2) {
            openDestination("house", in: app)
        }
        XCTAssertTrue(element("destination-home", in: app).waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func openDestination(_ icon: String, in app: XCUIApplication) {
        #if os(iOS)
        let tab = systemTab(icon, in: app)
        guard tab.waitForExistence(timeout: 5) else { return XCTFail("\(icon) 탭을 찾을 수 없습니다") }
        if !tab.isSelected {
            tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: tab)
            guard XCTWaiter.wait(for: [selected], timeout: 5) == .completed else {
                return XCTFail("\(icon) 탭을 선택하지 못했습니다")
            }
        }
        if phone && (icon == "shippingbox" || icon == "book") {
            let row = element(icon == "book" ? "cabinet-reagents" : "cabinet-equipment", in: app)
            if !row.isHittable { back(in: app) }
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            activate(row)
        }
        #else
        let target = element("workspace-nav-\(icon)", in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        activate(target)
        #endif
    }

    #if os(iOS)
    @MainActor
    private func systemTab(_ icon: String, in app: XCUIApplication) -> XCUIElement {
        let title: String = switch icon {
        case "house": "홈"
        case "flask": "실험"
        case "chart.xyaxis.line": "데이터"
        case "shippingbox": phone ? "보관함" : "기구장"
        case "book": phone ? "보관함" : "시약장"
        default: "설정"
        }
        if phone { return app.tabBars.buttons[title] }
        return app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@", title, title)).firstMatch
    }
    #endif

    @MainActor
    private func cabinetSearch(in app: XCUIApplication) -> XCUIElement {
        #if os(iOS)
        app.textFields["cabinet-search-field"]
        #else
        app.searchFields.firstMatch
        #endif
    }

    @MainActor
    private func searchCabinet(_ query: String, in app: XCUIApplication) -> Bool {
        let field = cabinetSearch(in: app)
        #if os(iOS)
        let shelf = element("cabinet-shelf", in: app)
        if !field.isHittable, shelf.exists { shelf.swipeDown() }
        #endif
        guard field.waitForExistence(timeout: 5) else {
            XCTFail("장 검색창을 찾을 수 없습니다")
            return false
        }
        activate(field)
        field.typeText(query)
        #if os(iOS)
        if app.keyboards.firstMatch.exists { field.typeText("\n") }
        #endif
        return true
    }

    @MainActor
    private func activate(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    @MainActor
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func capture(_ name: String, app: XCUIApplication, terminate: Bool = true) {
        #if os(iOS)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #else
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        #endif
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if terminate { app.terminate() }
    }
}
