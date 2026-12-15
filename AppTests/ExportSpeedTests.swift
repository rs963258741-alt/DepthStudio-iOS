import XCTest
import AVFoundation
import CoreImage
@testable import DepthStudio

/// 1.8.2: export speed (A1), output unchanged by the speed changes and by the CPU renderer
/// used in the background (A2), and cancelling in every stage (A3).
///
/// The 1.8.1 behaviour is the same build with the three `ExportTuning` switches off (each
/// switch restores the 1.8.1 code path), so old and new run on the same machine, in turns.
/// Lines start with "[speed]" (shown in the CI console).
final class ExportSpeedTests: XCTestCase {
    private let work = FileManager.default.temporaryDirectory
        .appendingPathComponent("speed-\(UUID().uuidString)", isDirectory: true)

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        ExportTuning.restoreDefaults()
        ExportRenderPolicy.shared.forceCPU(false)
    }

    override func tearDown() {
        ExportTuning.restoreDefaults()
        ExportRenderPolicy.shared.forceCPU(false)
        try? FileManager.default.removeItem(at: work)
        super.tearDown()
    }

    // MARK: Material

    private struct Material {
        let name: String
        let size: CGSize
        let seconds: Double
        let fps: Int32
    }

    private static let materials = [
        Material(name: "1080p-portrait-30fps-10s", size: CGSize(width: 1080, height: 1920), seconds: 10, fps: 30),
        Material(name: "4k-landscape-30fps-5s", size: CGSize(width: 3840, height: 2160), seconds: 5, fps: 30),
        Material(name: "1080p-landscape-60fps-10s", size: CGSize(width: 1920, height: 1080), seconds: 10, fps: 60)
    ]

    /// A dive over most of the video: down to 20 m and back, 1 s samples.
    private static func dive(covering seconds: Double) -> [DiveSample] {
        let count = max(3, Int(seconds.rounded(.down)))
        return (0...count).map { index in
            let t = Double(index) * seconds / Double(count)
            let depth = 20 * sin(.pi * t / seconds)
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: max(0, depth), temperatureCelsius: 27 - depth * 0.1)
        }
    }

    /// Every field shown, the gauge mirrored, with a declared depth and an Early Turn.
    private static func depthSettings(samples: [DiveSample]) -> DiveExportSettings {
        var hud = HUDSettings()
        for id in HUDItemDefinition.all.map(\.id) { hud.visibility[id] = true }
        hud.gaugeMirrored = true
        var settings = DiveExportSettings(hudSettings: hud, deviceName: "SPEED")
        settings.turnPlan = EarlyTurnRules.watchPlan(WatchTurnInputs(declaredText: "25", earlyTurnText: "15"), samples: samples)
        return settings
    }

    private static func poolTimeline(seconds: Double) throws -> PoolTimeline {
        // 0 m, the turn at 25 m and the finish at 50 m.
        var session = PoolSession(poolLength: 25, finalDistance: 50)
        for node in session.nodes {
            let time = node.distance == 0 ? 0.3 : node.distance < 50 ? seconds / 2 : seconds - 0.3
            session.setTime(time, for: node.id)
        }
        return try PoolTimeline(session: session)
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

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

    // MARK: Switches

    private struct Config {
        let name: String
        let skip: Bool
        let pipe: Bool
        let surface: Bool
        let parallel: Bool

        func apply() {
            ExportTuning.skipsUnchangedHUD = skip
            ExportTuning.pipelinesFrames = pipe
            ExportTuning.surfaceBackedHUD = surface
            ExportTuning.parallelHUD = parallel
        }
    }

    private static let old = Config(name: "1.8.1", skip: false, pipe: false, surface: false, parallel: false)
    /// The app's settings (ExportTuning's defaults).
    private static let new = Config(name: "1.8.2", skip: ExportTuning.defaultSkipsUnchangedHUD,
                                    pipe: ExportTuning.defaultPipelinesFrames, surface: ExportTuning.defaultSurfaceBackedHUD,
                                    parallel: ExportTuning.defaultParallelHUD)
    /// Every switch on (the image checks cover each code path, whatever the defaults are).
    private static let allOn = Config(name: "all switches", skip: true, pipe: true, surface: true, parallel: true)
    /// End to end: 1.8.1 and 1.8.2 in turns (ABBA), five runs each.
    private static let configs = [old, new]
    private static let rounds = 5
    /// Compositor work only, one switch more at a time.
    private static let ablation = [
        old,
        Config(name: "skip", skip: true, pipe: false, surface: false, parallel: false),
        Config(name: "skip+surface", skip: true, pipe: false, surface: true, parallel: false),
        Config(name: "skip+parallel", skip: true, pipe: false, surface: false, parallel: true),
        Config(name: "skip+surface+parallel", skip: true, pipe: false, surface: true, parallel: true)
    ]

    private struct Run {
        let seconds: Double
        let peakMB: Double
        let summary: String
        let fileMB: Double
    }

    /// One export (T0 call → T3 checked MP4), its stage timings and peak memory.
    @MainActor
    private func timedExport(_ start: (URL, ExportControl, @escaping (Double) -> Void,
                                       @escaping (Result<URL, Error>) -> Void) -> Void,
                             output: URL) async throws -> Run {
        let control = ExportControl()
        let sampler = Task.detached {
            var highest = 0.0
            while !Task.isCancelled {
                highest = max(highest, ExportSpeedTests.footprintMB())
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return highest
        }
        let clock = ContinuousClock()
        let began = clock.now
        let result = try await ExportRecorder().run { progress, completion in
            start(output, control, progress, completion)
        }
        let total = Self.seconds(clock.now - began)
        sampler.cancel()
        let peak = await sampler.value
        let bytes = (try? result.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Run(seconds: total, peakMB: peak, summary: control.timings.summary, fileMB: Double(bytes) / 1_048_576)
    }

    // MARK: A1: speed, 1.8.1 vs 1.8.2 on the same machine

    @MainActor
    func testExportSpeedComparison() async throws {
        var report: [String] = []
        for material in Self.materials {
            let source = work.appendingPathComponent("\(material.name).mp4")
            try await TestVideoFactory.makeVideo(url: source, size: material.size, duration: material.seconds, fps: material.fps)
            let samples = Self.dive(covering: material.seconds)
            let settings = Self.depthSettings(samples: samples)
            var times: [String: [Double]] = [:]
            var peaks: [String: Double] = [:]
            var failures: [String: Int] = [:]
            var reference: URL?
            for round in 0..<Self.rounds {
                // A B B A …: machine load drifts hit both alike.
                let order = round % 2 == 0 ? Self.configs : Self.configs.reversed()
                for config in order {
                    config.apply()
                    let output = work.appendingPathComponent("\(material.name)-\(config.name)-\(round).mp4")
                    do {
                        let run = try await timedExport({ output, control, progress, completion in
                            DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20,
                                                       sync: try! TimelineSync(offsetSeconds: 0), settings: settings,
                                                       aspect: .original, outputURL: output, control: control,
                                                       progress: progress, completion: completion)
                        }, output: output)
                        times[config.name, default: []].append(run.seconds)
                        peaks[config.name] = max(peaks[config.name] ?? 0, run.peakMB)
                        print(String(format: "[speed] %@ %@ round %ld: T3-T0 %.2f s, file %.1f MB, peak %.0f MB | %@",
                                     material.name, config.name, round, run.seconds, run.fileMB, run.peakMB, run.summary))
                        // Same picture whatever the switches (compared with the 1.8.1 output).
                        if config.name == Self.old.name, reference == nil {
                            reference = output
                        } else if let reference, config.name == Self.new.name, round <= 1 {
                            try await assertSameVideo(reference, output, label: "\(material.name) \(config.name)",
                                                      times: [0.5, material.seconds / 2, material.seconds - 0.5])
                        }
                    } catch {
                        failures[config.name, default: 0] += 1
                        print("[speed] \(material.name) \(config.name) round \(round) FAILED: \(error.localizedDescription)")
                    }
                    if output != reference { try? FileManager.default.removeItem(at: output) }
                }
            }
            ExportTuning.restoreDefaults()
            for config in Self.configs {
                let values = times[config.name] ?? []
                print(String(format: "[speed] %@ %@: median %.2f s (runs %@), peak %.0f MB, failures %ld/%ld",
                             material.name, config.name, Self.median(values),
                             values.map { String(format: "%.2f", $0) }.joined(separator: "/"),
                             peaks[config.name] ?? 0, failures[config.name] ?? 0, Self.rounds))
                XCTAssertEqual(failures[config.name] ?? 0, 0, "\(material.name) \(config.name)")
            }
            let before = Self.median(times[Self.old.name] ?? [])
            let after = Self.median(times[Self.new.name] ?? [])
            if before > 0 {
                let line = String(format: "[speed] RESULT %@: 1.8.1 %.2f s → 1.8.2 %.2f s, improvement %.1f%%",
                                  material.name, before, after, (before - after) / before * 100)
                report.append(line)
            }
            if let reference { try? FileManager.default.removeItem(at: reference) }
            try? FileManager.default.removeItem(at: source)
        }
        report.forEach { print($0) }
    }

    /// The pool HUD: 1.8.1 vs 1.8.2, three runs each in turns.
    @MainActor
    func testPoolExportSpeedComparison() async throws {
        let material = Self.materials[0]
        let source = work.appendingPathComponent("pool-\(material.name).mp4")
        try await TestVideoFactory.makeVideo(url: source, size: material.size, duration: material.seconds, fps: material.fps)
        let timeline = try Self.poolTimeline(seconds: material.seconds)
        var settings = PoolHUDSettings()
        settings.visibility["averageSpeed"] = true
        var times: [String: [Double]] = [:]
        var reference: URL?
        for round in 0..<Self.rounds {
            for config in (round % 2 == 0 ? [Self.old, Self.new] : [Self.new, Self.old]) {
                config.apply()
                let output = work.appendingPathComponent("pool-\(config.name)-\(round).mp4")
                let run = try await timedExport({ output, control, progress, completion in
                    DiveVideoExporter().exportPool(videoURL: source, timeline: timeline, settings: settings, aspect: .original,
                                                   outputURL: output, control: control, progress: progress, completion: completion)
                }, output: output)
                times[config.name, default: []].append(run.seconds)
                print(String(format: "[speed] pool %@ %@ round %ld: T3-T0 %.2f s, peak %.0f MB | %@",
                             material.name, config.name, round, run.seconds, run.peakMB, run.summary))
                if config.name == Self.old.name, reference == nil {
                    reference = output
                } else if let reference, config.name == Self.new.name, round <= 1 {
                    try await assertSameVideo(reference, output, label: "pool \(config.name)", times: [1, 5, 9])
                }
                if output != reference { try? FileManager.default.removeItem(at: output) }
            }
        }
        ExportTuning.restoreDefaults()
        let before = Self.median(times[Self.old.name] ?? [])
        let after = Self.median(times[Self.new.name] ?? [])
        print(String(format: "[speed] RESULT pool %@: 1.8.1 %.2f s (runs %@) → 1.8.2 %.2f s (runs %@), improvement %.1f%%",
                     material.name, before, (times[Self.old.name] ?? []).map { String(format: "%.2f", $0) }.joined(separator: "/"),
                     after, (times[Self.new.name] ?? []).map { String(format: "%.2f", $0) }.joined(separator: "/"),
                     before > 0 ? (before - after) / before * 100 : 0))
    }

    /// Two exports show the same frames (the speed switches and the renderer change no pixel
    /// beyond rounding), with the same size, frame rate and codec.
    private func assertSameVideo(_ a: URL, _ b: URL, label: String, times: [Double],
                                 limit: Double = 1.5) async throws {
        let sizeA = try await TestVideoFactory.videoSize(of: a)
        let sizeB = try await TestVideoFactory.videoSize(of: b)
        XCTAssertEqual(sizeA, sizeB, label)
        let formatA = await ExportFrameRate.summary(of: a)
        let formatB = await ExportFrameRate.summary(of: b)
        XCTAssertEqual(formatA, formatB, "\(label): frame rate and codec")
        let compare = CGSize(width: sizeA.width / 4, height: sizeA.height / 4)
        for time in times {
            let frameA = try await TestVideoFactory.frame(of: a, at: time, maximumSize: CGSize(width: 4000, height: 4000))
            let frameB = try await TestVideoFactory.frame(of: b, at: time, maximumSize: CGSize(width: 4000, height: 4000))
            let difference = PixelCompare.meanDifference(try XCTUnwrap(frameA.cgImage), try XCTUnwrap(frameB.cgImage), size: compare)
            print(String(format: "[speed] same picture %@ at %.2f s: mean difference %.3f (%@)", label, time, difference, formatB ?? ""))
            XCTAssertLessThan(difference, limit, "\(label) at \(time) s")
        }
    }

    // MARK: A1: compositor work per frame, switch by switch

    /// The compositor's own work for every frame (HUD + placing it over the frame + drawing
    /// into the output buffer), without decoding and encoding, which the switches do not
    /// change. Three rounds per setting in turns; milliseconds per frame.
    @MainActor
    func testCompositorWorkPerFrameBySwitch() throws {
        let samples = Self.dive(covering: 10)
        let settings = Self.depthSettings(samples: samples)
        let sync = try TimelineSync(offsetSeconds: 0)
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
        let cases: [(name: String, size: CGSize, fps: Double, seconds: Double)] = [
            ("1080p-portrait-30fps", CGSize(width: 1080, height: 1920), 30, 10),
            ("4k-landscape-30fps", CGSize(width: 3840, height: 2160), 30, 5),
            ("1080p-landscape-60fps", CGSize(width: 1920, height: 1080), 60, 10)
        ]
        for test in cases {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, Int(test.size.width), Int(test.size.height), kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                                 kCVPixelBufferMetalCompatibilityKey as String: true] as CFDictionary, &buffer)
            let output = try XCTUnwrap(buffer)
            let canvas = CGRect(origin: .zero, size: test.size)
            let background = CIImage(color: CIColor(red: 0.05, green: 0.25, blue: 0.4)).cropped(to: canvas)
            let frames = Int(test.fps * test.seconds)
            var perFrame: [String: [Double]] = [:]
            var draws: [String: Int] = [:]
            for round in 0..<3 {
                let order = (0..<Self.ablation.count).map { Self.ablation[($0 + round) % Self.ablation.count] }
                for config in order {
                    config.apply()
                    let renderer = HUDOverlayRenderer(root: DiveVideoExporter.committedHUD {
                        DiveVideoExporter().makeHUDLayer(size: test.size, samples: samples, maximumDepth: 20,
                                                         videoDuration: test.seconds, sync: sync, settings: settings)
                    })
                    let clock = ContinuousClock()
                    let began = clock.now
                    for frame in 0..<frames {
                        autoreleasepool {
                            let image = renderer.overlay(at: Double(frame) / test.fps).composited(over: background)
                            context.render(image, to: output, bounds: canvas, colorSpace: nil)
                        }
                    }
                    perFrame[config.name, default: []].append(Self.seconds(clock.now - began) / Double(frames) * 1000)
                    draws[config.name] = renderer.drawCount
                }
            }
            ExportTuning.restoreDefaults()
            for config in Self.ablation {
                let values = perFrame[config.name] ?? []
                print(String(format: "[speed] compositor %@ %@: median %.2f ms per frame (runs %@), %ld images drawn",
                             test.name, config.name, Self.median(values),
                             values.map { String(format: "%.1f", $0) }.joined(separator: "/"), draws[config.name] ?? 0))
            }
            let before = Self.median(perFrame[Self.old.name] ?? [])
            let best = Self.ablation.dropFirst().map { ($0.name, Self.median(perFrame[$0.name] ?? [])) }
            for (name, value) in best where before > 0 {
                print(String(format: "[speed] RESULT compositor %@ %@: %.2f → %.2f ms per frame, %.1f%%",
                             test.name, name, before, value, (before - value) / before * 100))
            }
            XCTAssertEqual(Set(draws.values).count, 1, "every setting draws the same images")
        }
    }

    // MARK: A2: the HUD images are the same with and without the switches

    @MainActor
    func testSwitchesDrawTheSameHUDImages() throws {
        let samples = Self.dive(covering: 12)
        let settings = Self.depthSettings(samples: samples)
        let sync = try TimelineSync(offsetSeconds: 0)
        // Forwards, backwards (the cache) and a jump, like scrubbing and an export.
        let times: [Double] = stride(from: 0.0, through: 12.0, by: 0.2).map { $0 } + [11.0, 6.0, 6.1, 0.5, 9.73, 12.0]
        for size in [CGSize(width: 1080, height: 1920), CGSize(width: 3840, height: 2160)] {
            func renderer() -> HUDOverlayRenderer {
                HUDOverlayRenderer(root: DiveVideoExporter.committedHUD {
                    DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 20, videoDuration: 12,
                                                     sync: sync, settings: settings)
                })
            }
            let before = renderer(), after = renderer()
            var worst = 0.0, total = 0.0
            for time in times {
                Self.old.apply()
                let a = try XCTUnwrap(before.still(at: time))
                Self.allOn.apply()
                let b = try XCTUnwrap(after.still(at: time))
                let compare = CGSize(width: size.width / (size.width > 2000 ? 4 : 2), height: size.height / (size.width > 2000 ? 4 : 2))
                let difference = PixelCompare.meanDifference(a, b, size: compare)
                worst = max(worst, difference)
                total += difference
            }
            ExportTuning.restoreDefaults()
            print(String(format: "[speed] HUD images %.0f×%.0f, 1.8.1 vs 1.8.2: mean %.4f, worst %.4f over %ld times; drawn %ld vs %ld",
                         size.width, size.height, total / Double(times.count), worst, times.count,
                         before.drawCount, after.drawCount))
            XCTAssertLessThan(worst, 0.5, "the HUD must look the same")
            XCTAssertEqual(before.drawCount, after.drawCount, "the same images are drawn (no extra, no missing)")
        }
        // The pool HUD too.
        let timeline = try Self.poolTimeline(seconds: 10)
        var pool = PoolHUDSettings()
        pool.visibility["averageSpeed"] = true
        let size = CGSize(width: 1920, height: 1080)
        let before = HUDOverlayRenderer(root: PoolHUDLayerBuilder(timeline: timeline, settings: pool, videoDuration: 10).makeLayer(size: size))
        let after = HUDOverlayRenderer(root: PoolHUDLayerBuilder(timeline: timeline, settings: pool, videoDuration: 10).makeLayer(size: size))
        var worst = 0.0
        for time in stride(from: 0.0, through: 10.0, by: 0.25) {
            Self.old.apply()
            let a = try XCTUnwrap(before.still(at: time))
            Self.allOn.apply()
            let b = try XCTUnwrap(after.still(at: time))
            worst = max(worst, PixelCompare.meanDifference(a, b, size: CGSize(width: 960, height: 540)))
        }
        ExportTuning.restoreDefaults()
        print(String(format: "[speed] pool HUD images 1.8.1 vs 1.8.2: worst %.4f; drawn %ld vs %ld", worst, before.drawCount, after.drawCount))
        XCTAssertLessThan(worst, 0.5)
        XCTAssertEqual(before.drawCount, after.drawCount)
    }

    // MARK: A2: the CPU renderer (background) draws the same frames

    @MainActor
    func testCPURendererExportsTheSameVideo() async throws {
        let source = work.appendingPathComponent("cpu-source.mp4")
        try await TestVideoFactory.makeVideo(url: source, size: CGSize(width: 720, height: 1280), duration: 4)
        let samples = Self.dive(covering: 4)
        let settings = Self.depthSettings(samples: samples)
        let sync = try TimelineSync(offsetSeconds: 0)
        var outputs: [Bool: URL] = [:]
        for cpu in [false, true] {
            ExportRenderPolicy.shared.forceCPU(cpu)
            let output = work.appendingPathComponent("cpu-\(cpu).mp4")
            let run = try await timedExport({ output, control, progress, completion in
                DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20, sync: sync, settings: settings,
                                           aspect: .vertical916, outputURL: output, control: control,
                                           progress: progress, completion: completion)
            }, output: output)
            print(String(format: "[speed] depth export with the %@ renderer: %.2f s | %@", cpu ? "CPU" : "GPU", run.seconds, run.summary))
            outputs[cpu] = output
        }
        ExportRenderPolicy.shared.forceCPU(false)
        try await assertSameVideo(try XCTUnwrap(outputs[false]), try XCTUnwrap(outputs[true]), label: "CPU vs GPU depth",
                                  times: [0.2, 1.5, 2.0, 3.5])

        // The CPU frames are also the video plus the HUD of their time (like ExportPipelineTests).
        let cpuOutput = try XCTUnwrap(outputs[true])
        let size = try await TestVideoFactory.videoSize(of: cpuOutput)
        let renderer = HUDOverlayRenderer(root: DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 20,
                                                                                videoDuration: 4, sync: sync, settings: settings))
        for time in [0.5, 2.0, 3.5] {
            let sourceFrame = try await TestVideoFactory.frame(of: source, at: time, maximumSize: CGSize(width: 4000, height: 4000))
            let exportedFrame = try await TestVideoFactory.frame(of: cpuOutput, at: time, maximumSize: CGSize(width: 4000, height: 4000))
            let exported = try XCTUnwrap(exportedFrame.cgImage)
            let background = CIImage(cgImage: try XCTUnwrap(sourceFrame.cgImage), options: [.colorSpace: NSNull()])
            let expected = try XCTUnwrap(renderer.still(at: time, background: background, colorSpace: exported.colorSpace))
            let difference = PixelCompare.meanDifference(expected, exported, size: CGSize(width: 360, height: 640))
            print(String(format: "[speed] CPU frame %.1f s vs video + HUD: %.3f", time, difference))
            XCTAssertLessThan(difference, 5, "CPU-drawn frame at \(time) s")
        }

        // The pool export with the CPU renderer.
        let timeline = try Self.poolTimeline(seconds: 4)
        var pool: [Bool: URL] = [:]
        for cpu in [false, true] {
            ExportRenderPolicy.shared.forceCPU(cpu)
            let output = work.appendingPathComponent("pool-cpu-\(cpu).mp4")
            _ = try await ExportRecorder().run { progress, completion in
                DiveVideoExporter().exportPool(videoURL: source, timeline: timeline, settings: PoolHUDSettings(),
                                               aspect: .landscape169, outputURL: output, progress: progress, completion: completion)
            }
            pool[cpu] = output
        }
        ExportRenderPolicy.shared.forceCPU(false)
        try await assertSameVideo(try XCTUnwrap(pool[false]), try XCTUnwrap(pool[true]), label: "CPU vs GPU pool", times: [0.5, 2.0, 3.5])
    }

    /// Switching between GPU and CPU in the middle of an export (the app leaving and coming
    /// back) gives one valid video with the same frames.
    @MainActor
    func testSwitchingRendererDuringAnExport() async throws {
        let source = work.appendingPathComponent("switch-source.mp4")
        try await TestVideoFactory.makeVideo(url: source, size: CGSize(width: 1080, height: 1920), duration: 6)
        let samples = Self.dive(covering: 6)
        let settings = Self.depthSettings(samples: samples)
        let reference = work.appendingPathComponent("switch-reference.mp4")
        _ = try await ExportRecorder().run { progress, completion in
            DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20, sync: try! TimelineSync(offsetSeconds: 0),
                                       settings: settings, aspect: .original, outputURL: reference, progress: progress, completion: completion)
        }
        let output = work.appendingPathComponent("switch.mp4")
        let control = ExportControl()
        let flipper = Task.detached {
            for index in 0..<40 {
                ExportRenderPolicy.shared.forceCPU(index % 2 == 0)
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            ExportRenderPolicy.shared.forceCPU(false)
        }
        _ = try await ExportRecorder().run { progress, completion in
            DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20, sync: try! TimelineSync(offsetSeconds: 0),
                                       settings: settings, aspect: .original, outputURL: output, control: control,
                                       progress: progress, completion: completion)
        }
        flipper.cancel()
        _ = await flipper.value
        ExportRenderPolicy.shared.forceCPU(false)
        print("[speed] GPU/CPU switching export: \(control.timings.summary)")
        XCTAssertGreaterThan(control.timings.cpuFrames, 0, "some frames were drawn by the CPU")
        XCTAssertLessThan(control.timings.cpuFrames, control.timings.frames, "and some by the GPU")
        try await assertSameVideo(reference, output, label: "GPU/CPU switching", times: [0.5, 1.5, 2.5, 3.5, 4.5, 5.5])
    }

    // MARK: A3: cancelling in each stage

    @MainActor
    func testCancellingInEachStageLeavesNoFile() async throws {
        let source = work.appendingPathComponent("cancel-source.mp4")
        try await TestVideoFactory.makeVideo(url: source, size: CGSize(width: 1080, height: 1920), duration: 6)
        let samples = Self.dive(covering: 6)
        let settings = Self.depthSettings(samples: samples)
        for stage in ["preparing", "encoding", "validating"] {
            let output = work.appendingPathComponent("cancel-\(stage).mp4")
            let control = ExportControl()
            let stages = StageRecorder()
            control.onStage = { reached in
                stages.add(reached)
                if stage == "preparing", reached == .preparing { control.cancel() }
                if stage == "validating", reached == .validating { control.cancel() }
            }
            let recorder = ExportRecorder()
            var cancelled = false
            do {
                _ = try await recorder.run { progress, completion in
                    DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20,
                                               sync: try! TimelineSync(offsetSeconds: 0), settings: settings, aspect: .original,
                                               outputURL: output, control: control,
                                               progress: { value in
                                                   progress(value)
                                                   if stage == "encoding", value > 0.2 { control.cancel() }
                                               }, completion: completion)
                }
            } catch is CancellationError {
                cancelled = true
            } catch {
                print("[speed] cancel in \(stage): other error \(error)")
            }
            print("[speed] cancel in \(stage): cancelled \(cancelled), stages \(stages.values), last progress \(recorder.progressValues.last ?? -1)")
            XCTAssertTrue(cancelled, "\(stage): ends as cancelled")
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "\(stage): no file is left")
            XCTAssertNotEqual(recorder.progressValues.last, 1, "\(stage): never reports 100%")
        }
        // The next export after a cancel works normally.
        let output = work.appendingPathComponent("after-cancel.mp4")
        let result = try await ExportRecorder().run { progress, completion in
            DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20, sync: try! TimelineSync(offsetSeconds: 0),
                                       settings: settings, aspect: .original, outputURL: output, progress: progress, completion: completion)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.path))
    }

    /// Progress reaches 1 only after the MP4 checks (1.8.2; before, 1 came first).
    @MainActor
    func testProgressReachesOneOnlyAfterTheChecks() async throws {
        let source = work.appendingPathComponent("progress-source.mp4")
        try await TestVideoFactory.makeVideo(url: source, size: CGSize(width: 720, height: 1280), duration: 3)
        let samples = Self.dive(covering: 3)
        let control = ExportControl()
        let events = EventRecorder()
        control.onStage = { events.add("stage:\($0)") }
        _ = try await ExportRecorder().run { progress, completion in
            DiveVideoExporter().export(videoURL: source, samples: samples, maximumDepth: 20, sync: try! TimelineSync(offsetSeconds: 0),
                                       settings: Self.depthSettings(samples: samples), aspect: .original, outputURL: work.appendingPathComponent("progress.mp4"),
                                       control: control,
                                       progress: { value in
                                           progress(value)
                                           if value >= 1 { events.add("progress:1") }
                                       }, completion: completion)
        }
        let order = events.values
        print("[speed] stage order: \(order)")
        let validating = try XCTUnwrap(order.firstIndex(of: "stage:validating"))
        let done = try XCTUnwrap(order.firstIndex(of: "progress:1"))
        XCTAssertLessThan(validating, done)
        XCTAssertEqual(order.filter { $0 == "progress:1" }.count, 1)
        XCTAssertEqual(order.first, "stage:preparing")
    }
}

final class StageRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [ExportControl.Stage] = []
    func add(_ stage: ExportControl.Stage) { lock.lock(); list.append(stage); lock.unlock() }
    var values: [ExportControl.Stage] { lock.lock(); defer { lock.unlock() }; return list }
}

final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ value: String) { lock.lock(); list.append(value); lock.unlock() }
    var values: [String] { lock.lock(); defer { lock.unlock() }; return list }
}
