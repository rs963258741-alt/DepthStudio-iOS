import SwiftUI
import AVKit

/// Depth-mode stage: the imported video filling the chosen output shape (the same centre
/// crop as the export) with the editable depth HUD on top. Reads the playback time from
/// PlaybackController, so only this view refreshes while the video plays.
struct DiveStageView: View {
    let playback: PlaybackController
    let samples: [DiveSample]
    let sync: TimelineSync
    let maximumDepth: Double
    let deviceName: String
    @Binding var settings: HUDSettings
    @Binding var selectedHUDItem: String
    let isEditing: Bool
    var hiddenIDs: Set<String> = []
    var turnPlan: EarlyTurnPlan = .none
    /// 1.9: video time from which the whole HUD is hidden (「出水後隱藏所有數據」), or nil.
    var hideHUDFrom: Double? = nil
    /// 1.9: the Reels safe area guide (editing aid, 9:16 only).
    var showsSafeArea = false

    var body: some View {
        ZStack {
            Color.black
            PlayerLayerView(player: playback.player)
            DiveHUDOverlay(
                reading: DiveStageView.reading(samples: samples, sync: sync, videoTime: playback.currentTime),
                samples: samples,
                maximumDepth: maximumDepth,
                deviceName: deviceName,
                settings: $settings,
                selectedItem: $selectedHUDItem,
                isEditing: isEditing,
                hiddenIDs: hiddenIDs,
                turnPlan: turnPlan,
                hidesAll: DiveSurfacing.hides(at: playback.currentTime, from: hideHUDFrom),
                showsSafeArea: showsSafeArea
            )
        }
    }

    static func reading(samples: [DiveSample], sync: TimelineSync, videoTime: Double) -> DiveReading? {
        guard let interpolator = DiveInterpolatorCache.shared.interpolator(for: samples) else { return nil }
        return interpolator.reading(at: sync.watchTime(forVideoTime: videoTime))
    }
}

/// 1.8 (item 05): the preview reads the dive on every redraw (15 times a second while the
/// video plays, in the stage, the floating and the docked preview). It used to sort and
/// check all samples each time; now the interpolator of the samples read last is kept and
/// reused while the same samples array is shown. A changed array (another dive, other
/// manual nodes) is a different buffer and builds a new one, so nothing stale is read.
final class DiveInterpolatorCache: @unchecked Sendable {
    static let shared = DiveInterpolatorCache()

    private let lock = NSLock()
    /// Kept alive so its buffer (and so its identity) cannot be reused while cached.
    private var samples: [DiveSample] = []
    private var interpolator: DiveDataInterpolator?

    func interpolator(for samples: [DiveSample]) -> DiveDataInterpolator? {
        lock.lock()
        defer { lock.unlock() }
        if !samples.isEmpty, samples.count == self.samples.count, Self.sameBuffer(samples, self.samples) {
            return interpolator
        }
        let built = try? DiveDataInterpolator(samples: samples)
        self.samples = samples
        interpolator = built
        return built
    }

    private static func sameBuffer(_ a: [DiveSample], _ b: [DiveSample]) -> Bool {
        a.withUnsafeBufferPointer { pa in b.withUnsafeBufferPointer { pb in pa.baseAddress == pb.baseAddress } }
    }
}

/// Floating 「預覽影像」 content for depth mode: the live video (the same player as the stage)
/// or the empty stage, with the HUD at the stage's proportions; not editable.
struct DiveFloatingPreview: View {
    let playback: PlaybackController
    let samples: [DiveSample]
    let sync: TimelineSync?
    let demoReading: DiveReading?
    let maximumDepth: Double
    let deviceName: String
    let settings: HUDSettings
    var hiddenIDs: Set<String> = []
    var turnPlan: EarlyTurnPlan = .none
    /// 1.9: video time from which the whole HUD is hidden, or nil (only with a video).
    var hideHUDFrom: Double? = nil

    var body: some View {
        ZStack {
            if playback.hasVideo {
                PlayerLayerView(player: playback.player)
            } else {
                LinearGradient(colors: [Color(red: 0.04, green: 0.20, blue: 0.28), Color(red: 0.015, green: 0.055, blue: 0.085)],
                               startPoint: .top, endPoint: .bottom)
            }
            DiveHUDOverlay(
                reading: playback.hasVideo
                    ? sync.flatMap { DiveStageView.reading(samples: samples, sync: $0, videoTime: playback.currentTime) }
                    : demoReading,
                samples: samples,
                maximumDepth: maximumDepth,
                deviceName: deviceName,
                settings: .constant(settings),
                selectedItem: .constant(""),
                isEditing: false,
                hiddenIDs: hiddenIDs,
                turnPlan: turnPlan,
                hidesAll: playback.hasVideo && DiveSurfacing.hides(at: playback.currentTime, from: hideHUDFrom)
            )
        }
    }
}
