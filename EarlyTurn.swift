import SwiftUI

// MARK: - Early Turn (1.8.1, 2026-12-14 Early Turn 改版報告書)
//
// The declared depth (宣告深度) is the dive's target; the real maximum depth is where the
// diver got to. The depth gauge shows both: 「宣告 30 m」 at the declared value and, from the
// moment the diver reaches the turn depth until the end of the dive, a yellow
// 「Early Turn 20 m」. The settings belong to the dive being edited (02), not to the HUD's
// look: another log or another dive starts empty. The summary, the curve and the average
// speeds always use the real maximum depth.

/// A depth typed into a field: empty, a finite depth above 0, or not usable.
enum DepthEntry: Equatable {
    case empty
    case depth(Double)
    case invalid

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .applyingTransform(.fullwidthToHalfwidth, reverse: false)?
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "m", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces) ?? ""
        if trimmed.isEmpty { self = .empty; return }
        guard let value = Double(trimmed), value.isFinite, value > 0 else { self = .invalid; return }
        self = .depth(value)
    }

    var value: Double? { if case .depth(let value) = self { return value } else { return nil } }
}

/// What the watch-log dive's two fields hold (kept as typed, so the comparison uses the
/// typed precision: 29.9 m is not 30 m).
struct WatchTurnInputs: Equatable {
    var declaredText = ""
    var earlyTurnText = ""

    var declared: DepthEntry { DepthEntry(declaredText) }
    var earlyTurn: DepthEntry { DepthEntry(earlyTurnText) }
}

/// What the gauge shows for the declared depth and the Early Turn, for one dive. Times are
/// log times (the reading's elapsed seconds), so the preview and the export, which both read
/// the dive through the same sync, show the mark from the same frame.
struct EarlyTurnPlan: Equatable {
    /// The declared depth (宣告), drawn as 「宣告 X m」; it also widens the gauge's scale.
    var declaredDepth: Double?
    /// The yellow Early Turn mark's depth.
    var turnDepth: Double?
    /// Log time from which the mark shows (to the end of the dive).
    var turnLogTime: Double?
    /// Problems and notes for the fields (shown in 02, never drawn).
    var messages: [String] = []

    static let none = EarlyTurnPlan()

    /// Whether the yellow mark shows for a reading (nil outside the dive: hidden).
    func showsTurn(at reading: DiveReading?) -> Bool {
        guard let reading, turnDepth != nil, let start = turnLogTime else { return false }
        return reading.elapsedSeconds >= start - 1e-6
    }
}

enum EarlyTurnRules {
    /// The watch log (smart, advanced and manual sync alike): the declared depth as typed;
    /// a typed Early Turn depth shows from the first moment of the descent the log reaches it
    /// (between two samples, the time is interpolated).
    static func watchPlan(_ inputs: WatchTurnInputs, samples: [DiveSample]) -> EarlyTurnPlan {
        var plan = EarlyTurnPlan()
        var messages: [String] = []
        switch inputs.declared {
        case .depth(let value): plan.declaredDepth = value
        case .invalid: messages.append("宣告深度須為大於 0 的數字（公尺），請修正。")
        case .empty: break
        }
        switch inputs.earlyTurn {
        case .invalid:
            messages.append("Early Turn 深度須為大於 0 的數字（公尺），請修正；目前不顯示黃色標記。")
        case .empty:
            break
        case .depth(let turn):
            if let declared = plan.declaredDepth, turn >= declared {
                messages.append("Early Turn 深度應小於宣告深度 \(DepthGaugeGeometry.depthText(declared))；目前不顯示黃色標記。")
            } else if let time = firstReach(turn, in: samples) {
                plan.turnDepth = turn
                plan.turnLogTime = time
                let deepest = samples.map(\.depthMeters).max() ?? 0
                if deepest > turn + 0.3 {
                    messages.append("錶檔在 \(DepthGaugeGeometry.depthText(turn)) 之後繼續下潛到 \(DepthGaugeGeometry.depthText((deepest * 10).rounded() / 10))，請核對 Early Turn 深度（仍依錶檔播放）。")
                }
            } else {
                messages.append("本潛次未達設定深度（Early Turn \(DepthGaugeGeometry.depthText(turn))），不顯示黃色標記。")
            }
        }
        plan.messages = messages
        return plan
    }

    /// The manual nodes: no Early Turn field; when the real maximum depth is less than the
    /// declared depth, the mark is at the real maximum depth from the deepest node.
    static func manualPlan(declared: DepthEntry, profile: ManualDiveProfile?) -> EarlyTurnPlan {
        var plan = EarlyTurnPlan()
        switch declared {
        case .invalid:
            plan.messages = ["宣告深度須為大於 0 的數字（公尺），請修正。"]
            return plan
        case .empty:
            return plan
        case .depth(let value):
            plan.declaredDepth = value
        }
        guard let profile, let declaredDepth = plan.declaredDepth else { return plan }
        if profile.maximumDepth < declaredDepth {
            plan.turnDepth = profile.maximumDepth
            plan.turnLogTime = profile.bottomTime - profile.startTime
            plan.messages = ["實際最大深度 \(DepthGaugeGeometry.depthText(profile.maximumDepth)) 小於宣告深度 \(DepthGaugeGeometry.depthText(declaredDepth))：在最深節點顯示 Early Turn。"]
        } else {
            plan.messages = ["實際最大深度已達宣告深度，不顯示 Early Turn。"]
        }
        return plan
    }

    /// The first log time the descent reaches `depth` (before or at the first deepest sample),
    /// interpolated between the two samples around it; nil if the dive never gets there.
    static func firstReach(_ depth: Double, in unsorted: [DiveSample]) -> Double? {
        let samples = DiveDataInterpolator.normalized(unsorted)
        guard let deepest = samples.indices.max(by: { samples[$0].depthMeters < samples[$1].depthMeters }),
              samples[deepest].depthMeters >= depth - 1e-9 else { return nil }
        for index in 0...deepest where samples[index].depthMeters >= depth - 1e-9 {
            guard index > 0 else { return samples[0].elapsedSeconds }
            let a = samples[index - 1], b = samples[index]
            let span = b.depthMeters - a.depthMeters
            guard span > 0 else { return b.elapsedSeconds }
            let fraction = min(1, max(0, (depth - a.depthMeters) / span))
            return a.elapsedSeconds + (b.elapsedSeconds - a.elapsedSeconds) * fraction
        }
        return nil
    }
}

// MARK: - 02 fields

/// One optional depth field (m) with its own error line. The number pad has no return
/// key, so 「完成」 closes it while the field is being edited (清除 otherwise).
struct OptionalDepthField: View {
    let title: String
    @Binding var text: String
    let identifier: String

    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(title).font(.caption.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
                TextField("選填", text: $text)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 90)
                    .focused($editing)
                    .accessibilityIdentifier(identifier)
                Text("m").font(.caption.weight(.semibold)).foregroundStyle(DepthStudioColors.muted)
                Spacer(minLength: 0)
                if editing {
                    Button("完成") { editing = false }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent).tint(DepthStudioColors.cyan)
                        .accessibilityIdentifier("\(identifier).done")
                } else if !text.isEmpty {
                    Button("清除") { text = "" }
                        .font(.caption2)
                        .buttonStyle(.bordered).tint(DepthStudioColors.muted)
                        .accessibilityIdentifier("\(identifier).clear")
                }
            }
            if DepthEntry(text) == .invalid {
                Text("請輸入大於 0 的數字（公尺，可含小數）；這一欄目前不套用。")
                    .font(.caption2.weight(.semibold)).foregroundStyle(Color.orange)
                    .accessibilityIdentifier("\(identifier).error")
            }
        }
    }
}

/// 02 (watch log): 宣告深度 and Early Turn 深度, shared by the three sync modes.
struct WatchEarlyTurnFields: View {
    @Binding var inputs: WatchTurnInputs
    let plan: EarlyTurnPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("宣告深度與 Early Turn").font(.caption.weight(.bold))
            OptionalDepthField(title: "宣告深度", text: $inputs.declaredText, identifier: "turn.declared")
            OptionalDepthField(title: "Early Turn 深度", text: $inputs.earlyTurnText, identifier: "turn.earlyTurn")
            if !plan.messages.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(plan.messages, id: \.self) { message in
                        Text(message).font(.caption2.weight(.semibold)).foregroundStyle(Color.orange)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("turn.messages")
            }
            Text("宣告深度是本次目標，會標在垂直深度指示計上；手錶下潛到 Early Turn 深度時出現黃色標記並保留到潛水結束。不會改變實際最大深度、曲線或平均速率。")
                .font(.caption2).foregroundStyle(.secondary)
                .helpText()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DepthStudioColors.background, in: RoundedRectangle(cornerRadius: 12))
    }
}
