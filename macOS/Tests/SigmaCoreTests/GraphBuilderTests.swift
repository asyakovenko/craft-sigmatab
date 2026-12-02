import XCTest
@testable import SigmaCore

final class GraphBuilderTests: XCTestCase {
    func testGalleryCandidatesExecuteAgainstTheSameWorksheet() throws {
        let data = """
        Quality,Time,Temp,Operator,Shift
        1,24,350,A,Day
        2,25,360,B,Night
        3,26,350,A,Night
        4,27,380,B,Day
        6,28,365,A,Day
        8,29,375,B,Night
        3,30,380,A,Day
        7,31,385,B,Night
        """
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Graph data")
        let sheet = book.sheets[0]
        let candidates = GraphBuilder.candidates(columns: sheet.columns)
        XCTAssertEqual(Set(candidates.keys), Set(GraphBuilder.Kind.allCases))
        for kind in GraphBuilder.Kind.allCases {
            let input = try XCTUnwrap(candidates[kind])
            let command = try XCTUnwrap(input.command(for: kind, in: sheet))
            let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNil(output.issue, command)
            XCTAssertFalse(output.reports.isEmpty, command)
            XCTAssertEqual(output.workbook, book, command)
            XCTAssertEqual(output.history.count, 1, command)
        }
        XCTAssertNil(GraphBuilder.candidates(columns: [sheet.columns[3]])[.scatter])
        var input = try XCTUnwrap(candidates[.scatter])
        input.fittedLine = true
        let fittedCommand = try XCTUnwrap(input.command(for: .scatter, in: sheet))
        let fitted = try SessionCommands.execute(fittedCommand, workbook: book, sheetID: sheet.id)
        let tables = try XCTUnwrap(fitted.reports.first?.minitabTables)
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertTrue(plot.showsSymbols)
        XCTAssertFalse(plot.regressionLines.isEmpty)
        input.columns[.x] = ["C5"]
        XCTAssertNil(input.command(for: .scatter, in: sheet))
    }
}
