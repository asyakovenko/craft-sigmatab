import XCTest
@testable import SigmaCore

final class TaguchiAnalysisTests: XCTestCase {
    private func sample(_ name: String) throws -> Workbook {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_TAGUCHI_SAMPLES"] else {
            throw XCTSkip("MINITAB_TAGUCHI_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: path).appendingPathComponent(name + ".MWX"))
    }

    func testStaticFitsAndStoredPredictionMatchGolfBall() throws {
        let book = try sample("GolfBall")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let result = try SessionCommands.execute("""
            ROBUST C5 C6 = C1-C4 C1*C2;
              HIGHER;
              TSN;
              TMEANS;
              GSN;
              AMEANS;
              ASN;
              DOE;
              SNRATIO C10;
              MEANS C11.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let sn = try XCTUnwrap(report.minitabTables?.first { $0.title == "Таблица откликов · Отношение сигнал/шум" })
        XCTAssertEqual(sn.rows.last, [.text("Ранг"), .number(3), .number(1), .number(4), .number(2)])
        XCTAssertEqual(try XCTUnwrap(sn.rows[0][2].number), 42.1483859318771, accuracy: 1e-9)
        let regression = try XCTUnwrap(report.minitabTables?.first { $0.section == "Средние" && $0.title == "Коэффициенты" })
        XCTAssertEqual(try XCTUnwrap(regression.rows.first?[1].number), 110.4, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(regression.rows.first?[2].number), 8.0977, accuracy: 1e-3)
        let models = try XCTUnwrap(report.taguchiModels)
        XCTAssertEqual(models.map(\.characteristic), [.sn, .mean])
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.taguchiModels, models)
        let settings: [Cell] = [.text("Liquid"), .number(118), .number(392), .number(0.06)]
        let native = try TaguchiAnalysis.predict(models, levels: Dictionary(uniqueKeysWithValues: zip(["C1", "C2", "C3", "C4"], settings)),
                                                 in: result.worksheet)
        let mean = try XCTUnwrap(native.minitabTables?.first?.rows.first?.last?.number)
        XCTAssertEqual(mean, try models[1].model.predict(settings).value, accuracy: 1e-10)
        XCTAssertEqual(report.worksheetRevision, result.worksheet.dataRevision)
        let prediction = try SessionCommands.execute("""
            OAPREDICT C10 C11 = C1-C4 C1*C2;
              LEVELS "Liquid" 118 392 0.06;
              PFITS C12 C13.
            """, workbook: result.workbook, sheetID: id)
        XCTAssertNil(prediction.issue)
        let output = try XCTUnwrap(prediction.worksheet.columns.first { $0.id == "C13" }?.values.first?.number)
        XCTAssertEqual(output, mean, accuracy: 1e-10)
    }

    func testDynamicFixedReferenceMatchesBasilGrowth() throws {
        let book = try sample("BasilGrowth")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            ROBUST C7-C10 = C1-C5 C1*C3;
              DYNAMIC C6;
              SREF 0;
              YREF 0;
              TSN;
              TSLOPES;
              TSTDS;
              ASN;
              ASLOPES;
              ASTDS;
              SLOPES C11.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let sn = try XCTUnwrap(tables.first { $0.title == "Таблица откликов · Отношение сигнал/шум" })
        XCTAssertEqual(try XCTUnwrap(sn.rows[2][3].number), 9.159997570058731, accuracy: 1e-9)
        let slopes = try XCTUnwrap(tables.first { $0.section == "Наклоны" && $0.title == "Коэффициенты" })
        XCTAssertEqual(try XCTUnwrap(slopes.rows[0][1].number), 0.7153528527910251, accuracy: 1e-9)
        let saved = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C11" })
        XCTAssertEqual(saved.values.compactMap(\.number).count, 8)
        XCTAssertTrue(saved.values[1...3].allSatisfy { $0 == .missing })
        var options = TaguchiAnalysis.Options()
        options.reference = .free
        options.adjusted = true
        let free = try TaguchiAnalysis.analyze(sheet, responseIDs: ["C7", "C8", "C9", "C10"], factorIDs: ["C1", "C2", "C3", "C4", "C5"],
                                              signalID: "C6", options: options)
        XCTAssertEqual(free.observations.count, 8)
        XCTAssertNotEqual(free.observations[0].metrics[.slope], saved.values[0].number)
    }

    func testCustomDefinitionPreservesColumnOrderAndMinitabExport() throws {
        let columns: [Column] = [
            .init(id: "C1", name: "Pressure", kind: .numeric, values: [1, 1, 2, 2].map(Cell.number)),
            .init(id: "C2", name: "Material", kind: .text, values: ["A", "B", "A", "B"].map(Cell.text)),
            .init(id: "C3", name: "Response", kind: .numeric, values: [5, 8, 7, 10].map(Cell.number))
        ]
        let sheet = Worksheet(id: 1, name: "Custom", rowCount: 4, columns: columns)
        let identified = try TaguchiAnalysis.define(in: sheet, factorIDs: ["C2", "C1"])
        XCTAssertEqual(identified.columns, sheet.columns)
        XCTAssertEqual(identified.taguchiPlan?.factors, ["C2", "C1"])
        XCTAssertThrowsError(try TaguchiAnalysis.define(in: sheet, factorIDs: ["C1", "C1"]))
        let data = try MinitabWorksheetWriting.encode(identified)
        let reopened = try XCTUnwrap(WorkbookReading.readMinitab(data, isProject: false).sheets.first)
        XCTAssertEqual(reopened.taguchiPlan, identified.taguchiPlan)
    }
}
