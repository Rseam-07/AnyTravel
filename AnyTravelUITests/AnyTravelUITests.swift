import XCTest

@MainActor
final class AnyTravelUITests: XCTestCase {
    func testLiveHotelAndRailPricesReachTheirVisibleCards() throws {
        #if !ANYTRAVEL_LIVE_TESTS
        guard ProcessInfo.processInfo.environment["ANYTRAVEL_RUN_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Live pricing UI test is opt-in")
        }
        #endif

        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-ready", "--ui-test-live-pricing"]
        app.launch()

        let accommodationTab = app.buttons["住宿"]
        XCTAssertTrue(accommodationTab.waitForExistence(timeout: 8))
        accommodationTab.tap()

        let pricedHotel = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@", "道旅 RollingGo", "实时价", "¥")
        ).firstMatch
        XCTAssertTrue(pricedHotel.waitForExistence(timeout: 55))
        XCTAssertTrue(pricedHotel.isHittable)

        let hotelScreenshot = XCTAttachment(screenshot: app.screenshot())
        hotelScreenshot.name = "实时酒店价格已在首屏卡片可见"
        hotelScreenshot.lifetime = .keepAlways
        add(hotelScreenshot)

        let transportTab = app.buttons["交通"]
        XCTAssertTrue(transportTab.waitForExistence(timeout: 5))
        transportTab.tap()

        let pricedTrain = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@", "铁路12306", "实时价", "¥")
        ).firstMatch
        XCTAssertTrue(pricedTrain.waitForExistence(timeout: 45))
        XCTAssertTrue(pricedTrain.isHittable)
        XCTAssertTrue(pricedTrain.isSelected)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "实时酒店与铁路价格已进入卡片"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testLiveFlightFareReachesTheVisibleTransportCard() throws {
        #if !ANYTRAVEL_LIVE_TESTS
        guard ProcessInfo.processInfo.environment["ANYTRAVEL_RUN_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Live pricing UI test is opt-in")
        }
        #endif

        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-ready", "--ui-test-live-flight", "--ui-test-live-pricing"]
        app.launch()

        let transportTab = app.buttons["交通"]
        XCTAssertTrue(transportTab.waitForExistence(timeout: 8))
        transportTab.tap()

        let pricedFlight = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@", "飞猪旅行", "实时价", "¥")
        ).firstMatch
        XCTAssertTrue(pricedFlight.waitForExistence(timeout: 55))
        XCTAssertTrue(pricedFlight.isHittable)
        XCTAssertTrue(pricedFlight.isSelected)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "实时航班价格已进入交通卡片"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testWelcomeScreenHasAUsableStartingPoint() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding"]
        app.launch()

        XCTAssertTrue(app.textViews["travel-request-input"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["苏州"].isHittable)
        XCTAssertTrue(app.buttons["让地图读懂这段话"].exists)
    }

    func testFirstLaunchExplainsTheFlowAndReachesInitialSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["--force-onboarding"]
        app.launch()

        let openingTitle = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "让每一次选择")
        ).firstMatch
        XCTAssertTrue(openingTitle.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            let continueButton = app.buttons["继续"]
            XCTAssertTrue(continueButton.isHittable)
            continueButton.tap()
        }

        XCTAssertTrue(app.staticTexts["出发前，先留下几句偏好"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["携程, 登录"].exists || app.staticTexts["携程"].exists)
        let startButton = app.buttons["开始规划"]
        XCTAssertTrue(startButton.isHittable)
        startButton.tap()
        XCTAssertTrue(app.textViews["travel-request-input"].waitForExistence(timeout: 3))
    }

    func testCanSaveTripAndSeeItInLibrary() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-ready"]
        app.launch()

        let saveButton = app.buttons["保存"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        XCTAssertTrue(saveButton.isHittable)
        saveButton.tap()

        XCTAssertTrue(app.staticTexts["这段旅程已收进本机旅册。"].waitForExistence(timeout: 3))

        let libraryButton = app.buttons["已保存行程"]
        XCTAssertTrue(libraryButton.isHittable)
        libraryButton.tap()

        XCTAssertTrue(app.navigationBars["我的旅册"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["苏州市 · 3天"].waitForExistence(timeout: 3))
    }

    func testBusyTripCanBecomeRelaxedWithoutReplacingItsStops() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready", "--ui-test-busy"]
        app.launch()

        XCTAssertTrue(app.staticTexts["这段行程有点赶"].waitForExistence(timeout: 5))
        let relaxButton = app.buttons["relax-plan-action"]
        XCTAssertTrue(relaxButton.isHittable)
        relaxButton.tap()

        XCTAssertTrue(app.staticTexts["relaxed-plan-success"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["第 4 天"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["苏州博物馆"].exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "忙碌行程一键铺松"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testAssistantSettingsExposeManagedAndSecureCustomModes() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready", "--ui-test-settings"]
        app.launch()

        XCTAssertTrue(app.navigationBars["旅途偏好与价格渠道"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["旅途里的智能向导"].exists)

        let providerPicker = app.segmentedControls["assistant-provider-picker"]
        XCTAssertTrue(providerPicker.waitForExistence(timeout: 2))
        let managedMode = providerPicker.buttons["AnyTravel 智能服务"]
        XCTAssertTrue(managedMode.waitForExistence(timeout: 2))
        XCTAssertTrue(managedMode.isSelected)
        XCTAssertFalse(app.textFields["assistant-custom-base-url"].exists)
        let customMode = providerPicker.buttons["自定义服务"]
        XCTAssertTrue(customMode.waitForExistence(timeout: 2))
        customMode.tap()

        XCTAssertTrue(app.textFields["assistant-custom-base-url"].waitForExistence(timeout: 2))
        let customModel = app.textFields["assistant-custom-model"]
        for _ in 0..<2 where !customModel.exists { app.swipeUp() }
        XCTAssertTrue(customModel.waitForExistence(timeout: 3))
        let customAPIKey = app.secureTextFields["assistant-custom-api-key"]
        for _ in 0..<2 where !customAPIKey.exists { app.swipeUp() }
        XCTAssertTrue(customAPIKey.waitForExistence(timeout: 3))

        let tongcheng = app.staticTexts["同程旅行"]
        for _ in 0..<4 where !tongcheng.exists { app.swipeUp() }
        XCTAssertTrue(tongcheng.waitForExistence(timeout: 3))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "智能向导与平台登录设置"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testCompletePlanTabsExposeStayTransportAndExpenseDetails() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-ready"]
        app.launch()

        let rationale = app.descendants(matching: .any)["planning-rationale"]
        XCTAssertTrue(rationale.waitForExistence(timeout: 5))
        XCTAssertTrue(rationale.label.contains("这一天为何这样展开"))

        let accommodationTab = app.buttons["住宿"]
        XCTAssertTrue(accommodationTab.waitForExistence(timeout: 5))
        let exportMenu = app.buttons["plan-export-menu"]
        XCTAssertTrue(exportMenu.exists)
        XCTAssertTrue(exportMenu.isHittable)
        exportMenu.tap()
        XCTAssertTrue(app.buttons["分享完整 PDF"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["导出日历文件"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.08)).tap()
        accommodationTab.tap()
        XCTAssertTrue(app.staticTexts["住宿比价 · 1/1家"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["¥468/晚"].exists)
        XCTAssertTrue(app.staticTexts["演示价"].exists)

        app.buttons["交通"].tap()
        XCTAssertTrue(app.staticTexts["高铁抵达苏州"].waitForExistence(timeout: 3))
        let transferReason = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "苏州站到住宿约4.6公里")
        ).firstMatch
        XCTAssertTrue(transferReason.exists)
        let arrivalTaxi = app.buttons["local-transfer-outbound-taxi"]
        XCTAssertTrue(arrivalTaxi.waitForExistence(timeout: 3))
        XCTAssertTrue(arrivalTaxi.isHittable)
        arrivalTaxi.tap()
        XCTAssertTrue(arrivalTaxi.isSelected)

        let returnSegment = app.segmentedControls["transport-direction-picker"].buttons["返程"]
        XCTAssertTrue(returnSegment.waitForExistence(timeout: 3))
        XCTAssertTrue(returnSegment.isHittable)
        returnSegment.tap()
        XCTAssertTrue(app.staticTexts["G7028 · 苏州→上海"].waitForExistence(timeout: 3))
        let returnTransferReason = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "住宿到苏州站约4.6公里")
        ).firstMatch
        XCTAssertTrue(returnTransferReason.exists)
        let returnMetro = app.buttons["local-transfer-return-publicTransit"]
        XCTAssertTrue(returnMetro.waitForExistence(timeout: 3))
        XCTAssertTrue(returnMetro.isSelected)
        XCTAssertTrue(app.staticTexts["验收样例"].exists)
        let returnScreenshot = XCTAttachment(screenshot: app.screenshot())
        returnScreenshot.name = "门到门接驳选择"
        returnScreenshot.lifetime = .keepAlways
        add(returnScreenshot)

        app.buttons["费用"].tap()
        XCTAssertTrue(app.staticTexts["完整费用 · 2人"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["去程大交通"].exists)
        XCTAssertTrue(app.staticTexts["返程大交通"].exists)
        XCTAssertTrue(app.staticTexts["抵达接驳"].exists)
        XCTAssertTrue(app.staticTexts["返程接驳"].exists)
        XCTAssertTrue(app.staticTexts["机动金"].exists)
    }

    func testAccommodationFilterControlsImmediatelyChangeVisibleResults() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-ready"]
        app.launch()

        XCTAssertTrue(app.buttons["住宿"].waitForExistence(timeout: 5))
        app.buttons["住宿"].tap()
        XCTAssertTrue(app.staticTexts["住宿比价 · 1/1家"].waitForExistence(timeout: 3))

        let liveOnly = app.buttons["有实时价"]
        XCTAssertTrue(liveOnly.waitForExistence(timeout: 3))
        XCTAssertTrue(liveOnly.isHittable)
        liveOnly.tap()

        XCTAssertTrue(app.staticTexts["住宿比价 · 0/1家"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["这些条件下还没有合适住处"].exists)
        liveOnly.tap()
        XCTAssertTrue(app.staticTexts["住宿比价 · 1/1家"].waitForExistence(timeout: 3))
    }

    func testBudgetWorkbookOpensSystemShareSheet() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-ready"]
        app.launch()
        let menu = app.buttons["plan-export-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        let workbook = app.buttons["导出 Excel 行程和预算表"]
        XCTAssertTrue(workbook.waitForExistence(timeout: 3))
        workbook.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 12))
    }

    func testCompletePlanExportsPDFToSystemShareSheet() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-ready"]
        app.launch()

        let exportMenu = app.buttons["plan-export-menu"]
        XCTAssertTrue(exportMenu.waitForExistence(timeout: 5))
        XCTAssertTrue(exportMenu.isHittable)
        exportMenu.tap()

        let exportPDF = app.buttons["分享完整 PDF"]
        XCTAssertTrue(exportPDF.waitForExistence(timeout: 2))
        exportPDF.tap()

        let shareSheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 12))
        XCTAssertTrue(app.cells["保存到“文件”"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "完整方案 PDF 系统分享"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testGeneratedTripCanBeEditedWithoutStartingOver() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()

        let adjustButton = app.buttons["调整"]
        XCTAssertTrue(adjustButton.waitForExistence(timeout: 5))
        adjustButton.tap()

        let editRouteButton = app.buttons["增删与调整路线"]
        XCTAssertTrue(editRouteButton.waitForExistence(timeout: 2))
        editRouteButton.tap()

        XCTAssertTrue(app.navigationBars["编排行程"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["拙政园"].exists)
        XCTAssertTrue(app.staticTexts["苏州博物馆"].exists)

        app.buttons["调整拙政园"].tap()
        let removeButton = app.buttons["移出行程"]
        XCTAssertTrue(removeButton.waitForExistence(timeout: 2))
        removeButton.tap()

        XCTAssertFalse(app.staticTexts["拙政园"].exists)
        XCTAssertTrue(app.staticTexts["苏州博物馆"].exists)

        let undoButton = app.buttons["撤销"]
        XCTAssertTrue(undoButton.isHittable)
        undoButton.tap()
        XCTAssertTrue(app.staticTexts["拙政园"].waitForExistence(timeout: 3))

        let redoButton = app.buttons["重做"]
        XCTAssertTrue(redoButton.isHittable)
        redoButton.tap()
        let gardenRemoved = NSPredicate(format: "exists == false")
        expectation(for: gardenRemoved, evaluatedWith: app.staticTexts["拙政园"])
        waitForExpectations(timeout: 3)

        undoButton.tap()
        XCTAssertTrue(app.staticTexts["拙政园"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["完成"].isHittable)
    }

    func testGeneratedTripCanCopyAStopToAnotherDay() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()

        XCTAssertTrue(app.buttons["调整"].waitForExistence(timeout: 5))
        app.buttons["调整"].tap()
        XCTAssertTrue(app.buttons["增删与调整路线"].waitForExistence(timeout: 2))
        app.buttons["增删与调整路线"].tap()

        XCTAssertTrue(app.navigationBars["编排行程"].waitForExistence(timeout: 3))
        app.buttons["调整拙政园"].tap()
        XCTAssertTrue(app.buttons["复制到另一天"].waitForExistence(timeout: 2))
        app.buttons["复制到另一天"].tap()

        let copyToDayTwo = app.buttons["copy-stop-to-day-1"]
        XCTAssertTrue(copyToDayTwo.waitForExistence(timeout: 2))
        copyToDayTwo.tap()

        let dayTwo = app.buttons["itinerary-day-1"]
        XCTAssertTrue(dayTwo.waitForExistence(timeout: 2))
        dayTwo.tap()
        XCTAssertTrue(app.staticTexts["平江路"].exists)
        XCTAssertTrue(app.staticTexts["拙政园"].waitForExistence(timeout: 3))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "跨天复制后的行程编辑器"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testGeneratedTripCanChangeConditionsAndKeepItsPlan() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()

        XCTAssertTrue(app.buttons["调整"].waitForExistence(timeout: 5))
        app.buttons["调整"].tap()
        let conditionsButton = app.buttons["修改日期与出发条件"]
        XCTAssertTrue(conditionsButton.waitForExistence(timeout: 2))
        conditionsButton.tap()

        XCTAssertTrue(app.navigationBars["调整旅行条件"].waitForExistence(timeout: 3))
        let skipAccommodation = app.switches["trip-conditions-skip-accommodation"]
        for _ in 0..<2 where !skipAccommodation.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(skipAccommodation.waitForExistence(timeout: 3))
        XCTAssertTrue(skipAccommodation.isHittable)
        // SwiftUI exposes the entire Form row as the switch element. Tap the
        // visible control on the trailing edge instead of the row's midpoint.
        skipAccommodation.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let switchedOn = NSPredicate(format: "value == %@", "1")
        expectation(for: switchedOn, evaluatedWith: skipAccommodation)
        waitForExpectations(timeout: 2)
        XCTAssertTrue(app.staticTexts["应用前先看会改变什么"].waitForExistence(timeout: 2))
        let applyChanges = app.buttons["trip-conditions-apply"]
        XCTAssertTrue(applyChanges.waitForExistence(timeout: 2))
        XCTAssertTrue(applyChanges.isEnabled)
        applyChanges.tap()

        let accommodationTab = app.buttons["住宿"]
        XCTAssertTrue(accommodationTab.waitForExistence(timeout: 3))
        accommodationTab.tap()
        XCTAssertTrue(app.staticTexts["已跳过住宿"].waitForExistence(timeout: 3))

        app.buttons["行程"].tap()
        XCTAssertTrue(app.staticTexts["苏州博物馆"].exists)

        app.buttons["调整"].tap()
        let editRouteButton = app.buttons["增删与调整路线"]
        XCTAssertTrue(editRouteButton.waitForExistence(timeout: 2))
        editRouteButton.tap()
        XCTAssertTrue(app.navigationBars["编排行程"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["苏州博物馆"].exists)
        XCTAssertTrue(app.staticTexts["拙政园"].exists)
        app.buttons["完成"].tap()

        let undoReconfiguration = app.buttons["undo-reconfiguration"]
        XCTAssertTrue(undoReconfiguration.waitForExistence(timeout: 3))
        undoReconfiguration.tap()
        app.buttons["住宿"].tap()
        XCTAssertTrue(app.staticTexts["住宿比价 · 1/1家"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["已跳过住宿"].exists)
    }

    func testArrivalDateCanMoveBackwardAndForward() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()

        XCTAssertTrue(app.buttons["调整"].waitForExistence(timeout: 5))
        app.buttons["调整"].tap()
        XCTAssertTrue(app.buttons["修改日期与出发条件"].waitForExistence(timeout: 2))
        app.buttons["修改日期与出发条件"].tap()
        XCTAssertTrue(app.navigationBars["调整旅行条件"].waitForExistence(timeout: 3))

        let earlier = app.buttons["抵达日提前一天"]
        for _ in 0..<2 where !earlier.exists { app.swipeUp() }
        XCTAssertTrue(earlier.waitForExistence(timeout: 3))

        let arrivalValue = app.descendants(matching: .any)["trip-conditions-arrival-date-value"]
        XCTAssertTrue(arrivalValue.waitForExistence(timeout: 3))
        let originalValue = arrivalValue.label
        XCTAssertTrue(earlier.isHittable)
        earlier.tap()
        XCTAssertNotEqual(arrivalValue.label, originalValue)

        let later = app.buttons["抵达日推后一天"]
        XCTAssertTrue(later.isHittable)
        later.tap()
        XCTAssertEqual(arrivalValue.label, originalValue)
    }

    func testPreferenceCountersKeepTheirValuesBetweenTheMinusAndPlusButtons() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-preferences"]
        app.launch()

        let travelerValue = app.descendants(matching: .any)["preferences-travelers-value"]
        XCTAssertTrue(travelerValue.waitForExistence(timeout: 5))
        XCTAssertEqual(travelerValue.label, "2 人")

        let fewerTravelers = app.buttons["减少人数"]
        let moreTravelers = app.buttons["增加人数"]
        XCTAssertTrue(fewerTravelers.isHittable)
        XCTAssertTrue(moreTravelers.isHittable)
        XCTAssertLessThan(fewerTravelers.frame.maxX, travelerValue.frame.minX)
        XCTAssertLessThan(travelerValue.frame.maxX, moreTravelers.frame.minX)
        XCTAssertLessThan(abs(fewerTravelers.frame.midY - travelerValue.frame.midY), 8)
        XCTAssertLessThan(abs(moreTravelers.frame.midY - travelerValue.frame.midY), 8)

        moreTravelers.tap()
        XCTAssertEqual(travelerValue.label, "3 人")
        fewerTravelers.tap()
        XCTAssertEqual(travelerValue.label, "2 人")

        let earlier = app.buttons["出发日提前一天"]
        let later = app.buttons["出发日推后一天"]
        let startDate = app.descendants(matching: .any)["preferences-start-date"]
        XCTAssertTrue(startDate.waitForExistence(timeout: 2))
        XCTAssertTrue(earlier.isHittable)
        XCTAssertTrue(later.isHittable)
        XCTAssertLessThan(earlier.frame.maxX, startDate.frame.minX)
        XCTAssertLessThan(startDate.frame.maxX, later.frame.minX)
    }

    func testMapPanelCollapsesToTheComposerAndExpandsWithoutCoveringGlobalActions() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()

        var handle = app.descendants(matching: .any)["planner-panel-drag-handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 0.08,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94))
            )

        XCTAssertTrue(app.textFields["route-adjustment-input"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["住宿"].exists)
        handle = app.descendants(matching: .any)["planner-panel-drag-handle"]
        XCTAssertEqual(handle.value as? String, "仅显示输入框")
        XCTAssertGreaterThan(handle.frame.minY, app.frame.height - 190, "Compact content must not retain a tall blank panel")
        let compactScreenshot = XCTAttachment(screenshot: app.screenshot())
        compactScreenshot.name = "地图面板-仅输入框"
        compactScreenshot.lifetime = .keepAlways
        add(compactScreenshot)

        let compactAdjustment = app.textFields["route-adjustment-input"]
        XCTAssertTrue(compactAdjustment.isHittable)
        compactAdjustment.tap()
        compactAdjustment.typeText("5600元")
        XCTAssertEqual(handle.value as? String, "仅显示输入框", "The keyboard must not change the selected panel height")
        let applyAdjustment = app.buttons["应用路线修改"]
        XCTAssertTrue(applyAdjustment.isHittable)
        applyAdjustment.tap()

        XCTAssertTrue(app.buttons["住宿"].waitForExistence(timeout: 4))
        handle = app.descendants(matching: .any)["planner-panel-drag-handle"]
        XCTAssertEqual(handle.value as? String, "显示主要内容")
        XCTAssertTrue(app.staticTexts["已经照这句话调整，地图会沿新的条件重新展开。"].waitForExistence(timeout: 3))
        let autoFitScreenshot = XCTAttachment(screenshot: app.screenshot())
        autoFitScreenshot.name = "地图面板-操作后自动适配"
        autoFitScreenshot.lifetime = .keepAlways
        add(autoFitScreenshot)

        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 0.08,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            )

        XCTAssertTrue(app.buttons["住宿"].waitForExistence(timeout: 3))
        handle = app.descendants(matching: .any)["planner-panel-drag-handle"]
        XCTAssertEqual(handle.value as? String, "几乎全屏显示")
        XCTAssertTrue(app.buttons["global-settings"].isHittable)
        XCTAssertTrue(app.buttons["global-library"].isHittable)
        XCTAssertFalse(app.buttons["global-location"].exists)
        XCTAssertFalse(app.buttons["global-map-style"].exists)
        XCTAssertFalse(app.buttons["global-north"].exists)
        let expandedScreenshot = XCTAttachment(screenshot: app.screenshot())
        expandedScreenshot.name = "地图面板-几乎全屏"
        expandedScreenshot.lifetime = .keepAlways
        add(expandedScreenshot)
    }

    func testGlobalMapControlsPerformTheirActionsFromAReadyPlan() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()

        let styleButton = app.buttons["global-map-style"]
        XCTAssertTrue(styleButton.waitForExistence(timeout: 5))
        let originalStyle = styleButton.value as? String
        styleButton.tap()
        XCTAssertNotEqual(styleButton.value as? String, originalStyle)

        let northButton = app.buttons["global-north"]
        XCTAssertTrue(northButton.isHittable)
        northButton.tap()

        let settingsButton = app.buttons["global-settings"]
        XCTAssertTrue(settingsButton.isHittable)
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["旅途偏好与价格渠道"].waitForExistence(timeout: 3))
        app.buttons["完成"].tap()

        let libraryButton = app.buttons["global-library"]
        XCTAssertTrue(libraryButton.waitForExistence(timeout: 3))
        libraryButton.tap()
        XCTAssertTrue(app.navigationBars["我的旅册"].waitForExistence(timeout: 3))
        app.buttons["完成"].tap()

        let resetButton = app.buttons["global-reset"]
        XCTAssertTrue(resetButton.waitForExistence(timeout: 3))
        resetButton.tap()
        XCTAssertTrue(app.textViews["travel-request-input"].waitForExistence(timeout: 3))
    }

    func testSettingsButtonOpensDirectlyFromAReadyPlan() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()

        let settingsButton = app.buttons["global-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        XCTAssertTrue(settingsButton.isHittable)
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["旅途偏好与价格渠道"].waitForExistence(timeout: 3))
    }

    func testReadinessChecklistListsActionableItems() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()
        let summary = app.buttons["trip-readiness-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("出发检查"))
        summary.tap()
        XCTAssertTrue(app.navigationBars["出发检查"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["按实际日期、已选与已确认的状态计算"].exists)
        XCTAssertTrue(app.staticTexts["出发日期"].exists)
        XCTAssertTrue(app.staticTexts["住处"].exists)
        XCTAssertTrue(app.staticTexts["门票与预约"].exists)
        XCTAssertTrue(app.buttons["暂不需要"].firstMatch.waitForExistence(timeout: 2))
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.buttons["trip-readiness-summary"].waitForExistence(timeout: 3))
    }

    func testDeletedSavedTripCanBeRestoredFromRecentlyDeleted() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready", "--ui-test-fresh-library"]
        app.launch()
        let save = app.buttons["保存"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.staticTexts["这段旅程已收进本机旅册。"].waitForExistence(timeout: 3))
        let library = app.buttons["已保存行程"]
        library.tap()
        XCTAssertTrue(app.navigationBars["我的旅册"].waitForExistence(timeout: 3))
        let trip = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "苏州市 · 3天")).firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 3))
        trip.swipeLeft()
        let delete = app.buttons["删除"]
        XCTAssertTrue(delete.waitForExistence(timeout: 2))
        delete.tap()
        let confirm = app.buttons["移到最近删除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["最近删除（保留 30 天）"].waitForExistence(timeout: 3))
        let restore = app.buttons["恢复"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 2))
        restore.tap()
        XCTAssertFalse(app.staticTexts["最近删除（保留 30 天）"].waitForExistence(timeout: 1))
        XCTAssertTrue(trip.waitForExistence(timeout: 3))
    }

    func testDataPrivacyPageIsReachableFromSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready", "--ui-test-settings"]
        app.launch()
        XCTAssertTrue(app.navigationBars["旅途偏好与价格渠道"].waitForExistence(timeout: 5))
        let link = app.buttons["data-privacy-link"]
        for _ in 0..<4 where !link.exists {
            app.swipeUp()
        }
        XCTAssertTrue(link.waitForExistence(timeout: 3))
        link.tap()
        XCTAssertTrue(app.navigationBars["数据与隐私"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["保存在这台设备"].exists)
        XCTAssertTrue(app.staticTexts["会离开设备的内容"].exists)
        app.swipeUp()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "不提供 iOS 云同步")).firstMatch
                .waitForExistence(timeout: 3)
        )
    }

    func testShareContentExplanationSheetOpensFromExportMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["--skip-onboarding", "--ui-test-ready"]
        app.launch()
        let menu = app.buttons["plan-export-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let explanation = app.buttons["分享内容说明…"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 3))
        explanation.tap()
        XCTAssertTrue(app.navigationBars["分享内容说明"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["不会写入"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "费用与预算明细")).firstMatch.exists)
        app.buttons["完成"].firstMatch.tap()
    }

}
