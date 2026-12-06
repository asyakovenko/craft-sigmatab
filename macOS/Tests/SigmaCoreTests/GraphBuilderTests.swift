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

    func testTableSummariesAreIndependentAndPreserveSavedSelections() throws {
        let data = "Group,Shift,Yield,Defects\nA,Day,1,6\nA,Day,2,7\nA,Day,4,8\nA,Day,*,*"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Table")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.secondCategory: ["C1"], .category: ["C2"], .summary: ["C3", "C4"]]
        input.tableStatistics = [.median]
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        let legacy = try decoder.decode(GraphBuilder.Input.self, from: encoder.encode(input))
        XCTAssertNil(legacy.tableSummaries)
        XCTAssertEqual(legacy.tableSummary(for: "C3").statistics, [.median])
        XCTAssertEqual(legacy.tableSummary(for: "C4").statistics, [.median])

        var yield = GraphBuilder.TableSummary(statistics: [.percentile, .between])
        var defects = GraphBuilder.TableSummary(statistics: [.sum, .equal])
        yield.first = "1"
        yield.second = "2,0"
        defects.equalValues = "6 8"
        input.tableSummaries = ["C3": yield, "C4": defects]
        XCTAssertNil(input.command(for: .tabulated, in: sheet))
        yield.percentile = "25"
        input.tableSummaries?["C3"] = yield
        let saved = try decoder.decode(GraphBuilder.Input.self, from: encoder.encode(input))
        let command = try XCTUnwrap(saved.command(for: .tabulated, in: sheet))
        XCTAssertEqual(command.components(separatedBy: ";\n"), [
            "TABLE C1 C2", "ITABLE", "LAYOUT 1 1", "DMISSING C1 C2", "SUMS C4",
            "PERCENTILE 25.0 C3", "PBETWEEN 1.0 2.0 C3", "PEQUAL 6.0 8.0 C4", "COUNTS."
        ])
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.count, 5)
        for (table, expected) in zip(tables, [21, 1, 200 / 3.0, 200 / 3.0, 4]) {
            XCTAssertEqual(try XCTUnwrap(table.rows.first?[1].number), expected, accuracy: 1e-12)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports)).write(to: file)
        let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(restored.worksheetID, sheet.id)
        XCTAssertEqual(restored.minitabTables, tables)
    }
}
