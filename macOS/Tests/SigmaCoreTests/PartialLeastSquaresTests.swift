import XCTest
@testable import SigmaCore

final class PartialLeastSquaresTests: XCTestCase {
    func sample(_ name: String, command: String) throws -> SessionCommands.Result {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_PLS_SAMPLES"] else { throw XCTSkip("MINITAB_PLS_SAMPLES") }
        let sample = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent(name))
        let result = try SessionCommands.execute(command,workbook:sample.workbook,sheetID:try XCTUnwrap(sample.workbook.sheets.first).id)
        XCTAssertNil(result.issue)
        return result
    }

    func testSoybeanExternalPredictions() throws {
        let result = try sample("SoybeanFlour.MWX",command:"PLS C89 C90 = C1-C88;\nPCONTINUOUS C91-C178;\nRESPONSE C179 C180;\nPFITS C181 C182;\nPSEFITS C183 C184.")
        let expected = [14.51843958,18.73718787,0.38884063,0.37845938]
        for (i,v) in expected.enumerated() {
            let col = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C" + String(181+i) })
            XCTAssertEqual(try XCTUnwrap(col.values.first?.number),v,accuracy:1e-6)
        }
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let tests = tables.filter { $0.title == "Проверочная выборка" }
        XCTAssertEqual(tests.count,2)
        for (t,ref) in zip(tests,[0.906451,0.762701]) { XCTAssertEqual(try XCTUnwrap(t.rows.first?.first?.number),ref,accuracy:1e-5) }
    }

    func testWineLeaveOneOut() throws {
        let products = (2...17).map { "C1*C" + String($0) }.joined(separator:" ")
        let result = try sample("WineAroma.MWX",command:"PLS C18 = C1-C17 " + products + ";\nXVALIDATION 1;\nGSELECTIONPLOT.")
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.first?.rows.first?.last,.number(4))
        let plot = try XCTUnwrap(tables.first { $0.section == PartialLeastSquares.selectionPlot })
        XCTAssertEqual(plot.rows.count,10)
        XCTAssertEqual(try XCTUnwrap(plot.rows[3][4].number),18.16833358,accuracy:1e-6)
        XCTAssertEqual(try XCTUnwrap(plot.rows[3][2].number),6.65187316,accuracy:1e-6)
    }

    func testCategoricalPredictionAndInvalidComponentCount() throws {
        var book = Workbook(name:"PLS",sheets:[])
        let id = try book.addSheet(name:"Данные",columns:[
            Column(id:"C1",name:"X",kind:.numeric,values:[1,2,3,4,5,6].map(Cell.number)),
            Column(id:"C2",name:"Группа",kind:.text,values:["A","B","A","B","A","B"].map(Cell.text)),
            Column(id:"C3",name:"Y",kind:.numeric,values:[2,6,6,10,10,14].map(Cell.number))])
        let prefix = "PLS C3 = C1 C2;\n"
        let result = try SessionCommands.execute(prefix + "PCONTINUOUS 7;\nPCATEGORICAL \"B\";\nPFITS C4.",workbook:book,sheetID:id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.last?.values.first?.number),16,accuracy:1e-8)
        let invalid = try SessionCommands.execute(prefix + "NCOMP 3.",workbook:book,sheetID:id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook,book)
    }
}
