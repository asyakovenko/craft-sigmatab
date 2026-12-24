import XCTest
@testable import SigmaCore

final class ProbabilityDistributionPlotTests: XCTestCase {
    func testDocumentedNormalMiddleAndDiscreteRightTailSurviveProjectExport() throws {
        let workbook = try DelimitedWorkbook.read(Data("Value,Mass\n0,0.2\n4,0.3\n9,0.5".utf8), name: "DPLOT")
        let command = """
            DPLOT;
            DISTRIBUTION;
            NORMAL 12 0.25;
            SHADE 4;
            SHTYPE 2;
            SHVALUE 11.5 12.5;
            DISTRIBUTION;
            DISCRETE C1 C2;
            SHADE 1;
            SHTYPE 2;
            SHVALUE 4.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: file)
        let tables = try XCTUnwrap(WorkbookReading.openProject(file).runs.first?.minitabTables)
        let plot = try XCTUnwrap(ProbabilityDistributionPlot(tables: tables))
        XCTAssertEqual(plot.series.map(\.discrete), [false, true])
        XCTAssertEqual(plot.series[0].points.filter { $0.shadedRegion == 1 }.first?.x, 11.5)
        XCTAssertEqual(plot.series[0].points.filter { $0.shadedRegion == 1 }.last?.x, 12.5)
        XCTAssertEqual(plot.series[1].points.filter { $0.shadedRegion == 1 }.map(\.x), [4, 9])
        let regions = tables.filter { $0.headers == ["Нижняя граница", "Верхняя граница", "Вероятность"] }
        XCTAssertEqual(regions.count, 2)
        let middle = try XCTUnwrap(regions.first?.rows.first)
        XCTAssertEqual(middle[0], .number(11.5))
        XCTAssertEqual(middle[1], .number(12.5))
        XCTAssertEqual(try XCTUnwrap(middle[2].number), 0.9544997361036416, accuracy: 1e-12)
        let right = try XCTUnwrap(regions.last?.rows.first)
        XCTAssertEqual(right[0], .number(4))
        XCTAssertEqual(try XCTUnwrap(right[2].number), 0.8, accuracy: 1e-12)
    }

    func testProbabilityInputUsesRightTailAndSplitsBothTails() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "DPLOT")
        let command = """
            DPLOT;
            DISTRIBUTION;
            NORMAL 0 1;
            SHADE 3;
            SHTYPE 1;
            SHVALUE 0.05;
            DISTRIBUTION;
            EXPONENTIAL 2 3;
            SHADE 1;
            SHTYPE 1;
            SHVALUE 0.01.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let normalTails = try XCTUnwrap(tables.first { $0.section == "Оба хвоста" }).rows
        XCTAssertEqual(normalTails.count, 2)
        XCTAssertEqual(try XCTUnwrap(normalTails[0][1].number), -1.959963984540054, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(normalTails[1][0].number), 1.959963984540054, accuracy: 1e-10)
        for row in normalTails {
            XCTAssertEqual(try XCTUnwrap(row[2].number), 0.025, accuracy: 1e-10)
        }
        let exponential = try XCTUnwrap(tables.first { $0.section == "Правый хвост" }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(exponential[0].number), 3 - 2 * log(0.01), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(exponential[2].number), 0.01, accuracy: 1e-12)
        let invalid = try SessionCommands.execute("DPLOT;\nDISTRIBUTION;\nNORMAL 0 1;\nSHADE 4;\nSHVALUE 0.8 0.2.",
                                                  workbook: workbook, sheetID: 0)
        XCTAssertTrue(invalid.issue?.contains("границы области") == true)
    }

    func testMiddleProbabilityCommandUsesTheTwoOutsideTails() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "DPLOT")
        let command = "DPLOT;\nDISTRIBUTION;\nNORMAL 0 1;\nSHADE 4;\nSHTYPE 1;\nSHVALUE "
        for (input, lower, upper, mass) in [
            ("0.1 0.2", -1.2815515655446004, 0.8416212335729143, 0.7),
            ("0.25 0.25", -0.6744897501960817, 0.6744897501960817, 0.5),
            ("0.4 0.1", -0.2533471031357997, 1.2815515655446004, 0.5)
        ] {
            let result = try SessionCommands.execute(command + input + ".", workbook: workbook, sheetID: 0)
            XCTAssertNil(result.issue, input)
            let row = try XCTUnwrap(result.reports.first?.minitabTables?.last?.rows.first)
            XCTAssertEqual(try XCTUnwrap(row[0].number), lower, accuracy: 1e-10, input)
            XCTAssertEqual(try XCTUnwrap(row[1].number), upper, accuracy: 1e-10, input)
            XCTAssertEqual(try XCTUnwrap(row[2].number), mass, accuracy: 1e-12, input)
        }
        let invalid = try SessionCommands.execute(command + "0.25 0.75.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testAllDistributionsCanBeComparedOrShownSeparately() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,P\n1,1".utf8), name: "DPLOT")
        let options = """
            NORMAL 0 1; UNIFORM -1 1; EXPONENTIAL 3; LOGISTIC 0 1; LAPLACE 0 1; CAUCHY 0 1;
            LNORMAL 0 1 2; LLOGISTIC 0 1; WEIBULL 0.5 2; GAMMA 2 2; BETA 0.5 0.5;
            TRIANGULAR 0 1 2; BINOMIAL 10 0.5; POISSON 2; GEOMETRIC 0.5; NEGBINOMIAL 0.5 2;
            CHISQUARE 2; F 3 10; T 3; DISCRETE C1 C2; INTEGER -2 2; HYPERGEOMETRIC 10 2 3;
            LEXTREME 0 1; SEXTREME 0 1
            """
        let blocks = options.split(separator: ";").map {
            "DISTRIBUTION;\n" + $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        XCTAssertEqual(blocks.count, ContinuousDistribution.allCases.count)
        let command = "DPLOT;\n" + blocks.joined(separator: ";\n")
        let combined = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: 0)
        XCTAssertNil(combined.issue)
        XCTAssertEqual(combined.reports.count, 1)
        let plot = try XCTUnwrap(combined.reports.first?.minitabTables.flatMap(ProbabilityDistributionPlot.init))
        XCTAssertEqual(plot.series.count, blocks.count)
        XCTAssertTrue(plot.series.allSatisfy { $0.points.contains { $0.height > 0 } })
        let separate = try SessionCommands.execute(command + ";\nSEPARATE.", workbook: workbook, sheetID: 0)
        XCTAssertNil(separate.issue)
        XCTAssertEqual(separate.reports.count, blocks.count)
    }

    func testVisibleDensityBoundsMatchTheNineSavedMinitabCurves() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "DPLOT")
        // D65-Domain-Middle-1218.MPX, GraphModels[0].XDataMin/XDataMax, in figure order.
        let normal = (-3.0621656852009425, 3.0622635179866418)
        let cases: [(String, (Double, Double))] = [
            ("NORMAL 0 1", normal),
            ("NORMAL -12 2.5", (-19.655414213002214, -4.344341205033489)),
            ("NORMAL 12 0.25;\nSHADE 4;\nSHTYPE 2;\nSHVALUE 11.5 12.5", (11.234458578699712, 12.765565879496762)),
            ("NORMAL 12000 1", (11996.937834314836, 12003.062263518186)),
            ("T 3", (-5.206183579805301, 5.216595950536573)),
            ("LOGISTIC -4 2", (-16.12923745135842, 8.147228186498733)),
            ("NORMAL 0 1;\nSHADE 4;\nSHTYPE 1;\nSHVALUE 0.1 0.2", normal),
            ("NORMAL 0 1;\nSHADE 4;\nSHTYPE 1;\nSHVALUE 0.25 0.25", normal),
            ("NORMAL 0 1;\nSHADE 3;\nSHTYPE 1;\nSHVALUE 0.01", normal)
        ]
        for (options, (lower, upper)) in cases {
            let result = try SessionCommands.execute("DPLOT;\nDISTRIBUTION;\n\(options).", workbook: workbook, sheetID: 0)
            XCTAssertNil(result.issue, options)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(ProbabilityDistributionPlot.init))
            let points = try XCTUnwrap(plot.series.first?.points)
            XCTAssertEqual(try XCTUnwrap(points.first?.x), lower, accuracy: 1e-7, options)
            XCTAssertEqual(try XCTUnwrap(points.last?.x), upper, accuracy: 1e-7, options)
        }
    }

    func testAutomaticBarRangeMatchesMinitabPeakCutoff() throws {
        // Minitab 22.6, D65-Bars-1219.MPX and D65-Cuts-1219.MPX.
        let cases: [(ContinuousDistribution, Double, Double, ClosedRange<Int>)] = [
            (.binomial, 100, 0.1, 2...20), (.poisson, 50, 1, 29...74),
            (.geometric, 0.9951, 1, 1...1), (.geometric, 0.995, 1, 1...2),
            (.geometric, 0.9949, 1, 1...2), (.geometric, 0.1, 1, 1...51)
        ]
        for (kind, first, second, expected) in cases {
            let distribution = ProbabilityDistributionPlot.Distribution(
                kind: kind, first: first, second: second, third: 0, table: nil,
                countTrials: kind == .geometric, label: "DPLOT")
            let tables = try distribution.tables(shade: nil, cancellation: {})
            let plot = try XCTUnwrap(ProbabilityDistributionPlot(tables: tables))
            XCTAssertEqual(plot.series.first?.points.map(\.x), expected.map(Double.init))
        }
    }

    func testRareDiscreteTailsRetainMassAtFractionalCutoffs() throws {
        // Sum P(X=k) directly, independently of the cumulative distribution functions.
        let poisson20 = exp(-1.0) / 2_432_902_008_176_640_000.0
        var poissonTail = poisson20, term = poisson20
        for k in 21...45 { term /= Double(k); poissonTail += term }
        let cases: [(ContinuousDistribution, Double, Double, Double, Double, Double)] = [
            (.poisson, 1, 0, 19.5, poissonTail, poisson20),
            (.binomial, 60, 0.5, 59.5, pow(0.5, 60), pow(0.5, 60))
        ]
        for (kind, first, second, cutoff, tail, single) in cases {
            let distribution = ProbabilityDistributionPlot.Distribution(
                kind: kind, first: first, second: second, third: 0, table: nil, countTrials: false, label: "DPLOT")
            for (region, bounds, expected) in [(ProbabilityDistributionPlot.Region.right, [cutoff], tail),
                                                (.middle, [cutoff, cutoff + 1], single)] {
                let tables = try distribution.tables(shade: .init(region: region, byX: true, values: bounds), cancellation: {})
                let mass = try XCTUnwrap(tables.last?.rows.first?[2].number)
                XCTAssertEqual(mass, expected, accuracy: expected * 1e-12)
            }
        }
    }

    func testRareRightTailProbabilitySelectsFirstDiscreteQuantile() throws {
        // Smallest k with P(X > k) <= 1e-19, from direct sums of the discrete masses.
        let cases: [(ContinuousDistribution, Double, Double, Bool, Double)] = [
            (.poisson, 1, 0, false, 20), (.binomial, 100, 0.5, false, 92),
            (.geometric, 0.5, 1, false, 63), (.geometric, 0.5, 1, true, 64)
        ]
        for (kind, first, second, trials, expected) in cases {
            let distribution = ProbabilityDistributionPlot.Distribution(
                kind: kind, first: first, second: second, third: 0, table: nil, countTrials: trials, label: "DPLOT")
            let tables = try distribution.tables(shade: .init(region: .right, byX: false, values: [1e-19]), cancellation: {})
            XCTAssertEqual(tables.last?.rows.first?[0].number, expected)
            let plot = try XCTUnwrap(ProbabilityDistributionPlot(tables: tables))
            XCTAssertEqual(plot.series.first?.points.first { $0.shadedRegion == 1 }?.x, expected)
        }
    }

    func testDiscreteQuantilesIncludeExactTailBoundary() throws {
        let p = pow(0.5, 60.0)
        for kind in [ContinuousDistribution.geometric, .binomial] {
            let distribution = ProbabilityDistributionPlot.Distribution(
                kind: kind, first: kind == .binomial ? 60 : 0.5, second: kind == .binomial ? 0.5 : 1,
                third: 0, table: nil, countTrials: false, label: "DPLOT")
            for (probability, expected) in [(p.nextDown, 60.0), (p, 59.0), (p.nextUp, 59.0)] {
                let shade = ProbabilityDistributionPlot.Shade(region: .right, byX: false, values: [probability])
                let tables = try distribution.tables(shade: shade, cancellation: {})
                XCTAssertEqual(tables.last?.rows.first?[0].number, expected)
            }
        }
    }

    func testDiscreteGridIncludesFarTailAndPreservesSmallMass() throws {
        for trials in [false, true] {
            let distribution = ProbabilityDistributionPlot.Distribution(
                kind: .geometric, first: 0.5, second: 1, third: 0, table: nil, countTrials: trials, label: "Geometric")
            for cutoff in [14.0, 14.5, 60.0] {
                let tables = try distribution.tables(shade: .init(region: .right, byX: true, values: [cutoff]), cancellation: {})
                let plot = try XCTUnwrap(ProbabilityDistributionPlot(tables: tables))
                let points = try XCTUnwrap(plot.series.first?.points)
                XCTAssertEqual(points.first { $0.shadedRegion == 1 }?.x, ceil(cutoff))
                // Minitab 22.6, D65-Discrete-1219.MPX, figures 2 and 6 (total trials).
                if trials && cutoff < 15 {
                    XCTAssertEqual(points.map(\.x), (1...Int(ceil(cutoff))).map(Double.init))
                    for point in points {
                        XCTAssertEqual(point.height, pow(0.5, point.x), accuracy: 1e-12)
                    }
                }
                let tail = pow(0.5, ceil(cutoff) - (trials ? 1 : 0))
                let mass = try XCTUnwrap(tables.last?.rows.first?[2].number)
                XCTAssertEqual(mass, tail, accuracy: tail * 1e-12)
            }
            let middle = try distribution.tables(shade: .init(region: .middle, byX: true, values: [60, 61]), cancellation: {})
            let expected = 0.75 * pow(0.5, trials ? 59.0 : 60.0)
            XCTAssertEqual(try XCTUnwrap(middle.last?.rows.first?[2].number), expected, accuracy: expected * 1e-12)
            XCTAssertThrowsError(try distribution.tables(shade: .init(region: .right, byX: true, values: [5002]), cancellation: {}))
        }
    }

    func testAutomaticDensityBoundsKeepAnExplicitFarTailCutoff() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "DPLOT")
        let result = try SessionCommands.execute("DPLOT;\nDISTRIBUTION;\nNORMAL 0 1;\nSHADE 1;\nSHTYPE 2;\nSHVALUE 6.",
                                                 workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let plot = try XCTUnwrap(ProbabilityDistributionPlot(tables: tables))
        let points = try XCTUnwrap(plot.series.first?.points)
        XCTAssertTrue(points.contains { $0.x == 6 && $0.shadedRegion == 1 })
        let row = try XCTUnwrap(tables.last?.rows.first)
        XCTAssertEqual(try XCTUnwrap(row[2].number), 9.865876450376946e-10, accuracy: 1e-20)
    }

    func testImportedDistributionPlotRequiresSupportedShadeRegions() {
        func plot(_ regions: [Int]) -> MinitabDistributionPlot {
            let points = regions.enumerated().map {
                ProbabilityDistributionPlot.Point(x: Double($0.offset), height: 1, shadedRegion: $0.element)
            }
            return MinitabDistributionPlot(points: points, shadeLabels: [], subtitles: [], footnotes: [])
        }
        for regions in [[0, 0], [1, 1], [0, 0, 1, 1], [1, 1, 0, 0], [0, 1, 1, 0], [1, 2, 2], [1, 0, 2]] {
            XCTAssertTrue(plot(regions).isValid, "\(regions)")
        }
        for regions in [[1, 0, 1], [2, 0, 1], [0, 2], [1, 2, 0], [2, 2]] {
            XCTAssertFalse(plot(regions).isValid, "\(regions)")
        }
    }

    func testImportedDistributionPlotKeepsRepeatedXInsideOneShadeRegion() {
        func plot(_ points: [ProbabilityDistributionPlot.Point]) -> MinitabDistributionPlot {
            MinitabDistributionPlot(points: points, shadeLabels: [], subtitles: [], footnotes: [])
        }
        XCTAssertTrue(plot([
            .init(x: 0, height: 1, shadedRegion: 0),
            .init(x: 1, height: 1, shadedRegion: 0),
            .init(x: 1, height: 2, shadedRegion: 0),
            .init(x: 2, height: 1, shadedRegion: 1),
            .init(x: 2, height: 0.5, shadedRegion: 1),
            .init(x: 3, height: 1, shadedRegion: 1),
        ]).isValid)
        XCTAssertFalse(plot([
            .init(x: 0, height: 1, shadedRegion: 0),
            .init(x: 1, height: 1, shadedRegion: 0),
            .init(x: 1, height: 2, shadedRegion: 1),
            .init(x: 2, height: 1, shadedRegion: 1),
        ]).isValid)
    }
}
