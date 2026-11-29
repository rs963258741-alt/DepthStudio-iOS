import XCTest

/// 1.6 font editor like the reference video: the colour row, the 「陰影」 tab with its preset
/// tiles, each effect's own sliders and colour, and 「重置效果」, in both modes. The HUD
/// field keeps showing (and the other fields are unaffected).
final class FontEffectUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(video: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uitest-reset"] + (video ? ["-uitest-sample-video"] : [])
        app.launch()
        let splash = app.descendants(matching: .any)["launchAnimation"]
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: splash)
        wait(for: [gone], timeout: 15)
        return app
    }

    private func enter(_ mode: String, in app: XCUIApplication, waitForVideo: Bool = true) {
        let card = app.buttons["進入\(mode)模式"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "mode card \(mode)")
        card.tap()
        XCTAssertTrue(stage(app).waitForExistence(timeout: 10), "preview stage")
        if waitForVideo {
            XCTAssertTrue(app.buttons["aspect.landscape169"].waitForExistence(timeout: 30), "sample video loaded")
        }
    }

    private func stage(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["previewStage"] }
    private func field(_ id: String, in app: XCUIApplication) -> XCUIElement { stage(app).descendants(matching: .any)["hud.\(id)"] }
    private func any(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication, top: CGFloat = 140) {
        let window = app.windows.firstMatch.frame
        let topY = window.minY + top, bottomY = window.maxY - 140
        for _ in 0..<10 {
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

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func label(_ id: String, in app: XCUIApplication) -> String { app.staticTexts[id].label }

    /// Taps a tile (scrolling the tile row sideways when it is off screen).
    private func pick(_ kind: String, in app: XCUIApplication) {
        let tile = app.buttons["effect.\(kind)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "tile \(kind)")
        bringIntoView(tile, in: app)
        let window = app.windows.firstMatch.frame
        // The tile row scrolls sideways (like the reference); swipe it until the tile is on screen.
        for _ in 0..<4 where !(tile.frame.minX >= window.minX && tile.frame.maxX <= window.maxX) {
            let toLeft = tile.frame.midX > window.midX
            let from = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: toLeft ? window.maxX - 40 : 60, dy: tile.frame.midY))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: toLeft ? -180 : 180, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        tile.tap()
        let selected = expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: tile)
        wait(for: [selected], timeout: 5)
    }

    private func assertSliders(_ expected: [String: String], in app: XCUIApplication, _ note: String) {
        let all = ["strokeWidth", "distance", "frame", "angle", "blur", "size", "outerWidth", "innerWidth", "opacity"]
        for id in all {
            let slider = app.sliders["effect.\(id)"]
            if let value = expected[id] {
                XCTAssertTrue(slider.waitForExistence(timeout: 3), "\(note): slider \(id)")
                XCTAssertEqual(label("effect.\(id).value", in: app), value, "\(note): \(id)")
            } else {
                XCTAssertFalse(slider.exists, "\(note): no \(id) slider")
            }
        }
    }

    func testDepthFontEditorFollowsTheReference() {
        // Without a video the stage shows a reading inside the demo dive: every field is there.
        let app = launch(video: false)
        enter("深度潛水", in: app, waitForVideo: false)
        XCTAssertTrue(field("depthValue", in: app).waitForExistence(timeout: 5))
        field("depthValue", in: app).tap()   // select the live depth
        let tiles = ["none", "softShadow", "glow", "hollow", "echoOutline", "hardShadow", "extrude", "frontOutline", "doubleOutline"]
        let first = app.buttons["effect.none"]
        XCTAssertTrue(first.waitForExistence(timeout: 5), "「陰影」 tiles")
        bringIntoView(first, in: app)
        for kind in tiles { XCTAssertTrue(app.buttons["effect.\(kind)"].exists, kind) }
        XCTAssertEqual(first.value as? String, "1", "no effect at first")
        XCTAssertTrue(any("style.color", in: app).exists, "「+」 any colour")
        XCTAssertTrue(app.buttons["style.swatch.0"].exists, "colour swatches")
        XCTAssertFalse(app.buttons["effect.reset"].exists)
        assertSliders([:], in: app, "none")
        screenshot("font-editor-none", app)

        pick("hollow", in: app)
        assertSliders(["strokeWidth": "17"], in: app, "鏤空描邊")
        pick("softShadow", in: app)
        assertSliders(["distance": "50", "angle": "45", "blur": "76", "opacity": "80"], in: app, "柔和陰影")
        screenshot("font-editor-soft-shadow", app)
        pick("glow", in: app)
        assertSliders(["size": "50"], in: app, "光暈陰影")
        pick("echoOutline", in: app)
        assertSliders(["strokeWidth": "17", "distance": "50", "angle": "45"], in: app, "錯位描邊")
        XCTAssertTrue(any("effect.color", in: app).exists, "顏色")
        pick("hardShadow", in: app)
        assertSliders(["distance": "50", "angle": "45"], in: app, "硬陰影")
        pick("extrude", in: app)
        assertSliders(["distance": "3", "frame": "0", "angle": "45", "opacity": "100"], in: app, "立體陰影")
        pick("frontOutline", in: app)
        assertSliders(["distance": "10", "angle": "0", "opacity": "100"], in: app, "前外框")
        pick("doubleOutline", in: app)
        assertSliders(["outerWidth": "61", "innerWidth": "71", "opacity": "100"], in: app, "雙層外框")

        // Change a value, then 重置效果 brings back the preset's.
        let outer = app.sliders["effect.outerWidth"]
        bringIntoView(outer, in: app)
        outer.adjust(toNormalizedSliderPosition: 0.1)
        XCTAssertNotEqual(label("effect.outerWidth.value", in: app), "61")
        let reset = app.buttons["effect.reset"]
        bringIntoView(reset, in: app)
        reset.tap()
        XCTAssertEqual(label("effect.outerWidth.value", in: app), "61", "重置效果")
        XCTAssertEqual(app.buttons["effect.doubleOutline"].value as? String, "1", "the effect stays selected")

        // The field still shows its value with the effect, the other fields too.
        XCTAssertTrue(field("depthValue", in: app).exists)
        XCTAssertTrue(field("hudClock", in: app).exists)
        bringIntoView(stage(app), in: app)
        screenshot("font-editor-double-outline-preview", app)

        // Charts have no text effects (their colour, 整體陰影 and 對比 stay).
        field("profileBlock", in: app).tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["effect.none"])
        wait(for: [gone], timeout: 5)
        XCTAssertTrue(app.sliders["style.shadow"].exists)
        XCTAssertTrue(app.buttons["style.swatch.0"].exists)
    }

    func testPoolFontEditorAppliesToTheField() {
        let app = launch()
        enter("泳池平潛", in: app)
        let header = app.staticTexts["03 / HUD 外觀與自由排版"]
        bringIntoView(header, in: app)
        header.tap()
        XCTAssertTrue(app.sliders["hud.fontScaleSlider"].waitForExistence(timeout: 5), "section 03 expanded")
        bringIntoView(stage(app), in: app)
        field("distanceValue", in: app).tap()
        let tile = app.buttons["effect.extrude"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        pick("extrude", in: app)
        assertSliders(["distance": "3", "frame": "0", "angle": "45", "opacity": "100"], in: app, "pool 立體陰影")
        app.buttons["style.swatch.7"].tap()   // red
        XCTAssertTrue(app.buttons["style.swatch.7"].isSelected)
        XCTAssertTrue(field("distanceValue", in: app).exists)
        bringIntoView(stage(app), in: app)
        screenshot("pool-font-editor-extrude", app)
    }
}
