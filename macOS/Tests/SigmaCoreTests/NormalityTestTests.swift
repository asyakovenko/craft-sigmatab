import Foundation
import XCTest
@testable import SigmaCore

final class NormalityTestTests: XCTestCase {
    func testNormalityAndProbabilityPlotRemainStableAtExtremeScales() throws {
        // SciPy 1.18.1: anderson, Pearson correlation of normal scores and kstest.
        let expected: [(NormalityTest.Method, Double)] = [
            (.andersonDarling, 0.14519075589185526),
            (.ryanJoiner, 0.9905707792602658),
            (.kolmogorovSmirnov, 0.12265955970404113)
        ]
        for scale in [1.0, 4e-162, 1e-170, 1e155] {
            let data = [-4.0, -3, -1, 0, 1, 2, 5].map { $0 * scale }
            let column = Column(id: "C1", name: "Value", kind: .numeric, values: data.map(Cell.number))
            for (method, statistic) in expected {
                do {
                    let fit = try NormalityTest.fit(column, method: method, scale: .percent, graphTitle: nil,
                                                    probabilities: [0.5], labelsReferenceValues: true, cancellation: {})
                    XCTAssertEqual(fit.plot.sigma / scale, sqrt(28.0 / 3), accuracy: 1e-12)
                    XCTAssertEqual(fit.plot.test.statistic, statistic, accuracy: 1e-12)
                    XCTAssertEqual(fit.plot.points.map(\.value), data)
                    XCTAssertEqual(try XCTUnwrap(fit.references.first?.value) / scale, 0, accuracy: 1e-12)
                } catch { XCTFail("\(method) at \(scale): \(error)") }
            }
            do {
                let plot = try NormalProbabilityPlot.fit(sorted: data)
                XCTAssertEqual(plot.sigma / scale, sqrt(8), accuracy: 1e-12)
                XCTAssertEqual(plot.test.statistic, expected[0].1, accuracy: 1e-12)
                XCTAssertNotNil(NormalProbabilityPlot.residuals(data))
            } catch { XCTFail("Unadjusted plot at \(scale): \(error)") }
        }
    }

    func testNormalityIsInvariantWhenMeasurementsShiftTogether() throws {
        let data = [0.0, 2, 2, 4, 4, 6, 8, 10]
        for method in NormalityTest.Method.allCases {
            func fit(_ shift: Double) throws -> NormalProbabilityPlot {
                let column = Column(id: "C1", name: "Value", kind: .numeric, values: data.map { .number(shift + $0) })
                return try NormalityTest.fit(column, method: method, scale: .percent, graphTitle: nil,
                                             probabilities: [], labelsReferenceValues: false, cancellation: {}).plot
            }
            let expected = try fit(0)
            for shift in [-1e16, 1e16] {
                let actual = try fit(shift)
                XCTAssertEqual(actual.sigma, expected.sigma, accuracy: 1e-13)
                XCTAssertEqual(actual.test.statistic, expected.test.statistic, accuracy: 1e-13)
                XCTAssertEqual(actual.test.pValue, expected.test.pValue, accuracy: 1e-13)
            }
        }
    }

    func testNativeProbabilityPlotKeepsConfidenceLimits() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D60_D63_ACCEPTANCE/D60-D63-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let raw = try XCTUnwrap(project.runs.compactMap {
            $0.minitabGraphCommand?.members["commands/7/figures/8/figure.json"]
        }.first)
        let figure = try JSONDecoder().decode(MinitabProbabilityPlotDocument.self, from: raw)
        let plot = try XCTUnwrap(figure.Figure.plot)
        XCTAssertEqual(plot.points.map(\.x), project.workbook.sheets[0].columns[0].values.compactMap(\.number))
        let x = try XCTUnwrap(plot.xScale)
        let y = try XCTUnwrap(plot.yScale)
        XCTAssertEqual(x.lower, 10.2535)
        XCTAssertEqual(x.upper, 13.554)
        XCTAssertEqual(x.ticks, [10.5, 11, 11.5, 12, 12.5, 13, 13.5])
        XCTAssertTrue(x.grid && y.grid)
        XCTAssertEqual(y.lower, -2.3263478740043597, accuracy: 1e-12)
        XCTAssertEqual(y.upper, 2.3263478740043593, accuracy: 1e-12)
        XCTAssertEqual(y.ticks.map { Int((GroupedProbabilityPlot.Distribution.normal.probability($0) * 100).rounded()) },
                       [1, 5, 10, 20, 30, 40, 50, 60, 70, 80, 90, 95, 99])
        var invalid = plot
        invalid.xScale = .init(lower: 10, upper: 14, ticks: [11, 10.5], grid: false)
        XCTAssertFalse(invalid.isValid)
        invalid.xScale = nil
        XCTAssertFalse(invalid.isValid)
        invalid.yScale = nil
        XCTAssertTrue(invalid.isValid)
        XCTAssertEqual(plot.fit.count, 229)
        let limits = try XCTUnwrap(plot.limits)
        XCTAssertEqual(limits.lower.count, plot.fit.count)
        XCTAssertEqual(limits.upper.count, plot.fit.count)
        XCTAssertEqual(limits.lower[114].x, 11.592610460455182, accuracy: 1e-12)
        XCTAssertEqual(plot.fit[114].x, 11.766666666666667, accuracy: 1e-12)
        XCTAssertEqual(limits.upper[114].x, 11.940722872878153, accuracy: 1e-12)
        var damaged = plot
        damaged.limits = .init(lower: limits.upper, upper: limits.lower)
        XCTAssertFalse(damaged.isValid)
        damaged.limits = .init(lower: Array(limits.lower.dropLast()), upper: limits.upper)
        XCTAssertFalse(damaged.isValid)
        XCTAssertEqual(try JSONDecoder().decode(type(of: plot), from: JSONEncoder().encode(plot)), plot)
    }

    func testNativeProbabilityProjectRestoresGraph() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D60_D63_ACCEPTANCE/D60-D63-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
        let plot = try XCTUnwrap(graphs.compactMap { $0.probabilityPlots?.first }.first)
        XCTAssertNotNil(plot.limits)
        XCTAssertEqual(plot.yScale?.ticks.count, 13)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        var legacy = project
        let index = try XCTUnwrap(legacy.runs.firstIndex { $0.minitabCommandLines?.first?.hasPrefix("PPLOT ") == true })
        legacy.runs[index].minitabGraphCommand?.previewVersion = 63
        let title = try XCTUnwrap(legacy.runs[index].minitabGraphs?.first?.title)
        legacy.runs[index].minitabGraphs = [MinitabProjectGraph(title: title)]
        XCTAssertTrue(try SigmaProject.decode(legacy.encode()) == project)
    }

    func testAndersonDarlingSmallStatisticsOnLongNormalScoreSeries() throws {
        // Direct defining sum at 45 decimal digits, Blom scores with the final observation shifted.
        for (n, delta, expected) in [(1001, 0.0, 0.001960606380592169),
                                     (10000, 0.0, 0.000281259191669697),
                                     (100000, 1.9, 0.000305089408106713)] {
            var data = (1...n).map { Statistics.normalQuantile((Double($0) - 0.375) / (Double(n) + 0.25)) }
            data[n - 1] += delta
            let test = try NormalProbabilityPlot.evaluate(sorted: data, cancellation: {})
            XCTAssertEqual(test.statistic, expected, accuracy: 1e-12, "n = \(n)")
        }
    }

    func testNormalityCriticalKnotsAndAdjacentValues() {
        for (cuts, levels) in [([0.966, 0.976, 0.981], [0.01, 0.05, 0.1]),
                               ([0.775, 0.819, 0.895, 0.995, 1.035], [0.15, 0.10, 0.05, 0.025, 0.01])] {
            for (cut, level) in zip(cuts, levels) {
                let (p, mark) = NormalityTest.probability(at: cut, critical: cuts, levels: levels)
                XCTAssertEqual(p, level)
                XCTAssertEqual(mark?.rawValue, level == 0.01 ? "<" : nil)
                let increasing = levels[0] == 0.01
                let low = NormalityTest.probability(at: cut.nextDown, critical: cuts, levels: levels)
                let high = NormalityTest.probability(at: cut.nextUp, critical: cuts, levels: levels)
                XCTAssertEqual(low.1?.rawValue, cut == cuts.first ? (increasing ? "<" : ">") : nil)
                XCTAssertEqual(high.1?.rawValue, cut == cuts.last ? (increasing ? ">" : "<") : nil)
                if level == 0.05 {
                    XCTAssertEqual(low.0 < 0.05, increasing)
                    XCTAssertEqual(high.0 < 0.05, !increasing)
                }
            }
        }
    }

    func testRyanJoinerRanksOriginalMeasurementsBeforeStandardizing() throws {
        // Distinct doubles can have identical z scores. Only raw ties share a rank.
        for unit: Double in [0x1p-550, 1, 0x1p510] {
            for sign: Double in [-1, 1] {
                for tied in [false, true] {
                    let x: [Double] = [0, tied ? 0 : 0x1p-65, 8, 44]
                    let column = Column(id: "C1", name: "X", kind: .numeric,
                                        values: x.map { .number(sign * unit * $0) } + [.missing])
                    let sheet = Worksheet(id: 1, name: "Ties", rowCount: 5, columns: [column])
                    let result = try SessionCommands.execute("NORMTEST C1;\nRJTEST;\nSPVALUE C2.",
                        workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                    XCTAssertNil(result.issue)
                    let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
                    let fit = try XCTUnwrap(saved.runs.first?.minitabTables.flatMap(NormalityTest.read))
                    XCTAssertEqual(fit.count, 4)
                    XCTAssertEqual(fit.plot.test.statistic, tied ? 0.9250342181865431 : 0.864897955711865, accuracy: 1e-12)
                    XCTAssertEqual(fit.plot.test.pValue, tied ? 0.1 : 0.04185968670014081, accuracy: 1e-12)
                    XCTAssertEqual(fit.pBound?.rawValue, tied ? ">" : nil)
                    XCTAssertEqual(result.worksheet.columns.last?.values.first?.number, fit.plot.test.pValue)
                }
            }
        }
    }

    func testRyanJoinerCriticalValuesAndStoredBounds() throws {
        // Blom scores (scipy.special.ndtri), upper observation shifted by delta.
        // MtbCore uses the small-sample critical values through n = 50 inclusive.
        let examples: [(Int, Double, Double, String?)] = [
            (3, 0, 0.1, ">"), (10, 2, 0.08597370797, nil), (20, 2, 0.04295499221, nil),
            (49, 1.759, 0.05150128689, nil), (50, 1.758, 0.05132355540, nil),
            (51, 1.757, 0.04957591864, nil),
            (49, 1.8, 0.04658601238, nil), (50, 1.8, 0.04642670736, nil),
            (51, 1.7, 0.06477266924, nil), (600, 0, 0.1, ">"),
            (600, 1.7, 0.07115517074, nil), (600, 1.8, 0.04474190804, nil),
            (600, 4, 0.01, "<"), (1000, 1.8, 0.05347794624, nil),
            (1001, 1.8, 0.04722673889086, nil), (1250, 1.8, 0.04810847241171, nil),
            (2000, 1.8, 0.05088106166280, nil), (5000, 1.9, 0.04107444668630, nil)
        ]
        for (n, delta, expected, bound) in examples {
            var data = (1...n).map { Statistics.normalQuantile((Double($0) - 0.375) / (Double(n) + 0.25)) }
            data[n - 1] += delta
            let column = Column(id: "C1", name: "X", kind: .numeric, values: data.map(Cell.number) + [.missing])
            let sheet = Worksheet(id: 1, name: "RJ", rowCount: n + 1, columns: [column])
            let result = try SessionCommands.execute("NORMTEST C1;\nRJTEST;\nSPVALUE C2.",
                workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let fit = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(NormalityTest.read))
            XCTAssertEqual(fit.count, n)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            XCTAssertEqual(tables[0].rows[0][1].text, n > 1000 ? "RJ · пороги Craft 1" : "RJ")
            XCTAssertEqual(fit.tables, tables)
            if n == 1001 {
                var old = tables
                var rows = old[0].rows
                rows[0][1] = .text("RJ")
                old[0] = .init(section: old[0].section, title: old[0].title, headers: old[0].headers, rows: rows)
                XCTAssertEqual(NormalityTest.read(old)?.tables, old)
            }
            XCTAssertEqual(fit.pBound?.rawValue, bound, "n = \(n)")
            XCTAssertEqual(fit.plot.test.pValue, expected, accuracy: 1e-10, "n = \(n)")
            XCTAssertEqual(result.worksheet.columns.last?.values.first?.number, fit.plot.test.pValue)
        }
    }

    func testPublishedFatContentMethodsAndProjectRoundTrip() throws {
        let values = [15.2, 12.4, 15.4, 16.5, 15.9, 17.1, 16.9, 14.3, 19.1, 18.2,
                      18.5, 16.3, 20, 19.2, 12.3, 12.8, 17.9, 16.3, 18.7, 16.2]
        let sheet = Worksheet(id: 1, name: "FatContent", rowCount: values.count + 1, columns: [
            Column(id: "C1", name: "Percent Fat", kind: .numeric, values: values.map(Cell.number) + [.missing])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = [
            ("NORMTEST C1;\nSPVALUE C2;\nTITLE \"Fat Content\";\nPTILES 25 50 75;\nDVALUE.", 0.33932249302216, 0.46311974161432, ""),
            ("NORMTEST C1;\nRJTEST.", 0.97978982365431, 0.1, ">"),
            ("NORMTEST C1;\nKSTEST;\nPROBABILITY.", 0.10416824098227, 0.15, ">")
        ]
        for (command, statistic, p, qualifier) in commands {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let row = try XCTUnwrap(report.minitabTables?.first?.rows.first)
            let normality = try XCTUnwrap(report.minitabTables.flatMap(NormalityTest.read))
            XCTAssertEqual(normality.plot.points.count, 20)
            XCTAssertEqual(row[2], .number(20))
            XCTAssertEqual(try XCTUnwrap(row[3].number), 16.46, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(row[5].number), statistic, accuracy: 1e-10)
            if qualifier.isEmpty {
                XCTAssertEqual(try XCTUnwrap(row[6].number), p, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.last?.values.first?.number), p, accuracy: 1e-10)
                XCTAssertEqual(report.minitabTables?.last?.rows.map { $0.first?.number }, [0.25, 0.5, 0.75])
                XCTAssertEqual(normality.graphTitle, "Fat Content")
                XCTAssertTrue(normality.labelsReferenceValues)
            } else {
                XCTAssertEqual(row[6], .text(qualifier + String(p)))
            }
            let native = SigmaProject(workbook: result.workbook, runs: result.reports)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.first?.inputs, ["Percent Fat"])
            XCTAssertEqual(reopened.runs.first?.minitabTables, report.minitabTables)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(NormalityTest.read), normality)
            XCTAssertEqual(try SigmaProject.decode(native.encode()).runs.first?.minitabTables, report.minitabTables)
        }
    }
}
