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
        // Down at 1 m/s to 10 m, back up at 1 m/s (unequal spacing).
        let times: [Double] = [0, 1, 2.5, 4, 6, 7.5, 10, 11, 13, 15, 16.5, 18, 20]
        let samples = times.enumerated().map { index, t in
            DiveSample(id: index, elapsedSeconds: t, depthMeters: 10 - abs(10 - t), temperatureCelsius: nil)
        }
        let interpolator = try DiveDataInterpolator(samples: samples)
        for t in stride(from: 0.5, through: 8.5, by: 0.5) {
            XCTAssertEqual(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond ?? 0, 1, accuracy: 1e-9, "descent at \(t) s")
        }
        for t in stride(from: 11.5, through: 19.5, by: 0.5) {
            XCTAssertEqual(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond ?? 0, -1, accuracy: 1e-9, "ascent at \(t) s")
            XCTAssertEqual(HUDSpeedFormat.text(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond), "1.0 m/s")
        }
        // At the turn the signed speed passes through 0 (it is not hidden by the absolute value).
        let atTurn = try XCTUnwrap(interpolator.reading(at: 10)?.verticalSpeedMetersPerSecond)
        XCTAssertEqual(atTurn, 0, accuracy: 1e-9)
        var previous = Double.infinity
        for t in stride(from: 7.5, through: 10, by: 0.25) {
            let v = try XCTUnwrap(interpolator.reading(at: t)?.verticalSpeedMetersPerSecond)
            XCTAssertLessThanOrEqual(v, previous + 1e-9, "the speed falls smoothly towards the turn")
            previous = v
        }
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
}
