import XCTest
@testable import SigmaCore

final class CapabilitySixpackTests: XCTestCase {
    func testSixpackBoxCoxKeepsCloseReadingsForSignalsAndSpread() throws {
        for (x, power) in [(1e-12, 0.0), (1.0, 0.5), (10.0, 0.0), (1e12, 0.0), (1e12, 0.5), (1e12, 1.0)] {
            for size in [1, 3] {
                let offsets = size == 1 ? [-1, 0, 1, 0, -1, 0, 1, 0, -1, 0, 1, 8] : [-1, 0, 1, -1, 0, 1, -1, 0, 1, 5, 6, 7]
                let values = offsets.map { x + Double($0) * x.ulp }
                let column = Column(id: "C1", name: "Readings", kind: .numeric, values: values.map(Cell.number))
                let sheet = Worksheet(id: 1, name: "BoxCox", rowCount: values.count, columns: [column])
                let output = try SessionCommands.execute("""
                    SIXPACK C1 \(size);
                      LSPEC \(x - 20 * x.ulp);
                      USPEC \(x + 20 * x.ulp);
                      BOXCOX \(power);
                      \(size == 1 ? "AMR;\n  CCAMR" : "POOLED;\n  CCSPOOLED");
                      TEST 1.
                    """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                let detail = "x=\(x), λ=\(power), size=\(size)"
                XCTAssertNil(output.issue, detail)
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let restored = try SigmaProject.decode(project.encode())
                XCTAssertEqual(restored, project)
                let fit = try XCTUnwrap(restored.runs.first?.normalCapability)
                let diagnostics = try XCTUnwrap(fit.sixpack)
                let location = try XCTUnwrap(diagnostics.charts.first)
                let spread = try XCTUnwrap(diagnostics.charts.last)
                XCTAssertEqual(location.signals.map(\.index), size == 1 ? [12] : [4], detail)
                XCTAssertEqual(spread.signals.map(\.index), size == 1 ? [12] : [], detail)
                // Across a few ULPs the derivative predicts the range to better than 1e-12.
                let step = x.ulp * (power == 0 ? 1 / x : power * pow(x, power - 1))
                let first = try XCTUnwrap(spread.points.first { $0.value != nil })
                XCTAssertEqual(try XCTUnwrap(first.value) / step, size == 1 ? 1 : 2, accuracy: 1e-12, detail)
                let sigma = try XCTUnwrap(fit.within?.sigma)
                XCTAssertEqual(try XCTUnwrap(first.limits?.center) / sigma,
                               size == 1 ? 1.128 : 1.693, accuracy: 1e-12, detail)
                // Anderson–Darling on the unrounded offsets, using the sample standard deviation.
                XCTAssertEqual(diagnostics.probability.test.statistic,
                               size == 1 ? 1.892780684036147 : 1.1073320296387834, accuracy: 1e-12, detail)
                let center = TimeSeriesBoxCox.transforms(x, lambda: power)
                XCTAssertEqual(diagnostics.probability.mean, center, accuracy: 2 * step + center.ulp, detail)
                XCTAssertEqual(try XCTUnwrap(location.points.first?.value), center, accuracy: 2 * step + center.ulp, detail)
                XCTAssertEqual(diagnostics.recent?.last?.values,
                               values.suffix(size).map { TimeSeriesBoxCox.transforms($0, lambda: power) }, detail)
            }
        }
    }

    func testBetweenWithinSixpackPreservesLogDifferencesWhenDisplayValuesCoincide() throws {
        let x = 1e-12
        let offsets = [-1, 0, 1, -1, 0, 1, -1, 0, 1, 5, 6, 7]
        let column = Column(id: "C1", name: "Readings", kind: .numeric,
                            values: offsets.map { .number(x + Double($0) * x.ulp) })
        let sheet = Worksheet(id: 1, name: "BetweenWithin", rowCount: offsets.count, columns: [column])
        let output = try SessionCommands.execute("""
            BWSIXPAC C1 3;
              LSPEC \(0.75 * x);
              USPEC \(1.25 * x);
              BOXCOX 0;
              POOLED;
              CCSPOOLED;
              TEST 1.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(output.issue)
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        let saved = try SigmaProject.decode(project.encode())
        let plot = try XCTUnwrap(saved.runs.first?.normalCapability?.sixpack)
        XCTAssertEqual(plot.charts.map(\.kind), [.individuals, .movingRange, .range])
        let step = x.ulp / x
        XCTAssertEqual(try XCTUnwrap(plot.charts[0].points.first?.value), log(x), accuracy: log(x).ulp)
        XCTAssertEqual(try XCTUnwrap(plot.charts[1].points.last?.value) / step, 6, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(plot.charts[2].points.first?.value) / step, 2, accuracy: 1e-12)
        XCTAssertEqual(plot.probability.test.statistic, 1.1073320296387834, accuracy: 1e-12)
    }

    func testSixpackMeasuresSpreadLocallyInSeparatedClusters() throws {
        for (x, power) in [(1e12, 0.0), (1.0, 0.5), (10.0, -1.0), (10.0, 2.0)] {
            let origins = [x, 2 * x, x, 2 * x]
            let data = origins.flatMap { [$0 - $0.ulp, $0, $0 + $0.ulp] }
            let column = Column(id: "C1", name: "Readings", kind: .numeric, values: data.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Clusters", rowCount: data.count, columns: [column])
            let workbook = Workbook(name: sheet.name, sheets: [sheet])
            let steps = origins.map { a in
                a.ulp * (power == 0 ? 1 / a : abs(power) * pow(a, power - 1))
            }
            // The pooled sample SD of four triplets is the RMS of their steps.
            let sigma = hypot(steps[0], steps[1]) / sqrt(2) / (35 * sqrt(Double.pi) / 64)
            for size in [1, 3] {
                let output = try SessionCommands.execute("""
                    SIXPACK C1 \(size);
                      LSPEC \(0.75 * x);
                      USPEC \(2.25 * x);
                      BOXCOX \(power);
                      \(size == 1 ? "MMR;\n  CCMMR" : "POOLED;\n  CCSPOOLED");
                      TEST 1.
                    """, workbook: workbook, sheetID: 1)
                let detail = "x=\(x), λ=\(power), size=\(size)"
                XCTAssertNil(output.issue, detail)
                guard output.issue == nil else { continue }
                let fit = try XCTUnwrap(output.reports.first?.normalCapability)
                let spread = try XCTUnwrap(fit.sixpack?.charts.last)
                if size == 1 {
                    XCTAssertEqual(spread.signals.map(\.index), [4, 7, 10], detail)
                    for i in steps.indices {
                        XCTAssertEqual(try XCTUnwrap(spread.points[3 * i + 1].value) / steps[i], 1, accuracy: 1e-12, detail)
                    }
                } else {
                    XCTAssertEqual(try XCTUnwrap(fit.within?.sigma) / sigma, 1, accuracy: 1e-12, detail)
                    XCTAssertEqual(try XCTUnwrap(spread.points.first?.limits?.center) / sigma, 1.693, accuracy: 1e-12, detail)
                    for i in steps.indices {
                        XCTAssertEqual(try XCTUnwrap(spread.points[i].value) / steps[i], 2, accuracy: 1e-12, detail)
                    }
                }
            }
        }
    }

    func testMovingRangesUseOneReadingPerLabelAndKeepEmptyGroups() throws {
        let v = Column(id: "C1", name: "Value", kind: .numeric,
                       values: [.number(2), .number(4), .missing, .number(16), .number(32), .missing, .number(64), .number(128)])
        let ids = Column(id: "C2", name: "Lot", kind: .numeric, values: [1, 2, 2, 3, 4, 5, 6, 7].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Lot", rowCount: 8, columns: [v, ids])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        // The extra missing cell in lot 2 does not split a moving range. Empty lot 5 does.
        for logScale in [false, true] {
            let settings = " C1 C2;\nLSPEC 1;\nUSPEC 256;\nAMR" + (logScale ? ";\nBOXCOX 0." : ".")
            let expected = logScale ? [1.0, 2, 1, 1].map { $0 * log(2.0) } : [2, 12, 16, 64]
            let sigma = expected.reduce(0, +) / 4 / 1.128
            let result = try SessionCommands.execute("CAPA" + settings, workbook: workbook, sheetID: 1)
            let fit = try XCTUnwrap(result.reports.first?.normalCapability)
            XCTAssertEqual(fit.missing, 2)
            let actual = try XCTUnwrap(fit.within?.sigma)
            XCTAssertEqual(actual, sigma, accuracy: 1e-12)
            let charts = try SessionCommands.execute("SIXPACK" + settings, workbook: workbook, sheetID: 1)
            let saved = try SigmaProject.decode(SigmaProject(workbook: charts.workbook, runs: charts.reports).encode())
            let mr = try XCTUnwrap(saved.runs.first?.normalCapability?.sixpack?.charts.last)
            XCTAssertEqual(mr.points.count, 7)
            let observed = mr.points.filter { $0.value != nil }
            XCTAssertEqual(observed.map(\.index), [2, 3, 4, 7])
            for (point, range) in zip(observed, expected) {
                XCTAssertEqual(try XCTUnwrap(point.value), range, accuracy: 1e-12)
            }
        }
    }

    func testSixpackSignalsBeforeRoundingToWorksheetUnits() throws {
        for origin in [0.0, 0x1p53, -0x1p53] {
            for size in [1, 4] {
                let means: [Double] = [4, -4, 0, 2, -2, 0, 2, -2, 4, -4, 0, 2, -2, 0, 2, -2]
                let values = means.flatMap { v -> [Double] in
                    let x = origin + v
                    return size == 1 ? [x] : [x-2, x, x, x+2]
                }
                let column = Column(id: "C1", name: "Readings", kind: .numeric, values: values.map(Cell.number))
                let sheet = Worksheet(id: 1, name: "Signals", rowCount: values.count, columns: [column])
                let output = try SessionCommands.execute("""
                    SIXPACK C1 \(size);
                      LSPEC \(origin-12);
                      USPEC \(origin+12);
                      MU \(origin);
                      SIGMA \(size == 1 ? 1 : 2);
                      TEST 1.
                    """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(output.issue)
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let restored = try SigmaProject.decode(project.encode())
                XCTAssertEqual(restored, project)
                let fit = try XCTUnwrap(restored.runs.first?.normalCapability)
                let chart = try XCTUnwrap(fit.sixpack?.charts.first)
                XCTAssertEqual(chart.points.compactMap(\.value), means.map { origin + $0 })
                XCTAssertEqual(chart.signals.map(\.index), [1, 2, 9, 10])
                XCTAssertEqual(chart.points.first?.limits?.center, origin)
            }
        }
    }

    func testSixpackSChartKeepsSubgroupDeviationInWorksheetUnits() throws {
        for scale in [1.0, 0x1p-560, 0x1p510, 0x1p1018] {
            let columns = (-4...4).map { i in
                Column(id: "C\(i + 5)", name: "X\(i + 5)", kind: .numeric,
                       values: Array(repeating: .number(Double(i) * scale), count: 3))
            }
            let sheet = Worksheet(id: 1, name: "Rows", rowCount: 3, columns: columns)
            let output = try SessionCommands.execute("""
                SIXPACK;
                  RSUBS C1-C9;
                  LSPEC \(-6 * scale);
                  USPEC \(6 * scale);
                  SBAR;
                  CCSBAR;
                  TEST 1.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, "Scale \(scale)")
            guard output.issue == nil else { continue }
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            let fit = try XCTUnwrap(restored.runs.first?.normalCapability)
            let s = sqrt(60.0 / 8), c4 = 35 * sqrt(Double.pi) / 64
            XCTAssertEqual(try XCTUnwrap(fit.within?.sigma) / scale, s / c4, accuracy: 1e-12)
            let chart = try XCTUnwrap(fit.sixpack?.charts.last)
            XCTAssertEqual(chart.kind, .standardDeviation)
            XCTAssertEqual(chart.points.count, 3)
            XCTAssertTrue(chart.signals.isEmpty)
            for point in chart.points {
                XCTAssertEqual(try XCTUnwrap(point.value) / scale, s, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(point.limits?.center) / scale, s, accuracy: 1e-12)
            }
        }
    }

    func testPublishedNormalPistonRingSixpack() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_SIXPACK_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/normal-sixpack"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("PistonRingDiameter.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide PistonRingDiameter.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let outcome = try SessionCommands.execute("""
            SIXPACK C1 5;
              LSPEC 73.95;
              USPEC 74.05;
              TARGET 74;
              BREAKOUT 25;
              GSAVE "PistonRingDiameter-Sixpack";
              PNGC.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(outcome.issue)
        guard outcome.issue == nil else { return }
        let report = try XCTUnwrap(outcome.reports.first?.normalCapability)
        XCTAssertEqual(report.count, 125)
        XCTAssertEqual(report.subgroups, 25)
        XCTAssertEqual(try XCTUnwrap(report.within?.centered?.estimate), 1.619230908751818, accuracy: 1e-10)
        let diagnostics = try XCTUnwrap(report.sixpack)
        XCTAssertEqual(diagnostics.charts.map(\.kind), [.mean, .range])
        XCTAssertEqual(diagnostics.recent?.count, 25)
        XCTAssertEqual(diagnostics.recent?.first?.values.count, 5)
        XCTAssertTrue(diagnostics.charts.allSatisfy { $0.signals.isEmpty })
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[0].points.first?.limits?.lower), 73.98777112816929, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[0].points.first?.limits?.upper), 74.01458087183072, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[1].points.first?.limits?.upper), 0.04914071023215846, accuracy: 1e-11)
        XCTAssertEqual(diagnostics.probability.test.statistic, 0.19333225380231056, accuracy: 1e-10)
        XCTAssertEqual(diagnostics.probability.test.pValue, 0.8922291981796912, accuracy: 1e-10)
        XCTAssertEqual(outcome.graphExports.count, 1)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testNormalSixpackIndividualObservationsKeepRowPositions() throws {
        let sheet = Worksheet(id: 1, name: "Individual", rowCount: 7, columns: [
            Column(id: "C1", name: "Value", kind: .numeric,
                   values: [.number(12), .number(14), .number(17), .number(15), .number(16), .missing, .number(19)])
        ])
        let outcome = try SessionCommands.execute("""
            SIXPACK C1 1;
              LSPEC 10;
              USPEC 20;
              BREAKOUT 2;
              CCMMR.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.first?.normalCapability?.count, 6)
        let diagnostics = try XCTUnwrap(outcome.reports.first?.normalCapability?.sixpack)
        XCTAssertEqual(diagnostics.charts.map(\.kind), [.individuals, .movingRange])
        XCTAssertEqual(diagnostics.recent?.map(\.index), [6, 7])
        XCTAssertEqual(diagnostics.recent?.map(\.values), [[], [19]])
        XCTAssertNil(diagnostics.charts[1].points.last?.value)
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[0].points[0].limits?.upper), 15.5 + 3 * 2 / 0.954, accuracy: 1e-11)
    }

    func testNormalSixpackForcesSAndPlotsTransformedRowSubgroups() throws {
        let sheet = Worksheet(id: 1, name: "Rows", rowCount: 3, columns: [
            Column(id: "C1", name: "One", kind: .numeric, values: [.number(1), .number(3), .number(5)]),
            Column(id: "C2", name: "Two", kind: .numeric, values: [.number(2), .number(4), .number(8)])
        ])
        let outcome = try SessionCommands.execute("""
            SIXPACK;
              RSUBS C1-C2;
              LSPEC 0.5;
              USPEC 10;
              BOXCOX 0;
              CCSBAR;
              BREAKOUT 2.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first?.normalCapability)
        XCTAssertEqual(report.lambda, 0)
        XCTAssertEqual(report.sixpack?.charts.map(\.kind), [.mean, .standardDeviation])
        XCTAssertEqual(report.sixpack?.recent?.map(\.index), [2, 3])
        XCTAssertEqual(try XCTUnwrap(report.sixpack?.recent?.first?.values.first), log(3), accuracy: 1e-12)
    }

    func testNormalSixpackJohnsonReportsOverallCapability() throws {
        let n = 201
        let scores = (1...n).map { Statistics.normalQuantile((Double($0) - 0.5) / Double(n)) }
        let sheet = Worksheet(id: 1, name: "Skewed", rowCount: n, columns: [
            Column(id: "C1", name: "Value", kind: .numeric, values: scores.map { .number(3 + exp($0 / 0.8)) })
        ])
        let outcome = try SessionCommands.execute("""
            SIXPACK C1 1;
              LSPEC 3;
              USPEC 20;
              JOHNSON;
              PVALUE 0.1.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first?.normalCapability)
        XCTAssertNotNil(report.johnson)
        XCTAssertNil(report.within)
        XCTAssertNotNil(report.overall)
        XCTAssertEqual(report.sixpack?.charts.map(\.kind), [.individuals, .movingRange])
        XCTAssertGreaterThan(try XCTUnwrap(report.sixpack?.probability.test.pValue), 0.95)
    }

    func testFilmThicknessBetweenWithinSixpack() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_BWSIXPAC_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/between-within-sixpack"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FilmThickness.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide FilmThickness.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let outcome = try SessionCommands.execute("""
            BWSIXPAC C1 C2;
              LSPEC 47;
              USPEC 53;
              TARGET 50;
              GSAVE "FilmThickness-Sixpack";
              PNGC.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(outcome.issue)
        guard outcome.issue == nil else { return }
        let report = try XCTUnwrap(outcome.reports.first?.normalCapability)
        XCTAssertEqual(report.count, 75)
        XCTAssertEqual(report.subgroups, 25)
        XCTAssertEqual(try XCTUnwrap(report.within?.centered?.estimate), 1.2061430504597943, accuracy: 1e-10)
        let diagnostics = try XCTUnwrap(report.sixpack)
        XCTAssertEqual(diagnostics.charts.map(\.kind), [.individuals, .movingRange, .range])
        XCTAssertEqual(diagnostics.charts.map { $0.points.count }, [25, 25, 25])
        XCTAssertEqual(diagnostics.charts[0].points[0].label, "1")
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[0].points[0].limits?.upper), 52.05636703073286, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[0].points[0].limits?.lower), 47.70952896926714, accuracy: 1e-10)
        XCTAssertNil(diagnostics.charts[1].points[0].value)
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[1].points[1].limits?.upper), 2.670045279255321, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[2].points[0].limits?.upper), 1.8040734147666857, accuracy: 1e-10)
        XCTAssertTrue(diagnostics.charts.allSatisfy { $0.signals.isEmpty })
        XCTAssertEqual(diagnostics.probability.test.statistic, 0.43930179683468396, accuracy: 1e-10)
        XCTAssertEqual(diagnostics.probability.test.pValue, 0.28550062130817405, accuracy: 1e-10)
        XCTAssertEqual(outcome.graphExports.count, 1)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testLargerRowSubgroupsSelectSChartWithHistoricalParameters() throws {
        let width = 9
        let columns = (0..<width).map { columnIndex -> Column in
            let start = Double(columnIndex)
            let values: [Cell] = [.number(16 + start / 9), .number(19 + start / 12), .number(25 + start / 15)]
            return Column(id: "C\(columnIndex + 1)", name: "Read \(columnIndex + 1)", kind: .numeric, values: values)
        }
        let sheet = Worksheet(id: 1, name: "Lots", rowCount: 3, columns: columns)
        let outcome = try SessionCommands.execute("""
            BWSIXPAC;
              RSUBS C1-C9;
              LSPEC 10;
              USPEC 27;
              MU 18;
              BSIGMA 1.5;
              WSIGMA 0.9;
              CCPOOLED;
              TEST 1 2.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.first?.normalCapability?.subgroups, 3)
        let diagnostics = try XCTUnwrap(outcome.reports.first?.normalCapability?.sixpack)
        XCTAssertEqual(diagnostics.charts.map(\.kind), [.individuals, .movingRange, .standardDeviation])
        XCTAssertEqual(diagnostics.charts[0].points.last?.tests, [1])
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[0].points[0].limits?.upper), 18 + 3 * hypot(1.5, 0.3), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(diagnostics.charts[2].points[0].limits?.center),
                       0.9 * Statistics.c4(degreesOfFreedom: 8), accuracy: 1e-12)
    }
}
