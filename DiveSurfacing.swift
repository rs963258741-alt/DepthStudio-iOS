import Foundation

/// 1.9 (V2 item 02): the surfacing of the dive the HUD shows, for 「出水後隱藏所有數據」.
///
/// - Watch log (智慧／進階／手動同步): the surfacing of the selected dive, in log time, turned
///   into video time by the current sync (`TimelineSync.videoTime(forWatchTime:)`), never the
///   raw watch time or the file's last sample.
/// - Manual nodes: the 「回到水面」 node itself (its video time), recomputed whenever a node
///   changes; nothing while the nodes are incomplete or invalid.
/// - No reliable end (the log ends under water, no descent, no data): nil. The HUD then keeps
///   showing and 03 shows `unknownMessage`.
///
/// The HUD is hidden from that time on (time ≥ surfacing, frame by frame, in the preview and
/// the export alike); the surface at the start of the video, a short spike, the turn or the
/// Early Turn never count, because only the time after the deepest point is searched.
enum DiveSurfacing {
    /// At or above this depth the diver is at the surface (the sync's `DiveLogLandmarks`).
    static let surfaceDepth = DiveLogLandmarks.surfaceDepth
    /// The shallow stretch must last this long, unless the log ends in it. A suggested value,
    /// to be checked on real dives.
    static let holdSeconds = 1.0
    /// A dive needs a real descent first (the dive split's start depth).
    static let descentDepth = DiveSessionSplitter.startDepth
    /// Video frames are compared with this slack (a frame at 72.000 s hides at 72.000 s).
    static let frameTolerance = 1e-6

    static let switchTitle = "出水後隱藏所有數據"
    static let unknownMessage = "尚未確認出水時間，請檢查同步或出水節點"

    /// The surfacing in the log time of one dive (the selected dive of a session).
    ///
    /// After a descent to at least 1.2 m and the deepest point: the first sample at 0.5 m or
    /// shallower whose shallow stretch (the samples at or above 0.5 m right after it) lasts at
    /// least 1 s, or reaches the end of the log (a dive cut from a session ends with its first
    /// surface sample — the existing dive split). A shallow sample followed by a deeper one
    /// within 1 s is noise. Gaps are not filled in: only recorded samples count, so a missing
    /// stretch is never taken as 0 m.
    static func logTime(samples unsorted: [DiveSample]) -> Double? {
        let samples = unsorted.filter { $0.elapsedSeconds.isFinite && $0.depthMeters.isFinite }
            .sorted { $0.elapsedSeconds < $1.elapsedSeconds }
        guard samples.count >= 2, let deepest = samples.map(\.depthMeters).max(), deepest >= descentDepth,
              let deepestIndex = samples.firstIndex(where: { $0.depthMeters >= deepest }) else { return nil }
        var index = deepestIndex + 1
        while index < samples.count {
            guard samples[index].depthMeters <= surfaceDepth else {
                index += 1
                continue
            }
            var last = index
            while last + 1 < samples.count, samples[last + 1].depthMeters <= surfaceDepth { last += 1 }
            if last == samples.count - 1
                || samples[last].elapsedSeconds - samples[index].elapsedSeconds >= holdSeconds - frameTolerance {
                return samples[index].elapsedSeconds
            }
            index = last + 1
        }
        return nil
    }

    /// The watch log's surfacing in video time through `sync`.
    static func videoTime(samples: [DiveSample], sync: TimelineSync) -> Double? {
        logTime(samples: samples).map { sync.videoTime(forWatchTime: $0) }
    }

    /// True when a frame at `time` is hidden by a surfacing at `hiddenFrom`.
    static func hides(at time: Double, from hiddenFrom: Double?) -> Bool {
        guard let hiddenFrom, time.isFinite, hiddenFrom.isFinite else { return false }
        return time >= hiddenFrom - frameTolerance
    }

    /// "01:12.000" (minutes, seconds, milliseconds; a time before the video starts gets "−").
    static func clock(_ seconds: Double) -> String {
        let millis = Int((abs(seconds) * 1000).rounded())
        return (seconds < -0.0005 ? "−" : "") + String(format: "%02d:%02d.%03d", millis / 60000, (millis / 1000) % 60, millis % 1000)
    }
}

extension TimelineSync {
    /// Video seconds for a watch-log time (the inverse of `watchTime(forVideoTime:)`).
    func videoTime(forWatchTime watchSeconds: Double) -> Double {
        guard let b = second else {
            return watchSeconds - first.watchSeconds + first.videoSeconds
        }
        let rate = (b.watchSeconds - first.watchSeconds) / (b.videoSeconds - first.videoSeconds)
        return first.videoSeconds + (watchSeconds - first.watchSeconds) / rate
    }
}
