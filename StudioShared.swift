import SwiftUI
import AVFoundation
import Observation
import UIKit

// MARK: - Output format (版型)

/// Shape of the exported video, chosen in the preview. The source video fills the frame
/// (centre crop), in the preview and in the export alike.
enum OutputAspect: String, CaseIterable, Identifiable, Codable {
    case original
    case square
    case portrait45
    case vertical916
    case landscape169

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "原始"
        case .square: return "1:1"
        case .portrait45: return "4:5"
        case .vertical916: return "9:16"
        case .landscape169: return "16:9"
        }
    }

    var icon: String {
        switch self {
        case .original: return "arrow.up.left.and.arrow.down.right"
        case .square, .portrait45: return "camera"
        case .vertical916: return "play.rectangle"
        case .landscape169: return "rectangle"
        }
    }

    /// Height of the picker tile, so each tile hints at its shape.
    var tileHeight: CGFloat {
        switch self {
        case .original, .square: return 58
        case .portrait45: return 64
        case .vertical916: return 74
        case .landscape169: return 46
        }
    }

    /// Width ÷ height of the output frame. `source` is the source video's display aspect.
    func ratio(source: CGFloat?) -> CGFloat {
        let ratio: CGFloat
        switch self {
        case .original:
            if let source, source.isFinite, source > 0 { ratio = source } else { ratio = 9.0 / 16.0 }
        case .square: ratio = 1
        case .portrait45: ratio = 4.0 / 5.0
        case .vertical916: ratio = 9.0 / 16.0
        case .landscape169: ratio = 16.0 / 9.0
        }
        return min(2.5, max(0.4, ratio))
    }
}

enum ExportSizing {
    /// The largest output: the pixel count of 4K UHD (3840 × 2160).
    static let maximumPixelCount: CGFloat = 3840 * 2160
    /// Used before the source video's size is known.
    static let fallbackPixelCount: CGFloat = 1920 * 1080

    /// Output frame for the chosen shape at the source video's quality: the frame has the
    /// source's pixel count (at most 4K UHD's). A 4K source gives 3840 × 2160 (16:9) or
    /// 2160 × 3840 (9:16), a 1080p source 1920 × 1080 or 1080 × 1920, and so on; other
    /// shapes keep the same pixel count (1:1 from 4K is 2880 × 2880).
    static func renderSize(aspect ratio: CGFloat, sourceSize: CGSize?) -> CGSize {
        let r = (ratio.isFinite && ratio > 0) ? ratio : 9.0 / 16.0
        let pixels = pixelCount(of: sourceSize)
        let width = (pixels * r).squareRoot()
        let height = (pixels / r).squareRoot()
        return CGSize(width: multipleOf8(width), height: multipleOf8(height))
    }

    static func pixelCount(of sourceSize: CGSize?) -> CGFloat {
        guard let size = sourceSize, size.width.isFinite, size.height.isFinite,
              size.width >= 16, size.height >= 16 else { return fallbackPixelCount }
        return min(maximumPixelCount, size.width * size.height)
    }

    /// 「4K」「1080P」…: the quality class of an output frame (by its pixel count, so every
    /// shape of the same source has the same label).
    static func qualityLabel(for size: CGSize) -> String {
        let pixels = size.width * size.height
        if pixels >= 3840 * 2160 * 0.97 { return "4K" }
        if pixels >= 2560 * 1440 * 0.97 { return "2K" }
        if pixels >= 1920 * 1080 * 0.97 { return "1080P" }
        if pixels >= 1280 * 720 * 0.97 { return "720P" }
        return "\(Int(min(size.width, size.height)))P"
    }

    private static func multipleOf8(_ value: CGFloat) -> CGFloat {
        CGFloat(max(16, Int((value / 8).rounded()) * 8))
    }
}

/// Centre snapping while dragging a HUD field (positions are % of the stage, so the
/// stage centre is 50 % in every output shape).
enum HUDSnapping {
    static let threshold = 2.0
    static let center = 50.0

    /// The field's new centre: the stage centre wins within the threshold, then the
    /// centres of the other visible fields. `verticalOffset` is the HUD's overall vertical
    /// offset, so the centre is where the field is shown.
    static func snap(x: Double, y: Double, verticalOffset: Double, others: [HUDPoint]) -> HUDPoint {
        var x = x
        var y = y
        var snappedX = false
        var snappedY = false
        if abs(x - center) < threshold { x = center; snappedX = true }
        if abs(y + verticalOffset - center) < threshold { y = center - verticalOffset; snappedY = true }
        for other in others {
            if !snappedX, abs(x - other.x) < threshold { x = other.x; snappedX = true }
            if !snappedY, abs(y - other.y) < threshold { y = other.y; snappedY = true }
        }
        return HUDPoint(x: min(99, max(1, x)), y: min(99, max(1, y)))
    }

    static func isCentered(_ value: Double) -> Bool { abs(value - center) < 0.001 }

    /// 1.7: the same pull in every output shape — a fixed distance on the screen instead of
    /// 2 % of each side (which was 12 pt tall in 9:16 but 4 pt in 16:9).
    static let thresholdPoints = 6.0

    /// `snap(x:y:…)` with the threshold in screen points for a stage of `size`.
    static func snap(x: Double, y: Double, verticalOffset: Double, others: [HUDPoint], size: CGSize) -> HUDPoint {
        let tx = thresholdPoints / Double(max(1, size.width)) * 100
        let ty = thresholdPoints / Double(max(1, size.height)) * 100
        var x = x
        var y = y
        var snappedX = false
        var snappedY = false
        if abs(x - center) < tx { x = center; snappedX = true }
        if abs(y + verticalOffset - center) < ty { y = center - verticalOffset; snappedY = true }
        for other in others {
            if !snappedX, abs(x - other.x) < tx { x = other.x; snappedX = true }
            if !snappedY, abs(y - other.y) < ty { y = other.y; snappedY = true }
        }
        return HUDPoint(x: min(99, max(1, x)), y: min(99, max(1, y)))
    }
}

/// A HUD field being dragged: its position is drawn from here while the finger moves, and
/// saved to the settings a few times a second and when the finger lifts (1.7). Writing the
/// settings on every movement redrew the whole page and made dragging stick on the phone.
struct HUDLiveDrag: Equatable {
    var id: String
    var point: HUDPoint
}

/// Takes touches in the field's frame plus `padding` around it (the layout stays the same;
/// the accessibility frame includes the margin). Only used while the layout is editable, so
/// the floating preview and a locked layout show the fields at their own size.
struct HUDHitArea: ViewModifier {
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .contentShape(Rectangle())
            .padding(-padding)
    }
}

enum HUDDragTuning {
    /// Extra touch area around small fields (text), so every field is easy to pick up in
    /// every output shape (a 16:9 stage makes the labels only a few points tall).
    static let hitPadding: CGFloat = 18
    /// Seconds between saves of the position while dragging (the floating preview follows).
    static let saveInterval: TimeInterval = 0.12
    /// Large fields that need no extra touch area (and would cover their neighbours).
    static let largeIDs: Set<String> = ["profileBlock", "depthGauge"]
}

enum HUDMetrics {
    /// HUD text, lines and markers scale with the frame's short side, so the HUD keeps its
    /// proportions in every output shape. For portrait frames this is the width.
    static func unit(for size: CGSize) -> CGFloat { max(1, min(size.width, size.height)) }

    /// One preview "point" at the reference stage width of 360 pt, for converting fixed
    /// point values (line widths, glow radii, tracking) into export pixels.
    static func point(unit: CGFloat) -> CGFloat { unit / 360 }
}

// MARK: - Playback

/// Owns the AVPlayer of the imported video and publishes its time. Views that show the
/// time read it from here, so only those views refresh during playback.
@MainActor
@Observable
final class PlaybackController {
    private(set) var player: AVPlayer?
    private(set) var url: URL?
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    /// Display width ÷ height of the loaded video (after rotation), once it is known.
    private(set) var videoAspect: CGFloat?
    /// Display size in pixels of the loaded video (after rotation), once it is known.
    private(set) var videoSize: CGSize?
    /// Duration of one frame of the loaded video, once it is known (for frame stepping).
    private(set) var frameDuration: Double?

    @ObservationIgnored private var timeObserver: Any?
    /// The target of a seek that has not finished yet: the player still reports the old time
    /// until then, so 擷取時間 right after a step uses this.
    @ObservationIgnored private var pendingSeekTarget: Double?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?

    var hasVideo: Bool { player != nil }

    func load(url: URL) {
        unload()
        let player = AVPlayer(url: url)
        self.player = player
        self.url = url
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 15),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return }
                let seconds = time.seconds
                self.currentTime = seconds.isFinite ? max(0, seconds) : 0
                if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 {
                    self.duration = itemDuration
                }
            }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] observed, _ in
            let playing = observed.timeControlStatus == .playing
            Task { @MainActor in self?.isPlaying = playing }
        }
        Task { @MainActor [weak self] in
            guard let info = await Self.loadVideoInfo(url: url) else { return }
            guard let self, self.url == url else { return }
            self.videoAspect = info.size.width / info.size.height
            self.videoSize = info.size
            if info.duration > 0 { self.duration = info.duration }
            let frame = await Self.loadFrameDuration(url: url)
            if self.url == url { self.frameDuration = frame }
        }
    }

    func unload() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        player?.pause()
        player = nil
        url = nil
        currentTime = 0
        duration = 0
        isPlaying = false
        videoAspect = nil
        videoSize = nil
        frameDuration = nil
        pendingSeekTarget = nil
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        let upper = duration > 0 ? duration : max(0, seconds)
        let safe = min(max(0, seconds), upper)
        pendingSeekTarget = safe
        player.seek(to: CMTime(seconds: safe, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.pendingSeekTarget == safe { self?.pendingSeekTarget = nil }
            }
        }
        currentTime = safe
    }

    func togglePlayback() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 0.05 { seek(to: 0) }
            player.play()
        }
    }

    func pause() { player?.pause() }

    func step(by delta: Double) {
        pause()
        seek(to: currentTime + delta)
    }

    /// The player's own current time (not the last periodic update), for capturing a
    /// video time exactly where the video is.
    var preciseTime: Double {
        if let pendingSeekTarget { return pendingSeekTarget }
        guard let seconds = player?.currentTime().seconds, seconds.isFinite else { return currentTime }
        let upper = duration > 0 ? duration : seconds
        return min(max(0, seconds), upper)
    }

    /// Pauses and moves from the player's exact time (fine positioning: ±0.1 s).
    func stepPrecisely(by delta: Double) {
        pause()
        seek(to: preciseTime + delta)
    }

    /// Pauses and moves by whole frames (上一影格／下一影格); nil frame rate falls back to 1/30 s.
    func stepFrames(_ count: Int) {
        let frame = frameDuration ?? 1.0 / 30
        stepPrecisely(by: Double(count) * frame)
    }

    nonisolated static func loadFrameDuration(url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        if let minimum = try? await track.load(.minFrameDuration), minimum.seconds.isFinite, minimum.seconds > 0 {
            return minimum.seconds
        }
        if let rate = try? await track.load(.nominalFrameRate), rate > 0 { return 1 / Double(rate) }
        return nil
    }

    nonisolated static func loadVideoInfo(url: URL) async -> (size: CGSize, duration: Double)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return nil }
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        guard abs(rect.width) > 0, abs(rect.height) > 0 else { return nil }
        let seconds = (try? await asset.load(.duration))?.seconds ?? 0
        return (CGSize(width: abs(rect.width), height: abs(rect.height)), seconds.isFinite ? seconds : 0)
    }
}

/// Shows the player's video filling its frame (centre crop), matching the export.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Play / scrub / frame-step controls under the preview.
struct PlaybackControls: View {
    let playback: PlaybackController

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button { playback.togglePlayback() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.headline).frame(width: 40, height: 40)
                }
                .buttonStyle(.bordered)
                .tint(Color.cyan)
                .accessibilityIdentifier("playback.toggle")

                Slider(value: Binding(get: { playback.currentTime }, set: { playback.seek(to: $0) }),
                       in: 0...max(playback.duration, 0.1))
                    .tint(Color.cyan)

                Text("\(StudioFormat.clock(playback.currentTime)) / \(StudioFormat.clock(playback.duration))")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            HStack(spacing: 8) {
                ForEach([-0.5, -0.033, 0.033, 0.5], id: \.self) { step in
                    Button(step > 0 ? String(format: "+%.2gs", step) : String(format: "%.2gs", step)) {
                        playback.step(by: step)
                    }
                    .font(.caption.monospacedDigit())
                    .buttonStyle(.bordered)
                    .tint(DepthStudioColors.muted)
                }
            }
        }
    }
}

// MARK: - Pickers and panels

/// 版型 picker: 原始 / 1:1 / 4:5 / 9:16 / 16:9.
struct OutputAspectPicker: View {
    @Binding var selection: OutputAspect

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(OutputAspect.allCases) { aspect in
                Button { selection = aspect } label: {
                    VStack(spacing: 5) {
                        Image(systemName: aspect.icon).font(.system(size: 14, weight: .semibold))
                        Text(aspect.title).font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: aspect.tileHeight)
                    .foregroundStyle(selection == aspect ? Color.black : Color.white)
                    .background(selection == aspect ? Color.white : Color.white.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("輸出版型 \(aspect.title)")
                .accessibilityIdentifier("aspect.\(aspect.rawValue)")
            }
        }
    }
}

/// 「預覽影像」 sizes (1.8): small is the size of 1.7, medium and large are 1.35 and 1.70 times
/// as wide (the same shape). When the screen cannot hold the large one, medium and large are
/// made smaller (and on a very small screen all three), so they stay three different sizes.
enum FloatingPreviewSize: Int, CaseIterable, Identifiable {
    case small, medium, large

    var id: Int { rawValue }
    var factor: CGFloat { [1.0, 1.35, 1.70][rawValue] }
    var title: String { ["小", "中", "大"][rawValue] }
    var identifier: String { ["small", "medium", "large"][rawValue] }
}

/// The floating preview's size and place on the screen (kept while the screen is open, also
/// when it is closed and opened again). Only the editing screen uses it; the export does not.
struct FloatingPreviewPlacement: Equatable {
    var size: FloatingPreviewSize = .small
    /// Top-left corner in the screen area; nil = the top-right corner.
    var origin: CGPoint?
}

/// Semi-transparent floating preview shown while adjusting settings further down the page.
/// Its content is the live video with the HUD drawn at the same proportions as the stage
/// and the export, so every change shows immediately.
///
/// 1.8: three sizes (小／中／大); dragging the video or the top bar moves the window, which
/// stays where it is let go and is kept inside the screen (also after a size change or a
/// rotation); its own timeline and play button drive the same player as the main preview,
/// so the stage, the window and the HUD always show the same time. The HUD in the window
/// cannot be selected, moved, scaled or rotated (edit it in 「影像與 HUD 預覽」).
struct FloatingPreviewPanel<Content: View>: View {
    let aspect: CGFloat
    let playback: PlaybackController
    @Binding var placement: FloatingPreviewPlacement
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragStart: CGPoint?
    @State private var liveOrigin: CGPoint?

    // (Computed: a generic type cannot have stored static properties.)
    private static var margin: CGFloat { 8 }
    private static var barHeight: CGFloat { 30 }
    private static var controlsHeight: CGFloat { 36 }

    /// The size of 1.7 (small).
    static func baseVideoSize(aspect: CGFloat) -> CGSize {
        if aspect >= 1 { return CGSize(width: 250, height: 250 / aspect) }
        return CGSize(width: min(170, 300 * aspect), height: min(170, 300 * aspect) / aspect)
    }

    /// The video's size for `size` in a screen area of `container`.
    static func videoSize(aspect: CGFloat, size: FloatingPreviewSize, container: CGSize) -> CGSize {
        let base = baseVideoSize(aspect: aspect)
        let availableWidth = max(80, container.width - 2 * margin)
        let availableHeight = max(80, container.height * 0.75 - barHeight - controlsHeight)
        // The largest factor that still fits the screen area.
        let room = min(availableWidth / base.width, availableHeight / base.height)
        let largest = FloatingPreviewSize.large.factor
        let factor: CGFloat
        if room >= largest {
            factor = size.factor
        } else if room >= 1.2 {
            // Small stays; large takes the room there is; medium halfway.
            factor = [1, 1 + (room - 1) / 2, room][size.rawValue]
        } else {
            factor = size.factor * room / largest
        }
        return CGSize(width: (base.width * factor).rounded(), height: (base.height * factor).rounded())
    }

    var body: some View {
        GeometryReader { proxy in
            let container = proxy.size
            let video = Self.videoSize(aspect: aspect, size: placement.size, container: container)
            let panel = CGSize(width: max(video.width, 176), height: Self.barHeight + video.height + Self.controlsHeight)
            let origin = clamped(liveOrigin ?? placement.origin
                                 ?? CGPoint(x: container.width - panel.width - 12, y: Self.margin),
                                 panel: panel, container: container)
            VStack(spacing: 0) {
                topBar(panel: panel, container: container, origin: origin)
                stage(video: video, panel: panel, container: container, origin: origin)
                controls
            }
            .frame(width: panel.width, height: panel.height)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(DepthStudioColors.cyan.opacity(0.7), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("floatingPreview")
            .position(x: origin.x + panel.width / 2, y: origin.y + panel.height / 2)
        }
    }

    private func topBar(panel: CGSize, container: CGSize, origin: CGPoint) -> some View {
        HStack(spacing: 4) {
            // A system segmented control: three small custom buttons in the moving window
            // took taps one place off in the UI tests (小 selected 中).
            Picker("預覽影像尺寸", selection: $placement.size) {
                ForEach(FloatingPreviewSize.allCases) { size in Text(size.title).tag(size) }
            }
            .pickerStyle(.segmented)
            .frame(width: 96)
            .accessibilityIdentifier("floatingPreview.size")
            // The empty part of the bar moves the window too.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(moveGesture(panel: panel, container: container, origin: origin))
                .accessibilityHidden(true)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color.black.opacity(0.65))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("關閉預覽影像")
            .accessibilityIdentifier("floatingPreview.close")
        }
        .padding(.horizontal, 6)
        .frame(height: Self.barHeight)
    }

    private func stage(video: CGSize, panel: CGSize, container: CGSize, origin: CGPoint) -> some View {
        content()
            .frame(width: video.width, height: video.height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(0.92)
            // The HUD here is locked: touches never reach it.
            .allowsHitTesting(false)
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(moveGesture(panel: panel, container: container, origin: origin))
                    .accessibilityElement()
                    .accessibilityLabel("拖曳以移動預覽影像")
                    .accessibilityIdentifier("floatingPreview.dragArea")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("floatingPreview.stage")
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button { playback.togglePlayback() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.caption.weight(.bold))
                    .frame(width: 26, height: 26)
                    .foregroundStyle(DepthStudioColors.cyan)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!playback.hasVideo)
            .accessibilityLabel(playback.isPlaying ? "暫停" : "播放")
            .accessibilityIdentifier("floatingPreview.play")
            Slider(value: Binding(get: { playback.currentTime }, set: { playback.seek(to: $0) }),
                   in: 0...max(playback.duration, 0.1))
                .tint(DepthStudioColors.cyan)
                .disabled(!playback.hasVideo)
                .accessibilityIdentifier("floatingPreview.slider")
            Text(StudioFormat.clock(playback.currentTime))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityIdentifier("floatingPreview.time")
        }
        .padding(.horizontal, 6)
        .frame(height: Self.controlsHeight)
    }

    /// Moves the window with the finger; it stays where it is let go (inside the screen).
    private func moveGesture(panel: CGSize, container: CGSize, origin: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? origin
                if dragStart == nil { dragStart = origin }
                liveOrigin = clamped(CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height),
                                     panel: panel, container: container)
            }
            .onEnded { _ in
                placement.origin = liveOrigin ?? origin
                liveOrigin = nil
                dragStart = nil
            }
    }

    private func clamped(_ point: CGPoint, panel: CGSize, container: CGSize) -> CGPoint {
        let maxX = max(Self.margin, container.width - panel.width - Self.margin)
        let maxY = max(Self.margin, container.height - panel.height - Self.margin)
        return CGPoint(x: min(maxX, max(Self.margin, point.x)), y: min(maxY, max(Self.margin, point.y)))
    }
}

/// Small 「預覽影像」 button placed in each settings section.
struct FloatingPreviewButton: View {
    @Binding var isShowing: Bool

    var body: some View {
        Button { isShowing.toggle() } label: {
            Label(isShowing ? "關閉預覽" : "預覽影像", systemImage: isShowing ? "eye.slash" : "eye")
                .font(.caption.weight(.bold))
                .foregroundStyle(isShowing ? Color.black : DepthStudioColors.cyan)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(isShowing ? DepthStudioColors.cyan : DepthStudioColors.background, in: Capsule())
                .overlay(Capsule().stroke(DepthStudioColors.cyan.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("floatingPreview.toggle")
    }
}

// MARK: - Export texts

enum ExportHelp {
    /// The export section's description before an export (a help text, hidden unless 「?」 is on).
    static let defaultInfo = "依來源影片畫質輸出 MP4（4K 來源輸出 4K、1080P 來源輸出 1080P）；完成後另存為新的照片項目，原始影片不變。"
    /// 1.8.2: one export at a time, for both modes.
    static let otherModeBusy = "另一個模式正在輸出影片，完成後才能開始新的輸出。"

    /// The screen's status line when an export ends (1.8.2: kept like before 1.8.2).
    static func statusLine(for phase: ExportJobPhase) -> String? {
        switch phase {
        case .finished(.saved): return "影片已另存為新的照片項目，原始影片沒有被修改。"
        case .finished(.waitingForForeground): return "影片已在背景完成，回到 App 後會詢問照片權限並儲存。"
        case .finished: return "影片已輸出，可透過分享按鈕另存。"
        case .failed, .interrupted: return "輸出未完成，沒有產生可用影片。"
        case .cancelled: return "已取消輸出。"
        default: return nil
        }
    }
}

// MARK: - Formatting

enum StudioFormat {
    static func clock(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.isFinite ? seconds.rounded(.down) : 0))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    /// "45 秒" / "2 分 05 秒".
    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total) 秒" }
        return String(format: "%d 分 %02d 秒", total / 60, total % 60)
    }
}

/// Progress text with a time-remaining estimate for an export.
struct ExportProgressClock {
    let startedAt: Date

    init(startedAt: Date = Date()) { self.startedAt = startedAt }

    func label(progress: Double, now: Date = Date()) -> String {
        let p = min(1, max(0, progress))
        let percent = Int((p * 100).rounded(.down))
        if p >= 0.995 { return "輸出進度 \(percent)%，正在檢查輸出影片…" }
        let elapsed = now.timeIntervalSince(startedAt)
        guard p >= 0.02, elapsed >= 2 else { return "輸出進度 \(percent)%，正在估算剩餘時間…" }
        let remaining = elapsed * (1 - p) / p
        return "輸出進度 \(percent)%，預估剩餘 \(StudioFormat.duration(remaining))"
    }
}

// MARK: - Layout presets (將目前排版設為預設1／預設2)

/// A saved HUD layout and look: positions and per-item size/rotation, plus (since 1.3)
/// shown fields, 字體顏色／陰影／對比 and the overall HUD size, opacity and offset.
/// Presets saved by 1.2 only have positions and transforms; the rest is then kept as is.
struct HUDLayoutPreset: Codable, Equatable {
    var positions: [String: HUDPoint]
    var transforms: [String: HUDTransform]
    var visibility: [String: Bool]?
    var styles: [String: HUDItemStyle]?
    var opacity: Double?
    var fontScale: Double?
    var verticalOffset: Double?
    var identityScale: Double?
}

enum HUDLayoutPresetStore {
    static func load(key: String, from defaults: UserDefaults = .standard) -> HUDLayoutPreset? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HUDLayoutPreset.self, from: data)
    }

    static func save(_ preset: HUDLayoutPreset, key: String, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(preset) else { return }
        defaults.set(data, forKey: key)
    }

    static func clear(key: String, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

/// The parts of the depth and pool HUD settings that presets save and restore.
protocol HUDPresetSettings {
    var positions: [String: HUDPoint] { get set }
    var transforms: [String: HUDTransform] { get set }
    var visibility: [String: Bool] { get set }
    var styles: [String: HUDItemStyle] { get set }
    var opacity: Double { get set }
    var fontScale: Double { get set }
    var verticalOffset: Double { get set }
    var identityScale: Double { get set }
    static var builtIn: Self { get }
    static var presetKeys: [Int: String] { get }
    func mergingDefaults() -> Self
}

extension HUDPresetSettings {
    static func preset(_ slot: Int, in store: UserDefaults = .standard) -> HUDLayoutPreset? {
        guard let key = presetKeys[slot] else { return nil }
        return HUDLayoutPresetStore.load(key: key, from: store)
    }

    static func savedPresetSlots(in store: UserDefaults = .standard) -> Set<Int> {
        Set(presetKeys.keys.filter { preset($0, in: store) != nil })
    }

    /// 「將目前排版設為預設1／2」: saves the current layout and look, kept across restarts.
    func savePreset(_ slot: Int, in store: UserDefaults = .standard) {
        guard let key = Self.presetKeys[slot] else { return }
        let preset = HUDLayoutPreset(positions: positions, transforms: transforms, visibility: visibility,
                                     styles: styles, opacity: opacity, fontScale: fontScale,
                                     verticalOffset: verticalOffset, identityScale: identityScale)
        HUDLayoutPresetStore.save(preset, key: key, to: store)
    }

    static func clearPreset(_ slot: Int, in store: UserDefaults = .standard) {
        guard let key = presetKeys[slot] else { return }
        HUDLayoutPresetStore.clear(key: key, in: store)
    }

    /// 「預設1／預設2」: applies a saved preset. Returns false if the slot is empty.
    @discardableResult
    mutating func applyPreset(_ slot: Int, using store: UserDefaults = .standard) -> Bool {
        guard let preset = Self.preset(slot, in: store) else { return false }
        let builtIn = Self.builtIn
        positions = builtIn.positions.merging(preset.positions) { _, saved in saved }
        transforms = builtIn.transforms.merging(preset.transforms) { _, saved in saved }
        if let saved = preset.visibility { visibility = builtIn.visibility.merging(saved) { _, value in value } }
        if let saved = preset.styles { styles = saved }
        if let saved = preset.opacity { opacity = saved }
        if let saved = preset.fontScale { fontScale = saved }
        if let saved = preset.verticalOffset { verticalOffset = saved }
        if let saved = preset.identityScale { identityScale = saved }
        self = mergingDefaults()
        return true
    }

    /// 「恢復預設位置」: positions and per-item size/rotation of preset 1, or the built-in layout.
    mutating func restoreDefaultPositions(using store: UserDefaults = .standard) {
        let builtIn = Self.builtIn
        if let preset = Self.preset(1, in: store) {
            positions = builtIn.positions.merging(preset.positions) { _, custom in custom }
            transforms = builtIn.transforms.merging(preset.transforms) { _, custom in custom }
        } else {
            positions = builtIn.positions
            transforms = builtIn.transforms
        }
    }
}
