import XCTest
import AVFoundation
import CoreImage
@testable import DepthStudio

/// 1.8 (item 05): measures video loading and MP4 export on fixed generated material, three
/// runs each, and prints the medians as "[perf]" lines. The same test runs before and after
/// a change so the numbers can be compared (simulator numbers: they compare versions, they
/// are not phone timings).
///
/// Material: 1080×1920 portrait 30 fps 10 s, 3840×2160 landscape 30 fps 5 s (4K/30) and
/// 1920×1080 landscape 30 fps 30 s; the demo dive's full HUD (every field visible).
final class PerformanceMeasurementTests: XCTestCase {
    private let work = FileManager.default.temporaryDirectory
        .appendingPathComponent("perf-\(UUID().uuidString)", isDirectory: true)

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: work)
        super.tearDown()
    }

    private struct Material {
        let name: String
        let size: CGSize
        let seconds: Double
    }

    private let materials = [
        Material(name: "portrait-1080x1920-10s", size: CGSize(width: 1080, height: 1920), seconds: 10),
        Material(name: "4k-3840x2160-5s", size: CGSize(width: 3840, height: 2160), seconds: 5),
        Material(name: "landscape-1920x1080-30s", size: CGSize(width: 1920, height: 1080), seconds: 30)
    ]

    /// A dive that covers most of the video: down to 20 m and back, 1 s samples.
    private func samples(covering seconds: Double) -> [DiveSample] {
        let count = max(3, Int(seconds.rounded(.down)))
        return (0...count).map { index in
            let t = Double(index) * seconds / Double(count)
            let depth = 20 * sin(.pi * t / seconds)
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: max(0, depth), temperatureCelsius: 27 - depth * 0.1)
        }
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Physical memory footprint of the app process (MB).
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    // MARK: Loading (選片完成 → 第一幀可操作)

    @MainActor
    func testVideoLoadingTimes() async throws {
        for material in materials {
            let url = work.appendingPathComponent("\(material.name).mp4")
            try await TestVideoFactory.makeVideo(url: url, size: material.size, duration: material.seconds)
            var ready: [Double] = []
            var info: [Double] = []
            for _ in 0..<3 {
                let playback = PlaybackController()
                let clock = ContinuousClock()
                let start = clock.now
                playback.load(url: url)
                // Ready to show and step: the item is ready and the size / frame rate are known.
                var waited = 0
                while waited < 600 {
                    if playback.player?.currentItem?.status == .readyToPlay, playback.videoSize != nil,
                       playback.frameDuration != nil { break }
                    try await Task.sleep(nanoseconds: 10_000_000)
                    waited += 1
                }
                ready.append(Self.seconds(clock.now - start))
                XCTAssertEqual(playback.player?.currentItem?.status, .readyToPlay, material.name)
                playback.unload()

                let infoStart = clock.now
                _ = await PlaybackController.loadVideoInfo(url: url)
                _ = await PlaybackController.loadFrameDuration(url: url)
                info.append(Self.seconds(clock.now - infoStart))
            }
            print(String(format: "[perf] load %@: ready median %.3f s (runs %@), info median %.3f s",
                         material.name, Self.median(ready), ready.map { String(format: "%.3f", $0) }.joined(separator: "/"),
                         Self.median(info)))
        }
    }

    /// The HUD reading the preview computes on every redraw (DiveStageView.reading): a
    /// 3-minute watch log (1 s samples) and a 3-minute dive of manual nodes (0.1 s samples).
    @MainActor
    func testPreviewReadingCost() throws {
        let sync = try TimelineSync(offsetSeconds: 0)
        var logs: [(String, [DiveSample])] = [("watch log", samples(covering: 180))]
        // The manual nodes exist from 1.8 on; the 1.7.3 baseline has only the watch log.
        if let manual = Self.manualSamples() { logs.append(("manual nodes", manual)) }
        for (name, dive) in logs {
            let clock = ContinuousClock()
            let start = clock.now
            var count = 0
            for frame in 0..<2000 {
                if DiveStageView.reading(samples: dive, sync: sync, videoTime: Double(frame) * 0.09) != nil { count += 1 }
            }
            let total = Self.seconds(clock.now - start)
            print(String(format: "[perf] preview reading (%@): %.1f µs per redraw (%d samples)", name, total / 2000 * 1e6, dive.count))
            XCTAssertGreaterThan(count, 0)
        }
    }

    private static func manualSamples() -> [DiveSample]? {
        ManualDiveProfile(maximumDepth: 30, startTime: 0, bottomTime: 80, surfaceTime: 180).record.samples
    }

    // MARK: Export (按輸出 → MP4 可播放)

    @MainActor
    func testExportTimes() async throws {
        var settings = HUDSettings()
        for id in HUDItemDefinition.all.map(\.id) { settings.visibility[id] = true }
        let exportSettings = DiveExportSettings(hudSettings: settings, deviceName: "PERF")
        for material in materials {
            let url = work.appendingPathComponent("\(material.name).mp4")
            try await TestVideoFactory.makeVideo(url: url, size: material.size, duration: material.seconds)
            let dive = samples(covering: material.seconds)
            var totals: [Double] = []
            var huds: [Double] = []
            var frames: [Double] = []
            var graphs: [Double] = []
            var plain: [Double] = []
            var peaks: [Double] = []
            var failures = 0
            for run in 0..<3 {
                let output = work.appendingPathComponent("\(material.name)-out-\(run).mp4")
                let clock = ContinuousClock()

                // The HUD layer build (once per export).
                let hudStart = clock.now
                let renderSize = ExportSizing.renderSize(aspect: material.size.width / material.size.height,
                                                         sourceSize: material.size)
                let hud = DiveVideoExporter.committedHUD {
                    DiveVideoExporter().makeHUDLayer(size: renderSize, samples: dive, maximumDepth: 20,
                                                     videoDuration: material.seconds, sync: try! TimelineSync(offsetSeconds: 0),
                                                     settings: exportSettings)
                }
                huds.append(Self.seconds(clock.now - hudStart))

                // The HUD of each frame of one second: building its image (overlay(at:)) and
                // drawing it into an output buffer like the compositor does.
                let renderer = HUDOverlayRenderer(root: hud)
                let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                                  .cacheIntermediates: false])
                var buffer: CVPixelBuffer?
                CVPixelBufferCreate(nil, Int(renderSize.width), Int(renderSize.height), kCVPixelFormatType_32BGRA,
                                    [kCVPixelBufferMetalCompatibilityKey as String: true] as CFDictionary, &buffer)
                var graph = 0.0
                let frameStart = clock.now
                for index in 0..<30 {
                    let graphStart = clock.now
                    let image = renderer.overlay(at: min(material.seconds, Double(index) / 30 + 1))
                    graph += Self.seconds(clock.now - graphStart)
                    if let buffer { context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: renderSize), colorSpace: nil) }
                }
                frames.append(Self.seconds(clock.now - frameStart) / 30)
                graphs.append(graph / 30)
                if run == 0 {
                    // A whole pass over the video at its frame rate, without and with the image
                    // cache of 1.8: how many HUD images are drawn and the time per frame.
                    for caches in [false, true] {
                        let pass = HUDOverlayRenderer(root: hud)
                        pass.cachesImages = caches
                        let passStart = clock.now
                        let frameCount = Int(material.seconds * 30)
                        for index in 0..<frameCount { _ = pass.overlay(at: Double(index) / 30) }
                        print(String(format: "[perf] HUD images %@ (cache %@): %d frames, %d drawn, %.1f ms per frame (image only)",
                                     material.name, caches ? "on" : "off", frameCount, pass.drawCount,
                                     Self.seconds(clock.now - passStart) / Double(frameCount) * 1000))
                    }
                }

                // The whole export, with the peak memory while it runs.
                var peak = Self.footprintMB()
                let sampler = Task.detached {
                    var highest = 0.0
                    while !Task.isCancelled {
                        highest = max(highest, PerformanceMeasurementTests.footprintMB())
                        try? await Task.sleep(nanoseconds: 50_000_000)
                    }
                    return highest
                }
                let start = clock.now
                do {
                    _ = try await ExportRecorder().run { progress, completion in
                        DiveVideoExporter().export(videoURL: url, samples: dive, maximumDepth: 20,
                                                   sync: try! TimelineSync(offsetSeconds: 0), settings: exportSettings,
                                                   aspect: .original, outputURL: output, progress: progress, completion: completion)
                    }
                } catch {
                    failures += 1
                    print("[perf] export \(material.name) run \(run) failed: \(error.localizedDescription)")
                }
                totals.append(Self.seconds(clock.now - start))
                sampler.cancel()
                peak = max(peak, await sampler.value)
                peaks.append(peak)
                try? FileManager.default.removeItem(at: output)

                // The same export with every HUD field hidden: the cost of the video alone.
                var hidden = settings
                hidden.setAllVisible(false)
                let plainStart = clock.now
                _ = try? await ExportRecorder().run { progress, completion in
                    DiveVideoExporter().export(videoURL: url, samples: dive, maximumDepth: 20,
                                               sync: try! TimelineSync(offsetSeconds: 0),
                                               settings: DiveExportSettings(hudSettings: hidden, deviceName: "PERF"),
                                               aspect: .original, outputURL: output, progress: progress, completion: completion)
                }
                plain.append(Self.seconds(clock.now - plainStart))
                try? FileManager.default.removeItem(at: output)
            }
            print(String(format: "[perf] export %@: total median %.2f s (runs %@), without HUD %.2f s (runs %@), HUD build %.3f s, HUD per frame %.1f ms (image %.2f ms + drawing), peak memory %.0f MB, failures %d/3",
                         material.name, Self.median(totals), totals.map { String(format: "%.2f", $0) }.joined(separator: "/"),
                         Self.median(plain), plain.map { String(format: "%.2f", $0) }.joined(separator: "/"),
                         Self.median(huds), Self.median(frames) * 1000, Self.median(graphs) * 1000, peaks.max() ?? 0, failures))
            XCTAssertEqual(failures, 0, material.name)
        }
    }
}
