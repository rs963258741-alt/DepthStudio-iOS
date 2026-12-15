import Foundation
import Observation
import Photos
import SwiftUI
import UIKit
#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

// MARK: - Job model (1.8.2)

/// Which screen started an export (深度潛水 or 泳池平潛).
enum ExportJobMode: String, Codable {
    case dive
    case pool
}

/// Whether the export may continue while the person uses another app.
enum ExportBackground: Equatable {
    /// Asking the system (the export has already started).
    case requesting
    /// The system runs the export as a background task: the person may switch apps.
    case background
    /// The system did not take the task: the export runs while the app is open.
    case foregroundOnly(String)
}

/// The result of saving a checked MP4 to Photos.
enum ExportSaveResult: Equatable {
    case saved
    /// No permission to add to Photos (denied or restricted).
    case notAuthorized
    case failed(String)
    /// The MP4 finished in the background before Photos permission was asked: asked (and
    /// saved) when the app is back in front.
    case waitingForForeground
    /// The app was closed while saving: it is not known whether Photos has the video.
    case unknown
}

enum ExportJobPhase: Equatable {
    case preparing
    case encoding(Double)
    case validating
    case saving
    case finished(ExportSaveResult)
    case failed(String)
    case cancelled(String)
    case interrupted(String)

    /// Preparing, encoding or checking: the MP4 is not done yet.
    var isExporting: Bool {
        switch self {
        case .preparing, .encoding, .validating: return true
        default: return false
        }
    }

    var isRunning: Bool { isExporting || self == .saving }
}

struct ExportJob: Equatable {
    let id: UUID
    let mode: ExportJobMode
    var phase: ExportJobPhase
    var background: ExportBackground
    var outputURL: URL
    let originalName: String
    /// 「9:16・1080 × 1920（1080P，依來源畫質）」, fixed when the export started.
    let specText: String
    let startedAt: Date
    var encodingStartedAt: Date?
    var encodingProgress: Double = 0
    /// T3 − T0 and T4 − T0 (seconds).
    var checkedAfter: Double?
    var savedAfter: Double?
    /// 「60 FPS・HEVC」 of the checked MP4.
    var formatSummary: String?
    var cancelRequested = false
    /// Shown from the record of an earlier launch.
    var restored = false

    /// A checked MP4 exists (to share or save).
    var hasVideo: Bool {
        if case .finished = phase { return FileManager.default.fileExists(atPath: outputURL.path) }
        return false
    }
}

/// What is kept across launches, to tell what happened to an export when the app was
/// closed (force-quit from the app switcher ends the system task without telling the app).
struct ExportJobRecord: Codable, Equatable {
    enum State: String, Codable {
        /// Preparing, encoding or checking: an unfinished file at `path`.
        case running
        /// Writing to Photos.
        case saving
        /// A checked MP4 not in Photos, kept at `path`.
        case unsaved
    }

    var id: UUID
    var mode: ExportJobMode
    var state: State
    var path: String
    var originalName: String
    var specText: String
    var startedAt: Date
}

// MARK: - System hooks (replaced in tests)

/// A system task that keeps an export running in the background (thread-safe).
protocol ExportSystemTask: AnyObject {
    /// The system granted the GPU to the task (devices with Background GPU Access).
    var gpuGranted: Bool { get }
    /// `handler` runs on the main thread when the system stops the task (the person
    /// cancelled it in the system's progress UI, or the system needs the resources); at once
    /// if that already happened.
    func setExpirationHandler(_ handler: @escaping () -> Void)
    func update(fraction: Double, subtitle: String)
    /// Ends the task; only the first call counts.
    func complete(success: Bool)
}

@MainActor
protocol ExportBackgroundProvider {
    /// Asks the system to run `jobID` as a background task. Returns nil when the request
    /// was accepted (then `launched` is called if and when the system starts it), or the
    /// reason it cannot.
    func request(jobID: UUID, title: String, subtitle: String,
                 launched: @escaping @MainActor (ExportSystemTask) -> Void) -> String?
    /// How long to wait for the system to start an accepted task before telling the
    /// person to stay in the app.
    var launchTimeout: Double { get }
}

/// The short extra time iOS gives an app that leaves the screen (UIKit background task).
@MainActor
protocol ExportGraceTasks {
    func begin(expired: @escaping @MainActor () -> Void) -> Int
    func end(_ id: Int)
}

@MainActor
protocol ExportPhotoSaving {
    func authorizationStatus() -> PHAuthorizationStatus
    func requestAuthorization() async -> PHAuthorizationStatus
    func save(_ url: URL) async throws
}

struct SystemPhotoSaver: ExportPhotoSaving {
    func authorizationStatus() -> PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .addOnly) }

    func requestAuthorization() async -> PHAuthorizationStatus {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { continuation.resume(returning: $0) }
        }
    }

    func save(_ url: URL) async throws { try await PhotoLibrarySaver.saveNewVideo(at: url) }
}

struct UIKitGraceTasks: ExportGraceTasks {
    func begin(expired: @escaping @MainActor () -> Void) -> Int {
        let identifier = UIApplication.shared.beginBackgroundTask(withName: "DepthStudio export") {
            MainActor.assumeIsolated { expired() }
        }
        return identifier.rawValue
    }

    func end(_ id: Int) {
        let identifier = UIBackgroundTaskIdentifier(rawValue: id)
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
    }
}

/// Below iOS 26 (or built without its SDK): no background task, the export stays in front.
struct NoBackgroundProvider: ExportBackgroundProvider {
    var reason = "需要 iOS 26 以上才能在背景完成輸出"
    func request(jobID: UUID, title: String, subtitle: String,
                 launched: @escaping @MainActor (ExportSystemTask) -> Void) -> String? { reason }
    var launchTimeout: Double { 0 }
}

#if compiler(>=6.2) && canImport(BackgroundTasks)
/// iOS 26: BGContinuedProcessingTask, started by the person's tap while the app is in
/// front. The request uses the `.fail` strategy (start now or not at all); the export
/// itself starts at once and the task only carries it (and shows its progress) once the
/// system starts the task. The GPU is asked for only where the device and the app's
/// signing allow it (not on iPhone); otherwise the compositor draws with the CPU in the
/// background.
@available(iOS 26.0, *)
struct ContinuedProcessingProvider: ExportBackgroundProvider {
    /// Must match BGTaskSchedulerPermittedIdentifiers (AppInfo.plist): the bundle ID, then
    /// ".export." and a new UUID for every export (an identifier is registered only once).
    static let prefix = "com.bananaflow.depthstudio.export."

    var launchTimeout: Double { 2.5 }

    func request(jobID: UUID, title: String, subtitle: String,
                 launched: @escaping @MainActor (ExportSystemTask) -> Void) -> String? {
        let identifier = Self.prefix + jobID.uuidString
        let wantsGPU = BGTaskScheduler.supportedResources.contains(.gpu)
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil,
                                                         launchHandler: Self.launchHandler(wantsGPU: wantsGPU, launched: launched))
        guard registered else { return "系統沒有接受背景作業的登記" }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        if wantsGPU { request.requiredResources = .gpu }
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            return Self.reason(error)
        }
        return nil
    }

    /// Runs on a queue of the system's: the expiration handler is set first, then the
    /// task is handed to the manager on the main thread.
    nonisolated static func launchHandler(wantsGPU: Bool,
                                          launched: @escaping @MainActor (ExportSystemTask) -> Void) -> @Sendable (BGTask) -> Void {
        { task in
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let carrier = ContinuedProcessingCarrier(task: task, gpuGranted: wantsGPU)
            task.expirationHandler = { carrier.expire() }
            task.progress.totalUnitCount = 1000
            DispatchQueue.main.async {
                MainActor.assumeIsolated { launched(carrier) }
            }
        }
    }

    nonisolated static func reason(_ error: Error) -> String {
        let code = (error as NSError).code
        switch code {
        case 1: return "此裝置或目前的設定不提供背景作業，例如低耗電模式"
        case 2: return "系統的背景作業已達上限"
        case 3: return "App 沒有背景作業的權限"
        default: return "系統目前無法立即接手背景作業"
        }
    }
}

@available(iOS 26.0, *)
final class ContinuedProcessingCarrier: ExportSystemTask, @unchecked Sendable {
    private let task: BGContinuedProcessingTask
    let gpuGranted: Bool
    private let lock = NSLock()
    private var expired = false
    private var completed = false
    private var handler: (() -> Void)?

    init(task: BGContinuedProcessingTask, gpuGranted: Bool) {
        self.task = task
        self.gpuGranted = gpuGranted
    }

    func setExpirationHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        self.handler = handler
        let alreadyExpired = expired
        lock.unlock()
        if alreadyExpired { DispatchQueue.main.async { handler() } }
    }

    /// From the system (any thread): reported once, on the main thread.
    func expire() {
        lock.lock()
        guard !expired else { lock.unlock(); return }
        expired = true
        let current = handler
        lock.unlock()
        if let current { DispatchQueue.main.async { current() } }
    }

    func update(fraction: Double, subtitle: String) {
        task.progress.completedUnitCount = Int64((min(1, max(0, fraction)) * 1000).rounded())
        task.updateTitle(task.title, subtitle: subtitle)
    }

    func complete(success: Bool) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        lock.unlock()
        task.setTaskCompleted(success: success)
    }
}
#endif

// MARK: - Manager

/// The app's one export at a time (1.8.2), shared by 深度潛水 and 泳池平潛.
///
/// Pressing 輸出 starts the export at once and asks the system for a background task
/// (iOS 26: BGContinuedProcessingTask). Only when the system has started the task does the
/// screen say the person may switch apps; otherwise the export runs as before and the
/// screen says to stay in the app. Either way there is one export (one encoder), and the
/// job ends exactly once: done (checked MP4, then Photos), failed, cancelled or
/// interrupted. Late callbacks of an ended job are ignored.
@MainActor
@Observable
final class ExportJobManager {
    static let shared: ExportJobManager = {
        var provider: ExportBackgroundProvider = NoBackgroundProvider()
        #if compiler(>=6.2) && canImport(BackgroundTasks)
        if #available(iOS 26.0, *) { provider = ContinuedProcessingProvider() }
        #else
        provider = NoBackgroundProvider(reason: "此版本未包含 iOS 26 背景作業")
        #endif
        let manager = ExportJobManager(provider: provider, photos: SystemPhotoSaver(), grace: UIKitGraceTasks())
        manager.installLifecycleObservers()
        return manager
    }()

    static let recordKey = "depthstudio.export-job.v1"

    private(set) var job: ExportJob? = nil

    typealias Runner = (ExportControl, @escaping (Double) -> Void, @escaping (Result<URL, Error>) -> Void) -> Void

    private let provider: ExportBackgroundProvider
    private let photos: ExportPhotoSaving
    private let grace: ExportGraceTasks
    private let store: UserDefaults
    private let pendingDirectory: URL
    private let exportDirectory: URL
    private let isAppActive: @MainActor () -> Bool
    private let now: () -> Date

    private enum StopReason { case user, system, expired }

    /// The running job's handles (not shown).
    private final class Running {
        let id: UUID
        let control: ExportControl
        var task: ExportSystemTask?
        var graceID: Int?
        var stopReason: StopReason?
        var ended = false
        /// setTaskCompleted is called once (the system's stop, or the end).
        var taskCompleted = false
        init(id: UUID, control: ExportControl) { self.id = id; self.control = control }
    }

    @ObservationIgnored private var running: Running? = nil
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(provider: ExportBackgroundProvider, photos: ExportPhotoSaving, grace: ExportGraceTasks,
         store: UserDefaults = .standard,
         pendingDirectory: URL? = nil,
         exportDirectory: URL = ExportNaming.exportDirectory,
         isAppActive: @escaping @MainActor () -> Bool = { @MainActor in UIApplication.shared.applicationState == .active },
         now: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.photos = photos
        self.grace = grace
        self.store = store
        self.pendingDirectory = pendingDirectory ?? Self.defaultPendingDirectory
        self.exportDirectory = exportDirectory
        self.isAppActive = isAppActive
        self.now = now
        restore()
    }

    /// Checked MP4s that could not go to Photos are kept here (not the temporary folder,
    /// which iOS may empty) until saved, shared or replaced.
    static var defaultPendingDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DepthStudio Pending Exports", isDirectory: true)
    }

    // MARK: State for the screens

    /// An export is being made or saved (the 輸出 buttons of both modes are off).
    var isBusy: Bool { job?.phase.isRunning ?? false }

    func job(for mode: ExportJobMode) -> ExportJob? {
        guard let job, job.mode == mode else { return nil }
        return job
    }

    // MARK: Start

    /// Starts an export; nil if one is already running (a second tap joins the first).
    @discardableResult
    func start(mode: ExportJobMode, outputURL: URL, originalName: String, specText: String, run: Runner) -> UUID? {
        guard !isBusy else { return nil }
        releasePendingFile()
        let id = UUID()
        let control = ExportControl()
        let current = Running(id: id, control: control)
        running = current
        job = ExportJob(id: id, mode: mode, phase: .preparing, background: .requesting, outputURL: outputURL,
                        originalName: originalName, specText: specText, startedAt: now())
        saveRecord(.running)
        ExportRenderPolicy.shared.setBackgroundGPU(false)
        ExportTuning.applyStoredChoice()

        // Until the system task runs: the short time iOS gives when the app leaves.
        current.graceID = grace.begin { [weak self] in self?.graceExpired(id) }

        control.onStage = { [weak self] stage in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.stageChanged(id, stage) } }
        }
        run(control, { [weak self] value in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.progressChanged(id, value) } }
        }, { [weak self] result in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.exportEnded(id, result) } }
        })

        // Ask for the background task (after the export has started: the task only carries it).
        let reason = provider.request(jobID: id, title: "Depth Studio 輸出影片", subtitle: "正在準備影片…") { [weak self] task in
            self?.taskLaunched(id, task)
        }
        if let reason {
            setBackground(id, .foregroundOnly(reason))
        } else {
            let timeout = provider.launchTimeout
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self?.launchTimedOut(id)
            }
        }
        return id
    }

    // MARK: Person's actions

    /// 取消輸出: stops the export in any stage; it is not started again by itself.
    func cancel() {
        guard let current = running, !current.ended, let job, job.phase.isExporting else { return }
        current.stopReason = current.stopReason ?? .user
        self.job?.cancelRequested = true
        current.control.cancel()
    }

    /// 重試儲存: the checked MP4 to Photos again.
    func retrySave() {
        guard let job, case .finished(let result) = job.phase, result != .saved, job.hasVideo else { return }
        Task { await saveToPhotos(job.id, askingPermission: true) }
    }

    /// Forgets a finished, failed or cancelled job of `mode` (a new video was imported).
    /// A checked MP4 that is not in Photos is kept for this launch.
    func forgetFinished(mode: ExportJobMode) {
        guard let job, job.mode == mode, !job.phase.isRunning else { return }
        if case .finished(let result) = job.phase, result != .saved, job.hasVideo { return }
        self.job = nil
    }

    // MARK: Lifecycle

    func installLifecycleObservers() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            ExportRenderPolicy.shared.setAppActive(false)
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            ExportRenderPolicy.shared.setAppActive(true)
            MainActor.assumeIsolated { self?.appBecameActive() }
        })
    }

    /// Back in front: a video finished in the background asks for Photos permission now.
    func appBecameActive() {
        guard let job, job.phase == .finished(.waitingForForeground) else { return }
        Task { await saveToPhotos(job.id, askingPermission: true) }
    }

    // MARK: Events

    private func isCurrent(_ id: UUID) -> Running? {
        guard let current = running, current.id == id, !current.ended, job?.id == id else { return nil }
        return current
    }

    private func setBackground(_ id: UUID, _ value: ExportBackground) {
        guard isCurrent(id) != nil else { return }
        job?.background = value
    }

    private func taskLaunched(_ id: UUID, _ task: ExportSystemTask) {
        guard let current = isCurrent(id), job?.phase.isRunning == true else {
            // The export ended before the system started the task.
            task.complete(success: false)
            return
        }
        guard current.task == nil else {
            task.complete(success: false)
            return
        }
        current.task = task
        task.setExpirationHandler { [weak self] in
            MainActor.assumeIsolated { self?.systemStopped(id) }
        }
        ExportRenderPolicy.shared.setBackgroundGPU(task.gpuGranted)
        job?.background = .background
        updateTask()
        // The system task keeps the app running; the short UIKit time is not needed.
        if let graceID = current.graceID {
            current.graceID = nil
            grace.end(graceID)
        }
    }

    private func launchTimedOut(_ id: UUID) {
        guard isCurrent(id) != nil, job?.background == .requesting else { return }
        job?.background = .foregroundOnly("系統沒有立即接手背景作業")
    }

    private func stageChanged(_ id: UUID, _ stage: ExportControl.Stage) {
        guard isCurrent(id) != nil, job?.cancelRequested == false else { return }
        switch stage {
        case .preparing: job?.phase = .preparing
        case .encoding:
            job?.phase = .encoding(0)
            job?.encodingStartedAt = now()
        case .validating: job?.phase = .validating
        }
        updateTask()
    }

    private func progressChanged(_ id: UUID, _ value: Double) {
        guard isCurrent(id) != nil, case .encoding = job?.phase, value < 1 else { return }
        job?.encodingProgress = value
        job?.phase = .encoding(value)
        updateTask()
    }

    private func exportEnded(_ id: UUID, _ result: Result<URL, Error>) {
        guard let current = isCurrent(id), job?.phase.isExporting == true else { return }
        switch result {
        case .success(let url) where current.stopReason != nil:
            // Stopped at the very end: the person (or the system) asked to stop, so no video.
            try? FileManager.default.removeItem(at: url)
            exportEnded(id, .failure(CancellationError()))
        case .success(let url):
            // Worked out first: `job?.x = f(job)` reads `job` while writing it (a crash).
            let checkedAfter = job.map { now().timeIntervalSince($0.startedAt) }
            job?.outputURL = url
            job?.checkedAfter = checkedAfter
            ExportNaming.recordExport(at: url, originalName: job?.originalName)
            job?.phase = .saving
            saveRecord(.saving)
            updateTask()
            Task { [weak self] in
                if let summary = await ExportFrameRate.summary(of: url) { self?.setFormat(id, summary) }
            }
            Task { await saveToPhotos(id, askingPermission: isAppActive()) }
        case .failure(let error):
            let reason = current.stopReason
            if error is CancellationError || reason != nil {
                switch reason {
                case .system:
                    finish(id, phase: .interrupted("系統已停止背景輸出（在系統的進度畫面取消，或系統需要資源），沒有產生影片。"), success: false)
                case .expired:
                    finish(id, phase: .interrupted("App 離開畫面超過系統允許的時間，輸出已停止，沒有產生影片。請留在 App 內重新輸出。"), success: false)
                default:
                    finish(id, phase: .cancelled("已取消輸出，沒有產生影片。可以重新輸出。"), success: false)
                }
            } else if let exportError = error as? DiveExportError, case .interrupted = exportError {
                finish(id, phase: .interrupted("iOS 在 App 離開畫面時停止了影片編碼，沒有產生影片。請留在 App 內重新輸出。"), success: false)
            } else {
                finish(id, phase: .failed("影片輸出失敗：\(error.localizedDescription)"), success: false)
            }
        }
    }

    private func setFormat(_ id: UUID, _ summary: String) {
        guard job?.id == id else { return }
        job?.formatSummary = summary
    }

    /// The person cancelled the system task, or the system stopped it.
    private func systemStopped(_ id: UUID) {
        guard let current = isCurrent(id) else { return }
        if job?.phase.isExporting == true {
            current.stopReason = current.stopReason ?? .system
            job?.cancelRequested = true
            current.control.cancel()
        }
        // The task ends now (the export follows as soon as it has stopped).
        completeTask(current, success: false)
    }

    private func completeTask(_ current: Running, success: Bool) {
        guard let task = current.task, !current.taskCompleted else { return }
        current.taskCompleted = true
        task.complete(success: success)
    }

    /// The short UIKit time ran out (the system did not take the task and the app stayed away).
    private func graceExpired(_ id: UUID) {
        guard let current = running, current.id == id else { return }
        if let graceID = current.graceID {
            current.graceID = nil
            grace.end(graceID)
        }
        guard !current.ended, job?.phase.isExporting == true, current.task == nil else { return }
        current.stopReason = current.stopReason ?? .expired
        job?.cancelRequested = true
        current.control.cancel()
    }

    // MARK: Photos

    private static func canSave(_ phase: ExportJobPhase) -> Bool {
        switch phase {
        case .saving: return true
        case .finished(let result): return result != .saved
        default: return false
        }
    }

    private func saveToPhotos(_ id: UUID, askingPermission: Bool) async {
        guard let job, job.id == id, Self.canSave(job.phase) else { return }
        self.job?.phase = .saving
        updateTask()
        var status = photos.authorizationStatus()
        if status == .notDetermined {
            guard askingPermission else {
                // Not asked in the background: asked when the app is back in front.
                keepUnsaved(id, .waitingForForeground)
                return
            }
            status = await photos.requestAuthorization()
            guard self.job?.id == id else { return }
        }
        guard status == .authorized || status == .limited else {
            keepUnsaved(id, .notAuthorized)
            return
        }
        guard let url = self.job?.outputURL, self.job?.id == id else { return }
        saveRecord(.saving)
        do {
            try await photos.save(url)
            guard self.job?.id == id else { return }
            self.job?.savedAfter = now().timeIntervalSince(job.startedAt)
            clearRecord()
            finish(id, phase: .finished(.saved), success: true)
        } catch {
            keepUnsaved(id, .failed(error.localizedDescription))
        }
    }

    /// A checked MP4 not (yet) in Photos: kept where iOS does not empty it, for 分享 and 重試儲存.
    private func keepUnsaved(_ id: UUID, _ result: ExportSaveResult) {
        guard let job, job.id == id else { return }
        if let moved = moveToPending(job.outputURL) { self.job?.outputURL = moved }
        saveRecord(.unsaved)
        finish(id, phase: .finished(result), success: true)
    }

    private func moveToPending(_ url: URL) -> URL? {
        guard url.deletingLastPathComponent().standardizedFileURL != pendingDirectory.standardizedFileURL else { return nil }
        let manager = FileManager.default
        try? manager.createDirectory(at: pendingDirectory, withIntermediateDirectories: true)
        let target = pendingDirectory.appendingPathComponent(url.lastPathComponent)
        try? manager.removeItem(at: target)
        do {
            try manager.moveItem(at: url, to: target)
            return target
        } catch {
            return nil
        }
    }

    /// A new export replaces the job: an unsaved MP4 of the previous one goes back to the
    /// export folder (like every export before 1.8.2) instead of being deleted.
    private func releasePendingFile() {
        guard let job, job.outputURL.deletingLastPathComponent().standardizedFileURL == pendingDirectory.standardizedFileURL,
              FileManager.default.fileExists(atPath: job.outputURL.path) else { return }
        let target = exportDirectory.appendingPathComponent(job.outputURL.lastPathComponent)
        if !FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.moveItem(at: job.outputURL, to: target)
        }
    }

    // MARK: Ending

    /// Sets the job's end phase; the running export's system task and UIKit time end once.
    private func finish(_ id: UUID, phase: ExportJobPhase, success: Bool) {
        guard job?.id == id else { return }
        job?.phase = phase
        job?.cancelRequested = false
        if case .finished = phase {} else { clearRecord() }
        guard let current = running, current.id == id, !current.ended else { return }
        current.ended = true
        if let task = current.task, !current.taskCompleted {
            task.update(fraction: 1, subtitle: Self.subtitle(for: phase))
            completeTask(current, success: success)
        }
        if let graceID = current.graceID {
            current.graceID = nil
            grace.end(graceID)
        }
        ExportRenderPolicy.shared.setBackgroundGPU(false)
    }

    private func updateTask() {
        guard let current = running, !current.ended, !current.taskCompleted, let task = current.task, let job else { return }
        task.update(fraction: Self.fraction(of: job.phase), subtitle: Self.subtitle(for: job.phase))
    }

    /// Overall progress for the system: encoding 0–90 %, checking 90–95 %, Photos 95–100 %.
    static func fraction(of phase: ExportJobPhase) -> Double {
        switch phase {
        case .preparing: return 0
        case .encoding(let value): return min(0.9, max(0, value) * 0.9)
        case .validating: return 0.9
        case .saving: return 0.95
        default: return 1
        }
    }

    static func subtitle(for phase: ExportJobPhase) -> String {
        switch phase {
        case .preparing: return "正在準備影片…"
        case .encoding(let value): return "輸出中 \(Int((value * 100).rounded(.down)))%"
        case .validating: return "正在檢查 MP4…"
        case .saving: return "正在儲存至照片…"
        case .finished(let result): return result == .saved ? "已儲存至照片" : "影片已完成"
        case .failed: return "輸出失敗"
        case .cancelled: return "已取消"
        case .interrupted: return "輸出中斷"
        }
    }

    // MARK: Record across launches

    private func saveRecord(_ state: ExportJobRecord.State) {
        guard let job else { return }
        let record = ExportJobRecord(id: job.id, mode: job.mode, state: state, path: job.outputURL.path,
                                     originalName: job.originalName, specText: job.specText, startedAt: job.startedAt)
        if let data = try? JSONEncoder().encode(record) { store.set(data, forKey: Self.recordKey) }
    }

    private func clearRecord() { store.removeObject(forKey: Self.recordKey) }

    static func loadRecord(from store: UserDefaults) -> ExportJobRecord? {
        guard let data = store.data(forKey: recordKey) else { return nil }
        return try? JSONDecoder().decode(ExportJobRecord.self, from: data)
    }

    /// What the last launch left: an unfinished export (its partial file is removed and the
    /// person is told to export again; nothing restarts by itself), a save whose result is
    /// not known, or a checked MP4 that is not in Photos.
    private func restore() {
        guard let record = Self.loadRecord(from: store) else { return }
        let url = URL(fileURLWithPath: record.path)
        let exists = FileManager.default.fileExists(atPath: url.path)
        func restored(_ phase: ExportJobPhase) -> ExportJob {
            var job = ExportJob(id: record.id, mode: record.mode, phase: phase, background: .foregroundOnly(""),
                                outputURL: url, originalName: record.originalName, specText: record.specText,
                                startedAt: record.startedAt)
            job.restored = true
            return job
        }
        switch record.state {
        case .running:
            // Only the unfinished file of that export, and only in the export folder.
            if exists, url.deletingLastPathComponent().standardizedFileURL == exportDirectory.standardizedFileURL {
                try? FileManager.default.removeItem(at: url)
            }
            job = restored(.interrupted("上次的輸出沒有完成（App 被關閉或系統停止了 App），沒有產生影片。請重新匯入影片後再輸出一次。"))
            clearRecord()
        case .saving:
            guard exists else { clearRecord(); return }
            job = restored(.finished(.unknown))
        case .unsaved:
            guard exists else { clearRecord(); return }
            job = restored(.finished(.failed("上次輸出的影片尚未存入照片。")))
        }
    }
}

// MARK: - 加速輸出（實驗）(both modes)

/// 1.8.2: turns the export speed switches on for the next exports (off by default: on the
/// test machines they gave no reproducible gain; the person can compare on the iPhone with
/// the 「耗時」 of the completion message). The picture, size, frame rate and checks are the same.
struct FastExportToggle: View {
    @AppStorage(ExportTuning.fastExportKey) private var isOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $isOn) {
                Text("加速輸出（實驗）").font(.subheadline.weight(.semibold))
            }
            .tint(DepthStudioColors.cyan)
            .disabled(ExportJobManager.shared.isBusy)
            .accessibilityIdentifier("export.fast")
            Text("同時用多個核心繪製 HUD，並讓 GPU 繪製與下一格的準備重疊。畫質、尺寸、影格率與 HUD 都不變；尚未在 iPhone 實機確認是否較快，可比較完成訊息中的「耗時」。")
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .helpText()
        }
    }
}

// MARK: - Export status (both modes)

/// The export section's state under the 輸出 button: stage and progress, whether the
/// person may switch apps, cancel, the result, 分享 and 重試儲存.
struct ExportJobStatusView: View {
    let mode: ExportJobMode
    private var manager: ExportJobManager { .shared }

    var body: some View {
        if let job = manager.job(for: mode) {
            VStack(alignment: .leading, spacing: 8) {
                if job.phase.isRunning {
                    ProgressView(value: Self.barValue(job)).tint(DepthStudioColors.cyan)
                }
                Text(Self.stageText(job))
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("export.progressText")
                if job.phase.isRunning, let line = Self.backgroundText(job.background) {
                    Label(line, systemImage: job.background == .background ? "arrow.up.forward.app" : "iphone")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(job.background == .background ? DepthStudioColors.cyan : .orange)
                        .accessibilityIdentifier("export.background")
                }
                if job.phase.isExporting {
                    Button(role: .destructive) { manager.cancel() } label: {
                        Label(job.cancelRequested ? "正在停止輸出…" : "取消輸出", systemImage: "xmark.circle")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(job.cancelRequested)
                    .accessibilityIdentifier("export.cancel")
                }
                if let result = Self.resultText(job) {
                    Text(result.text)
                        .font(.footnote)
                        .foregroundStyle(result.isProblem ? Color.orange : DepthStudioColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("export.result")
                }
                if job.hasVideo {
                    ShareLink(item: job.outputURL) {
                        Label("分享／另存輸出影片", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                    }
                    .tint(DepthStudioColors.cyan)
                    if case .finished(let saved) = job.phase, saved != .saved, saved != .waitingForForeground {
                        Button { manager.retrySave() } label: {
                            Label("重試儲存", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                        }
                        .tint(DepthStudioColors.cyan)
                        .accessibilityIdentifier("export.retrySave")
                    }
                }
            }
        }
    }

    static func barValue(_ job: ExportJob) -> Double {
        switch job.phase {
        case .encoding(let value): return value
        case .validating, .saving: return 1
        default: return 0
        }
    }

    /// The stage: 準備中 / 進度與剩餘時間 / 檢查 / 儲存 / 完成 / 中斷.
    static func stageText(_ job: ExportJob, now: Date = Date()) -> String {
        switch job.phase {
        case .preparing: return "正在準備影片與背景作業…"
        case .encoding(let value):
            return ExportProgressClock(startedAt: job.encodingStartedAt ?? job.startedAt).label(progress: min(value, 0.99), now: now)
        case .validating: return "正在檢查 MP4…"
        case .saving: return "正在儲存至照片…"
        case .finished(let result):
            if result == .waitingForForeground { return "影片已在背景完成，回到 App 後會詢問照片權限並儲存。" }
            return "影片已完成，可分享或另存。"
        case .failed, .interrupted: return "輸出中斷，請重新輸出。"
        case .cancelled(let message): return message
        }
    }

    static func backgroundText(_ background: ExportBackground) -> String? {
        switch background {
        case .requesting: return nil
        case .background: return "輸出中，可切換 App。"
        case .foregroundOnly(let reason): return reason.isEmpty ? "本次輸出請留在 App 內。" : "本次輸出請留在 App 內。（\(reason)）"
        }
    }

    static func resultText(_ job: ExportJob) -> (text: String, isProblem: Bool)? {
        let spec = job.formatSummary.map { job.specText.replacingOccurrences(of: "依來源畫質）", with: "依來源畫質，\($0)）") } ?? job.specText
        let checked = "MP4 已完成：\(job.outputURL.lastPathComponent)（\(spec)），已通過影片軌、尺寸、影格率、音訊及 MP4 容器檢查。"
        var times = ""
        if let checkedAfter = job.checkedAfter {
            times = "耗時：MP4 完成 \(StudioFormat.duration(checkedAfter))"
            if let savedAfter = job.savedAfter { times += "，存入照片 \(StudioFormat.duration(savedAfter))" }
            times += "。"
        }
        switch job.phase {
        case .finished(.saved):
            return ("已儲存至照片：新的照片項目（\(job.outputURL.lastPathComponent)），原始影片沒有被修改。\n\(checked)\(times)", false)
        case .finished(.notAuthorized):
            return ("沒有照片新增權限，影片沒有存入照片。可用分享按鈕另存，或到「設定」開啟照片權限後按「重試儲存」。\n\(checked)\(times)", true)
        case .finished(.failed(let message)):
            return ("影片沒有存入照片（\(message)）。已保留通過檢查的 MP4，可按「重試儲存」或用分享按鈕另存。\n\(checked)\(times)", true)
        case .finished(.waitingForForeground):
            return ("\(checked)\(times)", false)
        case .finished(.unknown):
            return ("App 在儲存到照片時被關閉，無法確認影片是否已存入。請先到照片 App 確認；如果沒有，再按「重試儲存」。", true)
        case .failed(let message), .interrupted(let message):
            return (message, true)
        default:
            return nil
        }
    }
}
