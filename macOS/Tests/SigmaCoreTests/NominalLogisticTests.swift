import XCTest
@testable import SigmaCore

final class NominalLogisticTests: XCTestCase {
    func testTeachingMethodsAndProjectRoundTrip() throws {
        guard let dir = ProcessInfo.processInfo.environment["MINITAB_NOMINAL_SAMPLES"] else { throw XCTSkip("MINITAB_NOMINAL_SAMPLES") }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath:dir).appendingPathComponent("TeachingMethods.MWX"))
        let command = """
        NLOGISTIC Subject = 'Teaching Method' Age;
        FACTORS 'Teaching Method';
        BRIEF 3;
        COEFFICIENTS C4;
        SECOEFFICIENTS C5;
        EPROBABILITY C6-C8;
        NOCCUR C9-C11;
        NTRIALS C12;
        XPWXINVERSE M1;
        LOGLIKELIHOOD K1.
        """
        let result = try SessionCommands.execute(command,workbook:project.workbook,sheetID:project.workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let sheet = result.worksheet
        let coefficients = [-1.12266,-0.563115,0.124674,-13.8485,2.76992,1.01354]
        let errors = [4.56425,0.937591,0.401079,7.24256,1.37209,0.584494]
        for i in coefficients.indices {
            XCTAssertEqual(try XCTUnwrap(sheet.columns[3].values[i].number),coefficients[i],accuracy:0.00005)
            XCTAssertEqual(try XCTUnwrap(sheet.columns[4].values[i].number),errors[i],accuracy:0.00005)
        }
        let tables = try XCTUnwrap(report.minitabTables)
        let gof = try XCTUnwrap(tables.first { $0.title == "Критерии согласия" })
        for (row,v) in zip(gof.rows,[6.95295,7.88622]) {
            XCTAssertEqual(try XCTUnwrap(row[1].number),v,accuracy:0.000005)
            XCTAssertEqual(row[2],.number(10))
        }
        let test = try XCTUnwrap(tables.first { $0.title == "Проверка равенства всех наклонов нулю" }?.rows.first)
        XCTAssertEqual(test[0],.number(4))
        XCTAssertEqual(try XCTUnwrap(test[1].number),12.825,accuracy:0.0005)
        XCTAssertEqual(try XCTUnwrap(sheet.resolvedConstant(1)?.value),-26.446,accuracy:0.0005)
        for i in 0..<8 {
            XCTAssertEqual(sheet.columns[5...7].compactMap { $0.values[i].number }.reduce(0,+),1,accuracy:1e-12)
            XCTAssertEqual(sheet.columns[8...10].compactMap { $0.values[i].number }.reduce(0,+),sheet.columns[11].values[i].number)
        }
        let fitted = SigmaProject(workbook:result.workbook,runs:[report])
        XCTAssertFalse(fitted.isOutdated(report))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mpx")
        defer { try? FileManager.default.removeItem(at:url) }
        try MinitabProjectWriting.encode(fitted).write(to:url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.inputs,report.inputs)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.first { $0.title == gof.title }?.rows,gof.rows)
        XCTAssertEqual(try reopened.workbook.sheets[0].matrixColumns(1).count,6)
    }
}
