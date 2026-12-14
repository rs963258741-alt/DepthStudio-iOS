import XCTest
import SwiftUI
@testable import DepthStudio

/// 1.8 (2026-12-14 brief): live speed, water temperature, manual depth nodes with the three
/// average speeds, the floating preview, and the depth gauge's mirror and Early Turn mark.
/// Lines starting with "[check]" are the data records of the delivery report.
final class Version18Tests: XCTestCase {

    // MARK: 01 Live speed

    /// Two samples with their own signed speed, read at 0, 25, 50, 75 and 100 % of the interval.
    private func speedTexts(from v0: Double, to v1: Double) throws -> [String] {
        let samples = [
            DiveSample(id: 0, elapsedSeconds: 10, depthMeters: 5, temperatureCelsius: nil, verticalSpeedMetersPerSecond: v0),
            DiveSample(id: 1, elapsedSeconds: 14, depthMeters: 8, temperatureCelsius: nil, verticalSpeedMetersPerSecond: v1)
        ]
        let interpolator = try DiveDataInterpolator(samples: samples)
        return try [0.0, 0.25, 0.5, 0.75, 1.0].map { part in
            let reading = try XCTUnwrap(interpolator.reading(at: 10 + 4 * part))
            return HUDSpeedFormat.text(reading.verticalSpeedMetersPerSecond)
        }
    }

    func testSpeedChangesStepByStepAndIsNeverNegative() throws {
        let descent = try speedTexts(from: 0.6, to: 1.0)
        print("[check] speed 0.6→1.0 at 0/25/50/75/100 %: \(descent)")
        XCTAssertEqual(descent, ["0.6 m/s", "0.7 m/s", "0.8 m/s", "0.9 m/s", "1.0 m/s"])
        let ascent = try speedTexts(from: -1.0, to: -0.6)
        print("[check] speed −1.0→−0.6 at 0/25/50/75/100 %: \(ascent)")
        XCTAssertEqual(ascent, ["1.0 m/s", "0.9 m/s", "0.8 m/s", "0.7 m/s", "0.6 m/s"], "ascending shows no minus sign")
        let flat = try speedTexts(from: 1.12, to: 1.15)
        print("[check] speed 1.12→1.15: \(flat)")
        XCTAssertEqual(Set(flat), ["1.1 m/s"], "cut to one decimal, not rounded")
        XCTAssertEqual(HUDSpeedFormat.text(1.20), "1.2 m/s")
        XCTAssertEqual(HUDSpeedFormat.text(0.7), "0.7 m/s", "0.7 is not cut to 0.6 by binary rounding")
        XCTAssertEqual(HUDSpeedFormat.text(-0.0), "0.0 m/s")
        XCTAssertEqual(HUDSpeedFormat.text(-0.04), "0.0 m/s", "no negative zero")
        XCTAssertEqual(HUDSpeedFormat.text(nil), "0.0 m/s")
        XCTAssertEqual(HUDSpeedFormat.text(.nan), "0.0 m/s")
    }

    /// Speeds derived from depths: smooth between samples, through 0 at the turn, unequal
    /// spacing and repeated times handled, nothing invented over a long gap.
    func testDerivedSpeedFromDepths() throws {
        // Down at 1 m/s to 10 m, back up at 1 m/s (unequal spacing away from the turn).
        let times: [Double] = [0, 1, 2.5, 4, 6, 7.5, 9, 10, 11, 13, 15, 16.5, 18, 20]
        let samples = times.enumerated().map { index, t in
            DiveSample(id: index, elapsedSeconds: t, depthMeters: 10 - abs(10 - t), temperatureCelsius: nil)
        }
        let interpolator = try DiveDataInterpolator(samples: samples)
        for t in stride(from: 0.5, through: 9, by: 0.5) {
            XCTAssertEqual(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond ?? 0, 1, accuracy: 1e-9, "descent at \(t) s")
        }
        for t in stride(from: 11, through: 19.5, by: 0.5) {
            XCTAssertEqual(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond ?? 0, -1, accuracy: 1e-9, "ascent at \(t) s")
            XCTAssertEqual(HUDSpeedFormat.text(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond), "1.0 m/s")
        }
        // At the turn the signed speed passes through 0 (it is not hidden by the absolute value).
        let atTurn = try XCTUnwrap(interpolator.reading(at: 10)?.verticalSpeedMetersPerSecond)
        XCTAssertEqual(atTurn, 0, accuracy: 1e-9)
        var previous = Double.infinity
        for t in stride(from: 9, through: 10, by: 0.25) {
            let v = try XCTUnwrap(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond)
            XCTAssertLessThanOrEqual(v, previous + 1e-9, "the speed falls smoothly towards the turn")
            previous = v
        }
        // A smooth (parabola) turn sampled unevenly: the derived speed is exact everywhere.
        let parabolaTimes: [Double] = [0, 0.7, 2, 2.6, 4, 5.5, 6, 7.2, 8, 9.9, 10.3, 12]
        let parabola = parabolaTimes.enumerated().map { index, t in
            DiveSample(id: index, elapsedSeconds: t, depthMeters: 25 - 0.25 * (t - 6) * (t - 6), temperatureCelsius: nil)
        }
        let smooth = try DiveDataInterpolator(samples: parabola)
        for (index, t) in parabolaTimes.enumerated() where index > 0 && index < parabolaTimes.count - 1 {
            XCTAssertEqual(smooth.sampleSpeeds[index], -0.5 * (t - 6), accuracy: 1e-9, "parabola at \(t) s")
        }
        XCTAssertEqual(smooth.reading(at: 6)?.verticalSpeedMetersPerSecond ?? 1, 0, accuracy: 1e-9, "0 at the deepest point")

        // The same time gives the same reading (pause, scrub back, jump).
        XCTAssertEqual(interpolator.reading(at: 9.3), interpolator.reading(at: 9.3))

        // Repeated time stamps: the last one is kept, nothing divides by zero.
        let repeated = [
            DiveSample(id: 0, elapsedSeconds: 0, depthMeters: 0, temperatureCelsius: nil),
            DiveSample(id: 1, elapsedSeconds: 1, depthMeters: 1, temperatureCelsius: nil),
            DiveSample(id: 2, elapsedSeconds: 1, depthMeters: 1.2, temperatureCelsius: nil),
            DiveSample(id: 3, elapsedSeconds: 2, depthMeters: 2, temperatureCelsius: nil)
        ]
        let merged = try DiveDataInterpolator(samples: repeated)
        XCTAssertEqual(merged.samples.count, 3)
        XCTAssertEqual(merged.reading(at: 1)?.depthMeters ?? 0, 1.2, accuracy: 1e-9)
        XCTAssertTrue(merged.sampleSpeeds.allSatisfy(\.isFinite))

        // A 30 s gap in the log: the plain depth change over the gap, no interpolated speed.
        let gap = [
            DiveSample(id: 0, elapsedSeconds: 0, depthMeters: 0, temperatureCelsius: nil),
            DiveSample(id: 1, elapsedSeconds: 1, depthMeters: 1, temperatureCelsius: nil),
            DiveSample(id: 2, elapsedSeconds: 31, depthMeters: 7, temperatureCelsius: nil),
            DiveSample(id: 3, elapsedSeconds: 32, depthMeters: 8, temperatureCelsius: nil)
        ]
        let gapped = try DiveDataInterpolator(samples: gap)
        XCTAssertEqual(gapped.reading(at: 15)?.verticalSpeedMetersPerSecond ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(gapped.sampleSpeeds[1], 1, accuracy: 1e-9, "the sample before the gap uses its other side")
    }

    /// The preview and the export read the speed text from the same spec.
    func testPreviewAndExportUseTheSameSpeedText() throws {
        let spec = try XCTUnwrap(DiveVideoExporter.textSpec(for: "speedValue", maximumDepth: 10, deviceName: ""))
        let reading = DiveReading(elapsedSeconds: 3, depthMeters: 5, temperatureCelsius: nil, verticalSpeedMetersPerSecond: -0.84)
        XCTAssertEqual(spec.live?(reading), "0.8 m/s")
    }

    // MARK: 02 Water temperature

    func testTemperatureUnitsAreConvertedOnce() {
        XCTAssertEqual(WaterTemperature.celsius(298.15, units: "K") ?? 0, 25, accuracy: 1e-9)
        XCTAssertEqual(WaterTemperature.celsius(77, units: "°F") ?? 0, 25, accuracy: 1e-9)
        XCTAssertEqual(WaterTemperature.celsius(77, units: "F") ?? 0, 25, accuracy: 1e-9)
        XCTAssertEqual(WaterTemperature.celsius(25, units: "°C") ?? 0, 25, accuracy: 1e-9)
        XCTAssertEqual(WaterTemperature.celsius(25, units: nil) ?? 0, 25, accuracy: 1e-9)
        XCTAssertNil(WaterTemperature.celsius(298.15, units: "C"), "a kelvin value read as °C is rejected, not shown")
        XCTAssertNil(WaterTemperature.celsius(.nan, units: "C"))
    }

    func testUDDFTemperatureIsReadInKelvin() throws {
        let uddf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <uddf version="3.2.1"><profiledata><repetitiongroup><dive><samples>
        <waypoint><divetime>0</divetime><depth>0</depth><temperature>298.15</temperature></waypoint>
        <waypoint><divetime>10</divetime><depth>10</depth><temperature>297.15</temperature></waypoint>
        <waypoint><divetime>20</divetime><depth>0</depth></waypoint>
        </samples></dive></repetitiongroup></profiledata></uddf>
        """
        let record = try AtmosUDDFParser().parse(data: Data(uddf.utf8))
        let temps = record.samples.map(\.temperatureCelsius)
        XCTAssertEqual(temps[0] ?? 0, 25, accuracy: 1e-9)
        XCTAssertEqual(temps[1] ?? 0, 24, accuracy: 1e-9)
        XCTAssertNil(temps[2], "a waypoint without a temperature stays without one")
    }

    /// The user's Garmin session: at entry, during the descent, at the deepest point, during
    /// the ascent and at the exit of the two deep dives, the HUD's temperature equals the
    /// file's own value at the same moment (no offset, no other dive's value).
    func testGarminTemperatureMatchesTheFileAtFivePoints() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/garmin-apnea-session.fit")
        let record = try GarminFITParser().parse(fileURL: url)
        let all = record.samples.compactMap(\.temperatureCelsius)
        print("[check] garmin temperature in the whole file: \(all.min() ?? 0)…\(all.max() ?? 0) °C (whole degrees)")
        let spec = try XCTUnwrap(DiveVideoExporter.textSpec(for: "tempValue", maximumDepth: 40, deviceName: ""))
        for dive in DiveSessionSplitter.dives(in: record) where dive.maximumDepth > 20 {
            let samples = dive.record.samples
            let interpolator = try DiveDataInterpolator(samples: samples)
            let deepest = samples.indices.max { samples[$0].depthMeters < samples[$1].depthMeters }!
            let points = [("入水", 0), ("下潛中", deepest / 2), ("最深處", deepest),
                          ("上升中", deepest + (samples.count - 1 - deepest) / 2), ("出水", samples.count - 1)]
            for (name, index) in points {
                let sample = samples[index]
                let reading = try XCTUnwrap(interpolator.reading(at: sample.elapsedSeconds))
                let shown = spec.live?(reading) ?? ""
                print(String(format: "[check] temp dive %d %@ t=%.0f s depth %.1f m: file %@ °C, HUD %@ (Δ %.2f)",
                             dive.number, name, sample.elapsedSeconds, sample.depthMeters,
                             sample.temperatureCelsius.map { String(format: "%.1f", $0) } ?? "--", shown,
                             (reading.temperatureCelsius ?? 0) - (sample.temperatureCelsius ?? 0)))
                XCTAssertEqual(reading.temperatureCelsius ?? -99, sample.temperatureCelsius ?? -98, accuracy: 1e-9)
            }
        }
    }

    // MARK: 03 Manual depth nodes

    private func nodes(_ depth: Double?, _ t0: Double?, _ t1: Double?, _ t2: Double?) -> DepthManualNodes {
        DepthManualNodes(maximumDepth: depth, startTime: t0, bottomTime: t1, surfaceTime: t2)
    }

    /// The brief's 30 m example: 00:10, 00:30, 00:55 → 1.5, 1.2 and 1.3 m/s; moving the
    /// deepest point to 00:35 gives 1.2, 1.5 and still 1.3 m/s, and 00:35 shows 30 m.
    func testManualNodesThirtyMetreExample() throws {
        let example = nodes(30, 10, 30, 55)
        XCTAssertEqual(example.problems(videoDuration: 60), [])
        let profile = try XCTUnwrap(example.profile(videoDuration: 60))
        let speeds = profile.averageSpeeds
        print("[check] manual 30 m 00:10/00:30/00:55: \(DiveAverageSpeeds.text(speeds.descent)), \(DiveAverageSpeeds.text(speeds.ascent)), \(DiveAverageSpeeds.text(speeds.overall))")
        XCTAssertEqual(DiveAverageSpeeds.text(speeds.descent), "1.5 m/s")
        XCTAssertEqual(DiveAverageSpeeds.text(speeds.ascent), "1.2 m/s")
        XCTAssertEqual(DiveAverageSpeeds.text(speeds.overall), "1.3 m/s")
        XCTAssertEqual(speeds.overall ?? 0, 60.0 / 45, accuracy: 1e-12, "full precision until shown")

        // The HUD reads the profile like a watch log, through video − t0.
        let record = profile.record
        let interpolator = try DiveDataInterpolator(samples: record.samples)
        func reading(_ video: Double) -> DiveReading? { interpolator.reading(at: profile.sync.watchTime(forVideoTime: video)) }
        XCTAssertEqual(reading(10)?.depthMeters ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(reading(30)?.depthMeters ?? -1, 30, accuracy: 1e-9)
        XCTAssertEqual(reading(55)?.depthMeters ?? -1, 0, accuracy: 1e-9)
        XCTAssertNil(reading(9.9), "no reading before the descent")
        XCTAssertNil(reading(55.1), "no reading after the surface")
        XCTAssertEqual(HUDSpeedFormat.text(reading(30)?.verticalSpeedMetersPerSecond), "0.0 m/s", "0.0 at the turn")
        XCTAssertEqual(reading(20)?.elapsedSeconds ?? -1, 10, accuracy: 1e-9, "dive time counts from the start of the descent")
        XCTAssertEqual(record.maximumDepthMeters, 30)
        XCTAssertTrue(record.samples.allSatisfy { $0.temperatureCelsius == nil }, "no temperature source")

        // The speed changes (within ±10 % of each part's average) and is the same every time.
        var lastText = ""
        var changes = 0
        for step in 1..<200 {
            let t = 10 + Double(step) * 0.1
            let v = try XCTUnwrap(profile.speed(atVideoTime: t))
            if t < 30 { XCTAssertTrue((1.35 - 1e-9...1.65 + 1e-9).contains(v), "descent \(t): \(v)") }
            if t > 30 { XCTAssertTrue((-1.32 - 1e-9 ... -1.08 + 1e-9).contains(v), "ascent \(t): \(v)") }
            let text = HUDSpeedFormat.text(reading(t)?.verticalSpeedMetersPerSecond)
            if text != lastText { changes += 1; lastText = text }
            XCTAssertEqual(profile.speed(atVideoTime: t), profile.speed(atVideoTime: t))
        }
        XCTAssertGreaterThan(changes, 4, "the shown speed varies")
        // Each part covers exactly D (the depth curve reaches the given depth and comes back).
        XCTAssertEqual(profile.depth(atVideoTime: 30) ?? 0, 30, accuracy: 1e-12)
        XCTAssertEqual(ManualDiveProfile.progress(1), 1, accuracy: 1e-12)

        // Only the deepest point moves to 00:35.
        let moved = try XCTUnwrap(nodes(30, 10, 35, 55).profile(videoDuration: 60))
        XCTAssertEqual(DiveAverageSpeeds.text(moved.averageSpeeds.descent), "1.2 m/s")
        XCTAssertEqual(DiveAverageSpeeds.text(moved.averageSpeeds.ascent), "1.5 m/s")
        XCTAssertEqual(DiveAverageSpeeds.text(moved.averageSpeeds.overall), "1.3 m/s")
        let movedReading = try DiveDataInterpolator(samples: moved.record.samples)
            .reading(at: moved.sync.watchTime(forVideoTime: 35))
        XCTAssertEqual(movedReading?.depthMeters ?? 0, 30, accuracy: 1e-9, "00:35 shows 30 m")
    }

    func testManualNodesRefuseInvalidValues() {
        func fields(_ n: DepthManualNodes, _ duration: Double? = 60) -> Set<DepthManualNodes.Field> {
            Set(n.problems(videoDuration: duration).map(\.field))
        }
        XCTAssertEqual(fields(nodes(nil, 10, 30, 55)), [.maximumDepth])
        XCTAssertEqual(fields(nodes(0, 10, 30, 55)), [.maximumDepth])
        XCTAssertEqual(fields(nodes(-5, 10, 30, 55)), [.maximumDepth])
        XCTAssertEqual(fields(nodes(.nan, 10, 30, 55)), [.maximumDepth])
        XCTAssertEqual(fields(nodes(.infinity, 10, 30, 55)), [.maximumDepth])
        XCTAssertEqual(fields(nodes(30, nil, 30, 55)), [.start])
        XCTAssertEqual(fields(nodes(30, 30, 30, 55)), [.bottom], "the same time twice")
        XCTAssertEqual(fields(nodes(30, 35, 30, 55)), [.bottom], "reversed")
        XCTAssertEqual(fields(nodes(30, 10, 30, 30)), [.surface])
        XCTAssertEqual(fields(nodes(30, 10, 30, 61)), [.surface], "past the end of the video")
        XCTAssertEqual(fields(nodes(30, -1, 30, 55)), [.start])
        XCTAssertEqual(fields(nodes(30, 0, 30, 60)), [], "0 and the video's end are allowed")
        XCTAssertNil(nodes(30, 10, 30, 61).profile(videoDuration: 60), "nothing is applied while a value is wrong")
        XCTAssertNotNil(nodes(30, 10, 30, 61).profile(videoDuration: nil), "without a video only the order is checked")
        XCTAssertEqual(DepthDataSource.manualReminder,
                       "手動節點模式無須匯入手錶數據。HUD 的深度與速率僅依你輸入的最大深度和三個時間節點推算，可能與實際潛水情況有誤差。")
    }

    /// Watch logs: the same three averages from the log's own times; 「—」 without them.
    func testAverageSpeedsFromAWatchLog() throws {
        // Surface at 0 s, 20 m first reached at 16 s, stays to 20 s, surface at 40 s.
        let times: [Double] = [0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40]
        let depths: [Double] = [0, 5, 10, 15, 20, 20, 15, 10, 5, 2, 0]
        let samples = zip(times, depths).enumerated().map { DiveSample(id: $0, elapsedSeconds: $1.0, depthMeters: $1.1, temperatureCelsius: nil) }
        let speeds = DiveAverageSpeeds(landmarks: DiveLogLandmarks(samples: samples))
        XCTAssertEqual(speeds.descent ?? 0, 20.0 / 16, accuracy: 1e-12)
        XCTAssertEqual(speeds.ascent ?? 0, 20.0 / 24, accuracy: 1e-12, "the stay at the bottom counts towards the ascent")
        XCTAssertEqual(speeds.overall ?? 0, 40.0 / 40, accuracy: 1e-12)
        // A log that starts below the surface has no start time.
        let late = Array(samples.dropFirst(2))
        let partial = DiveAverageSpeeds(landmarks: DiveLogLandmarks(samples: late))
        XCTAssertEqual(DiveAverageSpeeds.text(partial.descent), "—")
        XCTAssertEqual(DiveAverageSpeeds.text(partial.overall), "—")
        XCTAssertNotEqual(DiveAverageSpeeds.text(partial.ascent), "—")
        XCTAssertEqual(DiveAverageSpeeds.text(1.25), "1.3 m/s", "rounded half up at the end")

        // The user's Garmin session, deepest dive.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/garmin-apnea-session.fit")
        let dives = DiveSessionSplitter.dives(in: try GarminFITParser().parse(fileURL: url))
        for dive in dives where dive.maximumDepth > 20 {
            let landmarks = DiveLogLandmarks(samples: dive.record.samples)
            let s = DiveAverageSpeeds(landmarks: landmarks)
            print("[check] garmin dive \(dive.number) averages: descent \(DiveAverageSpeeds.text(s.descent)), ascent \(DiveAverageSpeeds.text(s.ascent)), overall \(DiveAverageSpeeds.text(s.overall)) (D \(landmarks?.maximumDepth ?? 0) m, start \(landmarks?.descentStartTime.map { String($0) } ?? "—"), bottom \(landmarks?.firstMaximumTime ?? 0), surface \(landmarks?.surfaceTime.map { String($0) } ?? "—"))")
            XCTAssertNotNil(s.ascent)
        }
    }

    // MARK: 04 Floating preview sizes

    func testFloatingPreviewHasThreeSizesThatFitTheScreen() {
        let phone = CGSize(width: 393, height: 760)
        for aspect in [9.0 / 16.0, 16.0 / 9.0, 1.0, 4.0 / 5.0] {
            let sizes = FloatingPreviewSize.allCases.map {
                FloatingPreviewPanel<EmptyView>.videoSize(aspect: CGFloat(aspect), size: $0, container: phone)
            }
            let base = FloatingPreviewPanel<EmptyView>.baseVideoSize(aspect: CGFloat(aspect))
            print("[check] floating preview aspect \(aspect) on 393×760: \(sizes.map { "\(Int($0.width))×\(Int($0.height))" })")
            XCTAssertEqual(sizes[0].width, base.width, accuracy: 1, "small is the size of 1.7")
            XCTAssertLessThan(sizes[0].width, sizes[1].width)
            XCTAssertLessThan(sizes[1].width, sizes[2].width)
            // Where the screen holds them: exactly 1.35 and 1.70 times as wide.
            let roomy = FloatingPreviewSize.allCases.map {
                FloatingPreviewPanel<EmptyView>.videoSize(aspect: CGFloat(aspect), size: $0, container: CGSize(width: 1024, height: 1300))
            }
            XCTAssertEqual(roomy[1].width / roomy[0].width, 1.35, accuracy: 0.02)
            XCTAssertEqual(roomy[2].width / roomy[0].width, 1.70, accuracy: 0.02)
            for size in sizes {
                XCTAssertEqual(size.width / size.height, CGFloat(aspect), accuracy: 0.02, "same shape")
                XCTAssertLessThanOrEqual(size.width, phone.width - 16)
            }
        }
        // A small (landscape phone) screen: all three shrink together and stay different.
        let landscape = CGSize(width: 760, height: 360)
        let tall = FloatingPreviewSize.allCases.map {
            FloatingPreviewPanel<EmptyView>.videoSize(aspect: 9.0 / 16.0, size: $0, container: landscape)
        }
        XCTAssertLessThan(tall[0].height, tall[1].height)
        XCTAssertLessThan(tall[1].height, tall[2].height)
        XCTAssertLessThanOrEqual(tall[2].height, landscape.height * 0.75)
    }

    // MARK: 06 Depth gauge mirror and Early Turn

    func testGaugeMirrorKeepsEverythingButSwapsSides() {
        let normal = DepthGaugeGeometry(unit: 1080, maximumDepth: 30)
        let mirrored = DepthGaugeGeometry(unit: 1080, maximumDepth: 30, mirrored: true)
        let width = normal.size.width
        XCTAssertEqual(mirrored.size, normal.size)
        XCTAssertEqual(mirrored.panel.minX, width - normal.panel.maxX, accuracy: 1e-9)
        XCTAssertEqual(mirrored.bar.midX, width - normal.bar.midX, accuracy: 1e-9)
        XCTAssertEqual(mirrored.badgeCenterX, width - normal.badgeCenterX, accuracy: 1e-9)
        XCTAssertEqual(mirrored.labelBoxX + mirrored.labelWidth, width - normal.labelX, accuracy: 1e-9, "labels end where they started")
        XCTAssertGreaterThan(mirrored.badgeTipX, mirrored.bar.midX, "badges point at the bar from the right")
        XCTAssertLessThan(normal.badgeTipX, normal.bar.midX)
        for depth in [0.0, 10, 20, 30] { XCTAssertEqual(mirrored.y(forDepth: depth), normal.y(forDepth: depth), "depth still goes down") }
        XCTAssertEqual(mirrored.badgeTextCenter.y, normal.badgeTextCenter.y)
        XCTAssertEqual(mirrored.badgeTextCenter.x, mirrored.badgeWidth - normal.badgeTextCenter.x, accuracy: 1e-9)
        XCTAssertFalse(HUDSettings().gaugeMirrored, "off by default")
        XCTAssertNil(HUDSettings().earlyTurnDepth)
    }

    func testEarlyTurnMarkUsesTheGaugeScale() {
        // Target 30 m, real maximum 20 m, typed 20 m.
        let thirty = DepthGaugeGeometry(unit: 1080, maximumDepth: 30, earlyTurnDepth: 20)
        XCTAssertEqual(thirty.earlyTurn, 20)
        let fraction = (thirty.y(forDepth: 20) - thirty.scaleTop) / (thirty.scaleBottom - thirty.scaleTop)
        XCTAssertEqual(fraction, 2.0 / 3.0, accuracy: 1e-9, "two thirds down a 0–30 m scale")
        let twenty = DepthGaugeGeometry(unit: 1080, maximumDepth: 20, earlyTurnDepth: 20)
        XCTAssertEqual(twenty.y(forDepth: 20), twenty.scaleBottom, accuracy: 1e-9, "the bottom of a 0–20 m scale")
        // Invalid values are not drawn (and not moved).
        for bad in [0.0, -3, .nan, .infinity, 20.5] {
            XCTAssertNil(DepthGaugeGeometry(unit: 1080, maximumDepth: 20, earlyTurnDepth: bad).earlyTurn, "\(bad)")
        }
        XCTAssertNil(DepthGaugeGeometry(unit: 1080, maximumDepth: 20).earlyTurn, "empty: the gauge as before")
        XCTAssertEqual(DepthGaugeGeometry(unit: 1080, maximumDepth: 20, earlyTurnDepth: 12.5).earlyTurn, 12.5, "decimals allowed")
        XCTAssertEqual(DepthGaugeGeometry.earlyTurnText(20), "20 m")
        XCTAssertEqual(DepthGaugeGeometry.earlyTurnText(12.5), "12.5 m")
        // At the maximum depth the tag moves clear of the maximum badge and keeps a leader.
        XCTAssertNotEqual(twenty.earlyTurnTagCenterY(depth: 20), twenty.y(forDepth: 20))
        XCTAssertNotNil(twenty.earlyTurnLeader(depth: 20))
        XCTAssertGreaterThanOrEqual(abs(twenty.earlyTurnTagCenterY(depth: 20) - twenty.y(forDepth: 20)), twenty.badgeHeight)
        // Away from it, the tag points straight at its depth.
        let shallow = DepthGaugeGeometry(unit: 1080, maximumDepth: 30, earlyTurnDepth: 10)
        XCTAssertEqual(shallow.earlyTurnTagCenterY(depth: 10), shallow.y(forDepth: 10), accuracy: 1e-9)
        XCTAssertNil(shallow.earlyTurnLeader(depth: 10))
        // Mirroring keeps the depth.
        let mirrored = DepthGaugeGeometry(unit: 1080, maximumDepth: 30, mirrored: true, earlyTurnDepth: 20)
        XCTAssertEqual(mirrored.earlyTurnTagCenterY(depth: 20), thirty.earlyTurnTagCenterY(depth: 20))
        // Old settings: not mirrored, no mark.
        let old = try? JSONDecoder().decode(HUDSettings.self, from: Data(#"{"opacity":0.8}"#.utf8))
        XCTAssertEqual(old?.gaugeMirrored, false)
        XCTAssertNil(old?.earlyTurnDepth ?? nil)
    }

    private static func isYellow(_ r: Int, _ g: Int, _ b: Int, _ a: Int) -> Bool { r > 225 && g > 170 && b < 90 }

    /// The mirrored gauge with an Early Turn mark looks the same in the preview and the video,
    /// and the yellow tag is on the badge side (right when mirrored).
    @MainActor
    func testMirroredGaugeWithEarlyTurnPreviewMatchesTheExport() throws {
        let size = CGSize(width: 720, height: 1280)
        let samples = (0...12).map { index -> DiveSample in
            let t = 0.5 + Double(index) * 0.25
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: 12 * sin(.pi * (t - 0.5) / 3), temperatureCelsius: 28)
        }
        for mirrored in [false, true] {
            var settings = HUDSettings()
            settings.setAllVisible(false)
            settings.visibility["depthGauge"] = true
            settings.opacity = 1
            settings.gaugeMirrored = mirrored
            // 1.8.1: the Early Turn comes from 02 (the dive's plan) and shows from the turn:
            // 8 m is reached at about 1.2 s, so the frame is taken at 1.5 s.
            let plan = EarlyTurnRules.watchPlan(WatchTurnInputs(declaredText: "", earlyTurnText: "8"), samples: samples)
            var exportSettings = DiveExportSettings(hudSettings: settings)
            exportSettings.turnPlan = plan
            let hud = DiveVideoExporter.committedHUD {
                DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 12, videoDuration: 4,
                                                 sync: try! TimelineSync(offsetSeconds: 0),
                                                 settings: exportSettings)
            }
            let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size))
            let exported = try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: 1.5, background: black))
            let reading = DiveStageView.reading(samples: samples, sync: try TimelineSync(offsetSeconds: 0), videoTime: 1.5)
            let view = ZStack {
                Color.black
                DiveHUDOverlay(reading: reading, samples: samples, maximumDepth: 12, deviceName: "TEST",
                               settings: .constant(settings), selectedItem: .constant(""), isEditing: false, turnPlan: plan)
            }
            let shown = try XCTUnwrap(PreviewRenderer.image(view, size: size, scale: 1)?.cgImage)
            let gauge = DepthGaugeGeometry(unit: HUDMetrics.unit(for: size), maximumDepth: 12)
            let center = CGPoint(x: size.width * CGFloat(settings.positions["depthGauge"]!.x / 100),
                                 y: size.height * CGFloat(settings.positions["depthGauge"]!.y / 100))
            let scale = CGFloat(settings.fontScale)
            let box = CGRect(x: center.x - gauge.size.width * scale / 2, y: center.y - gauge.size.height * scale / 2,
                             width: gauge.size.width * scale, height: gauge.size.height * scale).insetBy(dx: -4, dy: -4)
            let region = CGRect(x: box.minX / size.width, y: box.minY / size.height, width: box.width / size.width, height: box.height / size.height)
            let difference = PixelCompare.meanDifference(shown, exported, size: size, region: region)
            print("[check] gauge mirrored=\(mirrored) early turn 8 m: preview vs export \(difference)")
            XCTAssertLessThan(difference, 12)
            for (name, image) in [("preview", shown), ("export", exported)] {
                let yellow = try XCTUnwrap(PixelCompare.box(image, region: box, where: Self.isYellow), "\(name) yellow mark")
                let expectedY = box.minY + 4 + gauge.y(forDepth: 8) * scale
                print("[check] gauge mirrored=\(mirrored) \(name): yellow centre \(yellow.center), depth line y \(expectedY)")
                if mirrored {
                    XCTAssertGreaterThan(yellow.center.x, center.x - gauge.size.width * scale * 0.1, "\(name): tag on the right")
                } else {
                    XCTAssertLessThan(yellow.center.x, center.x, "\(name): tag on the left")
                }
                XCTAssertEqual(yellow.center.y, expectedY, accuracy: gauge.badgeHeight * scale, "\(name): at 8 m")
            }
            TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: shown), UIImage(cgImage: exported), height: 1280),
                               name: "gauge-\(mirrored ? "mirrored" : "normal")-early-turn-preview-vs-export.png")
        }
    }

    // MARK: 05 Export: cached HUD images

    /// A value that comes back (the same depth on the way up, the same speed) reuses its image;
    /// every frame is the same as drawn from scratch.
    @MainActor
    func testCachedHUDImagesAreTheSameAsDrawnOnes() throws {
        let size = CGSize(width: 720, height: 1280)
        let samples = (0...40).map { index -> DiveSample in
            let t = Double(index) * 0.25
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: 12 * sin(.pi * t / 10), temperatureCelsius: 28)
        }
        var settings = HUDSettings()
        settings.setAllVisible(true)
        func renderer(caches: Bool) -> HUDOverlayRenderer {
            let hud = DiveVideoExporter.committedHUD {
                DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 12, videoDuration: 10,
                                                 sync: try! TimelineSync(offsetSeconds: 0),
                                                 settings: DiveExportSettings(hudSettings: settings))
            }
            let renderer = HUDOverlayRenderer(root: hud)
            renderer.cachesImages = caches
            return renderer
        }
        let cached = renderer(caches: true), fresh = renderer(caches: false)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size))
        // Down and back up: 2.0 s and 8.0 s show the same depth.
        for time in [2.0, 5.0, 8.0, 2.0, 5.0, 9.5, 8.0] {
            let a = try XCTUnwrap(cached.still(at: time, background: black))
            let b = try XCTUnwrap(fresh.still(at: time, background: black))
            let difference = PixelCompare.meanDifference(a, b, size: size)
            XCTAssertLessThan(difference, 0.5, "frame at \(time) s")
        }
        print("[check] HUD images drawn: \(cached.drawCount) with the cache, \(fresh.drawCount) without")
        XCTAssertLessThan(cached.drawCount, fresh.drawCount)
    }

    // MARK: Round 2 (integration)

    /// Every text layer's sampled values under `layer`.
    private func sampledTexts(in layer: CALayer) -> [HUDLayerTracks] {
        var found: [HUDLayerTracks] = []
        if let tracks = HUDLayerTracks.existing(on: layer), tracks.hasText { found.append(tracks) }
        for sublayer in layer.sublayers ?? [] { found += sampledTexts(in: sublayer) }
        return found
    }

    /// 01 round 2: the user's Garmin dive (the deepest): the speed the video shows at each
    /// moment is the speed the preview shows at that moment, never negative; reading forward,
    /// back and jumping gives the same values.
    @MainActor
    func testGarminSpeedInTheVideoMatchesThePreview() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/garmin-apnea-session.fit")
        let dives = DiveSessionSplitter.dives(in: try GarminFITParser().parse(fileURL: url))
        let dive = dives[DiveSessionSplitter.defaultIndex(of: dives)]
        let samples = dive.record.samples
        let sync = try TimelineSync(offsetSeconds: 0)
        let duration = dive.duration + 2
        let hud = DiveVideoExporter.committedHUD {
            DiveVideoExporter().makeHUDLayer(size: CGSize(width: 1080, height: 1920), samples: samples,
                                             maximumDepth: dive.maximumDepth, videoDuration: duration, sync: sync,
                                             settings: DiveExportSettings(hudSettings: HUDSettings()))
        }
        let speedTracks = try XCTUnwrap(sampledTexts(in: hud).first { $0.textValues.contains { $0.hasSuffix("m/s") } })
        let spec = try XCTUnwrap(DiveVideoExporter.textSpec(for: "speedValue", maximumDepth: 40, deviceName: ""))
        var compared = 0
        for (time, shown) in zip(speedTracks.textStarts, speedTracks.textValues) where time > 0.05 && time < dive.duration - 0.05 {
            XCTAssertFalse(shown.contains("-"), "no minus at \(time) s: \(shown)")
            let preview = DiveStageView.reading(samples: samples, sync: sync, videoTime: time).flatMap { spec.live?($0) }
            XCTAssertEqual(shown, preview, "video and preview at \(time) s")
            compared += 1
        }
        let fastest = speedTracks.textValues.compactMap { Double($0.split(separator: " ").first ?? "") }.max() ?? 0
        print("[check] garmin dive \(dive.number): \(compared) moments, video speed = preview speed, fastest \(fastest) m/s")
        // The video keeps only the moments the shown value changes (58 in this 84 s dive).
        XCTAssertGreaterThan(compared, 30)
        // Forward, back, jumping: the same reading for the same time.
        let order = [10.0, 20, 30, 40, 30, 20, 10, 45.5, 3.2, 45.5, 20]
        let readings = order.map { DiveStageView.reading(samples: samples, sync: sync, videoTime: $0) }
        let fresh = try DiveDataInterpolator(samples: samples)
        for (time, reading) in zip(order, readings) { XCTAssertEqual(reading, fresh.reading(at: time), "at \(time) s") }
    }

    /// 03 round 2: a video exported with manual nodes shows the worked-out dive (the
    /// maximum depth at t1, the same frames as the preview's HUD) and no water temperature.
    @MainActor
    func testManualNodesExportShowsTheWorkedOutDive() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("manual-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("manual.mp4")
        try await TestVideoFactory.makeVideo(url: source, size: CGSize(width: 720, height: 1280), duration: 4)
        let profile = try XCTUnwrap(DepthManualNodes(maximumDepth: 12, startTime: 0.5, bottomTime: 2, surfaceTime: 3.5)
            .profile(videoDuration: 4))
        let record = ManualRecordCache.shared.record(for: profile)
        var settings = HUDSettings()
        settings.visibility["tempValue"] = false   // as ContentView does in the manual mode
        let exportSettings = DiveExportSettings(hudSettings: settings, deviceName: record.computerModel ?? "")
        let output = directory.appendingPathComponent("manual-out.mp4")
        let result = try await ExportRecorder().run { progress, completion in
            DiveVideoExporter().export(videoURL: source, samples: record.samples, maximumDepth: 12, sync: profile.sync,
                                       settings: exportSettings, aspect: .original, outputURL: output,
                                       progress: progress, completion: completion)
        }
        let hud = DiveVideoExporter().makeHUDLayer(size: CGSize(width: 720, height: 1280), samples: record.samples,
                                                   maximumDepth: 12, videoDuration: 4, sync: profile.sync, settings: exportSettings)
        XCTAssertFalse(sampledTexts(in: hud).contains { $0.textValues.contains { $0.hasSuffix("°") } }, "no temperature")
        let depthTracks = try XCTUnwrap(sampledTexts(in: hud).first { $0.textValues.contains("12.0") })
        XCTAssertEqual(depthTracks.text(at: 2.05), "12.0", "the maximum depth at t1 (the value sampled at 2.0 s)")
        let renderer = HUDOverlayRenderer(root: hud)
        for time in [1.0, 2.0, 3.0] {
            let sourceImage = try await TestVideoFactory.frame(of: source, at: time, maximumSize: CGSize(width: 4000, height: 4000))
            let exportedImage = try await TestVideoFactory.frame(of: result, at: time, maximumSize: CGSize(width: 4000, height: 4000))
            let exported = try XCTUnwrap(exportedImage.cgImage)
            let background = CIImage(cgImage: try XCTUnwrap(sourceImage.cgImage), options: [.colorSpace: NSNull()])
            let expected = try XCTUnwrap(renderer.still(at: time, background: background, colorSpace: exported.colorSpace))
            let difference = PixelCompare.meanDifference(expected, exported, size: CGSize(width: 360, height: 640))
            print("[check] manual nodes export frame \(time) s vs expected HUD: \(difference)")
            XCTAssertLessThan(difference, 5)
            TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: expected), UIImage(cgImage: exported), height: 640),
                               name: "manual-nodes-\(time)s-expected-vs-exported.png")
        }
    }

    /// 06 round 2: the mirrored gauge with an Early Turn mark, moved, scaled and rotated, is
    /// the same in the preview and the export; old settings keep the plain gauge.
    @MainActor
    func testMovedScaledRotatedMirroredGaugeMatchesTheExport() throws {
        let size = CGSize(width: 720, height: 1280)
        let samples = (0...12).map { index -> DiveSample in
            let t = 0.5 + Double(index) * 0.25
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: 12 * sin(.pi * (t - 0.5) / 3), temperatureCelsius: 28)
        }
        var settings = HUDSettings()
        settings.setAllVisible(false)
        settings.visibility["depthGauge"] = true
        settings.opacity = 1
        settings.gaugeMirrored = true
        settings.positions["depthGauge"] = HUDPoint(x: 30, y: 55)
        settings.transforms["depthGauge"] = HUDTransform(scale: 1.3, rotation: 90)
        // 1.8.1: the Early Turn (10 m, reached at about 1.44 s) comes from the dive's plan.
        let plan = EarlyTurnRules.watchPlan(WatchTurnInputs(declaredText: "", earlyTurnText: "10"), samples: samples)
        var exportSettings = DiveExportSettings(hudSettings: settings)
        exportSettings.turnPlan = plan
        let hud = DiveVideoExporter.committedHUD {
            DiveVideoExporter().makeHUDLayer(size: size, samples: samples, maximumDepth: 12, videoDuration: 4,
                                             sync: try! TimelineSync(offsetSeconds: 0),
                                             settings: exportSettings)
        }
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size))
        let exported = try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: 2.0, background: black))
        let reading = DiveStageView.reading(samples: samples, sync: try TimelineSync(offsetSeconds: 0), videoTime: 2.0)
        let view = ZStack {
            Color.black
            DiveHUDOverlay(reading: reading, samples: samples, maximumDepth: 12, deviceName: "TEST",
                           settings: .constant(settings), selectedItem: .constant(""), isEditing: false, turnPlan: plan)
        }
        let shown = try XCTUnwrap(PreviewRenderer.image(view, size: size, scale: 1)?.cgImage)
        let difference = PixelCompare.meanDifference(shown, exported, size: size)
        print("[check] gauge moved/scaled 1.3/rotated 90°/mirrored/Early Turn 10 m: preview vs export \(difference)")
        XCTAssertLessThan(difference, 4)
        let previewYellow = try XCTUnwrap(PixelCompare.box(shown, where: Self.isYellow))
        let exportYellow = try XCTUnwrap(PixelCompare.box(exported, where: Self.isYellow))
        print("[check] rotated gauge yellow: preview \(previewYellow.center), export \(exportYellow.center)")
        XCTAssertEqual(previewYellow.center.x, exportYellow.center.x, accuracy: 6)
        XCTAssertEqual(previewYellow.center.y, exportYellow.center.y, accuracy: 6)
        TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: shown), UIImage(cgImage: exported), height: 1280),
                           name: "gauge-rotated-mirrored-early-turn-preview-vs-export.png")
    }
}
