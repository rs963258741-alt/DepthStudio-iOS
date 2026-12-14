import SwiftUI
import UIKit
import QuartzCore

/// 垂直深度指示計: a dark panel titled METERS with a light-to-deep gradient bar, a depth
/// scale (ticks and labels), a cyan badge pointing at the current depth and a white badge
/// at the dive's maximum depth.
///
/// The geometry is shared by the preview (DepthGaugeView) and the export
/// (DepthGaugeLayerBuilder). Every size is a design value (a 170 × 400 box) scaled from the
/// frame's short side, like the other HUD fields, so the stage, the floating preview and
/// the exported video have the same proportions.
struct DepthGaugeGeometry {
    static let designWidth: CGFloat = 170
    static let designHeight: CGFloat = 400
    /// Height of the gauge as a fraction of the frame's short side (before the field's size).
    static let heightFraction: CGFloat = 0.56

    let unit: CGFloat
    let maximumDepth: Double
    /// 1.8 「左右鏡像」: everything swapped left-right around the gauge's own centre (scale
    /// and labels on the left, badges on the right); texts still read normally and depth
    /// still goes down.
    var mirrored = false
    /// 1.8 Early Turn depth (m), drawn as a yellow mark when it is valid for the scale.
    /// (1.8.1: set only while the mark shows, from the turn to the end of the dive.)
    var earlyTurnDepth: Double? = nil
    /// 1.8.1 declared depth (宣告深度): 「宣告 X m」 at its value; the scale covers it too.
    /// The real maximum depth (white badge) stays `maximumDepth`.
    var declaredDepth: Double? = nil

    /// Output points per design unit.
    var factor: CGFloat { unit * Self.heightFraction / Self.designHeight }
    func d(_ value: CGFloat) -> CGFloat { value * factor }

    var size: CGSize { CGSize(width: d(Self.designWidth), height: d(Self.designHeight)) }

    /// x in the (possibly mirrored) gauge for an x of the normal layout.
    func mx(_ x: CGFloat) -> CGFloat { mirrored ? size.width - x : x }
    func mrect(_ rect: CGRect) -> CGRect {
        mirrored ? CGRect(x: size.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
    }

    // Panel and title
    var panel: CGRect { mrect(CGRect(x: d(52), y: d(1), width: d(100), height: d(398))) }
    var panelCorner: CGFloat { d(14) }
    var panelBorderWidth: CGFloat { d(1.5) }
    /// Where the title starts (or, mirrored, ends: the title is then right-aligned).
    var titleX: CGFloat { mx(d(64)) }
    var titleCenterY: CGFloat { d(18) }
    var titleFontSize: CGFloat { d(10) }
    var titleTracking: CGFloat { d(1.3) }

    // Bar and scale
    var bar: CGRect { mrect(CGRect(x: d(64), y: d(34), width: d(18), height: d(348))) }
    var barCorner: CGFloat { bar.width / 2 }
    var barBorderWidth: CGFloat { d(1) }
    var scaleTop: CGFloat { d(44) }
    var scaleBottom: CGFloat { d(372) }
    var tickStart: CGFloat { mx(d(87)) }
    var majorTickEnd: CGFloat { mx(d(99)) }
    var minorTickEnd: CGFloat { mx(d(94)) }
    var majorTickWidth: CGFloat { d(1.6) }
    var minorTickWidth: CGFloat { d(1) }
    /// Where the scale labels start (or, mirrored, end: they are then right-aligned).
    var labelX: CGFloat { mx(d(104)) }
    var labelWidth: CGFloat { d(46) }
    var labelFontSize: CGFloat { d(23) }
    /// The label box's left edge (the box is labelWidth wide).
    var labelBoxX: CGFloat { mirrored ? labelX - labelWidth : labelX }

    // Badges (current depth and maximum depth)
    var badgeHeight: CGFloat { d(30) }
    var badgeBodyWidth: CGFloat { d(50) }
    var badgeTipLength: CGFloat { d(12) }
    var badgeCorner: CGFloat { d(6) }
    var badgeStrokeWidth: CGFloat { d(1.5) }
    var badgeFontSize: CGFloat { d(22) }
    /// x of the badge's point, just over the bar's edge (left edge; mirrored, right edge).
    var badgeTipX: CGFloat { mirrored ? bar.maxX - d(3) : bar.minX + d(3) }
    var badgeWidth: CGFloat { badgeBodyWidth + badgeTipLength }
    var badgeCenterX: CGFloat { mirrored ? badgeTipX + badgeWidth / 2 : badgeTipX - badgeWidth / 2 }

    /// The declared depth, when it is a usable depth.
    var declared: Double? {
        guard let depth = declaredDepth, depth.isFinite, depth > 0 else { return nil }
        return depth
    }

    /// The depth the scale has to hold: the larger of the real maximum and the declared depth.
    var scaleDepth: Double { max(maximumDepth, declared ?? 0) }

    var scale: (limit: Double, step: Double) { Self.scale(for: scaleDepth) }

    /// The scale's end and label step: the smallest listed end that holds the maximum depth
    /// (87 m → 0…100 m labelled every 10 m).
    static func scale(for maximumDepth: Double) -> (limit: Double, step: Double) {
        let depth = maximumDepth.isFinite ? max(0, maximumDepth) : 0
        let table: [(limit: Double, step: Double)] = [
            (10, 1), (20, 2), (30, 5), (40, 5), (50, 5), (60, 10), (80, 10), (100, 10),
            (120, 20), (150, 25), (200, 20), (300, 50)
        ]
        if let entry = table.first(where: { depth <= $0.limit + 1e-9 }) { return entry }
        let limit = (depth / 50).rounded(.up) * 50
        return (limit, max(50, (limit / 100).rounded(.up) * 10))
    }

    func y(forDepth depth: Double) -> CGFloat {
        let fraction = CGFloat(min(1, max(0, (depth.isFinite ? depth : 0) / scale.limit)))
        return scaleTop + fraction * (scaleBottom - scaleTop)
    }

    var majorDepths: [Double] {
        let (limit, step) = scale
        return (0...Int((limit / step).rounded())).map { Double($0) * step }
    }

    var minorDepths: [Double] {
        let (limit, step) = scale
        return majorDepths.map { $0 + step / 2 }.filter { $0 < limit }
    }

    static func depthLabel(_ depth: Double) -> String { "\(Int(depth.rounded()))" }

    /// The badges show whole metres.
    func badgeText(_ depth: Double) -> String { "\(Int((depth.isFinite ? max(0, depth) : 0).rounded()))" }
    var maximumText: String { badgeText(maximumDepth) }

    /// Badge outline in its own box (0…badgeWidth × 0…badgeHeight): a rounded body with a
    /// point towards the bar (on the right; mirrored, on the left).
    var badgeLocalPath: CGPath {
        guard mirrored else { return unmirroredBadgePath }
        var flip = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: badgeWidth, ty: 0)
        return unmirroredBadgePath.copy(using: &flip) ?? unmirroredBadgePath
    }

    private var unmirroredBadgePath: CGPath {
        let h = badgeHeight, body = badgeBodyWidth, r = min(badgeCorner, h / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r, y: 0))
        path.addLine(to: CGPoint(x: body, y: 0))
        path.addLine(to: CGPoint(x: body + badgeTipLength, y: h / 2))
        path.addLine(to: CGPoint(x: body, y: h))
        path.addLine(to: CGPoint(x: r, y: h))
        path.addArc(tangent1End: CGPoint(x: 0, y: h), tangent2End: CGPoint(x: 0, y: h - r), radius: r)
        path.addLine(to: CGPoint(x: 0, y: r))
        path.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: r, y: 0), radius: r)
        path.closeSubpath()
        return path
    }

    /// The badge's box in gauge coordinates, centred on `centerY`.
    func badgeFrame(centerY: CGFloat) -> CGRect {
        CGRect(x: badgeCenterX - badgeWidth / 2, y: centerY - badgeHeight / 2, width: badgeWidth, height: badgeHeight)
    }

    /// Centre of the badge's text in the badge's own box (on its body, not its point).
    var badgeTextCenter: CGPoint {
        let x = badgeBodyWidth / 2 + d(1)
        return CGPoint(x: mirrored ? badgeWidth - x : x, y: badgeHeight / 2)
    }

    // MARK: Early Turn (1.8)

    /// An Early Turn depth the gauge can show: a finite depth above 0 and within the scale.
    /// Anything else is not drawn (and the editor asks for a correction); it is never moved.
    static func isValidEarlyTurn(_ depth: Double, maximumDepth: Double) -> Bool {
        depth.isFinite && depth > 0 && depth <= scale(for: maximumDepth).limit + 1e-9
    }

    /// The depth of the Early Turn mark, if one is set and valid for this scale.
    var earlyTurn: Double? {
        guard let depth = earlyTurnDepth, Self.isValidEarlyTurn(depth, maximumDepth: scaleDepth) else { return nil }
        return depth
    }

    static func earlyTurnText(_ depth: Double) -> String { depthText(depth) }

    /// 「20 m」, 「29.9 m」, 「29.95 m」 (as typed, up to two decimals).
    static func depthText(_ depth: Double) -> String {
        let rounded = (depth * 100).rounded() / 100
        if rounded == rounded.rounded() { return "\(Int(rounded)) m" }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return "\(text) m"
    }

    // MARK: Declared depth (1.8.1)

    /// 「宣告 30 m」.
    static func declaredText(_ depth: Double) -> String { "宣告 \(depthText(depth))" }
    var declaredFontSize: CGFloat { d(13) }
    /// The font of 「宣告 X m」, made smaller when the text would not fit the label column
    /// (the same in the preview and the export).
    func declaredFont(depth: Double) -> UIFont {
        let font = Self.titleFont(size: declaredFontSize)
        let width = (Self.declaredText(depth) as NSString).size(withAttributes: [.font: font]).width
        let room = declaredTextBox(centerY: 0).width - d(1)
        guard width > room, width > 0 else { return font }
        return Self.titleFont(size: max(d(8), declaredFontSize * room / width))
    }
    var declaredLineWidth: CGFloat { d(2.4) }

    /// The scale label that the declared text replaces (the same depth), not drawn.
    var hiddenLabelDepth: Double? {
        guard let declared else { return nil }
        return majorDepths.first { abs($0 - declared) < 1e-6 }
    }

    /// The declared depth's line across the bar and its ticks.
    func declaredLine(depth: Double) -> (CGPoint, CGPoint) {
        let lineY = self.y(forDepth: depth)
        let inner = mirrored ? bar.maxX + d(2) : bar.minX - d(2)
        return (CGPoint(x: inner, y: lineY), CGPoint(x: majorTickEnd, y: lineY))
    }

    /// Centre y of 「宣告 X m」: at its depth, or moved clear of a scale label it would cover
    /// (it then keeps a leader to its tick).
    func declaredTextCenterY(depth: Double) -> CGFloat {
        let target = y(forDepth: depth)
        let clearance = d(20)
        let others = majorDepths.filter { abs($0 - depth) >= 1e-6 }.map { y(forDepth: $0) }
        var center = target
        if let nearest = others.min(by: { abs($0 - target) < abs($1 - target) }), abs(nearest - target) < clearance {
            let direction: CGFloat = target >= nearest ? 1 : -1
            center = nearest + direction * clearance
            if center > size.height - d(10) || center < d(10) { center = nearest - direction * clearance }
        }
        return min(size.height - d(10), max(d(10), center))
    }

    /// The box of 「宣告 X m」 at a centre y: in the label column, reaching to the gauge's edge
    /// (left-aligned; mirrored, right-aligned).
    func declaredTextBox(centerY: CGFloat) -> CGRect {
        let height = d(18)
        if mirrored { return CGRect(x: d(1), y: centerY - height / 2, width: labelX - d(1), height: height) }
        return CGRect(x: labelX, y: centerY - height / 2, width: size.width - labelX - d(1), height: height)
    }

    /// From the tick to the moved text (only when the text was moved).
    func declaredLeader(depth: Double) -> (CGPoint, CGPoint)? {
        let textY = declaredTextCenterY(depth: depth)
        let depthY = self.y(forDepth: depth)
        guard abs(textY - depthY) > 0.5 else { return nil }
        let edge = mirrored ? labelX + d(2) : labelX - d(2)
        return (CGPoint(x: majorTickEnd, y: depthY), CGPoint(x: edge, y: textY))
    }

    /// The yellow line across the bar at the Early Turn depth.
    func earlyTurnLine(depth: Double) -> (CGPoint, CGPoint) {
        let lineY = self.y(forDepth: depth)
        let inner = mirrored ? bar.maxX + d(4) : bar.minX - d(4)
        return (CGPoint(x: inner, y: lineY), CGPoint(x: majorTickEnd, y: lineY))
    }

    /// From the tag's point to the bar at the depth (only drawn when the tag was moved).
    func earlyTurnLeader(depth: Double) -> (CGPoint, CGPoint)? {
        let tagY = earlyTurnTagCenterY(depth: depth)
        let depthY = self.y(forDepth: depth)
        guard abs(tagY - depthY) > 0.5 else { return nil }
        let edge = mirrored ? bar.maxX : bar.minX
        return (CGPoint(x: badgeTipX, y: tagY), CGPoint(x: edge, y: depthY))
    }

    /// Centres of the tag's two text lines (「Early Turn」 and the depth) in gauge coordinates.
    func earlyTurnTextCenters(depth: Double) -> (title: CGPoint, depth: CGPoint) {
        let frame = badgeFrame(centerY: earlyTurnTagCenterY(depth: depth))
        let x = frame.minX + badgeTextCenter.x
        return (CGPoint(x: x, y: frame.midY - d(6.5)), CGPoint(x: x, y: frame.midY + d(6.5)))
    }

    /// Centre y of the Early Turn tag: at its depth, or moved clear of the maximum-depth badge
    /// (above it, or below when there is no room) so that reading stays visible; the tag then
    /// keeps a leader to its depth.
    func earlyTurnTagCenterY(depth: Double) -> CGFloat {
        let target = y(forDepth: depth)
        let maximumY = y(forDepth: maximumDepth)
        let clearance = badgeHeight + d(4)
        var center = target
        if abs(target - maximumY) < clearance {
            let above = maximumY - clearance
            center = above - badgeHeight / 2 >= 0 ? above : maximumY + clearance
        }
        return min(size.height - badgeHeight / 2, max(badgeHeight / 2, center))
    }

    var earlyTurnTitleFontSize: CGFloat { d(11) }
    var earlyTurnDepthFontSize: CGFloat { d(16) }

    // Fonts (the same font objects for the preview and the export)

    static func numberFont(size: CGFloat) -> UIFont {
        UIFont(name: "DINCondensed-Bold", size: size)
            ?? UIFont.systemFont(ofSize: size, weight: .bold, width: .condensed)
    }

    static func titleFont(size: CGFloat) -> UIFont {
        HUDLayerFactory.font(size: size, weight: .heavy, design: .standard)
    }

    /// How far a line box centred on y must move so the digits (cap height) are centred on y.
    static func capCenterShift(_ font: UIFont) -> CGFloat {
        let lineCenter = font.lineHeight / 2
        let capCenter = font.ascender - font.capHeight / 2
        return lineCenter - capCenter
    }
}

/// Colours of the gauge. The field's 「字體顏色」 changes the scale labels and the title;
/// 「對比」 applies to everything.
enum DepthGaugeColors {
    static let panelFill = HUDColor(red: 0.03, green: 0.09, blue: 0.17, alpha: 0.80)
    static let panelBorder = HUDColor(red: 0.50, green: 0.74, blue: 0.96, alpha: 0.60)
    static let title = HUDColor.white.opacity(0.88)
    static let label = HUDColor.white
    static let tick = HUDColor.white.opacity(0.85)
    static let barStops: [(location: CGFloat, color: HUDColor)] = [
        (0, HUDColor(red: 0.95, green: 0.98, blue: 1.0)),
        (0.4, HUDColor(red: 0.55, green: 0.80, blue: 0.94)),
        (1, HUDColor(red: 0.10, green: 0.27, blue: 0.42))
    ]
    static let barBorder = HUDColor.white.opacity(0.30)
    static let currentFill = HUDColor(red: 0.42, green: 0.86, blue: 0.98)
    static let currentStroke = HUDColor(red: 0.04, green: 0.22, blue: 0.38)
    static let maximumFill = HUDColor(red: 0.97, green: 0.98, blue: 1.0)
    static let maximumStroke = HUDColor(red: 0.45, green: 0.58, blue: 0.72)
    static let badgeText = HUDColor(red: 0.02, green: 0.09, blue: 0.18)
    /// Early Turn mark: yellow with dark text and outline.
    static let earlyTurnFill = HUDColor(red: 1.0, green: 0.82, blue: 0.10)
    static let earlyTurnStroke = HUDColor(red: 0.30, green: 0.22, blue: 0.0)
    static let earlyTurnText = HUDColor(red: 0.10, green: 0.07, blue: 0.0)
    /// 「宣告 X m」: teal, so yellow stays for the Early Turn only.
    static let declared = HUDColor(red: 0.36, green: 0.88, blue: 0.86)
}

// MARK: - Preview

/// The gauge as drawn on the stage and in the floating preview. `depth` is the current
/// depth inside the recorded dive (nil hides the cyan badge, like the export).
struct DepthGaugeView: View {
    let geometry: DepthGaugeGeometry
    let depth: Double?
    let style: HUDItemStyle

    var body: some View {
        let g = geometry
        Canvas { context, _ in
            let panel = Path(roundedRect: g.panel, cornerRadius: g.panelCorner)
            context.fill(panel, with: .color(style.accent(DepthGaugeColors.panelFill).swiftUI))
            context.stroke(panel, with: .color(style.accent(DepthGaugeColors.panelBorder).swiftUI), lineWidth: g.panelBorderWidth)

            let titleFont = DepthGaugeGeometry.titleFont(size: g.titleFontSize)
            context.draw(Text("METERS").font(Font(titleFont as CTFont)).tracking(g.titleTracking)
                            .foregroundColor(style.text(DepthGaugeColors.title).swiftUI),
                         at: CGPoint(x: g.titleX, y: g.titleCenterY + DepthGaugeGeometry.capCenterShift(titleFont)),
                         anchor: g.mirrored ? .trailing : .leading)

            let bar = Path(roundedRect: g.bar, cornerRadius: g.barCorner)
            let gradient = Gradient(stops: DepthGaugeColors.barStops.map {
                Gradient.Stop(color: style.accent($0.color).swiftUI, location: $0.location)
            })
            context.fill(bar, with: .linearGradient(gradient, startPoint: CGPoint(x: g.bar.midX, y: g.bar.minY),
                                                    endPoint: CGPoint(x: g.bar.midX, y: g.bar.maxY)))
            context.stroke(bar, with: .color(style.accent(DepthGaugeColors.barBorder).swiftUI), lineWidth: g.barBorderWidth)

            let tickColor = style.accent(DepthGaugeColors.tick).swiftUI
            var major = Path()
            for depth in g.majorDepths {
                let y = g.y(forDepth: depth)
                major.move(to: CGPoint(x: g.tickStart, y: y)); major.addLine(to: CGPoint(x: g.majorTickEnd, y: y))
            }
            context.stroke(major, with: .color(tickColor), lineWidth: g.majorTickWidth)
            var minor = Path()
            for depth in g.minorDepths {
                let y = g.y(forDepth: depth)
                minor.move(to: CGPoint(x: g.tickStart, y: y)); minor.addLine(to: CGPoint(x: g.minorTickEnd, y: y))
            }
            context.stroke(minor, with: .color(tickColor), lineWidth: g.minorTickWidth)

            let labelFont = DepthGaugeGeometry.numberFont(size: g.labelFontSize)
            let labelShift = DepthGaugeGeometry.capCenterShift(labelFont)
            for depth in g.majorDepths where depth != g.hiddenLabelDepth {
                context.draw(Text(DepthGaugeGeometry.depthLabel(depth)).font(Font(labelFont as CTFont))
                                .foregroundColor(style.text(DepthGaugeColors.label).swiftUI),
                             at: CGPoint(x: g.labelX, y: g.y(forDepth: depth) + labelShift), anchor: g.mirrored ? .trailing : .leading)
            }

            if let declared = g.declared { drawDeclared(in: context, depth: declared) }
            if let turn = g.earlyTurn { drawEarlyTurn(in: context, depth: turn) }
            drawBadge(in: context, text: g.maximumText, centerY: g.y(forDepth: g.maximumDepth),
                      fill: DepthGaugeColors.maximumFill, stroke: DepthGaugeColors.maximumStroke)
            if let depth {
                drawBadge(in: context, text: g.badgeText(depth), centerY: g.y(forDepth: depth),
                          fill: DepthGaugeColors.currentFill, stroke: DepthGaugeColors.currentStroke)
            }
        }
        .frame(width: g.size.width, height: g.size.height)
        .hudDropShadow(style, point: HUDMetrics.point(unit: g.unit))
    }

    /// 「宣告 X m」 (1.8.1): a teal line across the bar at the declared depth and the text in
    /// the label column (moved off a scale label it would cover, with a leader).
    private func drawDeclared(in context: GraphicsContext, depth: Double) {
        let g = geometry
        let teal = style.accent(DepthGaugeColors.declared).swiftUI
        let (a, b) = g.declaredLine(depth: depth)
        var line = Path()
        line.move(to: a); line.addLine(to: b)
        if let leader = g.declaredLeader(depth: depth) { line.move(to: leader.0); line.addLine(to: leader.1) }
        context.stroke(line, with: .color(teal), lineWidth: g.declaredLineWidth)
        let font = g.declaredFont(depth: depth)
        let box = g.declaredTextBox(centerY: g.declaredTextCenterY(depth: depth))
        context.draw(Text(DepthGaugeGeometry.declaredText(depth)).font(Font(font as CTFont)).foregroundColor(teal),
                     at: CGPoint(x: g.mirrored ? box.maxX : box.minX, y: box.midY + DepthGaugeGeometry.capCenterShift(font)),
                     anchor: g.mirrored ? .trailing : .leading)
    }

    /// The yellow Early Turn mark: a line across the bar and a tag pointing at it.
    private func drawEarlyTurn(in context: GraphicsContext, depth: Double) {
        let g = geometry
        let yellow = style.accent(DepthGaugeColors.earlyTurnFill).swiftUI
        let (a, b) = g.earlyTurnLine(depth: depth)
        var line = Path()
        line.move(to: a); line.addLine(to: b)
        if let leader = g.earlyTurnLeader(depth: depth) { line.move(to: leader.0); line.addLine(to: leader.1) }
        context.stroke(line, with: .color(yellow), lineWidth: g.d(2))

        let frame = g.badgeFrame(centerY: g.earlyTurnTagCenterY(depth: depth))
        var local = context
        local.translateBy(x: frame.minX, y: frame.minY)
        let path = Path(g.badgeLocalPath)
        local.fill(path, with: .color(yellow))
        local.stroke(path, with: .color(style.accent(DepthGaugeColors.earlyTurnStroke).swiftUI), lineWidth: g.badgeStrokeWidth)

        let centers = g.earlyTurnTextCenters(depth: depth)
        let titleFont = DepthGaugeGeometry.numberFont(size: g.earlyTurnTitleFontSize)
        let depthFont = DepthGaugeGeometry.numberFont(size: g.earlyTurnDepthFontSize)
        let ink = style.accent(DepthGaugeColors.earlyTurnText).swiftUI
        context.draw(Text("Early Turn").font(Font(titleFont as CTFont)).foregroundColor(ink),
                     at: CGPoint(x: centers.title.x, y: centers.title.y + DepthGaugeGeometry.capCenterShift(titleFont)), anchor: .center)
        context.draw(Text(DepthGaugeGeometry.earlyTurnText(depth)).font(Font(depthFont as CTFont)).foregroundColor(ink),
                     at: CGPoint(x: centers.depth.x, y: centers.depth.y + DepthGaugeGeometry.capCenterShift(depthFont)), anchor: .center)
    }

    private func drawBadge(in context: GraphicsContext, text: String, centerY: CGFloat, fill: HUDColor, stroke: HUDColor) {
        let g = geometry
        let frame = g.badgeFrame(centerY: centerY)
        var local = context
        local.translateBy(x: frame.minX, y: frame.minY)
        let path = Path(g.badgeLocalPath)
        local.fill(path, with: .color(style.accent(fill).swiftUI))
        local.stroke(path, with: .color(style.accent(stroke).swiftUI), lineWidth: g.badgeStrokeWidth)
        let font = DepthGaugeGeometry.numberFont(size: g.badgeFontSize)
        let center = g.badgeTextCenter
        local.draw(Text(text).font(Font(font as CTFont)).foregroundColor(style.accent(DepthGaugeColors.badgeText).swiftUI),
                   at: CGPoint(x: center.x, y: center.y + DepthGaugeGeometry.capCenterShift(font)), anchor: .center)
    }
}

// MARK: - Export

/// The gauge's layers for the exported video, drawn with the same geometry as the preview.
/// The cyan badge moves with the depth and shows it, only inside the recorded dive.
struct DepthGaugeLayerBuilder {
    let geometry: DepthGaugeGeometry
    let style: HUDItemStyle

    /// `earlyTurnStart`: video time from which the Early Turn mark shows (to `diveEnd`); nil =
    /// no mark (1.8.1: the mark is a group shown by time, not a static part).
    func makeLayer(liveTimes: [Double], diveStart: Double, diveEnd: Double, videoDuration: Double,
                   earlyTurnStart: Double? = nil, depth: @escaping (Double) -> Double?) -> CALayer {
        let g = geometry
        let bounds = CGRect(origin: .zero, size: g.size)
        let pt = HUDMetrics.point(unit: g.unit)

        let content = CALayer()
        content.contentsScale = 1
        content.frame = bounds

        let panel = shape(CGPath(roundedRect: g.panel, cornerWidth: g.panelCorner, cornerHeight: g.panelCorner, transform: nil),
                          fill: style.accent(DepthGaugeColors.panelFill), stroke: style.accent(DepthGaugeColors.panelBorder),
                          lineWidth: g.panelBorderWidth)
        content.addSublayer(panel)

        content.addSublayer(text("METERS", font: DepthGaugeGeometry.titleFont(size: g.titleFontSize),
                                 x: g.mirrored ? g.panel.minX : g.titleX,
                                 width: g.mirrored ? g.titleX - g.panel.minX : g.panel.maxX - g.titleX,
                                 centerY: g.titleCenterY, color: style.text(DepthGaugeColors.title), tracking: g.titleTracking,
                                 alignment: g.mirrored ? .right : .left))

        let bar = CALayer()
        bar.contentsScale = 1
        bar.frame = g.bar
        bar.contents = barImage()
        bar.contentsGravity = .resize
        content.addSublayer(bar)
        content.addSublayer(shape(CGPath(roundedRect: g.bar, cornerWidth: g.barCorner, cornerHeight: g.barCorner, transform: nil),
                                  fill: nil, stroke: style.accent(DepthGaugeColors.barBorder), lineWidth: g.barBorderWidth))

        let tickColor = style.accent(DepthGaugeColors.tick)
        let major = CGMutablePath()
        for depth in g.majorDepths {
            let y = g.y(forDepth: depth)
            major.move(to: CGPoint(x: g.tickStart, y: y)); major.addLine(to: CGPoint(x: g.majorTickEnd, y: y))
        }
        content.addSublayer(shape(major, fill: nil, stroke: tickColor, lineWidth: g.majorTickWidth))
        let minor = CGMutablePath()
        for depth in g.minorDepths {
            let y = g.y(forDepth: depth)
            minor.move(to: CGPoint(x: g.tickStart, y: y)); minor.addLine(to: CGPoint(x: g.minorTickEnd, y: y))
        }
        content.addSublayer(shape(minor, fill: nil, stroke: tickColor, lineWidth: g.minorTickWidth))

        let labelFont = DepthGaugeGeometry.numberFont(size: g.labelFontSize)
        for depth in g.majorDepths where depth != g.hiddenLabelDepth {
            content.addSublayer(text(DepthGaugeGeometry.depthLabel(depth), font: labelFont, x: g.labelBoxX, width: g.labelWidth,
                                     centerY: g.y(forDepth: depth), color: style.text(DepthGaugeColors.label),
                                     alignment: g.mirrored ? .right : .left))
        }

        // 「宣告 X m」 (static, like the preview).
        if let declared = g.declared {
            let teal = style.accent(DepthGaugeColors.declared)
            let lines = CGMutablePath()
            let (a, b) = g.declaredLine(depth: declared)
            lines.move(to: a); lines.addLine(to: b)
            if let leader = g.declaredLeader(depth: declared) { lines.move(to: leader.0); lines.addLine(to: leader.1) }
            content.addSublayer(shape(lines, fill: nil, stroke: teal, lineWidth: g.declaredLineWidth))
            let box = g.declaredTextBox(centerY: g.declaredTextCenterY(depth: declared))
            content.addSublayer(text(DepthGaugeGeometry.declaredText(declared), font: g.declaredFont(depth: declared),
                                     x: box.minX, width: box.width, centerY: box.midY, color: teal,
                                     alignment: g.mirrored ? .right : .left))
        }

        // Early Turn mark (under the badges, like the preview): its own group, shown from the
        // turn to the end of the dive.
        if let turn = g.earlyTurn, let earlyTurnStart, earlyTurnStart <= diveEnd {
            let group = CALayer()
            group.contentsScale = 1
            group.frame = bounds
            let yellow = style.accent(DepthGaugeColors.earlyTurnFill)
            let lines = CGMutablePath()
            let (a, b) = g.earlyTurnLine(depth: turn)
            lines.move(to: a); lines.addLine(to: b)
            if let leader = g.earlyTurnLeader(depth: turn) { lines.move(to: leader.0); lines.addLine(to: leader.1) }
            group.addSublayer(shape(lines, fill: nil, stroke: yellow, lineWidth: g.d(2)))
            let tag = CALayer()
            tag.contentsScale = 1
            tag.frame = g.badgeFrame(centerY: g.earlyTurnTagCenterY(depth: turn))
            tag.addSublayer(shape(g.badgeLocalPath, fill: yellow, stroke: style.accent(DepthGaugeColors.earlyTurnStroke),
                                  lineWidth: g.badgeStrokeWidth))
            group.addSublayer(tag)
            let centers = g.earlyTurnTextCenters(depth: turn)
            let ink = style.accent(DepthGaugeColors.earlyTurnText)
            for (string, size, center) in [("Early Turn", g.earlyTurnTitleFontSize, centers.title),
                                           (DepthGaugeGeometry.earlyTurnText(turn), g.earlyTurnDepthFontSize, centers.depth)] {
                group.addSublayer(text(string, font: DepthGaugeGeometry.numberFont(size: size), x: center.x - g.badgeWidth / 2,
                                       width: g.badgeWidth, centerY: center.y, color: ink, alignment: .center))
            }
            // Shown/hidden per frame; the renderer's image cache keys on this state.
            HUDLayerFactory.addVisibility(to: group, start: earlyTurnStart, end: diveEnd, duration: videoDuration,
                                          key: "depth-gauge-early-turn")
            content.addSublayer(group)
        }

        let maximum = badge(text: g.maximumText, fill: DepthGaugeColors.maximumFill, stroke: DepthGaugeColors.maximumStroke)
        maximum.layer.position = CGPoint(x: g.badgeCenterX, y: g.y(forDepth: g.maximumDepth))
        content.addSublayer(maximum.layer)

        let styled = HUDLayerFactory.applyDropShadow(style, to: content, bounds: bounds, point: pt)
        styled.frame = bounds

        let item = CALayer()
        item.contentsScale = 1
        item.bounds = bounds
        item.addSublayer(styled)

        // The current-depth badge: moves and shows the depth of each moment of the dive.
        if diveEnd > diveStart {
            let current = badge(text: "0", fill: DepthGaugeColors.currentFill, stroke: DepthGaugeColors.currentStroke)
            if let shadow = style.dropShadow {
                HUDLayerFactory.setShadow(on: current.layer, color: .black, opacity: Float(shadow.opacity),
                                          radius: shadow.radius * pt, offsetY: shadow.offsetY * pt)
            }
            item.addSublayer(current.layer)
            HUDLayerFactory.addPositionAnimation(to: current.layer, times: liveTimes, duration: videoDuration,
                                                 key: "depth-gauge-badge") { time in
                CGPoint(x: g.badgeCenterX, y: g.y(forDepth: depth(time) ?? 0))
            }
            HUDLayerFactory.addSampledText(to: current.text, times: liveTimes, duration: videoDuration,
                                           key: "depth-gauge-badge-text") { time in
                g.badgeText(depth(time) ?? 0)
            }
            HUDLayerFactory.addVisibility(to: current.layer, start: diveStart, end: diveEnd,
                                          duration: videoDuration, key: "depth-gauge-badge-visibility")
        }
        return item
    }

    private func badge(text value: String, fill: HUDColor, stroke: HUDColor) -> (layer: CALayer, text: CATextLayer) {
        let g = geometry
        let layer = CALayer()
        layer.contentsScale = 1
        layer.bounds = CGRect(x: 0, y: 0, width: g.badgeWidth, height: g.badgeHeight)
        layer.addSublayer(shape(g.badgeLocalPath, fill: style.accent(fill), stroke: style.accent(stroke),
                                lineWidth: g.badgeStrokeWidth))
        let center = g.badgeTextCenter
        let label = text(value, font: DepthGaugeGeometry.numberFont(size: g.badgeFontSize),
                         x: center.x - g.badgeBodyWidth / 2, width: g.badgeBodyWidth, centerY: center.y,
                         color: style.accent(DepthGaugeColors.badgeText), alignment: .center)
        layer.addSublayer(label)
        return (layer, label)
    }

    private func shape(_ path: CGPath, fill: HUDColor?, stroke: HUDColor?, lineWidth: CGFloat) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.contentsScale = 1
        layer.path = path
        layer.fillColor = fill?.cgColor ?? UIColor.clear.cgColor
        layer.strokeColor = stroke?.cgColor
        layer.lineWidth = stroke == nil ? 0 : lineWidth
        layer.lineCap = .butt
        layer.lineJoin = .round
        return layer
    }

    /// A one-line text layer whose digits (cap height) are centred on `centerY`, placed like
    /// the preview's Canvas text.
    private func text(_ string: String, font: UIFont, x: CGFloat, width: CGFloat, centerY: CGFloat,
                      color: HUDColor, tracking: CGFloat = 0, alignment: CATextLayerAlignmentMode) -> CATextLayer {
        let layer = CATextLayer()
        let height = font.lineHeight
        let middle = centerY + DepthGaugeGeometry.capCenterShift(font)
        layer.frame = CGRect(x: x, y: middle - height / 2, width: width, height: ceil(height) + 1)
        layer.contentsScale = 1
        layer.alignmentMode = alignment
        layer.isWrapped = false
        layer.truncationMode = .none
        layer.string = NSAttributedString(string: string, attributes: [
            .font: font, .foregroundColor: color.uiColor, .kern: tracking
        ])
        return layer
    }

    private func barImage() -> CGImage? {
        let g = geometry
        let size = CGSize(width: max(1, g.bar.width), height: max(1, g.bar.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let colors = DepthGaugeColors.barStops.map { style.accent($0.color).cgColor } as CFArray
        let locations = DepthGaugeColors.barStops.map(\.location)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: g.barCorner,
                              cornerHeight: g.barCorner, transform: nil))
            cg.clip()
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors,
                                            locations: locations) else { return }
            cg.drawLinearGradient(gradient, start: CGPoint(x: size.width / 2, y: 0),
                                  end: CGPoint(x: size.width / 2, y: size.height), options: [])
        }.cgImage
    }
}

// MARK: - Options (03 / HUD 外觀與自由排版, when the gauge is selected)

/// 「左右鏡像」 of the depth gauge (1.8). 1.8.1: the Early Turn moved to 02 (宣告深度 and
/// Early Turn belong to the dive, not to the HUD's look), so only the mirror stays here.
struct DepthGaugeOptionsEditor: View {
    @Binding var mirrored: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $mirrored) {
                Label("左右鏡像", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(DepthStudioColors.cyan)
            .accessibilityIdentifier("gauge.mirror")
        }
    }
}
