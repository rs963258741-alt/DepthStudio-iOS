import XCTest
import AVFoundation
import CoreImage
import SwiftUI
@testable import DepthStudio

/// 1.9 (2026-12-24 V2 brief): the depth chart's own width and height, 「出水後隱藏所有數據」 and
/// the Reels safe area. Lines starting with "[v2]" are the data records of the delivery report.
final class Version19Tests: XCTestCase {
    private let workDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("v19-tests-\(UUID().uuidString)", isDirectory: true)

    override func tearDown() {
        ExportRenderPolicy.shared.forceCPU(false)
        try? FileManager.default.removeItem(at: workDirectory)
        super.tearDown()
    }

    // MARK: 01 Chart width and height

    /// The brief's example: 300 × 180 → right edge to 450 × 180 → top edge to 450 × 100 →
    /// a corner × 1.2 = 540 × 120; and the layout survives saving and loading.
    func testBriefExampleEdgesThenCornerAndSaveReload() throws {
        let frame = CGSize(width: 600, height: 1000)
        var settings = HUDSettings()
        settings.fontScale = 1
        settings.transforms["profileBlock"] = HUDTransform(scale: 1, rotation: 0, width: 300.0 / 600, height: 180.0 / 1000)
        settings.positions["profileBlock"] = HUDPoint(x: 50, y: 50)

        func shown(_ s: HUDSettings) -> CGSize {
            DepthProfileResize(frame: frame, fontScale: s.fontScale, start: s.transforms["profileBlock"]!,
                               startPoint: s.positions["profileBlock"]!).startShownSize
        }
        func drag(_ handle: HUDResizeHandle, _ translation: CGSize) {
            let resize = DepthProfileResize(frame: frame, fontScale: settings.fontScale, start: settings.transforms["profileBlock"]!,
                                            startPoint: settings.positions["profileBlock"]!)
            let result = resize.apply(handle, translation: translation)
            settings.transforms["profileBlock"] = result.transform
            settings.positions["profileBlock"] = result.point
        }
        func leftEdge(_ s: HUDSettings) -> CGFloat { frame.width * CGFloat(s.positions["profileBlock"]!.x / 100) - shown(s).width / 2 }
        func bottomEdge(_ s: HUDSettings) -> CGFloat { frame.height * CGFloat(s.positions["profileBlock"]!.y / 100) + shown(s).height / 2 }

        XCTAssertEqual(shown(settings).width, 300, accuracy: 0.001)
        XCTAssertEqual(shown(settings).height, 180, accuracy: 0.001)
        let left = leftEdge(settings), bottom = bottomEdge(settings)

        drag(.right, CGSize(width: 150, height: 0))
        XCTAssertEqual(shown(settings).width, 450, accuracy: 0.001)
        XCTAssertEqual(shown(settings).height, 180, accuracy: 0.001)
        XCTAssertEqual(leftEdge(settings), left, accuracy: 0.001, "the left edge stays")

        drag(.top, CGSize(width: 0, height: 80))
        XCTAssertEqual(shown(settings).width, 450, accuracy: 0.001)
        XCTAssertEqual(shown(settings).height, 100, accuracy: 0.001)
        XCTAssertEqual(bottomEdge(settings), bottom, accuracy: 0.001, "the bottom edge stays")

        // Bottom-right corner moved along the diagonal by 20 %.
        drag(.bottomRight, CGSize(width: 90, height: 20))
        XCTAssertEqual(shown(settings).width, 540, accuracy: 0.01)
        XCTAssertEqual(shown(settings).height, 120, accuracy: 0.01)
        XCTAssertEqual(settings.transforms["profileBlock"]!.scale, 1.2, accuracy: 1e-9)
        print("[v2] brief example: 300×180 → 450×180 → 450×100 → corner ×1.2 = \(shown(settings))")

        // Save and reopen.
        let data = try JSONEncoder().encode(settings)
        let reloaded = try JSONDecoder().decode(HUDSettings.self, from: data).mergingDefaults()
        XCTAssertEqual(reloaded.transforms["profileBlock"], settings.transforms["profileBlock"])
        XCTAssertEqual(reloaded.positions["profileBlock"], settings.positions["profileBlock"])
        XCTAssertEqual(shown(reloaded).width, 540, accuracy: 0.01)
        XCTAssertEqual(shown(reloaded).height, 120, accuracy: 0.01)
    }

    /// Edges work in the chart's own axes after a rotation, never cross the opposite side,
    /// and corners keep the ratio within the 30–300 % scale.
    func testResizeFollowsTheChartsOwnAxesAndLimits() {
        // Rotated 90°: the chart's right edge points down on screen.
        let rotated = HUDResize.resize(.right, size: CGSize(width: 300, height: 100), rotationDegrees: 90,
                                       translation: CGSize(width: 0, height: 50),
                                       minimumSize: CGSize(width: 10, height: 10), maximumSize: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(rotated.size.width, 350, accuracy: 1e-6)
        XCTAssertEqual(rotated.size.height, 100, accuracy: 1e-6)
        XCTAssertEqual(rotated.centerShift.dx, 0, accuracy: 1e-6)
        XCTAssertEqual(rotated.centerShift.dy, 25, accuracy: 1e-6, "the centre moves half the drag along the chart's axis")
        // A sideways drag does nothing to the width of a rotated chart.
        let sideways = HUDResize.resize(.right, size: CGSize(width: 300, height: 100), rotationDegrees: 90,
                                        translation: CGSize(width: 80, height: 0),
                                        minimumSize: CGSize(width: 10, height: 10), maximumSize: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(sideways.size.width, 300, accuracy: 1e-6)

        // Past the opposite side: the minimum, no flip.
        let frame = CGSize(width: 1080, height: 1920)
        let start = HUDTransform(scale: 1, rotation: 30)
        let resize = DepthProfileResize(frame: frame, fontScale: 0.9, start: start, startPoint: HUDPoint(x: 50, y: 89))
        let crushed = resize.apply(.left, translation: CGSize(width: 5000, height: 0)).transform
        XCTAssertEqual(crushed.width!, DepthProfileBox.widthRange.lowerBound, accuracy: 1e-9)
        let flattened = resize.apply(.bottom, translation: CGSize(width: 0, height: -5000)).transform
        XCTAssertEqual(flattened.height!, DepthProfileBox.heightRange.lowerBound, accuracy: 1e-9)
        XCTAssertGreaterThan(DepthProfileBox.size(for: flattened, in: frame).height, 0)
        // Corners: the ratio stays, the scale stays within 30–300 %.
        let corner = resize.apply(.topLeft, translation: CGSize(width: 4000, height: 4000)).transform
        XCTAssertEqual(corner.scale, 0.3, accuracy: 1e-9)
        XCTAssertNil(corner.width)
        XCTAssertNil(corner.height)
        let big = resize.apply(.bottomRight, translation: CGSize(width: 9000, height: 9000)).transform
        XCTAssertEqual(big.scale, 3.0, accuracy: 1e-9)
        // Wide enough to cover the whole bottom of the frame.
        let wide = resize.apply(.right, translation: CGSize(width: 2000 * cos(CGFloat.pi / 6), height: 2000 * sin(CGFloat.pi / 6))).transform
        XCTAssertGreaterThan(DepthProfileBox.size(for: wide, in: frame).width * 0.9, frame.width)
    }

    /// Settings and presets of 1.8.3 have no width or height: the chart keeps its old size
    /// with the old 大小 applied once; the default box is the 1.x layout exactly.
    func testOldSettingsKeepTheChartAndItsScale() throws {
        var old = HUDSettings()
        old.transforms["profileBlock"] = HUDTransform(scale: 1.4, rotation: 10)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        json.removeValue(forKey: "hidesAfterSurfacing")
        json.removeValue(forKey: "showsReelsSafeArea")
        let legacy = try JSONSerialization.data(withJSONObject: json)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("\"width\""), "1.8.3 data has no width")
        let decoded = try JSONDecoder().decode(HUDSettings.self, from: legacy).mergingDefaults()
        XCTAssertFalse(decoded.hidesAfterSurfacing, "new switch off for old settings")
        XCTAssertFalse(decoded.showsReelsSafeArea)
        let transform = try XCTUnwrap(decoded.transforms["profileBlock"])
        XCTAssertEqual(transform.scale, 1.4)
        XCTAssertNil(transform.width)
        let frame = CGSize(width: 2160, height: 3840)
        let box = DepthProfileBox.size(for: transform, in: frame)
        XCTAssertEqual(box.width, frame.width * 0.91, accuracy: 1e-6)
        XCTAssertEqual(box.height, frame.height * 0.18, accuracy: 1e-6)
        print("[v2] old settings: chart box \(box) × 大小 \(transform.scale) (not applied twice)")

        // The default box draws exactly the 1.x geometry.
        let samples = (0...10).map { DiveSample(id: $0, elapsedSeconds: Double($0), depthMeters: Double($0 % 6), temperatureCelsius: nil) }
        let chart = DepthProfileGeometry(samples: samples, maximumDepth: 5, size: box, unit: 2160,
                                         reference: DepthProfileBox.reference(in: frame))
        XCTAssertEqual(chart.plot.minX, box.width * 0.135, accuracy: 1e-6)
        XCTAssertEqual(chart.plot.width, box.width * 0.84, accuracy: 1e-6)
        XCTAssertEqual(chart.plot.minY, box.height * 0.06, accuracy: 1e-6)
        XCTAssertEqual(chart.plot.height, box.height * 0.70, accuracy: 1e-6)
        XCTAssertEqual(chart.timeLabelY, box.height * 0.91, accuracy: 1e-6)

        // Presets keep the width and height; an old preset has none (original size).
        var stretched = HUDSettings()
        stretched.transforms["profileBlock"] = HUDTransform(scale: 1, rotation: 0, width: 1.0, height: 0.12)
        let store = try XCTUnwrap(UserDefaults(suiteName: "v19-\(UUID().uuidString)"))
        stretched.savePreset(2, in: store)
        var applied = HUDSettings()
        XCTAssertTrue(applied.applyPreset(2, using: store))
        XCTAssertEqual(applied.transforms["profileBlock"]?.width, 1.0)
        XCTAssertEqual(applied.transforms["profileBlock"]?.height, 0.12)
        // Other fields never keep a width or height; out-of-range values are clamped.
        var odd = HUDSettings()
        odd.transforms["depthValue"] = HUDTransform(scale: 1, rotation: 0, width: 2, height: 2)
        odd.transforms["profileBlock"] = HUDTransform(scale: 1, rotation: 0, width: 99, height: 0.0001)
        let cleaned = odd.mergingDefaults()
        XCTAssertNil(cleaned.transforms["depthValue"]?.width)
        XCTAssertEqual(cleaned.transforms["profileBlock"]?.width, DepthProfileBox.widthRange.upperBound)
        XCTAssertEqual(cleaned.transforms["profileBlock"]?.height, DepthProfileBox.heightRange.lowerBound)
    }

    private var depthSamples: [DiveSample] {
        (0...12).map { index in
            let t = 0.5 + Double(index) * 0.25
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: 12 * sin(.pi * (t - 0.5) / 3),
                              temperatureCelsius: 28.5 - Double(index) * 0.1)
        }
    }

    private func source() async throws -> URL {
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let url = workDirectory.appendingPathComponent("source-portrait.mp4")
        if !FileManager.default.fileExists(atPath: url.path) {
            try await TestVideoFactory.makeVideo(url: url, size: CGSize(width: 720, height: 1280), duration: 4)
        }
        return url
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

    /// A stretched (and a rotated, squashed) chart: the preview and the 4K export show the
    /// same box; the drawn chart grows by exactly the box change (labels keep their size).
    @MainActor
    func testStretchedChartPreviewMatchesExportAndKeepsTextSize() async throws {
        let video = try await source()
        let background = try await TestVideoFactory.frame(of: video, at: 2.0)
        let samples = depthSamples
        let sync = try TimelineSync(offsetSeconds: 0)
        let reading = DiveStageView.reading(samples: samples, sync: sync, videoTime: 2.0)

        var wide = HUDSettings()
        wide.transforms["profileBlock"] = HUDTransform(scale: 1, rotation: 0, width: 1.08, height: 0.11)
        wide.positions["profileBlock"] = HUDPoint(x: 50, y: 88)
        var rotated = HUDSettings()
        rotated.transforms["profileBlock"] = HUDTransform(scale: 0.8, rotation: 90, width: 0.7, height: 0.3)
        rotated.positions["profileBlock"] = HUDPoint(x: 30, y: 50)

        for (name, settings) in [("wide", wide), ("rotated", rotated)] {
            for (aspect, stage) in [(OutputAspect.vertical916, CGSize(width: 360, height: 640)),
                                    (OutputAspect.landscape169, CGSize(width: 640, height: 360))] {
                let renderSize = ExportSizing.renderSize(aspect: aspect.ratio(source: 9.0 / 16.0),
                                                         sourceSize: CGSize(width: 2160, height: 3840))
                let hud = DiveVideoExporter().makeHUDLayer(size: renderSize, samples: samples, maximumDepth: 12, videoDuration: 4,
                                                           sync: sync, settings: DiveExportSettings(hudSettings: settings, deviceName: "ATMOS"))
                let exported = try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: 2.0, background: filled(background, size: renderSize)))
                let preview = try XCTUnwrap(PreviewRenderer.image(
                    Color.black
                        .overlay(Image(uiImage: background).resizable().scaledToFill())
                        .clipped()
                        .overlay(DiveHUDOverlay(reading: reading, samples: samples, maximumDepth: 12, deviceName: "ATMOS",
                                                settings: .constant(settings), selectedItem: .constant(""), isEditing: false)),
                    size: stage))
                TestArtifacts.save(TestArtifacts.sideBySide(preview, UIImage(cgImage: exported), height: aspect == .landscape169 ? 540 : 960),
                                   name: "v19-chart-\(name)-\(aspect.rawValue)-preview-vs-export.png")
                let difference = PixelCompare.meanDifference(try XCTUnwrap(preview.cgImage), exported, size: stage)
                print("[v2] chart \(name) \(aspect.rawValue) 4K preview vs export difference \(difference)")
                XCTAssertLessThan(difference, 12, "\(name) \(aspect.rawValue): preview and export show the same chart")
            }
        }

        // Only the chart, on transparent: the stretched chart is wider by the box change.
        let size = CGSize(width: 1080, height: 1920)
        func chartBox(_ transform: HUDTransform) throws -> CGRect {
            var settings = HUDSettings()
            settings.setAllVisible(false)
            settings.visibility["profileBlock"] = true
            settings.transforms["profileBlock"] = transform
            settings.positions["profileBlock"] = HUDPoint(x: 50, y: 60)
            let hud = DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 12, videoDuration: 4,
                                                       sync: sync, settings: DiveExportSettings(hudSettings: settings))
            let still = try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: 2.0))
            return try XCTUnwrap(PixelCompare.box(still) { _, _, _, a in a > 60 }).rect
        }
        let normal = try chartBox(HUDTransform())
        let stretched = try chartBox(HUDTransform(scale: 1, rotation: 0, width: 0.91 * 1.2, height: 0.18 * 0.6))
        let k = CGFloat(HUDSettings().fontScale)
        let expectedWidth = size.width * 0.91 * 0.2 * k
        let expectedHeight = size.height * 0.18 * 0.4 * k
        print("[v2] drawn chart \(normal.size) → \(stretched.size); box change \(expectedWidth) × −\(expectedHeight)")
        XCTAssertEqual(stretched.width - normal.width, expectedWidth, accuracy: 6, "wider by the box change only")
        XCTAssertEqual(normal.height - stretched.height, expectedHeight, accuracy: 6, "lower by the box change only")
    }

    // MARK: 02 Hide after surfacing

    private func sample(_ id: Int, _ t: Double, _ depth: Double) -> DiveSample {
        DiveSample(id: id, elapsedSeconds: t, depthMeters: depth, temperatureCelsius: nil)
    }

    func testSurfacingOfTheSelectedDive() throws {
        // Surface at the start, down to 20 m, up, a 0.4 m spike at 50 s, back at 0.5 m from 60 s.
        var points: [(Double, Double)] = [(0, 0), (5, 0.2), (10, 0.1), (15, 3), (25, 20), (30, 20), (45, 3), (49, 1)]
        points += [(50, 0.4), (50.5, 1.0), (55, 0.8), (60, 0.5), (61, 0.3), (62, 0)]
        let dive = points.enumerated().map { sample($0.offset, $0.element.0, $0.element.1) }
        XCTAssertEqual(DiveSurfacing.logTime(samples: dive), 60, "the 0.4 m spike lasts under 1 s; the start's surface is ignored")
        XCTAssertEqual(DiveSurfacing.logTime(samples: dive.shuffled()), 60, "order does not matter")

        // A dive cut from a session ends with its first surface sample (the dive split).
        let cut = [sample(0, 0, 0.3), sample(1, 1, 2), sample(2, 8, 12), sample(3, 15, 2), sample(4, 16, 0.4)]
        XCTAssertEqual(DiveSurfacing.logTime(samples: cut), 16)

        // A gap is not filled with zeros: one shallow sample, then deeper after a 10 s gap.
        let gap = [sample(0, 0, 0), sample(1, 5, 10), sample(2, 9, 0.4), sample(3, 19, 2), sample(4, 25, 0.2), sample(5, 26.2, 0.1)]
        XCTAssertEqual(DiveSurfacing.logTime(samples: gap), 25)

        // No reliable end: the log ends under water, or there is no real descent.
        XCTAssertNil(DiveSurfacing.logTime(samples: [sample(0, 0, 0), sample(1, 10, 15), sample(2, 20, 4)]))
        XCTAssertNil(DiveSurfacing.logTime(samples: [sample(0, 0, 0), sample(1, 4, 1.0), sample(2, 8, 0)]))
        XCTAssertNil(DiveSurfacing.logTime(samples: []))
        // The turn and the Early Turn happen at depth: no surface there.
        let early = [sample(0, 0, 0), sample(1, 10, 18), sample(2, 11, 18), sample(3, 20, 6), sample(4, 30, 0), sample(5, 31, 0)]
        XCTAssertEqual(DiveSurfacing.logTime(samples: early), 30)

        // Video time through the sync of every mode (data time = video time − delay).
        let smart = try TimelineSync(offsetSeconds: -12)     // delay 12 s
        XCTAssertEqual(DiveSurfacing.videoTime(samples: dive, sync: smart)!, 72, accuracy: 1e-9)
        let manualSync = try TimelineSync(offsetSeconds: 3.5) // delay −3.5 s
        XCTAssertEqual(DiveSurfacing.videoTime(samples: dive, sync: manualSync)!, 56.5, accuracy: 1e-9)
        let twoPoints = try TimelineSync(first: SyncAnchor(videoSeconds: 10, watchSeconds: 0),
                                         second: SyncAnchor(videoSeconds: 110, watchSeconds: 102))
        let video = try XCTUnwrap(DiveSurfacing.videoTime(samples: dive, sync: twoPoints))
        XCTAssertEqual(twoPoints.watchTime(forVideoTime: video), 60, accuracy: 1e-9, "inverse of the sync")
        print("[v2] surfacing: log 60 s → video 72.000 (delay 12) / 56.500 (delay −3.5) / \(DiveSurfacing.clock(video)) (two points)")

        // The brief's frames: 30 fps, surfacing at 01:12.000.
        XCTAssertFalse(DiveSurfacing.hides(at: 2159.0 / 30, from: 72))
        XCTAssertTrue(DiveSurfacing.hides(at: 2160.0 / 30, from: 72))
        XCTAssertFalse(DiveSurfacing.hides(at: 70, from: 72), "back to 01:10 shows the HUD again")
        XCTAssertFalse(DiveSurfacing.hides(at: 80, from: nil), "switch off: as before")
        XCTAssertEqual(DiveSurfacing.clock(72), "01:12.000")
        XCTAssertEqual(DiveSurfacing.clock(71.967), "01:11.967")

        // Manual nodes: their 「回到水面」 node.
        let manual = try XCTUnwrap(DepthManualNodes(maximumDepth: 20, startTime: 10, bottomTime: 40, surfaceTime: 72)
            .profile(videoDuration: 90))
        XCTAssertEqual(manual.surfaceTime, 72)
    }

    func testRendererHidesTheWholeHUDFromTheSurfacing() throws {
        let size = CGSize(width: 1080, height: 1920)
        let samples = (0...80).map {
            DiveSample(id: $0, elapsedSeconds: Double($0), depthMeters: 20 * sin(.pi * Double($0) / 80), temperatureCelsius: 28)
        }
        var settings = DiveExportSettings(hudSettings: HUDSettings())
        settings.hideHUDFrom = 72
        let sync = try TimelineSync(offsetSeconds: 0)
        let hud = DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 20, videoDuration: 90,
                                                   sync: sync, settings: settings)
        let renderer = HUDOverlayRenderer(root: hud)
        let shown = HUDItemDefinition.all.filter { HUDSettings().visibility[$0.id] ?? true }
        let all = shown.count
        let live = shown.filter { HUDItemDefinition.liveIDs.contains($0.id) }.count
        XCTAssertEqual(renderer.visibleItemCount(at: 2159.0 / 30), all, "01:11.967 shows every checked field")
        XCTAssertEqual(renderer.visibleItemCount(at: 72), 0, "01:12.000 shows nothing")
        XCTAssertEqual(renderer.visibleItemCount(at: 70), all, "01:10 shows them again")
        XCTAssertTrue(renderer.overlay(at: 72.5).extent.isEmpty)
        XCTAssertFalse(renderer.overlay(at: 71.9).extent.isEmpty)
        // Switch off: the HUD of 1.8.3.
        let off = HUDOverlayRenderer(root: DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 20, videoDuration: 90,
                                                                            sync: sync, settings: DiveExportSettings(hudSettings: HUDSettings())))
        XCTAssertNil(off.hiddenFrom)
        XCTAssertEqual(off.visibleItemCount(at: 75), all, "switch off: shown after 01:12 too")
        XCTAssertEqual(off.visibleItemCount(at: 85), all - live,
                       "after the dive only the live values go, as before")
    }

    /// A real export (30 fps): the frame before the surfacing has the HUD, the surfacing frame
    /// is the bare video; the same with the CPU renderer used in the background.
    func testExportedFramesHideFromTheSurfacingFrameOnGPUAndCPU() async throws {
        let video = try await source()
        let samples = depthSamples
        let sync = try TimelineSync(offsetSeconds: 0)
        var exportSettings = DiveExportSettings(hudSettings: HUDSettings(), deviceName: "ATMOS")
        exportSettings.hideHUDFrom = 2.0
        let before = 59.0 / 30, at = 60.0 / 30
        for cpu in [false, true] {
            ExportRenderPolicy.shared.forceCPU(cpu)
            let output = workDirectory.appendingPathComponent("hide-\(cpu ? "cpu" : "gpu").mp4")
            let result = try await ExportRecorder().run { progress, completion in
                DiveVideoExporter().export(videoURL: video, samples: samples, maximumDepth: 12, sync: sync,
                                           settings: exportSettings, aspect: .vertical916, outputURL: output,
                                           progress: progress, completion: completion)
            }
            ExportRenderPolicy.shared.forceCPU(false)
            let size = try await TestVideoFactory.videoSize(of: result)
            let renderer = HUDOverlayRenderer(root: DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 12,
                                                                                     videoDuration: 4, sync: sync, settings: exportSettings))
            let compare = CGSize(width: 360, height: 640)
            var drawn: [Double: Double] = [:]
            var whole = 0.0
            for time in [before, at] {
                let exportedImage = try await TestVideoFactory.frame(of: result, at: time, maximumSize: CGSize(width: 4000, height: 4000))
                let exported = try XCTUnwrap(exportedImage.cgImage)
                let backgroundImage = try await TestVideoFactory.frame(of: video, at: time, maximumSize: CGSize(width: 4000, height: 4000))
                let background = try XCTUnwrap(filled(backgroundImage, size: size))
                let expected = try XCTUnwrap(renderer.still(at: time, background: background, colorSpace: exported.colorSpace))
                let bare = try XCTUnwrap(renderer.still(at: 10, background: background, colorSpace: exported.colorSpace))
                XCTAssertLessThan(PixelCompare.meanDifference(expected, exported, size: compare), 5, "frame \(time) as expected")
                let region = PixelCompare.region(around: HUDSettings().positions["depthValue"]!, halfWidth: 0.16, halfHeight: 0.05)
                drawn[time] = PixelCompare.meanDifference(bare, exported, size: compare, region: region)
                if time == at { whole = PixelCompare.meanDifference(bare, exported, size: compare) }
                TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: expected), UIImage(cgImage: exported), height: 960),
                                   name: "v19-hide-\(cpu ? "cpu" : "gpu")-\(String(format: "%.3f", time))s-expected-vs-exported.png")
            }
            print("[v2] hide export \(cpu ? "CPU" : "GPU"): depth region vs bare video at 01.967 \(drawn[before]!) / at 02.000 \(drawn[at]!); whole frame at 02.000 \(whole)")
            XCTAssertGreaterThan(drawn[before]!, 3, "HUD drawn before the surfacing")
            XCTAssertLessThan(drawn[at]!, 1.5, "no HUD from the surfacing frame")
            XCTAssertLessThan(whole, 1.5, "nothing left anywhere in the frame (no guide, no outline)")
        }
    }

    // MARK: 03 Reels safe area

    func testReelsSafeAreaFrameAndCheck() {
        let frame = CGSize(width: 1080, height: 1920)
        let rect = ReelsSafeArea.rect(in: frame), inner = ReelsSafeArea.notch(in: frame)
        print("[v2] Reels 1080×1920: x \(rect.minX)…\(rect.maxX), y \(rect.minY)…\(rect.maxY), buttons from x \(inner.x), y \(inner.y)")
        XCTAssertEqual(rect.minX, 70, accuracy: 0.01)
        XCTAssertEqual(rect.maxX, 1025, accuracy: 0.01)
        XCTAssertEqual(rect.minY, 250, accuracy: 0.01)
        XCTAssertEqual(rect.maxY, 1500, accuracy: 0.01)
        XCTAssertEqual(inner.x, 880, accuracy: 0.01)
        XCTAssertEqual(inner.y, 860, accuracy: 0.01)
        XCTAssertEqual(ReelsSafeArea.outline(in: frame).map { [Int($0.x.rounded()), Int($0.y.rounded())] },
                       [[70, 250], [1025, 250], [1025, 860], [880, 860], [880, 1500], [70, 1500]])
        XCTAssertTrue(ReelsSafeArea.applies(toRatio: 1080.0 / 1920))
        XCTAssertTrue(ReelsSafeArea.applies(toRatio: 2160.0 / 3840))
        XCTAssertFalse(ReelsSafeArea.applies(toRatio: 16.0 / 9))
        XCTAssertFalse(ReelsSafeArea.applies(toRatio: 4.0 / 5))
        func inside(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ degrees: Double = 0) -> Bool {
            ReelsSafeArea.contains(center: CGPoint(x: x, y: y), size: CGSize(width: width, height: height),
                                   rotationDegrees: degrees, in: frame)
        }
        XCTAssertTrue(inside(547.5, 555, 955, 610), "the whole upper part")
        XCTAssertTrue(inside(475, 875, 810, 1250), "the whole left part")
        XCTAssertFalse(inside(547.5, 875, 955, 1250), "the outer rectangle reaches under the buttons")
        XCTAssertTrue(inside(960, 700, 100, 50), "right side above the buttons")
        XCTAssertFalse(inside(960, 900, 100, 50), "on the buttons")
        XCTAssertFalse(inside(960, 840, 100, 50), "half on the buttons")
        XCTAssertTrue(inside(500, 1460, 100, 60))
        XCTAssertFalse(inside(500, 1480, 100, 60), "account name and caption")
        // The same box turned 90° is 300 tall: near the top it is not inside any more.
        XCTAssertTrue(inside(500, 330, 300, 100))
        XCTAssertFalse(inside(500, 330, 300, 100, 90))
        XCTAssertFalse(inside(840, 900, 300, 60, 45), "an edge crosses the buttons' corner")
        // The default chart (bottom of the frame) is outside: it gets the orange outline.
        let chart = DepthProfileBox.size(for: HUDTransform(), in: frame)
        XCTAssertFalse(ReelsSafeArea.contains(center: CGPoint(x: 540, y: 1920 * 0.89), size: chart, rotationDegrees: 0, in: frame))
    }
}
