import XCTest
import SwiftUI
@testable import DepthStudio

/// 1.8.1 (2026-12-14 Early Turn 改版報告書): 宣告深度 and Early Turn belong to the dive (02);
/// the gauge shows 「宣告 X m」 and, from the turn to the end of the dive, the yellow Early
/// Turn mark — the same frames in the main preview, the floating preview and the video.
/// Lines starting with "[turn]" are the records of the delivery report.
final class EarlyTurnTests: XCTestCase {

    // MARK: Data

    /// A watch dive: down at 1 m/s to 20 m (0–20 s), 2 s at the bottom, up at 1 m/s (22–42 s),
    /// a sample every 0.5 s.
    static let watchSamples: [DiveSample] = Array(stride(from: 0.0, through: 42.0, by: 0.5)).enumerated().map { index, t in
        watchSample(index, t)
    }

    static func watchSample(_ index: Int, _ t: Double) -> DiveSample {
        let depth: Double
        if t <= 20 { depth = t } else if t <= 22 { depth = 20 } else { depth = max(0, 20 - (t - 22)) }
        return DiveSample(id: index, elapsedSeconds: t, depthMeters: depth, temperatureCelsius: 28)
    }

    static func isYellow(_ r: Int, _ g: Int, _ b: Int, _ a: Int) -> Bool { r > 225 && g > 170 && b < 90 }
    /// The declared depth's teal (92, 224, 219); the current depth badge is a lighter blue
    /// (107, 219, 250), also where its edge blends into its outline or the panel.
    static func isTeal(_ r: Int, _ g: Int, _ b: Int, _ a: Int) -> Bool {
        (70...120).contains(r) && (205...240).contains(g) && (195...228).contains(b)
    }

    static func gaugeOnly(mirrored: Bool = false, scale: Double = 1) -> HUDSettings {
        var settings = HUDSettings()
        settings.setAllVisible(false)
        settings.visibility["depthGauge"] = true
        settings.opacity = 1
        settings.gaugeMirrored = mirrored
        if scale != 1 { settings.transforms["depthGauge"] = HUDTransform(scale: scale, rotation: 0) }
        return settings
    }

    static func watchPlan(declared: String, earlyTurn: String, samples: [DiveSample] = watchSamples) -> EarlyTurnPlan {
        EarlyTurnRules.watchPlan(WatchTurnInputs(declaredText: declared, earlyTurnText: earlyTurn), samples: samples)
    }

    /// The main preview's HUD at a video time, over black.
    @MainActor
    static func preview(samples: [DiveSample], maximumDepth: Double, sync: TimelineSync, plan: EarlyTurnPlan,
                        settings: HUDSettings, at time: Double, size: CGSize = CGSize(width: 720, height: 1280)) throws -> CGImage {
        let reading = DiveStageView.reading(samples: samples, sync: sync, videoTime: time)
        let view = ZStack {
            Color.black
            DiveHUDOverlay(reading: reading, samples: samples, maximumDepth: maximumDepth, deviceName: "TEST",
                           settings: .constant(settings), selectedItem: .constant(""), isEditing: false, turnPlan: plan)
        }
        return try XCTUnwrap(PreviewRenderer.image(view, size: size, scale: 1)?.cgImage)
    }

    /// The floating preview (no video loaded: its own background, the reading of that time).
    @MainActor
    static func floating(samples: [DiveSample], maximumDepth: Double, sync: TimelineSync, plan: EarlyTurnPlan,
                         settings: HUDSettings, at time: Double, size: CGSize) throws -> CGImage {
        let view = DiveFloatingPreview(playback: PlaybackController(), samples: samples, sync: sync,
                                       demoReading: DiveStageView.reading(samples: samples, sync: sync, videoTime: time),
                                       maximumDepth: maximumDepth, deviceName: "TEST", settings: settings, turnPlan: plan)
        return try XCTUnwrap(PreviewRenderer.image(view, size: size, scale: 1)?.cgImage)
    }

    static func exportHUD(samples: [DiveSample], maximumDepth: Double, sync: TimelineSync, plan: EarlyTurnPlan,
                          settings: HUDSettings, duration: Double, size: CGSize = CGSize(width: 720, height: 1280)) -> CALayer {
        var exportSettings = DiveExportSettings(hudSettings: settings)
        exportSettings.turnPlan = plan
        return DiveVideoExporter.committedHUD {
            DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: maximumDepth, videoDuration: duration,
                                             sync: sync, settings: exportSettings)
        }
    }

    /// 0–3 s down to 20 m, 3–6 s up (the short watch dive of B3).
    static func shortDiveSample(_ index: Int, _ t: Double) -> DiveSample {
        let depth: Double = t <= 3 ? 20.0 * t / 3.0 : 20.0 * (6.0 - t) / 3.0
        return DiveSample(id: index, elapsedSeconds: t, depthMeters: depth, temperatureCelsius: 28)
    }

    static func black(_ size: CGSize = CGSize(width: 720, height: 1280)) -> CIImage {
        CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// The time-shown groups inside HUD items (the Early Turn mark): no position, no text.
    static func shownGroups(in layer: CALayer, level: Int = 0) -> [ClosedRange<Double>] {
        var found: [ClosedRange<Double>] = []
        if level > 1, let tracks = HUDLayerTracks.existing(on: layer), !tracks.hasPosition, !tracks.hasText,
           let range = tracks.visibleRange {
            found.append(range)
        }
        for sublayer in layer.sublayers ?? [] { found += shownGroups(in: sublayer, level: level + 1) }
        return found
    }

    // MARK: Round 1

    /// A2: watch maximum 20 m, declared 30 m, Early Turn 20 m. No mark at 12 m on the way
    /// down; the mark from 20 m; still there at 8 m on the way up; the pointer follows the log;
    /// clearing both fields gives the gauge of 1.8 back.
    @MainActor
    func testA2WatchDeclaredAndEarlyTurn() throws {
        let samples = Self.watchSamples
        let sync = try TimelineSync(offsetSeconds: 0)
        let plan = Self.watchPlan(declared: "30", earlyTurn: "20")
        print("[turn] A2 plan: declared \(plan.declaredDepth as Any), turn \(plan.turnDepth as Any) at log \(plan.turnLogTime as Any), messages \(plan.messages)")
        XCTAssertEqual(plan.declaredDepth, 30)
        XCTAssertEqual(plan.turnDepth, 20)
        XCTAssertEqual(try XCTUnwrap(plan.turnLogTime), 20, accuracy: 1e-9, "the first time the descent reaches 20 m")
        XCTAssertTrue(plan.messages.isEmpty, "\(plan.messages)")

        // The gauge: 0–30 m (the declared depth), 20 m two thirds down, the real maximum 20 m.
        let gauge = DepthGaugeGeometry(unit: 720, maximumDepth: 20, declaredDepth: plan.declaredDepth)
        XCTAssertEqual(gauge.scale.limit, 30)
        XCTAssertEqual((gauge.y(forDepth: 20) - gauge.scaleTop) / (gauge.scaleBottom - gauge.scaleTop), 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(gauge.maximumText, DepthGaugeGeometry(unit: 720, maximumDepth: 20).maximumText, "the real maximum is kept")
        XCTAssertEqual(gauge.y(forDepth: 30), gauge.scaleBottom, accuracy: 1e-9, "宣告 30 m at its own value")
        XCTAssertEqual(gauge.hiddenLabelDepth, 30, "its scale label is replaced by 「宣告 30 m」")

        let settings = Self.gaugeOnly()
        let moments: [(Double, Double, Bool, String)] = [(12.0, 12.0, false, "12 m going down"), (20.0, 20.0, true, "20 m (the turn)"),
                                                         (34.0, 8.0, true, "8 m going up")]
        for (time, depth, shows, what) in moments {
            let reading = try XCTUnwrap(DiveStageView.reading(samples: samples, sync: sync, videoTime: time))
            XCTAssertEqual(reading.depthMeters, depth, accuracy: 1e-9, "the pointer follows the log at \(what)")
            XCTAssertEqual(plan.showsTurn(at: reading), shows, what)
            let image = try Self.preview(samples: samples, maximumDepth: 20, sync: sync, plan: plan, settings: settings, at: time)
            let yellow = PixelCompare.box(image, where: Self.isYellow)
            let teal = PixelCompare.box(image, where: Self.isTeal)
            print("[turn] A2 preview at \(what): yellow \(yellow?.count ?? 0) px, teal \(teal?.count ?? 0) px")
            XCTAssertEqual(yellow != nil, shows, "yellow mark at \(what)")
            XCTAssertNotNil(teal, "「宣告 30 m」 at \(what)")
            TestArtifacts.save(UIImage(cgImage: image), name: "early-turn-A2-\(Int(time))s.png")
        }

        // Both fields cleared: no plan, the same image as 1.8's plain gauge.
        let cleared = Self.watchPlan(declared: "", earlyTurn: "")
        XCTAssertEqual(cleared, EarlyTurnPlan.none)
        let plain = try Self.preview(samples: samples, maximumDepth: 20, sync: sync, plan: .none, settings: settings, at: 34)
        let emptied = try Self.preview(samples: samples, maximumDepth: 20, sync: sync, plan: cleared, settings: settings, at: 34)
        let size = CGSize(width: 720, height: 1280)
        XCTAssertEqual(PixelCompare.meanDifference(plain, emptied, size: size), 0, accuracy: 0.01)
        XCTAssertNil(PixelCompare.box(emptied, where: Self.isYellow))
        XCTAssertNil(PixelCompare.box(emptied, where: Self.isTeal))
        XCTAssertEqual(DepthGaugeGeometry(unit: 720, maximumDepth: 20, declaredDepth: cleared.declaredDepth).scale.limit, 20)

        // The other rows of the table.
        let declaredOnly = Self.watchPlan(declared: "30", earlyTurn: "")
        XCTAssertEqual(declaredOnly.declaredDepth, 30)
        XCTAssertNil(declaredOnly.turnDepth, "宣告 only: no yellow mark")
        let turnOnly = Self.watchPlan(declared: "", earlyTurn: "20")
        XCTAssertNil(turnOnly.declaredDepth)
        XCTAssertEqual(turnOnly.turnDepth, 20)
        XCTAssertEqual(DepthGaugeGeometry(unit: 720, maximumDepth: 20, declaredDepth: turnOnly.declaredDepth).scale.limit, 20,
                       "Early Turn only: the watch's scale")
        print("[turn] A2 table: 宣告 only → turn \(declaredOnly.turnDepth as Any); ET only → declared \(turnOnly.declaredDepth as Any), turn \(turnOnly.turnDepth as Any)")
    }

    /// A3: manual nodes 00:10 / 00:30 / 00:55, declared 30 m: a real maximum of 20 and 29.9 m
    /// shows the mark at that depth; 30 and 32 m do not (32 m widens the scale); clearing the
    /// declared depth stops the judgement.
    func testA3ManualDeclaredJudgement() throws {
        func plan(_ depth: Double, declared: String = "30") throws -> (EarlyTurnPlan, ManualDiveProfile) {
            let nodes = DepthManualNodes(maximumDepth: depth, startTime: 10, bottomTime: 30, surfaceTime: 55, declaredText: declared)
            let profile = try XCTUnwrap(nodes.profile(videoDuration: 60))
            return (EarlyTurnRules.manualPlan(declared: DepthEntry(nodes.declaredText), profile: profile), profile)
        }
        for (depth, shows) in [(20.0, true), (29.9, true), (30.0, false), (32.0, false)] {
            let (result, profile) = try plan(depth)
            print("[turn] A3 actual \(depth) m, declared 30 m: turn \(result.turnDepth as Any) at log \(result.turnLogTime as Any); \(result.messages)")
            XCTAssertEqual(result.declaredDepth, 30)
            XCTAssertEqual(result.turnDepth != nil, shows, "\(depth) m")
            if shows {
                XCTAssertEqual(result.turnDepth, depth, "at the real maximum depth")
                XCTAssertEqual(try XCTUnwrap(result.turnLogTime), 20, accuracy: 1e-9, "the deepest node (00:30 − 00:10)")
            }
            XCTAssertEqual(profile.maximumDepth, depth, "the real maximum depth is never replaced")
            let gauge = DepthGaugeGeometry(unit: 720, maximumDepth: depth, earlyTurnDepth: result.turnDepth,
                                           declaredDepth: result.declaredDepth)
            XCTAssertGreaterThanOrEqual(gauge.scale.limit, max(depth, 30))
            if shows { XCTAssertEqual(gauge.earlyTurn, depth) }
        }
        let (deeper, _) = try plan(32)
        let deep = DepthGaugeGeometry(unit: 720, maximumDepth: 32, declaredDepth: deeper.declaredDepth)
        XCTAssertEqual(deep.scale.limit, 40, "the scale holds 32 m")
        XCTAssertEqual(deep.maximumText, DepthGaugeGeometry(unit: 720, maximumDepth: 32).maximumText, "the badge shows 32 m")
        XCTAssertLessThan(deep.y(forDepth: 30), deep.y(forDepth: 32), "宣告 30 m above the real 32 m")
        let (cleared, _) = try plan(20, declared: "")
        XCTAssertEqual(cleared, EarlyTurnPlan.none, "no declared depth: no turn is worked out")
        XCTAssertEqual(EarlyTurnRules.manualPlan(declared: .depth(30), profile: nil).turnDepth, nil, "incomplete nodes: no mark")
    }

    /// A4: one field empty, values that cannot be used, a depth the dive never reaches, and a
    /// dive that goes on deeper: no leftover mark, no forced turn, the log plays as it is.
    func testA4InvalidAndUnreachedValues() throws {
        // Typed values.
        XCTAssertEqual(DepthEntry(""), .empty)
        XCTAssertEqual(DepthEntry("   "), .empty)
        XCTAssertEqual(DepthEntry("20"), .depth(20))
        XCTAssertEqual(DepthEntry("29.9"), .depth(29.9))
        XCTAssertEqual(DepthEntry("20,5"), .depth(20.5))
        XCTAssertEqual(DepthEntry("２０"), .depth(20), "full-width digits")
        XCTAssertEqual(DepthEntry("20 m"), .depth(20))
        for bad in ["0", "-3", "abc", "nan", "inf", "1e999", "2..0"] {
            XCTAssertEqual(DepthEntry(bad), .invalid, bad)
        }
        XCTAssertNotEqual(DepthEntry("29.9").value, 30, "the typed precision: 29.9 is not 30")

        let samples = Self.watchSamples
        let original = samples.map(\.depthMeters)
        // Invalid values: a correction prompt, that mark off (no old value).
        let badTurn = Self.watchPlan(declared: "30", earlyTurn: "0")
        XCTAssertNil(badTurn.turnDepth)
        XCTAssertEqual(badTurn.declaredDepth, 30)
        XCTAssertTrue(badTurn.messages.contains { $0.contains("請修正") }, "\(badTurn.messages)")
        let badDeclared = Self.watchPlan(declared: "-5", earlyTurn: "15")
        XCTAssertNil(badDeclared.declaredDepth)
        XCTAssertEqual(badDeclared.turnDepth, 15, "the Early Turn on its own still works")
        XCTAssertTrue(badDeclared.messages.contains { $0.contains("宣告深度須為大於 0") })
        // Early Turn not less than the declared depth.
        let notLess = Self.watchPlan(declared: "20", earlyTurn: "20")
        XCTAssertNil(notLess.turnDepth)
        XCTAssertTrue(notLess.messages.contains { $0.contains("應小於宣告深度") }, "\(notLess.messages)")
        // Never reached.
        let unreached = Self.watchPlan(declared: "30", earlyTurn: "25")
        XCTAssertNil(unreached.turnDepth)
        XCTAssertNil(unreached.turnLogTime)
        XCTAssertTrue(unreached.messages.contains { $0.contains("本潛次未達設定深度") }, "\(unreached.messages)")
        // Going on deeper: a note, the mark at the first reach, the log unchanged.
        let deeper = Self.watchPlan(declared: "30", earlyTurn: "15")
        XCTAssertEqual(deeper.turnDepth, 15)
        XCTAssertEqual(try XCTUnwrap(deeper.turnLogTime), 15, accuracy: 1e-9)
        XCTAssertTrue(deeper.messages.contains { $0.contains("繼續下潛") }, "\(deeper.messages)")
        // Between two samples (every 0.5 s), the time is interpolated.
        XCTAssertEqual(try XCTUnwrap(Self.watchPlan(declared: "", earlyTurn: "12.25").turnLogTime), 12.25, accuracy: 1e-9)
        XCTAssertEqual(samples.map(\.depthMeters), original, "the samples are never changed")
        for plan in [badTurn, notLess, unreached] {
            let reading = try XCTUnwrap(DiveStageView.reading(samples: samples, sync: try TimelineSync(offsetSeconds: 0), videoTime: 35))
            XCTAssertFalse(plan.showsTurn(at: reading), "no leftover mark")
            XCTAssertEqual(reading.depthMeters, 7, accuracy: 1e-9, "the log plays as it is")
        }
        print("[turn] A4 messages: invalid ET \(badTurn.messages) | ET ≥ declared \(notLess.messages) | unreached \(unreached.messages) | deeper \(deeper.messages)")

        // An export with these plans has no mark either.
        let sync = try TimelineSync(offsetSeconds: 0)
        for plan in [badTurn, notLess, unreached, Self.watchPlan(declared: "30", earlyTurn: "")] {
            let hud = Self.exportHUD(samples: samples, maximumDepth: 20, sync: sync, plan: plan, settings: Self.gaugeOnly(), duration: 45)
            XCTAssertTrue(Self.shownGroups(in: hud).isEmpty, "no Early Turn group: \(plan.messages)")
        }
    }

    // MARK: Round 2

    /// B1: manual 00:10 / 00:30 / 00:55, declared 30 m, real 20 m: no mark on the frame before
    /// 00:30, the mark from 00:30, in the preview and the video. The deepest node moved to
    /// 00:35: no mark at 00:30; averages 0.8 / 1.0 / 0.9 m/s.
    @MainActor
    func testB1ManualTurnFrame() throws {
        let settings = Self.gaugeOnly()
        let frame = 1.0 / 30
        for (bottom, speeds) in [(30.0, ["1.0 m/s", "0.8 m/s", "0.9 m/s"]), (35.0, ["0.8 m/s", "1.0 m/s", "0.9 m/s"])] {
            let nodes = DepthManualNodes(maximumDepth: 20, startTime: 10, bottomTime: bottom, surfaceTime: 55, declaredText: "30")
            let profile = try XCTUnwrap(nodes.profile(videoDuration: 60))
            let record = ManualRecordCache.shared.record(for: profile)
            let plan = EarlyTurnRules.manualPlan(declared: DepthEntry(nodes.declaredText), profile: profile)
            let averages = profile.averageSpeeds
            let shown = [averages.descent, averages.ascent, averages.overall].map(DiveAverageSpeeds.text)
            print("[turn] B1 nodes 10/\(Int(bottom))/55: averages \(shown)")
            XCTAssertEqual(shown, speeds)
            let hud = Self.exportHUD(samples: record.samples, maximumDepth: 20, sync: profile.sync, plan: plan,
                                     settings: settings, duration: 60)
            let groups = Self.shownGroups(in: hud)
            XCTAssertEqual(groups.count, 1)
            let range = try XCTUnwrap(groups.first)
            print("[turn] B1 nodes 10/\(Int(bottom))/55: video shows the mark \(range)")
            let renderer = HUDOverlayRenderer(root: hud)
            let beforeTurn: Double = bottom - frame
            let checks: [(Double, Bool)] = [(beforeTurn, false), (bottom, true), (bottom + 10, true), (30.0, bottom <= 30)]
            for (time, shows) in checks {
                let reading = DiveStageView.reading(samples: record.samples, sync: profile.sync, videoTime: time)
                XCTAssertEqual(plan.showsTurn(at: reading), shows, "preview at \(time) s")
                XCTAssertEqual(range.contains(time), shows, "video at \(time) s")
                let still = try XCTUnwrap(renderer.still(at: time, background: Self.black()))
                XCTAssertEqual(PixelCompare.box(still, where: Self.isYellow) != nil, shows, "video frame at \(time) s")
                let image = try Self.preview(samples: record.samples, maximumDepth: 20, sync: profile.sync, plan: plan,
                                             settings: settings, at: time)
                XCTAssertEqual(PixelCompare.box(image, where: Self.isYellow) != nil, shows, "preview frame at \(time) s")
                print("[turn] B1 bottom \(Int(bottom)) s, frame \(String(format: "%.4f", time)) s: preview \(plan.showsTurn(at: reading)), video \(range.contains(time))")
            }
        }
    }

    /// B2: the three watch sync modes: aligning moves the mark with the video, jumping and
    /// going back show and hide it at the same frames; the samples and the maximum stay.
    @MainActor
    func testB2WatchSyncModesMoveTheMark() throws {
        let samples = Self.watchSamples
        let maximum = samples.map(\.depthMeters).max()
        let plan = Self.watchPlan(declared: "30", earlyTurn: "20")
        let turn = try XCTUnwrap(plan.turnLogTime)
        let settings = Self.gaugeOnly(mirrored: true)
        var state = DiveSyncState()
        let modes: [(DiveSyncMode, Double)] = [(.smart, 0.0), (.advanced, 5.0), (.manual, -3.5), (.manual, 12.3)]
        for (mode, delay) in modes {
            state.select(mode)
            state.setDelay(delay)
            let sync = state.timelineSync
            let turnVideo = state.videoTime(forWatchTime: turn)
            let hud = Self.exportHUD(samples: samples, maximumDepth: 20, sync: sync, plan: plan, settings: settings, duration: 60)
            let range = try XCTUnwrap(Self.shownGroups(in: hud).first)
            XCTAssertEqual(range.lowerBound, turnVideo, accuracy: 1e-5, "\(mode) delay \(delay)")
            // Forward, a jump into the ascent, back before the turn, and the turn again.
            let offsets: [Double] = [-2, -0.1, 0, 8, -5, 15, -0.05]
            for time in offsets.map({ turnVideo + $0 }) {
                let reading = DiveStageView.reading(samples: samples, sync: sync, videoTime: time)
                let expected = time >= turnVideo - 1e-9 && reading != nil
                XCTAssertEqual(plan.showsTurn(at: reading), expected, "\(mode) delay \(delay), preview at \(time)")
                XCTAssertEqual(range.contains(time), expected, "\(mode) delay \(delay), video at \(time)")
            }
            print("[turn] B2 \(mode.title) delay \(delay) s: the mark from video \(String(format: "%.3f", turnVideo)) s (log \(turn) s)")
        }
        // The preview of a jumped-to frame, after going back.
        state.select(.advanced)
        state.setDelay(5)
        let sync = state.timelineSync
        let renderer = HUDOverlayRenderer(root: Self.exportHUD(samples: samples, maximumDepth: 20, sync: sync, plan: plan,
                                                               settings: settings, duration: 60))
        for time in [39.0, 10.0, 26.0, 24.0] {
            let shows = time >= 25
            let still = try XCTUnwrap(renderer.still(at: time, background: Self.black()))
            XCTAssertEqual(PixelCompare.box(still, where: Self.isYellow) != nil, shows, "video at \(time)")
            let image = try Self.preview(samples: samples, maximumDepth: 20, sync: sync, plan: plan, settings: settings, at: time)
            XCTAssertEqual(PixelCompare.box(image, where: Self.isYellow) != nil, shows, "preview at \(time)")
        }
        XCTAssertEqual(samples.map(\.depthMeters).max(), maximum, "the maximum is unchanged")
        XCTAssertEqual(Self.watchSamples.map(\.depthMeters), samples.map(\.depthMeters), "the samples are unchanged")
    }

    /// B3: short videos (watch, mirrored and scaled; manual nodes, scaled): the main preview,
    /// the floating preview and the MP4 agree before the turn, at the turn and on the way up.
    @MainActor
    func testB3PreviewFloatingAndVideoAgree() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("turn-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let size = CGSize(width: 720, height: 1280)
        let source = directory.appendingPathComponent("turn.mp4")
        try await TestVideoFactory.makeVideo(url: source, size: size, duration: 7)

        // Watch: 0–3 s down to 20 m, 3–6 s up; the video 0.5 s later; Early Turn 16 m → 2.9 s.
        let watch: [DiveSample] = Array(stride(from: 0.0, through: 6.0, by: 0.25)).enumerated().map { index, t in
            Self.shortDiveSample(index, t)
        }
        let watchPlan = Self.watchPlan(declared: "30", earlyTurn: "16", samples: watch)
        // Manual: 0.5 / 3.0 / 6.0 s, real 20 m, declared 30 m → the mark from 3.0 s.
        let profile = try XCTUnwrap(DepthManualNodes(maximumDepth: 20, startTime: 0.5, bottomTime: 3, surfaceTime: 6, declaredText: "30")
            .profile(videoDuration: 7))
        let manual = ManualRecordCache.shared.record(for: profile).samples
        let manualPlan = EarlyTurnRules.manualPlan(declared: .depth(30), profile: profile)
        let cases: [(String, [DiveSample], TimelineSync, EarlyTurnPlan, HUDSettings, Double)] = [
            ("watch", watch, DiveSyncState.timelineSync(delay: 0.5), watchPlan, Self.gaugeOnly(mirrored: true, scale: 1.2), 2.9),
            ("manual", manual, profile.sync, manualPlan, Self.gaugeOnly(scale: 0.9), 3.0)
        ]
        for (name, samples, sync, plan, settings, turnVideo) in cases {
            var exportSettings = DiveExportSettings(hudSettings: settings)
            exportSettings.turnPlan = plan
            let output = directory.appendingPathComponent("turn-\(name)-out.mp4")
            let result = try await ExportRecorder().run { progress, completion in
                DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20, sync: sync, settings: exportSettings,
                                           aspect: .original, outputURL: output, progress: progress, completion: completion)
            }
            let hud = Self.exportHUD(samples: samples, maximumDepth: 20, sync: sync, plan: plan, settings: settings, duration: 7, size: size)
            let range = try XCTUnwrap(Self.shownGroups(in: hud).first)
            XCTAssertEqual(range.lowerBound, turnVideo, accuracy: 1e-4, name)
            let renderer = HUDOverlayRenderer(root: hud)
            let floatingSize = CGSize(width: 270, height: 480)
            let moments: [(String, Double, Bool)] = [("before", turnVideo - 0.4, false), ("turn", turnVideo + 0.1, true),
                                                     ("ascent", 5.0, true)]
            for (label, time, shows) in moments {
                // MP4 frame vs the expected frame (source + HUD of that time).
                let sourceImage = try await TestVideoFactory.frame(of: source, at: time, maximumSize: CGSize(width: 4000, height: 4000))
                let exportedImage = try await TestVideoFactory.frame(of: result, at: time, maximumSize: CGSize(width: 4000, height: 4000))
                let exported = try XCTUnwrap(exportedImage.cgImage)
                let background = CIImage(cgImage: try XCTUnwrap(sourceImage.cgImage), options: [.colorSpace: NSNull()])
                let expected = try XCTUnwrap(renderer.still(at: time, background: background, colorSpace: exported.colorSpace))
                let difference = PixelCompare.meanDifference(expected, exported, size: size)
                XCTAssertLessThan(difference, 5, "\(name) \(label): MP4 vs expected")
                // The HUD alone: video renderer, main preview, floating preview.
                let still = try XCTUnwrap(renderer.still(at: time, background: Self.black()))
                let main = try Self.preview(samples: samples, maximumDepth: 20, sync: sync, plan: plan, settings: settings, at: time)
                let small = try Self.floating(samples: samples, maximumDepth: 20, sync: sync, plan: plan, settings: settings,
                                              at: time, size: floatingSize)
                let videoYellow = PixelCompare.box(still, where: Self.isYellow)
                let mainYellow = PixelCompare.box(main, where: Self.isYellow)
                let floatingYellow = PixelCompare.box(small, where: Self.isYellow)
                let mp4Yellow = PixelCompare.box(exported, where: Self.isYellow)
                XCTAssertEqual(videoYellow != nil, shows, "\(name) \(label): video HUD")
                XCTAssertEqual(mainYellow != nil, shows, "\(name) \(label): main preview")
                XCTAssertEqual(floatingYellow != nil, shows, "\(name) \(label): floating preview")
                XCTAssertEqual((mp4Yellow?.count ?? 0) > 40, shows, "\(name) \(label): MP4 frame")
                let gaugeDifference = PixelCompare.meanDifference(main, still, size: size)
                XCTAssertLessThan(gaugeDifference, 4, "\(name) \(label): main preview vs video HUD")
                if let v = videoYellow, let m = mainYellow, let f = floatingYellow {
                    XCTAssertEqual(m.center.x, v.center.x, accuracy: 6, "\(name) \(label)")
                    XCTAssertEqual(m.center.y, v.center.y, accuracy: 6, "\(name) \(label)")
                    XCTAssertEqual(f.center.x / floatingSize.width, v.center.x / size.width, accuracy: 0.015, "\(name) \(label): floating x")
                    XCTAssertEqual(f.center.y / floatingSize.height, v.center.y / size.height, accuracy: 0.015, "\(name) \(label): floating y")
                }
                let where1: String = videoYellow.map { "\($0.center)" } ?? "none"
                let where2: String = mainYellow.map { "\($0.center)" } ?? "none"
                let where3: String = floatingYellow.map { "\($0.center)" } ?? "none"
                let mp4Count: Int = mp4Yellow?.count ?? 0
                let timeText = String(format: "%.2f", time), mp4Text = String(format: "%.2f", difference)
                let hudText = String(format: "%.2f", gaugeDifference)
                print("[turn] B3 \(name) \(label) (\(timeText) s): MP4 vs expected \(mp4Text), preview vs video HUD \(hudText); yellow video \(where1), main \(where2), floating \(where3), MP4 \(mp4Count) px")
                TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: main), UIImage(cgImage: exported), height: 1280),
                                   name: "early-turn-\(name)-\(label)-preview-vs-export.png")
            }
        }
    }

    /// B4: 1.8 settings with an Early Turn value: the mirror, the layout and the real depth
    /// are kept, the old value is not applied anywhere; plans are per dive and per source.
    @MainActor
    func testB4OldSettingsAndSwitching() throws {
        let json = #"{"opacity":1,"gaugeMirrored":true,"earlyTurnDepth":8,"positions":{"depthGauge":{"x":30,"y":45}}}"#
        let decoded = try JSONDecoder().decode(HUDSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.earlyTurnDepth, 8, "an old value is still read")
        let old = decoded.mergingDefaults()
        XCTAssertNil(old.earlyTurnDepth, "…but never applied")
        XCTAssertTrue(old.gaugeMirrored, "the mirror is kept")
        XCTAssertEqual(old.positions["depthGauge"]?.x ?? 0, decoded.positions["depthGauge"]?.x ?? -1, accuracy: 1e-9, "the layout is kept")
        print("[turn] B4 old settings: mirror \(old.gaugeMirrored), gauge at \(old.positions["depthGauge"].map { "\($0.x),\($0.y)" } ?? "-"), early turn \(old.earlyTurnDepth as Any)")

        // Even the raw old value draws nothing (it is not part of the plan).
        var settings = decoded
        settings.setAllVisible(false)
        settings.visibility["depthGauge"] = true
        let samples = Self.watchSamples
        let sync = try TimelineSync(offsetSeconds: 0)
        let hud = Self.exportHUD(samples: samples, maximumDepth: 20, sync: sync, plan: .none, settings: settings, duration: 45)
        XCTAssertTrue(Self.shownGroups(in: hud).isEmpty)
        let still = try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: 30, background: Self.black()))
        let image = try Self.preview(samples: samples, maximumDepth: 20, sync: sync, plan: .none, settings: settings, at: 30)
        XCTAssertNil(PixelCompare.box(still, where: Self.isYellow))
        XCTAssertNil(PixelCompare.box(image, where: Self.isYellow))
        XCTAssertLessThan(PixelCompare.meanDifference(image, still, size: CGSize(width: 720, height: 1280)), 4)
        XCTAssertEqual(DepthGaugeGeometry(unit: 720, maximumDepth: 20).scale.limit, 20, "the scale as before")

        // Another dive (the second of a session) works its plan out from its own samples:
        // the values typed for one dive are not in another's inputs (ContentView starts empty).
        let dives = DiveSessionSplitter.dives(in: UITestSupport.sessionDiveRecord)
        XCTAssertEqual(dives.count, 3)
        let deepest = dives[DiveSessionSplitter.defaultIndex(of: dives)]
        let first = try XCTUnwrap(dives.first { $0.number == 1 })
        let typed = WatchTurnInputs(declaredText: "20", earlyTurnText: "10")
        let onDeepest = EarlyTurnRules.watchPlan(typed, samples: deepest.record.samples)
        XCTAssertEqual(onDeepest.turnDepth, 10, "15 m dive reaches 10 m")
        let onFirst = EarlyTurnRules.watchPlan(WatchTurnInputs(), samples: first.record.samples)
        XCTAssertEqual(onFirst, EarlyTurnPlan.none, "a new dive starts empty")
        XCTAssertNil(EarlyTurnRules.watchPlan(typed, samples: first.record.samples).turnDepth, "and 10 m is beyond its 8 m anyway")
        // The manual nodes have their own declared depth; the watch fields are not used there.
        let nodes = DepthManualNodes(maximumDepth: 20, startTime: 10, bottomTime: 30, surfaceTime: 55)
        XCTAssertEqual(nodes.declaredText, "", "manual nodes start without a declared depth")
        XCTAssertEqual(EarlyTurnRules.manualPlan(declared: DepthEntry(nodes.declaredText), profile: nodes.profile(videoDuration: 60)), EarlyTurnPlan.none)
        // Segment statistics come from the real depth only.
        let profile = try XCTUnwrap(DepthManualNodes(maximumDepth: 20, startTime: 10, bottomTime: 30, surfaceTime: 55, declaredText: "30")
            .profile(videoDuration: 60))
        XCTAssertEqual(profile.averageSpeeds, DiveAverageSpeeds(depth: 20, start: 10, bottom: 30, surface: 55))
        XCTAssertEqual(ManualRecordCache.shared.record(for: profile).maximumDepthMeters, 20)
    }
}
