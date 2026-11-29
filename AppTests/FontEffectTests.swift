import XCTest
import SwiftUI
import AVFoundation
import CoreImage
@testable import DepthStudio

/// 1.6 font editor (the reference video's 「陰影」 tab): settings compatibility, the presets'
/// values, the drawing, and that the preview and the export show the same effect.
final class FontEffectTests: XCTestCase {
    private let work = FileManager.default.temporaryDirectory
        .appendingPathComponent("font-effect-tests-\(UUID().uuidString)", isDirectory: true)

    override func setUp() {
        super.setUp()
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
        super.tearDown()
    }

    // MARK: Settings

    func testOlderStylesDecodeWithoutAnEffectAndEffectsRoundTrip() throws {
        let old = try JSONDecoder().decode(HUDItemStyle.self, from: Data(#"{"shadow":0.5,"contrast":1.2}"#.utf8))
        XCTAssertEqual(old.effect, .none)
        XCTAssertEqual(old.shadow, 0.5)
        XCTAssertEqual(old.contrast, 1.2)

        var style = HUDItemStyle(color: .black, effect: HUDTextEffect(kind: .doubleOutline))
        style.effect.set(.outerWidth, 30)
        style.effect.color = HUDColor(red: 1, green: 0, blue: 0)
        let decoded = try JSONDecoder().decode(HUDItemStyle.self, from: JSONEncoder().encode(style))
        XCTAssertEqual(decoded, style)
        XCTAssertEqual(decoded.effect.value(.outerWidth), 30)
        XCTAssertEqual(decoded.effect.value(.innerWidth), 71, "untouched values keep the preset's")

        // An unknown effect (newer version) or broken values fall back safely.
        let unknown = try JSONDecoder().decode(HUDItemStyle.self, from: Data(#"{"effect":{"kind":"sparkle"}}"#.utf8))
        XCTAssertEqual(unknown.effect.kind, .none)
        let broken = try JSONDecoder().decode(HUDTextEffect.self, from: Data(#"{"kind":"glow","values":{"size":900,"zzz":3}}"#.utf8))
        XCTAssertEqual(broken.value(.size), 100, "clamped")
        XCTAssertNil(broken.values["zzz"])

        // A style with only an effect is not the default (it is saved), and 重設 clears it.
        var settings = HUDSettings()
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .hollow)), for: "depthValue")
        XCTAssertEqual(settings.style(for: "depthValue").effect.kind, .hollow)
        settings.setStyle(HUDItemStyle(), for: "depthValue")
        XCTAssertEqual(settings.style(for: "depthValue").effect.kind, .none)
    }

    /// Tiles, sliders and defaults as in the reference video.
    func testPresetsFollowTheReference() {
        typealias K = HUDTextEffect.Kind
        XCTAssertEqual(K.allCases, [.none, .softShadow, .glow, .hollow, .echoOutline, .hardShadow, .extrude, .frontOutline, .doubleOutline])
        func values(_ kind: K) -> [String] {
            let effect = HUDTextEffect(kind: kind)
            return kind.parameters.map { "\($0.title) \(Int(effect.value($0)))" }
        }
        XCTAssertEqual(values(.hollow), ["描邊粗細 17"])
        XCTAssertEqual(values(.softShadow), ["距離 50", "角度 45", "模糊化 76", "透明度 80"])
        XCTAssertEqual(values(.glow), ["陰影大小 50"])
        XCTAssertEqual(values(.echoOutline), ["描邊粗細 17", "距離 50", "角度 45"])
        XCTAssertEqual(values(.hardShadow), ["距離 50", "角度 45"])
        XCTAssertEqual(values(.extrude), ["距離 3", "加框 0", "角度 45", "透明度 100"])
        XCTAssertEqual(values(.frontOutline), ["距離 10", "角度 0", "透明度 100"])
        XCTAssertEqual(values(.doubleOutline), ["外邊粗細 61", "內邊粗細 71", "透明度 100"])
        XCTAssertEqual(K.echoOutline.colorTitle, "顏色")
        XCTAssertEqual(K.hardShadow.colorTitle, "顏色")
        XCTAssertEqual(K.frontOutline.colorTitle, "前外框顏色")
        XCTAssertEqual(K.doubleOutline.colorTitle, "外邊顏色")
        XCTAssertEqual(K.echoOutline.defaultColor, .white)
        XCTAssertEqual(K.hardShadow.defaultColor, .black)
        XCTAssertEqual(HUDTextEffect.Parameter.angle.range, -180...180)

        var effect = HUDTextEffect(kind: .softShadow)
        effect.set(.angle, 64)
        effect.set(.blur, 250)
        XCTAssertEqual(effect.value(.angle), 64)
        XCTAssertEqual(effect.value(.blur), 100)
        XCTAssertEqual(effect.reset, HUDTextEffect(kind: .softShadow), "重置效果")
    }

    // MARK: Drawing

    /// Alpha in the top / bottom / left / right halves of an image.
    private func coverage(_ image: UIImage) -> (top: Double, bottom: Double, left: Double, right: Double) {
        let cg = image.cgImage!
        let size = CGSize(width: cg.width, height: cg.height)
        let pixels = PixelCompare.pixels(cg, size: size)
        let width = cg.width, height = cg.height
        var top = 0.0, bottom = 0.0, left = 0.0, right = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let alpha = Double(pixels[(y * width + x) * 4 + 3])
                if y < height / 2 { top += alpha } else { bottom += alpha }
                if x < width / 2 { left += alpha } else { right += alpha }
            }
        }
        return (top, bottom, left, right)
    }

    private func sample(_ effect: HUDTextEffect) throws -> UIImage {
        let font = UIFont.systemFont(ofSize: 80, weight: .black)
        let string = NSAttributedString(string: "HH", attributes: [.font: font, .foregroundColor: UIColor.white])
        return try XCTUnwrap(HUDTextEffectDrawer.image(string, effect: effect, fontSize: 80, scale: 1))
    }

    func testEffectsDrawInTheirDirectionAndAroundTheText() throws {
        let plain = coverage(try sample(HUDTextEffect(kind: .hardShadow, values: ["distance": 0])))
        XCTAssertEqual(plain.top, plain.bottom, accuracy: plain.top * 0.15, "no offset: balanced")

        var down = HUDTextEffect(kind: .hardShadow)
        down.set(.angle, 90)
        down.set(.distance, 100)
        let shadowDown = coverage(try sample(down))
        XCTAssertGreaterThan(shadowDown.bottom, shadowDown.top * 1.1, "90° points down")

        var right = HUDTextEffect(kind: .softShadow)
        right.set(.angle, 0)
        right.set(.distance, 100)
        right.set(.blur, 10)
        let shadowRight = coverage(try sample(right))
        XCTAssertGreaterThan(shadowRight.right, shadowRight.left * 1.05, "0° points right (soft shadow uses the context's shadow)")

        // Outlines make the text bigger; the hollow one has less ink than the filled text.
        let filled = coverage(try sample(HUDTextEffect(kind: .hardShadow, values: ["distance": 0])))
        let sticker = coverage(try sample(HUDTextEffect(kind: .doubleOutline)))
        let hollow = coverage(try sample(HUDTextEffect(kind: .hollow)))
        XCTAssertGreaterThan(sticker.top + sticker.bottom, (filled.top + filled.bottom) * 1.3)
        XCTAssertLessThan(hollow.top + hollow.bottom, (filled.top + filled.bottom) * 0.8)

        for kind in HUDTextEffect.Kind.allCases where kind != .none {
            let image = try sample(HUDTextEffect(kind: kind))
            TestArtifacts.save(image, name: "effect-\(kind.rawValue).png")
        }
    }

    // MARK: Preview vs export

    private var effectDepthSettings: HUDSettings {
        var settings = HUDSettings()
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .doubleOutline)), for: "depthValue")
        settings.setStyle(HUDItemStyle(color: HUDColor(red: 1, green: 0.85, blue: 0.2),
                                       effect: HUDTextEffect(kind: .hardShadow)), for: "elapsedValue")
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .extrude, values: ["distance": 6])), for: "tempValue")
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .softShadow)), for: "hudClock")
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .hollow)), for: "elapsedLabel")
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .glow)), for: "speedValue")
        return settings
    }

    private var depthSamples: [DiveSample] {
        (0...12).map { index in
            let t = 0.5 + Double(index) * 0.25
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: 12 * sin(.pi * (t - 0.5) / 3),
                              temperatureCelsius: 28.5 - Double(index) * 0.1)
        }
    }

    /// The bounding box (normalised) of pixels that differ between `a` and `b`.
    private func changedRegion(_ a: CGImage, _ b: CGImage, size: CGSize) -> CGRect? {
        let pa = PixelCompare.pixels(a, size: size), pb = PixelCompare.pixels(b, size: size)
        let width = Int(size.width), height = Int(size.height)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let d = abs(Int(pa[i]) - Int(pb[i])) + abs(Int(pa[i + 1]) - Int(pb[i + 1])) + abs(Int(pa[i + 2]) - Int(pb[i + 2]))
                if d > 60 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: CGFloat(minX) / CGFloat(width), y: CGFloat(minY) / CGFloat(height),
                      width: CGFloat(maxX - minX + 1) / CGFloat(width), height: CGFloat(maxY - minY + 1) / CGFloat(height))
    }

    @MainActor
    private func depthPreview(_ settings: HUDSettings, reading: DiveReading?, stage: CGSize) -> CGImage? {
        PreviewRenderer.image(
            Color(white: 0.35).overlay(DiveHUDOverlay(reading: reading, samples: depthSamples, maximumDepth: 12,
                                                      deviceName: "ATMOS", settings: .constant(settings),
                                                      selectedItem: .constant(""), isEditing: false)),
            size: stage
        )?.cgImage
    }

    @MainActor
    private func depthExport(_ settings: HUDSettings, size: CGSize, at time: Double) throws -> CGImage {
        let hud = DiveVideoExporter().makeHUDLayer(size: size, samples: depthSamples, maximumDepth: 12, videoDuration: 4,
                                                   sync: try TimelineSync(offsetSeconds: 0),
                                                   settings: DiveExportSettings(hudSettings: settings, deviceName: "ATMOS"))
        let grey = CIImage(color: CIColor(red: 0.35, green: 0.35, blue: 0.35)).cropped(to: CGRect(origin: .zero, size: size))
        return try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: time, background: grey))
    }

    @MainActor
    func testDepthEffectsLookTheSameInThePreviewAndTheExport() throws {
        let reading = DiveStageView.reading(samples: depthSamples, sync: try TimelineSync(offsetSeconds: 0), videoTime: 2.0)
        XCTAssertNotNil(reading)
        let stage = CGSize(width: 360, height: 640)
        let exportSize = CGSize(width: 2160, height: 3840)
        let settings = effectDepthSettings
        let preview = try XCTUnwrap(depthPreview(settings, reading: reading, stage: stage))
        let plainPreview = try XCTUnwrap(depthPreview(HUDSettings(), reading: reading, stage: stage))
        let exported = try depthExport(settings, size: exportSize, at: 2.0)
        let plainExport = try depthExport(HUDSettings(), size: exportSize, at: 2.0)
        TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: preview), UIImage(cgImage: exported), height: 960),
                           name: "font-effects-depth-preview-vs-export.png")

        let whole = PixelCompare.meanDifference(preview, exported, size: stage)
        print("[export-test] font effects: preview vs export difference \(whole)")
        XCTAssertLessThan(whole, 12, "the whole HUD matches")
        // Where the effects change the HUD (export), the preview changes the same way.
        let region = try XCTUnwrap(changedRegion(plainExport, exported, size: stage), "the effects are drawn in the export")
        let inRegion = PixelCompare.meanDifference(preview, exported, size: stage, region: region)
        let effectInPreview = PixelCompare.meanDifference(plainPreview, preview, size: stage, region: region)
        print("[export-test] font effects region \(region): preview vs export \(inRegion), preview effect strength \(effectInPreview)")
        XCTAssertGreaterThan(effectInPreview, 4, "the effects are drawn in the preview")
        XCTAssertLessThan(inRegion, 16, "the effects look the same")

        // Each text field with an effect, one by one, in its own box.
        for id in ["depthValue", "elapsedValue", "tempValue", "hudClock", "speedValue"] {
            var single = HUDSettings()
            single.setStyle(settings.style(for: id), for: id)
            let singleExport = try depthExport(single, size: exportSize, at: 2.0)
            let singlePreview = try XCTUnwrap(depthPreview(single, reading: reading, stage: stage))
            guard let box = changedRegion(plainExport, singleExport, size: stage) else {
                XCTFail("\(id): effect drawn in the export"); continue
            }
            let padded = box.insetBy(dx: -0.01, dy: -0.01).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            let difference = PixelCompare.meanDifference(singlePreview, singleExport, size: stage, region: padded)
            print("[export-test] font effect \(id) \(settings.style(for: id).effect.kind.rawValue): preview vs export \(difference)")
            XCTAssertLessThan(difference, 18, "\(id): preview and export show the same effect")
        }
    }

    @MainActor
    func testPoolEffectsLookTheSameInThePreviewAndTheExport() throws {
        var session = PoolSession(poolLength: 25, finalDistance: 4)
        for node in session.nodes { session.setTime(node.distance == 0 ? 0.5 : 3.5, for: node.id) }
        let timeline = try PoolTimeline(session: session)
        var settings = PoolHUDSettings()
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .echoOutline)), for: "distanceValue")
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .frontOutline)), for: "elapsedValue")
        settings.setStyle(HUDItemStyle(effect: HUDTextEffect(kind: .doubleOutline)), for: "lapValue")
        let stage = CGSize(width: 640, height: 360)
        let exportSize = CGSize(width: 3840, height: 2160)
        func export(_ settings: PoolHUDSettings) throws -> CGImage {
            let hud = PoolHUDLayerBuilder(timeline: timeline, settings: settings, videoDuration: 4).makeLayer(size: exportSize)
            let grey = CIImage(color: CIColor(red: 0.35, green: 0.35, blue: 0.35)).cropped(to: CGRect(origin: .zero, size: exportSize))
            return try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: 2.5, background: grey))
        }
        func preview(_ settings: PoolHUDSettings) throws -> CGImage {
            try XCTUnwrap(PreviewRenderer.image(
                Color(white: 0.35).overlay(PoolHUDOverlay(reading: timeline.reading(atVideoTime: 2.5), timeline: timeline,
                                                          settings: .constant(settings), selectedItem: .constant(""), isEditing: false)),
                size: stage)?.cgImage)
        }
        let exported = try export(settings), plain = try export(PoolHUDSettings())
        let shown = try preview(settings)
        TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: shown), UIImage(cgImage: exported), height: 540),
                           name: "font-effects-pool-preview-vs-export.png")
        let region = try XCTUnwrap(changedRegion(plain, exported, size: stage))
        let difference = PixelCompare.meanDifference(shown, exported, size: stage, region: region)
        print("[export-test] pool font effects region \(region): preview vs export \(difference)")
        XCTAssertLessThan(PixelCompare.meanDifference(shown, exported, size: stage), 12)
        XCTAssertLessThan(difference, 16)
    }

    /// A real export (custom compositor, its own thread) draws the effects of each frame's value.
    @MainActor
    func testExportedVideoHasTheEffects() async throws {
        let source = work.appendingPathComponent("effect-source.mp4")
        try await TestVideoFactory.makeVideo(url: source, size: CGSize(width: 720, height: 1280), duration: 4)
        let settings = effectDepthSettings
        let output = work.appendingPathComponent("effect-export.mp4")
        let sync = try TimelineSync(offsetSeconds: 0)
        let exportSettings = DiveExportSettings(hudSettings: settings, deviceName: "ATMOS")
        let samples = depthSamples
        let result = try await ExportRecorder().run { progress, completion in
            DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 12, sync: sync,
                                       settings: exportSettings, aspect: .original, outputURL: output,
                                       progress: progress, completion: completion)
        }
        let size = CGSize(width: 720, height: 1280)
        let hud = DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 12, videoDuration: 4,
                                                   sync: sync, settings: exportSettings)
        let renderer = HUDOverlayRenderer(root: hud)
        for time in [1.5, 3.0] {
            let frame = try await TestVideoFactory.frame(of: result, at: time, maximumSize: size)
            let sourceFrame = try await TestVideoFactory.frame(of: source, at: time, maximumSize: size)
            let exported = try XCTUnwrap(frame.cgImage)
            let background = CIImage(cgImage: try XCTUnwrap(sourceFrame.cgImage), options: [.colorSpace: NSNull()])
            let expected = try XCTUnwrap(renderer.still(at: time, background: background, colorSpace: exported.colorSpace))
            let difference = PixelCompare.meanDifference(expected, exported, size: CGSize(width: 360, height: 640))
            TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: expected), frame, height: 640),
                               name: "font-effects-expected-vs-exported-\(time).png")
            print("[export-test] font effects export frame \(time) s vs expected \(difference)")
            XCTAssertLessThan(difference, 6)
        }
    }
}
