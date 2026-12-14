import SwiftUI

/// 02 in 「手動節點（無需手錶）」 (1.8), laid out like the pool mode's summary: the real maximum
/// depth and the three times (marked from the video or typed). Every change updates the
/// summary, the curve, the live depth and speed and the preview at once.
struct ManualNodesPanel: View {
    @Binding var nodes: DepthManualNodes
    let playback: PlaybackController

    @State private var depthText = ""
    @State private var entryField: DepthManualNodes.Field?
    @State private var entryText = ""
    @State private var entryError: String?

    private var duration: Double? { playback.hasVideo && playback.duration > 0 ? playback.duration : nil }
    private var problems: [DepthManualNodes.Problem] { nodes.problems(videoDuration: duration) }
    private var profile: ManualDiveProfile? { nodes.profile(videoDuration: duration) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("手動節點摘要").font(.subheadline.weight(.bold))
                Text("推算")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.orange, in: Capsule())
                    .accessibilityIdentifier("manual.estimated")
            }
            Text("HUD 的深度與速率依你輸入的最大深度和三個時間推算，不是手錶實測；水溫沒有來源，不會顯示。")
                .font(.caption2).foregroundStyle(.secondary)
                .helpText()

            HStack(spacing: 8) {
                Text("實際最大深度").font(.caption.weight(.semibold))
                TextField("例如 30", text: $depthText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 90)
                    .accessibilityIdentifier("manual.depth")
                Text("m").font(.caption.weight(.semibold)).foregroundStyle(DepthStudioColors.muted)
                Spacer()
            }
            .onChange(of: depthText) { _, text in applyDepth(text) }

            // 1.8.1: the declared depth (optional); the real maximum depth above stays the
            // one used for the summary, the curve and the speeds.
            OptionalDepthField(title: "宣告深度", text: $nodes.declaredText, identifier: "manual.declared")
            let turn = EarlyTurnRules.manualPlan(declared: DepthEntry(nodes.declaredText), profile: profile)
            if !turn.messages.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(turn.messages, id: \.self) { message in
                        Text(message).font(.caption2.weight(.semibold))
                            .foregroundStyle(turn.turnDepth != nil ? Color.yellow : DepthStudioColors.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("manual.turn")
            }

            VStack(spacing: 6) {
                ForEach([DepthManualNodes.Field.start, .bottom, .surface]) { field in nodeRow(field) }
            }

            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(problems, id: \.message) { problem in
                        Text("⚠︎ \(problem.message)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.orange)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("manual.problems")
            }

            if let entryError {
                Text(entryError).font(.caption2.weight(.semibold)).foregroundStyle(Color.orange)
                    .accessibilityIdentifier("manual.entryError")
            }

            let speeds = profile?.averageSpeeds ?? DiveAverageSpeeds(depth: nil, start: nil, bottom: nil, surface: nil)
            AverageSpeedsRow(speeds: speeds, estimated: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DepthStudioColors.background, in: RoundedRectangle(cornerRadius: 12))
        .onAppear { depthText = nodes.maximumDepth.map(Self.depthString) ?? "" }
        .alert("輸入影片時間", isPresented: Binding(get: { entryField != nil }, set: { if !$0 { entryField = nil } }),
               presenting: entryField) { field in
            TextField("例如 00:30.5", text: $entryText)
                .keyboardType(.numbersAndPunctuation)
                .accessibilityIdentifier("manual.timeEntry")
            Button("確定") { applyEntry(field) }
            Button("取消", role: .cancel) { entryField = nil }
        } message: { field in
            Text("「\(field.title)」：格式為 分:秒 或 分:秒.小數（例如 00:30.5），也可以直接輸入秒數。"
                 + (duration.map { "影片長度 \(PoolFormat.preciseClock($0))。" } ?? ""))
        }
    }

    private func nodeRow(_ field: DepthManualNodes.Field) -> some View {
        let time = nodes.time(of: field)
        let depth: String = {
            guard let d = nodes.maximumDepth, d.isFinite, d > 0 else { return "—" }
            return field == .bottom ? "\(Self.depthString(d)) m" : "0 m"
        }()
        let sinceStart: String = {
            guard let time, let start = nodes.startTime, time >= start else { return "—" }
            return "\(Self.secondsString(time - start)) 秒"
        }()
        let hasProblem = problems.contains { $0.field == field }
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(field.title).font(.caption.weight(.bold)).foregroundStyle(.white)
                Text("\(depth)・自下潛 \(sinceStart)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(DepthStudioColors.muted)
                    .accessibilityIdentifier("manual.info.\(field.rawValue)")
            }
            Spacer(minLength: 4)
            Button { if let time { playback.seek(to: time) } } label: {
                Text(time.map(PoolFormat.preciseClock) ?? "未標記")
                    .font(.system(.footnote, design: .monospaced).weight(.semibold))
                    .foregroundStyle(time == nil ? DepthStudioColors.muted : hasProblem ? Color.orange : Color.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .overlay(Capsule().stroke((hasProblem ? Color.orange : DepthStudioColors.cyan).opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(time == nil || !playback.hasVideo)
            .accessibilityLabel("跳到「\(field.title)」的時間")
            .accessibilityValue(time.map(PoolFormat.preciseClock) ?? "未標記")
            .accessibilityIdentifier("manual.time.\(field.rawValue)")

            Button { set(playback.preciseTime, for: field) } label: {
                Text("標記")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(playback.hasVideo ? .black : DepthStudioColors.muted)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(playback.hasVideo ? DepthStudioColors.cyan : Color.gray.opacity(0.3), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!playback.hasVideo)
            .accessibilityLabel("以目前影片時間標記「\(field.title)」")
            .accessibilityIdentifier("manual.mark.\(field.rawValue)")

            Menu {
                Button("輸入時間…") {
                    entryText = ""
                    entryField = field
                }
                Button("−0.1 秒") { nudge(field, by: -0.1) }
                Button("+0.1 秒") { nudge(field, by: 0.1) }
                Button("−1 秒") { nudge(field, by: -1) }
                Button("+1 秒") { nudge(field, by: 1) }
                if time != nil { Button("重設此點", role: .destructive) { set(nil, for: field) } }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(DepthStudioColors.muted)
            }
            .accessibilityLabel("「\(field.title)」的時間選項")
            .accessibilityIdentifier("manual.menu.\(field.rawValue)")
        }
        .padding(.vertical, 5).padding(.horizontal, 9)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private func set(_ value: Double?, for field: DepthManualNodes.Field) {
        entryError = nil
        nodes.setTime(value.map { ($0 * 1000).rounded() / 1000 }, for: field)
    }

    private func nudge(_ field: DepthManualNodes.Field, by delta: Double) {
        guard let time = nodes.time(of: field) else { return }
        set(max(0, time + delta), for: field)
    }

    private func applyEntry(_ field: DepthManualNodes.Field) {
        entryField = nil
        guard let seconds = PoolFormat.parseTime(entryText, videoDuration: duration) else {
            entryError = "無法辨識時間「\(entryText)」，請輸入例如 00:30.5（分:秒.小數）或 30.5（秒）。"
            return
        }
        // Out-of-range times are kept and shown as an error of that field, never applied to the HUD.
        set(seconds, for: field)
    }

    private func applyDepth(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if trimmed.isEmpty { nodes.maximumDepth = nil; return }
        nodes.maximumDepth = Double(trimmed) ?? .nan
    }

    static func depthString(_ depth: Double) -> String {
        depth == depth.rounded() ? "\(Int(depth))" : String(format: "%.1f", depth)
    }

    static func secondsString(_ seconds: Double) -> String {
        let rounded = (seconds * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }
}

/// 下潛平均速率、上升平均速率、整體平均速率 (1.8), in every depth-mode data source.
struct AverageSpeedsRow: View {
    let speeds: DiveAverageSpeeds
    var estimated = false

    var body: some View {
        HStack(spacing: 8) {
            item("下潛平均速率", DiveAverageSpeeds.text(speeds.descent), id: "descent")
            item("上升平均速率", DiveAverageSpeeds.text(speeds.ascent), id: "ascent")
            item("整體平均速率", DiveAverageSpeeds.text(speeds.overall), id: "overall")
        }
    }

    private func item(_ title: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(estimated ? "\(title)（推算）" : title).font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(DepthStudioColors.cyan)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(estimated ? "\(title)（推算）" : title)
        .accessibilityValue(value)
        .accessibilityIdentifier("speed.\(id)")
    }
}
