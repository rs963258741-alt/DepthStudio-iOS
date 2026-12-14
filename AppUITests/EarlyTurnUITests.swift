import XCTest

/// 1.8.1 Early Turn in the real app (generated 4 s video and a three-dive session log,
/// launch arguments -uitest-sample-video -uitest-session-log): 宣告深度 and Early Turn 深度 in
/// 02 for the three sync modes, the gauge's 「宣告 X m」, the prompts, 03 with only the mirror,
/// and another dive or the manual nodes starting empty.
final class EarlyTurnUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DS_MATERIAL"] = ProcessInfo.processInfo.environment["DS_MATERIAL"] ?? "1"
        app.launchArguments += ["-uitest-reset", "-uitest-sample-video", "-uitest-session-log"]
        app.launch()
        let splash = app.descendants(matching: .any)["launchAnimation"]
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: splash)
        wait(for: [gone], timeout: 15)
        let card = app.buttons["進入深度潛水模式"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "mode card")
        card.tap()
        XCTAssertTrue(stage(app).waitForExistence(timeout: 10), "preview stage")
        XCTAssertTrue(app.buttons["aspect.landscape169"].waitForExistence(timeout: 30), "sample video loaded")
        return app
    }

    private func stage(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["previewStage"] }
    private func gauge(_ app: XCUIApplication) -> XCUIElement { stage(app).descendants(matching: .any)["hud.depthGauge"] }
    private func any(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }
    private func isEmpty(_ field: XCUIElement) -> Bool { ["", "選填"].contains(value(field)) }

    /// Scrolls (dragging the left margin) until the element's centre is between `top` and
    /// `bottom` from the window's edges. 02's controls use top 470 (under the docked preview).
    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication, top: CGFloat = 470, bottom: CGFloat = 120) {
        let window = app.windows.firstMatch.frame
        let topY = window.minY + top, bottomY = window.maxY - bottom
        for _ in 0..<12 {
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

    /// The decimal keyboard has no return key; a small scroll closes it.
    private func closeKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.count > 0 else { return }
        let window = app.windows.firstMatch.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 8, dy: window.minY + 300))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 8, dy: window.minY + 330)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Clears a depth field (its 清除 button) and types `text`.
    private func type(_ text: String, into id: String, in app: XCUIApplication) {
        closeKeyboard(app)
        let field = app.textFields[id]
        XCTAssertTrue(field.waitForExistence(timeout: 5), id)
        bringIntoView(field, in: app)
        let clear = app.buttons["\(id).clear"]
        if clear.exists { clear.tap() }
        field.tap()
        field.typeText(text)
        let done = app.buttons["\(id).done"]
        XCTAssertTrue(done.waitForExistence(timeout: 3), "「完成」 while typing in \(id)")
        done.tap()
        XCTAssertTrue(waitForNoKeyboard(app), "the keyboard closes after 完成")
    }

    private func waitForNoKeyboard(_ app: XCUIApplication) -> Bool {
        let closed = expectation(for: NSPredicate(format: "count == 0"), evaluatedWith: app.keyboards)
        return XCTWaiter().wait(for: [closed], timeout: 3) == .completed
    }

    private func waitFor(_ element: XCUIElement, _ format: String, _ argument: String, timeout: TimeInterval = 5) {
        let matched = expectation(for: NSPredicate(format: format, argument), evaluatedWith: element)
        wait(for: [matched], timeout: timeout)
    }

    private func selectMode(_ title: String, in app: XCUIApplication) {
        closeKeyboard(app)
        let mode = any("sync.mode", in: app)
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        bringIntoView(mode, in: app)
        mode.tap()
        let option = app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "mode option \(title)")
        option.tap()
        waitFor(mode, "value == %@", title)
    }

    private func messages(_ app: XCUIApplication) -> String {
        let element = any("turn.messages", in: app)
        return element.exists ? element.label : ""
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A1 (+ A4 prompts): both fields in 02 for the smart, advanced and manual sync, the same
    /// values in each; the gauge shows 「宣告 30 m」; 03 has only the mirror.
    func testA1FieldsIn02ForEverySyncMode() {
        let app = launch()
        let gauge = gauge(app)
        XCTAssertTrue(gauge.waitForExistence(timeout: 5))
        XCTAssertFalse(value(gauge).contains("宣告"), "empty: the gauge as before")
        let declared = app.textFields["turn.declared"], early = app.textFields["turn.earlyTurn"]
        XCTAssertTrue(declared.waitForExistence(timeout: 10), "02: 宣告深度")
        XCTAssertTrue(early.exists, "02: Early Turn 深度")
        XCTAssertFalse(app.textFields["gauge.earlyTurn"].exists, "not in 03")

        // The deepest dive of the session (15 m) goes on below 10 m: a note, the log still plays.
        type("30", into: "turn.declared", in: app)
        type("10", into: "turn.earlyTurn", in: app)
        waitFor(gauge, "value CONTAINS %@", "宣告 30 m")
        print("[ui-test] turn gauge: \(value(gauge)) | messages: \(messages(app))")
        XCTAssertTrue(messages(app).contains("繼續下潛"), messages(app))
        XCTAssertFalse(value(gauge).contains("Early Turn"), "before the turn (video at 0 s): no mark")
        screenshot("early-turn-02-fields", app)

        for mode in ["進階同步 Advanced Sync", "手動同步 Manual Sync", "智慧同步 Smart Sync"] {
            selectMode(mode, in: app)
            XCTAssertEqual(value(declared), "30", mode)
            XCTAssertEqual(value(early), "10", mode)
            XCTAssertTrue(value(gauge).contains("宣告 30 m"), "\(mode): \(value(gauge))")
        }

        // Values that cannot be used: a prompt, that mark off.
        type("0", into: "turn.earlyTurn", in: app)
        XCTAssertTrue(any("turn.earlyTurn.error", in: app).waitForExistence(timeout: 5), "0 is refused")
        XCTAssertTrue(messages(app).contains("請修正"), messages(app))
        type("35", into: "turn.earlyTurn", in: app)
        waitFor(any("turn.messages", in: app), "label CONTAINS %@", "應小於宣告深度")
        type("20", into: "turn.earlyTurn", in: app)
        waitFor(any("turn.messages", in: app), "label CONTAINS %@", "本潛次未達設定深度")
        XCTAssertFalse(value(gauge).contains("Early Turn"))
        print("[ui-test] turn prompts checked: 0 / 35 / 20 m on the 15 m dive")
        screenshot("early-turn-02-unreached", app)

        // 03: only the mirror; the mirror still works and keeps 02's values.
        closeKeyboard(app)
        bringIntoView(gauge, in: app, top: 140)
        gauge.tap()
        let mirror = app.switches["gauge.mirror"]
        XCTAssertTrue(mirror.waitForExistence(timeout: 5), "03 gauge options")
        // Below where the docked preview can be (02 is just above 03).
        bringIntoView(mirror, in: app, top: 470)
        print("[ui-test] turn mirror frame \(mirror.frame), keyboards \(app.keyboards.count), hittable \(mirror.isHittable)")
        XCTAssertFalse(app.textFields["gauge.earlyTurn"].exists, "03 has no Early Turn field")
        mirror.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(mirror.value as? String, "1")
        XCTAssertTrue(value(gauge).contains("鏡像"), value(gauge))
        XCTAssertTrue(value(gauge).contains("宣告 30 m"), value(gauge))
        screenshot("early-turn-03-mirror", app)
        bringIntoView(mirror, in: app, top: 470)
        mirror.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(mirror.value as? String, "0")
        XCTAssertEqual(value(declared), "30", "02 unchanged")
    }

    /// B4: another dive starts empty; the manual nodes have their own 宣告深度 (no Early Turn
    /// field); going back to the watch log does not bring the manual value along.
    func testB4AnotherDiveAndManualNodesStartEmpty() {
        let app = launch()
        let gauge = gauge(app)
        XCTAssertTrue(gauge.waitForExistence(timeout: 5))
        type("30", into: "turn.declared", in: app)
        type("10", into: "turn.earlyTurn", in: app)
        waitFor(gauge, "value CONTAINS %@", "宣告 30 m")

        // Another dive of the session.
        closeKeyboard(app)
        let picker = any("dive.select", in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        bringIntoView(picker, in: app)
        picker.tap()
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 1 潛")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "dive 1 in the menu")
        first.tap()
        waitFor(picker, "value BEGINSWITH %@", "第 1 潛")
        let declared = app.textFields["turn.declared"], early = app.textFields["turn.earlyTurn"]
        XCTAssertTrue(isEmpty(declared), "another dive: \(value(declared))")
        XCTAssertTrue(isEmpty(early), "another dive: \(value(early))")
        XCTAssertFalse(value(gauge).contains("宣告"), value(gauge))
        print("[ui-test] turn after another dive: declared '\(value(declared))', ET '\(value(early))', gauge \(value(gauge))")
        type("12", into: "turn.declared", in: app)
        waitFor(gauge, "value CONTAINS %@", "宣告 12 m")

        // The manual nodes: their own 宣告深度, no Early Turn field.
        closeKeyboard(app)
        let manual = app.buttons["source.manual"]
        bringIntoView(manual, in: app, top: 140)
        manual.tap()
        let alert = app.alerts["手動節點（無需手錶）"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["繼續"].tap()
        let manualDeclared = app.textFields["manual.declared"]
        XCTAssertTrue(manualDeclared.waitForExistence(timeout: 5), "manual nodes: 宣告深度")
        XCTAssertTrue(isEmpty(manualDeclared), "not the watch value: \(value(manualDeclared))")
        XCTAssertFalse(app.textFields["turn.earlyTurn"].exists, "no Early Turn field for manual nodes")
        XCTAssertFalse(value(gauge).contains("宣告 12 m"), value(gauge))
        type("40", into: "manual.declared", in: app)
        screenshot("early-turn-manual-declared", app)

        // Back to the watch log: its own value, not the manual one.
        closeKeyboard(app)
        let watch = app.buttons["source.watch"]
        bringIntoView(watch, in: app, top: 140)
        watch.tap()
        XCTAssertTrue(declared.waitForExistence(timeout: 5))
        XCTAssertEqual(value(declared), "12", "the watch dive keeps its own value")
        waitFor(gauge, "value CONTAINS %@", "宣告 12 m")
        XCTAssertFalse(value(gauge).contains("宣告 40 m"), value(gauge))
        print("[ui-test] turn sources: watch '\(value(declared))', gauge \(value(gauge))")
    }
}
