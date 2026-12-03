import XCTest
@testable import SigmaCore

final class MixtureTraceTests: XCTestCase {
    func testFondueTraceMatchesConstrainedCoxAndPiepelEndpoints() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX"))
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            MIXREG C9 = C5 C6 C7 C5*C6 C6*C7 C5*C8 C6*C8 C7*C8;
              PROC C8;
              INUNIT 1;
              DESIGN.
            TRACE C9.
            TRACE C9;
              PIEPEL;
              REFERENCE 0.375 0.125 0.5;
              FHOLD -1;
              MAXIMUM 2 100.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let cox = try XCTUnwrap(result.reports.dropFirst().first?.minitabTables?.first { $0.section == "TRACE · Кривые" })
        let piepel = try XCTUnwrap(result.reports.last?.minitabTables?.first { $0.section == "TRACE · Кривые" })
        let names = ["Emmenthaler", "Gruyere", "Broth"]
        let expectedCox = [47.616883967379394, 35.41195466623525, 71.22725939723558]
        let expectedPiepel = [54.90063348357805, 77.62310485184732, 41.077545303128844]
        for (index, name) in names.enumerated() {
            let coxCurve = cox.rows.filter { $0[0] == .text(name) }
            let piepelCurve = piepel.rows.filter { $0[0] == .text(name) }
            XCTAssertEqual(try XCTUnwrap(coxCurve.first?[2].number), expectedCox[index], accuracy: 1e-8)
            XCTAssertEqual(try XCTUnwrap(piepelCurve.last?[2].number), expectedPiepel[index], accuracy: 1e-8)
            XCTAssertEqual(try XCTUnwrap(coxCurve.first { $0[1] == .number(0) }?[2].number), 56.95864859708975, accuracy: 1e-8)
        }
        XCTAssertEqual(result.workbook, book)

        let plot = try XCTUnwrap(result.reports.last?.minitabTables.flatMap(MixtureTrace.Plot.init))
        XCTAssertEqual(plot.yDomain.upperBound, 100)
        XCTAssertEqual(plot.referenceY, 56.95864859708975, accuracy: 1e-8)
        let native = SigmaProject(workbook: result.workbook, runs: result.reports)
        let reopened = try SigmaProject.decode(native.encode())
        let refit = try SessionCommands.execute("""
            TRACE C9;
              REFERENCE 1;
              FHIGH;
              PSEUDO.
            """, workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(refit.issue)
        let refitTable = try XCTUnwrap(refit.reports.first?.minitabTables?.first { $0.title == MixtureTrace.referenceTitle })
        XCTAssertEqual(refitTable.rows.compactMap { $0[1].number }, [0.6, 0, 0.4])
        let invalid = try SessionCommands.execute("""
            TRACE C9;
              REFERENCE 0.9 0.1 0.
            """, workbook: book, sheetID: sheet.id, availableModels: result.reports)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
        XCTAssertEqual(invalid.workbook, book)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let mpx = try WorkbookReading.openProject(url)
        let mpxPlot = try XCTUnwrap(mpx.runs.compactMap { $0.minitabTables.flatMap(MixtureTrace.Plot.init) }.last)
        XCTAssertEqual(mpxPlot.referenceY, plot.referenceY, accuracy: 1e-8)
        XCTAssertEqual(mpxPlot.curves.map(\.id), names)
    }
}
