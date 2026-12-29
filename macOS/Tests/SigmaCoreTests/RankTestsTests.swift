import XCTest
@testable import SigmaCore

final class RankTestsTests: XCTestCase {
    func testMPXRetainsRankTestsAndFriedmanWithTiesAndOneSidedLimits() throws {
        let data: [[Double]] = [[0, 4, 8, 6, 8, 6, 2, 6, 12, 8, 6, 8], [1, 5, 6, 7, 8, 9, 3, 5, 8, 7, 6, 9],
                                [1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3], [1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4]]
        let columns = data.enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: "Sample \(index + 1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: 12, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let reports = try ["MANN 0.95 C1 C2;\nALTERNATIVE -1\n.", "KRUS C1 C3.", "FRIEDMAN C1 C3 C4."].map { command in
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first)
        }
        XCTAssertNil(reports[0].rankTest?.shift?.lower)
        XCTAssertNotNil(reports[0].rankTest?.shift?.upper)
        XCTAssertNotNil(reports[1].rankTest?.adjusted)
        XCTAssertNotNil(reports[2].friedman?.adjusted)
        var project = SigmaProject(workbook: workbook, runs: reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            for (saved, original) in zip(project.runs, reports) {
                XCTAssertEqual(saved.rankTest, original.rankTest)
                XCTAssertEqual(saved.friedman, original.friedman)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(saved.parameters, original.parameters)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertNil(saved.minitabTables)
                let text = try ResultOutputExport.plainText(saved)
                XCTAssertTrue(text.contains("С поправкой на совпадения"))
                if saved.friedman != nil { XCTAssertTrue(text.contains("Сумма рангов")) }
                if saved.rankTest?.df != nil { XCTAssertTrue(text.contains("меньше 5")) }
                if saved.rankTest?.shift != nil { XCTAssertTrue(text.contains("Ходжеса")) }
                var extra = saved
                extra.minitabOutputText = ["Extra"]
                XCTAssertThrowsError(try ResultOutputExport.plainText(extra))
            }
        }
    }

    func testInvalidRankCountsFailBeforeRenderingOrExport() throws {
        let book = try sample("HighwayPaint")
        let group = RankTests.Group(name: "A", count: Int.max, median: 1, averageRank: 1, z: 0)
        let test = RankTests.Test(statistic: 1, p: 0.3)
        let ranks = RankTests.Result(groups: [group, group], missing: 0, test: test, adjusted: nil, df: 1, shift: nil)
        let treatment = FriedmanTest.Treatment(name: "A", count: Int.max, median: 1, effect: 0, rankSum: 1)
        let fits = try NonparametricFits(response: [1], fitted: [1], origin: 0)
        let friedman = FriedmanTest.Result(treatments: [treatment, treatment], blocks: Int.max, overallMedian: 1,
                                           df: 1, test: test, adjusted: nil, diagnostics: fits)
        let name = book.sheets[0].name
        let reports = [AnalysisRun(title: "Ranks", worksheet: name, inputs: [], metrics: [], rankTest: ranks),
                       AnalysisRun(title: "Friedman", worksheet: name, inputs: [], metrics: [], friedman: friedman)]
        for run in reports {
            let project = SigmaProject(workbook: book, runs: [run])
            XCTAssertThrowsError(try SigmaProject.decode(project.encode()))
            XCTAssertThrowsError(try MinitabProjectWriting.encode(project))
            XCTAssertThrowsError(try ResultOutputExport.plainText(run))
        }
    }

    func testPublishedPaintAndHospitalSamplesRoundTrip() throws {
        let paint = try sample("HighwayPaint")
        let books = try XCTUnwrap(paint.sheets.first).columns
        let mann = try RankTests.mannWhitney(books[0], books[1])
        XCTAssertEqual(mann.groups.map(\.count), [11, 10])
        XCTAssertEqual(mann.groups.map(\.median), [36, 37.6])
        XCTAssertEqual(mann.test.statistic, 76.5)
        XCTAssertEqual(try XCTUnwrap(mann.adjusted).p, 0.001899880927, accuracy: 1e-10)
        let shift = try XCTUnwrap(mann.shift)
        XCTAssertEqual(shift.estimate, -1.85, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(shift.lower), -3, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(shift.upper), -0.9, accuracy: 1e-12)
        XCTAssertEqual(shift.achievedConfidence, 0.955240705424, accuracy: 1e-10)

        let hospitals = try sample("HospitalBeds")
        let columns = try XCTUnwrap(hospitals.sheets.first).columns
        let outcome = try XCTUnwrap(columns.first { $0.name == "Beds" })
        let factor = try XCTUnwrap(columns.first { $0.name == "Hospital" })
        let kw = try RankTests.kruskalWallis(outcome, factor: factor)
        XCTAssertEqual(kw.df, 2)
        XCTAssertEqual(kw.groups.map(\.median), [16, 31, 17])
        XCTAssertEqual(kw.groups.map(\.count), [11, 11, 11])
        XCTAssertEqual(kw.groups[1].averageRank, 23.31818181818, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(kw.groups[1].z), 2.65416725018, accuracy: 1e-10)
        XCTAssertEqual(kw.test.statistic, 7.047642197375, accuracy: 1e-10)
        XCTAssertEqual(kw.test.p, 0.029486548618, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(kw.adjusted).statistic, 7.053535860360, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(kw.adjusted).p, 0.029399784630, accuracy: 1e-10)
        let project = SigmaProject(workbook: hospitals, runs: [
            AnalysisRun(title: "Rank", worksheet: "HospitalBeds", inputs: [], metrics: [], rankTest: kw)
        ])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testMannWhitneyContinuityCorrectionTiesAndDirection() throws {
        let a = column("A", [22, nil, 24, 25, 29, 30])
        let b = column("B", [16, 21, 22, 23])
        let two = try RankTests.mannWhitney(a, b)
        XCTAssertEqual(two.missing, 1)
        XCTAssertEqual(two.test.statistic, 33.5)
        XCTAssertEqual(two.test.p, 0.0500435212487, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(two.adjusted).p, 0.049090116323, accuracy: 1e-11)
        let shift = try XCTUnwrap(two.shift)
        XCTAssertEqual(shift.estimate, 6)
        XCTAssertEqual(shift.lower, 0)
        XCTAssertEqual(shift.upper, 13)
        XCTAssertEqual(shift.achievedConfidence, 0.962665082126, accuracy: 2e-5)
        let greater = try RankTests.mannWhitney(a, b, alternative: .greater)
        let less = try RankTests.mannWhitney(b, a, alternative: .less)
        XCTAssertEqual(try XCTUnwrap(greater.adjusted).p, 0.024545058161, accuracy: 1e-11)
        XCTAssertEqual(greater.adjusted?.p, less.adjusted?.p)
        XCTAssertNil(greater.shift?.upper)
        XCTAssertNil(less.shift?.lower)
        XCTAssertEqual(try XCTUnwrap(greater.shift?.lower), -(try XCTUnwrap(less.shift?.upper)), accuracy: 1e-12)
        XCTAssertThrowsError(try RankTests.mannWhitney(a, column("Constant", [2, 2, nil])))
    }

    func testKruskalWallisUsesCompleteRowsAndTextLabels() throws {
        let y = column("Y", [4, 5, 2, nil, 3, 1, 2, 3, 2, 100])
        let values: [Cell] = [.text("A"), .text("B"), .text("A"), .text("A"), .text("B"),
                              .text("A"), .text("B"), .text("B"), .text("A"), .missing]
        let groups = Column(id: "G", name: "Labels", kind: .text, values: values)
        let result = try RankTests.kruskalWallis(y, factor: groups)
        XCTAssertEqual(result.groups.map(\.name), ["A", "B"])
        XCTAssertEqual(result.groups.map(\.count), [4, 4])
        XCTAssertEqual(result.missing, 2)
        XCTAssertEqual(try XCTUnwrap(result.adjusted).statistic, 1.417721518987, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.adjusted).p, 0.233778794184, accuracy: 1e-10)
        XCTAssertThrowsError(try RankTests.kruskalWallis(column("Y", Array(repeating: 2, count: 10)), factor: groups))
    }

    func testMannWhitneyRetainsLowPartsOfCentralDifferences() throws {
        for power in [0x1p53, 0x1p60, 0x1p500] {
            let a = column("A", [-power, power])
            let b = column("B", [1, 2])
            // The central differences are -power-1 and power-2.
            XCTAssertEqual(try RankTests.mannWhitney(a, b).shift?.estimate, -1.5)
            XCTAssertEqual(try RankTests.mannWhitney(b, a).shift?.estimate, 1.5)
        }
        let tiny = Double.leastNonzeroMagnitude
        let wide = column("A", [-0x1p1023, 0x1p1023])
        XCTAssertEqual(try RankTests.mannWhitney(wide, column("B", [tiny, 2 * tiny])).shift?.estimate, -2 * tiny)
    }

    func testMannWhitneyUsesSmallTailForTwoSidedInterval() throws {
        let a = column("A", (0..<64).map { Double($0) })
        let b = column("B", (0..<64).map { Double($0) / 2 + 0.25 })
        let level = Double(1).nextDown
        let result = try RankTests.mannWhitney(a, b, confidence: level)
        XCTAssertEqual(result.shift?.lower, -14.75)
        XCTAssertEqual(result.shift?.upper, 45.75)
    }

    func testMannWhitneyOnlyRequiresReportedDifferencesToFit() throws {
        let tail = (1...11).map { Double($0) }
        let a = column("A", ([-0x1p1023] + tail).map(Optional.some))
        let b = column("B", ([0x1p1023] + tail).map(Optional.some))
        let shift = try XCTUnwrap(RankTests.mannWhitney(a, b).shift)
        XCTAssertEqual(shift.estimate, -1)
        XCTAssertEqual(shift.lower, -6)
        XCTAssertEqual(shift.upper, 2)
        let x = column("A", [-0x1p1023, 0]), y = column("B", [0, 0x1p1023])
        XCTAssertThrowsError(try RankTests.mannWhitney(x, y))
        let oneSided = try XCTUnwrap(RankTests.mannWhitney(x, y, alternative: .less).shift)
        XCTAssertNil(oneSided.lower)
        XCTAssertEqual(oneSided.upper, 0)
        XCTAssertEqual(oneSided.estimate, -0x1p1023)
    }

    func testMannWhitneySelectsTheCoveredRankWhenCutoffRoundsUp() throws {
        let a = column("A", [1.5, 4]), b = column("B", [1, 2])
        let level = 0.6507323208483307
        XCTAssertEqual(try RankTests.mannWhitney(a, b, confidence: level, alternative: .greater).shift?.lower, -0.5)
        XCTAssertEqual(try RankTests.mannWhitney(a, b, confidence: level.nextDown, alternative: .greater).shift?.lower, 0.5)
        let x = column("X", [2.5, 10]), y = column("Y", [0, 1, 2, 3])
        XCTAssertEqual(try RankTests.mannWhitney(x, y, confidence: 0.7528400267880929).shift?.lower, -0.5)

        // At rank 65,503,353 the actual coverage is 0.949999999999999544...
        let wide = column("X", (0..<2483).map { Double($0 * 65536) })
        let narrow = column("Y", (0..<54016).map { Double($0) })
        let shift = try XCTUnwrap(RankTests.mannWhitney(wide, narrow).shift)
        XCTAssertEqual(shift.lower, 79411576)
        XCTAssertEqual(shift.upper, 83194761)
    }

    func testPairDifferenceSelectionKeepsFloatingPointEndpoints() throws {
        let a = [-2.0, Double.leastNonzeroMagnitude, 4, 1e150]
        let b = [-2.0, 1.0, 12, 1e149]
        let differences = a.flatMap { left in b.map { left - $0 } }.sorted()
        let result = try RankTests.mannWhitney(column("A", a.map(Optional.some)), column("B", b.map(Optional.some)), confidence: 0.93)
        XCTAssertEqual(result.shift?.estimate, (differences[7] + differences[8]) / 2)
        XCTAssertEqual(result.shift?.lower, differences[1])
        XCTAssertEqual(result.shift?.upper, differences[14])
    }

    func testGammaAtLargeShapeAndAtSmallDecisionMargins() throws {
        // Direct integration of the standardized gamma density on each side.
        for (shape, x, lower, reference) in [
            (10_000.0, 10_000.0, false, 0.4986701916600448),
            (1_999_999.0, 1_999_999.0, false, 0.49990596837897283),
            (1e8, 99920000.0, true, 6.115699832192785e-16),
            (1e12, 1000036000000.0, false, 4.248178780784348e-284),
            (1e15, 999999841886117.0, true, 2.866511961616134e-7),
            (1e15, 1000000094868329.8, false, 0.0013498984130716964)
        ] {
            let pair = try ChiSquare.gammaTails(x, shape: shape)
            XCTAssertEqual((lower ? pair.lower : pair.upper) / reference, 1, accuracy: 1e-11)
            XCTAssertEqual(pair.lower + pair.upper, 1, accuracy: 1e-15)
        }
        XCTAssertEqual(try ChiSquare.gammaTails(6629, shape: 10000).lower, Double.leastNonzeroMagnitude)
        XCTAssertEqual(try ChiSquare.gammaTails(14355, shape: 10000).upper, Double.leastNonzeroMagnitude)
        // The unrounded upper tail is 0.05000000000000000887293217642.
        let boundary = try ChiSquare.gammaTails(13099.078856442198, shape: 12911.608571824543)
        XCTAssertGreaterThanOrEqual(boundary.upper, 0.05)
        let twoSided = try ChiSquare.gammaTails(15255.103323979281, shape: 15014)
        XCTAssertLessThan(2 * twoSided.upper, 0.05)
        // Positive gamma series with 73-digit decimal arithmetic.
        XCTAssertGreaterThan(try ChiSquare.survival(233.99426889232492, df: 200), 0.05)
        XCTAssertLessThan(try ChiSquare.survival(2105.1542361646412, df: 2000), 0.05)
        XCTAssertGreaterThan(try ChiSquare.survival(20328.087374787908, df: 19998), 0.05)
    }

    func testChiSquareAcrossDegreesAndTails() throws {
        XCTAssertEqual(try ChiSquare.survival(0.1, df: 2), 0.951229424500714, accuracy: 1e-13)
        XCTAssertEqual(try ChiSquare.survival(2, df: 1), 0.157299207050281, accuracy: 1e-13)
        XCTAssertEqual(try ChiSquare.survival(45, df: 17), 0.000243508258293, accuracy: 1e-13)
        XCTAssertEqual(try ChiSquare.survival(1_000, df: 400) / 3.727281642311205e-53, 1, accuracy: 1e-11)
    }

    func testChiSquareLargeDegreesAndExtremeUpperTail() throws {
        XCTAssertEqual(try ChiSquare.survival(100_000, df: 100_000), 0.49940529189520672, accuracy: 1e-9)
        XCTAssertEqual(try ChiSquare.survival(1_000_000, df: 1_000_000), 0.49981193680339447, accuracy: 1e-9)
        XCTAssertEqual(try ChiSquare.survival(1_400, df: 2) / 9.8596765437593903e-305, 1, accuracy: 1e-11)
    }

    private func column(_ name: String, _ values: [Double?]) -> Column {
        Column(id: name, name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
    }

    private func sample(_ name: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RANK_SAMPLES"] else {
            throw XCTSkip("MINITAB_RANK_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent(name + ".MWX"))
    }
}
