import XCTest
@testable import SigmaCore

final class AttributeChartTests: XCTestCase {
    func testPublishedAttributeCharts() throws {
        let examples: [(String, ControlChartKind, String, String?, Double?, Double, Double, [Int])] = [
            ("UnansweredCalls", .p, "Unanswered Calls", "Total Calls", nil, 0.09565705728191688, 0.15146247143024943, []),
            ("DefectiveLightBulbs", .np, "Defectives", nil, 500, 0.013833333333333333, 14.751771962704494, [16]),
            ("WallpaperDefects", .c, "Defects", nil, nil, 36.68, 54.84920471567206, [12, 13]),
            ("TranscriptionErrors", .u, "Errors", "Number of Pages", nil, 0.23802612481857766, 0.5052485741853427, [6, 18]),
            ("DefectiveRecords", .laneyP, "Defectives", "Total Records", nil, 0.00929643203024007, 0.017684179876406993, []),
            ("MedicationErrors", .laneyU, "Errors", "Patients", nil, 0.00678744343797135, 0.024832326159223705, [23])
        ]
        for (name, kind, counts, denominator, fixedSize, rate, upper, signals) in examples {
            let sheet = try fixture(name)
            let data = try XCTUnwrap(sheet.columns.first { $0.name == counts }).numbers
            let result: AttributeChartResult
            if let denominator {
                let sizes = try XCTUnwrap(sheet.columns.first { $0.name == denominator }).numbers
                result = try ControlCharts.attributes(kind, counts: data, sizes: sizes, options: .init(tests: [1, 2]))
            } else {
                let sizes = fixedSize.map { Array<Double?>(repeating: $0, count: data.count) }
                result = try ControlCharts.attributes(kind, counts: data, sizes: sizes, options: .init(tests: [1, 2]))
            }
            XCTAssertEqual(result.center, rate, accuracy: 1e-10, name)
            XCTAssertEqual(try XCTUnwrap(result.series.points[0].limits).upper, upper, accuracy: 1e-10, name)
            XCTAssertEqual(result.series.signals.map(\.index), signals, name)
            XCTAssertEqual(result.series.signals.map(\.tests), signals.map { _ in [1] }, name)
            if kind == .laneyP { XCTAssertEqual(try XCTUnwrap(result.sigmaZ), 1.71121, accuracy: 0.000005) }
            if kind == .laneyU { XCTAssertEqual(try XCTUnwrap(result.sigmaZ), 5.53622, accuracy: 0.000005) }
        }
    }

    func testWeightedCenterVariableLimitsAndGaps() throws {
        let result = try ControlCharts.attributes(.np, counts: [0, 6, nil, 20, 9], sizes: [2, 10, 30, nil, 20])
        XCTAssertEqual(result.center, 15.0 / 32, accuracy: 1e-12)
        XCTAssertEqual(result.subgroups, 3)
        XCTAssertEqual(result.missing, 2)
        XCTAssertEqual(result.series.points.map(\.value), [0, 6, nil, nil, 9])
        XCTAssertEqual(result.series.points[0].limits?.lower, 0)
        XCTAssertEqual(result.series.points[0].limits?.upper, 2)
        XCTAssertEqual(result.series.points[1].limits?.center, 4.6875)
        XCTAssertNil(result.series.points[3].limits)
        let historical = try ControlCharts.attributes(.u, counts: [3, 0], sizes: [0.5, 1.5],
                                                        options: .init(limitWidth: 2, historicalMean: 1.5))
        XCTAssertEqual(historical.series.points[0].value, 6)
        XCTAssertEqual(historical.series.points[0].exposure, 0.5)
        XCTAssertEqual(historical.series.signals.map(\.index), [1])
        let run = AnalysisRun(title: "U", worksheet: "Process", inputs: ["Errors", "Area"], metrics: [],
                              controlCharts: [historical.series])
        let project = SigmaProject(workbook: Workbook(name: "Process", sheets: []), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testInvalidCountsSizesAndLaneyInputs() throws {
        XCTAssertThrowsError(try ControlCharts.attributes(.np, counts: [6], sizes: [5]))
        XCTAssertThrowsError(try ControlCharts.attributes(.p, counts: [1], sizes: [1.5]))
        XCTAssertThrowsError(try ControlCharts.attributes(.c, counts: [1.25]))
        XCTAssertThrowsError(try ControlCharts.attributes(.u, counts: [1], sizes: [0]))
        XCTAssertThrowsError(try ControlCharts.attributes(.u, counts: [1], sizes: [2, 2]))
        XCTAssertThrowsError(try ControlCharts.attributes(.p, counts: [nil], sizes: [3]))
        XCTAssertThrowsError(try ControlCharts.attributes(.p, counts: [1], sizes: [3], options: .init(historicalMean: 1.3)))
        XCTAssertThrowsError(try ControlCharts.attributes(.laneyP, counts: [0, 0], sizes: [5, 5]))
        XCTAssertThrowsError(try ControlCharts.attributes(.laneyU, counts: [3, nil, 2], sizes: [7, 7, 7]))
        let exact = try ControlCharts.attributes(.p, counts: [0, 0], sizes: [2, 500])
        XCTAssertEqual(exact.series.points.map { $0.limits?.upper }, [0, 0])
        let ordinary = try ControlCharts.attributes(.u, counts: [3, 0], sizes: [2, 10])
        let fixed = try ControlCharts.attributes(.laneyU, counts: [3, 0], sizes: [2, 10],
                                                   options: .init(historicalSigma: 1))
        XCTAssertEqual(fixed.series.points, ordinary.series.points)
    }

    private func fixture(_ name: String) throws -> Worksheet {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ATTRIBUTE_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name).MWX")
        return try XCTUnwrap(WorkbookReading.read(file).sheets.first)
    }
}
