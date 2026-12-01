import XCTest
import SwiftUI
import CoreImage
@testable import DepthStudio

/// 1.7 changes: values and labels as one block, removed fields, the same drag feel in every
/// output shape, and Garmin session logs split into single dives.
final class Version17Tests: XCTestCase {

    // MARK: Session logs (Garmin FIT of a whole freediving session)

    /// Surface 20 s, then U-shaped dives of the given depths and lengths, 1 s samples.
    private func session(_ dives: [(depth: Double, length: Int)], surfaceNoise: Double = 0.1) -> DiveRecord {
        var samples: [DiveSample] = []
        var time = 0.0
        func add(_ depth: Double) {
            samples.append(DiveSample(id: samples.count, elapsedSeconds: time, depthMeters: depth, temperatureCelsius: 26))
            time += 1
        }
        for dive in dives {
            for index in 0..<20 { add(index % 2 == 0 ? surfaceNoise : 0) }
            for second in 0...dive.length { add(dive.depth * sin(Double.pi * Double(second) / Double(dive.length))) }
        }
        for _ in 0..<20 { add(0) }
        // The first dive's summary as the declared maximum, like the Garmin file in 1.6.
        return DiveRecord(manufacturer: "Garmin", computerModel: "Descent", serialNumber: "1",
                          dateTime: "2026-11-29T08:00:00.000Z", durationSeconds: time,
                          maximumDepthMeters: dives.first?.depth, averageDepthMeters: nil, samples: samples)
    }

    func testASessionIsSplitIntoSingleDivesWithTheirOwnMaximum() throws {
        let record = session([(11.7, 40), (24.5, 70), (18.0, 60)])
        let dives = DiveSessionSplitter.dives(in: record)
        XCTAssertEqual(dives.count, 3)
        XCTAssertEqual(dives.map(\.number), [1, 2, 3])
        XCTAssertEqual(dives.map { ($0.maximumDepth * 10).rounded() / 10 }, [11.7, 24.5, 18.0])
        XCTAssertEqual(DiveSessionSplitter.defaultIndex(of: dives), 1, "the deepest dive first")
        for dive in dives {
            let samples = dive.record.samples
            XCTAssertEqual(samples.first?.elapsedSeconds, 0, "starts at 0")
            XCTAssertLessThan(samples.first!.depthMeters, DiveSessionSplitter.surfaceDepth, "starts at the surface")
            XCTAssertLessThan(samples.last!.depthMeters, DiveSessionSplitter.surfaceDepth, "ends at the surface")
            XCTAssertEqual(samples.map(\.id), Array(0..<samples.count))
            // A U shape: down to the maximum, then up.
            let deepest = samples.indices.max { samples[$0].depthMeters < samples[$1].depthMeters }!
            XCTAssertTrue(zip(samples[...deepest], samples[...deepest].dropFirst()).allSatisfy { $0.depthMeters <= $1.depthMeters + 0.001 })
            XCTAssertTrue(zip(samples[deepest...], samples[deepest...].dropFirst()).allSatisfy { $0.depthMeters >= $1.depthMeters - 0.001 })
            XCTAssertEqual(dive.record.durationSeconds, samples.last!.elapsedSeconds)
            XCTAssertNotNil(DiveLogLandmarks(samples: samples), "can be synced")
        }
        XCTAssertEqual(dives[1].record.dateTime, "2026-11-29T08:01:21.000Z", "the dive's own start time")
        XCTAssertTrue(DiveSessionSplitter.title(of: dives[1]).hasPrefix("第 2 潛・最大 24.5 m・01:1"))
    }

    /// The user's Garmin Descent G1 apnea session (anonymised: depth, temperature and the
    /// dive summaries only; no GPS, no serial number, date moved to 2026-01-01): 85 minutes,
    /// 1 s samples, 10 dives. 1.6 drew it as one irregular curve with 「MAX 11.7 M」 (the
    /// first dive's summary).
    func testRealGarminApneaSessionIsSplitIntoItsTenDives() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/garmin-apnea-session.fit")
        let record = try GarminFITParser().parse(fileURL: url)
        XCTAssertEqual(record.samples.count, 5139)
        XCTAssertEqual(record.durationSeconds ?? 0, 5138, accuracy: 0.5)
        XCTAssertEqual(record.maximumDepthMeters ?? 0, 35.956, accuracy: 0.01, "the deepest summary, not the first (11.7 m)")
        XCTAssertNotNil(record.samples.first?.temperatureCelsius)

        let dives = DiveSessionSplitter.dives(in: record)
        // Garmin's own dive summaries (one per dive): maximum depth and dive time.
        let garminMaxima = [11.718, 3.419, 6.521, 23.469, 5.64, 35.814, 8.076, 7.26, 9.186, 35.956]
        let garminTimes = [62.9, 11.0, 16.0, 77.0, 13.0, 90.0, 22.0, 18.0, 29.0, 82.0]
        XCTAssertEqual(dives.count, 10)
        for (index, dive) in dives.enumerated() where index < garminMaxima.count {
            print("[export-test] garmin dive \(dive.number): \(DiveSessionSplitter.title(of: dive))")
            XCTAssertEqual(dive.maximumDepth, garminMaxima[index], accuracy: 0.1, "dive \(dive.number) maximum")
            XCTAssertEqual(dive.duration, garminTimes[index], accuracy: 5, "dive \(dive.number) time")
            let samples = dive.record.samples
            XCTAssertLessThan(samples.last!.depthMeters, DiveSessionSplitter.surfaceDepth, "dive \(dive.number) ends at the surface")
            XCTAssertNotNil(DiveLogLandmarks(samples: samples), "dive \(dive.number) can be synced")
            if index > 0 {
                XCTAssertLessThan(samples.first!.depthMeters, DiveSessionSplitter.surfaceDepth, "dive \(dive.number) starts at the surface")
            }
        }
        XCTAssertEqual(dives[DiveSessionSplitter.defaultIndex(of: dives)].number, 10, "the deepest dive is shown first")
        // The watch started recording during the first descent (2.3 m): that dive has no surface start.
        XCTAssertEqual(dives.first?.record.samples.first?.depthMeters ?? 0, 2.337, accuracy: 0.001)
    }

    func testSingleDivesAndSurfaceNoiseAreNotSplit() {
        XCTAssertTrue(DiveSessionSplitter.dives(in: session([(12, 40)])).isEmpty, "one dive stays as it is")
        // Surface noise up to 1 m and a 1.5 m duck dive are not dives.
        let noisy = session([(1.5, 6), (14, 50)], surfaceNoise: 1.0)
        XCTAssertTrue(DiveSessionSplitter.dives(in: noisy).isEmpty, "only one real dive")
        let demo = ContentView.demoDiveRecord
        XCTAssertTrue(DiveSessionSplitter.dives(in: demo).isEmpty, "the ATMOS demo dive is unchanged")
    }

    // MARK: Fields

    func testRemovedAndMergedFieldsAreGoneAndOldSettingsStillLoad() throws {
        XCTAssertEqual(HUDItemDefinition.all.map(\.id),
                       ["identityGroup", "depthValue", "elapsedValue", "tempValue", "speedValue", "profileBlock", "depthGauge"])
        XCTAssertEqual(PoolHUDItemDefinition.all.map(\.id),
                       ["hudClock", "identityGroup", "distanceValue", "elapsedValue", "lapValue", "speedValue",
                        "profileTitle", "profileBlock", "averageSpeed"])
        // Settings saved by 1.6 (with the separate labels and the removed fields).
        let old = #"{"positions":{"elapsedValue":{"x":40,"y":30},"elapsedLabel":{"x":40,"y":24},"hudBrand":{"x":10,"y":3},"maxDepth":{"x":80,"y":96}},"visibility":{"elapsedLabel":false,"maxDepth":true,"tempValue":false},"styles":{"tempLabel":{"shadow":0.5}}}"#
        let settings = try JSONDecoder().decode(HUDSettings.self, from: Data(old.utf8)).mergingDefaults()
        XCTAssertEqual(settings.positions["elapsedValue"], HUDPoint(x: 40, y: 30), "the block keeps the value's place")
        XCTAssertNil(settings.positions["elapsedLabel"])
        XCTAssertNil(settings.positions["hudBrand"])
        XCTAssertNil(settings.visibility["maxDepth"])
        XCTAssertEqual(settings.visibility["tempValue"], false)
        XCTAssertNil(settings.styles["tempLabel"])
        XCTAssertEqual(Set(settings.positions.keys), Set(HUDItemDefinition.all.map(\.id)))

        let pool = try JSONDecoder().decode(PoolHUDSettings.self, from: Data(#"{"visibility":{"totalDistance":true,"footerBrand":true,"lapLabel":true}}"#.utf8)).mergingDefaults()
        XCTAssertNil(pool.visibility["totalDistance"])
        XCTAssertNil(pool.visibility["footerBrand"])
        XCTAssertNil(pool.visibility["lapLabel"])
        XCTAssertEqual(Set(pool.visibility.keys), Set(PoolHUDItemDefinition.all.map(\.id)))
    }

    func testValueBlocksHaveTheirLabels() throws {
        func spec(_ id: String) -> DiveVideoExporter.DepthTextSpec? {
            DiveVideoExporter.textSpec(for: id, maximumDepth: 10, deviceName: "X")
        }
        XCTAssertEqual(spec("depthValue")?.label, "DEPTH", "1.7.2: the depth has its label too")
        XCTAssertEqual(spec("depthValue")?.unit, "M")
        let poolTimeline = try XCTUnwrap(try? PoolTimeline(session: PoolSession.demo))
        let poolSpec = PoolHUDLayerBuilder(timeline: poolTimeline, settings: PoolHUDSettings(), videoDuration: 160)
            .textSpec(for: "distanceValue")
        XCTAssertEqual(poolSpec?.label, "DISTANCE", "1.7.2: the pool distance has its label too")
        XCTAssertEqual(poolSpec?.unit, "M")
        XCTAssertEqual(spec("elapsedValue")?.label, "DIVE TIME")
        XCTAssertEqual(spec("tempValue")?.label, "WATER TEMP")
        XCTAssertEqual(spec("speedValue")?.label, "DEPTH / SEC")
        XCTAssertEqual(spec("speedValue")?.labelFirst, false, "the speed's label stays below it")
        for removed in ["hudBrand", "hudClock", "profileTitle", "footerBrand", "maxDepth", "elapsedLabel"] {
            XCTAssertNil(spec(removed), removed)
        }
        // One layer holds both texts, so they move together.
        let made = HUDLayerFactory.labeledTextItem("00:41", look: .value, label: "DIVE TIME", labelLook: .label,
                                                   labelFirst: true, style: HUDItemStyle(), unit: 1080)
        XCTAssertEqual(made.item.sublayers?.count, 2)
        XCTAssertEqual(made.texts.count, 1, "the value is the text that changes")
        let layout = HUDLabeledValueLayout(valueLook: .value, labelLook: .label, unit: 1080, labelFirst: true)
        XCTAssertEqual(made.item.bounds.height, layout.height, accuracy: 0.01)
        XCTAssertLessThan(layout.labelCenterY, layout.valueCenterY, "label above the value")
    }

    @MainActor
    func testValueBlocksLookTheSameInThePreviewAndTheExport() throws {
        let samples = (0...12).map { index -> DiveSample in
            let t = 0.5 + Double(index) * 0.25
            return DiveSample(id: index, elapsedSeconds: t, depthMeters: 12 * sin(.pi * (t - 0.5) / 3), temperatureCelsius: 28)
        }
        let reading = DiveStageView.reading(samples: samples, sync: try TimelineSync(offsetSeconds: 0), videoTime: 2.0)
        let settings = HUDSettings()
        for (stage, render) in [(CGSize(width: 360, height: 640), CGSize(width: 2160, height: 3840)),
                                (CGSize(width: 640, height: 360), CGSize(width: 3840, height: 2160))] {
            let preview = try XCTUnwrap(PreviewRenderer.image(
                Color(white: 0.3).overlay(DiveHUDOverlay(reading: reading, samples: samples, maximumDepth: 12, deviceName: "X",
                                                         settings: .constant(settings), selectedItem: .constant(""), isEditing: false)),
                size: stage)?.cgImage)
            let hud = DiveVideoExporter().makeHUDLayer(size: render, samples: samples, maximumDepth: 12, videoDuration: 4,
                                                       sync: try TimelineSync(offsetSeconds: 0),
                                                       settings: DiveExportSettings(hudSettings: settings, deviceName: "X"))
            let grey = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(origin: .zero, size: render))
            let exported = try XCTUnwrap(HUDOverlayRenderer(root: hud).still(at: 2.0, background: grey))
            TestArtifacts.save(TestArtifacts.sideBySide(UIImage(cgImage: preview), UIImage(cgImage: exported), height: 640),
                               name: "value-blocks-\(Int(stage.width))x\(Int(stage.height))-preview-vs-export.png")
            // The depth block (large glowing digits) is checked by position instead, in
            // Round4UnitTests.testTheUnitSitsAtTheBottomRightOfTheValueInPreviewAndExport.
            for id in ["elapsedValue", "tempValue", "speedValue"] {
                let region = PixelCompare.region(around: settings.positions[id]!, halfWidth: 0.12, halfHeight: 0.06)
                let difference = PixelCompare.meanDifference(preview, exported, size: stage, region: region)
                print("[export-test] value block \(id) \(Int(stage.width))x\(Int(stage.height)): preview vs export \(difference)")
                XCTAssertLessThan(difference, 14, "\(id): the block looks the same in the preview and the export")
            }
        }
    }

    // MARK: Dragging

    /// The snap pull is the same distance on screen in every shape (it was 2 % of each side).
    func testSnappingPullsTheSameDistanceInEveryShape() {
        for size in [CGSize(width: 334, height: 594), CGSize(width: 334, height: 188), CGSize(width: 334, height: 334)] {
            // 5 pt from the centre snaps, 8 pt does not, in both directions.
            let near = 5 / Double(size.width) * 100, far = 8 / Double(size.width) * 100
            XCTAssertEqual(HUDSnapping.snap(x: 50 + near, y: 20, verticalOffset: 0, others: [], size: size).x, 50, "\(size)")
            XCTAssertEqual(HUDSnapping.snap(x: 50 + far, y: 20, verticalOffset: 0, others: [], size: size).x, 50 + far, accuracy: 0.0001)
            let nearY = 5 / Double(size.height) * 100, farY = 8 / Double(size.height) * 100
            XCTAssertEqual(HUDSnapping.snap(x: 20, y: 50 - nearY, verticalOffset: 0, others: [], size: size).y, 50, "\(size)")
            XCTAssertEqual(HUDSnapping.snap(x: 20, y: 50 - farY, verticalOffset: 0, others: [], size: size).y, 50 - farY, accuracy: 0.0001)
        }
    }

    /// Text fields are drawn (and take touches) above the large graphics, in the preview and
    /// the export alike: in 16:9 the depth gauge covered half of 水溫 and took its touches.
    func testTextFieldsAreAboveTheLargeGraphics() {
        let depth = HUDItemDefinition.drawOrder.map(\.id)
        XCTAssertEqual(Set(depth), Set(HUDItemDefinition.all.map(\.id)))
        XCTAssertEqual(Array(depth.prefix(2)), ["profileBlock", "depthGauge"])
        let pool = PoolHUDItemDefinition.drawOrder.map(\.id)
        XCTAssertEqual(Set(pool), Set(PoolHUDItemDefinition.all.map(\.id)))
        XCTAssertEqual(pool.first, "profileBlock")
    }

    func testPoolTimelineIsBuiltOncePerChange() throws {
        var session = PoolSession(poolLength: 25, finalDistance: 50)
        for node in session.nodes { session.setTime(node.distance == 0 ? 1 : node.distance == 25 ? 15 : 30, for: node.id) }
        let cache = PoolTimelineCache()
        let first = try cache.result(session: session, motion: nil).get()
        let again = try cache.result(session: session, motion: nil).get()
        XCTAssertEqual(first.finishTime, again.finishTime)
        session.setTime(29, for: session.nodes.last!.id)
        let changed = try cache.result(session: session, motion: nil).get()
        XCTAssertEqual(changed.finishTime, 29, "a new mark builds a new timeline")
    }
}
