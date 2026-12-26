import XCTest

/// 1.9 (V2 brief) in the real app (generated 4 s 9:16 video, launch argument
/// -uitest-sample-video): the depth chart's edge and corner handles (and the layout after
/// reopening), 「出水後隱藏所有數據」 with the watch log and the manual nodes, and the Reels
/// safe area (frame, outlines, other shapes, switch).
final class Version19UITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private func launch(reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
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
        XCTAssertTrue(stage(app).waitForExistence(timeout: 10), "preview stage")
        XCTAssertTrue(app.buttons["aspect.landscape169"].waitForExistence(timeout: 30), "sample video loaded")
    }

    private func stage(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["previewStage"] }
    private func field(_ id: String, in app: XCUIApplication) -> XCUIElement { stage(app).descendants(matching: .any)["hud.\(id)"] }
    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }
    private func any(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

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

    private func drag(_ element: XCUIElement, dx: CGFloat, dy: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The 「實際最大深度」 decimal keyboard has no return key, and scrolling the page does not
    /// close it (the drags of round 2 scrolled with the keyboard still up). Move to 「宣告深度」
    /// (the same panel) and press its 「完成」, which closes the keyboard; no value changes.
    private func closeKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.count > 0 else { return }
        let declared = app.textFields["manual.declared"]
        XCTAssertTrue(declared.waitForExistence(timeout: 5), "宣告深度 field")
        bringIntoView(declared, in: app, top: 140, bottom: 420)
        declared.tap()
        let done = app.buttons["manual.declared.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 3), "「完成」 while typing in 宣告深度")
        done.tap()
        let closed = expectation(for: NSPredicate(format: "count == 0"), evaluatedWith: app.keyboards)
        _ = XCTWaiter().wait(for: [closed], timeout: 3)
        print("[v2-ui] close keyboard with 完成: keyboards \(app.keyboards.count), 宣告深度 \"\(value(declared))\"")
    }

    /// Taps a switch and waits for its value to change (tapped again once if the first tap
    /// landed while the page was still settling).
    private func flip(_ toggle: XCUIElement) {
        let before = toggle.value as? String
        for _ in 0..<2 {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let changed = expectation(for: NSPredicate(format: "value != %@", before ?? ""), evaluatedWith: toggle)
            if XCTWaiter().wait(for: [changed], timeout: 2) == .completed { return }
        }
    }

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

    // MARK: 01

    func testChartEdgesChangeOneSideCornersKeepTheRatioAndReopen() {
        let app = launch()
        enter("深度潛水", in: app)
        let chart = field("profileBlock", in: app)
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        bringIntoView(chart, in: app, top: 200, bottom: 160)
        chart.tap()   // selects the chart (排版 is on)
        let right = any("hud.profileBlock.handle.right", in: app)
        XCTAssertTrue(right.waitForExistence(timeout: 5), "the selected chart shows its handles")
        for handle in ["left", "top", "bottom", "topLeft", "topRight", "bottomLeft", "bottomRight"] {
            XCTAssertTrue(any("hud.profileBlock.handle.\(handle)", in: app).exists, "handle \(handle)")
        }
        let start = chart.frame
        let startValue = value(chart)

        drag(right, dx: -40, dy: 0)
        let narrower = chart.frame
        print("[v2-ui] right edge −40: \(start) → \(narrower)")
        XCTAssertEqual(narrower.width, start.width - 40, accuracy: 6, "only the width follows the right edge")
        XCTAssertEqual(narrower.minX, start.minX, accuracy: 4, "the left edge stays")
        XCTAssertEqual(narrower.height, start.height, accuracy: 3, "the height is unchanged")

        let top = any("hud.profileBlock.handle.top", in: app)
        drag(top, dx: 0, dy: 20)
        let lower = chart.frame
        print("[v2-ui] top edge +20: \(narrower) → \(lower)")
        XCTAssertEqual(lower.height, narrower.height - 20, accuracy: 6, "only the height follows the top edge")
        XCTAssertEqual(lower.maxY, narrower.maxY, accuracy: 4, "the bottom edge stays")
        XCTAssertEqual(lower.width, narrower.width, accuracy: 3)

        let ratio = lower.width / lower.height
        let corner = any("hud.profileBlock.handle.bottomRight", in: app)
        drag(corner, dx: 24, dy: 24 / ratio)
        let bigger = chart.frame
        print("[v2-ui] corner: \(lower) → \(bigger), ratio \(ratio) → \(bigger.width / bigger.height)")
        XCTAssertGreaterThan(bigger.width, lower.width + 10, "the corner scales the chart")
        XCTAssertEqual(bigger.width / bigger.height, ratio, accuracy: ratio * 0.05, "the corner keeps the ratio")
        XCTAssertEqual(bigger.minX, lower.minX, accuracy: 5, "the opposite corner stays")
        let saved = value(chart)
        XCTAssertNotEqual(saved, startValue, "width and height are saved per chart (\(saved))")
        screenshot("v19-chart-resized", app)

        // A field's drag still moves the chart (the inside is not a handle).
        let center = chart.frame
        drag(chart, dx: 0, dy: -20)
        XCTAssertEqual(chart.frame.width, center.width, accuracy: 2, "moving does not resize")

        // Reopen: the same box.
        let size = chart.frame.size
        app.terminate()
        let again = launch(reset: false)
        enter("深度潛水", in: again)
        let reopened = field("profileBlock", in: again)
        XCTAssertTrue(reopened.waitForExistence(timeout: 5))
        XCTAssertEqual(value(reopened), saved, "the same width and height after reopening")
        XCTAssertEqual(reopened.frame.width, size.width, accuracy: 2)
        XCTAssertEqual(reopened.frame.height, size.height, accuracy: 2)
    }

    // MARK: 02

    func testHideAfterSurfacingWithTheWatchLogAndTheManualNodes() {
        let app = launch()
        enter("深度潛水", in: app)
        let toggle = app.switches["hud.hideAfterSurfacing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        bringIntoView(toggle, in: app, top: 140)
        XCTAssertEqual(toggle.value as? String, "0", "off by default")
        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        // The demo watch log surfaces 36 s into the log: through the smart sync (no delay yet).
        let time = any("hud.surfacingTime", in: app)
        XCTAssertTrue(time.waitForExistence(timeout: 5), "the surfacing time is shown")
        print("[v2-ui] watch log: \(time.label)")
        XCTAssertTrue(time.label.contains("00:36.000"), time.label)

        // Manual nodes: 3 m, 0.5 s → 2.0 s → 3.5 s of the 4 s video.
        let manual = app.buttons["source.manual"]
        bringIntoView(manual, in: app, top: 140)
        manual.tap()
        let alert = app.alerts["手動節點（無需手錶）"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["繼續"].tap()
        // Incomplete nodes: no reliable surfacing, the HUD keeps showing.
        let unknown = any("hud.surfacingUnknown", in: app)
        bringIntoView(toggle, in: app, top: 140)
        XCTAssertTrue(unknown.waitForExistence(timeout: 5), "尚未確認出水時間 while the nodes are incomplete")
        XCTAssertTrue(unknown.label.contains("尚未確認出水時間，請檢查同步或出水節點"), unknown.label)

        typeTime("0.5", node: "start", in: app)
        typeTime("2", node: "bottom", in: app)
        typeTime("3.5", node: "surface", in: app)
        let depth = app.textFields["manual.depth"]
        bringIntoView(depth, in: app, bottom: 420)
        depth.tap()
        depth.typeText("3")
        bringIntoView(toggle, in: app, top: 140, bottom: 420)   // the keyboard is up
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        XCTAssertTrue(time.label.contains("00:03.500"), "the 「回到水面」 node: \(time.label)")

        // Before the surfacing the HUD shows, from it on nothing, back again when rewound.
        let bottomTime = app.buttons["manual.time.bottom"], surfaceTime = app.buttons["manual.time.surface"]
        bringIntoView(bottomTime, in: app, bottom: 420)
        bottomTime.tap()
        XCTAssertTrue(field("depthValue", in: app).waitForExistence(timeout: 5), "2.0 s: shown")
        XCTAssertTrue(field("profileBlock", in: app).exists)
        surfaceTime.tap()
        let hidden = any("hud.hiddenAfterSurfacing", in: app)
        XCTAssertTrue(hidden.waitForExistence(timeout: 5), "3.5 s: the whole HUD is hidden")
        for id in ["depthValue", "elapsedValue", "speedValue", "identityGroup", "profileBlock", "depthGauge"] {
            XCTAssertFalse(field(id, in: app).exists, "\(id) hidden after the surfacing")
        }
        screenshot("v19-hidden-after-surfacing", app)
        bottomTime.tap()
        XCTAssertTrue(field("depthValue", in: app).waitForExistence(timeout: 5), "rewound: shown again")
        XCTAssertFalse(hidden.exists)

        // Moving the surface node moves the hiding at once.
        typeTime("3.8", node: "surface", in: app)
        surfaceTime.tap()
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        let start = app.buttons["manual.time.start"]
        bringIntoView(start, in: app, bottom: 420)
        start.tap()
        XCTAssertFalse(hidden.exists, "0.5 s: before the surfacing")

        // Switch off: the HUD of 1.8.3 (the checked fields still show at the surface).
        // The depth field's keyboard is still up: close it first (a tap would land on the
        // keyboard), then keep the switch below 470 pt (the docked preview may cover the top).
        closeKeyboard(app)
        XCTAssertEqual(app.keyboards.count, 0, "keyboard closed")
        bringIntoView(toggle, in: app, top: 470)
        print("[v2-ui] switch off: switch at \(toggle.frame), keyboards \(app.keyboards.count)")
        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
        bringIntoView(surfaceTime, in: app, bottom: 420)
        surfaceTime.tap()
        XCTAssertTrue(field("identityGroup", in: app).waitForExistence(timeout: 5), "switch off: shown as before")
        XCTAssertFalse(hidden.exists)
    }

    // MARK: 03

    private func parseRange(_ text: String) -> [Double] {
        text.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
    }

    func testReelsSafeAreaFrameOutlinesShapesAndSwitch() {
        let app = launch()
        enter("深度潛水", in: app)
        let toggle = app.switches["hud.reelsSafeArea"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let guide = any("reels.safeArea", in: app)
        XCTAssertFalse(guide.exists, "off by default")
        let depth = field("depthValue", in: app), gauge = field("depthGauge", in: app)
        let before = (depth.frame, gauge.frame)

        bringIntoView(toggle, in: app, top: 140)
        XCTAssertEqual(toggle.value as? String, "0")
        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(guide.waitForExistence(timeout: 5), "the guide is shown on the 9:16 stage")
        bringIntoView(stage(app), in: app, top: 200, bottom: 200)
        let stageFrame = stage(app).frame
        let numbers = parseRange(value(guide))
        print("[v2-ui] Reels guide \(value(guide)) on a stage of \(stageFrame.size)")
        XCTAssertEqual(numbers.count, 4)
        if numbers.count == 4 {
            XCTAssertEqual(numbers[0], 0, accuracy: 1, "left edge of the picture")
            XCTAssertEqual(numbers[1], Double(stageFrame.width), accuracy: 1, "right edge")
            XCTAssertEqual(numbers[2], 0, accuracy: 1, "top edge")
            XCTAssertEqual(numbers[3], Double(stageFrame.height), accuracy: 1, "bottom edge")
        }
        // The switch does not move or resize anything.
        XCTAssertEqual(depth.frame.width, before.0.width, accuracy: 0.5)
        XCTAssertEqual(depth.frame.height, before.0.height, accuracy: 0.5)
        XCTAssertEqual(gauge.frame.width, before.1.width, accuracy: 0.5)
        XCTAssertEqual(gauge.frame.height, before.1.height, accuracy: 0.5)
        // The default layout is completely on the picture: no orange outline anywhere.
        for id in ["depthValue", "elapsedValue", "tempValue", "speedValue", "identityGroup", "depthGauge", "profileBlock"] {
            let element = field(id, in: app)
            XCTAssertTrue(element.exists, id)
            guard element.exists else { continue }
            XCTAssertFalse(value(element).contains("超出 Reels 安全區"), "\(id): \(value(element))")
        }
        screenshot("v19-reels-guide", app)

        // Dragged partly off the left edge it gets the outline (dragging is never blocked) …
        drag(depth, dx: stageFrame.minX + 14 - depth.frame.midX, dy: stageFrame.height * 0.2)
        print("[v2-ui] depth value at the left edge: \(value(depth)) at \(depth.frame)")
        XCTAssertTrue(value(depth).contains("超出 Reels 安全區"), value(depth))
        screenshot("v19-reels-outside", app)
        // … and back on the picture it loses it.
        let target = CGPoint(x: stageFrame.midX - 20, y: stageFrame.minY + stageFrame.height * 0.40)
        drag(depth, dx: target.x - depth.frame.midX, dy: target.y - depth.frame.midY)
        print("[v2-ui] depth value after the drag: \(value(depth)) at \(depth.frame)")
        XCTAssertFalse(value(depth).contains("超出 Reels 安全區"), value(depth))

        // Other shapes: a hint, no guide (nothing is cropped).
        let wide = app.buttons["aspect.landscape169"]
        bringIntoView(wide, in: app, top: 200)
        wide.tap()
        XCTAssertFalse(guide.waitForExistence(timeout: 2), "no guide on 16:9")
        bringIntoView(toggle, in: app, top: 140)
        XCTAssertTrue(any("hud.reelsRatioHint", in: app).exists, "the 9:16 hint")
        let tall = app.buttons["aspect.vertical916"]
        bringIntoView(tall, in: app, top: 200)
        tall.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 5), "back on 9:16")
        XCTAssertFalse(any("hud.reelsRatioHint", in: app).exists)

        bringIntoView(toggle, in: app, top: 140)
        flip(toggle)
        XCTAssertFalse(guide.waitForExistence(timeout: 2), "switched off")
        XCTAssertFalse(value(gauge).contains("超出"), "no outline without the guide")
    }

    func testPoolModeHasTheReelsSwitchToo() {
        let app = launch()
        enter("泳池平潛", in: app)
        // The pool HUD editor (03) starts collapsed.
        let header = app.staticTexts["03 / HUD 外觀與自由排版"]
        bringIntoView(header, in: app)
        header.tap()
        let toggle = app.switches["hud.reelsSafeArea"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        bringIntoView(toggle, in: app, top: 140)
        flip(toggle)
        XCTAssertTrue(any("reels.safeArea", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["hud.hideAfterSurfacing"].exists, "the surfacing switch is for the depth mode")
        flip(toggle)
        XCTAssertFalse(any("reels.safeArea", in: app).waitForExistence(timeout: 2))
    }
}
