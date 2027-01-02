import XCTest
@testable import SigmaCore

final class SubgroupControlChartTests: XCTestCase {
    func testEstimationSelectsSubgroupsAcrossLayouts() throws {
        let csv = "Value,Group,First,Second,Omit\n1,A,1,3,2\n3,A,90,110,\n90,B,6,10,\n110,B,,,\n6,C,,,\n10,C,,,"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Process")
        for command in ["XRCHART C1 C2;\nOMIT C5", "XRCHART C1 2;\nESTIMATE 1 3", "XRCHART;\nRSUB C3 C4;\nOMIT 2"] {
            let output = try SessionCommands.execute(command + ".", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            let charts = try XCTUnwrap(output.reports.first?.controlCharts)
            XCTAssertEqual(charts[0].points.map(\.value), [2, 100, 8])
            XCTAssertEqual(charts[1].points.map(\.value), [2, 20, 4])
            XCTAssertEqual(charts[0].points[1].limits?.center, 5)
            XCTAssertEqual(charts[1].points[1].limits?.center ?? 0, 3, accuracy: 1e-10)
            XCTAssertTrue(charts[0].points[1].isSignal)
        }
        let pooled = try SessionCommands.execute("XSCHART C1 2;\nPOOLED;\nBIASED;\nOMIT 2.", workbook: book, sheetID: 0)
        XCTAssertNil(pooled.issue)
        XCTAssertEqual(try XCTUnwrap(pooled.reports.first?.metrics.last?.value), sqrt(5), accuracy: 1e-10)
        let bad = try SessionCommands.execute("RCHART C1 2;\nOMIT 4.", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }

    func testStandaloneSubgroupChartsUseTheirOwnSigmaEstimatorsAndRestoreFromMPX() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n8\n12".utf8), name: "Sizes")
        let output = try SessionCommands.execute("""
            XBARCHART C1 3.
            RCHART C1 3.
            SCHART C1 3.
            XBARCHART C1 3;
              RBAR.
            XBARCHART C1 3;
              SBAR.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let runs = output.reports
        XCTAssertEqual(runs.map { $0.controlCharts?.map(\.kind) }, [[.mean], [.range], [.standardDeviation], [.mean], [.mean]])
        guard runs.count == 5 else { return }
        let pooled = sqrt(8.5) / (3 * sqrt(2 * Double.pi) / 8)
        let averageRange = 5 * sqrt(Double.pi) / 3
        let averageSD = 5 / sqrt(Double.pi)
        for (run, sigma) in zip(runs, [pooled, averageRange, averageSD, averageRange, averageSD]) {
            XCTAssertEqual(try XCTUnwrap(run.metrics.last?.value), sigma, accuracy: 0.002)
        }
        XCTAssertEqual(runs[0].controlCharts?[0].points.compactMap(\.value), [2, 8])
        XCTAssertEqual(runs[1].controlCharts?[0].points.compactMap(\.value), [2, 8])
        let deviations = try XCTUnwrap(runs[2].controlCharts?.first?.points)
        XCTAssertEqual(deviations.count, 2)
        for (point, expected) in zip(deviations, [1.0, 4.0]) {
            XCTAssertEqual(try XCTUnwrap(point.value), expected, accuracy: 1e-12)
        }
        let project = SigmaProject(workbook: book, runs: runs)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.map(\.controlCharts), runs.map(\.controlCharts))
        let invalid = try SessionCommands.execute("SCHART C1 3;\nTEST 5.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testRangeChartAllowsSubgroupsThrough99() throws {
        let csv = (["X"] + (1...100).map(String.init)).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Ranges")
        for size in [26, 50, 99] {
            let output = try SessionCommands.execute("RCHART C1 \(size).", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            XCTAssertEqual(output.reports.first?.controlCharts?.first?.points.first?.value, Double(size - 1))
        }
        let invalid = try SessionCommands.execute("RCHART C1 100.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testXbarSingletonsRespectGapsSpanAndHistoricalSigma() throws {
        let csv = "Time,X\nA,1\nB,3\nC,\nD,8\nE,10\nF,16"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Individuals")
        let output = try SessionCommands.execute("""
            XBARCHART C2 1;
              STAMP C1.
            XBARCHART C2 C1;
              MMR.
            XBARCHART C2 1;
              RSPAN 3.
            XBARCHART C2 1;
              SIGMA 2.
            XBARCHART C2 1;
              SRMSSD.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 5)
        let expected = [10.0/3/1.1283791671, 2/0.954, 8/1.69256875, 2, sqrt(44.0/6)/0.905763]
        for (run, sigma) in zip(output.reports, expected) {
            let chart = try XCTUnwrap(run.controlCharts?.first)
            XCTAssertEqual(chart.kind, .mean)
            XCTAssertEqual(chart.points.map(\.value), [1, 3, nil, 8, 10, 16])
            XCTAssertEqual(try XCTUnwrap(run.metrics.last?.value), sigma, accuracy: 0.002)
            XCTAssertEqual(try XCTUnwrap(chart.points.last?.limits?.center), 7.6, accuracy: 1e-10)
        }
        XCTAssertEqual(output.reports.first?.controlCharts?.first?.points.last?.label, "F")
        let bad = try SessionCommands.execute("XBARCHART C2 1;\nRSPAN 100.", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }

    func testLongRangeAndSChartsKeepBoundarySignalsWhenReversed() throws {
        // With m groups (-1, 1) and (-t, t), the first spread crosses its
        // limit at t = (m * c / (c + 3 * s) - 1) / (m - 1).
        for (n, r, s) in [(1024, 0.30538597205263374, 0.3054568119737341),
                          (4096, 0.3058948467983927, 0.305965634822115)] {
            for (method, t) in [(ControlCharts.Dispersion.range, r), (.standardDeviation, s)] {
                let pairs = [-1.0, 1.0] + (1..<n).flatMap { _ in [-t, t] }
                for reversed in [false, true] {
                    let chart = try ControlCharts.subgroups(reversed ? Array(pairs.reversed()) : pairs,
                                                            grouping: .size(2), dispersion: method)
                    XCTAssertEqual(chart.series[1].signals.map(\.index), n == 1024 ? [reversed ? n : 1] : [])
                }
            }
        }
    }

    func testCapabilityAndSixpackKeepGroupOrderIndependentCpkDecision() throws {
        let t = 1.0000000000001
        let pairs = (0..<4096).flatMap { i in i < 2048 ? [-1.0, 1.0] : [-t, t] }
        // sigma = (1 + t) / d2 for RBAR, (1 + t) * sqrt(pi) / 2 for SBAR.
        for (ranges, expected, spec) in [(true, 1.7730496453901594, 5.319148936170425),
                                         (false, 1.7724538509056045, 5.31736155271676)] {
            var options = NormalCapability.Options(upper: spec)
            options.estimator = ranges ? .ranges : .deviations
            options.sixpack = .init()
            options.sixpack?.dispersion = ranges ? .range : .standardDeviation
            for values in [pairs, Array(pairs.reversed())] {
                let chart = try ControlCharts.subgroups(values, grouping: .size(2),
                                                        dispersion: ranges ? .range : .standardDeviation)
                let col = Column(id: "C1", name: "X", kind: .numeric, values: values.map(Cell.number))
                let fit = try NormalCapability.fit([col], grouping: .size(2), options: options)
                let within = try XCTUnwrap(fit.within)
                XCTAssertEqual(chart.sigma, expected, accuracy: 3 * expected.ulp)
                XCTAssertEqual(within.sigma, expected, accuracy: 3 * expected.ulp)
                XCTAssertLessThan(try XCTUnwrap(within.centered?.estimate), 1)
                let six = try XCTUnwrap(fit.sixpack?.charts.last?.points.first?.limits)
                XCTAssertEqual(six, chart.series[1].points.first?.limits)
            }
        }
    }

    func testPooledSChartIncludesLowPartsOfLargeGroups() throws {
        for (size, t, expected, signal) in [(1025, 0.8714661614363198, 0.8714661614363198, false),
                                             (4096, 0.9347863976578032, 0.9349005282238421, true)] {
            func group(_ v: Double) -> ControlCharts.Group {
                var values = (0..<(size / 2)).flatMap { _ in [-v, v] }
                if size % 2 == 1 { values.append(0) }
                return .init(values: values)
            }
            // Symmetric groups have zero mean and sum of squares 2 * floor(n / 2) * v².
            let result = try ControlCharts.subgroups([group(1), group(t)], cells: size * 2,
                                                     dispersion: .standardDeviation, options: .init(), pooled: true)
            let chart = result.series[1]
            XCTAssertEqual(try XCTUnwrap(chart.points[1].value), expected, accuracy: 3 * expected.ulp)
            XCTAssertEqual(chart.points[0].tests, signal ? [1] : [])
        }
    }

    func testSBarWeightsForUnequalGroupsAgreeWithCapability() throws {
        let a = (0..<512).flatMap { _ in [-1.0, 1.0] } + [0.0]
        let b = (0..<2048).flatMap { _ in [-3.0, 3.0] }
        let chart = try ControlCharts.subgroups([.init(values: a), .init(values: b)], cells: a.count + b.count,
                                                dispersion: .standardDeviation, options: .init())
        let col = Column(id: "C1", name: "X", kind: .numeric, values: (a + b).map(Cell.number))
        let ids = Column(id: "C2", name: "Groups", kind: .text,
                         values: Array(repeating: Cell.text("A"), count: a.count) + Array(repeating: .text("B"), count: b.count))
        var options = NormalCapability.Options(upper: 7.80140641610506)
        options.estimator = .deviations
        let fit = try NormalCapability.fit([col], grouping: .identifiers(ids), options: options)
        let model = try XCTUnwrap(fit.within)
        // Independently weighted by c4² / (1 - c4²) using the half-integer gamma recurrence.
        let sigma = 2.600468805368358
        XCTAssertEqual(chart.sigma, sigma, accuracy: 3 * sigma.ulp)
        XCTAssertEqual(model.sigma, sigma, accuracy: 3 * sigma.ulp)
        XCTAssertLessThan(try XCTUnwrap(model.centered?.estimate), 1)
    }

    func testHistoricalRangeSignalsAcrossChartsAndSixpackOnReopen() throws {
        // At n=2 and n=100 the nearest Double is strictly above the decimal limit.
        // At n=7 subtracting −1250 rounds both of the lower cases to 2044.
        for (n, sigma, low, high, crossed) in [(2, 1.0, 0.0, 3.6855, true),
                                               (7, 10000, -1250, 794.0.nextDown, true),
                                               (7, 10000, -1250, 794, false),
                                               (100, 1, 0, 6.83422, true)] {
            let group = [low] + Array(repeating: high, count: n - 1)
            let column = Column(id: "C1", name: "R", kind: .numeric, values: (group + group).map(Cell.number))
            let sheet = Worksheet(id: 1, name: "S", rowCount: column.values.count, columns: [column])
            let specs = "LSPEC \(-10*sigma);\nUSPEC \(10*sigma);"
            var commands = ["SIXPACK C1 \(n);\n\(specs)\nCCRBAR;", "SIXPACK C1 1;\n\(specs)\nRSPAN \(n);"]
            if n < 100 {
                commands += ["XRCHART C1 \(n);", "IMRCHART C1;\nRSPAN \(n);",
                             "RCHART C1 \(n);", "MRCHART C1;\nRSPAN \(n);"]
            }
            let script = commands.map { $0 + "\nSIGMA \(sigma);\nTEST 1." }.joined(separator: "\n")
            let output = try SessionCommands.execute(script, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            XCTAssertEqual(restored.runs.count, commands.count)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(restored).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.map(\.controlCharts), restored.runs.map(\.controlCharts))
            XCTAssertEqual(reopened.runs.map { $0.normalCapability?.sixpack?.charts },
                           restored.runs.map { $0.normalCapability?.sixpack?.charts })
            for (i, run) in restored.runs.enumerated() {
                let series = try XCTUnwrap(run.controlCharts?.last ?? run.normalCapability?.sixpack?.charts.last)
                let moving = i % 2 == 1
                XCTAssertEqual(series.kind, moving ? .movingRange : .range)
                let expected = moving ? Array(n...(2*n)) : [1, 2]
                XCTAssertEqual(series.signals.map(\.index), crossed ? expected : [])
                let limits = try XCTUnwrap(series.points.last?.limits)
                XCTAssertEqual(n == 7 ? limits.lower : limits.upper, high - low)
            }
        }
    }

    func testRangeUsesActualSizeAndSkipsMissingWindows() throws {
        let data: [Double?] = [nil, 0, 3.6855, 0, 4.3582.nextDown, 1, nil, nil, nil]
        let options = ControlChartOptions(historicalSigma: 1)
        let chart = try ControlCharts.subgroups(data, grouping: .size(3), dispersion: .range, options: options)
        XCTAssertEqual(chart.series[1].points.map(\.size), [2, 3, 0])
        XCTAssertEqual(chart.series[1].signals.map(\.index), [1])
        let moving = try ControlCharts.individuals(data, options: options)
        XCTAssertEqual(moving.series[1].signals.map(\.index), [3, 4, 5])
        XCTAssertNil(moving.series[1].points[6].value)
    }

    func testHistoricalSigmaKeepsSChartAndSixpackOnSameSideOfLimit() throws {
        let group = (0..<512).flatMap { _ in [-1.0, 1.0] } + [0.0]
        let column = Column(id: "C1", name: "X", kind: .numeric, values: (group + group).map(Cell.number))
        let sheet = Worksheet(id: 1, name: "S", rowCount: column.values.count, columns: [column])
        let output = try SessionCommands.execute("""
            XSCHART C1 1025;
              SIGMA 0.938051938053713.
            SIXPACK C1 1025;
              LSPEC -3;
              USPEC 3;
              SIGMA 0.938051938053713;
              TEST 1.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(output.issue)
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored, project)
        let chart = try XCTUnwrap(restored.runs.first?.controlCharts?.last)
        let sixpack = try XCTUnwrap(restored.runs.last?.normalCapability?.sixpack?.charts.last)
        for series in [chart, sixpack] {
            XCTAssertEqual(series.kind, .standardDeviation)
            XCTAssertEqual(series.points.map(\.value), [1, 1])
            XCTAssertEqual(series.signals.map(\.index), [])
            XCTAssertGreaterThan(try XCTUnwrap(series.points.first?.limits?.upper), 1)
        }
    }

    func testUncorrectedPooledSigmaAndSChartLimitsForUnequalGroups() throws {
        let book = try DelimitedWorkbook.read(Data("X,G\n1,A\n3,A\n4,B\n8,B\n12,B".utf8), name: "Groups")
        let output = try SessionCommands.execute("""
            XBARCHART C1 C2;
              BIASED.
            SCHART C1 C2;
              BIAS.
            SCHART C1 C2;
              UNBIASED;
              POOLED.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 3)
        guard output.reports.count == 3 else { return }
        let pooled = sqrt(34.0 / 3)
        let sbar = (sqrt(2.0) + 4) / 2
        XCTAssertEqual(try XCTUnwrap(output.reports[0].metrics.last?.value), pooled, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(output.reports[1].metrics.last?.value), sbar, accuracy: 1e-12)
        let points = try XCTUnwrap(output.reports[1].controlCharts?.first?.points)
        XCTAssertEqual(points.count, 2)
        for (point, c4) in zip(points, [sqrt(2 / Double.pi), sqrt(Double.pi) / 2]) {
            let limits = try XCTUnwrap(point.limits)
            XCTAssertEqual(limits.center, sbar, accuracy: 1e-12)
            XCTAssertEqual(limits.upper, sbar * (1 + 3 * sqrt(1 - c4 * c4) / c4), accuracy: 1e-12)
        }
        XCTAssertEqual(try XCTUnwrap(output.reports[2].metrics.last?.value), pooled / sqrt(8 / (3 * Double.pi)), accuracy: 1e-12)
        let conflict = try SessionCommands.execute("XBARCHART C1 C2;\nBIASED;\nUNBIASED.", workbook: book, sheetID: 0)
        XCTAssertNotNil(conflict.issue)
    }

    func testXRChartUsesFirstRowTimeAndSurvivesMPX() throws {
        let data = try DelimitedWorkbook.read(Data("Thickness,Batch\n0.2,A\n0.3,A\n0.4,B\n0.6,B\n0.7,B".utf8), name: "Paint")
        var book = data
        book.sheets[0].columns.append(Column(id: "C3", name: "Time", kind: .dateSerial,
            values: [.number(0.25), .number(0.25 + 1.0 / 1440), .number(7.0 / 24), .number(0.3), .missing],
            dateDisplay: .time))
        let result = try SessionCommands.execute("XRCHART C1 C2;\nSTAMP C3;\nTEST 1:3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let series = try XCTUnwrap(run.controlCharts)
        XCTAssertEqual(series.map(\.kind), [.mean, .range])
        XCTAssertEqual(series[0].points.map(\.size), [2, 3])
        XCTAssertEqual(series[0].points.map { $0.label?.prefix(5) }, ["06:00", "07:00"])
        XCTAssertEqual(series.map(\.axisLabel), ["Time", "Time"])
        XCTAssertEqual(series[0].points.first?.limits?.center ?? 0, 0.44, accuracy: 1e-12)
        XCTAssertNotEqual(series[0].points[0].limits?.upper, series[0].points[1].limits?.upper)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs[0].controlCharts, series)
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.first?.controlCharts, series)
    }

    func testRowSubgroupsKeepSingleObservationAndEmptyRows() throws {
        let book = try DelimitedWorkbook.read(Data("Door A,Door B,Door C,Shift\n1,2,3,Monday\n4,,,Tuesday\n,,,Wednesday\n5,7,9,Thursday".utf8), name: "Doors")
        let result = try SessionCommands.execute("XSCHART;\nRSUB C1-C3;\nSTAMP C4;\nPOOLED.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let charts = try XCTUnwrap(result.reports.first?.controlCharts)
        XCTAssertEqual(charts.map(\.kind), [.mean, .standardDeviation])
        XCTAssertEqual(charts[0].points.map(\.size), [3, 1, 0, 3])
        XCTAssertEqual(charts[0].points.map(\.value), [2, 4, nil, 7])
        XCTAssertEqual(try XCTUnwrap(charts[1].points[0].value), 1, accuracy: 1e-12)
        XCTAssertNil(charts[1].points[1].value)
        XCTAssertNil(charts[1].points[2].value)
        XCTAssertEqual(try XCTUnwrap(charts[1].points[3].value), 2, accuracy: 1e-12)
        let pooledSigma = sqrt(2.5) / (0.75 * sqrt(Double.pi / 2))
        XCTAssertEqual(try XCTUnwrap(result.reports.first?.metrics.last?.value), pooledSigma, accuracy: 1e-12)
        XCTAssertEqual(charts[0].points.map(\.label), ["Monday", "Tuesday", "Wednesday", "Thursday"])
    }
}
