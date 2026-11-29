import SwiftUI
import UIKit
import CoreText
import QuartzCore

// MARK: - Model (字體「陰影」效果)

/// The text effect of one HUD text field, as in the reference editor's 「陰影」 tab: a row
/// of preset tiles (none plus eight effects), each with its own sliders, colour and
/// 「重置效果」. Values use the reference's scales (0–100, angle −180…180°); lengths are
/// relative to the text's font size, so the preview, the floating preview and the export
/// (any resolution) look the same. Stored inside `HUDItemStyle`.
struct HUDTextEffect: Codable, Equatable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, softShadow, glow, hollow, echoOutline, hardShadow, extrude, frontOutline, doubleOutline

        var id: String { rawValue }

        /// Name for VoiceOver and the UI tests (the tiles themselves only show a sample 「A」).
        var title: String {
            switch self {
            case .none: return "無效果"
            case .softShadow: return "柔和陰影"
            case .glow: return "光暈陰影"
            case .hollow: return "鏤空描邊"
            case .echoOutline: return "錯位描邊"
            case .hardShadow: return "硬陰影"
            case .extrude: return "立體陰影"
            case .frontOutline: return "前外框"
            case .doubleOutline: return "雙層外框"
            }
        }

        /// The sliders of this effect, in the reference's order.
        var parameters: [Parameter] {
            switch self {
            case .none: return []
            case .softShadow: return [.distance, .angle, .blur, .opacity]
            case .glow: return [.size]
            case .hollow: return [.strokeWidth]
            case .echoOutline: return [.strokeWidth, .distance, .angle]
            case .hardShadow: return [.distance, .angle]
            case .extrude: return [.distance, .frame, .angle, .opacity]
            case .frontOutline: return [.distance, .angle, .opacity]
            case .doubleOutline: return [.outerWidth, .innerWidth, .opacity]
            }
        }

        /// The colour row of this effect (nil: no colour setting).
        var colorTitle: String? {
            switch self {
            case .echoOutline, .hardShadow: return "顏色"
            case .frontOutline: return "前外框顏色"
            case .doubleOutline: return "外邊顏色"
            default: return nil
            }
        }

        var defaultColor: HUDColor {
            switch self {
            case .echoOutline, .doubleOutline: return .white
            default: return .black
            }
        }

        /// The values the reference shows when a tile is picked (and after 「重置效果」).
        func defaultValue(_ parameter: Parameter) -> Double {
            switch (self, parameter) {
            case (.softShadow, .distance), (.echoOutline, .distance), (.hardShadow, .distance): return 50
            case (.extrude, .distance): return 3
            case (.frontOutline, .distance): return 10
            case (.frontOutline, .angle): return 0
            case (_, .angle): return 45
            case (.softShadow, .blur): return 76
            case (.softShadow, .opacity): return 80
            case (_, .opacity): return 100
            case (.glow, .size): return 50
            case (_, .strokeWidth): return 17
            case (.extrude, .frame): return 0
            case (.doubleOutline, .outerWidth): return 61
            case (.doubleOutline, .innerWidth): return 71
            default: return 0
            }
        }
    }

    enum Parameter: String, Codable, CaseIterable, Identifiable {
        case strokeWidth, distance, frame, angle, blur, size, outerWidth, innerWidth, opacity

        var id: String { rawValue }

        var title: String {
            switch self {
            case .strokeWidth: return "描邊粗細"
            case .distance: return "距離"
            case .frame: return "加框"
            case .angle: return "角度"
            case .blur: return "模糊化"
            case .size: return "陰影大小"
            case .outerWidth: return "外邊粗細"
            case .innerWidth: return "內邊粗細"
            case .opacity: return "透明度"
            }
        }

        var range: ClosedRange<Double> { self == .angle ? -180...180 : 0...100 }
    }

    var kind: Kind = .none
    /// Values the user changed (others are the kind's defaults), keyed by `Parameter.rawValue`.
    var values: [String: Double] = [:]
    /// The effect's colour (nil: the kind's default colour).
    var color: HUDColor?

    static let none = HUDTextEffect()

    init(kind: Kind = .none, values: [String: Double] = [:], color: HUDColor? = nil) {
        self.kind = kind
        self.values = values
        self.color = color
    }

    /// Tolerant like the rest of the settings: unknown or missing values fall back to defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? container.decodeIfPresent(Kind.self, forKey: .kind)) ?? .none
        values = (try? container.decodeIfPresent([String: Double].self, forKey: .values)) ?? [:]
        color = try? container.decodeIfPresent(HUDColor.self, forKey: .color)
        values = values.filter { Parameter(rawValue: $0.key) != nil && $0.value.isFinite }
    }

    var isActive: Bool { kind != .none }

    func value(_ parameter: Parameter) -> Double {
        let value = values[parameter.rawValue] ?? kind.defaultValue(parameter)
        guard value.isFinite else { return kind.defaultValue(parameter) }
        return min(parameter.range.upperBound, max(parameter.range.lowerBound, value))
    }

    mutating func set(_ parameter: Parameter, _ value: Double) {
        let clamped = min(parameter.range.upperBound, max(parameter.range.lowerBound, value))
        values[parameter.rawValue] = clamped.rounded()
    }

    var effectColor: HUDColor { color ?? kind.defaultColor }

    /// 「重置效果」: the same effect with its default values and colour.
    var reset: HUDTextEffect { HUDTextEffect(kind: kind) }

    /// Unit vector of 角度 (0° to the right, 90° down, like the screen).
    var direction: CGVector {
        let radians = value(.angle) * Double.pi / 180
        return CGVector(dx: cos(radians), dy: sin(radians))
    }
}

// MARK: - Drawing shared by the preview and the export

/// Draws a HUD text with its effect from the glyph outlines (Core Text), so the SwiftUI
/// preview (as an image) and the exported video (`HUDEffectTextLayer`) draw exactly the
/// same shapes. All lengths are fractions of `fontSize`.
enum HUDTextEffectDrawer {
    struct Run {
        let path: CGPath
        let color: CGColor
    }

    struct Layout {
        let runs: [Run]
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
    }

    /// Effect lengths in points for `fontSize`.
    struct Lengths {
        let effect: HUDTextEffect
        let fontSize: CGFloat
        private func scaled(_ parameter: HUDTextEffect.Parameter, _ factor: CGFloat) -> CGFloat {
            CGFloat(effect.value(parameter)) * factor * fontSize
        }
        var offset: CGFloat {
            switch effect.kind {
            case .frontOutline: return scaled(.distance, 0.004)
            case .extrude: return scaled(.distance, 0.025)
            default: return scaled(.distance, 0.0015)
            }
        }
        var blur: CGFloat { effect.kind == .glow ? scaled(.size, 0.006) : scaled(.blur, 0.003) }
        var line: CGFloat { effect.kind == .frontOutline ? fontSize * 0.035 : max(0.5, scaled(.strokeWidth, 0.003)) }
        var frame: CGFloat { scaled(.frame, 0.004) }
        var inner: CGFloat { scaled(.innerWidth, 0.003) }
        var outer: CGFloat { scaled(.outerWidth, 0.003) }
        var opacity: CGFloat { CGFloat(effect.value(.opacity) / 100) }

        /// How far the effect reaches beyond the glyphs.
        var extent: CGFloat {
            switch effect.kind {
            case .none: return 0
            case .softShadow: return offset + blur * 1.6
            case .glow: return blur * 1.6
            case .hollow: return line / 2
            case .echoOutline: return offset + line / 2
            case .hardShadow: return offset
            case .extrude: return offset + frame / 2
            case .frontOutline: return offset + line / 2
            case .doubleOutline: return (inner + outer) / 2
            }
        }
    }

    /// Room to leave around the text's line box for the effect.
    static func padding(effect: HUDTextEffect, fontSize: CGFloat) -> CGFloat {
        guard effect.isActive else { return 0 }
        return ceil(Lengths(effect: effect, fontSize: fontSize).extent + max(2, fontSize * 0.04))
    }

    /// The glyph outlines of `string` with the line box centred on `center` (y down).
    /// Runs drawn in a transparent colour (the hidden part of a value / unit line) are left out.
    static func layout(_ string: NSAttributedString, center: CGPoint) -> Layout {
        let line = CTLineCreateWithAttributedString(string as CFAttributedString)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let originX = center.x - width / 2
        let baseline = center.y + (ascent - descent) / 2
        var runs: [Run] = []
        let glyphRuns = CTLineGetGlyphRuns(line) as! [CTRun]
        for run in glyphRuns {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let color: CGColor
            if let uiColor = attributes[NSAttributedString.Key.foregroundColor.rawValue] as? UIColor {
                color = uiColor.cgColor
            } else if let value = attributes[kCTForegroundColorAttributeName as String] {
                color = value as! CGColor
            } else {
                color = UIColor.black.cgColor
            }
            guard color.alpha > 0.004, let fontValue = attributes[kCTFontAttributeName as String] else { continue }
            let font = fontValue as! CTFont
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            let path = CGMutablePath()
            for index in 0..<count {
                var transform = CGAffineTransform(translationX: originX + positions[index].x,
                                                  y: baseline - positions[index].y).scaledBy(x: 1, y: -1)
                if let glyph = CTFontCreatePathForGlyph(font, glyphs[index], &transform) { path.addPath(glyph) }
            }
            runs.append(Run(path: path, color: color))
        }
        return Layout(runs: runs, width: width, ascent: ascent, descent: descent)
    }

    /// Draws `string` with `effect`, its line box centred on `center`, in a y-down context
    /// (a UIKit image context or a layer's context).
    static func draw(_ string: NSAttributedString, effect: HUDTextEffect, fontSize: CGFloat,
                     center: CGPoint, in ctx: CGContext) {
        let layout = Self.layout(string, center: center)
        guard !layout.runs.isEmpty else { return }
        let lengths = Lengths(effect: effect, fontSize: fontSize)
        let direction = effect.direction
        let offset = CGVector(dx: direction.dx * lengths.offset, dy: direction.dy * lengths.offset)
        let effectColor = effect.effectColor.cgColor
        let black = UIColor.black.cgColor

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        func fillAll(_ color: CGColor? = nil, offset: CGVector = .zero) {
            for run in layout.runs {
                ctx.saveGState()
                ctx.translateBy(x: offset.dx, y: offset.dy)
                ctx.addPath(run.path)
                ctx.setFillColor(color ?? run.color)
                ctx.fillPath()
                ctx.restoreGState()
            }
        }
        func strokeAll(_ color: CGColor?, width: CGFloat, offset: CGVector = .zero) {
            guard width > 0.01 else { return }
            for run in layout.runs {
                ctx.saveGState()
                ctx.translateBy(x: offset.dx, y: offset.dy)
                ctx.addPath(run.path)
                ctx.setStrokeColor(color ?? run.color)
                ctx.setLineWidth(width)
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
        /// Draws `body` as one group with `alpha` (overlapping parts do not add up).
        func group(alpha: CGFloat, _ body: () -> Void) {
            ctx.saveGState()
            ctx.setAlpha(min(1, max(0, alpha)))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            body()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        /// The text with a blurred shadow (offset in this context's coordinates).
        func fillWithShadow(offset: CGVector, blur: CGFloat, color: CGColor) {
            ctx.saveGState()
            setShadow(in: ctx, offset: offset, blur: blur, color: color)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            fillAll()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        switch effect.kind {
        case .none:
            fillAll()
        case .softShadow:
            fillWithShadow(offset: offset, blur: lengths.blur, color: black.copy(alpha: lengths.opacity) ?? black)
        case .glow:
            // Two passes, like a dark halo around the letters.
            fillWithShadow(offset: .zero, blur: lengths.blur, color: black.copy(alpha: 0.85) ?? black)
            fillWithShadow(offset: .zero, blur: lengths.blur * 0.5, color: black.copy(alpha: 0.6) ?? black)
        case .hollow:
            strokeAll(nil, width: lengths.line)
        case .echoOutline:
            strokeAll(effectColor, width: lengths.line, offset: offset)
            fillAll()
        case .hardShadow:
            fillAll(effectColor, offset: offset)
            fillAll()
        case .extrude:
            let depth = lengths.offset
            let step = max(0.5, fontSize * 0.004)
            let count = min(400, Int(ceil(depth / step)))
            let side = UIColor(white: 0.13, alpha: 1).cgColor
            group(alpha: lengths.opacity) {
                if lengths.frame > 0.01 {
                    for index in stride(from: count, through: 0, by: -1) {
                        let distance = CGFloat(index) / CGFloat(max(1, count)) * depth
                        strokeAll(black, width: lengths.frame,
                                  offset: CGVector(dx: direction.dx * distance, dy: direction.dy * distance))
                    }
                }
                for index in stride(from: count, through: 1, by: -1) {
                    let distance = CGFloat(index) / CGFloat(max(1, count)) * depth
                    fillAll(side, offset: CGVector(dx: direction.dx * distance, dy: direction.dy * distance))
                }
            }
            fillAll()
        case .frontOutline:
            fillAll()
            group(alpha: lengths.opacity) { strokeAll(effectColor, width: lengths.line, offset: offset) }
        case .doubleOutline:
            group(alpha: lengths.opacity) {
                strokeAll(effectColor, width: lengths.inner + lengths.outer)
                strokeAll(black, width: lengths.inner)
            }
            fillAll()
        }
    }

    /// Shadow offsets and blur are in the device space, not the current transform: convert
    /// the offset (and blur) from this context's coordinates so both contexts agree.
    private static func setShadow(in ctx: CGContext, offset: CGVector, blur: CGFloat, color: CGColor) {
        let m = ctx.ctm
        let dx = offset.dx * m.a + offset.dy * m.c
        let dy = offset.dx * m.b + offset.dy * m.d
        let scale = sqrt(abs(m.a * m.d - m.b * m.c))
        ctx.setShadow(offset: CGSize(width: dx, height: dy), blur: blur * scale, color: color)
    }

    // MARK: Images (preview and tiles)

    /// The text and every attribute that changes the drawing (fonts, colours, tracking).
    private static func cacheKey(_ string: NSAttributedString) -> String {
        var key = string.string
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, range, _ in
            let font = attributes[.font] as? UIFont
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            (attributes[.foregroundColor] as? UIColor)?.getRed(&r, green: &g, blue: &b, alpha: &a)
            let kern = (attributes[.kern] as? NSNumber)?.doubleValue ?? 0
            key += "|\(range.location),\(range.length),\(font?.fontName ?? ""),\(font?.pointSize ?? 0),\(r),\(g),\(b),\(a),\(kern)"
            if let features = font?.fontDescriptor.object(forKey: .featureSettings) { key += ",\(features)" }
        }
        return key
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    /// The text with its effect as an image whose centre is the line box's centre
    /// (padded so nothing is cut). Cached: the live values repeat.
    static func image(_ string: NSAttributedString, effect: HUDTextEffect, fontSize: CGFloat, scale: CGFloat) -> UIImage? {
        let key = "\(cacheKey(string))|\(effect.hashValue)|\(fontSize)|\(scale)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let layout = Self.layout(string, center: .zero)
        let padding = Self.padding(effect: effect, fontSize: fontSize)
        let size = CGSize(width: ceil(layout.width + 2 * padding), height: ceil(layout.ascent + layout.descent + 2 * padding))
        guard size.width >= 1, size.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(string, effect: effect, fontSize: fontSize,
                 center: CGPoint(x: size.width / 2, y: size.height / 2), in: context.cgContext)
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Export layer

/// The export twin of the preview's effect text: a text layer that draws its text (set by
/// `HUDLayerTracks` for every frame) with `HUDTextEffectDrawer`. Without an effect it is a
/// plain CATextLayer. Its bounds include the effect's padding; the text is centred.
final class HUDEffectTextLayer: CATextLayer {
    var effect = HUDTextEffect.none
    var effectFontSize: CGFloat = 0

    override init() { super.init() }

    override init(layer: Any) {
        super.init(layer: layer)
        if let other = layer as? HUDEffectTextLayer {
            effect = other.effect
            effectFontSize = other.effectFontSize
        }
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    /// The layer's text as an attributed string (plain strings take the layer's font and colour).
    var attributedText: NSAttributedString? {
        if let attributed = string as? NSAttributedString { return attributed }
        guard let plain = string as? String else { return nil }
        let uiFont = (font as? UIFont)?.withSize(fontSize) ?? UIFont.systemFont(ofSize: fontSize)
        let color = foregroundColor.map { UIColor(cgColor: $0) } ?? .white
        return NSAttributedString(string: plain, attributes: [.font: uiFont, .foregroundColor: color])
    }

    override func draw(in ctx: CGContext) {
        guard effect.isActive, let text = attributedText else {
            super.draw(in: ctx)
            return
        }
        HUDTextEffectDrawer.draw(text, effect: effect, fontSize: effectFontSize,
                                 center: CGPoint(x: bounds.midX, y: bounds.midY), in: ctx)
    }
}

// MARK: - Preview

/// The preview of a text with an effect: the drawer's image at the screen scale, laid out
/// at the text's own size (the effect may reach outside, like the export).
struct HUDEffectTextImage: View {
    let string: NSAttributedString
    let effect: HUDTextEffect
    let fontSize: CGFloat
    let lineHeight: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let layout = HUDTextEffectDrawer.layout(string, center: .zero)
        if let image = HUDTextEffectDrawer.image(string, effect: effect, fontSize: fontSize, scale: max(1, displayScale)) {
            Image(uiImage: image)
                .frame(width: ceil(layout.width), height: lineHeight)
        }
    }
}

// MARK: - Editor (參考影片的「陰影」分頁)

/// The colour row at the top of the font editor (like the reference): the current colour,
/// 「+」 for any colour, 原色 and a row of swatches.
struct HUDColorSwatchRow: View {
    @Binding var style: HUDItemStyle
    let originalColor: HUDColor

    static let swatches: [HUDColor] = [
        .white,
        HUDColor(red: 0.88, green: 0.89, blue: 0.90),
        HUDColor(red: 0.77, green: 0.80, blue: 0.84),
        HUDColor(red: 0.36, green: 0.40, blue: 0.44),
        HUDColor(red: 0.27, green: 0.30, blue: 0.33),
        HUDColor(red: 0.16, green: 0.18, blue: 0.21),
        .black,
        HUDColor(red: 0.90, green: 0.28, blue: 0.30),
        HUDColor(red: 1.00, green: 0.58, blue: 0.20),
        HUDColor(red: 1.00, green: 0.84, blue: 0.25),
        HUDColor(red: 0.35, green: 0.82, blue: 0.45),
        .cyan,
        HUDColor(red: 0.25, green: 0.52, blue: 1.00),
        HUDColor(red: 0.62, green: 0.42, blue: 1.00),
        HUDColor(red: 1.00, green: 0.45, blue: 0.72)
    ]

    private var current: HUDColor { style.color ?? originalColor }

    private var colorBinding: Binding<Color> {
        Binding(get: { current.swiftUI }, set: { style.color = HUDColor($0) })
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Current colour.
                RoundedRectangle(cornerRadius: 5).fill(current.swiftUI)
                    .frame(width: 26, height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: 2).padding(-3))
                    .padding(3)
                    .accessibilityHidden(true)
                // 「+」: any colour (the system colour picker).
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.35, blue: 0.75),
                                                      Color(red: 0.62, green: 0.42, blue: 1.0),
                                                      Color(red: 1.0, green: 0.66, blue: 0.25)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 26, height: 26)
                    Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    ColorPicker("字體顏色", selection: colorBinding, supportsOpacity: false)
                        .labelsHidden()
                        .scaleEffect(1.4)
                        .opacity(0.02)
                        .accessibilityIdentifier("style.color")
                }
                .frame(width: 26, height: 26)
                Button("原色") { style.color = nil }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).frame(height: 26)
                    .background(Color.white.opacity(style.color == nil ? 0.22 : 0.08), in: RoundedRectangle(cornerRadius: 5))
                    .buttonStyle(.plain)
                    .disabled(style.color == nil)
                    .accessibilityIdentifier("style.originalColor")
                ForEach(Array(Self.swatches.enumerated()), id: \.offset) { index, swatch in
                    Button { style.color = swatch } label: {
                        RoundedRectangle(cornerRadius: 5).fill(swatch.swiftUI)
                            .frame(width: 26, height: 26)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.18), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("style.swatch.\(index)")
                    .accessibilityLabel("顏色 \(index + 1)")
                    .accessibilityAddTraits(style.color == swatch ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
        }
    }
}

/// The 「陰影」 tab of the reference: preset tiles, the selected effect's sliders and colour,
/// and 「重置效果」.
struct HUDTextEffectEditor: View {
    @Binding var effect: HUDTextEffect

    private static let tileFill = Color(white: 0.17)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("陰影").font(.caption.weight(.bold)).foregroundStyle(.white)
                Rectangle().fill(.white).frame(width: 26, height: 2)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(HUDTextEffect.Kind.allCases) { kind in tile(kind).id(kind) }
                    }
                    .padding(.vertical, 2).padding(.horizontal, 1)
                }
                .onAppear { proxy.scrollTo(effect.kind, anchor: .center) }
            }
            ForEach(effect.kind.parameters) { parameter in slider(parameter) }
            if let colorTitle = effect.kind.colorTitle {
                HStack {
                    Text(colorTitle).font(.caption)
                    Spacer()
                    ColorPicker(colorTitle, selection: Binding(get: { effect.effectColor.swiftUI },
                                                               set: { effect.color = HUDColor($0) }),
                                supportsOpacity: false)
                        .labelsHidden()
                        .accessibilityIdentifier("effect.color")
                }
            }
            if effect.isActive {
                HStack {
                    Spacer()
                    Button { effect = effect.reset } label: {
                        Label("重置效果", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("effect.reset")
                    Spacer()
                }
            }
        }
    }

    private func tile(_ kind: HUDTextEffect.Kind) -> some View {
        let selected = effect.kind == kind
        return Button {
            if effect.kind != kind { effect = HUDTextEffect(kind: kind) }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(Self.tileFill)
                if kind == .none {
                    Image(systemName: "nosign").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                } else if let image = Self.sample(kind) {
                    Image(uiImage: image)
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white, lineWidth: selected ? 1.5 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("effect.\(kind.rawValue)")
        .accessibilityLabel(kind.title)
        .accessibilityValue(selected ? "1" : "0")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The tile's sample 「A」 drawn with the effect's defaults (same drawer as the HUD).
    private static func sample(_ kind: HUDTextEffect.Kind) -> UIImage? {
        let font = UIFont.systemFont(ofSize: 27, weight: .black)
        let string = NSAttributedString(string: "A", attributes: [.font: font, .foregroundColor: UIColor.white])
        return HUDTextEffectDrawer.image(string, effect: HUDTextEffect(kind: kind), fontSize: 27,
                                         scale: UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3)
    }

    private func slider(_ parameter: HUDTextEffect.Parameter) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(parameter.title).font(.caption)
            HStack(spacing: 10) {
                Text("\(Int(effect.value(parameter)))")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .leading)
                    .accessibilityIdentifier("effect.\(parameter.rawValue).value")
                Slider(value: Binding(get: { effect.value(parameter) }, set: { effect.set(parameter, $0) }),
                       in: parameter.range)
                    .tint(.white)
                    .accessibilityIdentifier("effect.\(parameter.rawValue)")
            }
        }
    }
}
