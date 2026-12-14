import XCTest

/// 1.8 in the real app (generated 4 s video, launch argument -uitest-sample-video): the manual
/// depth nodes (reminder, cancel, values, errors, switching back keeps the watch log), the
/// floating preview (three sizes, moving it, its own timeline, the HUD locked) and the depth
/// gauge's mirror and Early Turn fields.
final class Version18UITests: XCTestCase {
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
        XCTAssertTrue(stage(app).waitForExistence(timeout: 10), "preview stage")
        XCTAssertTrue(app.buttons["aspect.landscape169"].waitForExistence(timeout: 30), "sample video loaded")
    }

    private func stage(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["previewStage"] }
    private func field(_ id: String, in app: XCUIApplication) -> XCUIElement { stage(app).descendants(matching: .any)["hud.\(id)"] }
    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }
    private func any(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// `bottom` 420 keeps the element above an open keyboard.
    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication, top: CGFloat = 470, bottom: CGFloat = 120) {
        let window = app.windows.firstMatch.frame
        let topY = window.minY + top, bottomY = window.maxY - bottom
        for _ in 0..<12 {
            let midY = element.frame.midY
            if midY >= topY && midY <= bottomY { return }
            let needed = midY - (topY + bottomY) / 2
            let distance = min(abs(needed), bottomY - topY)
            let fromY = needed > 0 ? bottomY : topY
            let toY = needed > 0 ? bottomY - distance : topY + distance
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: 8, dy: fromY))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 8, dy: toY)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    private func waitForValue(of element: XCUIElement, _ predicate: String, _ argument: String, timeout: TimeInterval = 5) {
        let matched = expectation(for: NSPredicate(format: predicate, argument), evaluatedWith: element)
        wait(for: [matched], timeout: timeout)
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Types a time into a manual node through its menu (「輸入時間…」).
    private func typeTime(_ text: String, node: String, in app: XCUIApplication) {
        let menu = app.buttons["manual.menu.\(node)"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "menu \(node)")
        bringIntoView(menu, in: app)
        menu.tap()
        let item = app.buttons["輸入時間…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let alert = app.alerts["輸入影片時間"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "time entry for \(node)")
        let entry = alert.textFields.firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        entry.typeText(text)
        alert.buttons["確定"].tap()
        XCTAssertFalse(alert.waitForExistence(timeout: 2))
    }

    // MARK: 03

    func testManualNodesAskFirstWorkOutTheDiveAndKeepTheWatchLog() {
        let app = launch()
        enter("深度潛水", in: app)
        let watch = app.buttons["source.watch"], manual = app.buttons["source.manual"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        bringIntoView(manual, in: app, top: 140)
        XCTAssertEqual(value(watch), "1", "the watch log is the default")

        // Every entry asks first; 取消 keeps the watch log.
        manual.tap()
        let alert = app.alerts["手動節點（無需手錶）"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "reminder before entering")
        XCTAssertTrue(alert.staticTexts.element(matching: NSPredicate(format: "label CONTAINS %@", "僅依你輸入的最大深度和三個時間節點推算")).exists)
        alert.buttons["取消"].tap()
        XCTAssertEqual(value(watch), "1", "取消 keeps the watch log")
        XCTAssertFalse(app.textFields["manual.depth"].exists)

        manual.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["繼續"].tap()
        let depth = app.textFields["manual.depth"]
        XCTAssertTrue(depth.waitForExistence(timeout: 5), "manual node editor")
        XCTAssertTrue(any("manual.estimated", in: app).exists, "marked 推算")
        XCTAssertTrue(any("manual.problems", in: app).exists, "missing values are listed")
        XCTAssertFalse(field("depthValue", in: app).exists, "nothing is shown before the values are complete")

        // 3 m, 0.5 s → 2.0 s → 3.5 s of the 4 s video: 2.0, 2.0 and 2.0 m/s.
        typeTime("0.5", node: "start", in: app)
        typeTime("2", node: "bottom", in: app)
        typeTime("3.5", node: "surface", in: app)
        bringIntoView(depth, in: app, bottom: 420)
        depth.tap()
        depth.typeText("3")
        let descent = any("speed.descent", in: app)
        bringIntoView(descent, in: app, bottom: 420)
        print("[check] ui manual speeds: \(value(descent)) / \(value(any("speed.ascent", in: app))) / \(value(any("speed.overall", in: app)))")
        XCTAssertEqual(value(descent), "2.0 m/s")
        XCTAssertEqual(value(any("speed.ascent", in: app)), "2.0 m/s")
        XCTAssertEqual(value(any("speed.overall", in: app)), "2.0 m/s")
        XCTAssertFalse(any("manual.problems", in: app).exists, "no errors")

        // The HUD follows: at 2.0 s the depth shows 3.0 M; no water temperature.
        let time = app.buttons["manual.time.bottom"]
        bringIntoView(time, in: app, bottom: 420)
        time.tap()
        let depthField = field("depthValue", in: app)
        XCTAssertTrue(depthField.waitForExistence(timeout: 5))
        waitForValue(of: depthField, "value BEGINSWITH %@", "3.0")
        XCTAssertFalse(field("tempValue", in: app).exists, "the manual nodes have no temperature")
        screenshot("manual-nodes", app)

        // A time past the video is refused for that field (and nothing is applied).
        typeTime("10", node: "surface", in: app)
        let problems = any("manual.problems", in: app)
        XCTAssertTrue(problems.waitForExistence(timeout: 5))
        XCTAssertTrue(problems.label.contains("回到水面"), problems.label)
        XCTAssertEqual(value(any("speed.overall", in: app)), "—")
        typeTime("3.5", node: "surface", in: app)

        // Back to the watch log: its summary, sync and temperature are there again.
        bringIntoView(watch, in: app, top: 140)
        watch.tap()
        XCTAssertTrue(any("summary.line", in: app).waitForExistence(timeout: 5), "the watch log's summary")
        XCTAssertTrue(any("sync.mode", in: app).exists, "the sync is back")
        // Entering again asks again and keeps the values.
        manual.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["繼續"].tap()
        XCTAssertEqual(value(any("speed.overall", in: app)), "2.0 m/s", "values kept")
    }

    // MARK: 04

    func testFloatingPreviewSizesMovingAndTimeline() {
        let app = launch()
        enter("深度潛水", in: app)
        let toggle = app.buttons.matching(identifier: "floatingPreview.toggle")
            .matching(NSPredicate(format: "label == %@", "預覽影像")).firstMatch
        bringIntoView(toggle, in: app, top: 140)
        toggle.tap()
        let panel = any("floatingPreview", in: app)
        let floatingStage = any("floatingPreview.stage", in: app)
        XCTAssertTrue(floatingStage.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame

        // Three sizes, same shape.
        var widths: [CGFloat] = []
        let sizes = app.segmentedControls["floatingPreview.size"]
        XCTAssertTrue(sizes.waitForExistence(timeout: 5))
        for size in ["小", "中", "大"] {
            let segment = sizes.buttons[size]
            segment.tap()
            XCTAssertTrue(segment.isSelected, "\(size) selected")
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "layout")], timeout: 0.5)
            widths.append(floatingStage.frame.width)
            XCTAssertTrue(window.contains(panel.frame.insetBy(dx: 1, dy: 1)), "\(size) inside the screen")
        }
        print("[check] ui floating widths small/medium/large: \(widths)")
        XCTAssertLessThan(widths[0], widths[1], "widths \(widths)")
        XCTAssertLessThan(widths[1], widths[2], "widths \(widths)")
        sizes.buttons["小"].tap()

        // Dragging the video moves the window; it stays inside the screen at every corner.
        let drag = any("floatingPreview.dragArea", in: app)
        for (dx, dy) in [(-600.0, 0.0), (0.0, 900.0), (600.0, 0.0), (0.0, -900.0)] {
            let before = panel.frame
            let start = drag.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)),
                        withVelocity: .fast, thenHoldForDuration: 0.1)
            let after = panel.frame
            print("[check] ui floating drag (\(dx), \(dy)): \(before.origin) → \(after.origin)")
            XCTAssertTrue(window.contains(after.insetBy(dx: 1, dy: 1)), "kept inside the screen")
            XCTAssertNotEqual(before.origin, after.origin, "moved")
        }

        // Its timeline: the window does not move, the main preview follows the same time.
        let slider = app.sliders["floatingPreview.slider"]
        XCTAssertTrue(slider.exists)
        let placed = panel.frame
        slider.adjust(toNormalizedSliderPosition: 0.6)
        XCTAssertEqual(panel.frame.origin.x, placed.origin.x, accuracy: 1, "scrubbing does not move the window")
        XCTAssertEqual(panel.frame.origin.y, placed.origin.y, accuracy: 1)
        let floatingTime = any("floatingPreview.time", in: app).label
        print("[check] ui floating time after scrubbing: \(floatingTime)")
        XCTAssertNotEqual(floatingTime, "00:00", "the window's timeline moved the video")
        // The main preview's controls show the same time (one player for both).
        let mainTime = app.staticTexts.element(matching: NSPredicate(format: "label BEGINSWITH %@", "\(floatingTime) / "))
        XCTAssertTrue(mainTime.exists, "main preview at \(floatingTime)")

        // Closing and opening keeps the time and the place.
        app.buttons["floatingPreview.close"].tap()
        bringIntoView(toggle, in: app, top: 140)
        toggle.tap()
        XCTAssertTrue(floatingStage.waitForExistence(timeout: 5))
        XCTAssertEqual(any("floatingPreview.time", in: app).label, floatingTime, "the time is kept")
        XCTAssertEqual(panel.frame.origin.x, placed.origin.x, accuracy: 2, "the place is kept")
        screenshot("floating-preview-1.8", app)
    }

    // MARK: 06

    func testGaugeMirrorAndEarlyTurnFields() {
        let app = launch()
        enter("深度潛水", in: app)
        let gauge = field("depthGauge", in: app)
        XCTAssertTrue(gauge.waitForExistence(timeout: 5))
        bringIntoView(gauge, in: app, top: 140)
        gauge.tap()   // selects the gauge for 03
        let mirror = app.switches["gauge.mirror"]
        bringIntoView(mirror, in: app, top: 140)
        XCTAssertTrue(mirror.waitForExistence(timeout: 5), "03 shows the gauge options")
        XCTAssertEqual(mirror.value as? String, "0", "off by default")
        mirror.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(mirror.value as? String, "1")
        XCTAssertTrue(value(gauge).contains("鏡像"), value(gauge))

        let early = app.textFields["gauge.earlyTurn"]
        bringIntoView(early, in: app, top: 140, bottom: 420)
        early.tap()
        early.typeText("30")
        app.buttons["gauge.earlyTurn.apply"].tap()
        let error = app.staticTexts["gauge.earlyTurn.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 5), "beyond the 0–20 m scale is refused")
        XCTAssertFalse(value(gauge).contains("Early Turn"), "not applied")

        app.buttons["gauge.earlyTurn.clear"].tap()
        early.tap()
        early.typeText("8")
        app.buttons["gauge.earlyTurn.apply"].tap()
        XCTAssertFalse(error.exists)
        XCTAssertTrue(value(gauge).contains("Early Turn 8 m"), value(gauge))
        screenshot("gauge-mirror-early-turn", app)

        app.buttons["gauge.earlyTurn.clear"].tap()
        XCTAssertFalse(value(gauge).contains("Early Turn"), "cleared: the gauge as before")
        bringIntoView(mirror, in: app, top: 140, bottom: 420)
        mirror.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertFalse(value(gauge).contains("鏡像"), "mirror off again")
    }
}
