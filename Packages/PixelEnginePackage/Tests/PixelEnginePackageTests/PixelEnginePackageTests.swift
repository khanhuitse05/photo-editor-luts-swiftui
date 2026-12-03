import XCTest
@testable import PixelEnginePackage

final class ToneCurveTests: XCTestCase {

    func testIdentityCurveMapsValuesToThemselves() {
        let curve = ToneCurve.identity
        XCTAssertTrue(curve.isIdentity)
        for x in stride(from: 0.0, through: 1.0, by: 0.1) {
            XCTAssertEqual(curve.value(at: x), x, accuracy: 1e-9)
        }
    }

    func testCurvePassesThroughControlPointsAndStaysMonotone() {
        let curve = ToneCurve(points: [
            CurvePoint(x: 0, y: 0), CurvePoint(x: 0.25, y: 0.15), CurvePoint(x: 0.75, y: 0.9), CurvePoint(x: 1, y: 1),
        ])
        XCTAssertFalse(curve.isIdentity)
        XCTAssertEqual(curve.value(at: 0.25), 0.15, accuracy: 1e-9)
        XCTAssertEqual(curve.value(at: 0.75), 0.9, accuracy: 1e-9)
        let samples = curve.samples(count: 256)
        for (a, b) in zip(samples, samples.dropFirst()) {
            XCTAssertLessThanOrEqual(a, b + 1e-12)
        }
        XCTAssertTrue(samples.allSatisfy { (0...1).contains($0) })
    }

    func testNormalizationAddsEndPointsAndSorts() {
        let curve = ToneCurve(points: [CurvePoint(x: 0.6, y: 0.7), CurvePoint(x: 0.3, y: 0.2)])
        XCTAssertEqual(curve.points.first?.x, 0)
        XCTAssertEqual(curve.points.last?.x, 1)
        XCTAssertEqual(curve.points.map(\.x), [0, 0.3, 0.6, 1])
    }

    func testEditingKeepsEndPointsAndOrder() {
        var curve = ToneCurve.identity
        let index = curve.insert(CurvePoint(x: 0.5, y: 0.6))
        XCTAssertEqual(index, 1)
        curve.move(at: 1, to: CurvePoint(x: 2, y: 0.4)) // can't pass the white point
        XCTAssertLessThan(curve.points[1].x, 1)
        curve.move(at: 0, to: CurvePoint(x: 0.4, y: 0.1)) // black point moves vertically only
        XCTAssertEqual(curve.points[0].x, 0)
        XCTAssertEqual(curve.points[0].y, 0.1)
        curve.remove(at: 0) // end points stay
        XCTAssertEqual(curve.points.count, 3)
        curve.remove(at: 1)
        XCTAssertEqual(curve.points.count, 2)
    }

    func testCodableRoundTrip() throws {
        var filter = FilterToneCurve()
        filter[.red] = ToneCurve(points: [CurvePoint(x: 0, y: 0.1), CurvePoint(x: 1, y: 0.9)])
        let data = try JSONEncoder().encode(filter)
        XCTAssertEqual(try JSONDecoder().decode(FilterToneCurve.self, from: data), filter)
    }

    func testTableComposesChannelThenMaster() {
        var filter = FilterToneCurve()
        filter.red = ToneCurve(points: [CurvePoint(x: 0, y: 0.5), CurvePoint(x: 1, y: 0.5)]) // flat 0.5
        filter.rgb = ToneCurve(points: [CurvePoint(x: 0, y: 1), CurvePoint(x: 1, y: 0)])   // invert
        let table = filter.table()
        XCTAssertEqual(table.count, FilterToneCurve.tableSize * 3)
        XCTAssertEqual(table[0], 0.5, accuracy: 1e-6)          // red: invert(0.5)
        XCTAssertEqual(table[1], 1, accuracy: 1e-6)            // green at 0: invert(0)
        XCTAssertEqual(table[table.count - 1], 0, accuracy: 1e-6) // blue at 1: invert(1)
    }
}
