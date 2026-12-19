import XCTest
@testable import SigmaCore

final class CorrelogramTests: XCTestCase {
    func testCommandRetainsWorksheetAndAddsTriangularReport() throws {
        let input = try DelimitedWorkbook.read(Data("A,B,C\n1,4,1\n2,3,2\n3,2,3\n4,1,4".utf8), name: "Columns")
        let result = try SessionCommands.execute("GCORRELATION C1-C3;\nR.", workbook: input, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, input)
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertEqual(result.reports.first?.minitabSourceColumns, ["C1", "C2", "C3"])
        let plot = try XCTUnwrap((result.reports.first?.minitabTables ?? []).compactMap(Correlogram.init(table:)).first)
        XCTAssertEqual(plot.xLabels, ["A", "B"])
        XCTAssertEqual(plot.yLabels, ["B", "C"])
        XCTAssertEqual(plot.coefficients, [[-1], [1, -1]])
        XCTAssertEqual(plot.gradient, .diverging)
        XCTAssertTrue(plot.showsValues)
    }

    func testPanelsChooseGradientAndKeepMissingGroup() throws {
        let data = "X,Y,Area,Shift\n1,10,A,Day\n2,20,A,Day\n3,30,A,Night\n1,30,B,Day\n2,20,B,Night\n3,10,B,Night\n1,,,Day\n2,1,,Day"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Groups")
        let command = "GCORRELATION C1 C2;\nMULTIPLE C3 C4;\nINDEPENDENT."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let panels = (result.reports.first?.minitabTables ?? []).compactMap(Correlogram.init(table:))
        XCTAssertEqual(panels.count, 5)
        let positive = try XCTUnwrap(panels.first { $0.panel == "Area = A" })
        let negative = try XCTUnwrap(panels.first { $0.panel == "Area = B" })
        let missing = try XCTUnwrap(panels.first { $0.panel == "Area = —" })
        XCTAssertEqual(positive.gradient, .ascending)
        XCTAssertEqual(positive.colorRange, 0...1)
        XCTAssertEqual(negative.gradient, .descending)
        XCTAssertEqual(negative.colorRange, -1...0)
        XCTAssertEqual(missing.coefficients, [[nil]])
        XCTAssertTrue(panels.allSatisfy { !$0.showsValues })
        let override = try SessionCommands.execute("GCORRELATION C1 C2;\nMULTIPLE C3;\nGRADIENT;\nSEQUENTIAL -1.",
                                                   workbook: book, sheetID: 0)
        XCTAssertNil(override.issue)
        XCTAssertEqual((override.reports.first?.minitabTables ?? []).compactMap(Correlogram.init(table:)).map(\.gradient),
                       [.descending, .descending, .descending])
    }

    func testLoanApplicantMatchesReferenceAndReopensMPX() throws {
        struct Reference: Decodable {
            struct Pair: Decodable { let x: String; let y: String; let r: Double }
            let names: [String]
            let pairs: [Pair]
        }
        let path = ProcessInfo.processInfo.environment["MINITAB_CORRELOGRAM_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/correlogram"
        let folder = URL(fileURLWithPath: path)
        let worksheet = folder.deletingLastPathComponent().appendingPathComponent("correlation/LoanApplicant.MWX")
        let file = folder.appendingPathComponent("loan-applicant-reference.json")
        guard [worksheet, file].allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("Set MINITAB_CORRELOGRAM_SAMPLES to the reference directory beside correlation/LoanApplicant.MWX.")
        }
        let workbook = try WorkbookReading.read(worksheet)
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: file))
        let output = try SessionCommands.execute("GCORRELATION C1-C8;\nR.", workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let plot = try XCTUnwrap(tables.compactMap(Correlogram.init(table:)).first)
        XCTAssertEqual(plot.xLabels, Array(reference.names.dropLast()))
        XCTAssertEqual(plot.yLabels, Array(reference.names.dropFirst()))
        let pairs = plot.coefficients.enumerated().flatMap { row, values in
            values.enumerated().map { column, r in (plot.xLabels[column], plot.yLabels[row], r) }
        }
        XCTAssertEqual(pairs.count, 28)
        for (pair, expected) in zip(pairs, reference.pairs) {
            XCTAssertEqual(pair.0, expected.x)
            XCTAssertEqual(pair.1, expected.y)
            XCTAssertEqual(try XCTUnwrap(pair.2), expected.r, accuracy: 1e-12)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report])).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, tables)
    }

    func testDecodesCorrelogramAndRejectsInvalidCells() throws {
        let makeTable: ([[Cell]]) -> MinitabProjectTable = { rows in
            MinitabProjectTable(
                section: "GCORRELATION 0 NOSTATS",
                title: nil,
                headers: ["Переменная", "A", "B"],
                rows: rows
            )
        }
        let rows: [[Cell]] = [
            [.text("B"), .number(-1), .missing],
            [.text("C"), .number(0), .number(1)]
        ]

        let correlogram = try XCTUnwrap(Correlogram(table: makeTable(rows)))
        XCTAssertEqual(correlogram.colorRange, -1.0...1.0)
        XCTAssertFalse(correlogram.showsValues)
        XCTAssertEqual(correlogram.coefficients, [[-1], [0, 1]])

        var aboveRange = rows
        aboveRange[1][2] = .number(1.5)
        XCTAssertNil(Correlogram(table: makeTable(aboveRange)))

        var belowRange = rows
        belowRange[0][1] = .number(-1.5)
        XCTAssertNil(Correlogram(table: makeTable(belowRange)))

        var numberInsteadOfFreeCell = rows
        numberInsteadOfFreeCell[0][2] = .number(0)
        XCTAssertNil(Correlogram(table: makeTable(numberInsteadOfFreeCell)))
    }
}
