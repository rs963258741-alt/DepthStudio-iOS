import XCTest
import AVFoundation
import CoreImage
@testable import DepthStudio

/// Exports with the HUD at 30, 50, 59.94, 60 and 120 fps (AAC audio a little longer than the
/// video, as phone recordings often have). Every export must finish, play, keep the
/// resolution, audio and duration, keep the frame rate (1.6: up to 120 fps, 4K-class up to
/// 60 fps) and show the HUD of each frame's time. Before 1.6 a 4K 60 fps source was written
/// at 30 fps (H.264 cannot carry 4K above 30 fps); it now uses HEVC.
///
/// The material changes with the test round (environment DS_MATERIAL, set through
/// TEST_RUNNER_DS_MATERIAL): 1 = 1280×720 landscape, 2 = 720×1280 portrait,
/// 3 = 1920×1080 landscape.
final class HighFrameRateExportTests: XCTestCase {
    private let work = FileManager.default.temporaryDirectory
        .appendingPathComponent("fps-tests-\(UUID().uuidString)", isDirectory: true)

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
        super.tearDown()
    }

    private var material: Int { Int(ProcessInfo.processInfo.environment["DS_MATERIAL"] ?? "") ?? 1 }

    private var size: CGSize {
        switch material {
        case 2: return CGSize(width: 720, height: 1280)
        case 3: return CGSize(width: 1920, height: 1080)
        default: return CGSize(width: 1280, height: 720)
        }
    }

    /// Depth samples covering most of the clip, so the live fields show and change.
    private func samples(duration: Double) -> [DiveSample] {
        (0...20).map { index in
            let t = 0.2 + Double(index) * (duration - 0.4) / 20
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: 10 * sin(.pi * Double(index) / 20),
                              temperatureCelsius: 27)
        }
    }

    private struct Result {
        let url: URL
        let size: CGSize
        let frameRate: Double
        let duration: Double
        let videoDuration: Double
        let frameCount: Int
        let hasAudio: Bool
    }

    private func export(frameDuration: CMTime, label: String, duration: Double = 2.0, size customSize: CGSize? = nil,
                        videoStart: Double = 0, timescale: CMTimeScale? = nil,
                        file: StaticString = #filePath, line: UInt = #line) async throws -> Result? {
        let size = customSize ?? self.size
        let source = work.appendingPathComponent("source-\(label).mov")
        try await TestVideoFactory.makeMovie(url: source, size: size, duration: duration,
                                             frameDuration: frameDuration, audioDuration: duration + 0.12,
                                             videoStart: videoStart, timescale: timescale)
        let sourceAsset = AVURLAsset(url: source)
        let sourceTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        let sourceTrack = try XCTUnwrap(sourceTracks.first)
        let sourceRate = try await sourceTrack.load(.nominalFrameRate)
        let sourceRange = try await sourceTrack.load(.timeRange)
        let sourceDuration = try await sourceAsset.load(.duration).seconds
        print("[fps-test] \(label) source: \(Int(size.width))×\(Int(size.height)) nominal \(sourceRate) fps, video \(sourceRange.duration.seconds) s, asset \(sourceDuration) s")

        let output = work.appendingPathComponent("export-\(label).mp4")
        let started = Date()
        do {
            let samples = samples(duration: duration)
            let lastProgress = AsyncCounter()
            let url = try await Self.run(timeout: 240) { completion in
                DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 10,
                                           sync: try! TimelineSync(offsetSeconds: 0),
                                           settings: DiveExportSettings(hudSettings: HUDSettings(), deviceName: "TEST"),
                                           aspect: .original, outputURL: output,
                                           progress: { value in
                                               let percent = Int(value * 100)
                                               if percent >= lastProgress.value + 10 {
                                                   lastProgress.add(percent - lastProgress.value)
                                                   print("[fps-test] \(label) progress \(percent)%")
                                               }
                                           },
                                           completion: completion)
            }
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let natural = try await track.load(.naturalSize)
            let rate = try await track.load(.nominalFrameRate)
            let range = try await track.load(.timeRange)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let frames = try Self.countFrames(asset: asset, track: track)
            let total = try await asset.load(.duration).seconds
            let result = Result(url: url, size: natural, frameRate: Double(rate), duration: total,
                                videoDuration: range.duration.seconds, frameCount: frames, hasAudio: !audio.isEmpty)
            let descriptions = try await track.load(.formatDescriptions)
            let codec = descriptions.first.map { Self.fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
            print("[fps-test] \(label) export OK in \(String(format: "%.1f", Date().timeIntervalSince(started))) s: \(Int(natural.width))×\(Int(natural.height)), \(rate) fps, \(codec), \(frames) frames, video \(range.duration.seconds) s, audio \(!audio.isEmpty)")
            return result
        } catch {
            print("[fps-test] \(label) export FAILED after \(String(format: "%.1f", Date().timeIntervalSince(started))) s: \(error) — \(error.localizedDescription)")
            XCTFail("\(label): export failed: \(error.localizedDescription)", file: file, line: line)
            return nil
        }
    }

    struct ExportTimeout: LocalizedError {
        let seconds: TimeInterval
        var errorDescription: String? { "export did not finish within \(Int(seconds)) s (hang)" }
    }

    /// Runs an export, failing with ExportTimeout instead of waiting forever.
    private static func run(timeout: TimeInterval,
                            _ start: (@escaping (Swift.Result<URL, Error>) -> Void) -> Void) async throws -> URL {
        let finished = AsyncFlag()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let lock = NSLock()
            func finish(_ result: Swift.Result<URL, Error>) {
                lock.lock(); defer { lock.unlock() }
                guard !finished.isSet else { return }
                finished.set()
                continuation.resume(with: result)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(.failure(ExportTimeout(seconds: timeout))) }
            start { finish($0) }
        }
    }

    /// 'avc1', 'hvc1' … of a codec type.
    private static func fourCC(_ code: FourCharCode) -> String {
        var text = ""
        for shift in [24, 16, 8, 0] {
            let byte = UInt8((code >> UInt32(shift)) & 0xFF)
            text.append(Character(UnicodeScalar(byte)))
        }
        return text
    }

    private static func countFrames(asset: AVAsset, track: AVAssetTrack) throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { return 0 }
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetImageBuffer(sample) != nil { count += 1 }
        }
        return reader.status == .completed ? count : -count
    }

    /// The exported frame at `time` equals the source frame plus the HUD of that time.
    @MainActor
    private func assertHUDFrame(_ result: Result, source label: String, at time: Double, duration: Double = 2.0) async throws {
        let source = work.appendingPathComponent("source-\(label).mov")
        let hud = DiveVideoExporter().makeHUDLayer(size: result.size, samples: samples(duration: duration), maximumDepth: 10,
                                                   videoDuration: result.duration, sync: try TimelineSync(offsetSeconds: 0),
                                                   settings: DiveExportSettings(hudSettings: HUDSettings(), deviceName: "TEST"))
        let renderer = HUDOverlayRenderer(root: hud)
        let exportedImage = try await TestVideoFactory.frame(of: result.url, at: time, maximumSize: CGSize(width: 4000, height: 4000))
        let sourceImage = try await TestVideoFactory.frame(of: source, at: time, maximumSize: CGSize(width: 4000, height: 4000))
        let exported = try XCTUnwrap(exportedImage.cgImage)
        let background = CIImage(cgImage: try XCTUnwrap(sourceImage.cgImage), options: [.colorSpace: NSNull()])
        let expected = try XCTUnwrap(renderer.still(at: time, background: background, colorSpace: exported.colorSpace))
        let compare = CGSize(width: result.size.width / 2, height: result.size.height / 2)
        let difference = PixelCompare.meanDifference(expected, exported, size: compare)
        print("[fps-test] \(label) frame \(time) s vs video + HUD: \(difference)")
        XCTAssertLessThan(difference, 6, "\(label): frame at \(time) s shows the HUD of that time")
    }

    private func check(_ result: Result?, label: String, expectedRate: Double, duration: Double = 2.0, size customSize: CGSize? = nil,
                       accuracy: Double = 0.05) {
        guard let result else { return }
        XCTAssertEqual(result.size, customSize ?? size, "\(label): resolution kept")
        XCTAssertEqual(result.frameRate, expectedRate, accuracy: accuracy, "\(label): frame rate")
        XCTAssertTrue(result.hasAudio, "\(label): audio kept")
        XCTAssertEqual(result.videoDuration, duration, accuracy: 0.15, "\(label): video length kept")
        XCTAssertGreaterThan(result.frameCount, Int(expectedRate * duration * 0.9), "\(label): frames decodable (\(result.frameCount))")
    }

    @MainActor func testExport30fps() async throws {
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 30), label: "30fps")
        check(result, label: "30fps", expectedRate: 30)
        if let result { try await assertHUDFrame(result, source: "30fps", at: 1.0) }
    }

    @MainActor func testExport50fps() async throws {
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 50), label: "50fps")
        check(result, label: "50fps", expectedRate: 50)
        if let result { try await assertHUDFrame(result, source: "50fps", at: 1.0) }
    }

    @MainActor func testExport5994fps() async throws {
        let result = try await export(frameDuration: CMTime(value: 1001, timescale: 60000), label: "59.94fps")
        check(result, label: "59.94fps", expectedRate: 59.94, accuracy: 0.03)
        if let result { try await assertHUDFrame(result, source: "59.94fps", at: 1.0) }
    }

    @MainActor func testExport60fps() async throws {
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 60), label: "60fps")
        check(result, label: "60fps", expectedRate: 60)
        if let result { try await assertHUDFrame(result, source: "60fps", at: 1.0) }
    }

    @MainActor func testExport120fps() async throws {
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 120), label: "120fps")
        check(result, label: "120fps", expectedRate: 120, accuracy: 0.2)
        if let result { try await assertHUDFrame(result, source: "120fps", at: 1.0) }
    }

    /// 1080p at 120 fps: above H.264's limit, written with HEVC.
    @MainActor func testExport1080p120fps() async throws {
        let full = material == 2 ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 120), label: "1080p120fps", duration: 1.5, size: full)
        check(result, label: "1080p120fps", expectedRate: 120, duration: 1.5, size: full, accuracy: 0.2)
        if let result { try await assertHUDFrame(result, source: "1080p120fps", at: 0.75, duration: 1.5) }
    }

    /// 59.94 fps with a 1/60000 s time scale, like an action camera's files.
    @MainActor func testExport5994fpsActionCameraTimescale() async throws {
        let result = try await export(frameDuration: CMTime(value: 1001, timescale: 60000), label: "59.94fps-60000",
                                      timescale: 60000)
        check(result, label: "59.94fps-60000", expectedRate: 59.94)
        if let result { try await assertHUDFrame(result, source: "59.94fps-60000", at: 1.0) }
    }

    /// The video starts 0.1 s after the audio (some cameras): the first frames have no video.
    @MainActor func testExport60fpsWithLateVideoStart() async throws {
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 60), label: "60fps-late", videoStart: 0.1)
        check(result, label: "60fps-late", expectedRate: 60, accuracy: 0.2)
        if let result { try await assertHUDFrame(result, source: "60fps-late", at: 1.0) }
    }

    /// 4K UHD at 60 fps (the largest output the app writes).
    @MainActor func testExport4K60fps() async throws {
        let size4K = material == 2 ? CGSize(width: 2160, height: 3840) : CGSize(width: 3840, height: 2160)
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 60), label: "4K60fps", duration: 1.0, size: size4K)
        check(result, label: "4K60fps", expectedRate: 60, duration: 1.0, size: size4K)
        if let result { try await assertHUDFrame(result, source: "4K60fps", at: 0.5, duration: 1.0) }
    }

    /// A longer 60 fps clip (1200 frames).
    @MainActor func testLongExport60fps() async throws {
        let result = try await export(frameDuration: CMTime(value: 1, timescale: 60), label: "long60fps", duration: 20)
        check(result, label: "long60fps", expectedRate: 60, duration: 20)
        if let result { try await assertHUDFrame(result, source: "long60fps", at: 15, duration: 20) }
    }
}
