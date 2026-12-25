import SwiftUI

/// 1.9 (V2 item 03): the Instagram Reels safe area, to keep the HUD clear of the Reels title
/// at the top, the like / comment / share buttons on the right and the account name and
/// caption at the bottom.
///
/// The margins are fractions of the final 9:16 output frame (the stage is that frame: the
/// same centre crop as the export, without toolbars or letterbox bars). They are product
/// suggestions in one place: Instagram's own layout and the caption's length change what is
/// covered, so calibrate them on devices. For 1080 × 1920 the frame is x 65…918, y 269…1248.
/// The guide, its mask and the orange outlines are editing aids only: never in the export.
enum ReelsSafeArea {
    static let topMargin = 0.14
    static let bottomMargin = 0.35
    static let leftMargin = 0.06
    /// The right side also keeps room for the interaction buttons.
    static let rightMargin = 0.15

    static let ratio = 9.0 / 16.0
    static let warningColor = Color(red: 1.0, green: 0.58, blue: 0.10)

    static let title = "顯示 Reels 安全區"
    /// Shown when the output shape is not 9:16 (nothing is cropped or resized).
    static let otherRatioHint = "Reels 安全區適用 9:16 直式畫面；請把輸出版型選為 9:16 或使用直式影片。不會自動裁切或改變輸出尺寸。"

    /// True for a 9:16 frame (within 1 %).
    static func applies(toRatio ratio: CGFloat) -> Bool {
        ratio.isFinite && abs(Double(ratio) - Self.ratio) <= Self.ratio * 0.01
    }

    /// The suggested area in a frame of `size`.
    static func rect(in size: CGSize) -> CGRect {
        CGRect(x: size.width * leftMargin, y: size.height * topMargin,
               width: size.width * (1 - leftMargin - rightMargin),
               height: size.height * (1 - topMargin - bottomMargin))
    }

    /// True when the whole rotated box is inside the area (half a point of slack for rounding).
    static func contains(center: CGPoint, size: CGSize, rotationDegrees: Double, in frame: CGSize) -> Bool {
        let area = rect(in: frame).insetBy(dx: -0.5, dy: -0.5)
        return HUDResize.corners(center: center, size: size, rotationDegrees: rotationDegrees)
            .allSatisfy { area.contains($0) }
    }
}

/// The thin frame of the Reels safe area with a translucent mask outside it.
struct ReelsSafeAreaGuide: View {
    let size: CGSize

    var body: some View {
        let area = ReelsSafeArea.rect(in: size)
        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(area)
            }
            .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))

            Path { path in path.addRect(area) }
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
        .accessibilityValue(String(format: "x %.0f–%.0f｜y %.0f–%.0f", area.minX, area.maxX, area.minY, area.maxY))
        .accessibilityIdentifier("reels.safeArea")
    }
}
