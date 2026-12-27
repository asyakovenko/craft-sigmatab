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

    func testPairDifferenceSelectionKeepsFloatingPointEndpoints() throws {
        let a = [-2.0, Double.leastNonzeroMagnitude, 4, 1e150]
        let b = [-2.0, 1.0, 12, 1e149]
        let differences = a.flatMap { left in b.map { left - $0 } }.sorted()
        let result = try RankTests.mannWhitney(column("A", a.map(Optional.some)), column("B", b.map(Optional.some)), confidence: 0.93)
        XCTAssertEqual(result.shift?.estimate, (differences[7] + differences[8]) / 2)
        XCTAssertEqual(result.shift?.lower, differences[1])
        XCTAssertEqual(result.shift?.upper, differences[14])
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
