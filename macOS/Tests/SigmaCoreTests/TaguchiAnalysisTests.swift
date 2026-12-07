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

    func testROBUSTOnlyDisplaysExplicitlyRequestedResponseTables() throws {
        let cases = [
            ("GolfBall", "ROBUST C5 C6 = C1-C4;\nHIGHER", "TMEANS", TaguchiAnalysis.Characteristic.mean),
            ("BasilGrowth", "ROBUST C7-C10 = C1-C5;\nDYNAMIC C6;\nNOREF", "TSLOPES", TaguchiAnalysis.Characteristic.slope)
        ]
        for (sampleName, main, tableOption, characteristic) in cases {
            let book = try sample(sampleName)
            let sheet = try XCTUnwrap(book.sheets.first)
            let command = main + ";\nASN;\nDOE;\nGSN"
            let noTables = try SessionCommands.execute(command + ".", workbook: book, sheetID: sheet.id)
            let selected = try SessionCommands.execute(command + ";\n" + tableOption + ".", workbook: book, sheetID: sheet.id)
            XCTAssertNil(noTables.issue)
            XCTAssertNil(selected.issue)
            let without = try XCTUnwrap(noTables.reports.first)
            let with = try XCTUnwrap(selected.reports.first)
            let all = try XCTUnwrap(with.minitabTables)
            let tables = all.filter { $0.title?.hasPrefix("Таблица откликов") == true }
            XCTAssertEqual(tables.compactMap(\.title), ["Таблица откликов · " + characteristic.title])
            XCTAssertEqual(without.minitabTables, all.filter { !tables.contains($0) })
            XCTAssertNotNil(without.taguchiModels?.first)
            XCTAssertEqual(without.taguchiModels, with.taguchiModels)
            var expectedBook = book
            var expectedSheet = sheet
            expectedSheet.minitabIdentity?.taguchiSettings = noTables.worksheet.minitabIdentity?.taguchiSettings
            try expectedBook.replaceSheet(expectedSheet, preservingRevisionWhenAppending: true)
            XCTAssertEqual(noTables.workbook, expectedBook)
            let previousTables = TaguchiAnalysis.importedInputs(in: sheet)?.settings.tables
            XCTAssertEqual(TaguchiAnalysis.importedInputs(in: noTables.worksheet)?.settings.tables, previousTables ?? [])
            let reopened = try SigmaProject.decode(SigmaProject(workbook: book, runs: [without]).encode())
            XCTAssertEqual(reopened.runs.first?.minitabTables, without.minitabTables)
        }
    }

    func testImportedStorageReusesROBUSTAndAppendsNamedOutputs() throws {
        let originalBook = try sample("GolfBall")
        var source = try XCTUnwrap(originalBook.sheets.first)
        let original = try XCTUnwrap(source.minitabIdentity?.taguchiSettings)
        var flags = try XCTUnwrap(JSONSerialization.jsonObject(with: original.document) as? [String: Any])
        for key in ["SSN", "SMeans", "SSlope", "Fits", "SResiduals", "DesignMatrix", "Hi", "ASN", "AMeans"] {
            flags[key] = true
        }
        source.minitabIdentity?.taguchiSettings = .init(
            document: try JSONSerialization.data(withJSONObject: flags), columnNames: original.columnNames,
            rowCount: original.rowCount, layout: original.layout, compatibleRevision: original.compatibleRevision)
        var book = originalBook
        try book.replaceSheet(source)
        let storage = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: source)?.settings.storage)
        XCTAssertEqual(storage, [.ratio, .mean, .fits, .standardizedResiduals, .leverage, .matrix])

        func run(_ workbook: Workbook) throws -> SessionCommands.Result {
            let sheet = try XCTUnwrap(workbook.sheets.first)
            let settings = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: sheet)?.settings)
            let commands = try TaguchiAnalysis.storageCommands(settings.storage, in: sheet,
                                                               dynamic: false, models: settings.models ?? [])
            return try SessionCommands.execute(
                (["ROBUST C5 C6 = C1-C4", "HIGHER", "ASN", "AMEANS", "DOE"] + commands.options).joined(separator: ";\n")
                    + "." + (commands.followup.map { "\n" + $0 } ?? ""),
                workbook: workbook, sheetID: sheet.id)
        }

        let result = try run(book)
        XCTAssertNil(result.issue)
        XCTAssertEqual(Array(result.worksheet.columns.prefix(source.columns.count)), source.columns)
        let additions = Array(result.worksheet.columns.dropFirst(source.columns.count))
        let expected = ["SNRA", "MEAN", "HI", "FITS_SN", "FITS_MEANS", "SRES_SN", "SRES_MEANS"]
        XCTAssertEqual(additions.map(\.name), expected.map { $0 + "1" })
        XCTAssertEqual(try XCTUnwrap(additions.first?.numbers.first ?? nil), 47.626955202944494, accuracy: 1e-10)
        XCTAssertEqual(result.worksheet.matrixName(1), "XMAT1")
        XCTAssertEqual(try result.worksheet.matrixColumns(1).map { $0.values.count }, Array(repeating: 8, count: 5))
        XCTAssertEqual(result.reports.first?.worksheetRevision, result.worksheet.dataRevision)

        let persisted = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let repeatResult = try run(persisted.workbook)
        XCTAssertNil(repeatResult.issue)
        XCTAssertEqual(Array(repeatResult.worksheet.columns.prefix(result.worksheet.columns.count)), result.worksheet.columns)
        XCTAssertEqual(repeatResult.worksheet.columns.suffix(expected.count).map(\.name), expected.map { $0 + "2" })
        XCTAssertEqual(repeatResult.worksheet.matrixName(2), "XMAT2")
        XCTAssertEqual(try repeatResult.worksheet.matrixColumns(1), try result.worksheet.matrixColumns(1))
    }

    func testDesignWithReducedModelStoresCooksDistanceUsingNativeSpelling() throws {
        let book = try sample("GolfBall")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let command = """
            ROBUST C5 C6 = C1 C2;
              DESIGN C1-C4;
              HIGHER;
              ASN;
              DOE;
              COOKD C12.
            """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let table = try XCTUnwrap(report.minitabTables?.first { $0.title == "Характеристики опытов" })
        XCTAssertEqual(Array(table.headers.dropFirst().prefix(4)), Array(book.sheets[0].columns.prefix(4).map(\.name)))
        XCTAssertEqual(table.rows.count, 8)
        XCTAssertEqual(report.taguchiModels?.first?.model.predictors.map(\.id), ["C1", "C2"])
        let distances = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C12" })
        XCTAssertEqual(try XCTUnwrap(distances.values.first?.number), 0.03464763666717927, accuracy: 1e-10)

        let alias = try SessionCommands.execute(command.replacingOccurrences(of: "COOKD", with: "COOK"),
                                                workbook: book, sheetID: id)
        XCTAssertNil(alias.issue)
        XCTAssertEqual(alias.worksheet.columns.first { $0.id == "C12" }, distances)

        let duplicate = try SessionCommands.execute(command.replacingOccurrences(of: "COOKD C12.", with: "COOKD C12;\nCOOK C13."),
                                                    workbook: book, sheetID: id)
        XCTAssertNotNil(duplicate.issue)
        XCTAssertEqual(duplicate.workbook, book)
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

    func testResidualFourPackUsesRequestedResidualTypeAndSurvivesProjectReopen() throws {
        let book = try sample("GolfBall")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let result = try SessionCommands.execute("""
            ROBUST C5 C6 = C1 C2;
              DESIGN C1-C4;
              HIGHER;
              ASN;
              RTYPE 3;
              GFOURPACK.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        let reopened = try SigmaProject.decode(project.encode())
        let table = try XCTUnwrap(reopened.runs.first?.minitabTables?.first { $0.section == BalancedANOVA.residualSection })
        let (charts, fits, residuals) = try XCTUnwrap(BalancedANOVA.residualPlots(table))
        XCTAssertEqual(table.headers.first, TaguchiAnalysis.Characteristic.sn.title)
        XCTAssertEqual(try XCTUnwrap(fits.first ?? nil), 45.5839890015321, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(residuals.first ?? nil), 0.378899360123878, accuracy: 1e-10)
        XCTAssertEqual(charts.normal?.count, 8)
        XCTAssertNotNil(charts.histogram)
        XCTAssertTrue(charts.showFits)
        XCTAssertTrue(charts.showOrder)
        let layout = try XCTUnwrap(BalancedANOVA.residualReport(table))
        XCTAssertTrue(layout.fourPack)
        XCTAssertNil(layout.orderAxis)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let imported = try WorkbookReading.openProject(file)
        let saved = try XCTUnwrap(imported.runs.compactMap(\.minitabTables).flatMap { $0 }.first { $0 == table })
        XCTAssertEqual(BalancedANOVA.residualReport(saved)?.fourPack, true)

        let separate = try SessionCommands.execute("""
            ROBUST C5 C6 = C1 C2;
              DESIGN C1-C4;
              HIGHER;
              ASN;
              RTYPE 3;
              GHISTOGRAM;
              GNORMAL;
              GFITS;
              GORDER.
            """, workbook: book, sheetID: id)
        XCTAssertNil(separate.issue)
        let individualTable = try XCTUnwrap(separate.reports.first?.minitabTables?.first {
            $0.section == BalancedANOVA.residualSection
        })
        let individual = try XCTUnwrap(BalancedANOVA.residualReport(individualTable))
        XCTAssertFalse(individual.fourPack)
        XCTAssertEqual(individual.residuals, residuals)
    }

    func testDynamicResidualPlotsKeepOriginalRowsAndUseExplicitOrderColumn() throws {
        let original = try sample("BasilGrowth")
        let sheet = try XCTUnwrap(original.sheets.first)
        let order = Column(id: "C20", name: "Sequence", kind: .numeric,
                           values: (1...sheet.rowCount).map { .number(Double(100 + $0)) })
        let book = Workbook(name: original.name, sheets: [
            Worksheet(id: sheet.id, name: sheet.name, rowCount: sheet.rowCount, columns: sheet.columns + [order])
        ])
        let command = """
            ROBUST C7-C10 = C1-C5 C1*C3;
              DYNAMIC C6;
              ASLOPES;
              RTYPE 2;
              SRESIDUALS C21;
              GVARIABLE C6;
              GORDER C20.
            """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.section == BalancedANOVA.residualSection })
        let (charts, _, residuals) = try XCTUnwrap(BalancedANOVA.residualPlots(table))
        let stored = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C21" })
        XCTAssertEqual(residuals, stored.values.map(\.number))
        let activeRows = residuals.indices.filter { residuals[$0] != nil }
        XCTAssertEqual(activeRows, Array(stride(from: 0, to: sheet.rowCount, by: 4)))
        let sequence = try XCTUnwrap(charts.variables.first { $0.name == "Sequence" })
        XCTAssertEqual(activeRows.map { sequence.values[$0] }, activeRows.map { order.values[$0].number })
        XCTAssertEqual(charts.variables.count, 2)

        let combined = try SessionCommands.execute(command.replacingOccurrences(of: "GORDER C20.", with: "GFOURPACK C20."),
                                                   workbook: book, sheetID: sheet.id)
        XCTAssertNil(combined.issue)
        let combinedTable = try XCTUnwrap(combined.reports.first?.minitabTables?.first {
            $0.section == BalancedANOVA.residualSection
        })
        let packed = try XCTUnwrap(BalancedANOVA.residualReport(combinedTable))
        XCTAssertTrue(packed.fourPack)
        XCTAssertTrue(packed.diagnostics.showOrder)
        XCTAssertEqual(packed.orderAxis?.name, "Sequence")
        XCTAssertEqual(packed.orderAxis?.values, order.values)
        XCTAssertEqual(packed.diagnostics.variables.map(\.name), charts.variables.filter { $0.name != "Sequence" }.map(\.name))
        XCTAssertEqual(packed.residuals, residuals)

        let conflict = try SessionCommands.execute(command.replacingOccurrences(of: "GORDER C20.", with: "GORDER C20;\nGFOURPACK."),
                                                   workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(conflict.issue)
        XCTAssertEqual(conflict.workbook, book)
    }

    func testSignalScatterUsesEveryMeasurementAndRanksPanelsBySignalToNoise() throws {
        let book = try sample("BasilGrowth")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            ROBUST C7-C10 = C1-C5;
              DYNAMIC C6;
              SREF 0;
              YREF 0;
              GSCATTER.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        let reopened = try SigmaProject.decode(project.encode())
        let plots = try XCTUnwrap(reopened.runs.first?.minitabTables?.filter { $0.section == "Тагути · Отклик от сигнала" })
        XCTAssertEqual(plots.compactMap(\.title), [21, 29, 5, 13, 25, 17, 9, 1].map { "Строка \($0)" })
        XCTAssertEqual(plots.reduce(0) { $0 + $1.rows.count - 1 }, 128)
        let best = try XCTUnwrap(plots.first)
        let stats = try XCTUnwrap(best.rows.first)
        XCTAssertEqual(try XCTUnwrap(stats[0].number), 7.104303387327687, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(stats[1].number), 0.9264081812469512, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(stats[2].number), 0.4088718510032192, accuracy: 1e-9)
        XCTAssertEqual(Array(best.rows[1].prefix(2)), [.number(3), .number(2.901079043)])
        XCTAssertEqual(try XCTUnwrap(best.rows[1][2].number), 2.7792245437408536, accuracy: 1e-9)

        let staticBook = try sample("GolfBall")
        let staticSheet = try XCTUnwrap(staticBook.sheets.first)
        let invalid = try SessionCommands.execute("ROBUST C5 C6 = C1-C4;\nGSCATTER.",
                                                  workbook: staticBook, sheetID: staticSheet.id)
        let baseline = try SessionCommands.execute("ROBUST C5 C6 = C1-C4.", workbook: staticBook, sheetID: staticSheet.id)
        XCTAssertNil(baseline.issue)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, staticBook)
    }

    func testInteractionMatrixRespectsSpecifiedAxesAndKeepsSelectedPairs() throws {
        let book = try sample("GolfBall")
        let sheet = try XCTUnwrap(book.sheets.first)
        let base = "ROBUST C5 C6 = C1-C4 C1*C2 C1*C3;\nHIGHER;\nGSN"
        let result = try SessionCommands.execute(base + ";\nINTROWS C1;\nINTCOLS C3 C2.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        let reopened = try SigmaProject.decode(project.encode())
        let tables = try XCTUnwrap(reopened.runs.first?.minitabTables)
        let group = try XCTUnwrap(tables.firstIndex { $0.section == "Тагути · Матрица взаимодействий" })
        let axes = tables[group]
        XCTAssertEqual(axes.rows, [
            [.text(sheet.columns[0].name), .text(sheet.columns[2].name)],
            [.missing, .text(sheet.columns[1].name)]
        ])
        let panels = tables.dropFirst(group + 1).prefix { $0.section == RawEffectsPlot.panelSection }
        XCTAssertEqual(panels.map { Array($0.headers.prefix(2)) }, [
            [sheet.columns[2].name, sheet.columns[0].name],
            [sheet.columns[1].name, sheet.columns[0].name]
        ])
        let first = try XCTUnwrap(panels.first)
        XCTAssertEqual(first.rows.count, 4)
        XCTAssertEqual(Array(first.rows[0].prefix(2)), [.number(392), .text("Liquid")])
        XCTAssertEqual(try XCTUnwrap(first.rows[0][2].number), 41.119542897910435, accuracy: 1e-9)

        let standard = try SessionCommands.execute(base + ".", workbook: book, sheetID: sheet.id)
        XCTAssertNil(standard.issue)
        XCTAssertTrue(standard.reports.first?.minitabTables?.contains { $0.section == "Тагути · Матрица взаимодействий" } == true)
        let separate = try SessionCommands.execute(base + ";\nINTSEP.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(separate.issue)
        XCTAssertEqual(separate.reports.first?.minitabTables?.filter { $0.section == RawEffectsPlot.optionsSection }.count, 3)

        for suffix in ["INTROWS C1;\nINTSEP.", "INTROWS C4.", "INTCOLS C2 C2."] {
            let invalid = try SessionCommands.execute(base + ";\n" + suffix, workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(invalid.issue, suffix)
            XCTAssertEqual(invalid.workbook, book)
        }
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
