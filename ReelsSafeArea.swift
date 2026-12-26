import SwiftUI

/// 1.9 (V2 item 03): the Instagram Reels safe area.
///
/// 1.9.2: the safe area is the whole 9:16 picture, as the user defined it: a field only has to
/// stay on the 9:16 screen. No room is kept for Instagram's own title, buttons or caption
/// (1.9.0 and 1.9.1 did). The stage is that picture: the same centre crop as the export.
/// The frame and the orange outlines are editing aids only: never in the export.
enum ReelsSafeArea {
    static let ratio = 9.0 / 16.0
    static let warningColor = Color(red: 1.0, green: 0.58, blue: 0.10)

    static let title = "顯示 Reels 安全區"
    /// Shown when the output shape is not 9:16 (nothing is cropped or resized).
    static let otherRatioHint = "Reels 安全區適用 9:16 直式畫面；請把輸出版型選為 9:16 或使用直式影片。不會自動裁切或改變輸出尺寸。"

    /// True for a 9:16 frame (within 1 %).
    static func applies(toRatio ratio: CGFloat) -> Bool {
        ratio.isFinite && abs(Double(ratio) - Self.ratio) <= Self.ratio * 0.01
    }

    /// The safe area of a 9:16 frame of `size`: all of it.
    static func rect(in size: CGSize) -> CGRect { CGRect(origin: .zero, size: size) }

    /// True when the whole rotated box is on the screen (half a point of slack for rounding).
    static func contains(center: CGPoint, size: CGSize, rotationDegrees: Double, in frame: CGSize) -> Bool {
        let area = rect(in: frame).insetBy(dx: -0.5, dy: -0.5)
        return HUDResize.corners(center: center, size: size, rotationDegrees: rotationDegrees)
            .allSatisfy { area.contains($0) }
    }
}

/// The thin frame of the Reels safe area, just inside the edge of the picture.
struct ReelsSafeAreaGuide: View {
    let size: CGSize

    var body: some View {
        let area = ReelsSafeArea.rect(in: size)
        ZStack(alignment: .topLeading) {
            Path { path in path.addRect(area.insetBy(dx: 1, dy: 1)) }
                .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))

            Text("Reels 安全區")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: size.width)
                .offset(y: 5)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reels 安全區")
        .accessibilityValue(String(format: "x %.0f–%.0f｜y %.0f–%.0f", area.minX, area.maxX, area.minY, area.maxY))
        .accessibilityIdentifier("reels.safeArea")
    }
}
