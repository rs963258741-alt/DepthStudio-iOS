import Foundation
import AVFoundation
import CoreImage

// MARK: - Speed switches (1.8.2)

/// 1.8.2 export speed changes, each with its own switch (all off = the 1.8.1 drawing path;
/// the performance test compares both in the same build, on the same machine). None of
/// them changes the output: same size, frame rate, codec preset, HUD and checks.
///
/// Measured on the CI simulator (ExportSpeedTests, DELIVERY-1.8.2.md) none gave a
/// reproducible gain there (no real GPU, software encoder, three cores), so all are off by
/// default and the person can turn them on together with 「加速輸出（實驗）」 to compare
/// on an iPhone.
enum ExportTuning {
    static let defaultSkipsUnchangedHUD = false
    static let defaultPipelinesFrames = false
    static let defaultSurfaceBackedHUD = false
    static let defaultParallelHUD = false

    /// 「加速輸出（實驗）」 (both modes): every switch on for the next export.
    static let fastExportKey = "depthstudio.export.fast-experimental"

    /// At the start of an export: the person's choice, or the defaults.
    static func applyStoredChoice(_ store: UserDefaults = .standard) {
        if store.bool(forKey: fastExportKey) { setAll(true) } else { restoreDefaults() }
    }

    /// A frame whose HUD texts and on/off parts are the same as before (or were drawn
    /// before) touches no layer: no CATransaction, no text update, no displayIfNeeded.
    /// Off = 1.8.1: every text layer of every item was updated and committed on every frame.
    static var skipsUnchangedHUD = defaultSkipsUnchangedHUD
    /// The GPU draws a frame while the compositor prepares the next frame's HUD.
    /// Off = 1.8.1: each frame waited for its drawing before the next one started.
    static var pipelinesFrames = defaultPipelinesFrames
    /// HUD images are drawn into IOSurface-backed pixel buffers that the GPU reads in place.
    /// Off = 1.8.1: CGImages, which Core Image uploads again for every frame.
    static var surfaceBackedHUD = defaultSurfaceBackedHUD
    /// The HUD parts that change in a frame are drawn at the same time on several CPU cores
    /// (each part is its own layer subtree; the images are the same). Needs skipsUnchangedHUD.
    /// Off = one after another, as in 1.8.1.
    static var parallelHUD = defaultParallelHUD

    static func restoreDefaults() {
        skipsUnchangedHUD = defaultSkipsUnchangedHUD
        pipelinesFrames = defaultPipelinesFrames
        surfaceBackedHUD = defaultSurfaceBackedHUD
        parallelHUD = defaultParallelHUD
    }

    static func setAll(_ on: Bool) {
        skipsUnchangedHUD = on
        pipelinesFrames = on
        surfaceBackedHUD = on
        parallelHUD = on
    }

    static var label: String {
        "skip=\(skipsUnchangedHUD ? 1 : 0) pipe=\(pipelinesFrames ? 1 : 0) surface=\(surfaceBackedHUD ? 1 : 0) parallel=\(parallelHUD ? 1 : 0)"
    }
}

// MARK: - GPU or CPU drawing

/// Whether the compositor may draw with the GPU. iOS does not let an app use the GPU in
/// the background (iPhones have no Background GPU Access for continued processing tasks),
/// so while the app is not active the frames are drawn by Core Image's CPU renderer; the
/// result is the same picture (checked by the tests), only slower.
final class ExportRenderPolicy: @unchecked Sendable {
    static let shared = ExportRenderPolicy()

    private let lock = NSLock()
    private var appActive = true
    private var backgroundGPU = false
    private var forcedCPU = false

    /// The app became active / will resign active (main thread notifications).
    func setAppActive(_ active: Bool) { locked { appActive = active } }
    /// The system granted GPU use to the running background task (devices that support it).
    func setBackgroundGPU(_ granted: Bool) { locked { backgroundGPU = granted } }
    /// Tests: draw every frame with the CPU renderer.
    func forceCPU(_ on: Bool) { locked { forcedCPU = on } }

    var usesGPU: Bool { locked { !forcedCPU && (appActive || backgroundGPU) } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

// MARK: - Timings

/// Where the time of one export goes (T0 export pressed, T1 composing/encoding starts,
/// T2 encoding done, T3 MP4 checked). Composing and encoding run at the same time, so
/// `encode` is the wall-clock time of both; `hud` and `draw` are the compositor's own
/// time per part (summed over frames).
final class ExportTimings: @unchecked Sendable {
    private let lock = NSLock()
    private var marks: [String: Double] = [:]
    private var order: [String] = []
    private(set) var frames = 0
    private(set) var cpuFrames = 0
    private(set) var gpuFailures = 0
    private(set) var hudSeconds = 0.0
    private(set) var drawSeconds = 0.0
    /// Most frames the compositor had at once (started, not finished): how much the export
    /// session lets frames overlap.
    private(set) var mostInFlight = 0
    private var inFlight = 0

    func frameStarted() {
        lock.lock()
        inFlight += 1
        mostInFlight = max(mostInFlight, inFlight)
        lock.unlock()
    }


    func set(_ name: String, _ seconds: Double) {
        lock.lock()
        if marks[name] == nil { order.append(name) }
        marks[name] = seconds
        lock.unlock()
    }

    func value(_ name: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return marks[name]
    }

    func addFrame(hud: Double, draw: Double, cpu: Bool) {
        lock.lock()
        frames += 1
        inFlight = max(0, inFlight - 1)
        if cpu { cpuFrames += 1 }
        hudSeconds += hud
        drawSeconds += draw
        lock.unlock()
    }

    func addGPUFailure() {
        lock.lock()
        gpuFailures += 1
        lock.unlock()
    }

    /// 「prepare 0.21 s, hud-build 0.05 s, encode 9.80 s, validate 0.31 s; 300 frames: HUD 3.1 ms + draw 12.4 ms」
    var summary: String {
        lock.lock()
        defer { lock.unlock() }
        let stages = order.map { String(format: "%@ %.2f s", $0, marks[$0] ?? 0) }.joined(separator: ", ")
        guard frames > 0 else { return stages }
        return stages + String(format: "; %ld frames (%ld CPU, %ld GPU failures, up to %ld at once): HUD %.1f ms + draw %.1f ms per frame",
                               frames, cpuFrames, gpuFailures, mostInFlight, hudSeconds / Double(frames) * 1000,
                               drawSeconds / Double(frames) * 1000)
    }
}

// MARK: - Control

/// One export's handle: cancels it in any stage (preparing, encoding, checking), reports
/// the stage, and collects the timings. Cancelling is final: the output file is removed
/// and the export ends with `CancellationError`.
final class ExportControl: @unchecked Sendable {
    enum Stage: Equatable {
        case preparing
        case encoding
        case validating
    }

    let timings = ExportTimings()
    /// Called on any thread when the stage changes.
    var onStage: ((Stage) -> Void)?

    private let lock = NSLock()
    private var cancelled = false
    private var session: AVAssetExportSession?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let running = session
        lock.unlock()
        running?.cancelExport()
    }

    /// Keeps the session to cancel; false (and the session is not started) once cancelled.
    func attach(_ session: AVAssetExportSession) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return false }
        self.session = session
        return true
    }

    func detach() {
        lock.lock()
        session = nil
        lock.unlock()
    }

    func checkCancelled() throws {
        if isCancelled { throw CancellationError() }
    }

    func report(_ stage: Stage) { onStage?(stage) }
}
