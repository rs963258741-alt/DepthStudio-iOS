import SwiftUI

/// Transparent, individually editable HUD matching the V8.18 web-preview items.
///
/// Every size follows the stage's short side (`HUDMetrics.unit`, fixed values in
/// `HUDMetrics.point`), the same rule the export uses, so the stage, the floating preview
/// and the exported video all have the same proportions in every output shape. Each item
/// only takes touches inside its own frame, and only while layout editing is on.
struct DiveHUDOverlay: View {
    let reading: DiveReading?
    let samples: [DiveSample]
    let maximumDepth: Double
    let deviceName: String
    @Binding var settings: HUDSettings
    @Binding var selectedItem: String
    let isEditing: Bool
    /// Fields not shown whatever their switch says (1.8: 水溫 in the manual-node mode, which
    /// has no temperature source).
    var hiddenIDs: Set<String> = []
    /// 1.8.1: the dive's declared depth and Early Turn (02); the yellow mark shows from the
    /// turn to the end of the dive (`showsTurn(at:)`, the same rule as the export).
    var turnPlan: EarlyTurnPlan = .none
    /// 1.9 (V2 item 02): 「出水後隱藏所有數據」 is on and this frame is at or after the
    /// surfacing: no field is drawn (their switches are kept). The Reels guide stays.
    var hidesAll = false
    /// 1.9 (V2 item 03): the Reels safe area guide of the editing stage (never in the
    /// floating preview or the export). Fields outside it get an orange outline.
    var showsSafeArea = false

    @State private var dragOrigins: [String: HUDPoint] = [:]
    @State private var liveDrag: HUDLiveDrag?
    @State private var lastSave = Date.distantPast
    /// 1.9: the depth chart while a handle or a pinch resizes it (saved every 0.12 s and at the end).
    @State private var liveResize: HUDLiveResize?
    @State private var resizeStart: DepthProfileResize?
    @State private var pinchStart: HUDTransform?
    /// Unscaled sizes of the fields, measured only while the Reels guide is on.
    @State private var itemSizes: [String: CGSize] = [:]

    private let cyan = HUDColor.cyan.swiftUI

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let unit = HUDMetrics.unit(for: size)
            ZStack(alignment: .topLeading) {
                if showsSafeArea {
                    ReelsSafeAreaGuide(size: size)
                }
                if hidesAll {
                    // An (invisible) element so VoiceOver and the UI tests can tell.
                    Color.white.opacity(0.001)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityElement()
                        .accessibilityLabel("出水後已隱藏所有數據")
                        .accessibilityIdentifier("hud.hiddenAfterSurfacing")
                } else {
                    if isEditing, let selected = position(of: selectedItem) {
                        HUDSnapGuides(size: size, point: selected, verticalOffset: settings.verticalOffset)
                    }

                    ForEach(HUDItemDefinition.drawOrder) { definition in
                        if isShown(definition.id) {
                            itemView(definition, size: size, unit: unit)
                        }
                    }

                    if isEditing, selectedItem == "profileBlock", isShown("profileBlock") {
                        let box = shownProfileBox(size: size)
                        HUDResizeHandles(center: box.center, size: box.size,
                                         rotationDegrees: transform(of: "profileBlock").rotation) { handle, translation, ended in
                            resizeProfile(handle, by: translation, size: size, ended: ended)
                        }
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .accessibilityElement(children: .contain)
    }

    private func isShown(_ id: String) -> Bool {
        (settings.visibility[id] ?? true) && !hiddenIDs.contains(id)
            && (!HUDItemDefinition.liveIDs.contains(id) || reading != nil)
    }

    @ViewBuilder
    private func itemView(_ definition: HUDItemDefinition, size: CGSize, unit: CGFloat) -> some View {
        let id = definition.id
        let point = position(of: id) ?? HUDPoint(x: 50, y: 50)
        let transform = self.transform(of: id)
        let outside = showsSafeArea && isOutsideSafeArea(id, point: point, transform: transform, size: size)
        let k = CGFloat(settings.fontScale * transform.scale)
        hudItem(definition.id, size: size, unit: unit, transform: transform)
            .modifier(HUDSizeReader(active: showsSafeArea) { itemSizes[id] = $0 })
            .overlay {
                if isEditing && selectedItem == id && id != "profileBlock" {
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(cyan.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .padding(-5)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if outside {
                    // 1.9 (V2 item 03): the whole rotated field is not inside the Reels safe area.
                    Rectangle()
                        .stroke(ReelsSafeArea.warningColor, lineWidth: 1.5 / max(0.2, k))
                        .allowsHitTesting(false)
                }
            }
            .modifier(HUDHitArea(padding: isEditing && !HUDDragTuning.largeIDs.contains(id) ? HUDDragTuning.hitPadding : 0))
            .scaleEffect(k)
            .rotationEffect(.degrees(transform.rotation))
            .opacity(settings.opacity)
            .highPriorityGesture(dragGesture(id: id, size: size))
            .simultaneousGesture(pinchGesture(id: id), including: id == "profileBlock" ? .all : .subviews)
            .allowsHitTesting(isEditing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(definition.title)
            .accessibilityValue(accessibilityText(id) + (outside ? "｜超出 Reels 安全區" : ""))
            .accessibilityIdentifier("hud.\(definition.id)")
            .position(
                x: size.width * CGFloat(point.x / 100),
                y: size.height * CGFloat(min(100, max(0, point.y + settings.verticalOffset)) / 100)
            )
    }

    @ViewBuilder
    private func hudItem(_ id: String, size: CGSize, unit: CGFloat, transform: HUDTransform) -> some View {
        let style = settings.style(for: id)
        switch id {
        case "identityGroup":
            HUDIdentityView(name: settings.displayName, type: settings.divingType, countryID: settings.country,
                            identityScale: settings.identityScale, style: style, unit: unit)
        case "profileBlock":
            let box = DepthProfileBox.size(for: transform, in: size)
            DepthProfileChart(samples: samples, reading: reading, maximumDepth: maximumDepth, unit: unit, style: style,
                              reference: DepthProfileBox.reference(in: size))
                .frame(width: box.width, height: box.height)
                .shadow(color: style.accent(.cyan).swiftUI.opacity(style.glowOpacity(HUDChartColors.glow)),
                        radius: HUDChartColors.glowRadius * HUDMetrics.point(unit: unit))
                .hudDropShadow(style, point: HUDMetrics.point(unit: unit))
        case "depthGauge":
            DepthGaugeView(geometry: gaugeGeometry(unit: unit), depth: reading?.depthMeters, style: style)
        default:
            if let spec = DiveVideoExporter.textSpec(for: id, maximumDepth: maximumDepth, deviceName: deviceName) {
                let text = reading.flatMap { spec.live?($0) } ?? previewText(id, spec: spec)
                if let label = spec.label {
                    HUDLabeledValueView(value: text, valueLook: spec.look, label: label, labelLook: .label,
                                        labelFirst: spec.labelFirst, style: style, unit: unit, unitLabel: spec.unit)
                } else {
                    HUDTextView(text: text, look: spec.look, style: style, unit: unit, unitLabel: spec.unit)
                }
            }
        }
    }

    /// The gauge's scale covers the deepest sample, like the export.
    private var gaugeMaximum: Double { max(maximumDepth, samples.map(\.depthMeters).max() ?? 0) }

    /// The gauge of this moment: mirror, declared depth, and the Early Turn while it shows.
    private func gaugeGeometry(unit: CGFloat) -> DepthGaugeGeometry {
        DepthGaugeGeometry(unit: unit, maximumDepth: gaugeMaximum, mirrored: settings.gaugeMirrored,
                           earlyTurnDepth: turnPlan.showsTurn(at: reading) ? turnPlan.turnDepth : nil,
                           declaredDepth: turnPlan.declaredDepth)
    }

    /// What a field shows, for VoiceOver and the UI tests ("12.3 M", "00:41", the gauge's depth).
    private func accessibilityText(_ id: String) -> String {
        if id == "depthGauge" {
            let geometry = gaugeGeometry(unit: 1)
            let base = reading.map { "\(geometry.badgeText($0.depthMeters)) / \(geometry.maximumText)" } ?? geometry.maximumText
            // 1.8: the mirror and the Early Turn mark are part of what the field shows (1.8.1:
            // and the declared depth).
            return base + (geometry.mirrored ? "｜鏡像" : "")
                + (geometry.declared.map { "｜\(DepthGaugeGeometry.declaredText($0))" } ?? "")
                + (geometry.earlyTurn.map { "｜Early Turn \(DepthGaugeGeometry.earlyTurnText($0))" } ?? "")
        }
        if id == "profileBlock" {
            // 1.9: the chart's own width and height (percent of the frame, before 字體大小 × 大小).
            let f = DepthProfileBox.fractions(of: transform(of: id))
            return String(format: "寬 %.1f%%｜高 %.1f%%", f.width * 100, f.height * 100)
        }
        guard let spec = DiveVideoExporter.textSpec(for: id, maximumDepth: maximumDepth, deviceName: deviceName) else { return "" }
        let text = reading.flatMap { spec.live?($0) } ?? previewText(id, spec: spec)
        return spec.unit.map { "\(text) \($0)" } ?? text
    }

    /// Text shown without a reading (outside the dive); live fields are hidden then anyway.
    private func previewText(_ id: String, spec: DiveVideoExporter.DepthTextSpec) -> String {
        id == "speedValue" ? "0.0 m/s" : spec.text
    }

    /// One gesture for select and move: touching an item selects it, moving it drags it.
    /// (A separate tap gesture competed with the drag, so short drags were taken as taps.)
    /// High priority so it wins over the page's scrolling; screen coordinates so scaled or
    /// rotated items follow the finger; the end event applies the final translation too,
    /// because a quick flick can arrive as a single end event.
    private func dragGesture(id: String, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in moveItem(id, by: value.translation, size: size, ended: false) }
            .onEnded { value in moveItem(id, by: value.translation, size: size, ended: true) }
    }

    /// 1.9 (V2 item 01): two fingers on the selected depth chart scale it with its ratio
    /// (the same uniform 大小 as the slider and the corner handles). Other fields ignore it.
    private func pinchGesture(id: String) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in pinch(id, magnification: value.magnification, ended: false) }
            .onEnded { value in pinch(id, magnification: value.magnification, ended: true) }
    }

    /// Where a field is drawn: its live position while it is dragged or resized, else the saved one.
    private func position(of id: String) -> HUDPoint? {
        if let liveResize, liveResize.id == id { return liveResize.point }
        if let liveDrag, liveDrag.id == id { return liveDrag.point }
        return settings.positions[id]
    }

    /// A field's size and rotation: live while the chart is resized, else the saved one.
    private func transform(of id: String) -> HUDTransform {
        if let liveResize, liveResize.id == id { return liveResize.transform }
        return settings.transforms[id] ?? HUDTransform()
    }

    /// The depth chart's centre and shown size on the stage (where the handles go).
    private func shownProfileBox(size: CGSize) -> (center: CGPoint, size: CGSize) {
        let point = position(of: "profileBlock") ?? HUDPoint(x: 50, y: 89)
        let transform = self.transform(of: "profileBlock")
        let base = DepthProfileBox.size(for: transform, in: size)
        let k = CGFloat(settings.fontScale * transform.scale)
        let center = CGPoint(x: size.width * CGFloat(point.x / 100),
                             y: size.height * CGFloat(min(100, max(0, point.y + settings.verticalOffset)) / 100))
        return (center, CGSize(width: base.width * k, height: base.height * k))
    }

    /// True when the field's whole rotated box is not inside the Reels safe area.
    private func isOutsideSafeArea(_ id: String, point: HUDPoint, transform: HUDTransform, size: CGSize) -> Bool {
        let base: CGSize
        if id == "profileBlock" {
            base = DepthProfileBox.size(for: transform, in: size)
        } else if let measured = itemSizes[id] {
            base = measured
        } else {
            return false
        }
        let k = CGFloat(settings.fontScale * transform.scale)
        let center = CGPoint(x: size.width * CGFloat(point.x / 100),
                             y: size.height * CGFloat(min(100, max(0, point.y + settings.verticalOffset)) / 100))
        return !ReelsSafeArea.contains(center: center, size: CGSize(width: base.width * k, height: base.height * k),
                                       rotationDegrees: transform.rotation, in: size)
    }

    private func moveItem(_ id: String, by translation: CGSize, size: CGSize, ended: Bool) {
        guard isEditing, size.width > 0, size.height > 0 else { return }
        if selectedItem != id { selectedItem = id }
        // Two fingers on the chart scale it; the first finger must not move it meanwhile.
        if pinchStart != nil {
            if ended { finishDrag(id) }
            return
        }
        // A touch without movement only selects (no snapping jump).
        guard abs(translation.width) >= 0.5 || abs(translation.height) >= 0.5 else {
            if ended { finishDrag(id) }
            return
        }
        if dragOrigins[id] == nil {
            dragOrigins[id] = settings.positions[id] ?? HUDPoint(x: 50, y: 50)
        }
        guard let origin = dragOrigins[id] else { return }
        // Snaps to the stage centre first, then to other fields' centres, within the same
        // distance on screen in every output shape.
        let others = HUDItemDefinition.all
            .filter { $0.id != id && (settings.visibility[$0.id] ?? true) }
            .compactMap { settings.positions[$0.id] }
        let point = HUDSnapping.snap(x: origin.x + Double(translation.width / size.width * 100),
                                     y: origin.y + Double(translation.height / size.height * 100),
                                     verticalOffset: settings.verticalOffset, others: others, size: size)
        liveDrag = HUDLiveDrag(id: id, point: point)
        let now = Date()
        if ended || now.timeIntervalSince(lastSave) >= HUDDragTuning.saveInterval {
            if settings.positions[id] != point { settings.positions[id] = point }
            lastSave = now
        }
        if ended { finishDrag(id) }
    }

    private func finishDrag(_ id: String) {
        dragOrigins[id] = nil
        liveDrag = nil
    }

    /// 1.9 (V2 item 01): a handle of the depth chart. Edges change only the width or only the
    /// height (the opposite side stays, in the chart's own axes, also when it is rotated);
    /// corners scale it with its ratio.
    private func resizeProfile(_ handle: HUDResizeHandle, by translation: CGSize, size: CGSize, ended: Bool) {
        let id = "profileBlock"
        guard isEditing, size.width > 0, size.height > 0 else { return }
        if resizeStart == nil {
            resizeStart = DepthProfileResize(frame: size, fontScale: settings.fontScale,
                                             start: settings.transforms[id] ?? HUDTransform(),
                                             startPoint: settings.positions[id] ?? HUDPoint(x: 50, y: 89))
        }
        guard let start = resizeStart else { return }
        let result = start.apply(handle, translation: translation)
        storeResize(id, transform: result.transform, point: result.point, ended: ended)
        if ended { resizeStart = nil }
    }

    private func pinch(_ id: String, magnification: CGFloat, ended: Bool) {
        guard isEditing, id == "profileBlock", magnification.isFinite, magnification > 0 else { return }
        if selectedItem != id { selectedItem = id }
        if pinchStart == nil { pinchStart = settings.transforms[id] ?? HUDTransform() }
        guard let start = pinchStart else { return }
        var transform = start
        transform.scale = min(DepthProfileResize.scaleRange.upperBound,
                              max(DepthProfileResize.scaleRange.lowerBound, start.scale * Double(magnification)))
        storeResize(id, transform: transform, point: settings.positions[id] ?? HUDPoint(x: 50, y: 89), ended: ended)
        if ended { pinchStart = nil }
    }

    private func storeResize(_ id: String, transform: HUDTransform, point: HUDPoint, ended: Bool) {
        liveResize = HUDLiveResize(id: id, transform: transform, point: point)
        let now = Date()
        if ended || now.timeIntervalSince(lastSave) >= HUDDragTuning.saveInterval {
            if settings.transforms[id] != transform { settings.transforms[id] = transform }
            if settings.positions[id] != point { settings.positions[id] = point }
            lastSave = now
        }
        if ended { liveResize = nil }
    }
}

/// The depth chart while it is resized (1.9).
struct HUDLiveResize: Equatable {
    var id: String
    var transform: HUDTransform
    var point: HUDPoint
}

/// Reports a view's size, only while `active` (1.9: the Reels check needs the fields' sizes;
/// reading them all the time would redraw the overlay whenever a value's width changes).
struct HUDSizeReader: ViewModifier {
    let active: Bool
    let onChange: (CGSize) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content.onGeometryChange(for: CGSize.self) { $0.size } action: { onChange($0) }
        } else {
            content
        }
    }
}

/// Guide lines through the selected field's centre; the stage's centre lines light up
/// when the field is centred on them.
struct HUDSnapGuides: View {
    let size: CGSize
    let point: HUDPoint
    let verticalOffset: Double

    var body: some View {
        let cyan = HUDColor.cyan.swiftUI
        let shownY = min(100, max(0, point.y + verticalOffset))
        let x = size.width * CGFloat(point.x / 100)
        let y = size.height * CGFloat(shownY / 100)
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
            }
            .stroke(cyan.opacity(0.20), style: StrokeStyle(lineWidth: 0.7, dash: [3, 5]))
            if HUDSnapping.isCentered(point.x) {
                Path { path in
                    path.move(to: CGPoint(x: size.width / 2, y: 0)); path.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                }
                .stroke(cyan.opacity(0.85), lineWidth: 1)
                .accessibilityElement()
                .accessibilityLabel("水平置中參考線")
                .accessibilityIdentifier("snap.centerX")
            }
            if HUDSnapping.isCentered(shownY) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height / 2)); path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                }
                .stroke(cyan.opacity(0.85), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Geometry of the depth profile, shared by the preview chart and the exported video so
/// both draw the same grid, labels, curve and marker.
struct DepthProfileGeometry {
    let samples: [DiveSample]   // sorted by time, at least two
    let maximumDepth: Double
    let size: CGSize            // chart size
    let unit: CGFloat           // HUDMetrics.unit of the whole frame
    /// 1.9 (V2 item 01): the chart's default size (`DepthProfileBox.reference`). The depth
    /// label column and the time row keep their room from it when the box gets its own
    /// width or height; equal to `size` (the default box) it is the 1.x layout exactly.
    var reference: CGSize

    init(samples: [DiveSample], maximumDepth: Double, size: CGSize, unit: CGFloat, reference: CGSize? = nil) {
        self.samples = samples
        self.maximumDepth = maximumDepth
        self.size = size
        self.unit = unit
        self.reference = reference ?? size
    }

    var plot: CGRect {
        CGRect(x: reference.width * 0.135, y: reference.height * 0.06,
               width: max(1, size.width - reference.width * (0.135 + 0.025)),
               height: max(1, size.height - reference.height * (0.06 + 0.24)))
    }
    /// Centre x of the depth labels, and their box width.
    var depthLabelX: CGFloat { reference.width * 0.06 }
    var depthLabelWidth: CGFloat { reference.width * 0.12 }
    /// Centre y of the time labels (0.91 of the default height from the top), and their box width.
    var timeLabelY: CGFloat { size.height - reference.height * 0.09 }
    var timeLabelWidth: CGFloat { reference.width * 0.2 }
    var first: Double { samples.first?.elapsedSeconds ?? 0 }
    var last: Double { max(samples.last?.elapsedSeconds ?? 0, first + 0.001) }
    var depthLimit: Double { max(10, (maximumDepth / 10).rounded(.up) * 10) }
    var depthGrid: [Double] { Array(stride(from: 10.0, through: depthLimit, by: 10.0)) }

    var depthLabelFont: CGFloat { max(7 * point, unit * 0.0218) }
    var timeLabelFont: CGFloat { max(6 * point, unit * 0.0182) }
    var point: CGFloat { HUDMetrics.point(unit: unit) }

    func x(forTime time: Double) -> CGFloat {
        plot.minX + CGFloat(min(1, max(0, (time - first) / (last - first)))) * plot.width
    }

    func y(forDepth depth: Double) -> CGFloat {
        plot.minY + CGFloat(max(0, depth) / depthLimit) * plot.height
    }

    var curve: [CGPoint] { samples.map { CGPoint(x: x(forTime: $0.elapsedSeconds), y: y(forDepth: $0.depthMeters)) } }

    func timeLabel(part: Int) -> String {
        let value = max(0, Int(((last - first) * Double(part) / 3).rounded(.down)))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}

/// Depth profile using the web preview's scale: deeper readings move downwards,
/// the Y axis is labelled in metres and the X axis is split into three equal time spans.
private struct DepthProfileChart: View {
    let samples: [DiveSample]
    let reading: DiveReading?
    let maximumDepth: Double
    let unit: CGFloat
    let style: HUDItemStyle
    /// 1.9: the chart's default size in this frame (`DepthProfileBox.reference`).
    var reference: CGSize? = nil

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                guard samples.count >= 2 else { return }
                let chart = DepthProfileGeometry(samples: samples.sorted { $0.elapsedSeconds < $1.elapsedSeconds },
                                                 maximumDepth: maximumDepth, size: size, unit: unit, reference: reference)
                let plot = chart.plot
                let pt = chart.point
                let curveColor = style.accent(.chartCyan).swiftUI
                let gridColor = style.accent(.gridLine).swiftUI
                let depthLabelColor = style.text(HUDChartColors.depthLabel).swiftUI
                let timeLabelColor = style.text(HUDChartColors.timeLabel).swiftUI
                let gridStyle = StrokeStyle(lineWidth: 0.7 * pt, dash: [2 * pt, 3 * pt])

                for depth in chart.depthGrid {
                    let y = chart.y(forDepth: depth)
                    var line = Path(); line.move(to: CGPoint(x: plot.minX, y: y)); line.addLine(to: CGPoint(x: plot.maxX, y: y))
                    context.stroke(line, with: .color(gridColor), style: gridStyle)
                    context.draw(Text("\(Int(depth))m").font(.system(size: chart.depthLabelFont, weight: .semibold)).foregroundColor(depthLabelColor),
                                 at: CGPoint(x: chart.depthLabelX, y: y))
                }

                for part in 1...3 {
                    let x = plot.minX + CGFloat(part) / 3 * plot.width
                    var line = Path(); line.move(to: CGPoint(x: x, y: plot.minY)); line.addLine(to: CGPoint(x: x, y: plot.maxY))
                    context.stroke(line, with: .color(gridColor), style: gridStyle)
                    context.draw(Text(chart.timeLabel(part: part)).font(.system(size: chart.timeLabelFont, weight: .semibold, design: .monospaced)).foregroundColor(timeLabelColor),
                                 at: CGPoint(x: x, y: chart.timeLabelY))
                }

                var curve = Path()
                for (index, point) in chart.curve.enumerated() {
                    if index == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
                }
                context.stroke(curve, with: .color(curveColor), style: StrokeStyle(lineWidth: 2 * pt, lineCap: .round, lineJoin: .round))

                if let reading, reading.elapsedSeconds >= chart.first, reading.elapsedSeconds <= chart.last {
                    let x = chart.x(forTime: reading.elapsedSeconds)
                    let y = chart.y(forDepth: reading.depthMeters)
                    var guide = Path(); guide.move(to: CGPoint(x: x, y: plot.minY)); guide.addLine(to: CGPoint(x: x, y: plot.maxY))
                    context.stroke(guide, with: .color(curveColor.opacity(0.75)), style: StrokeStyle(lineWidth: 1 * pt, dash: [3 * pt, 3 * pt]))
                    let r = 4 * pt
                    let dot = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
                    context.fill(Path(ellipseIn: dot), with: .color(.white))
                    context.stroke(Path(ellipseIn: dot), with: .color(curveColor), lineWidth: 1.5 * pt)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}
