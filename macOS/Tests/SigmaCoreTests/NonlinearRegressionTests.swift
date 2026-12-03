import XCTest
@testable import SigmaCore

final class NonlinearRegressionTests: XCTestCase {
    func testOriginalCopperExpansion() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_NONLINEAR_SAMPLES"] else { throw XCTSkip("MINITAB_NONLINEAR_SAMPLES") }
        let sample = try WorkbookReading.openProject(URL(fileURLWithPath:folder).appendingPathComponent("CopperExpansion.MWX"))
        let command = """
        NLINEAR;
        RESPONSE Expansion;
        CONTINUOUS Kelvin;
        PARAMETER "b1" 1;
        PARAMETER "b2" -0.1;
        PARAMETER "b3" 0.005;
        PARAMETER "b4" -1e-6;
        PARAMETER "b5" -0.005;
        PARAMETER "b6" 0.001;
        PARAMETER "b7" -1e-7;
        EXPECTATION (b1+b2*'Kelvin'+b3*'Kelvin'^2+b4*'Kelvin'^3)/(1+b5*'Kelvin'+b6*'Kelvin'^2+b7*'Kelvin'^3);
        SPARAMETERS C3;
        SSEPARAMETERS C4.
        """
        let result = try SessionCommands.execute(command,workbook:sample.workbook,sheetID:sample.workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let summary = try XCTUnwrap(tables.first { $0.title == "Сводка модели" }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(summary[1].number),1.53243828536,accuracy:1e-8)
        XCTAssertEqual(summary[0],.number(15))
        XCTAssertEqual(summary[2],.number(229))
        let lack = try XCTUnwrap(tables.first { $0.title == "Проверка адекватности" })
        XCTAssertEqual(try XCTUnwrap(lack.rows[1][5].number),0.678736,accuracy:1e-5)
        let coeff = result.worksheet.columns[2].values
        let expected = [1.07764,-0.122693,0.00408638,-1.42627e-6,-0.00576099,0.000240537,-1.23144e-7]
        for (cell,value) in zip(coeff,expected) { XCTAssertEqual(try XCTUnwrap(cell.number),value,accuracy:abs(value)*1e-5) }
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[3].values[0].number),0.170702,accuracy:1e-6)
    }

    func testProfileIntervalAndPredictionLimits() throws {
        var book = Workbook(name:"Intervals",sheets:[])
        let x = [1.0,2,3,4,5], y = [4.2,7.6,12.3,16.4,19.5]
        let id = try book.addSheet(name:"Data",columns:[
            Column(id:"C1",name:"X",kind:.numeric,values:x.map(Cell.number)),
            Column(id:"C2",name:"Y",kind:.numeric,values:y.map(Cell.number))])
        let command = "NLINEAR;\nRESPONSE Y;\nCONTINUOUS X;\nPARAMETER b 1;\nEXPECTATION b^2*X;\nCI;\nPCONTINUOUS 6;\nPFITS C3;\nCLIMITS C4 C5;\nPLIMITS C6 C7."
        let fit = try SessionCommands.execute(command,workbook:book,sheetID:id)
        XCTAssertNil(fit.issue)
        let tables = try XCTUnwrap(fit.reports.first?.minitabTables)
        let estimates = try XCTUnwrap(tables.first { $0.title == "Оценки параметров" }?.rows.first)
        let xx = LinearRegression.dot(x,x), slope = LinearRegression.dot(x,y)/xx
        let mse = y.indices.reduce(0.0) { $0 + pow(y[$1]-slope*x[$1],2) }/4
        let t = try StudentT.inverseSurvival(0.025,df:4)
        let half = t*sqrt(mse/xx)
        XCTAssertEqual(try XCTUnwrap(estimates[3].number),sqrt(slope-half),accuracy:1e-7)
        XCTAssertEqual(try XCTUnwrap(estimates[4].number),sqrt(slope+half),accuracy:1e-7)
        let mean = 6*slope, pi = t*sqrt(mse*(1+36/xx))
        let expected = [mean,mean-6*half,mean+6*half,mean-pi,mean+pi]
        for (c,v) in zip(fit.worksheet.columns.dropFirst(2),expected) {
            XCTAssertEqual(try XCTUnwrap(c.values.first?.number),v,accuracy:1e-7)
        }
    }

    func testLockedParameterWeightedRowsAndFailureAtomicity() throws {
        var book = Workbook(name:"NLINEAR",sheets:[])
        let id = try book.addSheet(name:"Data",columns:[
            Column(id:"C1",name:"X",kind:.numeric,values:[1,2,3,4,5].map(Cell.number)),
            Column(id:"C2",name:"Y",kind:.numeric,values:[5,8,11,14,999].map(Cell.number)),
            Column(id:"C3",name:"W",kind:.numeric,values:[1,1,2,1,0].map(Cell.number))])
        let command = "NLINEAR;\nRESPONSE Y;\nCONTINUOUS X;\nPARAMETER a 2;\nPARAMETER b 0 3;\nEXPECTATION a+b*X;\nLOCK a;\nWEIGHT W;\nMARQUARDT;\nFITS C4."
        let fit = try SessionCommands.execute(command,workbook:book,sheetID:id)
        XCTAssertNil(fit.issue)
        XCTAssertEqual(fit.worksheet.columns.last?.values,[.number(5),.number(8),.number(11),.number(14),.missing])
        let invalid = try SessionCommands.execute(command.replacingOccurrences(of:"LOCK a;",with:"LOCK a b;"),workbook:book,sheetID:id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook,book)
    }
}
