import XCTest
import Photos
import AVFoundation
@testable import DepthStudio

/// 1.8.2 (A3): the export job's life with the system's answers injected: background task
/// granted, refused, late or never; cancel; system expiry; the short UIKit time running
/// out; repeated and late callbacks; Photos permission; what a relaunch shows. Each job
/// starts one export and ends exactly once. Lines start with "[job]".
@MainActor
final class ExportJobTests: XCTestCase {
    private var root: URL!
    private var exports: URL!
    private var pending: URL!
    private var store: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("jobs-\(UUID().uuidString)", isDirectory: true)
        exports = root.appendingPathComponent("exports", isDirectory: true)
        pending = root.appendingPathComponent("pending", isDirectory: true)
        try? FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        suite = "ExportJobTests-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    // MARK: Fakes

    final class FakeTask: ExportSystemTask {
        var gpuGranted = false
        private var handler: (() -> Void)?
        var completions: [Bool] = []
        var updates: [(Double, String)] = []
        func setExpirationHandler(_ handler: @escaping () -> Void) { self.handler = handler }
        func expire() { let handler = self.handler; DispatchQueue.main.async { handler?() } }
        func update(fraction: Double, subtitle: String) { updates.append((fraction, subtitle)) }
        func complete(success: Bool) { completions.append(success) }
    }

    final class FakeProvider: ExportBackgroundProvider {
        enum Answer { case refuse(String), now, after(Double), never }
        var answer: Answer
        var requests = 0
        var tasks: [FakeTask] = []
        let launchTimeout: Double
        init(_ answer: Answer, timeout: Double = 0.25) { self.answer = answer; launchTimeout = timeout }

        func request(jobID: UUID, title: String, subtitle: String,
                     launched: @escaping @MainActor (ExportSystemTask) -> Void) -> String? {
            requests += 1
            let task = FakeTask()
            switch answer {
            case .refuse(let reason): return reason
            case .now:
                tasks.append(task)
                Task { @MainActor in launched(task) }
            case .after(let delay):
                tasks.append(task)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    launched(task)
                }
            case .never: break
            }
            return nil
        }
    }

    final class FakeGrace: ExportGraceTasks {
        var begun = 0
        var ended: [Int] = []
        var expirations: [Int: @MainActor () -> Void] = [:]
        func begin(expired: @escaping @MainActor () -> Void) -> Int {
            begun += 1
            expirations[begun] = expired
            return begun
        }
        func end(_ id: Int) { ended.append(id) }
        func expire(_ id: Int) { expirations[id]?() }
    }

    final class FakePhotos: ExportPhotoSaving {
        var status: PHAuthorizationStatus
        var answer: PHAuthorizationStatus = .authorized
        var requests = 0
        var saves: [URL] = []
        var failure: Error?
        init(_ status: PHAuthorizationStatus) { self.status = status }
        func authorizationStatus() -> PHAuthorizationStatus { status }
        func requestAuthorization() async -> PHAuthorizationStatus {
            requests += 1
            status = answer
            return answer
        }
        func save(_ url: URL) async throws {
            if let failure { throw failure }
            saves.append(url)
        }
    }

    final class ActiveFlag { var value = true }

    /// The export the manager started: the test plays the exporter.
    final class FakeRun {
        var control: ExportControl?
        var progress: ((Double) -> Void)?
        var completion: ((Result<URL, Error>) -> Void)?
        var starts = 0
    }

    private func manager(_ provider: FakeProvider, photos: FakePhotos? = nil, grace: FakeGrace? = nil,
                         active: ActiveFlag? = nil) -> ExportJobManager {
        // (Defaults made here: default arguments are not on the main actor.)
        let active = active ?? ActiveFlag()
        return ExportJobManager(provider: provider, photos: photos ?? FakePhotos(.authorized), grace: grace ?? FakeGrace(),
                                store: store, pendingDirectory: pending, exportDirectory: exports,
                                isAppActive: { active.value })
    }

    @discardableResult
    private func start(_ manager: ExportJobManager, _ run: FakeRun, name: String = "JOBTEST.MOV",
                       mode: ExportJobMode = .dive) -> UUID? {
        let output = exports.appendingPathComponent("\(UUID().uuidString).mp4")
        return manager.start(mode: mode, outputURL: output, originalName: name, specText: "原始・1080 × 1920（1080P，依來源畫質）") { control, progress, completion in
            run.starts += 1
            run.control = control
            run.progress = progress
            run.completion = completion
        }
    }

    /// Lets the main-queue callbacks run.
    private func settle(_ seconds: Double = 0.12) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func finishedFile(_ manager: ExportJobManager) throws -> URL {
        let url = try XCTUnwrap(manager.job?.outputURL)
        try Data(repeating: 7, count: 4096).write(to: url)
        return url
    }

    // MARK: Background granted, one export, ends once

    func testGrantedBackgroundOneExportEndsOnce() async throws {
        let provider = FakeProvider(.now)
        let grace = FakeGrace()
        let photos = FakePhotos(.authorized)
        let jobs = manager(provider, photos: photos, grace: grace)
        let run = FakeRun()
        XCTAssertNotNil(start(jobs, run))
        XCTAssertNil(start(jobs, run), "a second tap does not start a second export")
        XCTAssertEqual(run.starts, 1)
        XCTAssertEqual(jobs.job?.phase, .preparing)
        XCTAssertEqual(ExportJobStatusView.stageText(try XCTUnwrap(jobs.job)), "正在準備影片與背景作業…")
        await settle()
        XCTAssertEqual(jobs.job?.background, .background)
        XCTAssertEqual(ExportJobStatusView.backgroundText(.background), "輸出中，可切換 App。")
        XCTAssertEqual(grace.ended, [1], "the short UIKit time ends once the system task carries the export")

        run.control?.report(.encoding)
        run.progress?(0.5)
        await settle()
        XCTAssertEqual(jobs.job?.phase, .encoding(0.5))
        run.progress?(1)
        await settle()
        XCTAssertEqual(jobs.job?.phase, .encoding(0.5), "100% is not shown before the MP4 is checked")
        run.control?.report(.validating)
        await settle()
        XCTAssertEqual(jobs.job?.phase, .validating)
        XCTAssertEqual(ExportJobStatusView.stageText(try XCTUnwrap(jobs.job)), "正在檢查 MP4…")

        let url = try finishedFile(jobs)
        run.completion?(.success(url))
        run.completion?(.success(url))   // a repeated callback
        await settle(0.3)
        let task = try XCTUnwrap(provider.tasks.first)
        print("[job] granted: phase \(String(describing: jobs.job?.phase)), task completions \(task.completions), updates \(task.updates.count)")
        XCTAssertEqual(jobs.job?.phase, .finished(.saved))
        XCTAssertEqual(photos.saves.count, 1, "saved to Photos once")
        XCTAssertEqual(task.completions, [true], "the system task ends once, as done")
        XCTAssertTrue(task.updates.contains { $0.0 > 0.4 && $0.0 < 0.5 }, "the system shows the real progress")
        XCTAssertFalse(task.updates.contains { $0.0 >= 1 && $0.1 != "已儲存至照片" }, "no 100% before the end")
        XCTAssertNil(ExportJobManager.loadRecord(from: store), "nothing left to recover")
        XCTAssertEqual(ExportJobStatusView.stageText(try XCTUnwrap(jobs.job)), "影片已完成，可分享或另存。")
        XCTAssertTrue(ExportJobStatusView.resultText(try XCTUnwrap(jobs.job))?.text.hasPrefix("已儲存至照片") ?? false)
        XCTAssertNotNil(start(jobs, FakeRun()), "the next export can start")
    }

    func testRefusedBackgroundStaysInFrontAndStillExports() async throws {
        let grace = FakeGrace()
        let jobs = manager(FakeProvider(.refuse("此裝置或目前的設定不提供背景作業")), grace: grace)
        let run = FakeRun()
        start(jobs, run)
        XCTAssertEqual(jobs.job?.background, .foregroundOnly("此裝置或目前的設定不提供背景作業"))
        XCTAssertEqual(ExportJobStatusView.backgroundText(try XCTUnwrap(jobs.job?.background)),
                       "本次輸出請留在 App 內。（此裝置或目前的設定不提供背景作業）")
        XCTAssertEqual(run.starts, 1, "a refused background task does not stop the export")
        let url = try finishedFile(jobs)
        run.completion?(.success(url))
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.saved))
        XCTAssertEqual(grace.ended, [1])
    }

    func testLateSystemStartAttachesToTheSameExport() async throws {
        let provider = FakeProvider(.after(0.5), timeout: 0.15)
        let jobs = manager(provider)
        let run = FakeRun()
        start(jobs, run)
        await settle(0.3)
        XCTAssertEqual(jobs.job?.background, .foregroundOnly("系統沒有立即接手背景作業"))
        await settle(0.5)
        XCTAssertEqual(jobs.job?.background, .background, "a late start still carries the export")
        XCTAssertEqual(run.starts, 1, "no second export")
        run.completion?(.success(try finishedFile(jobs)))
        await settle(0.3)
        XCTAssertEqual(provider.tasks.first?.completions, [true])
    }

    func testSystemStartAfterTheJobEndedOnlyEndsTheTask() async throws {
        let provider = FakeProvider(.after(0.4), timeout: 0.1)
        let jobs = manager(provider)
        let run = FakeRun()
        start(jobs, run)
        run.completion?(.failure(DiveExportError.invalidMP4("測試")))
        await settle(0.6)
        XCTAssertEqual(provider.tasks.first?.completions, [false])
        if case .failed = jobs.job?.phase {} else { XCTFail("failed expected, got \(String(describing: jobs.job?.phase))") }
    }

    // MARK: Stopping

    func testCancelStopsAndDoesNotRestart() async throws {
        let provider = FakeProvider(.now)
        let photos = FakePhotos(.authorized)
        let jobs = manager(provider, photos: photos)
        let run = FakeRun()
        start(jobs, run)
        await settle()
        run.control?.report(.encoding)
        await settle()
        jobs.cancel()
        XCTAssertTrue(run.control?.isCancelled ?? false)
        XCTAssertTrue(jobs.job?.cancelRequested ?? false)
        run.completion?(.failure(CancellationError()))
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .cancelled("已取消輸出，沒有產生影片。可以重新輸出。"))
        XCTAssertEqual(provider.tasks.first?.completions, [false])
        XCTAssertEqual(run.starts, 1, "not started again by itself")
        XCTAssertTrue(photos.saves.isEmpty)
        XCTAssertNil(ExportJobManager.loadRecord(from: store))
    }

    func testCancelArrivingAsTheExportSucceedsLeavesNoVideo() async throws {
        let photos = FakePhotos(.authorized)
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        let run = FakeRun()
        start(jobs, run)
        run.control?.report(.validating)
        await settle()
        jobs.cancel()
        let url = try finishedFile(jobs)
        run.completion?(.success(url))
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .cancelled("已取消輸出，沒有產生影片。可以重新輸出。"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(photos.saves.isEmpty)
    }

    func testSystemExpiryInterruptsOnce() async throws {
        let provider = FakeProvider(.now)
        let jobs = manager(provider)
        let run = FakeRun()
        start(jobs, run)
        await settle()
        run.control?.report(.encoding)
        await settle()
        let task = try XCTUnwrap(provider.tasks.first)
        task.expire()
        await settle()
        XCTAssertTrue(run.control?.isCancelled ?? false, "the system's stop stops the encoder")
        XCTAssertEqual(task.completions, [false], "the task ends at once")
        run.completion?(.failure(CancellationError()))
        await settle()
        if case .interrupted(let message) = jobs.job?.phase {
            XCTAssertTrue(message.contains("系統已停止背景輸出"), message)
        } else { XCTFail("interrupted expected, got \(String(describing: jobs.job?.phase))") }
        XCTAssertEqual(task.completions, [false], "still ended only once")
        XCTAssertEqual(ExportJobStatusView.stageText(try XCTUnwrap(jobs.job)), "輸出中斷，請重新輸出。")
    }

    func testShortTimeRunningOutInterruptsAForegroundExport() async throws {
        let grace = FakeGrace()
        let active = ActiveFlag()
        let jobs = manager(FakeProvider(.refuse("x")), grace: grace, active: active)
        let run = FakeRun()
        start(jobs, run)
        run.control?.report(.encoding)
        await settle()
        active.value = false
        grace.expire(1)
        XCTAssertEqual(grace.ended, [1], "the UIKit time is ended inside its expiration")
        XCTAssertTrue(run.control?.isCancelled ?? false)
        run.completion?(.failure(CancellationError()))
        await settle()
        if case .interrupted(let message) = jobs.job?.phase {
            XCTAssertTrue(message.contains("留在 App 內"), message)
        } else { XCTFail("interrupted expected") }
    }

    func testLateCallbacksOfAnEndedJobDoNotTouchTheNextOne() async throws {
        let photos = FakePhotos(.authorized)
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        let first = FakeRun()
        start(jobs, first)
        jobs.cancel()
        first.completion?(.failure(CancellationError()))
        await settle()
        let second = FakeRun()
        let secondID = try XCTUnwrap(start(jobs, second))
        second.control?.report(.encoding)
        await settle()
        // The first export's late callbacks.
        let stray = exports.appendingPathComponent("stray.mp4")
        try Data(repeating: 1, count: 2048).write(to: stray)
        first.progress?(0.8)
        first.control?.report(.validating)
        first.completion?(.success(stray))
        await settle(0.3)
        XCTAssertEqual(jobs.job?.id, secondID)
        XCTAssertEqual(jobs.job?.phase, .encoding(0))
        XCTAssertTrue(photos.saves.isEmpty, "nothing of the first export is saved")
    }

    func testCheckFailureIsAFailureWithoutSaving() async throws {
        let photos = FakePhotos(.authorized)
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        let run = FakeRun()
        start(jobs, run)
        run.completion?(.failure(DiveExportError.invalidMP4("缺少 moov")))
        await settle()
        guard case .failed(let message) = jobs.job?.phase else { return XCTFail("failed expected") }
        XCTAssertTrue(message.contains("MP4 完整性檢查失敗"), message)
        XCTAssertTrue(photos.saves.isEmpty)
        XCTAssertNil(ExportJobManager.loadRecord(from: store))
        XCTAssertNotNil(start(jobs, FakeRun()), "can export again")
    }

    func testEncoderInterruptedByIOSIsAnInterruption() async throws {
        let interrupted = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.operationInterrupted.rawValue)
        guard case DiveExportError.interrupted? = DiveVideoExporter.describe(interrupted) as? DiveExportError else {
            return XCTFail("AVError.operationInterrupted → DiveExportError.interrupted")
        }
        let jobs = manager(FakeProvider(.refuse("x")))
        let run = FakeRun()
        start(jobs, run)
        run.completion?(.failure(DiveExportError.interrupted))
        await settle()
        guard case .interrupted(let message) = jobs.job?.phase else { return XCTFail("interrupted expected") }
        print("[job] encoder interrupted by iOS: \(message)")
        XCTAssertTrue(message.contains("請留在 App 內重新輸出"), message)
    }

    // MARK: Photos

    func testNoPhotosPermissionKeepsTheVideoForRetry() async throws {
        let photos = FakePhotos(.denied)
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        let run = FakeRun()
        start(jobs, run)
        run.completion?(.success(try finishedFile(jobs)))
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.notAuthorized))
        let kept = try XCTUnwrap(jobs.job?.outputURL)
        XCTAssertEqual(kept.deletingLastPathComponent().standardizedFileURL, pending.standardizedFileURL,
                       "kept where iOS does not empty it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertEqual(ExportJobManager.loadRecord(from: store)?.state, .unsaved)
        XCTAssertTrue(jobs.job?.hasVideo ?? false, "分享 stays available")

        photos.status = .authorized
        jobs.retrySave()
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.saved))
        XCTAssertEqual(photos.saves, [kept])
        XCTAssertNil(ExportJobManager.loadRecord(from: store))
    }

    func testSaveFailureKeepsTheCheckedVideo() async throws {
        let photos = FakePhotos(.authorized)
        photos.failure = NSError(domain: "PHPhotosErrorDomain", code: 3305, userInfo: [NSLocalizedDescriptionKey: "儲存空間不足"])
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        let run = FakeRun()
        start(jobs, run)
        run.completion?(.success(try finishedFile(jobs)))
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.failed("儲存空間不足")))
        XCTAssertTrue(jobs.job?.hasVideo ?? false)
        XCTAssertTrue(ExportJobStatusView.resultText(try XCTUnwrap(jobs.job))?.text.contains("重試儲存") ?? false)
        photos.failure = nil
        jobs.retrySave()
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.saved))
        XCTAssertEqual(photos.saves.count, 1)
    }

    func testPermissionIsAskedOnlyInFront() async throws {
        let photos = FakePhotos(.notDetermined)
        let active = ActiveFlag()
        let jobs = manager(FakeProvider(.now), photos: photos, active: active)
        let run = FakeRun()
        start(jobs, run)
        await settle()
        active.value = false
        run.completion?(.success(try finishedFile(jobs)))
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.waitingForForeground))
        XCTAssertEqual(photos.requests, 0, "no permission prompt from the background")
        active.value = true
        jobs.appBecameActive()
        await settle(0.3)
        XCTAssertEqual(photos.requests, 1)
        XCTAssertEqual(jobs.job?.phase, .finished(.saved))
        jobs.appBecameActive()
        await settle(0.3)
        XCTAssertEqual(photos.saves.count, 1, "not saved twice")
    }

    // MARK: Relaunch

    private func writeRecord(_ state: ExportJobRecord.State, file: URL) throws {
        let record = ExportJobRecord(id: UUID(), mode: .pool, state: state, path: file.path, originalName: "POOL.MOV",
                                     specText: "原始", startedAt: Date())
        store.set(try JSONEncoder().encode(record), forKey: ExportJobManager.recordKey)
    }

    func testRelaunchAfterForceQuitRemovesOnlyThePartialFile() async throws {
        let partial = exports.appendingPathComponent("partial.mp4")
        try Data(repeating: 1, count: 100).write(to: partial)
        try writeRecord(.running, file: partial)
        let photos = FakePhotos(.authorized)
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        guard case .interrupted(let message) = jobs.job(for: .pool)?.phase else { return XCTFail("interrupted expected") }
        XCTAssertTrue(message.contains("請重新匯入影片"), message)
        XCTAssertNil(jobs.job(for: .dive))
        XCTAssertNil(ExportJobManager.loadRecord(from: store))
        XCTAssertFalse(jobs.isBusy)
        XCTAssertTrue(photos.saves.isEmpty, "nothing restarts by itself")

        // A record pointing elsewhere never deletes that file.
        let elsewhere = root.appendingPathComponent("not-an-export.mp4")
        try Data(repeating: 1, count: 100).write(to: elsewhere)
        try writeRecord(.running, file: elsewhere)
        _ = manager(FakeProvider(.refuse("x")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    func testRelaunchWithAnUnsavedVideoOffersRetry() async throws {
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        let kept = pending.appendingPathComponent("POOL_DepthStudio.mp4")
        try Data(repeating: 1, count: 100).write(to: kept)
        try writeRecord(.unsaved, file: kept)
        let photos = FakePhotos(.authorized)
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        XCTAssertEqual(jobs.job?.phase, .finished(.failed("上次輸出的影片尚未存入照片。")))
        XCTAssertTrue(jobs.job?.hasVideo ?? false)
        XCTAssertTrue(photos.saves.isEmpty)
        jobs.retrySave()
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.saved))
        XCTAssertEqual(photos.saves, [kept])
    }

    func testRelaunchDuringSaveDoesNotSaveTwice() async throws {
        let file = exports.appendingPathComponent("saving.mp4")
        try Data(repeating: 1, count: 100).write(to: file)
        try writeRecord(.saving, file: file)
        let photos = FakePhotos(.authorized)
        let jobs = manager(FakeProvider(.refuse("x")), photos: photos)
        await settle(0.3)
        XCTAssertEqual(jobs.job?.phase, .finished(.unknown))
        XCTAssertTrue(photos.saves.isEmpty, "not saved again without the person checking first")
        XCTAssertTrue(ExportJobStatusView.resultText(try XCTUnwrap(jobs.job))?.text.contains("無法確認") ?? false)
    }

    // MARK: Progress for the system

    func testSystemProgressFollowsTheStages() {
        XCTAssertEqual(ExportJobManager.fraction(of: .preparing), 0)
        XCTAssertEqual(ExportJobManager.fraction(of: .encoding(0.5)), 0.45, accuracy: 1e-9)
        XCTAssertEqual(ExportJobManager.fraction(of: .encoding(1)), 0.9, accuracy: 1e-9)
        XCTAssertEqual(ExportJobManager.fraction(of: .validating), 0.9)
        XCTAssertEqual(ExportJobManager.fraction(of: .saving), 0.95)
        XCTAssertEqual(ExportJobManager.subtitle(for: .saving), "正在儲存至照片…")
    }
}
