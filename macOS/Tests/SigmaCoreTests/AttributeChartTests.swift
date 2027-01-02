import XCTest
@testable import SigmaCore

final class AttributeChartTests: XCTestCase {
    func testSessionDEFTESTUsesLocalOverridesWithoutChangingDefaults() throws {
        let book = try DelimitedWorkbook.read(Data("Count\n2\n4\n8\n6\n10".utf8), name: "Defects")
        let initial = try SessionCommands.execute("deftest 1 1 5 3.\nDEFTEST 2 7.\nCCHART C1;\nTEST 1.",
                                                  workbook: book, sheetID: 0)
        XCTAssertNil(initial.issue)
        XCTAssertEqual(initial.reports.first?.controlCharts?.first?.signals.map(\.index), [1, 5])
        let next = try SessionCommands.execute("CCHART C1;\nDEFTEST 1 3.\nCCHART C1.", workbook: book,
                                               sheetID: 0, precedingHistory: initial.history)
        XCTAssertNil(next.issue)
        XCTAssertEqual(next.reports.compactMap { $0.controlCharts?.first?.signals.map(\.index) }, [[], [1, 5]])
        let replay = try SessionCommands.execute(XCTUnwrap(next.history.last?.text), workbook: book, sheetID: 0)
        XCTAssertEqual(replay.reports.first?.controlCharts?.first?.signals.map(\.index), [1, 5])
        let fresh = try SessionCommands.execute("CCHART C1.", workbook: book, sheetID: 0)
        XCTAssertEqual(fresh.reports.first?.controlCharts?.first?.signals.count, 0)
        for pair in ["1 0.5", "1 7", "1 1 2 6", "2 7 2 8", "5", "9 2"] {
            let invalid = try SessionCommands.execute("DEFTEST \(pair).", workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue, pair)
            XCTAssertTrue(invalid.history.isEmpty)
            XCTAssertEqual(invalid.workbook, book)
        }
    }

    func testSessionDEFTESTMergesMeasurementRulesByNumber() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n3\n3\n0\n3\n1.5\n1.5\n1.5".utf8), name: "Measurements")
        let output = try SessionCommands.execute("""
            DEFTEST 5 3 6 6.
            ICHART C1;
              MU 0;
              SIGMA 1;
              TEST 5 6;
              DEFTEST 6 3.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let points = try XCTUnwrap(output.reports.first?.controlCharts?.first?.points)
        XCTAssertEqual(points.filter { $0.tests.contains(5) }.map(\.index), [4])
        XCTAssertEqual(points.filter { $0.tests.contains(6) }.map(\.index), [4, 5, 6, 7])
    }

    func testDEFTESTWidthMatchesNativeAttributeChartBoundaries() throws {
        let book = try DelimitedWorkbook.read(Data("Count\n2\n4\n8\n6\n10".utf8), name: "Defects")
        for kind in ControlChartKind.attributeKinds {
            let command = try XCTUnwrap(kind.attributeCommand) + (kind == .c ? " C1" : " C1 20")
            func run(_ width: Double) throws -> SessionCommands.Result {
                try SessionCommands.execute("\(command);\nTEST 1;\nDEFTEST 1 \(width).", workbook: book, sheetID: 0)
            }
            for width in [0.5, 7.0] {
                let rejected = try run(width)
                XCTAssertNotNil(rejected.issue, command)
                XCTAssertTrue(rejected.reports.isEmpty, command)
                XCTAssertEqual(rejected.workbook, book)
            }
            for width in [1.0, 6.0] {
                let output = try run(width)
                XCTAssertNil(output.issue, command)
                let series = try XCTUnwrap(output.reports.first?.controlCharts?.first)
                if kind == .c {
                    let limits = try XCTUnwrap(series.points.first?.limits)
                    XCTAssertEqual(limits.lower, max(0, 6 - width * sqrt(6)), accuracy: 1e-10)
                    XCTAssertEqual(limits.upper, 6 + width * sqrt(6), accuracy: 1e-10)
                    XCTAssertEqual(series.signals.map(\.index), width == 1 ? [1, 5] : [])
                }
            }
        }
    }

    func testAttributeRunsUseCountsBeforeRoundingRates() throws {
        // k/(3k+1) is strictly increasing, including when two points plot together.
        let counts = (0..<30).map { Double(100_000_000 + $0) }
        let sizes = counts.map { 3 * $0 + 1 }
        XCTAssertEqual(counts[0] / sizes[0], counts[1] / sizes[1])
        for kind in [ControlChartKind.p, .u, .np, .laneyP, .laneyU] {
            let chart = try ControlCharts.attributes(kind, counts: counts, sizes: sizes, options: .init(tests: [1, 2, 3]))
            func indices(_ test: Int) -> [Int] {
                chart.series.points.filter { $0.tests.contains(test) }.map(\.index)
            }
            XCTAssertEqual(indices(2), Array(9...15) + Array(24...30), kind.rawValue)
            XCTAssertEqual(indices(3), Array(6...30), kind.rawValue)
            if kind.isLaney {
                XCTAssertEqual(indices(1), Array(1...12) + Array(19...30), kind.rawValue)
                let point = chart.series.points[11]
                XCTAssertEqual(point.value, point.limits?.lower)
                let larger = (0..<30).map { 0x1p30 + Double($0) }
                let narrow = try ControlCharts.attributes(kind, counts: larger, sizes: larger.map { 3 * $0 + 1 })
                for limits in narrow.series.points.compactMap(\.limits) {
                    XCTAssertEqual(limits.lower, limits.center)
                    XCTAssertEqual(limits.upper, limits.center)
                }
            }
        }
        let alternating = (0..<14).map { counts[$0 % 2] }
        let result = try ControlCharts.attributes(.p, counts: alternating, sizes: alternating.map { 3 * $0 + 1 },
                                                  options: .init(tests: [4]))
        XCTAssertEqual(result.series.signals.map(\.index), [14])
    }

    func testRuleOneUsesNominalSizeAndHistoricalLaneySigmaBeforeRounding() throws {
        for (verb, m, rate, a, b) in [("PCHART", 81.0, 0.5, 27.0, 54.0),
                                      ("UCHART", 200, 0.125, 10, 40),
                                      ("PPRI", 81, 0.5, 27, 54),
                                      ("UPRI", 30.25, 4, 88, 154)] {
            let counts = [2*a-1, 2*a, 2*a+1, 2*b-1, 2*b, 2*b+1]
            let col = Column(id: "C1", name: "Counts", kind: .numeric, values: counts.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Study", rowCount: counts.count, columns: [col])
            let parameter = verb.hasPrefix("P") ? "P" : "MU"
            let laney = verb.hasSuffix("PRI")
            for step in [-1, 0, 1] {
                let r = laney ? rate : step < 0 ? rate.nextDown : step > 0 ? rate.nextUp : rate
                let z = step < 0 ? 1.0.nextDown : step > 0 ? 1.0.nextUp : 1
                let sigma = laney ? "ZSIGMA \(z);\n" : ""
                let script = "\(verb) C1 \(2*m);\n\(parameter) \(r);\n\(sigma)SUBGROUP \(m);\nTEST 1."
                let result = try SessionCommands.execute(script, workbook: Workbook(name: sheet.name, sheets: [sheet]),
                                                         sheetID: 1)
                XCTAssertNil(result.issue)
                let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
                XCTAssertEqual(chart.points.first?.exposure, 2*m)
                let expected = step < 0 ? (laney ? [1,2,5,6] : [1,5,6]) : step > 0 && !laney ? [1,2,6] : [1,6]
                XCTAssertEqual(chart.signals.map(\.index), expected, script)
            }
        }
    }

    func testHistoricalAttributeSignalsBeforeRoundingOnReopen() throws {
        for (kind, n, rate, low, high) in [(ControlChartKind.p, 81.0, 0.5, 27.0, 54.0),
                                           (.np, 448, 0.875, 371, 413), (.c, 1, 25, 10, 40),
                                           (.u, 30.25, 4, 88, 154)] {
            let counts: [Double?] = [low-1, low, low+1, nil, high-1, high, high+1]
            let data = counts.map { $0.map(Cell.number) ?? .missing }
            let col = Column(id: "C1", name: "Counts", kind: .numeric, values: data)
            let sheet = Worksheet(id: 1, name: "Bounds", rowCount: counts.count, columns: [col])
            let command = try XCTUnwrap(kind.attributeCommand) + (kind == .c ? " C1" : " C1 \(n)")
            let parameter = kind == .p || kind == .np ? "P" : "MU"
            for (p, ids) in [(rate.nextDown, [1,6,7]), (rate, [1,7]), (rate.nextUp, [1,2,7])] {
                let output = try SessionCommands.execute("\(command);\n\(parameter) \(p);\nTEST 1.",
                                                         workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(output.issue, command)
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let restored = try SigmaProject.decode(project.encode())
                XCTAssertEqual(restored, project)
                let chart = try XCTUnwrap(restored.runs.first?.controlCharts?.first)
                XCTAssertEqual(chart.signals.map(\.index), ids, "\(kind) at \(p)")
                XCTAssertNil(chart.points[3].value)
            }
        }
    }

    func testAttributeSignalsUseFittedRateIncludingSmallRemainders() throws {
        let n = 0x1p53 - 16.0
        for kind in [ControlChartKind.p, .np] {
            for step in [-1.0, 0, 1] {
                let counts: [Double?] = [370, 371, 372, nil, 412, 413, 414, n * 0.875 + step]
                let sizes: [Double?] = [448, 448, 448, 448, 448, 448, 448, n]
                let result = try ControlCharts.attributes(kind, counts: counts, sizes: sizes)
                let ids = step < 0 ? [1,6,7] : step > 0 ? [1,2,7] : [1,7]
                XCTAssertEqual(result.series.signals.map(\.index), ids)
            }
        }
    }

    func testRuleOneDoesNotFlagExactIntegerControlLimits() throws {
        // Symmetric counts fix the estimated center. Both three-sigma limits
        // fall on the count grid. Only the two exterior neighbours signal.
        let cases: [(ControlChartKind, Double, Double, Double)] = [
            (.p, 81, 27, 54), (.p, 288, 72, 120), (.np, 72, 12, 36),
            (.u, 75, 10, 40), (.c, 1, 4, 28),
            (.p, 100_020_001, 49_994_999, 50_025_002),
            (.np, 10_000_000_000, 4_999_850_000, 5_000_150_000),
            (.u, 300_120_012, 100_009_998, 100_070_010)
        ]
        for (kind, n, low, high) in cases {
            let counts: [Double?] = [low - 1, low, low + 1, nil, high - 1, high, high + 1]
            let sizes: [Double?]? = kind == .c ? nil : Array(repeating: n, count: counts.count)
            let result = try ControlCharts.attributes(kind, counts: counts, sizes: sizes)
            let limits = try XCTUnwrap(result.series.points[0].limits)
            let divisor = kind == .np ? 1 : n
            XCTAssertEqual(result.series.signals.map(\.index), [1, 7], "\(kind), n=\(n)")
            XCTAssertEqual(limits.lower, low / divisor, "\(kind), n=\(n)")
            XCTAssertEqual(limits.upper, high / divisor, "\(kind), n=\(n)")
        }
        // 576/960 = 0.6. For 96 items, 57.6 + 3*4.8 = 72 exactly.
        let np = try ControlCharts.attributes(.np, counts: [71, 72, 73, 51, 51, 52, 52, 52, 51, 51],
                                              sizes: Array(repeating: 96, count: 10))
        XCTAssertEqual(np.series.signals.map(\.index), [3])
    }

    func testAttributeLimitsAreInvariantToAnExtraSubgroupAtTheMean() throws {
        // For t² items at a rate of 1/2 both (t² ± 3t)/2 are exact count limits.
        // One extra event in two items leaves the rate and previous limits unchanged.
        let t = 100_087.0
        let n = t * t
        let low = (n - 3 * t) / 2, high = (n + 3 * t) / 2
        let x: [Double?] = [low - 1, low, low + 1, high - 1, high, high + 1]
        let sizes = Array<Double?>(repeating: n, count: x.count)
        for kind in [ControlChartKind.p, .np] {
            let base = try ControlCharts.attributes(kind, counts: x, sizes: sizes)
            let extended = try ControlCharts.attributes(kind, counts: x + [1], sizes: sizes + [2])
            XCTAssertEqual(extended.series.signals.map(\.index), [1, 6])
            XCTAssertEqual(base.series.points, Array(extended.series.points.dropLast()))
            let divisor = kind == .np ? 1.0 : n
            XCTAssertEqual(extended.series.points[0].limits?.lower, low / divisor)
            XCTAssertEqual(extended.series.points[0].limits?.upper, high / divisor)
        }
    }

    func testUChartKeepsCountLimitsAcrossExposureUnits() throws {
        // With rate 1/(b*unit), each of the first six rows expects t² events.
        // The extra row keeps the rate fixed. At 1.5 the total loses half a unit.
        for (t, b, unit) in [(10_003.0, 3.0, 0.125), (10_000_307.0, 7.0, 1.5)] {
            let n = b * t * t * unit
            let low = t*t - 3*t, high = t*t + 3*t
            let x: [Double?] = [low-1, low, low+1, high-1, high, high+1, 1]
            let sizes = Array<Double?>(repeating: n, count: 6) + [b*unit]
            for length in [6, 7] {
                let chart = try ControlCharts.attributes(.u, counts: Array(x.prefix(length)),
                                                         sizes: Array(sizes.prefix(length))).series
                XCTAssertEqual(chart.signals.map(\.index), [1, 6])
                XCTAssertEqual(chart.points[0].limits?.lower, low / n)
                XCTAssertEqual(chart.points[0].limits?.upper, high / n)
            }
        }
    }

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
            if let verb = kind.attributeCommand {
                let ids = [counts, denominator].compactMap { $0 }.compactMap { input in
                    sheet.columns.first { $0.name == input }?.id
                }
                let arguments = ids + (fixedSize.map { [String($0)] } ?? [])
                let book = Workbook(name: name, sheets: [sheet])
                let output = try SessionCommands.execute("\(verb) \(arguments.joined(separator: " "));\nTEST 1 2.",
                                                         workbook: book, sheetID: sheet.id)
                XCTAssertNil(output.issue, name)
                XCTAssertEqual(output.reports.first?.controlCharts?.first, result.series, name)
            }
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

    func testAttributeCommandsPreserveDateStampsRulesAndExposureInProjects() throws {
        var book = try DelimitedWorkbook.read(Data("Defects,Area\n5,0.5\n6,2\n7,2\n8,2\n9,2\n10,2\n11,2\n,2\n4,2".utf8), name: "Deliveries")
        let times = (0..<9).map { Cell.number(0.25 + Double($0) / 24) }
        book.sheets[0].columns.append(Column(id: "C3", name: "Time", kind: .dateSerial, values: times, dateDisplay: .time))
        let output = try SessionCommands.execute("""
            CCHA C1;
              MU 2;
              TEST 1:4;
              DEFTEST 2 7 3 5;
              STAMP C3.
            PCHART C1 25;
              P 0.25.
            NPCHART C1 25;
              TEST 0.
            UCHART C1 C2;
              STAMP C3.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.compactMap { $0.controlCharts?.first?.kind }, [.c, .p, .np, .u])
        let chart = try XCTUnwrap(output.reports.first?.controlCharts?.first)
        XCTAssertEqual(chart.axisLabel, "Time")
        XCTAssertEqual(chart.points[0].label?.prefix(5), "06:00")
        XCTAssertEqual(chart.points[7].label?.prefix(5), "13:00")
        XCTAssertNil(chart.points[7].value)
        XCTAssertEqual(chart.points[6].tests, [1, 2, 3])
        XCTAssertTrue(try XCTUnwrap(output.reports[2].controlCharts?.first?.signals).isEmpty)
        XCTAssertEqual(output.reports.last?.controlCharts?.first?.points.first?.exposure, 0.5)
        XCTAssertEqual(output.reports.first?.minitabSourceColumns, ["C1", "C3"])

        let project = SigmaProject(workbook: book, runs: output.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.map(\.controlCharts), output.reports.map(\.controlCharts))

        for command in ["CCHART C1; TEST 5.", "CCHART C1; DEFTEST 2 6.", "PCHART C1 0.5.", "UCHART C1 C3."] {
            XCTAssertNotNil(try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id).issue, command)
        }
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

    func testAttributeStagesResetRulesAndReopenWithOriginalRows() throws {
        let rows = (1...12).map { row in "1,\(row <= 6 ? 10 : 20),\(row <= 6 ? "Before" : "After"),Day \(row)" }
        let book = try DelimitedWorkbook.read(Data((["Count,Size,Stage,Stamp"] + rows).joined(separator: "\n").utf8), name: "Stages")
        let id = book.sheets[0].id
        let output = try SessionCommands.execute("""
            CCHART C1;
              HPROCESS C3;
              STAMP C4;
              MU 0;
              TEST 2;
              DEFTEST 2 7.
            PCHART C1 C2;
              HPROCESS C3;
              VALUES "After";
              P 0.2 *.
            NPCHART C1 C2;
              HPROCESS C3.
            UCHART C1 C2;
              HPROCESS C3;
              MU 0.2 0.3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(output.issue)
        let charts = output.reports.compactMap { $0.controlCharts?.first }
        XCTAssertEqual(charts.map(\.kind), [.c, .p, .np, .u])
        for chart in charts {
            XCTAssertEqual(chart.points.map(\.index), Array(1...12))
            XCTAssertEqual(chart.points.filter { $0.startsStage == true }.map(\.index), [1, 7])
            XCTAssertEqual(chart.points.map(\.stage), Array(repeating: "Before", count: 6) + Array(repeating: "After", count: 6))
        }
        let c = try XCTUnwrap(charts.first)
        XCTAssertEqual(c.points[6].label, "Day 7")
        XCTAssertTrue(c.signals.isEmpty)
        XCTAssertEqual(charts.map { $0.points[0].limits?.center }, [0, 0.2, 1, 0.2])
        XCTAssertEqual(charts.map { $0.points[6].limits?.center }, [0, 0.05, 1, 0.3])
        XCTAssertEqual(charts.last?.points[6].exposure, 20)
        XCTAssertEqual(output.reports.first?.minitabSourceColumns, ["C1", "C3", "C4"])

        let project = SigmaProject(workbook: book, runs: output.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        try MinitabProjectWriting.encode(project).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.map(\.controlCharts), output.reports.map(\.controlCharts))
        XCTAssertNotNil(try SessionCommands.execute("CCHART C1; HPROCESS C3; MU 1 2 3.", workbook: book, sheetID: id).issue)
    }

    func testEstimationSelectsStageRowsWhileKeepingPlottedPoints() throws {
        let csv = """
            Defects,Size,Stage,Omitted rows
            2,20,A,4
            4,100,A,8
            3,30,A,
            11,40,A,
            1,35,B,
            3,60,B,
            4,45,B,
            16,50,B,
            """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Corrected causes")
        let id = book.sheets[0].id
        let output = try SessionCommands.execute("""
            CCHART C1;
              HPROCESS C3;
              OMIT 4 8.
            PCHART C1 C2;
              HPROCESS C3;
              OMIT C4.
            NPCHART C1 C2;
              HPROCESS C3;
              ESTIMATE 1:3 5:7.
            UCHART C1 C2;
              HPROCESS C3;
              ESTIMATE 1:3 5:7.
            """, workbook: book, sheetID: id)
        XCTAssertNil(output.issue)
        let charts = output.reports.compactMap { $0.controlCharts?.first }
        XCTAssertEqual(charts.map(\.kind), [.c, .p, .np, .u])
        for chart in charts {
            XCTAssertEqual(chart.points.map(\.index), Array(1...8))
            XCTAssertEqual(chart.signals.map(\.index), [4, 8])
            XCTAssertEqual(chart.points.filter { $0.startsStage == true }.map(\.index), [1, 5])
        }
        let firstCenters: [Double] = [3, 9.0 / 150, 9.0 / 150 * 20, 9.0 / 150]
        let lastCenters = [8.0 / 3, 8.0 / 140, 8.0 / 140 * 50, 8.0 / 140]
        for (index, chart) in charts.enumerated() {
            XCTAssertEqual(try XCTUnwrap(chart.points.first?.limits?.center), firstCenters[index], accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(chart.points.last?.limits?.center), lastCenters[index], accuracy: 1e-12)
        }
        XCTAssertEqual(output.reports.dropFirst().first?.minitabSourceColumns, ["C1", "C2", "C3", "C4"])
        XCTAssertEqual(output.reports.first?.metrics.first?.value, 8)
        for command in ["CCHART C1; OMIT 0.", "CCHART C1; OMIT 9.", "CCHART C1; OMIT 2; ESTIMATE 1.",
                        "CCHART C1; HPROCESS C3; ESTIMATE 1:3."] {
            let script = command.replacingOccurrences(of: "; ", with: ";\n")
            let issue = try XCTUnwrap(SessionCommands.execute(script, workbook: book, sheetID: id).issue, command)
            XCTAssertFalse(issue.contains("отдельную строку"), issue)
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: book, runs: output.reports)
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.map(\.controlCharts), output.reports.map(\.controlCharts))
        XCTAssertEqual(reopened.runs.map(\.parameters), [["Оценка без выборок 4 8"], ["Оценка без выборок C4"],
            ["Оценка по выборкам 1:3 5:7"], ["Оценка по выборкам 1:3 5:7"]])
    }

    func testAssumedSizeChangesLimitsWithoutChangingObservations() throws {
        let csv = """
            Count,Size,Stage
            1,80,A
            19,100,A
            2,60,B
            4,90,B
            """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Variable sizes")
        let id = book.sheets[0].id
        let output = try SessionCommands.execute("""
            PCHART C1 C2;
              HPROCESS C3;
              SUBG 90.
            NPCHART C1 C2;
              HPROCESS C3;
              SUBGROUP 90.
            UCHART C1 C2;
              HPROCESS C3;
              SUBGROUP 90.5.
            """, workbook: book, sheetID: id)
        XCTAssertNil(output.issue)
        let charts = output.reports.compactMap { $0.controlCharts?.first }
        XCTAssertEqual(charts.map(\.kind), [.p, .np, .u])
        for chart in charts {
            XCTAssertEqual(chart.points.compactMap(\.exposure), [80, 100, 60, 90])
            XCTAssertEqual(chart.points[0].limits, chart.points[1].limits)
            XCTAssertEqual(chart.points[2].limits, chart.points[3].limits)
            XCTAssertNotEqual(chart.points[1].limits, chart.points[2].limits)
            XCTAssertEqual(chart.points[1].value, chart.kind == .np ? 19 : 0.19)
        }
        let rate = 20.0 / 180
        let pUpper = rate + 3 * sqrt(rate * (1 - rate) / 90)
        let expected: [(Double, Double)] = [(rate, pUpper), (90 * rate, 90 * pUpper),
            (rate, rate + 3 * sqrt(rate / 90.5))]
        for (chart, limits) in zip(charts, expected) {
            let first = try XCTUnwrap(chart.points.first?.limits)
            XCTAssertEqual(first.center, limits.0, accuracy: 1e-12)
            XCTAssertEqual(first.upper, limits.1, accuracy: 1e-12)
        }
        for script in ["CCHART C1;\nSUBGROUP 90.", "PCHART C1 C2;\nSUBGROUP 0.", "NPCHART C1 C2;\nSUBGROUP 90.5."] {
            let issue = try XCTUnwrap(SessionCommands.execute(script, workbook: book, sheetID: id).issue)
            XCTAssertTrue(issue.contains("SUBGROUP"), issue)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: output.reports)).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.map(\.controlCharts), output.reports.map(\.controlCharts))
        XCTAssertEqual(reopened.runs.map(\.parameters),
                       [["Расчётный размер выборки 90"], ["Расчётный размер выборки 90"], ["Расчётный размер выборки 90.5"]])
    }

    func testLaneySessionSelectionStagesAndProjectRoundTrip() throws {
        let csv = """
            Count,Size,Stage,Historical
            2,100,A,1.5
            4,100,A,2.0
            70,100,A,
            8,100,B,
            10,100,B,
            """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Laney charts")
        let id = book.sheets[0].id
        let result = try SessionCommands.execute("""
            UPRI C1 C2;
              OMIT 3;
              SUBGROUP 80.
            PPRI C1 C2;
              HPROCESS C3;
              P 0.03 *;
              ZSIGMA C4;
              OMIT 3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
        XCTAssertEqual(chart.kind, .laneyU)
        XCTAssertEqual(chart.points.compactMap(\.exposure), Array(repeating: 100, count: 5))
        XCTAssertEqual(chart.points[2].value, 0.7)
        let sigmaZ = (0.02 / sqrt(0.06 / 100)) / 1.128
        let coefficient = try XCTUnwrap(result.reports.first?.metrics.last)
        XCTAssertEqual(coefficient.name, "Поправка Лейни (σZ)")
        XCTAssertEqual(coefficient.value, sigmaZ, accuracy: 1e-12)
        let limits = try XCTUnwrap(chart.points[0].limits)
        XCTAssertEqual(limits.center, 0.06, accuracy: 1e-12)
        XCTAssertEqual(limits.upper, 0.06 + 3 * sqrt(0.06 / 80) * sigmaZ, accuracy: 1e-12)
        XCTAssertEqual(chart.points[4].limits, limits)
        XCTAssertEqual(chart.signals.map(\.index), [3])

        let staged = try XCTUnwrap(result.reports.last?.controlCharts?.first)
        XCTAssertEqual(staged.kind, .laneyP)
        XCTAssertEqual(staged.points.filter { $0.startsStage == true }.map(\.index), [1, 4])
        XCTAssertEqual(try XCTUnwrap(staged.points[0].limits?.center), 0.03, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(staged.points[3].limits?.center), 0.09, accuracy: 1e-12)
        let summary = try XCTUnwrap(result.reports.last?.minitabTables?.last)
        XCTAssertEqual(summary.headers.last, "σZ")
        XCTAssertEqual(summary.rows.first?.last?.number, 1.5)
        XCTAssertEqual(summary.rows.last?.last?.number, 2.0)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: book, runs: result.reports)
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.map(\.controlCharts), result.reports.map(\.controlCharts))
        XCTAssertEqual(reopened.runs.map(\.metrics), result.reports.map(\.metrics))
        XCTAssertEqual(reopened.runs.first?.metrics.last, coefficient)
        XCTAssertEqual(reopened.runs.last?.minitabTables?.last, summary)
    }

    private func fixture(_ name: String) throws -> Worksheet {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ATTRIBUTE_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name).MWX")
        return try XCTUnwrap(WorkbookReading.read(file).sheets.first)
    }
}
