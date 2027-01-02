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

    func testReusedTaguchiOutputsKeepOnlyTheNewFitCurrentAfterReopening() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: root).appendingPathComponent("releases/20261218_TAGUCHI_ACCEPTANCE/A5-Storage-native.MPX")
        let original = try WorkbookReading.openProject(url)
        let id = try XCTUnwrap(original.workbook.sheets.first?.id)
        let main = "ROBUST C5 C6 = C1-C4 C1*C2;\n"
        let first = try SessionCommands.execute(main + "HIGHER;\nTSN;\nSNRATIO C30.", workbook: original.workbook, sheetID: id)
        XCTAssertNil(first.issue)
        XCTAssertEqual(TaguchiAnalysis.importedInputs(in: first.worksheet)?.settings.goal, .larger)
        var edited = first.workbook
        try edited.sheets[0].editCell(row: 0, columnID: "C5", text: "248")
        let command = main + "LOWER;\nTSN;\nASN;\nAMEANS;\nDOE;\nSNRATIO C30."
        let second = try SessionCommands.execute(command, workbook: edited, sheetID: id)
        XCTAssertNil(second.issue)
        let project = SigmaProject(workbook: second.workbook, runs: first.reports + second.reports)
        let saved = try SigmaProject.decode(project.encode())
        let sheet = try XCTUnwrap(saved.workbook.sheets.first)
        let current = try XCTUnwrap(saved.runs.last)
        XCTAssertTrue(saved.isOutdated(try XCTUnwrap(saved.runs.first)))
        XCTAssertFalse(saved.isOutdated(current))
        XCTAssertEqual(TaguchiAnalysis.importedInputs(in: sheet)?.settings.goal, .smaller)
        XCTAssertNotEqual(sheet.minitabIdentity?.taguchiSettings?.compatibleRevision, sheet.dataRevision)
        XCTAssertEqual(try XCTUnwrap(sheet.columns.first { $0.id == "C30" }?.values[0].number), -47.64924812861643, accuracy: 1e-11)
        let levels: [String: Cell] = ["C1": .text("Liquid"), "C2": .number(118), "C3": .number(392), "C4": .number(0.06)]
        let output = try TaguchiAnalysis.predict(XCTUnwrap(current.taguchiModels), levels: levels, in: sheet)
        XCTAssertEqual(try XCTUnwrap(output.minitabTables?.first?.rows.first?.last?.number), 276.3875, accuracy: 1e-10)
    }

    func testTaguchiOutputCannotRefreshAChangedAnalysisInput() throws {
        let book = try sample("GolfBall")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let first = try SessionCommands.execute("ROBUST C5 C6 = C1-C4 C1*C2;\nHIGHER;\nSNRATIO C30.", workbook: book, sheetID: id)
        XCTAssertNil(first.issue)
        for target in ["C5", "C2", "C30;\nGORDER C30", "C30;\nGVARIABLE C30", "C30"] {
            var input = first.workbook
            if target == "C30" {
                let formula = try SessionCommands.execute("FORMULA C5 = C30 + 1.", workbook: input, sheetID: id)
                XCTAssertNil(formula.issue)
                input = formula.workbook
            }
            let command = "ROBUST C5 C6 = C1-C4 C1*C2;\nLOWER;\nTSN;\nASN;\nAMEANS;\nDOE;\nSNRATIO " + target + "."
            let result = try SessionCommands.execute(command, workbook: input, sheetID: id)
            XCTAssertNil(result.issue, target)
            let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            XCTAssertTrue(saved.isOutdated(try XCTUnwrap(saved.runs.last)), target)
            XCTAssertNil(TaguchiAnalysis.importedInputs(in: saved.workbook.sheets[0]), target)
        }
    }

    func testReusedSlopeDestinationDistinguishesOutputFromSignal() throws {
        let book = try sample("BasilGrowth")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let main = "ROBUST C7-C10 = C1-C5;\nDYNAMIC C6;\n"
        let first = try SessionCommands.execute(main + "SREF 7;\nSLOPES C30.", workbook: book, sheetID: id)
        XCTAssertNil(first.issue)
        for column in ["C30", "C6"] {
            let second = try SessionCommands.execute(main + "NOREF;\nSLOPES \(column).", workbook: first.workbook, sheetID: id)
            XCTAssertNil(second.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: second.workbook, runs: first.reports + second.reports).encode())
            XCTAssertTrue(saved.isOutdated(try XCTUnwrap(saved.runs.first)))
            XCTAssertEqual(saved.isOutdated(try XCTUnwrap(saved.runs.last)), column == "C6")
            let inputs = TaguchiAnalysis.importedInputs(in: saved.workbook.sheets[0])
            if column == "C6" {
                XCTAssertNil(inputs)
            } else {
                XCTAssertEqual(inputs?.settings.reference, .free)
                XCTAssertEqual(inputs?.signalID, "C6")
            }
        }
    }

    func testImportedGolfBallRestoresSelectedModelsAfterReopen() throws {
        let book = try sample("GolfBall")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
        ROBUST C5 C6 = C1-C4 C1 * C2;
          DESIGN C1-C4;
          NOMTWO;
          TSN;
          TMEANS;
          ASN;
          AMEANS;
          FITS C7 C8.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook).encode())
        let restored = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: XCTUnwrap(reopened.workbook.sheets.first)))
        XCTAssertEqual(restored.settings.models, [.sn, .mean])
        XCTAssertEqual(restored.settings.tables, [.sn, .mean])
        XCTAssertEqual(restored.interactionTerms, ["C1*C2"])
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

    func testGroupedROBUSTStoresEachModelInItsOwnColumns() throws {
        let book = try sample("GolfBall")
        let input = try XCTUnwrap(book.sheets.first)
        let main = "ROBUST C5 C6 = C1-C4;\nNOMTWO;\n"
        let grouped = """
            AMEANS;
              FITS C9;
              RESIDUALS C11;
              COEFFICIENTS C13;
            ASN;
              FITS C8;
              RESIDUALS C10;
              COEFFICIENTS C12;
            SNRATIO C7.
            """
        let flat = """
            ASN;
            AMEANS;
            SNRATIO C7;
            FITS C8 C9;
            RESIDUALS C10 C11;
            COEFFICIENTS C12 C13.
            """
        let expected = try SessionCommands.execute(main + flat, workbook: book, sheetID: input.id)
        let actual = try SessionCommands.execute(main + grouped, workbook: book, sheetID: input.id)
        XCTAssertNil(expected.issue)
        XCTAssertNil(actual.issue)
        XCTAssertEqual(actual.worksheet.columns.map(\.id), (1...13).map { "C\($0)" })
        XCTAssertEqual(actual.worksheet.columns, expected.worksheet.columns)
        XCTAssertEqual(actual.lastColumnID, "C7")
        XCTAssertNotEqual(expected.worksheet.columns[7].values, expected.worksheet.columns[8].values)
        XCTAssertEqual(actual.worksheet.columns.suffix(2).map(\.dataRowCount), [5, 5])

        let single = try SessionCommands.execute(main + "ASN;\nFITS C8;\nAMEANS.",
                                                 workbook: book, sheetID: input.id)
        XCTAssertNil(single.issue)
        XCTAssertEqual(single.worksheet.columns.last, expected.worksheet.columns[7])

        for invalid in [
            grouped.replacingOccurrences(of: "FITS C9;", with: "FITS C9;\nFITS C14;"),
            grouped.replacingOccurrences(of: "FITS C9;", with: "FITS C8;"),
            grouped.replacingOccurrences(of: "SNRATIO C7.", with: "SNRATIO C7;\nFITS C14 C15.")
        ] {
            let rejected = try SessionCommands.execute(main + invalid, workbook: book, sheetID: input.id)
            XCTAssertNotNil(rejected.issue)
            XCTAssertEqual(rejected.worksheet, input)
            XCTAssertTrue(rejected.reports.isEmpty)
        }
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

    func testDynamicSignalOnlyReferenceMatchesMinitabAndLegacyAlias() throws {
        let book = try sample("BasilGrowth")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let base = "ROBUST C7-C10 = C1-C5;\nDYNAMIC C6;\n%@;\nADJUST;\nLOGSTD;\nSNRATIO C11;\nTSN."
        func run(_ reference: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(String(format: base, reference), workbook: book, sheetID: id)
        }
        let native = try run("SREF 7")
        let legacy = try run("EACHREF 7")
        let fixed = try run("SREF 7;\nYREF 0")
        XCTAssertNil(native.issue)
        XCTAssertNil(legacy.issue)
        XCTAssertNil(fixed.issue)
        let nativeValue = try XCTUnwrap(native.worksheet.columns.first { $0.id == "C11" }?.values.first?.number)
        let legacyValue = try XCTUnwrap(legacy.worksheet.columns.first { $0.id == "C11" }?.values.first?.number)
        XCTAssertEqual(nativeValue, -10.7464, accuracy: 0.0001)
        XCTAssertEqual(nativeValue, legacyValue, accuracy: 1e-10)
        XCTAssertNotEqual(nativeValue, fixed.worksheet.columns.first { $0.id == "C11" }?.values.first?.number)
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
        XCTAssertTrue(layout.connectsOrder)
        XCTAssertEqual(layout.orderAxis?.values, (1...8).map { .number(Double($0)) })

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

    func testReducedModelGroupingSurvivesReopenWithoutResidualPlots() throws {
        let workbook = try sample("GolfBall")
        let sheetID = try XCTUnwrap(workbook.sheets.first?.id)
        for count in 2...4 {
            let design = count == 2 ? "" : "DESIGN C1-C\(count);\n"
            let result = try SessionCommands.execute("ROBUST C5 C6 = C1 C2;\n\(design)HIGHER;\nTSN.",
                                                     workbook: workbook, sheetID: sheetID)
            XCTAssertNil(result.issue)
            let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let inputs = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: reopened.workbook.sheets[0]))
            XCTAssertEqual(inputs.factorIDs, ["C1", "C2"])
            XCTAssertEqual(inputs.groupingIDs, (1...count).map { "C\($0)" })
        }
    }

    func testResidualOrderMatchesMinitabWithTiesAndMissingValues() throws {
        let workbook = try sample("GolfBall")
        let sheetID = try XCTUnwrap(workbook.sheets.first?.id)
        let sequence: [Cell] = [.number(30), .number(10), .number(80), .number(20), .missing,
                                .number(70), .number(50), .number(40)]
        let prefix = "ROBUST C5 C6 = C1 C2;\nDESIGN C1-C4;\nHIGHER;\nASN;\nRTYPE 1;\n"
        let expectedResiduals = [2.0429662014124395, 1.2360931886240816, -3.037211717275447, -0.24184767276108943,
                                 4.906494789362689, -8.18555417939923, 8.015293452547187, -4.736234062510658]
        for (command, expectedOrder, packed, fifth) in [
            ("GORDER C10;\nGVARIABLE C10.", [3, 1, 7, 2, 8, 6, 5, 4], false, Cell.missing),
            ("GORDER C4.", [1, 5, 2, 6, 7, 3, 8, 4], false, Cell.missing),
            ("GFOURPACK C4.", [1, 5, 2, 6, 7, 3, 8, 4], true, .missing),
            ("GORDER C10.", [3, 1, 8, 2, 6, 7, 5, 4], false, .number(60))
        ] {
            var workbook = workbook
            var sequence = sequence
            sequence[4] = fifth
            workbook.sheets[0].columns.append(.init(id: "C10", name: "Sequence", kind: .numeric, values: sequence))
            let result = try SessionCommands.execute(prefix + command, workbook: workbook, sheetID: sheetID)
            XCTAssertNil(result.issue)
            let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let restored = try XCTUnwrap(reopened.workbook.sheets.first)
            let inputs = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: restored))
            XCTAssertEqual(inputs.factorIDs, ["C1", "C2"])
            XCTAssertEqual(inputs.groupingIDs, ["C1", "C2", "C3", "C4"])
            XCTAssertEqual(inputs.residualOrderID, command.contains("C10") ? "C10" : "C4")
            XCTAssertEqual(inputs.settings.residuals.fourPack, packed)
            XCTAssertEqual(inputs.settings.residuals.variableIDs, command.contains("GVARIABLE") ? ["C10"] : [])
            XCTAssertEqual(inputs.settings.residuals.plots.contains(.order), !packed)
            let reset = try SessionCommands.execute(prefix + "GORDER.", workbook: reopened.workbook, sheetID: sheetID)
            XCTAssertNil(reset.issue)
            let defaults = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: reset.worksheet))
            XCTAssertNil(defaults.residualOrderID)
            XCTAssertTrue(defaults.settings.residuals.plots.contains(.order))
            let table = try XCTUnwrap(reopened.runs.first?.minitabTables?.first { $0.section == BalancedANOVA.residualSection })
            let layout = try XCTUnwrap(BalancedANOVA.residualReport(table))
            XCTAssertTrue(layout.diagnostics.showOrder, command)
            XCTAssertTrue(layout.connectsOrder, command)
            XCTAssertEqual(layout.fourPack, packed, command)
            XCTAssertEqual(layout.orderAxis?.values, expectedOrder.map { .number(Double($0)) }, command)
            XCTAssertEqual(layout.residuals.count, expectedResiduals.count, command)
            for (actual, expected) in zip(layout.residuals, expectedResiduals) {
                XCTAssertEqual(try XCTUnwrap(actual), expected, accuracy: 1e-10, command)
            }
            var destination = workbook
            let imported = try destination.appendImportedWorksheets(from: reopened)
            let importedID = try XCTUnwrap(destination.sheets.last?.id)
            let duplicateID = try destination.duplicateSheet(id: importedID)
            let saved = try SigmaProject.decode(SigmaProject(workbook: destination, runs: imported).encode())
            let report = try XCTUnwrap(saved.runs.first)
            XCTAssertEqual(report.worksheetID, importedID)
            XCTAssertNotEqual(report.id, reopened.runs.first?.id)
            XCTAssertFalse(saved.isOutdated(report))
            XCTAssertEqual(report.minitabTables, reopened.runs.first?.minitabTables)
            for id in [importedID, duplicateID] {
                let copy = try XCTUnwrap(saved.workbook.sheets.first { $0.id == id })
                let restoredInputs = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: copy))
                XCTAssertEqual(restoredInputs.residualOrderID, inputs.residualOrderID, command)
                XCTAssertEqual(restoredInputs.groupingIDs, inputs.groupingIDs, command)
                let residuals = restoredInputs.settings.residuals
                XCTAssertEqual(residuals.type, inputs.settings.residuals.type, command)
                XCTAssertEqual(residuals.fourPack, packed, command)
                XCTAssertEqual(residuals.plots, inputs.settings.residuals.plots, command)
                XCTAssertEqual(residuals.variableIDs, inputs.settings.residuals.variableIDs, command)
            }
            if command.contains("GVARIABLE") {
                let variable = try XCTUnwrap(layout.diagnostics.variables.first)
                XCTAssertEqual(layout.diagnostics.variables.count, 1)
                XCTAssertEqual(variable.name, "Sequence")
                XCTAssertEqual(variable.values, sequence.map(\.number))
            }
        }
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
        let individual = try XCTUnwrap(BalancedANOVA.residualReport(table))
        let ranks = try XCTUnwrap(individual.orderAxis?.values)
        XCTAssertTrue(individual.connectsOrder)
        XCTAssertEqual(ranks.compactMap(\.number), (1...activeRows.count).map(Double.init))
        XCTAssertTrue(ranks.indices.filter { ranks[$0] != .missing }.elementsEqual(activeRows))
        XCTAssertEqual(charts.variables.map(\.name), [sheet.columns[5].name])

        let combined = try SessionCommands.execute(command.replacingOccurrences(of: "GORDER C20.", with: "GFOURPACK C20."),
                                                   workbook: book, sheetID: sheet.id)
        XCTAssertNil(combined.issue)
        let combinedTable = try XCTUnwrap(combined.reports.first?.minitabTables?.first {
            $0.section == BalancedANOVA.residualSection
        })
        let packed = try XCTUnwrap(BalancedANOVA.residualReport(combinedTable))
        XCTAssertTrue(packed.fourPack)
        XCTAssertTrue(packed.diagnostics.showOrder)
        XCTAssertTrue(packed.connectsOrder)
        XCTAssertEqual(packed.orderAxis, individual.orderAxis)
        XCTAssertEqual(packed.diagnostics.variables.map(\.name), charts.variables.map(\.name))
        XCTAssertEqual(packed.residuals, residuals)

        for (output, fourPack) in [(result, false), (combined, true)] {
            var destination = original
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let reports = try destination.appendImportedWorksheets(from: project)
            let reopened = try SigmaProject.decode(SigmaProject(workbook: destination, runs: reports).encode())
            let imported = try XCTUnwrap(reopened.workbook.sheets.last)
            let report = try XCTUnwrap(reopened.runs.first)
            XCTAssertEqual(report.worksheetID, imported.id)
            XCTAssertFalse(reopened.isOutdated(report))
            let savedTable = try XCTUnwrap(report.minitabTables?.first { $0.section == BalancedANOVA.residualSection })
            let saved = try XCTUnwrap(BalancedANOVA.residualReport(savedTable))
            XCTAssertEqual(saved.fourPack, fourPack)
            XCTAssertEqual(saved.orderAxis, individual.orderAxis)
            XCTAssertEqual(saved.residuals, residuals)
            XCTAssertEqual(imported.columns.first { $0.id == "C21" }?.values, stored.values)
        }

        let conflict = try SessionCommands.execute(command.replacingOccurrences(of: "GORDER C20.", with: "GORDER C20;\nGFOURPACK."),
                                                   workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(conflict.issue)
        XCTAssertEqual(conflict.workbook, book)
    }

    func testNativeSignalPanelsKeepSavedOrderMeasurementsAndLines() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_TAGUCHI_ACCEPTANCE/A8-Dynamic-native.MPX")
        let project = try WorkbookReading.openProject(url)
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
        let tables = try XCTUnwrap(graphs.first { $0.title == "Response vs. Signal" }?.tables)
        XCTAssertEqual(tables.compactMap(\.title), ["Row 19", "Row 13", "Row 7", "Row 1"])
        let ratios = [17.1271, 14.797, 11.603, 6.4975]
        for (i, table) in tables.enumerated() {
            let slope = 8.5 - 2 * Double(i)
            XCTAssertEqual(table.section, TaguchiAnalysis.signalPlotSection)
            XCTAssertEqual(table.rows.first, [.number(ratios[i]), .number(slope), .number(1.1832)])
            XCTAssertEqual(table.rows.count, 7)
            for (j, row) in table.rows.dropFirst().enumerated() {
                let signal = Double(j % 3 + 1)
                let response = signal * (slope + (j < 3 ? -0.5 : 0.5))
                XCTAssertEqual(row, [.number(signal), .number(response), .number(signal * slope)])
            }
        }
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testSignalReportSeparatesStatisticsFromMeasurements() throws {
        let summary: [Cell] = [.number(7), .number(0.9), .missing]
        let point: [Cell] = [.number(3), .number(2.9), .number(2.7)]
        let source = MinitabProjectTable(section: TaguchiAnalysis.signalPlotSection, title: "Строка 21",
                                         headers: ["Время", "Отклик", "Подгонка"], rows: [summary, point])
        let parts = source.projectReportTables
        XCTAssertEqual(parts.map(\.title), ["Строка 21 · Статистика", "Строка 21 · Измерения"])
        XCTAssertEqual(parts.map(\.headers), [["S/N", "Наклон", "Ст. откл."], source.headers])
        XCTAssertEqual(parts.map(\.rows), [[summary], [point]])
        XCTAssertEqual(parts.flatMap(\.projectReportTables), parts)
        XCTAssertEqual(source.rows, [summary, point])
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

    func testSeparateInteractionUsesFirstFactorAsAxisWithoutUnavailableResidualPlot() throws {
        let input = Worksheet(id: 0, name: "Worksheet 1", rowCount: 0, columns: [])
        let book = Workbook(name: "Taguchi", sheets: [input])
        let result = try SessionCommands.execute("""
            OADESIGN 8 2 2;
              DESIGN.
            SET C3
              2 3 4 5 6 7 8 9
            END.
            ROBUST C3 = C1 C2 C1*C2;
              LOWER;
              TMEANS;
              GMEANS;
              ASN;
              RTYPE 2;
              GHISTOGRAM;
              INTSEP;
              SNRATIO C4.
            """, workbook: book, sheetID: input.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.last)
        let tables = try XCTUnwrap(report.minitabTables)
        let panel = try XCTUnwrap(tables.first { $0.section == RawEffectsPlot.panelSection && $0.headers[1] != "" })
        XCTAssertEqual(Array(panel.headers.prefix(2)), ["A", "B"])
        XCTAssertEqual(panel.rows, [
            [.number(1), .number(1), .number(2.5)],
            [.number(1), .number(2), .number(4.5)],
            [.number(2), .number(1), .number(6.5)],
            [.number(2), .number(2), .number(8.5)],
        ])
        XCTAssertFalse(tables.contains { $0.section == BalancedANOVA.residualSection })
        XCTAssertTrue(report.minitabOutputText?.contains { $0.contains("Графики остатков") } == true)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.last?.values.first?.number), -8.129133566428555, accuracy: 1e-9)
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
