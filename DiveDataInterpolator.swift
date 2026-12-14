import Foundation

struct DiveReading: Equatable {
    let elapsedSeconds: Double
    let depthMeters: Double
    let temperatureCelsius: Double?
    /// Positive means descending (depth increasing); negative means ascending. The HUD shows
    /// its absolute value (`HUDSpeedFormat`); the sign is kept for telling descent from ascent.
    let verticalSpeedMetersPerSecond: Double?
}

enum DiveInterpolationError: Error { case emptySamples, invalidSamples }

/// Reads the dive at any time of the log (the preview and the export use the same reading
/// for the same video time).
///
/// Speed (1.8): each sample has a signed vertical speed — the source's own value when it
/// gives one, otherwise derived from the depths around the sample (the slopes to its two
/// neighbours, weighted for uneven spacing: exact for a smooth, parabola-shaped turn). Between two samples the signed
/// speed is interpolated linearly in time, so it changes smoothly from frame to frame and
/// passes through 0 at a turn instead of jumping from segment to segment. Across a gap of
/// more than `maximumGap` seconds nothing is invented: the speed there is the plain depth
/// change over the gap (the reading before 1.8) and the neighbours of the gap use only their
/// other side.
struct DiveDataInterpolator {
    /// A longer gap between two samples is a gap in the log (no speed is interpolated over it).
    static let maximumGap = 10.0

    let samples: [DiveSample]
    /// Signed vertical speed at each sample (m/s, positive = descending).
    let sampleSpeeds: [Double]

    init(samples: [DiveSample]) throws {
        guard !samples.isEmpty else { throw DiveInterpolationError.emptySamples }
        guard samples.allSatisfy({ $0.elapsedSeconds.isFinite && $0.depthMeters.isFinite && $0.depthMeters >= 0 }) else {
            throw DiveInterpolationError.invalidSamples
        }
        let sorted = Self.normalized(samples)
        self.samples = sorted
        self.sampleSpeeds = Self.speeds(of: sorted)
    }

    /// Sorted by time; of samples with the same time the last one is kept (like the FIT
    /// importer), so no interval has zero length.
    static func normalized(_ samples: [DiveSample]) -> [DiveSample] {
        let sorted = samples.enumerated().sorted {
            $0.element.elapsedSeconds != $1.element.elapsedSeconds
                ? $0.element.elapsedSeconds < $1.element.elapsedSeconds : $0.offset < $1.offset
        }.map(\.element)
        var result: [DiveSample] = []
        result.reserveCapacity(sorted.count)
        for sample in sorted {
            if let last = result.last, abs(last.elapsedSeconds - sample.elapsedSeconds) < 1e-9 {
                result[result.count - 1] = sample
            } else {
                result.append(sample)
            }
        }
        return result
    }

    private static func speeds(of samples: [DiveSample]) -> [Double] {
        let count = samples.count
        return samples.indices.map { index -> Double in
            if let given = samples[index].verticalSpeedMetersPerSecond, given.isFinite { return given }
            guard count >= 2 else { return 0 }
            let t = samples[index].elapsedSeconds
            let hasBefore = index > 0 && t - samples[index - 1].elapsedSeconds <= maximumGap
            let hasAfter = index + 1 < count && samples[index + 1].elapsedSeconds - t <= maximumGap
            let here = samples[index]
            switch (hasBefore, hasAfter) {
            case (true, true):
                // Uneven spacing: the slopes on both sides weighted by the other side's length
                // (exact for a parabola, so a smooth turn reads 0 at its deepest point).
                let a = samples[index - 1], b = samples[index + 1]
                let h1 = here.elapsedSeconds - a.elapsedSeconds, h2 = b.elapsedSeconds - here.elapsedSeconds
                let s1 = (here.depthMeters - a.depthMeters) / h1, s2 = (b.depthMeters - here.depthMeters) / h2
                return (h2 * s1 + h1 * s2) / (h1 + h2)
            case (true, false):
                let a = samples[index - 1]
                return (here.depthMeters - a.depthMeters) / (here.elapsedSeconds - a.elapsedSeconds)
            case (false, true):
                let b = samples[index + 1]
                return (b.depthMeters - here.depthMeters) / (b.elapsedSeconds - here.elapsedSeconds)
            case (false, false):
                return 0
            }
        }
    }

    /// Linear interpolation between recorded samples. Returns nil outside the recorded interval.
    func reading(at seconds: Double) -> DiveReading? {
        guard seconds.isFinite,
              let first = samples.first, let last = samples.last,
              seconds >= first.elapsedSeconds, seconds <= last.elapsedSeconds else { return nil }

        if samples.count == 1 || seconds == last.elapsedSeconds {
            return DiveReading(elapsedSeconds: seconds, depthMeters: last.depthMeters,
                               temperatureCelsius: last.temperatureCelsius,
                               verticalSpeedMetersPerSecond: samples.count == 1 ? nil : sampleSpeeds[samples.count - 1])
        }

        var low = 0
        var high = samples.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if samples[mid].elapsedSeconds <= seconds { low = mid } else { high = mid }
        }
        let a = samples[low]
        let b = samples[low + 1]
        let interval = b.elapsedSeconds - a.elapsedSeconds
        let fraction = interval > 0 ? (seconds - a.elapsedSeconds) / interval : 0
        let depth = a.depthMeters + (b.depthMeters - a.depthMeters) * fraction
        let temp: Double?
        if let ta = a.temperatureCelsius, let tb = b.temperatureCelsius {
            temp = ta + (tb - ta) * fraction
        } else { temp = a.temperatureCelsius ?? b.temperatureCelsius }
        let verticalSpeed: Double
        if interval > Self.maximumGap {
            verticalSpeed = (b.depthMeters - a.depthMeters) / interval
        } else {
            let va = sampleSpeeds[low], vb = sampleSpeeds[low + 1]
            verticalSpeed = va + (vb - va) * fraction
        }
        return DiveReading(elapsedSeconds: seconds, depthMeters: depth,
                           temperatureCelsius: temp,
                           verticalSpeedMetersPerSecond: verticalSpeed)
    }
}

/// The HUD's 深度變化速度 text (1.8): the speed without its sign (ascending is not shown
/// negative), in m/s, cut — not rounded — to one decimal in decimal terms, so 1.12…1.19 all
/// read 1.1 and exactly 1.20 reads 1.2. The tiny allowance makes a value such as 0.7, which
/// is 0.69999… in binary, read 0.7. Only the live text is cut; summaries and curves use the
/// full value.
enum HUDSpeedFormat {
    static func tenths(_ speed: Double?) -> Double {
        guard let speed, speed.isFinite else { return 0 }
        return (abs(speed) * 10 + 1e-6).rounded(.down) / 10
    }

    static func text(_ speed: Double?) -> String {
        String(format: "%.1f m/s", tenths(speed))
    }
}
