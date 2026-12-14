import Foundation

/// Splits a dive log that holds a whole session (several dives with surface time between
/// them) into single dives (1.7).
///
/// A Garmin watch writes one FIT file per freediving activity: every dive of the session
/// plus the surface intervals (e.g. 85 minutes). Shown as one curve this was an irregular
/// shape instead of a dive's U shape, and the 「最大深度」 came from the first dive's summary.
/// ATMOS logs (UDDF / FIT) hold one dive and are not changed.
///
/// A dive starts when the depth reaches `startDepth` and ends when it is back above
/// `surfaceDepth` (hysteresis, so surface noise does not split or start dives). Each dive
/// keeps the surface sample just before and just after it, so it starts and ends at the
/// surface (the sync's 開始下潛／回到水面 points need that). Dives shallower than
/// `minimumMaximumDepth` or shorter than `minimumDuration` are ignored (surface noise).
enum DiveSessionSplitter {
    static let startDepth = 1.2
    static let surfaceDepth = 0.6
    static let minimumMaximumDepth = 2.0
    static let minimumDuration = 5.0

    struct Dive: Equatable {
        /// 1-based number of the dive in the session.
        let number: Int
        let record: DiveRecord
        /// Start of the dive within the original log (seconds).
        let startOffset: Double

        var maximumDepth: Double { record.maximumDepthMeters ?? 0 }
        var duration: Double { record.durationSeconds ?? 0 }
    }

    /// The single dives of `record`, or an empty list when it holds at most one dive (then
    /// the record is used as it is).
    static func dives(in record: DiveRecord) -> [Dive] {
        let samples = record.samples.sorted { $0.elapsedSeconds < $1.elapsedSeconds }
        guard samples.count >= 3 else { return [] }

        var ranges: [ClosedRange<Int>] = []
        var start: Int?
        for (index, sample) in samples.enumerated() {
            if start == nil, sample.depthMeters >= startDepth {
                // The descent began after the last surface sample (between the surface and
                // the start depth the diver is already going down).
                var first = index
                while first > 0, samples[first - 1].depthMeters >= surfaceDepth { first -= 1 }
                start = first
            } else if let first = start, sample.depthMeters < surfaceDepth {
                ranges.append(first...index - 1)
                start = nil
            }
        }
        if let first = start { ranges.append(first...samples.count - 1) }

        // Keep real dives only, each with its neighbouring surface samples.
        var dives: [ClosedRange<Int>] = []
        for range in ranges {
            let part = samples[range]
            let maximum = part.map(\.depthMeters).max() ?? 0
            let lower = max(0, range.lowerBound - 1)
            let upper = min(samples.count - 1, range.upperBound + 1)
            let duration = samples[upper].elapsedSeconds - samples[lower].elapsedSeconds
            guard maximum >= minimumMaximumDepth, duration >= minimumDuration else { continue }
            dives.append(lower...upper)
        }
        guard dives.count >= 2 else { return [] }

        return dives.enumerated().map { offset, range in
            let part = Array(samples[range])
            let origin = part[0].elapsedSeconds
            let rebased = part.enumerated().map { index, sample in
                DiveSample(id: index, elapsedSeconds: sample.elapsedSeconds - origin,
                           depthMeters: sample.depthMeters, temperatureCelsius: sample.temperatureCelsius,
                           verticalSpeedMetersPerSecond: sample.verticalSpeedMetersPerSecond)
            }
            let diveRecord = DiveRecord(
                manufacturer: record.manufacturer,
                computerModel: record.computerModel,
                serialNumber: record.serialNumber,
                dateTime: shiftedDate(record.dateTime, by: origin - samples[0].elapsedSeconds),
                durationSeconds: rebased.last?.elapsedSeconds ?? 0,
                maximumDepthMeters: rebased.map(\.depthMeters).max() ?? 0,
                averageDepthMeters: averageDepth(rebased),
                samples: rebased
            )
            return Dive(number: offset + 1, record: diveRecord, startOffset: origin - samples[0].elapsedSeconds)
        }
    }

    /// The dive shown first: the deepest one.
    static func defaultIndex(of dives: [Dive]) -> Int {
        dives.indices.max { dives[$0].maximumDepth < dives[$1].maximumDepth } ?? 0
    }

    /// 「第 3 潛・最大 23.4 m・01:12」
    static func title(of dive: Dive) -> String {
        let seconds = max(0, Int(dive.duration.rounded()))
        return "第 \(dive.number) 潛・最大 \(String(format: "%.1f", dive.maximumDepth)) m・\(String(format: "%02d:%02d", seconds / 60, seconds % 60))"
    }

    /// Time-weighted average depth.
    static func averageDepth(_ samples: [DiveSample]) -> Double {
        guard samples.count >= 2 else { return samples.first?.depthMeters ?? 0 }
        var area = 0.0, elapsed = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            let interval = b.elapsedSeconds - a.elapsedSeconds
            guard interval > 0 else { continue }
            area += (a.depthMeters + b.depthMeters) / 2 * interval
            elapsed += interval
        }
        return elapsed > 0 ? area / elapsed : samples.map(\.depthMeters).reduce(0, +) / Double(samples.count)
    }

    private static func shiftedDate(_ text: String?, by seconds: Double) -> String? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        guard let date = formatter.date(from: text) ?? plain.date(from: text) else { return text }
        return formatter.string(from: date.addingTimeInterval(seconds))
    }
}
