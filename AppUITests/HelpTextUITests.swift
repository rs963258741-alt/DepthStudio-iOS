import XCTest

/// 1.6: the helper texts (descriptions under section titles and fields) are hidden by
/// default in both modes; the 「?」 next to the mode switch shows and hides them in place.
/// Hidden at every launch, follows the mode, leaves no blank space and does not change
/// settings, the preview or warnings.
final class HelpTextUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        // Test material of this round (DS_MATERIAL, from TEST_RUNNER_DS_MATERIAL): the sample video.
        app.launchEnvironment["DS_MATERIAL"] = ProcessInfo.processInfo.environment["DS_MATERIAL"] ?? "1"
        app.launchArguments += (reset ? ["-uitest-reset"] : []) + ["-uitest-sample-video"]
        app.launch()
        let splash = app.descendants(matching: .any)["launchAnimation"]
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: splash)
        wait(for: [gone], timeout: 15)
        return app
    }

    private func enter(_ mode: String, in app: XCUIApplication) {
        let card = app.buttons["進入\(mode)模式"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "mode card \(mode)")
        card.tap()
        XCTAssertTrue(app.descendants(matching: .any)["previewStage"].waitForExistence(timeout: 10), "preview stage")
        XCTAssertTrue(app.buttons["aspect.landscape169"].waitForExistence(timeout: 30), "sample video loaded")
    }

    private func text(_ label: String, in app: XCUIApplication) -> XCUIElement { app.staticTexts[label] }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func toggleHelp(_ app: XCUIApplication, expect value: String) {
        let toggle = app.buttons["help.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "「?」 next to the mode switch")
        toggle.tap()
        let matched = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: toggle)
        wait(for: [matched], timeout: 5)
    }

    // Descriptions of each mode (01 subtitle and one field note further down).
    private let depthHelp = ["支援 iPhone 照片影片、MP4／MOV、ATMOS UDDF 及 Garmin FIT。",
                             "選擇同步模式，一邊看影片一邊擷取時間點。"]
    private let poolHelp = ["不需要潛水錶數據；距離與速率由影片時間節點計算。",
                            "最後一趟不一定游完整個泳池（例如 137.5 m），轉身節點會依泳池長度自動產生。"]

    func testHelpIsHiddenByDefaultAndTheButtonShowsItInBothModes() {
        let app = launch()
        enter("深度潛水", in: app)
        let toggle = app.buttons["help.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0", "hidden at launch")
        XCTAssertLessThan(abs(toggle.frame.midY - app.buttons["目前為深度潛水模式，點一下切換模式"].frame.midY), 4,
                          "next to the mode switch")
        for help in depthHelp { XCTAssertFalse(text(help, in: app).exists, help) }
        XCTAssertFalse(app.staticTexts["sync.audience"].exists)
        // Titles, labels and controls stay.
        XCTAssertTrue(text("01 / 匯入素材", in: app).exists)
        XCTAssertTrue(text("02 / 潛水紀錄摘要與時間同步", in: app).exists)
        XCTAssertTrue(app.buttons["export.start"].exists)

        // No blank space where the description was: the import cards follow the title.
        let title = text("01 / 匯入素材", in: app)
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "匯入潛水紀錄")).firstMatch
        XCTAssertTrue(card.exists)
        let hiddenGap = card.frame.minY - title.frame.maxY
        screenshot("help-hidden-depth", app)

        toggleHelp(app, expect: "1")
        for help in depthHelp { XCTAssertTrue(text(help, in: app).waitForExistence(timeout: 5), help) }
        XCTAssertTrue(app.staticTexts["sync.audience"].exists)
        let shownGap = card.frame.minY - title.frame.maxY
        print("[ui-test] gap title→cards hidden \(hiddenGap) shown \(shownGap)")
        XCTAssertLessThan(hiddenGap, 16, "no leftover space")
        XCTAssertGreaterThan(shownGap, hiddenGap + 8, "the description is shown in place")
        screenshot("help-shown-depth", app)

        toggleHelp(app, expect: "0")
        for help in depthHelp {
            let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: text(help, in: app))
            wait(for: [gone], timeout: 5)
        }

        // The other mode has its own descriptions and button.
        app.terminate()
        let pool = launch()
        enter("泳池平潛", in: pool)
        XCTAssertEqual(pool.buttons["help.toggle"].value as? String, "0")
        for help in poolHelp { XCTAssertFalse(text(help, in: pool).exists, help) }
        toggleHelp(pool, expect: "1")
        for help in poolHelp { XCTAssertTrue(text(help, in: pool).waitForExistence(timeout: 5), help) }
        for help in depthHelp { XCTAssertFalse(text(help, in: pool).exists, "no depth texts in pool: \(help)") }
        screenshot("help-shown-pool", pool)
        toggleHelp(pool, expect: "0")
        for help in poolHelp { XCTAssertFalse(text(help, in: pool).exists, help) }
    }

    func testSwitchingModesShowsThatModesHelpAndKeepsThePreview() {
        let app = launch()
        enter("深度潛水", in: app)
        toggleHelp(app, expect: "1")
        XCTAssertTrue(text(depthHelp[0], in: app).exists)
        // Help does not change the preview: the stage, its video and the HUD stay.
        XCTAssertTrue(app.descendants(matching: .any)["previewStage"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["hud.depthValue"].exists ||
                      app.descendants(matching: .any)["hud.depthGauge"].exists)

        app.buttons["目前為深度潛水模式，點一下切換模式"].tap()
        app.buttons["回到模式選擇"].tap()
        enter("泳池平潛", in: app)
        // The help stays on for the session and now shows the pool descriptions.
        XCTAssertEqual(app.buttons["help.toggle"].value as? String, "1")
        for help in poolHelp { XCTAssertTrue(text(help, in: app).waitForExistence(timeout: 5), help) }
        for help in depthHelp { XCTAssertFalse(text(help, in: app).exists, help) }
        toggleHelp(app, expect: "0")
        XCTAssertFalse(text(poolHelp[0], in: app).exists)
        XCTAssertTrue(app.buttons["aspect.landscape169"].exists, "video still loaded")

        // Every launch starts hidden (not saved), even without resetting the settings.
        app.terminate()
        let again = launch(reset: false)
        enter("深度潛水", in: again)
        XCTAssertEqual(again.buttons["help.toggle"].value as? String, "0")
        XCTAssertFalse(text(depthHelp[0], in: again).exists)
    }
}
