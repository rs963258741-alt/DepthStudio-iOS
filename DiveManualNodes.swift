import Foundation

/// Where the depth mode's HUD gets its dive (1.8).
enum DepthDataSource: String, CaseIterable, Identifiable {
    case watch, manual

    var id: String { rawValue }
    var title: String { self == .watch ? "手錶數據" : "手動節點（無需手錶）" }

    /// Shown every time before entering the manual nodes.
    static let manualReminder = "手動節點模式無須匯入手錶數據。HUD 的深度與速率僅依你輸入的最大深度和三個時間節點推算，可能與實際潛水情況有誤差。"
}

/// 深度模式「手動節點（無需手錶）」(1.8): without a watch log, the HUD's depth and speed are
/// worked out from the real maximum depth D and three video times — 開始下潛 t₀, 抵達最大深度
/// t₁, 回到水面 t₂. It is an estimate, not a measurement (the summary says 「推算」).
///
/// The watch log and its time sync are separate and kept: switching the data source back
/// uses them again unchanged.
struct DepthManualNodes: Equatable {
    var maximumDepth: Double?
    var startTime: Double?
    var bottomTime: Double?
    var surfaceTime: Double?
    /// 1.8.1 宣告深度 (optional, as typed): a real maximum depth less than it shows the
    /// Early Turn at the deepest node. It never replaces the real maximum depth.
    var declaredText = ""

    enum Field: String, CaseIterable, Identifiable {
        case maximumDepth, start, bottom, surface
        var id: String { rawValue }
        var title: String {
            switch self {
            case .maximumDepth: return "實際最大深度"
            case .start: return "開始下潛"
            case .bottom: return "抵達最大深度"
            case .surface: return "回到水面"
            }
        }
    }

    struct Problem: Equatable {
        let field: Field
        let message: String
    }

    func time(of field: Field) -> Double? {
        switch field {
        case .start: return startTime
        case .bottom: return bottomTime
        case .surface: return surfaceTime
        case .maximumDepth: return nil
        }
    }

    mutating func setTime(_ value: Double?, for field: Field) {
        switch field {
        case .start: startTime = value
        case .bottom: bottomTime = value
        case .surface: surfaceTime = value
        case .maximumDepth: break
        }
    }

    /// What is missing or wrong, each tied to its field: D a finite number above 0, and
    /// 0 ≤ t₀ < t₁ < t₂ ≤ the video's length (when a video is loaded).
    func problems(videoDuration: Double?) -> [Problem] {
        var result: [Problem] = []
        if let depth = maximumDepth {
            if !(depth.isFinite && depth > 0) { result.append(Problem(field: .maximumDepth, message: "最大深度須為大於 0 的數字。")) }
        } else {
            result.append(Problem(field: .maximumDepth, message: "請輸入實際最大深度（公尺）。"))
        }
        let duration = videoDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        for field in [Field.start, .bottom, .surface] {
            guard let value = time(of: field) else {
                result.append(Problem(field: field, message: "請標記或輸入「\(field.title)」的時間。"))
                continue
            }
            if !value.isFinite || value < 0 {
                result.append(Problem(field: field, message: "「\(field.title)」的時間不可小於 0。"))
            } else if let duration, value > duration + 1e-6 {
                result.append(Problem(field: field, message: "「\(field.title)」超過影片長度 \(PoolFormat.clock(duration))。"))
            }
        }
        if let t0 = startTime, let t1 = bottomTime, t0.isFinite, t1.isFinite, !(t0 < t1) {
            result.append(Problem(field: .bottom, message: "「抵達最大深度」必須晚於「開始下潛」。"))
        }
        if let t1 = bottomTime, let t2 = surfaceTime, t1.isFinite, t2.isFinite, !(t1 < t2) {
            result.append(Problem(field: .surface, message: "「回到水面」必須晚於「抵達最大深度」。"))
        }
        return result
    }

    /// The worked-out dive, or nil while anything is missing or wrong (nothing old is used).
    func profile(videoDuration: Double?) -> ManualDiveProfile? {
        guard problems(videoDuration: videoDuration).isEmpty,
              let depth = maximumDepth, let t0 = startTime, let t1 = bottomTime, let t2 = surfaceTime else { return nil }
        return ManualDiveProfile(maximumDepth: depth, startTime: t0, bottomTime: t1, surfaceTime: t2)
    }
}

/// The depth and speed of a manual-node dive at any video time.
///
/// Each part (down t₀→t₁, up t₁→t₂) uses its progress u (0…1) with
/// F(u) = u − 0.10·sin(2πu)/(2π): depth D·F(u) going down and D·(1 − F(u)) coming up, so
/// each part covers exactly D. The speed is (D / part's seconds)·(1 − 0.10·cos(2πu)), within
/// about ±10 % of the part's average — it changes smoothly, the same way every time (no
/// random values). At the turn (t₁) the speed is 0.0; outside t₀…t₂ there is no reading.
/// (The pool mode's speed method follows a swimmer in the image or a simulated wobble along
/// the lane; it does not apply to depth, so the brief's formula is used.)
struct ManualDiveProfile: Equatable {
    let maximumDepth: Double
    let startTime: Double
    let bottomTime: Double
    let surfaceTime: Double

    static let wobble = 0.10
    /// Seconds between the generated samples.
    static let step = 0.1

    var descentSeconds: Double { bottomTime - startTime }
    var ascentSeconds: Double { surfaceTime - bottomTime }

    static func progress(_ u: Double) -> Double {
        let x = min(1, max(0, u))
        return x - wobble * sin(2 * .pi * x) / (2 * .pi)
    }

    static func speedFactor(_ u: Double) -> Double {
        1 - wobble * cos(2 * .pi * min(1, max(0, u)))
    }

    /// Depth at a video time; nil outside the dive.
    func depth(atVideoTime t: Double) -> Double? {
        guard t.isFinite, t >= startTime, t <= surfaceTime else { return nil }
        if t <= bottomTime { return maximumDepth * Self.progress((t - startTime) / descentSeconds) }
        return maximumDepth * (1 - Self.progress((t - bottomTime) / ascentSeconds))
    }

    /// Signed vertical speed (positive = going down) at a video time; 0 at the turn.
    func speed(atVideoTime t: Double) -> Double? {
        guard t.isFinite, t >= startTime, t <= surfaceTime else { return nil }
        if abs(t - bottomTime) < 1e-9 { return 0 }
        if t < bottomTime { return maximumDepth / descentSeconds * Self.speedFactor((t - startTime) / descentSeconds) }
        return -maximumDepth / ascentSeconds * Self.speedFactor((t - bottomTime) / ascentSeconds)
    }

    /// The dive as a log: samples every `step` seconds from t₀ (log time 0) to t₂, with the
    /// exact turn and surface times, each with its own speed. The HUD, the chart, the gauge
    /// and the export read it like a watch log, through `sync`.
    var record: DiveRecord {
        var times = Array(stride(from: startTime, to: surfaceTime, by: Self.step))
        times.append(contentsOf: [bottomTime, surfaceTime])
        let unique = Array(Set(times.map { ($0 * 1e6).rounded() / 1e6 })).sorted()
        let samples = unique.enumerated().map { index, t in
            DiveSample(id: index, elapsedSeconds: t - startTime, depthMeters: max(0, depth(atVideoTime: t) ?? 0),
                       temperatureCelsius: nil, verticalSpeedMetersPerSecond: speed(atVideoTime: t) ?? 0)
        }
        return DiveRecord(manufacturer: nil, computerModel: "手動節點（推算）", serialNumber: nil, dateTime: nil,
                          durationSeconds: surfaceTime - startTime, maximumDepthMeters: maximumDepth,
                          averageDepthMeters: DiveSessionSplitter.averageDepth(samples), samples: samples)
    }

    /// Log time = video time − t₀.
    var sync: TimelineSync { (try? TimelineSync(offsetSeconds: -startTime)) ?? (try! TimelineSync(offsetSeconds: 0)) }

    var averageSpeeds: DiveAverageSpeeds {
        DiveAverageSpeeds(depth: maximumDepth, start: startTime, bottom: bottomTime, surface: surfaceTime)
    }
}

/// 下潛、上升、整體平均速率 of a dive (1.8, every depth-mode data source): the vertical
/// distance D from the surface to the real maximum depth over each part's seconds —
/// descent D/(t₁ − t₀), ascent D/(t₂ − t₁) (a stay at the bottom after first reaching it
/// counts towards the ascent), overall 2D/(t₂ − t₀). Up and down are both distances, so
/// they do not cancel; extra ups and downs are not added. Rounded to one decimal only when
/// shown; a part without trustworthy times shows 「—」.
struct DiveAverageSpeeds: Equatable {
    let descent: Double?
    let ascent: Double?
    let overall: Double?

    init(depth: Double?, start: Double?, bottom: Double?, surface: Double?) {
        func rate(_ distance: Double?, _ from: Double?, _ to: Double?) -> Double? {
            guard let distance, let from, let to, distance.isFinite, distance > 0, to > from else { return nil }
            return distance / (to - from)
        }
        descent = rate(depth, start, bottom)
        ascent = rate(depth, bottom, surface)
        overall = rate(depth.map { 2 * $0 }, start, surface)
    }

    /// From a watch log: start of the descent, first arrival at the real maximum depth and
    /// return to the surface (the sync's landmarks; a log that does not start or end at the
    /// surface has no start or surface time).
    init(landmarks: DiveLogLandmarks?) {
        self.init(depth: landmarks?.maximumDepth, start: landmarks?.descentStartTime,
                  bottom: landmarks?.firstMaximumTime, surface: landmarks?.surfaceTime)
    }

    /// "1.5 m/s" (rounded half up to one decimal at the end) or "—".
    static func text(_ speed: Double?) -> String {
        guard let speed, speed.isFinite else { return "—" }
        return String(format: "%.1f m/s", (speed * 10).rounded() / 10)
    }
}

/// The manual dive's log, built once per set of values (1.8): the preview's views get the same
/// samples array (so DiveInterpolatorCache can reuse its interpolator) instead of a new one for
/// each view on each redraw.
final class ManualRecordCache: @unchecked Sendable {
    static let shared = ManualRecordCache()

    private let lock = NSLock()
    private var profile: ManualDiveProfile?
    private var cached: DiveRecord?

    func record(for profile: ManualDiveProfile) -> DiveRecord {
        lock.lock()
        defer { lock.unlock() }
        if profile == self.profile, let cached { return cached }
        let record = profile.record
        self.profile = profile
        cached = record
        return record
    }
}
