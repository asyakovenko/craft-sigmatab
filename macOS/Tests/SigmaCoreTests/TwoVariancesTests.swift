import Foundation
import XCTest
@testable import SigmaCore

final class TwoVariancesTests: XCTestCase {
    func testFBoundaryKeepsEqualityAndStrictIntervalExclusion() throws {
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        // F(2, 2) has upper tail 1 / (1 + x).
        for (alt, value) in [(0, 39.0), (1, 19.0), (-1, 19.0)] {
            for x in [value.nextDown, value, value.nextUp] {
                let args = alt < 0 ? "3 1 3 \(x)" : "3 \(x) 3 1"
                let command = "TWOVARIANCES \(args);\nALTERNATIVE \(alt);\nUSEF."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                XCTAssertNil(result.issue, command)
                let tables = try XCTUnwrap(result.reports.first?.minitabTables)
                let p = try XCTUnwrap(tables.first { $0.title == "Проверка гипотезы" }?.rows.first?[4].number)
                let row = try XCTUnwrap(tables.first { $0.title == "Доверительный интервал для отношения" }?.rows.first)
                let limit = try XCTUnwrap(row[alt < 0 ? 3 : 2].number)
                XCTAssertEqual(p < 0.05, x > value, command)
                XCTAssertEqual(alt < 0 ? limit < 1 : limit > 1, x > value, command)
                if x == value {
                    XCTAssertEqual(p, 0.05, command)
                    XCTAssertEqual(limit, 1, command)
                }
            }
        }
    }

    func testFBoundaryKeepsExactDeviationHypothesisAcrossUnits() throws {
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 0, columns: [])
        let options = TwoVariances.Options(standardDeviation: true,
            hypothesis: .init(value: 1.2, usesStandardDeviation: true), alpha: Decimal(4) / 10, useF: true)
        for unit in [0x1p-600, 1.0, 0x1p600] {
            let a = try OneVariance.Sample(label: "X", values: [-2.4 * unit, 2.4 * unit, 0])
            let b = try OneVariance.Sample(label: "Y", values: [-unit, unit, 0])
            let report = try TwoVariances.report(a, b, options: options, sheet: sheet,
                                                 columns: [], valueAxis: "", command: [])
            let tables = try XCTUnwrap(report.minitabTables)
            XCTAssertEqual(tables.first { $0.title == "Проверка гипотезы" }?.rows.first?[4].number, 0.4)
            XCTAssertEqual(tables.first { $0.title == "Доверительный интервал для отношения" }?.rows.first?[2].number, 1.2)
        }
    }

    func testFBoundarySupportsCancellationAndTranslatedInputs() throws {
        for origin in [0.0, 0x1p51, -0x1p51] {
            let a = try OneVariance.Sample(label: "X", values: [origin - 3, origin, origin + 3])
            let b = try OneVariance.Sample(label: "Y", values: [origin - 1, origin, origin + 1])
            let options = TwoVariances.Options(alpha: Decimal(2) / 10, useF: true)
            let result = try TwoVariances.fTest(a, b, ratio: a.varianceRatio(to: b), options: options, cancellation: {})
            XCTAssertEqual(result.statistic, 9)
            XCTAssertEqual(result.p, 0.2)
            XCTAssertEqual(result.lower, 1)
            var calls = 0
            XCTAssertThrowsError(try TwoVariances.fTest(a, b, ratio: 9, options: options) {
                calls += 1
                if calls == 2 { throw CancellationError() }
            }) { XCTAssertTrue($0 is CancellationError) }
        }
    }

    func testFBoundaryResolvesVerySmallTail() throws {
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 0, columns: [])
        let command = "TWOVARIANCES 3 2E26 2 1;\nCONF 99.99999999999;\nUSEF."
        let result = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        // 2 / sqrt(1 + 2F) falls strictly below alpha.
        XCTAssertEqual(tables.first { $0.title == "Проверка гипотезы" }?.rows.first?[4].number, (1e-13).nextDown)
        XCTAssertEqual(tables.first { $0.title == "Доверительный интервал для отношения" }?.rows.first?[2].number, (1.0).nextUp)
    }

    func testLeveneRetainsSquareRootCorrectionForSubnormalVarianceHypothesis() throws {
        for unit in [1.0, 0x1p-537] {
            let first = try OneVariance.Sample(label: "X", values: [-1, 3, 3].flatMap { i -> [Double] in
                let t = (sqrt(2.0) + Double(i) * Double.ulpOfOne) * unit
                return [t, -t]
            })
            let second = try OneVariance.Sample(label: "Y", values: [1, -1, 1, -1, 1, -1])
            let null = OneVariance.Hypothesis(value: 2 * unit * unit, usesStandardDeviation: false)
            let report = try TwoVariances.report(first, second, options: .init(standardDeviation: true, hypothesis: null, plots: [.summary]),
                                                 sheet: .init(id: 1, name: "Probe", rowCount: 0, columns: []),
                                                 columns: [], valueAxis: "", command: [])
            let result = report.twoVarianceSummary?.ratios.first { $0.label == "Левен" }
            XCTAssertEqual(try XCTUnwrap(result?.p), 0.03184170588146283, accuracy: 1e-13)
        }
    }

    func testSmallestInputUnitDoesNotChangeVarianceTestDecisions() throws {
        for unit in [1.0, Double.leastNonzeroMagnitude] {
            for useF in [false, true] {
                let x: [Double] = useF ? [1, 1, 2, 4, 5, 5, 7, 7] : [1, 1, 2, 3, 4, 4, 5, 7]
                let y: [Double] = useF ? [2, 3, 4, 5, 9, 11, 13, 14] : [0, 3, 4, 4, 7, 9, 11, 15]
                let first = try OneVariance.Sample(label: "X", values: x.map { $0 * unit })
                let second = try OneVariance.Sample(label: "Y", values: y.map { $0 * unit })
                let report = try TwoVariances.report(first, second, options: .init(useF: useF),
                                                     sheet: .init(id: 1, name: "Probe", rowCount: 0, columns: []),
                                                     columns: [], valueAxis: "", command: [])
                let tests = try XCTUnwrap(report.minitabTables?.first { $0.title == "Проверка гипотезы" })
                let expected = useF ? [0.10493280518079806] : [0.0688650678048135, 0.05509622113274614]
                XCTAssertEqual(tests.rows.count, expected.count)
                for (row, p) in zip(tests.rows, expected) {
                    XCTAssertEqual(try XCTUnwrap(row[4].number), p, accuracy: 1e-12)
                }
            }
        }
    }

    func testLeveneContrastDoesNotRoundAwayTinyDifferencesAroundHypothesis() throws {
        // Symmetric samples have median zero. After subtracting the null and dividing
        // by ulp(1), the pooled t test compares the duplicated offsets with six zeros.
        for (h, offsets, p) in [(1.5, [0, 2, 4], 0.02088241086532862),
                                (1.25, [-4, 14, 14], 0.06122879567016655),
                                (1.5, [0, 2, 5], 0.029405126406446987)] {
            let first = try OneVariance.Sample(label: "X", values: offsets.flatMap { i -> [Double] in
                let value = h + Double(i) * Double.ulpOfOne
                return [value, -value]
            })
            let second = try OneVariance.Sample(label: "Y", values: [1, -1, 1, -1, 1, -1])
            for sd in [true, false] {
                let null = OneVariance.Hypothesis(value: sd ? h : h * h, usesStandardDeviation: sd)
                let report = try TwoVariances.report(first, second, options: .init(hypothesis: null, plots: [.summary]),
                                                     sheet: .init(id: 1, name: "Probe", rowCount: 0, columns: []),
                                                     columns: [], valueAxis: "", command: [])
                let result = report.twoVarianceSummary?.ratios.first { $0.label == "Левен" }
                XCTAssertEqual(try XCTUnwrap(result?.p), p, accuracy: 1e-13)
            }
        }
    }

    func testSeparateUnitsKeepRatioIntervalsAndLeveneDecisionAfterReopening() throws {
        // Scale the hypothesis with the observations. The SD ratio fits in Double even
        // when its square does not. Levene uses a pooled t on median deviations.
        let data = [[0, 2, 4, 6, 8, 10, 12, 14], [0, 1, 1, 2, 3, 5, 8, 10]]
        for power in [0, -300, 300] {
            let unit = Double(sign: .plus, exponent: power, significand: 1)
            let scale = unit * unit
            let columns = data.enumerated().map { i, values in
                Column(id: "C\(i + 1)", name: i == 0 ? "A" : "B", kind: .numeric,
                       values: values.map { .number(Double($0) * (i == 0 ? unit : 1 / unit)) })
            }
            let sheet = Worksheet(id: 1, name: "Separate units", rowCount: 8, columns: columns)
            let book = Workbook(name: sheet.name, sheets: [sheet])
            for method in ["", "USEF;\n"] {
                let command = "TWOVARIANCES C1 C2;\nSTDEV;\nSTEST \(0.7 * scale);\n\(method)GINTERVAL."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                XCTAssertNil(result.issue)
                let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: result.reports).encode())
                let report = try XCTUnwrap(saved.runs.first)
                let summary = try XCTUnwrap(report.twoVarianceSummary)
                let table = try XCTUnwrap(report.minitabTables?.first { $0.title == "Доверительный интервал для отношения" })
                XCTAssertEqual(summary.ratios.count, method.isEmpty ? 2 : 1)
                for (i, ratio) in summary.ratios.enumerated() {
                    let limits: (Double, Double)
                    switch ratio.label {
                    case "Левен":
                        limits = (0.6559346131367029, 4.8589551521035235)
                        XCTAssertEqual(try XCTUnwrap(ratio.p), 0.0673367529855208, accuracy: 1e-12)
                    case "Бонетт": limits = (0.6530489502617952, 4.48158221449058)
                    case "F-тест": limits = (0.6062898449714319, 3.028362736072227)
                    default: return XCTFail(ratio.label)
                    }
                    XCTAssertEqual(ratio.estimate / scale, 1.3550149717883164, accuracy: 1e-13)
                    XCTAssertEqual(try XCTUnwrap(ratio.lower) / scale, limits.0, accuracy: 1e-11)
                    XCTAssertEqual(try XCTUnwrap(ratio.upper) / scale, limits.1, accuracy: 1e-11)
                    XCTAssertEqual(table.rows[i][1].number, ratio.estimate)
                    XCTAssertEqual(table.rows[i][2].number, ratio.lower)
                    XCTAssertEqual(table.rows[i][3].number, ratio.upper)
                }
            }
        }
    }

    func testLeveneIntervalAndSummaryRemainInvariantUnderChangesOfUnits() throws {
        // SciPy 1.18.1, median-centred Levene. Invert the equal-variance t test
        // on the two samples of absolute deviations for each 95% endpoint.
        for scale in [1.0, 1e-100, 1e100] {
            let data: [[Double]] = [[0, 2, 4, 6, 8, 10, 12, 14], [0, 1, 1, 2, 3, 5, 8, 10]]
            let columns = data.enumerated().map { i, values in
                Column(id: "C\(i + 1)", name: i == 0 ? "A" : "B", kind: .numeric,
                       values: values.map { .number($0 * scale) })
            }
            let sheet = Worksheet(id: 1, name: "Units", rowCount: 8, columns: columns)
            let result = try SessionCommands.execute("TWOVARIANCES C1 C2;\nSTDEV;\nGINTERVAL.",
                                                     workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let ratio = try XCTUnwrap(report.twoVarianceSummary?.ratios.first { $0.label == "Левен" })
            XCTAssertEqual(try XCTUnwrap(ratio.p), 0.32335407172686026, accuracy: 1e-11)
            XCTAssertEqual(try XCTUnwrap(ratio.lower), 0.6559346131367029, accuracy: 1e-11, "\(scale)")
            XCTAssertEqual(try XCTUnwrap(ratio.upper), 4.8589551521035235, accuracy: 1e-11, "\(scale)")
            let intervals = try XCTUnwrap(report.minitabTables?.first { $0.title == "Доверительный интервал для отношения" })
            let row = try XCTUnwrap(intervals.rows.first { $0.first == .text("Левен") })
            XCTAssertEqual(row[2].number, ratio.lower)
            XCTAssertEqual(row[3].number, ratio.upper)
        }
    }

    func testLeveneKeepsRepresentableLargeStatisticsAndTinyTails() throws {
        for u in [0x1p-150, 0x1p-400] {
            let d = 0x1p-60
            let columns = [Column(id: "C1", name: "X", kind: .numeric, values: [-u, 0, 1, 1].map(Cell.number)),
                           Column(id: "C2", name: "Y", kind: .numeric, values: [-d, -d, 1, 1].map(Cell.number))]
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
            for test in ["STEST", "VTEST"] {
                let cmd = "TWOVARIANCES C1 C2;\n\(test) 1."
                let result = try SessionCommands.execute(cmd, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                let table = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.headers.last == "p-value" })
                let row = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") })
                let expected = 1 - 2*d/u
                XCTAssertEqual(try XCTUnwrap(row[1].number) / (expected * expected), 1, accuracy: 1e-12)
                if u == 0x1p-150 {
                    XCTAssertEqual(try XCTUnwrap(row[4].number) / 2.930394835746929e-163, 1, accuracy: 1e-10)
                }
            }
        }
    }

    func testLeveneSubtractsWeightedGapsBeforeRoundingVarianceRoot() throws {
        for (u, boundary) in [(0x1p-73, 6.835821560804621e-17), (0x1p-77, 6.835809464108341e-17)] {
            for d in [boundary, boundary.nextUp] {
                let columns = [Column(id: "C1", name: "X", kind: .numeric, values: [-u, 0, sqrt(2), sqrt(2)].map(Cell.number)),
                               Column(id: "C2", name: "Y", kind: .numeric, values: [-d, -d, 1, 1].map(Cell.number))]
                let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
                let result = try SessionCommands.execute("TWOVARIANCES C1 C2;\nVTEST 2.",
                                                         workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                let table = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.headers.last == "p-value" })
                let row = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") })
                let p = try XCTUnwrap(row[4].number)
                XCTAssertEqual(p < 0.05, d > boundary)
            }
        }
    }

    func testLeveneDecisionRetainsVarianceRatioAndAlternative() throws {
        for (alternative, boundary) in [(0, 2.091834642046394), (-1, 1.7555555450658107), (1, 0.5696202565681355)] {
            for y in [boundary, alternative == 1 ? boundary.nextDown : boundary.nextUp] {
                for h in [2.0, 2 * Double.leastNonzeroMagnitude] {
                    let columns = [sqrt(h), y].enumerated().map { i, t in
                        Column(id: "C\(i + 1)", name: "Group \(i + 1)", kind: .numeric,
                               values: [-t, t, -2*t, 2*t].map(Cell.number))
                    }
                    let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
                    let cmd = "TWOVARIANCES C1 C2;\nVTEST \(h);\nALTERNATIVE \(alternative)."
                    let result = try SessionCommands.execute(cmd, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                    XCTAssertNil(result.issue)
                    let tables = try XCTUnwrap(result.reports.last?.minitabTables)
                    let level = try XCTUnwrap(tables.first { $0.headers.last == "α" }?.rows.first?.last?.number)
                    let tests = try XCTUnwrap(tables.first { $0.headers.last == "p-value" })
                    let p = try XCTUnwrap(tests.rows.first { $0.first == .text("Левен") }?.last?.number)
                    XCTAssertEqual(level, 0.05)
                    XCTAssertEqual(p < level, y != boundary)
                    XCTAssertEqual(p, 0.05, accuracy: 1e-16)
                }
            }
        }
    }

    func testPlotsUseBothSamplesAndSurviveProjectExchange() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = """
            TWOVARIANCES 'Rating' 'Hospital';
              STACKED;
              STDEV;
              NODEFAULT;
              GINTERVAL;
              GHISTOGRAM;
              GINDPLOT.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.minitabTables?.count, 2)
        let summary = try XCTUnwrap(report.twoVarianceSummary)
        XCTAssertEqual(summary.samples.map(\.label), ["A", "B"])
        XCTAssertEqual(summary.ratios.map(\.label), ["Бонетт", "Левен"])
        XCTAssertEqual(try XCTUnwrap(summary.ratios.first?.lower), 0.37247022750186387, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.ratios.last?.p), 0.21411116901496924, accuracy: 1e-9)
        let graphs = try XCTUnwrap(report.minitabGraphs)
        let histogram = try XCTUnwrap(graphs.compactMap(\.histograms).flatMap { $0 }.first)
        XCTAssertEqual(histogram.panels.map(\.label), ["A", "B"])
        XCTAssertEqual(histogram.panels[0].bins.map(\.lower), histogram.panels[1].bins.map(\.lower))
        XCTAssertEqual(histogram.panels.map { $0.bins.map(\.count).reduce(0, +) }, [20, 20])
        let groups = try XCTUnwrap(graphs.compactMap(\.individualValuePlots).first?.first?.panels.first?.groups)
        XCTAssertEqual(groups.map { $0.values.count }, [20, 20])
        XCTAssertEqual(groups.first?.values.first, 81)
        XCTAssertEqual(graphs.compactMap(\.boxplots).first?.first?.panels.first?.groups.map(\.label), ["A", "B"])

        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.twoVarianceSummary, summary)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        let restored = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(restored.twoVarianceSummary, summary)
        let intervals = try XCTUnwrap(restored.minitabGraphs).flatMap { $0.individualValuePlots ?? [] }
            .filter { $0.showsIndividualSymbols == false }
        XCTAssertEqual(intervals.count, 2)
        XCTAssertEqual(intervals.first?.reference, 1)
        for (plot, expected) in zip(intervals, [summary.ratios, summary.samples]) {
            let rows = try XCTUnwrap(plot.panels.first?.groups)
            XCTAssertEqual(rows.map(\.label), expected.map(\.label))
            XCTAssertEqual(rows.map(\.mean), expected.map { Optional($0.estimate) })
            XCTAssertEqual(rows.map { $0.confidenceInterval?.lower }, expected.map(\.lower))
            XCTAssertEqual(rows.map { $0.confidenceInterval?.upper }, expected.map(\.upper))
            XCTAssertEqual(rows.map { $0.confidenceInterval?.level }, expected.map { _ in Optional(0.95) })
        }
        XCTAssertEqual(restored.minitabGraphs?.compactMap(\.histograms).flatMap { $0 }.flatMap(\.panels).map(\.bins),
                       histogram.panels.map(\.bins))
        XCTAssertEqual(restored.minitabGraphs?.flatMap { $0.individualValuePlots ?? [] }
            .first(where: { $0.showsIndividualSymbols != false })?.panels.first?.groups, groups)
        func boxGeometry(_ graphs: [MinitabProjectGraph]) -> [[Double]] {
            graphs.flatMap { $0.boxplots ?? [] }.flatMap(\.panels).flatMap(\.groups).compactMap(\.summary).map { box in
                [box.low, box.lowerQuartile, box.median, box.upperQuartile, box.high] + box.outliers.sorted()
            }
        }
        XCTAssertEqual(boxGeometry(try XCTUnwrap(restored.minitabGraphs)), boxGeometry(graphs))
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertNoThrow(try MinitabProjectWriting.encode(reopened))
    }

    func testPublishedHospitalWithBonettAndLeveneAndProjectRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let bytes = try Data(contentsOf: source)
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nSTDEV.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[1] }, [.number(20), .number(20)])
        XCTAssertEqual(try XCTUnwrap(tables[0].rows[0][4].number), 5.893082359056654, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[0].rows[1][5].number), 19.70933207416674, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), 0.6582409221864715, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 0.37247022750186387, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][3].number), 1.214985556093331, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[1][2].number), 0.3777933980238707, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[1][3].number), 1.29619362177113, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.1484651042219438, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][4].number), 0.21411116901496924, accuracy: 1e-9)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testSummaryScaleOneSidedAndNamedSamples() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "TWOVARIANCES 8 5 12 1;\nVTEST 4;\nCONFIDENCE 90;\nALTERNATIVE 1;\nSNAMES 'First' 'Second'.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[0] }, [.text("First"), .text("Second")])
        XCTAssertEqual(tables[1].rows[0][1], .number(5))
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 2.1353234077475682, accuracy: 1e-10)
        XCTAssertEqual(tables[1].rows[0][3], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][1].number), 1.25, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.3553487829397519, accuracy: 1e-12)
        let bad = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nVTEST 4;\nSTEST 2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
        let summary = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nNODEFAULT;\nGINTERVAL.",
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(summary.issue)
        XCTAssertEqual(summary.reports.first?.twoVarianceSummary?.ratios.first?.estimate, 5)
        let invalidGraph = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nGHISTOGRAM.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalidGraph.issue)
    }

    func testOneSidedVarianceIntervalExportKeepsOnlyFiniteEndpoints() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "TWOVARIANCES 8 5 12 1;\nVTEST 4;\nCONFIDENCE 90;\nALTERNATIVE 1;\nNODEFAULT;\nGINTERVAL.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let data = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let graphs = try XCTUnwrap(reopened.runs.first?.minitabGraphs)
        let plot = try XCTUnwrap(graphs.first?.individualValuePlots?.first)
        XCTAssertEqual(plot.showsIndividualSymbols, false)
        XCTAssertEqual(plot.reference, 4)
        let interval = try XCTUnwrap(plot.panels.first?.groups.first?.confidenceInterval)
        XCTAssertEqual(try XCTUnwrap(interval.lower), 2.1353234077475682, accuracy: 1e-10)
        XCTAssertNil(interval.upper)
        XCTAssertEqual(interval.level, 0.9)
        XCTAssertEqual(graphs.count, 2)
    }

    func testUnequalSamplesUseInvertedBonettTest() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let original = try WorkbookReading.read(source)
        let columns = try XCTUnwrap(original.sheets.first?.columns)
        let pairs = Array(zip(columns[0].values, columns[1].values))
        let a = Array(pairs.filter { $0.1 == .text("A") }.map { $0.0 }.dropLast(4))
        let b = pairs.filter { $0.1 == .text("B") }.map { $0.0 }
        let sheet = Worksheet(id: 1, name: "Unbalanced", rowCount: 20, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: a + Array(repeating: .missing, count: 4)),
            Column(id: "C2", name: "B", kind: .numeric, values: b)
        ])
        let result = try SessionCommands.execute("TWOVARIANCES C1 C2;\nSTEST 0.8.",
                                                 workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[1] }, [.number(16), .number(20)])
        XCTAssertEqual(tables[2].rows[0][1], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.6505491408890252, accuracy: 1e-9)
    }
}
