import XCTest
@testable import SigmaCore

final class CorrespondenceTests: XCTestCase {
    typealias Analysis = CorrespondenceAnalysis

    func testExportProfilesUseCorrectMarginsAndDistinctTitles() throws {
        let sheet = try workbook("A,B,C\n2,3,5\n6,4,0\n").sheets[0]
        let table = try Analysis.Table.contingency(sheet.columns)
        var display = Analysis.Display()
        display.tables = Analysis.TableKind.allCases
        let result = try Analysis.fit(table, display: display)
        let tables = result.exportTables
        XCTAssertEqual(Set(tables.compactMap(\.title)).count, tables.count)
        let rows = try XCTUnwrap(tables.first { $0.title == "Профили строк" })
        let columns = try XCTUnwrap(tables.first { $0.title == "Профили столбцов" })
        XCTAssertEqual(rows.rows[0][1], .number(0.2))
        XCTAssertEqual(columns.rows[0][1], .number(0.25))
        XCTAssertEqual(try XCTUnwrap(columns.rows[0][2].number), 0.75, accuracy: 1e-14)
        XCTAssertEqual(columns.rows[0].last, .number(0.4))
        let counts = try XCTUnwrap(tables.first { $0.title == "Частоты" })
        XCTAssertEqual(counts.rows.last, [.text("Итого"), .number(8), .number(7), .number(5), .number(20)])
        for table in tables { try table.validate() }
    }

    func testResearchFundingReferenceAndSupplementaryProfiles() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_CORRESPONDENCE_SAMPLES"] else {
            throw XCTSkip("MINITAB_CORRESPONDENCE_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: root).appendingPathComponent("ResearchFunding.MWX")
        let sheet = try XCTUnwrap(WorkbookReading.read(input).sheets.first)
        let source = sheet.columns
        let table = try Analysis.Table.contingency(Array(source.prefix(5)), rowNames: source[5], columnNames: source[6])
        let rows = try Analysis.Supplement.read(Array(source[7...8]), names: source[9], count: 5)
        let result = try Analysis.fit(table, supplementaryRows: rows)
        XCTAssertEqual(result.count, 796)
        XCTAssertEqual(result.chiSquare, 65.97150761575995, accuracy: 1e-10)
        XCTAssertEqual(result.pValue, 0.0016843180681037136, accuracy: 1e-12)
        XCTAssertEqual(result.totalInertia, 0.08287877841175872, accuracy: 1e-12)
        XCTAssertEqual(result.spectrum.count, 4)
        XCTAssertEqual(result.retained, 2)
        XCTAssertEqual(result.spectrum[1].cumulative, 0.8385, accuracy: 0.00005)
        XCTAssertEqual(result.rows[0].quality, 0.916, accuracy: 0.0005)
        XCTAssertEqual(result.rows[0].principal[1], -0.303, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(result.rows[3].contribution[0]), 0.413, accuracy: 0.0005)
        XCTAssertEqual(result.columns[4].principal[1], 0.292, accuracy: 0.0005)
        XCTAssertEqual(result.supplementaryRows.map(\.name), ["Museums", "MathSci"])
        XCTAssertEqual(result.supplementaryRows[0].principal[0], 0.3143202936233353, accuracy: 1e-12)
        XCTAssertEqual(result.supplementaryRows[0].principal[1], -0.3809510775318592, accuracy: 1e-12)
        XCTAssertEqual(result.supplementaryRows[0].quality, 0.556, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(result.supplementaryRows[0].contribution[1]), 0.318, accuracy: 0.0005)
        XCTAssertEqual(result.value(.rowProfiles, row: 0, column: 0), 3.0 / 85, accuracy: 1e-12)
        XCTAssertEqual(result.value(.expected, row: 0, column: 0), 85.0 * 31 / 796, accuracy: 1e-12)
        let stored = result.output(.rowPrincipal)
        XCTAssertEqual(stored.count, result.retained)
        XCTAssertEqual(stored[0].values.count, 12)
        XCTAssertEqual(stored[0].values[10].number, result.supplementaryRows[0].principal[0])
        let workbook = Workbook(name: "ResearchFunding", sheets: [sheet])
        let store = try SessionCommands.execute("""
            CA C1-C5;
              CONTINGENCY;
              RSUPPLEMENTARY C8-C9;
              RPCOORDINATES C11-C12.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(store.issue)
        XCTAssertEqual(store.worksheet.rowCount, 12)
        let report = try XCTUnwrap(store.reports.first)
        let saved = SigmaProject(workbook: store.workbook, runs: store.reports)
        XCTAssertFalse(saved.isOutdated(report))
        var modified = store.worksheet
        try modified.editCell(row: 0, columnID: "C1", text: "7")
        var changed = saved.workbook
        try changed.replaceSheet(modified, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true)
        XCTAssertTrue(SigmaProject(workbook: changed, runs: saved.runs).isOutdated(report))
        let overwrite = try SessionCommands.execute("""
            CA C1-C5;
              CONTINGENCY;
              RSUPPLEMENTARY C8-C9;
              RPCOORDINATES C1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(overwrite.issue)
        let overwritten = SigmaProject(workbook: overwrite.workbook, runs: overwrite.reports)
        XCTAssertTrue(overwritten.isOutdated(try XCTUnwrap(overwrite.reports.first)))
        let baseline = try Analysis.fit(table)
        XCTAssertEqual(baseline.spectrum, result.spectrum)
        XCTAssertEqual(baseline.rows, result.rows)
    }

    func testCrossedCategoriesAndContingencyStorage() throws {
        let data = try workbook("R,R2,C,C2\nB,2,X,u\nA,1,X,u\nA,2,Y,u\nB,2,Y,v\nA,1,X,v\nB,1,Y,v\n")
        let worksheet = try XCTUnwrap(data.sheets.first)
        let run = try SessionCommands.execute("""
            CA C1-C4;
              RCROSS;
              CCROSS;
              NCOMPONENTS 3;
              CTABLE;
              CHISQUARE;
              SPLOT;
              AXES 2 1, 3 2;
              SVTB C5-C8;
              CSCOORDINATES C9-C10.
            """, workbook: data, sheetID: worksheet.id)
        XCTAssertNil(run.issue)
        let report = try XCTUnwrap(run.reports.first)
        let result = try XCTUnwrap(report.correspondence)
        XCTAssertEqual(result.table.rowNames, ["A / 1", "A / 2", "B / 1", "B / 2"])
        XCTAssertEqual(result.table.columnNames, ["X / u", "X / v", "Y / u", "Y / v"])
        XCTAssertEqual(result.table.frequencies, [[1, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1], [1, 0, 0, 1]])
        XCTAssertEqual(result.display.axes, [.init(x: 1, y: 2), .init(x: 2, y: 3)])
        XCTAssertEqual(run.worksheet.columns.first { $0.id == "C5" }?.sampleNumbers, [1, 0, 0, 1])
        XCTAssertEqual(run.worksheet.columns.first { $0.id == "C9" }?.sampleNumbers, result.output(.columnStandard)[0].sampleNumbers)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertFalse(project.isOutdated(report))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let invalid = try SessionCommands.execute("""
            CA C1-C4;
              RCROSS;
              CCROSS;
              RPCOORDINATES C5;
              CPCOORDINATES C5.
            """, workbook: data, sheetID: worksheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, data)
    }

    func testColumnSupplementOnRectangularInputAndInertiaConservation() throws {
        let data = try workbook("A,B,C,D,Extra\n4,4,2,2,1\n2,3,4,6,3\n")
        let columns = try XCTUnwrap(data.sheets.first).columns
        let table = try Analysis.Table.contingency(Array(columns.prefix(4)))
        let extras = try Analysis.Supplement.read([columns[4]], count: 2)
        let fit = try Analysis.fit(table, supplementaryColumns: extras)
        XCTAssertEqual(fit.retained, 1)
        XCTAssertEqual(fit.display.axes, [.init(x: 1, y: nil)])
        let extra = try XCTUnwrap(fit.supplementaryColumns.first)
        let barycenter = try zip([0.25, 0.75], fit.rows).reduce(0.0) {
            $0 + $1.0 * (try XCTUnwrap($1.1.standard[0]))
        }
        XCTAssertEqual(extra.principal[0], barycenter, accuracy: 1e-12)
        XCTAssertEqual(fit.spectrum[0].inertia, fit.totalInertia, accuracy: 1e-12)
        let sum = fit.rows.indices.reduce(0.0) { total, row in
            total + fit.columns.indices.reduce(0.0) { $0 + fit.value(.inertia, row: row, column: $1) }
        }
        XCTAssertEqual(sum, 1, accuracy: 1e-12)
    }

    func testIndependentAndInvalidInputs() throws {
        let independent = Analysis.Table(rowNames: ["A", "B"], columnNames: ["X", "Y"], frequencies: [[1, 2], [2, 4]])
        let fit = try Analysis.fit(independent)
        XCTAssertEqual(fit.totalInertia, 0, accuracy: 1e-20)
        XCTAssertEqual(fit.pValue, 1, accuracy: 1e-10)
        XCTAssertEqual(fit.rows[0].standard, [nil])
        XCTAssertThrowsError(try Analysis.fit(independent, components: 2))
        XCTAssertThrowsError(try Analysis.fit(independent, cancellation: { throw CancellationError() }))
        let zero = Analysis.Table(rowNames: ["A", "B"], columnNames: ["X", "Y"], frequencies: [[0, 2], [0, 4]])
        XCTAssertThrowsError(try Analysis.fit(zero))
        let fractional = Analysis.Table(rowNames: ["A", "B"], columnNames: ["X", "Y"], frequencies: [[1.5, 2], [2, 3]])
        XCTAssertThrowsError(try Analysis.fit(fractional))
        let incomplete = try XCTUnwrap(workbook("A,B\nx,a\nx,\ny,b\n").sheets.first)
        XCTAssertThrowsError(try Analysis.Table.categories(rows: [incomplete.columns[0]], columns: [incomplete.columns[1]]))
    }

    private func workbook(_ csv: String) throws -> Workbook {
        try DelimitedWorkbook.read(Data(csv.utf8), name: "Таблица")
    }
}
