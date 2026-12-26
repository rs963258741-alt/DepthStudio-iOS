import XCTest
import AVFoundation
import CoreImage
import SwiftUI
@testable import DepthStudio

/// 1.9 second round (integration): the three V2 items together — a stretched chart, the
/// Early Turn, 「出水後隱藏所有數據」 and the Reels guide — in 1080p and 4K exports (GPU and
/// the CPU drawing used in the background), the preview against the exported frames, the
/// original sound and timing, and old and new settings reopened. "[v2]" lines are report data.
final class Version19IntegrationTests: XCTestCase {
    private let work = FileManager.default.temporaryDirectory
        .appendingPathComponent("v19-integration-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        ExportRenderPolicy.shared.forceCPU(false)
        try? FileManager.default.removeItem(at: work)
        super.tearDown()
    }

    /// Log 0…1.9 s: down to 12 m at 0.8 s, up, at 0.4 m from 1.4 s to the end of the log.
    private var samples: [DiveSample] {
        (0...19).map { i in
            let t = Double(i) / 10
            let depth: Double
            switch i {
            case 0...1: depth = 0
            case 2...8: depth = 12 * Double(i - 1) / 7
            case 9...13: depth = 12 - 11.6 * Double(i - 8) / 6
            default: depth = 0.4 - 0.02 * Double(i - 14)
            }
            return DiveSample(id: i, elapsedSeconds: t, depthMeters: depth, temperatureCelsius: 27.5)
        }
    }

    private func filled(_ image: UIImage, size: CGSize) -> CIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let source = CIImage(cgImage: cgImage, options: [.colorSpace: NSNull()])
        let scale = max(size.width / source.extent.width, size.height / source.extent.height)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return scaled.transformed(by: CGAffineTransform(translationX: (size.width - scaled.extent.width) / 2,
                                                        y: (size.height - scaled.extent.height) / 2))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private struct Tracks {
        let videoStart: Double, videoDuration: Double, audioDuration: Double?, frameRate: Float, size: CGSize
    }

    private func tracks(_ url: URL) async throws -> Tracks {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(videoTracks.first)
        let range = try await video.load(.timeRange)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var audioRange: CMTimeRange?
        if let audio = audioTracks.first { audioRange = try await audio.load(.timeRange) }
        let natural = try await video.load(.naturalSize)
        let rate = try await video.load(.nominalFrameRate)
        return Tracks(videoStart: range.start.seconds, videoDuration: range.duration.seconds,
                      audioDuration: audioRange?.duration.seconds, frameRate: rate, size: natural)
    }

    /// One frame of the stage preview (the editing stage with the Reels guide off, like the
    /// floating preview), as the user sees it at `time`.
    @MainActor
    private func preview(_ settings: HUDSettings, reading: DiveReading?, plan: EarlyTurnPlan, hidden: Bool,
                         background: UIImage, size: CGSize) -> UIImage? {
        PreviewRenderer.image(
            Color.black
                .overlay(Image(uiImage: background).resizable().scaledToFill())
                .clipped()
                .overlay(DiveHUDOverlay(reading: reading, samples: samples, maximumDepth: 12, deviceName: "ATMOS",
                                        settings: .constant(settings), selectedItem: .constant(""), isEditing: false,
                                        turnPlan: plan, hidesAll: hidden)),
            size: size)
    }

    /// 1080p (GPU and CPU) and 4K (GPU): before the surfacing the frame is the expected HUD
    /// (stretched chart, Early Turn mark), from the surfacing frame on it is the bare video
    /// (no HUD, no Reels guide, no outline); the preview shows the same; sound and timing stay.
    @MainActor
    func testCombinedItemsIn1080pAnd4KExportsOnGPUAndCPU() async throws {
        var hud = HUDSettings()
        hud.transforms["profileBlock"] = HUDTransform(scale: 1, rotation: 0, width: 1.0, height: 0.10)
        hud.positions["profileBlock"] = HUDPoint(x: 50, y: 84)
        hud.hidesAfterSurfacing = true
        hud.showsReelsSafeArea = true   // an editing aid: must never reach the video
        let samples = samples
        let sync = try TimelineSync(offsetSeconds: -0.1)   // delay 0.1 s: video = log + 0.1
        let surfacing = try XCTUnwrap(DiveSurfacing.videoTime(samples: samples, sync: sync))
        XCTAssertEqual(surfacing, 1.5, accuracy: 1e-9, "log 1.4 s + delay 0.1 s")
        let plan = EarlyTurnRules.watchPlan(WatchTurnInputs(declaredText: "20", earlyTurnText: "10"), samples: samples)
        XCTAssertNotNil(plan.turnLogTime, "the Early Turn mark shows from 10 m")
        var settings = DiveExportSettings(hudSettings: hud, deviceName: "ATMOS")
        settings.turnPlan = plan
        settings.hideHUDFrom = surfacing

        let before = 44.0 / 30, at = 45.0 / 30, turn = 1.0
        for (label, size, cpu) in [("1080p-gpu", CGSize(width: 1080, height: 1920), false),
                                   ("1080p-cpu", CGSize(width: 1080, height: 1920), true),
                                   ("4k-gpu", CGSize(width: 2160, height: 3840), false)] {
            let source = work.appendingPathComponent("source-\(label).mov")
            try await TestVideoFactory.makeMovie(url: source, size: size, duration: 2.0,
                                                 frameDuration: CMTime(value: 1, timescale: 30), audioDuration: 2.12)
            ExportRenderPolicy.shared.forceCPU(cpu)
            let started = Date()
            let output = work.appendingPathComponent("export-\(label).mp4")
            let result = try await ExportRecorder().run { progress, completion in
                DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 12, sync: sync,
                                           settings: settings, aspect: .original, outputURL: output,
                                           progress: progress, completion: completion)
            }
            ExportRenderPolicy.shared.forceCPU(false)
            let seconds = Date().timeIntervalSince(started)

            // Sound and timing: the same video and audio tracks as the source.
            let src = try await tracks(source), out = try await tracks(result)
            print("[v2] \(label): export \(String(format: "%.1f", seconds)) s, \(Int(out.size.width))×\(Int(out.size.height)) \(out.frameRate) fps, video \(out.videoStart)+\(out.videoDuration) s (source \(src.videoStart)+\(src.videoDuration)), audio \(out.audioDuration ?? -1) s (source \(src.audioDuration ?? -1))")
            XCTAssertEqual(out.size, size)
            XCTAssertEqual(Double(out.frameRate), 30, accuracy: 0.1)
            XCTAssertEqual(out.videoStart, src.videoStart, accuracy: 1.0 / 60, "\(label): the video starts as before")
            // Every frame kept; as in 1.8.3 the export spans the whole source (here the audio is
            // 0.12 s longer, so the last frame is held until it ends: HighFrameRateExportTests).
            let whole = max(src.videoDuration, src.audioDuration ?? 0)
            XCTAssertGreaterThanOrEqual(out.videoDuration, src.videoDuration - 1.0 / 60, "\(label): every frame kept")
            XCTAssertLessThanOrEqual(out.videoDuration, whole + 1.0 / 30 + 0.001, "\(label): no longer than the source")
            XCTAssertEqual(try XCTUnwrap(out.audioDuration), try XCTUnwrap(src.audioDuration), accuracy: 0.05,
                           "\(label): the original sound is kept whole")

            let renderer = HUDOverlayRenderer(root: DiveVideoExporter().makeHUDLayer(
                size: size, samples: samples, maximumDepth: 12, videoDuration: 2.0, sync: sync, settings: settings))
            let compare = CGSize(width: 360, height: 640)
            let full = CGSize(width: 4000, height: 4000)
            for time in [turn, before, at] {
                let exportedImage = try await TestVideoFactory.frame(of: result, at: time, maximumSize: full)
                let exported = try XCTUnwrap(exportedImage.cgImage)
                let backgroundImage = try await TestVideoFactory.frame(of: source, at: time, maximumSize: full)
                let background = try XCTUnwrap(filled(backgroundImage, size: size))
                let expected = try XCTUnwrap(renderer.still(at: time, background: background, colorSpace: exported.colorSpace))
                let bare = try XCTUnwrap(renderer.still(at: 99, background: background, colorSpace: exported.colorSpace))
                let vsExpected = PixelCompare.meanDifference(expected, exported, size: compare)
                let vsBare = PixelCompare.meanDifference(bare, exported, size: compare)
                // The Reels mask would darken the top band; nothing is drawn there.
                let topBand = PixelCompare.meanDifference(bare, exported, size: compare,
                                                          region: CGRect(x: 0.3, y: 0, width: 0.4, height: 0.07))
                let reading = DiveStageView.reading(samples: samples, sync: sync, videoTime: time)
                let hidden = DiveSurfacing.hides(at: time, from: surfacing)
                let shown = try XCTUnwrap(preview(hud, reading: reading, plan: plan, hidden: hidden,
                                                  background: backgroundImage, size: compare))
                let vsPreview = PixelCompare.meanDifference(try XCTUnwrap(shown.cgImage), exported, size: compare)
                let name = String(format: "%.3f", time)
                print("[v2] \(label) \(name) s: hidden \(hidden), export vs expected \(vsExpected), vs bare video \(vsBare), top band \(topBand), vs preview \(vsPreview)")
                TestArtifacts.save(TestArtifacts.sideBySide(shown, exportedImage, height: 960),
                                   name: "v19-integration-\(label)-\(name)s-preview-vs-export.png")
                XCTAssertLessThan(vsExpected, 5, "\(label) \(name) s: the frame the HUD renderer expects")
                XCTAssertLessThan(vsPreview, 12, "\(label) \(name) s: preview and export match")
                XCTAssertLessThan(topBand, 1.5, "\(label) \(name) s: no Reels guide or mask in the video")
                if hidden {
                    XCTAssertLessThan(vsBare, 1.5, "\(label) \(name) s: nothing of the HUD from the surfacing frame")
                } else {
                    XCTAssertGreaterThan(vsBare, 1.5, "\(label) \(name) s: the HUD is in the frame before the surfacing")
                }
            }
            XCTAssertEqual(renderer.visibleItemCount(at: at), 0)
            XCTAssertGreaterThan(renderer.visibleItemCount(at: before), 0)
        }
    }

    /// Old (1.8.3) and new (1.9) settings saved by the app open with the same layout; the
    /// stretched chart, the switches and the presets come back after reopening.
    func testOldAndNewSettingsReopen() throws {
        let saved = UserDefaults.standard.data(forKey: HUDSettings.storageKey)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: HUDSettings.storageKey) }
            else { UserDefaults.standard.removeObject(forKey: HUDSettings.storageKey) }
        }
        // 1.8.3: no width or height, no new switches.
        var old = HUDSettings()
        old.transforms["profileBlock"] = HUDTransform(scale: 1.25, rotation: 0)
        old.positions["profileBlock"] = HUDPoint(x: 48, y: 87)
        old.gaugeMirrored = true
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        json.removeValue(forKey: "hidesAfterSurfacing")
        json.removeValue(forKey: "showsReelsSafeArea")
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: json), forKey: HUDSettings.storageKey)
        let reopenedOld = HUDSettings.load()
        XCTAssertEqual(reopenedOld.transforms["profileBlock"], old.transforms["profileBlock"])
        XCTAssertEqual(reopenedOld.positions["profileBlock"], old.positions["profileBlock"])
        XCTAssertTrue(reopenedOld.gaugeMirrored)
        XCTAssertFalse(reopenedOld.hidesAfterSurfacing)
        XCTAssertFalse(reopenedOld.showsReelsSafeArea)
        // The old chart is drawn exactly as 1.8.3 drew it (box 0.91 × 0.18, its 大小 once).
        let size = CGSize(width: 1080, height: 1920)
        let sync = try TimelineSync(offsetSeconds: 0)
        func chartStill(_ settings: HUDSettings) throws -> CGImage {
            var only = settings
            only.setAllVisible(false)
            only.visibility["profileBlock"] = true
            let layer = DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 12, videoDuration: 2,
                                                         sync: sync, settings: DiveExportSettings(hudSettings: only))
            return try XCTUnwrap(HUDOverlayRenderer(root: layer).still(at: 1.0))
        }
        var explicitDefault = old
        explicitDefault.transforms["profileBlock"]?.width = DepthProfileBox.defaultWidth
        explicitDefault.transforms["profileBlock"]?.height = DepthProfileBox.defaultHeight
        let difference = PixelCompare.meanDifference(try chartStill(reopenedOld), try chartStill(explicitDefault), size: CGSize(width: 540, height: 960))
        print("[v2] old settings reopened: chart vs the default box drawn explicitly \(difference)")
        XCTAssertEqual(difference, 0, accuracy: 0.001, "the old layout is unchanged")

        // 1.9: the stretched chart and both switches survive save and reopen.
        var new = reopenedOld
        new.transforms["profileBlock"] = HUDTransform(scale: 1.1, rotation: 15, width: 1.2, height: 0.12)
        new.hidesAfterSurfacing = true
        new.showsReelsSafeArea = true
        new.save()
        let reopenedNew = HUDSettings.load()
        XCTAssertEqual(reopenedNew.transforms["profileBlock"], new.transforms["profileBlock"])
        XCTAssertTrue(reopenedNew.hidesAfterSurfacing)
        XCTAssertTrue(reopenedNew.showsReelsSafeArea)
        // The pool settings get the Reels switch only (off for old settings).
        let pool = try JSONDecoder().decode(PoolHUDSettings.self, from: JSONEncoder().encode(PoolHUDSettings()))
        XCTAssertFalse(pool.showsReelsSafeArea)
    }
}
