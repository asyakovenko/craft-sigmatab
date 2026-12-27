import XCTest
@testable import SigmaCore

final class ControlChartTests: XCTestCase {
    func testSignalsUseUnroundedLimitsAcrossOffsets() throws {
        let data = [0.0, 0, 0, 0, 4]
        // The last observation lies above mean + 3σ = 3.8, although both round to offset + 4.
        for offset in [0.0, 1e16, -1e16] {
            let shifted = data.map { offset + $0 }
            let individuals = try ControlCharts.individuals(shifted, options: .init(historicalSigma: 1))
            XCTAssertEqual(individuals.series[0].signals.map(\.index), [5])
            XCTAssertEqual(individuals.series[0].points.map(\.value), shifted.map(Optional.some))
            let response = Column(id: "C1", name: "Value", kind: .numeric, values: shifted.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Measurements", rowCount: shifted.count, columns: [response])
            let run = try SessionCommands.execute("XBARCHART C1 1;\nSIGMA 1.",
                                                   workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(run.issue)
            let chart = try XCTUnwrap(run.reports.first?.controlCharts?.first)
            XCTAssertEqual(chart.signals.map(\.index), [5])
            XCTAssertEqual(chart.points.last?.limits?.upper, offset + 3.8)
            let grouped = try ControlCharts.subgroups(shifted.flatMap { [$0, $0, $0, $0] }, grouping: .size(4),
                                                       dispersion: .range, options: .init(historicalSigma: 2))
            XCTAssertEqual(grouped.series[0].signals.map(\.index), [5])
            XCTAssertEqual(grouped.series[0].points.last?.value, offset + 4)
        }
    }

    func testOverflowWhenRestoringUpperLimitFails() {
        let large = Double.greatestFiniteMagnitude / 2
        let options = ControlChartOptions(historicalSigma: large / 2)
        XCTAssertThrowsError(try ControlCharts.individuals([large, large], options: options))
        XCTAssertThrowsError(try ControlCharts.subgroups([large, large], grouping: .size(2), dispersion: .range, options: options))
    }

    func testSubgroupSigmaIgnoresCommonOffsetAndRetainsGaps() throws {
        for offset in [0.0, 1e16, -1e16] {
            let values: [Double?] = [offset, offset + 2, nil, nil, offset + 4, offset + 6]
            let groups = try ControlCharts.groups(values, by: .size(2))
            for pooled in [false, true] {
                let result = try ControlCharts.subgroups(groups, cells: values.count, dispersion: .standardDeviation,
                    options: .init(historicalMean: offset + 4), pooled: pooled, unbiasSigma: false)
                XCTAssertEqual(result.sigma, sqrt(2), accuracy: 1e-12)
                XCTAssertEqual(result.series[0].points[0].limits?.center, offset + 4)
                XCTAssertNil(result.series[0].points[1].value)
                XCTAssertEqual(result.series[1].points.map(\.value), [sqrt(2), nil, sqrt(2)])
                XCTAssertEqual(result.missing, 2)
            }
        }
    }

    func testPublishedIndividualsAndMovingRange() throws {
        let columns = try sample("DetergentpH")
        let result = try ControlCharts.individuals(values("pH", in: columns).numbers,
                                                   options: .init(tests: [1, 2]))
        let charts = result.series
        XCTAssertEqual(charts.map(\.kind), [.individuals, .movingRange])
        XCTAssertEqual(charts[0].signals.map(\.index), [8])
        XCTAssertEqual(charts[0].signals.map(\.tests), [[1]])
        XCTAssertTrue(charts[1].signals.isEmpty)
        XCTAssertNil(charts[1].points[0].value)
        let limits = try XCTUnwrap(charts[0].points.first?.limits)
        XCTAssertEqual(limits.center, 5.985, accuracy: 0.00051)
        XCTAssertEqual(limits.upper, 6.390, accuracy: 0.00051)
        XCTAssertEqual(limits.lower, 5.579, accuracy: 0.00051)
    }

    func testPublishedRangeCharts() throws {
        let columns = try sample("CamshaftLength")
        let identifiers = try values("Subgroup ID", in: columns).values
        for (number, signals) in [[8], [], [2, 14]].enumerated() {
            let result = try ControlCharts.subgroups(values("Machine \(number + 1)", in: columns).numbers,
                grouping: .identifiers(identifiers), dispersion: .range, options: .init(tests: [1, 2, 7]))
            XCTAssertEqual(result.series[0].signals.map(\.index), signals)
            XCTAssertEqual(result.series[0].signals.map(\.tests), signals.map { _ in [1] })
            XCTAssertTrue(result.series[1].signals.isEmpty)
            if number == 0 {
                let limits = try XCTUnwrap(result.series[0].points.first?.limits)
                XCTAssertEqual(limits.center, 600.072, accuracy: 0.00051)
                XCTAssertEqual(limits.upper, 601.641, accuracy: 0.001)
                XCTAssertEqual(limits.lower, 598.503, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(result.series[1].points.first?.limits?.upper), 5.751, accuracy: 0.002)
            }
        }
    }

    func testPublishedStandardDeviationCharts() throws {
        let columns = try sample("CanWeight")
        let result = try ControlCharts.subgroups(values("Weight", in: columns).numbers,
            grouping: .identifiers(values("Subgroup ID", in: columns).values),
            dispersion: .standardDeviation, options: .init(tests: [1, 2, 7]))
        XCTAssertEqual(result.series[0].signals.map(\.index), [3])
        XCTAssertEqual(result.series[0].signals.map(\.tests), [[1]])
        XCTAssertTrue(result.series[1].signals.isEmpty)
        let averages = try XCTUnwrap(result.series[0].points.first?.limits)
        XCTAssertEqual(averages.center, 3.03864, accuracy: 0.0000051)
        XCTAssertEqual(averages.upper, 3.06170, accuracy: 0.0000051)
        XCTAssertEqual(averages.lower, 3.01558, accuracy: 0.0000051)
        let deviations = try XCTUnwrap(result.series[1].points.first?.limits)
        XCTAssertEqual(deviations.center, 0.02364, accuracy: 0.0000051)
        XCTAssertEqual(deviations.upper, 0.04057, accuracy: 0.0000051)
        XCTAssertEqual(deviations.lower, 0.00671, accuracy: 0.0000051)
    }

    func testEachSignalAndInterruptedRuns() throws {
        let examples: [(Int, [Double?])] = [
            (1, [3, 3.1]), (2, Array(repeating: 0.3, count: 9)), (3, [0, 1, 2, 3, 4, 5]),
            (4, (0..<14).map { $0.isMultiple(of: 2) ? 0.2 : 0.4 }), (5, [2.1, 0, 2.2]),
            (6, [1.1, 1.2, 0, 1.3, 1.4]), (7, Array(repeating: 0.3, count: 15)),
            (8, (0..<8).map { $0.isMultiple(of: 2) ? -1.2 : 1.2 })
        ]
        for (rule, values) in examples {
            let options = ControlChartOptions(tests: [rule], historicalMean: 0, historicalSigma: 1)
            let result = try ControlCharts.individuals(values, options: options)
            XCTAssertEqual(result.series[0].signals.map(\.index), [values.count], "Rule \(rule)")
        }
        let missing = try ControlCharts.individuals([0.5, 1, nil, 1, 2, 3], span: 2,
            options: .init(tests: [2, 3], historicalMean: 0, historicalSigma: 1))
        XCTAssertEqual(missing.series[1].points.map(\.value), [nil, 0.5, nil, nil, 1, 1])
        XCTAssertTrue(missing.series[0].signals.isEmpty)
        XCTAssertThrowsError(try ControlCharts.individuals([1, nil, 2]))
    }

    func testSubgroupSizesAndProjectRoundTrip() throws {
        XCTAssertThrowsError(try ControlCharts.subgroups([1], grouping: .size(2), dispersion: .range))
        let data: [Double?] = [1, 2, nil, 10, 11, 13]
        let labels: [Cell] = Array(repeating: .text("A"), count: 3) + Array(repeating: .text("B"), count: 3)
        let result = try ControlCharts.subgroups(data, grouping: .identifiers(labels), dispersion: .range)
        let points = result.series[0].points
        XCTAssertEqual(points.map(\.label), ["A", "B"])
        XCTAssertEqual(points.map(\.size), [2, 3])
        XCTAssertEqual(points[0].limits?.center, 7.4)
        XCTAssertGreaterThan(try XCTUnwrap(points[0].limits?.upper), try XCTUnwrap(points[1].limits?.upper))
        XCTAssertThrowsError(try ControlCharts.subgroups([1, 2, 3],
            grouping: .identifiers([.text("A"), .missing, .text("B")]), dispersion: .range))
        let run = AnalysisRun(title: "X̄–R", worksheet: "Process", inputs: ["value"], metrics: [],
                              controlCharts: result.series)
        let project = SigmaProject(workbook: Workbook(name: "Process", sheets: []), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    private func sample(_ name: String) throws -> [Column] {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_CONTROL_SAMPLES"] else {
            throw XCTSkip("MINITAB_CONTROL_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("\(name).MWX"))
            .sheets[0].columns
    }

    private func values(_ name: String, in columns: [Column]) throws -> Column {
        try XCTUnwrap(columns.first { $0.name == name }, name)
    }
}
