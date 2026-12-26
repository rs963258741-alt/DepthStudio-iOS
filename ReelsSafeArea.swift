import SwiftUI

/// 1.9 (V2 item 03): the Instagram Reels safe area, to keep the HUD clear of the Reels title
/// at the top, the like / comment / share buttons on the right and the account name and
/// caption at the bottom.
///
/// 1.9.1: what Instagram covers on an ordinary (not ad) 9:16 Reel, in pixels of a 1080 × 1920
/// frame. The free area is an L: the like / comment / share buttons only start about halfway
/// down, so the upper part is almost the full width. These are the strictest of the measured
/// layouts (Instagram publishes none; Meta's 14 % / 35 % / 6 % rectangle, used in 1.9.0, is its
/// rule for ads). The left and right margins also cover the sides a taller phone crops. The
/// same numbers are in the Android and web apps; calibrate them here on devices.
/// The guide, its mask and the orange outlines are editing aids only: never in the export.
enum ReelsSafeArea {
    static let topMargin = 250.0 / 1920
    static let bottomMargin = 420.0 / 1920
    static let leftMargin = 70.0 / 1080
    static let rightMargin = 55.0 / 1080
    /// The column of buttons at the lower right: its width and where it starts.
    static let railWidth = 200.0 / 1080
    static let railTop = 860.0 / 1920

    static let ratio = 9.0 / 16.0
    static let warningColor = Color(red: 1.0, green: 0.58, blue: 0.10)

    static let title = "顯示 Reels 安全區"
    /// Shown when the output shape is not 9:16 (nothing is cropped or resized).
    static let otherRatioHint = "Reels 安全區適用 9:16 直式畫面；請把輸出版型選為 9:16 或使用直式影片。不會自動裁切或改變輸出尺寸。"

    /// True for a 9:16 frame (within 1 %).
    static func applies(toRatio ratio: CGFloat) -> Bool {
        ratio.isFinite && abs(Double(ratio) - Self.ratio) <= Self.ratio * 0.01
    }

    /// The outer rectangle; the button column (`notch`) is cut out of its lower right corner.
    static func rect(in size: CGSize) -> CGRect {
        CGRect(x: size.width * leftMargin, y: size.height * topMargin,
               width: size.width * (1 - leftMargin - rightMargin),
               height: size.height * (1 - topMargin - bottomMargin))
    }

    /// The inner corner of the L: right of `x` and below `y` are Instagram's buttons.
    static func notch(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width * (1 - railWidth), y: size.height * railTop)
    }

    /// The L's six corners, clockwise from the top left.
    static func outline(in size: CGSize) -> [CGPoint] {
        let area = rect(in: size), inner = notch(in: size)
        return [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY),
                CGPoint(x: area.maxX, y: inner.y), inner,
                CGPoint(x: inner.x, y: area.maxY), CGPoint(x: area.minX, y: area.maxY)]
    }

    /// True when the whole rotated box is inside the L (half a point of slack for rounding).
    static func contains(center: CGPoint, size: CGSize, rotationDegrees: Double, in frame: CGSize) -> Bool {
        let area = rect(in: frame).insetBy(dx: -0.5, dy: -0.5)
        let corners = HUDResize.corners(center: center, size: size, rotationDegrees: rotationDegrees)
        guard corners.allSatisfy({ area.contains($0) }) else { return false }
        // The part of the box right of the notch (its corners, and where its edges cross) must be above it.
        let inner = notch(in: frame)
        let x = inner.x + 0.5, y = inner.y + 0.5
        for (index, p) in corners.enumerated() {
            if p.x > x && p.y > y { return false }
            let q = corners[(index + 1) % corners.count]
            if (p.x > x) != (q.x > x) && p.y + (q.y - p.y) * (x - p.x) / (q.x - p.x) > y { return false }
        }
        return true
    }
}

/// The thin frame of the Reels safe area with a translucent mask outside it.
struct ReelsSafeAreaGuide: View {
    let size: CGSize

    var body: some View {
        let area = ReelsSafeArea.rect(in: size)
        let inner = ReelsSafeArea.notch(in: size)
        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                addOutline(to: &path)
            }
            .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))

            Path { path in addOutline(to: &path) }
                .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))

            Text("Reels 安全區")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 4)
                .offset(x: area.minX + 2, y: area.minY + 3)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reels 安全區")
        .accessibilityValue(String(format: "x %.0f–%.0f｜y %.0f–%.0f｜右下按鈕 x %.0f、y %.0f 起",
                                   area.minX, area.maxX, area.minY, area.maxY, inner.x, inner.y))
        .accessibilityIdentifier("reels.safeArea")
    }

    private func addOutline(to path: inout Path) {
        path.addLines(ReelsSafeArea.outline(in: size))
        path.closeSubpath()
    }
}
