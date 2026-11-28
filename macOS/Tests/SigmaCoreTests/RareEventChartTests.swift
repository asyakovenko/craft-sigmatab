import XCTest
@testable import SigmaCore

final class RareEventChartTests: XCTestCase {
    func testGChartPublishedDateExample() throws {
        let column = try column("PostSurgicalInfections")
        XCTAssertEqual(column.kind, .dateSerial)
        let result = try ControlCharts.geometric(column.numbers, input: .dates)
        XCTAssertEqual(result.probability, 0.09943181818181818, accuracy: 1e-12)
        XCTAssertEqual(result.intervals, 36)
        XCTAssertEqual(result.benneyanLength, 3)
        XCTAssertNil(result.series.points[0].value)
        XCTAssertEqual(result.series.points[1].value, 14)
        XCTAssertEqual(result.series.signals.map(\.index), [30, 31])
        XCTAssertTrue(result.series.signals.allSatisfy { $0.benneyan == true && $0.tests.isEmpty })
        let limits = try XCTUnwrap(result.series.points[1].limits)
        XCTAssertEqual(limits.lower, 0)
        XCTAssertEqual(limits.center, 5.630760951508996, accuracy: 1e-10)
        XCTAssertEqual(limits.upper, 62.09781882524749, accuracy: 1e-9)
    }

    func testTChartPublishedDateTimeExample() throws {
        let column = try column("NeedleSticks")
        XCTAssertEqual(column.kind, .dateSerial)
        let result = try ControlCharts.eventTime(column.numbers, input: .dates)
        XCTAssertEqual(result.shape, 1.149459246432642, accuracy: 1e-10)
        XCTAssertEqual(result.scale, 4.641352117450831, accuracy: 1e-10)
        XCTAssertNil(result.series.points[0].value)
        XCTAssertEqual(result.series.signals.map(\.index), [39])
        XCTAssertEqual(result.series.signals.map(\.tests), [[2]])
        let limits = try XCTUnwrap(result.series.points[1].limits)
        XCTAssertEqual(limits.center, 3.37, accuracy: 0.005)
        XCTAssertEqual(limits.upper, 23.99, accuracy: 0.005)
        XCTAssertEqual(limits.lower, 0.014802507, accuracy: 1e-8)
    }

    func testExponentialWeibullAndProbabilityZones() throws {
        let duration = [1.0, 2, 3, 6].map(Optional.some)
        let exponent = try ControlCharts.eventTime(duration, input: .hours, distribution: .exponential)
        XCTAssertEqual(exponent.shape, 1)
        XCTAssertEqual(exponent.scale, 3)
        XCTAssertEqual(exponent.series.unit, .hours)
        let zones = try ControlCharts.eventTime([4, 0.5, 4], input: .days, distribution: .exponential,
                                                scale: 1, options: .init(tests: [5]))
        XCTAssertEqual(zones.series.signals.map(\.tests), [[5]])
        let fitted = try ControlCharts.eventTime(duration, input: .days, shape: 2)
        XCTAssertEqual(fitted.scale, sqrt(12.5), accuracy: 1e-12)
        let zeroData: [Double?] = [0, 0, 1, 1, 4, 7]
        let zeroWeibull = try ControlCharts.eventTime(zeroData, input: .days)
        XCTAssertGreaterThan(zeroWeibull.shape, 0)
        XCTAssertEqual(zeroWeibull.intervals, 6)
        XCTAssertEqual(zeroWeibull.series.signals.map(\.index), [1, 2])
        let zeroExponential = try ControlCharts.eventTime(zeroData, input: .days, distribution: .exponential)
        XCTAssertEqual(zeroExponential.shape, 1)
        XCTAssertGreaterThan(zeroExponential.scale, 0)
    }

    func testInputModesGapsAndRoundTrip() throws {
        let g = try ControlCharts.geometric([1, 1, nil, 1, 1, 1, 101], input: .until, probability: 0.1)
        XCTAssertEqual(g.series.points.map(\.value), [0, 0, nil, 0, 0, 0, 100])
        XCTAssertEqual(g.series.signals.map(\.index), [6, 7])
        XCTAssertEqual(g.series.signals.last?.tests, [1])
        XCTAssertNil(g.series.signals.last?.benneyan)
        let date = try ControlCharts.eventTime([2, 2.5, nil, 5, 5.25], input: .dates, distribution: .exponential)
        XCTAssertEqual(date.series.points.map(\.value), [nil, 0.5, nil, nil, 0.25])
        XCTAssertEqual(date.missing, 2)
        XCTAssertThrowsError(try ControlCharts.geometric([7, nil, 6], input: .dates, probability: 0.1))
        XCTAssertThrowsError(try ControlCharts.geometric([0, 2], input: .until))
        XCTAssertThrowsError(try ControlCharts.eventTime([3, -1], input: .days))
        XCTAssertThrowsError(try ControlCharts.eventTime([2, 2], input: .days))
        let run = AnalysisRun(title: "G", worksheet: "Process", inputs: ["Events"], metrics: [], controlCharts: [g.series])
        let project = SigmaProject(workbook: Workbook(name: "Process", sheets: []), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    private func column(_ name: String) throws -> Column {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RARE_EVENT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RARE_EVENT_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name).MWX")
        return try XCTUnwrap(WorkbookReading.read(file).sheets.first?.columns.first)
    }
}
