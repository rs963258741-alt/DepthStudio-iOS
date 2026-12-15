import XCTest

/// 1.8.2 export job in the real app (simulator, generated sample video): the stage texts
/// under 輸出影片, the background line (whatever the system answers on this simulator),
/// Photos permission asked only in front, the result with its times, cancel, and leaving
/// the app during an export ending in a clear state (never stuck). Lines start with "[job]".
final class ExportJobUITests: XCTestCase {
    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DS_MATERIAL"] = ProcessInfo.processInfo.environment["DS_MATERIAL"] ?? "1"
        app.launchArguments += ["-uitest-reset", "-uitest-sample-video"]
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
        XCTAssertTrue(any("previewStage", in: app).waitForExistence(timeout: 10), "preview stage")
        XCTAssertTrue(app.buttons["aspect.landscape169"].waitForExistence(timeout: 30), "sample video loaded")
    }

    private func any(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication, top: CGFloat = 140, bottom: CGFloat = 160) {
        let window = app.windows.firstMatch.frame
        let topY = window.minY + top, bottomY = window.maxY - bottom
        for _ in 0..<14 {
            let midY = element.frame.midY
            if midY >= topY && midY <= bottomY { return }
            let needed = midY - (topY + bottomY) / 2
            let distance = min(abs(needed), 260)
            let fromY = needed > 0 ? bottomY : topY
            let toY = needed > 0 ? fromY - distance : fromY + distance
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: 8, dy: fromY))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 8, dy: toY)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Answers the system's Photos permission alert if it appears (any language: the allow
    /// button is the last one).
    @discardableResult
    private func allowPhotosIfAsked(timeout: TimeInterval) -> Bool {
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: timeout) else { return false }
        print("[job] system alert: \(alert.label) buttons \(alert.buttons.allElementsBoundByIndex.map(\.label))")
        for title in ["Allow", "OK", "允許", "好"] where alert.buttons[title].exists {
            alert.buttons[title].tap()
            return true
        }
        let count = alert.buttons.count
        if count > 0 { alert.buttons.element(boundBy: count - 1).tap() }
        return count > 0
    }

    /// Waits until the export has ended (no 取消輸出) and returns the texts shown.
    private func waitForEnd(_ app: XCUIApplication, timeout: TimeInterval = 120) -> (stage: String, result: String) {
        let cancel = app.buttons["export.cancel"]
        let deadline = Date().addingTimeInterval(timeout)
        var askedForPhotos = false
        while Date() < deadline {
            if !askedForPhotos, springboard.alerts.firstMatch.exists { askedForPhotos = allowPhotosIfAsked(timeout: 1) }
            let result = any("export.result", in: app)
            let stage = any("export.progressText", in: app)
            if !cancel.exists, stage.exists, !["正在儲存至照片…", "正在檢查 MP4…"].contains(stage.label),
               !stage.label.hasPrefix("正在準備"), !stage.label.hasPrefix("影片已在背景完成") {
                return (stage.label, result.exists ? result.label : "")
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("the export did not end within \(Int(timeout)) s")
        let result = any("export.result", in: app)
        return (any("export.progressText", in: app).label, result.exists ? result.label : "")
    }

    /// 「加速輸出（實驗）」 (1.8.2): shown in both modes, off by default.
    private func fastToggle(in app: XCUIApplication) -> XCUIElement {
        let toggle = app.switches["export.fast"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "加速輸出（實驗） is shown")
        bringIntoView(toggle, in: app)
        return toggle
    }

    private func startExport(in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons["export.start"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        bringIntoView(button, in: app)
        XCTAssertTrue(button.isEnabled, "輸出影片 is enabled with the sample video")
        button.tap()
        return button
    }

    // MARK: Tests

    /// 深度潛水: stages, the background line, Photos, the result with the times, and the
    /// button back on afterwards.
    func testDiveExportShowsStagesAndFinishes() {
        let app = launch()
        enter("深度潛水", in: app)
        let fast = fastToggle(in: app)
        print("[job] dive fast toggle value: \(String(describing: fast.value))")
        XCTAssertEqual(fast.value as? String, "0", "加速輸出（實驗） is off by default")
        let button = startExport(in: app)
        let stage = any("export.progressText", in: app)
        XCTAssertTrue(stage.waitForExistence(timeout: 5))
        print("[job] dive first stage text: \(stage.label)")
        let background = any("export.background", in: app)
        if background.waitForExistence(timeout: 8) {
            print("[job] dive background line: \(background.label)")
            XCTAssertTrue(background.label == "輸出中，可切換 App。" || background.label.hasPrefix("本次輸出請留在 App 內。"),
                          background.label)
            screenshot("export-running-dive", app)
        } else {
            print("[job] dive background line: (export ended before the line was read)")
        }
        let end = waitForEnd(app)
        print("[job] dive end: \(end.stage) | \(end.result)")
        XCTAssertEqual(end.stage, "影片已完成，可分享或另存。")
        XCTAssertTrue(end.result.contains("MP4 已完成") || end.result.contains("已儲存至照片"), end.result)
        XCTAssertTrue(end.result.contains("耗時：MP4 完成"), "the times are shown: \(end.result)")
        XCTAssertTrue(app.buttons["分享／另存輸出影片"].exists || app.links["分享／另存輸出影片"].exists
                      || any("分享／另存輸出影片", in: app).exists, "share stays available")
        XCTAssertTrue(button.isEnabled, "a new export can start")
        screenshot("export-done-dive", app)
    }

    /// 泳池平潛: cancel stops the export and nothing restarts; the next export works.
    func testPoolExportCancelsAndExportsAgain() {
        let app = launch()
        enter("泳池平潛", in: app)
        let button = startExport(in: app)
        let cancel = app.buttons["export.cancel"]
        if cancel.waitForExistence(timeout: 3) {
            cancel.tap()
            let end = waitForEnd(app, timeout: 60)
            print("[job] pool cancel end: \(end.stage) | \(end.result)")
            if end.stage != "影片已完成，可分享或另存。" {
                XCTAssertEqual(end.stage, "已取消輸出，沒有產生影片。可以重新輸出。")
            } else {
                print("[job] pool export finished before the cancel reached it")
            }
            // Not started again by itself.
            Thread.sleep(forTimeInterval: 3)
            XCTAssertFalse(cancel.exists, "no export restarts after a cancel")
        } else {
            print("[job] pool export ended before 取消輸出 could be pressed")
        }
        XCTAssertTrue(button.isEnabled)
        // The second export with 「加速輸出（實驗）」 on (every speed switch in the app).
        let fast = fastToggle(in: app)
        XCTAssertEqual(fast.value as? String, "0", "off by default")
        fast.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        if fast.value as? String != "1" { fast.switches.firstMatch.tap() }
        print("[job] pool fast toggle after tap: \(String(describing: fast.value))")
        XCTAssertEqual(fast.value as? String, "1", "加速輸出（實驗） turned on")
        bringIntoView(button, in: app)
        button.tap()
        let end = waitForEnd(app)
        print("[job] pool second export (fast) end: \(end.stage) | \(end.result)")
        XCTAssertEqual(end.stage, "影片已完成，可分享或另存。")
        screenshot("export-done-pool", app)
    }

    /// Leaving the app right after 輸出影片 and coming back: the export ends as done (it
    /// continued) or as interrupted with the reason — never stuck, never two exports.
    func testLeavingTheAppDuringAnExportEndsClearly() {
        let app = launch()
        enter("深度潛水", in: app)
        _ = startExport(in: app)
        let background = any("export.background", in: app)
        _ = background.waitForExistence(timeout: 4)
        let line = background.exists ? background.label : "(not shown)"
        print("[job] leaving: background line before leaving: \(line)")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 10)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        let end = waitForEnd(app)
        print("[job] leaving: end after coming back: \(end.stage) | \(end.result)")
        let done = end.stage == "影片已完成，可分享或另存。"
        let interrupted = end.stage == "輸出中斷，請重新輸出。"
            && (end.result.contains("App 離開畫面超過系統允許的時間") || end.result.contains("系統已停止背景輸出")
                || end.result.contains("iOS 在 App 離開畫面時停止了影片編碼"))
        XCTAssertTrue(done || interrupted, "a clear end: \(end.stage) | \(end.result)")
        XCTAssertTrue(app.buttons["export.start"].isEnabled, "a new export can start")
        screenshot("export-after-leaving", app)
    }
}
