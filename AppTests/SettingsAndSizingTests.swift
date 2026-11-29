import XCTest
import AVFoundation
@testable import DepthStudio

final class ExportSizingTests: XCTestCase {
    func testOutputFollowsTheSourceQuality() {
        let uhdPortrait = CGSize(width: 2160, height: 3840), uhd = CGSize(width: 3840, height: 2160)
        let hd = CGSize(width: 1920, height: 1080)
        // 4K source → 4K output in every shape.
        XCTAssertEqual(ExportSizing.renderSize(aspect: 9.0 / 16.0, sourceSize: uhdPortrait), CGSize(width: 2160, height: 3840))
        XCTAssertEqual(ExportSizing.renderSize(aspect: 16.0 / 9.0, sourceSize: uhdPortrait), CGSize(width: 3840, height: 2160))
        XCTAssertEqual(ExportSizing.renderSize(aspect: 1, sourceSize: uhd), CGSize(width: 2880, height: 2880))
        // 1080p source → 1080p output.
        XCTAssertEqual(ExportSizing.renderSize(aspect: 9.0 / 16.0, sourceSize: hd), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(ExportSizing.renderSize(aspect: 16.0 / 9.0, sourceSize: hd), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(ExportSizing.renderSize(aspect: 1, sourceSize: hd), CGSize(width: 1440, height: 1440))
        // 720p stays 720p; sources above 4K are limited to 4K.
        XCTAssertEqual(ExportSizing.renderSize(aspect: 16.0 / 9.0, sourceSize: CGSize(width: 1280, height: 720)), CGSize(width: 1280, height: 720))
        XCTAssertEqual(ExportSizing.renderSize(aspect: 16.0 / 9.0, sourceSize: CGSize(width: 5312, height: 2988)), CGSize(width: 3840, height: 2160))
        XCTAssertEqual(ExportSizing.qualityLabel(for: CGSize(width: 2160, height: 3840)), "4K")
        XCTAssertEqual(ExportSizing.qualityLabel(for: CGSize(width: 2880, height: 2880)), "4K")
        XCTAssertEqual(ExportSizing.qualityLabel(for: CGSize(width: 1080, height: 1920)), "1080P")
        XCTAssertEqual(ExportSizing.qualityLabel(for: CGSize(width: 1440, height: 1440)), "1080P")
        XCTAssertEqual(ExportSizing.qualityLabel(for: CGSize(width: 720, height: 1280)), "720P")
    }

    func testEveryShapeIsEvenProportionedAndWithinH264Limits() {
        for sourceSize in [CGSize(width: 2160, height: 3840), CGSize(width: 1920, height: 1080), CGSize(width: 1280, height: 720)] {
            for aspect in OutputAspect.allCases {
                for source in [0.5625, 0.75, 1.0, 1.7778] as [CGFloat] {
                    let ratio = aspect.ratio(source: source)
                    let size = ExportSizing.renderSize(aspect: ratio, sourceSize: sourceSize)
                    XCTAssertEqual(Int(size.width) % 2, 0)
                    XCTAssertEqual(Int(size.height) % 2, 0)
                    XCTAssertEqual(size.width / size.height, ratio, accuracy: ratio * 0.01, "\(aspect)")
                    XCTAssertEqual(size.width * size.height, sourceSize.width * sourceSize.height,
                                   accuracy: sourceSize.width * sourceSize.height * 0.02, "same quality as the source")
                    XCTAssertLessThanOrEqual(size.width * size.height, 9_437_184, "H.264 level 5.2 frame size")
                }
            }
        }
    }

    func testOriginalFollowsTheSourceAndFallsBackToPortrait() {
        XCTAssertEqual(OutputAspect.original.ratio(source: 0.75), 0.75)
        XCTAssertEqual(OutputAspect.original.ratio(source: nil), 9.0 / 16.0)
        XCTAssertEqual(OutputAspect.vertical916.ratio(source: 1.7778), 9.0 / 16.0)
        XCTAssertEqual(OutputAspect.allCases.map(\.title), ["原始", "1:1", "4:5", "9:16", "16:9"])
    }

    func testHUDUnitIsTheShortSide() {
        XCTAssertEqual(HUDMetrics.unit(for: CGSize(width: 2160, height: 3840)), 2160)
        XCTAssertEqual(HUDMetrics.unit(for: CGSize(width: 3840, height: 2160)), 2160)
        XCTAssertEqual(HUDMetrics.point(unit: 360), 1)
    }

    /// 1.6: the source's frame rate is kept (snapped to the standard rates), up to 120 fps
    /// (60 fps for 4K-class outputs); HEVC where H.264 cannot carry the size at that rate.
    func testFrameRateAndCodecFollowTheSource() {
        let hd = CGSize(width: 1080, height: 1920), uhd = CGSize(width: 2160, height: 3840)
        func format(_ rate: Float, _ size: CGSize, min: CMTime = .invalid) -> ExportFrameRate.Format {
            ExportFrameRate.format(nominalFrameRate: rate, minFrameDuration: min, renderSize: size)
        }
        XCTAssertEqual(format(30, uhd).frameDuration, CMTime(value: 1, timescale: 30))
        XCTAssertFalse(format(30, uhd).isHEVC, "4K 30 fps stays H.264 (as before)")
        XCTAssertEqual(format(29.97, hd).frameDuration, CMTime(value: 1001, timescale: 30000))
        XCTAssertEqual(format(25, hd).frameDuration, CMTime(value: 1, timescale: 25))
        XCTAssertEqual(format(50, hd).frameDuration, CMTime(value: 1, timescale: 50))
        XCTAssertEqual(format(59.95, hd).frameDuration, CMTime(value: 1001, timescale: 60000), "59.94 stays 59.94")
        XCTAssertEqual(format(60, hd).frameDuration, CMTime(value: 1, timescale: 60))
        XCTAssertFalse(format(60, hd).isHEVC, "1080p60 stays H.264 (as before)")
        XCTAssertEqual(format(60, uhd).frameDuration, CMTime(value: 1, timescale: 60), "4K60 keeps 60 fps")
        XCTAssertTrue(format(60, uhd).isHEVC, "4K60 needs HEVC")
        XCTAssertTrue(format(50, uhd).isHEVC)
        XCTAssertEqual(format(120, hd).frameDuration, CMTime(value: 1, timescale: 120), "1080p120 keeps 120 fps")
        XCTAssertTrue(format(120, hd).isHEVC)
        XCTAssertEqual(format(240, hd).frameDuration, CMTime(value: 1, timescale: 120), "at most 120 fps")
        XCTAssertEqual(format(120, uhd).frameDuration, CMTime(value: 1, timescale: 60), "4K at most 60 fps")
        XCTAssertEqual(format(0, hd, min: CMTime(value: 1, timescale: 50)).frameDuration, CMTime(value: 1, timescale: 50))
        XCTAssertEqual(format(0, hd).frameDuration, CMTime(value: 1, timescale: 30))
        XCTAssertEqual(ExportFrameRate.label(59.94), "59.94 FPS")
        XCTAssertEqual(ExportFrameRate.label(60), "60 FPS")
    }

    func testSampleTimesHaveNoRoundingDrift() {
        let times = DiveVideoExporter.sampleTimes(from: 0, to: 4, step: 0.1)
        XCTAssertEqual(times.first, 0)
        XCTAssertEqual(times.last, 4)
        XCTAssertTrue(times.contains(2.0), "2.0 s must be a sample, not 1.9999… or 2.0000…4")
        XCTAssertEqual(times.count, 41)
        XCTAssertEqual(zip(times, times.dropFirst()).filter { $1 <= $0 }.count, 0)
        XCTAssertTrue(DiveVideoExporter.sampleTimes(from: 2, to: 2, step: 0.1).isEmpty)
    }

    func testExportProgressShowsTimeRemaining() {
        let now = Date()
        let clock = ExportProgressClock(startedAt: now.addingTimeInterval(-10))
        XCTAssertEqual(clock.label(progress: 0.5, now: now), "輸出進度 50%，預估剩餘 10 秒")
        XCTAssertEqual(clock.label(progress: 0.25, now: now), "輸出進度 25%，預估剩餘 30 秒")
        XCTAssertTrue(clock.label(progress: 0.01, now: now).contains("正在估算"))
        XCTAssertTrue(clock.label(progress: 1, now: now).contains("正在檢查"))
        let long = ExportProgressClock(startedAt: now.addingTimeInterval(-60))
        XCTAssertEqual(long.label(progress: 0.2, now: now), "輸出進度 20%，預估剩餘 4 分 00 秒")
    }
}

final class LayoutDefaultsTests: XCTestCase {
    private var store: UserDefaults!
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "LayoutDefaultsTests-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDepthRestoreUsesBuiltInLayoutUntilADefaultIsSaved() {
        var settings = HUDSettings()
        settings.positions["depthValue"] = HUDPoint(x: 70, y: 70)
        settings.resetLayout(using: store)
        XCTAssertEqual(settings.positions, HUDSettings().positions)
        XCTAssertNil(HUDSettings.customDefaultLayout(in: store))
    }

    func testDepthSavedDefaultIsRestoredAfterRestartUntilCleared() {
        var settings = HUDSettings()
        settings.positions["depthValue"] = HUDPoint(x: 30, y: 40)
        settings.transforms["elapsedValue"] = HUDTransform(scale: 1.5, rotation: 90)
        settings.saveLayoutAsDefault(in: store)

        settings.positions["depthValue"] = HUDPoint(x: 80, y: 80)
        settings.transforms["elapsedValue"] = HUDTransform()
        settings.resetLayout(using: store)
        XCTAssertEqual(settings.positions["depthValue"], HUDPoint(x: 30, y: 40))
        XCTAssertEqual(settings.transforms["elapsedValue"], HUDTransform(scale: 1.5, rotation: 90))

        // A fresh settings value (as after relaunching the app) restores the same default.
        var relaunched = HUDSettings()
        relaunched.resetLayout(using: store)
        XCTAssertEqual(relaunched.positions["depthValue"], HUDPoint(x: 30, y: 40))

        HUDSettings.clearCustomDefaultLayout(in: store)
        relaunched.resetLayout(using: store)
        XCTAssertEqual(relaunched.positions, HUDSettings().positions)
    }

    func testPoolSavedDefaultIsSeparateFromDepth() {
        var pool = PoolHUDSettings()
        pool.positions["distanceValue"] = HUDPoint(x: 55, y: 22)
        pool.saveLayoutAsDefault(in: store)
        XCTAssertNil(HUDSettings.customDefaultLayout(in: store))

        pool.positions["distanceValue"] = HUDPoint(x: 10, y: 10)
        pool.resetLayout(using: store)
        XCTAssertEqual(pool.positions["distanceValue"], HUDPoint(x: 55, y: 22))
        // Items without a saved position fall back to the built-in layout.
        XCTAssertEqual(pool.positions["lapValue"], PoolHUDSettings().positions["lapValue"])
    }
}
