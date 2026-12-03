import XCTest
@testable import SigmaCore

final class OrdinalLogisticTests: XCTestCase {
    func testPublishedPatientSatisfaction() throws {
        guard let dir = ProcessInfo.processInfo.environment["MINITAB_ORDINAL_SAMPLES"] else { throw XCTSkip("MINITAB_ORDINAL_SAMPLES") }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath:dir).appendingPathComponent("PatientSatisfaction.MWX"))
        let command = """
        OLOGISTIC 'Return Appointment' = Distance Distance*Distance;
        ORDER "Very Likely" "Somewhat Likely" "Unlikely";
        COEFFICIENTS C5;
        SECOEFFICIENTS C6;
        EPROBABILITY C7-C9;
        NTRIALS C10;
        LOGLIKELIHOOD K1;
        XPWXINVERSE M1.
        """
        let result = try SessionCommands.execute(command,workbook:project.workbook,sheetID:project.workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertFalse(SigmaProject(workbook:result.workbook,runs:result.reports).isOutdated(try XCTUnwrap(result.reports.first)))
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        for (j,reference) in [[6.38671,9.31883,-1.25608,0.0495427],[3.06110,3.15929,0.523879,0.0214636]].enumerated() {
            for (cell,expected) in zip(result.worksheet.columns[4+j].values,reference) {
                XCTAssertEqual(try XCTUnwrap(cell.number),expected,accuracy:0.000006)
            }
        }
        let pairs = tables.first { $0.title == "Меры связи" }
        XCTAssertEqual(pairs?.rows.map { $0[1] },[938,505,56,1499].map(Cell.number))
        let linear = try SessionCommands.execute(command.replacingOccurrences(of:" Distance*Distance",with:""),workbook:project.workbook,sheetID:project.workbook.sheets[0].id)
        XCTAssertNil(linear.issue)
        XCTAssertEqual(linear.reports.first?.minitabTables?.first { $0.title == "Меры связи" }?.rows.map { $0[1] },[832,637,30,1499].map(Cell.number))
        let tests = try XCTUnwrap(tables.first { $0.title == "Критерии согласия" }?.rows)
        XCTAssertEqual(try XCTUnwrap(tests[0][1].number),114.903,accuracy:0.0005)
        XCTAssertEqual(try XCTUnwrap(tests[1][1].number),94.779,accuracy:0.0005)
        XCTAssertEqual(tests[1][2],.number(100))
        XCTAssertEqual(try XCTUnwrap(result.worksheet.resolvedConstant(1)?.value),-66.118,accuracy:0.0005)
        for i in 0..<52 {
            let probabilities = result.worksheet.columns[6...8].compactMap { $0.values[i].number }
            XCTAssertEqual(probabilities.reduce(0,+),1,accuracy:1e-13)
        }
    }

    func testGroupedResponsesAndLinks() throws {
        var book = Workbook(name:"Ordinal",sheets:[])
        let id = try book.addSheet(name:"Data",columns:[
            Column(id:"C1",name:"Y",kind:.numeric,values:[1,2,3,1,2,3].map(Cell.number)),
            Column(id:"C2",name:"X",kind:.text,values:["A","A","A","B","B","B"].map(Cell.text)),
            Column(id:"C3",name:"N",kind:.numeric,values:[9,5,2,4,5,7].map(Cell.number))])
        let setup = "OLOGISTIC Y = X;\nFACTORS X;\nFREQUENCY N;\n"
        for link in ["LOGIT","NORMIT","GOMPIT"] {
            let fit = try SessionCommands.execute(setup + link + ";\nNTRIALS C4;\nCUMPROBABILITY C5 C6.",workbook:book,sheetID:id)
            XCTAssertNil(fit.issue)
            let n = try XCTUnwrap(fit.worksheet.columns.first { $0.id == "C4" })
            XCTAssertEqual(Array(n.values.prefix(2)),[.number(16),.number(16)])
            for i in 0..<2 {
                let p = try XCTUnwrap(fit.worksheet.columns[4].values[i].number)
                XCTAssertLessThan(p,try XCTUnwrap(fit.worksheet.columns[5].values[i].number))
            }
        }
        let invalid = try SessionCommands.execute(setup + "ORDER 1 2 2.",workbook:book,sheetID:id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook,book)
    }
}
