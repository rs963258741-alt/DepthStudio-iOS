import SwiftUI

/// 1.9 (V2 item 01): the depth chart's own width and height.
///
/// The chart box is stored per item in `HUDTransform.width` / `.height` as fractions of the
/// frame's width and height, before the HUD's 字體大小 and the item's 大小 (the uniform
/// scale, which keeps the ratio). Settings saved before 1.9 have neither: the chart keeps
/// the size it always had (0.91 × 0.18 of the frame), so its shown size is the old one and
/// the old 大小 is not applied twice.
///
/// Only the box changes: the curve, the playhead and the marker are drawn again inside it;
/// texts keep their size (they follow `HUDMetrics.unit` and the uniform scale) and the
/// marker stays round. Depths, times and speeds are not touched.
enum DepthProfileBox {
    static let defaultWidth = 0.91
    static let defaultHeight = 0.18
    /// One side may shrink to half of its default (the labels keep their room) and grow to
    /// three times it; the uniform 大小 keeps its own 30–300 % range.
    static let minimumFactor = 0.5
    static let maximumFactor = 3.0
    static let widthRange = (defaultWidth * minimumFactor)...(defaultWidth * maximumFactor)
    static let heightRange = (defaultHeight * minimumFactor)...(defaultHeight * maximumFactor)

    /// Width and height fractions of a transform (the defaults when not set), within range.
    static func fractions(of transform: HUDTransform) -> (width: Double, height: Double) {
        (clampedWidth(transform.width ?? defaultWidth), clampedHeight(transform.height ?? defaultHeight))
    }

    static func clampedWidth(_ value: Double) -> Double {
        value.isFinite ? min(widthRange.upperBound, max(widthRange.lowerBound, value)) : defaultWidth
    }

    static func clampedHeight(_ value: Double) -> Double {
        value.isFinite ? min(heightRange.upperBound, max(heightRange.lowerBound, value)) : defaultHeight
    }

    /// The chart's unscaled size in a frame (before 字體大小 × 大小).
    static func size(for transform: HUDTransform, in frame: CGSize) -> CGSize {
        let f = fractions(of: transform)
        return CGSize(width: frame.width * CGFloat(f.width), height: frame.height * CGFloat(f.height))
    }

    /// The default chart size in a frame: the label column and the time row keep this size
    /// when the box is stretched, so they stay next to the plot.
    static func reference(in frame: CGSize) -> CGSize {
        CGSize(width: frame.width * CGFloat(defaultWidth), height: frame.height * CGFloat(defaultHeight))
    }

    /// True when the transform has its own width or height.
    static func isStretched(_ transform: HUDTransform) -> Bool {
        let f = fractions(of: transform)
        return abs(f.width - defaultWidth) > 1e-9 || abs(f.height - defaultHeight) > 1e-9
    }
}

/// Handles of a resizable HUD box (V2 item 01): edge midpoints change one side, corners keep
/// the ratio. Pure geometry, shared by the gestures and the unit tests.
enum HUDResizeHandle: String, CaseIterable, Identifiable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

    var id: String { rawValue }

    /// Direction from the box centre in the box's own axes (−1, 0 or 1).
    var direction: (x: CGFloat, y: CGFloat) {
        switch self {
        case .left: return (-1, 0)
        case .right: return (1, 0)
        case .top: return (0, -1)
        case .bottom: return (0, 1)
        case .topLeft: return (-1, -1)
        case .topRight: return (1, -1)
        case .bottomLeft: return (-1, 1)
        case .bottomRight: return (1, 1)
        }
    }

    var isCorner: Bool { direction.x != 0 && direction.y != 0 }

    var title: String {
        switch self {
        case .left: return "左邊（調整寬度）"
        case .right: return "右邊（調整寬度）"
        case .top: return "上邊（調整高度）"
        case .bottom: return "下邊（調整高度）"
        case .topLeft: return "左上角（等比例）"
        case .topRight: return "右上角（等比例）"
        case .bottomLeft: return "左下角（等比例）"
        case .bottomRight: return "右下角（等比例）"
        }
    }
}

struct HUDResizeResult: Equatable {
    /// The box's new shown size.
    var size: CGSize
    /// How far the box's centre moves on screen (the opposite side stays put).
    var centerShift: CGVector
    /// Corners: the factor applied to the uniform scale (1 for an edge).
    var scaleFactor: CGFloat
}

enum HUDResize {
    /// A screen translation in the box's own axes (the box is rotated by `degrees`, clockwise
    /// like SwiftUI's rotationEffect and the export's layer transform).
    static func local(_ translation: CGSize, degrees: Double) -> CGSize {
        let a = CGFloat(degrees * .pi / 180)
        return CGSize(width: translation.width * cos(a) + translation.height * sin(a),
                      height: -translation.width * sin(a) + translation.height * cos(a))
    }

    /// A vector in the box's own axes on screen.
    static func screen(_ vector: CGSize, degrees: Double) -> CGVector {
        let a = CGFloat(degrees * .pi / 180)
        return CGVector(dx: vector.width * cos(a) - vector.height * sin(a),
                        dy: vector.width * sin(a) + vector.height * cos(a))
    }

    /// Dragging `handle` by a screen `translation` from a box of shown `size`.
    /// Edges: one side follows the finger, the opposite side stays, within
    /// `minimumSize`…`maximumSize` (never past the opposite side, never zero). Corners: the
    /// ratio stays; the factor is kept within `factorRange` (the uniform scale's range).
    static func resize(_ handle: HUDResizeHandle, size: CGSize, rotationDegrees: Double, translation: CGSize,
                       minimumSize: CGSize, maximumSize: CGSize,
                       factorRange: ClosedRange<CGFloat> = 0...CGFloat.greatestFiniteMagnitude) -> HUDResizeResult {
        guard size.width > 0, size.height > 0 else {
            return HUDResizeResult(size: size, centerShift: .zero, scaleFactor: 1)
        }
        let d = handle.direction
        let move = local(translation, degrees: rotationDegrees)
        var newSize = size
        var factor: CGFloat = 1
        if handle.isCorner {
            // The corner's new place, projected on the box's diagonal: the same ratio.
            let target = CGSize(width: size.width + d.x * move.width, height: size.height + d.y * move.height)
            let dot = target.width * size.width + target.height * size.height
            let length = size.width * size.width + size.height * size.height
            factor = min(factorRange.upperBound, max(factorRange.lowerBound, dot / length))
            factor = max(factor, 0.01)
            newSize = CGSize(width: size.width * factor, height: size.height * factor)
        } else if d.x != 0 {
            newSize.width = min(maximumSize.width, max(minimumSize.width, size.width + d.x * move.width))
        } else {
            newSize.height = min(maximumSize.height, max(minimumSize.height, size.height + d.y * move.height))
        }
        let shift = CGSize(width: (newSize.width - size.width) / 2 * d.x, height: (newSize.height - size.height) / 2 * d.y)
        return HUDResizeResult(size: newSize, centerShift: screen(shift, degrees: rotationDegrees), scaleFactor: factor)
    }

    /// The handle's place on screen for a box centred at `center`.
    static func point(of handle: HUDResizeHandle, center: CGPoint, size: CGSize, rotationDegrees: Double) -> CGPoint {
        let d = handle.direction
        let offset = screen(CGSize(width: size.width / 2 * d.x, height: size.height / 2 * d.y), degrees: rotationDegrees)
        return CGPoint(x: center.x + offset.dx, y: center.y + offset.dy)
    }

    /// The four corners of a rotated box (for the Reels safe area check).
    static func corners(center: CGPoint, size: CGSize, rotationDegrees: Double) -> [CGPoint] {
        [HUDResizeHandle.topLeft, .topRight, .bottomRight, .bottomLeft].map {
            point(of: $0, center: center, size: size, rotationDegrees: rotationDegrees)
        }
    }
}

/// The depth chart's new size and place after dragging one of its handles, in settings terms.
struct DepthProfileResize {
    /// Uniform scale range of 「項目大小」.
    static let scaleRange = 0.3...3.0

    let frame: CGSize
    let fontScale: Double
    let start: HUDTransform
    let startPoint: HUDPoint

    /// Shown size at the start (fractions × frame × 字體大小 × 大小).
    var startShownSize: CGSize {
        let base = DepthProfileBox.size(for: start, in: frame)
        let k = CGFloat(fontScale * start.scale)
        return CGSize(width: base.width * k, height: base.height * k)
    }

    func apply(_ handle: HUDResizeHandle, translation: CGSize) -> (transform: HUDTransform, point: HUDPoint) {
        guard frame.width > 0, frame.height > 0, fontScale > 0, start.scale > 0 else { return (start, startPoint) }
        let shown = startShownSize
        let k = CGFloat(fontScale * start.scale)
        let minimum = CGSize(width: frame.width * CGFloat(DepthProfileBox.widthRange.lowerBound) * k,
                             height: frame.height * CGFloat(DepthProfileBox.heightRange.lowerBound) * k)
        let maximum = CGSize(width: frame.width * CGFloat(DepthProfileBox.widthRange.upperBound) * k,
                             height: frame.height * CGFloat(DepthProfileBox.heightRange.upperBound) * k)
        let factors = CGFloat(Self.scaleRange.lowerBound / start.scale)...CGFloat(Self.scaleRange.upperBound / start.scale)
        let result = HUDResize.resize(handle, size: shown, rotationDegrees: start.rotation, translation: translation,
                                      minimumSize: minimum, maximumSize: maximum, factorRange: factors)
        var transform = start
        if handle.isCorner {
            // The stored box stays; the uniform scale grows or shrinks it with its ratio.
            transform.scale = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, start.scale * Double(result.scaleFactor)))
        } else if handle.direction.x != 0 {
            transform.width = DepthProfileBox.clampedWidth(Double(result.size.width / (frame.width * k)))
        } else {
            transform.height = DepthProfileBox.clampedHeight(Double(result.size.height / (frame.height * k)))
        }
        let point = HUDPoint(x: startPoint.x + Double(result.centerShift.dx / frame.width * 100),
                             y: startPoint.y + Double(result.centerShift.dy / frame.height * 100))
        return (transform, point)
    }
}

/// The eight handles around the selected depth chart (03 排版 on). Drawn above every field
/// with their own gestures, so a handle never moves the chart and the chart's inside never
/// resizes it. Handles and frame are editing aids only (never in the export).
struct HUDResizeHandles: View {
    let center: CGPoint
    let size: CGSize
    let rotationDegrees: Double
    let onDrag: (HUDResizeHandle, CGSize, Bool) -> Void

    private let cyan = HUDColor.cyan.swiftUI

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                let corners = HUDResize.corners(center: center, size: size, rotationDegrees: rotationDegrees)
                path.addLines(corners)
                path.closeSubpath()
            }
            .stroke(cyan.opacity(0.9), lineWidth: 1)
            .allowsHitTesting(false)

            ForEach(HUDResizeHandle.allCases) { handle in
                let p = HUDResize.point(of: handle, center: center, size: size, rotationDegrees: rotationDegrees)
                handleView(handle)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { onDrag(handle, $0.translation, false) }
                            .onEnded { onDrag(handle, $0.translation, true) }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("深度曲線 \(handle.title)")
                    .accessibilityIdentifier("hud.profileBlock.handle.\(handle.rawValue)")
                    .position(p)
            }
        }
    }

    @ViewBuilder
    private func handleView(_ handle: HUDResizeHandle) -> some View {
        if handle.isCorner {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.white)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(cyan, lineWidth: 1.5))
                .frame(width: 11, height: 11)
        } else {
            Capsule()
                .fill(Color.white)
                .overlay(Capsule().stroke(cyan, lineWidth: 1.5))
                .frame(width: handle.direction.x != 0 ? 7 : 18, height: handle.direction.x != 0 ? 18 : 7)
                .rotationEffect(.degrees(rotationDegrees))
        }
    }
}
