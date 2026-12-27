import XCTest
@testable import SigmaCore

final class TaguchiDesignTests: XCTestCase {
    func testMinitabFactorLevelsRespectDecimalCommaWithoutBreakingListsOrText() throws {
        func factor(_ source: String, levels: Any) throws -> MinitabTaguchiDesignFormat.RawDesign.Factor {
            let object: [String: Any] = ["ColumnID": 1, "LevelVals": source, "LevelValsFiltered": source,
                                         "Column": "1", "Levels": levels]
            return try JSONDecoder().decode(MinitabTaguchiDesignFormat.RawDesign.Factor.self,
                                            from: JSONSerialization.data(withJSONObject: object))
        }
        let numeric = Column(id: "C1", name: "A", kind: .numeric, values: [.number(1), .number(2.5)])
        XCTAssertEqual(try factor("1,0 2,5", levels: "2").values(for: numeric, displayCoded: false), [.number(1), .number(2.5)])
        XCTAssertEqual(try factor("1,2", levels: "2").values(for: numeric, displayCoded: false), [.number(1), .number(2)])
        let text = Column(id: "C1", name: "A", kind: .text, values: [.text("1,0"), .text("2,5")])
        XCTAssertEqual(try factor("\"1,0\" \"2,5\"", levels: "2").values(for: text, displayCoded: false), [.text("1,0"), .text("2,5")])
        XCTAssertEqual(try factor("1,0 2,5", levels: "").values(for: numeric, displayCoded: false), [.number(1), .number(2.5)])
        XCTAssertEqual(try factor("1,2", levels: 2).values(for: numeric, displayCoded: false), [.number(1), .number(2)])
        let zeroOne = Column(id: "C1", name: "A", kind: .numeric, values: [.number(0), .number(1)])
        XCTAssertEqual(try factor("0,0 1,0", levels: "").values(for: zeroOne, displayCoded: false), [.number(0), .number(0), .number(1), .number(0)])
    }

    func testMinitabDynamicSignalLevelsWithDecimalComma() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        let result = try SessionCommands.execute("OADESIGN 4 2 2;\nDESIGN;\nSNAME \"Signal\";\nSLEVEL 1:5/2.", workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let sheet = result.worksheet
        let layout = try XCTUnwrap(sheet.taguchiPlan)
        let document = try MinitabTaguchiDesignFormat.encode(layout, sheet: sheet)
        var raw = try XCTUnwrap(document["OADesign"] as? [String: Any])
        var signal = try XCTUnwrap(raw["OASignalFactor"] as? [String: Any])
        signal["LevelVals"] = "1,0 3,0 5,0"
        signal["LevelValsFiltered"] = "1,0 3,0 5,0"
        raw["OASignalFactor"] = signal
        let decoded = try JSONDecoder().decode(MinitabTaguchiDesignFormat.RawDesign.self,
                                               from: JSONSerialization.data(withJSONObject: raw))
        XCTAssertEqual(decoded.layout(for: sheet.columns), layout)
    }

    func testMinitabDynamicZeroSignalLevelsWithDecimalComma() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        let result = try SessionCommands.execute("OADESIGN 4 2 2;\nDESIGN;\nSNAME \"Signal\";\nSLEVEL 0:1.", workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let sheet = result.worksheet
        let layout = try XCTUnwrap(sheet.taguchiPlan)
        let document = try MinitabTaguchiDesignFormat.encode(layout, sheet: sheet)
        var raw = try XCTUnwrap(document["OADesign"] as? [String: Any])
        var signal = try XCTUnwrap(raw["OASignalFactor"] as? [String: Any])
        signal["LevelVals"] = "0,0 1,0"
        signal["LevelValsFiltered"] = "0,0 1,0"
        raw["OASignalFactor"] = signal
        let decoded = try JSONDecoder().decode(MinitabTaguchiDesignFormat.RawDesign.self,
                                               from: JSONSerialization.data(withJSONObject: raw))
        XCTAssertEqual(decoded.layout(for: sheet.columns), layout)
        signal["LevelVals"] = "0,1"
        signal["LevelValsFiltered"] = "0,1"
        raw["OASignalFactor"] = signal
        let commaList = try JSONDecoder().decode(MinitabTaguchiDesignFormat.RawDesign.self,
                                                 from: JSONSerialization.data(withJSONObject: raw))
        XCTAssertEqual(commaList.layout(for: sheet.columns), layout)
    }

    func testDesignPreservesPreparedEmptyColumnsAndReusesANewSheet() throws {
        var fresh = Workbook(name: "DOE", sheets: [])
        let id = try fresh.addSheet(name: "Template")
        let command = "OADESIGN 4 2 2;\nDESIGN."
        let initial = try SessionCommands.execute(command, workbook: fresh, sheetID: id)
        XCTAssertNil(initial.issue)
        XCTAssertEqual(initial.workbook.sheets.count, 1)
        XCTAssertEqual(initial.worksheet.id, id)

        var formatted = fresh.sheets[0].columns[0]
        formatted.columnDescription = "Record operator"
        for column in [Column(id: "C1", name: "Operator", kind: .text, values: []), formatted] {
            var prepared = Workbook(name: "DOE", sheets: [])
            let templateID = try prepared.addSheet(name: "Template", columns: [column])
            let result = try SessionCommands.execute(command, workbook: prepared, sheetID: templateID)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook.sheets.count, 2)
            XCTAssertEqual(result.workbook.sheets.first, prepared.sheets.first)
            XCTAssertNotEqual(result.worksheet.id, templateID)
            XCTAssertEqual(result.worksheet.taguchiPlan?.arrayColumns, [1, 2])
        }
    }

    func testInvalidExplicitArrayColumnLeavesWorkbookUntouched() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        for (columns, invalidIndex) in [("1 99 2", "99"), ("0 1 2", "0")] {
            let result = try SessionCommands.execute("OADESIGN 4 2 2;\nCOLUMNS \(columns);\nDESIGN.",
                                                     workbook: book, sheetID: id)
            XCTAssertTrue(result.issue?.contains("Столбец массива Тагути " + invalidIndex) == true, result.issue ?? "")
            XCTAssertTrue(result.issue?.contains("1–3") == true, result.issue ?? "")
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testWideDesignUsesMinitabDefaultFactorLabels() throws {
        var workbook = Workbook(name: "DOE", sheets: [])
        let sheetID = try workbook.addSheet(name: "Input")
        let result = try SessionCommands.execute("OADESIGN 32 2 31;\nDESIGN.", workbook: workbook, sheetID: sheetID)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.map(\.name),
                       "A B C D E F G H J K L M N O P Q R S T U V W X Y Z aa bb cc dd ee ff".split(separator: " ").map(String.init))
    }

    func testAllPublishedArraysAreBalancedAndOrthogonal() throws {
        XCTAssertEqual(TaguchiDesign.catalogue.count, 21)
        for profile in TaguchiDesign.catalogue {
            let factors = profile.levels.enumerated().map { index, levels in
                TaguchiDesign.Factor(TaguchiDesign.factorLabel(index), levels: (1...levels).map { .number(Double($0)) })
            }
            let plan = try TaguchiDesign.make(.init(profile: profile, factors: factors))
            XCTAssertEqual(plan.columns.first?.values.count, profile.runs)
            XCTAssertEqual(plan.layout.arrayColumns.count, factors.count)
            XCTAssertEqual(plan.columns.count, profile.levels.count)
            for right in plan.columns.indices {
                let column = plan.columns[right].values
                let levels = profile.levels[right]
                let counts = Dictionary(grouping: column, by: { $0 }).values.map(\.count)
                XCTAssertEqual(counts.count, levels, profile.label)
                XCTAssertEqual(Set(counts), [profile.runs / levels], profile.label)
                for left in 0..<right {
                    let pairs = zip(plan.columns[left].values, column).map { [$0.0, $0.1] }
                    let combinations = profile.levels[left] * levels
                    let counts = Dictionary(grouping: pairs, by: { $0 }).values.map(\.count)
                    XCTAssertEqual(counts.count, combinations, profile.label)
                    XCTAssertEqual(Set(counts), [profile.runs / combinations], profile.label)
                }
            }
        }
    }

    func testCommandSignalRangesMixedColumnOrderAndDummyLevels() throws {
        var book = Workbook(name: "Experiments", sheets: [])
        let id = try book.addSheet(name: "Input")
        let result = try SessionCommands.execute("""
            OADESIGN 4 2 3;
              DESIGN;
              SNAME "Signal";
              SLEVEL 1:5/2.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.map(\.name), ["A", "B", "C", "Signal"])
        XCTAssertEqual(result.worksheet.columns[0].values, (Array(repeating: 1.0, count: 6) + Array(repeating: 2.0, count: 6)).map(Cell.number))
        XCTAssertEqual(result.worksheet.columns[3].values, (0..<4).flatMap { _ in [Cell.number(1), .number(3), .number(5)] })
        XCTAssertEqual(result.worksheet.taguchiPlan?.signal, "C4")

        let mixed = try SessionCommands.execute("""
            OADESIGN 18 3 4 2 1;
              COLUMNS 2 3 5 7 1;
              DESIGN;
              LEVELS 1 2 3 "red" "green" "blue" 2.7 2.9 3.4 3.9 4.2 6.8 -1 1.
            """, workbook: book, sheetID: id)
        XCTAssertNil(mixed.issue)
        XCTAssertEqual(mixed.worksheet.columns.map(\.kind), [.numeric, .text, .numeric, .numeric, .numeric])
        XCTAssertEqual(mixed.worksheet.taguchiPlan?.arrayColumns, [2, 3, 5, 7, 1])

        let repeated = try SessionCommands.execute("""
            OADESIGN 16 8 1 2 1;
              DESIGN;
              LEVELS 1 1 2 3 4 5 6 7 0 1.
            """, workbook: book, sheetID: id)
        XCTAssertNil(repeated.issue)
        XCTAssertEqual(repeated.worksheet.columns[0].values.filter { $0 == .number(1) }.count, 4)
        let invalid = try SessionCommands.execute("""
            OADESIGN 8 2 7;
              INTERACTIONS C1 C2;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testMixedL16UsesNativeArrayColumnNumbers() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        let result = try SessionCommands.execute("""
            OADESIGN 16 4 4 2 3;
              DESIGN;
              COLUMNS 1 2 3 4 5 6 7.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let layout = try XCTUnwrap(result.worksheet.taguchiPlan)
        XCTAssertEqual(layout.arrayColumns, Array(1...7))
        XCTAssertEqual(layout.fullLevels, [4, 4, 4, 4, 2, 2, 2])
        XCTAssertEqual(result.worksheet.columns[3].values.prefix(8).map(\.number), [1, 2, 3, 4, 3, 4, 1, 2])
        XCTAssertEqual(result.worksheet.columns[4].values.prefix(8).map(\.number), [1, 1, 2, 2, 2, 2, 1, 1])
    }

    func testQuickGolfBallAddsResponseAndPreservesSource() throws {
        var book = Workbook(name: "Golf Ball", sheets: [])
        let id = try book.addSheet(name: "Input", columns: [
            Column(id: "C1", name: "Existing", kind: .numeric, values: [.number(3)])
        ])
        let factors = [
            QuickDesigns.Factor("Core material", levels: [.text("Polybutadiene"), .text("Polyurethane")], continuous: false),
            .init("Core diameter", levels: [.number(40.6), .number(41.9)], continuous: false),
            .init("Number of dimples", levels: [.number(300), .number(500)], continuous: false),
            .init("Cover thickness", levels: [.number(1.6), .number(2.1)], continuous: false),
            .init("Type of golf club", levels: [.text("Iron"), .text("Driver")], continuous: false)
        ]
        let output = try QuickDesigns.create(.taguchi, factors: factors, response: "Flight distance",
                                             in: book, sourceID: id, taguchiRuns: 8)
        XCTAssertEqual(output.workbook.sheets.first, book.sheets.first)
        let sheet = try XCTUnwrap(output.workbook.sheets.last)
        XCTAssertEqual(sheet.rowCount, 8)
        XCTAssertEqual(sheet.columns.last?.name, "Flight distance")
        XCTAssertEqual(sheet.columns.last?.values, Array(repeating: .missing, count: 8))
        let project = SigmaProject(workbook: output.workbook, runs: [output.report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.workbook.sheets.last?.taguchiPlan, sheet.taguchiPlan)
        XCTAssertEqual(reopened.workbook.sheets.last?.columns.map(\.values), sheet.columns.map(\.values))
        XCTAssertTrue(reopened.runs.contains { $0.minitabTables?.contains { $0.rows.count == 8 } == true })
    }

    func testRepositoryImportKeepsOnlyCurrentTaguchiInputsAfterReopening() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TAGUCHI_SAMPLES"] else {
            throw XCTSkip("MINITAB_TAGUCHI_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("GolfBall.MWX")
        let original = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(original.sheets.first)
        let expected = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: sheet))
        var local = original
        _ = try local.duplicateSheet(id: sheet.id)
        let duplicate = try XCTUnwrap(local.sheets.last)
        XCTAssertEqual(duplicate.minitabIdentity?.columns, [:])
        XCTAssertEqual(TaguchiAnalysis.importedInputs(in: duplicate)?.responseIDs, expected.responseIDs)
        local.sheets[0].dataRevision = UUID()
        _ = try local.duplicateSheet(id: sheet.id)
        XCTAssertNil(try XCTUnwrap(local.sheets.last).minitabIdentity?.taguchiSettings)

        var destination = original
        _ = try destination.appendImportedWorksheets(from: SigmaProject(workbook: original))
        var changed = original
        changed.sheets[0].dataRevision = UUID()
        _ = try destination.appendImportedWorksheets(from: SigmaProject(workbook: changed))
        let reopened = try SigmaProject.decode(SigmaProject(workbook: destination).encode())
        let sheets = reopened.workbook.sheets
        XCTAssertEqual(sheets.count, 3)
        let copy = try XCTUnwrap(sheets.dropFirst().first)
        XCTAssertNotEqual(copy.id, sheet.id)
        XCTAssertNotEqual(copy.name, sheet.name)
        XCTAssertNotEqual(copy.dataRevision, sheet.dataRevision)
        XCTAssertNil(copy.minitabIdentity?.id)
        XCTAssertNil(TaguchiAnalysis.importedInputs(in: try XCTUnwrap(sheets.last)))
        let actual = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: copy))
        XCTAssertEqual(actual.responseIDs, expected.responseIDs)
        XCTAssertEqual(actual.factorIDs, expected.factorIDs)
        XCTAssertEqual(actual.interactionTerms, expected.interactionTerms)
        XCTAssertEqual(copy.minitabIdentity?.taguchiSettings?.document, sheet.minitabIdentity?.taguchiSettings?.document)

        let responses = actual.responseIDs.joined(separator: " ")
        let terms = (actual.factorIDs + actual.interactionTerms).joined(separator: " ")
        let result = try SessionCommands.execute("ROBUST \(responses) = \(terms);\n HIGHER;\n TSN.",
                                                 workbook: reopened.workbook, sheetID: copy.id)
        XCTAssertNil(result.issue)
        let sn = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Таблица откликов · Отношение сигнал/шум" })
        XCTAssertEqual(try XCTUnwrap(sn.rows.first?[2].number), 42.1483859318771, accuracy: 1e-9)
        XCTAssertEqual(result.workbook.sheets.first, sheets.first)
    }

    func testTaguchiDesignOnlyExportLeavesOriginalAnalysisIntact() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let samples = URL(fileURLWithPath: root).appendingPathComponent("20261207-taguchi-windows-beta/Windows/02-Projects")
        let project = try WorkbookReading.openProject(samples.appendingPathComponent("BasilGrowth-storage.MPX"))
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let settings = try XCTUnwrap(source.minitabIdentity?.taguchiSettings)
        let plan = try XCTUnwrap(TaguchiAnalysis.designOnlyCopy(of: source))
        XCTAssertNil(TaguchiAnalysis.minitabExportWarning(for: [plan]))
        XCTAssertNil(TaguchiAnalysis.designOnlyCopy(of: plan))
        XCTAssertEqual(source.minitabIdentity?.taguchiSettings?.document, settings.document)
        XCTAssertNotNil(TaguchiAnalysis.minitabExportWarning(for: [source]))
        let normal = try MinitabWorksheetWriting.encode(source, runs: project.runs)
        let limited = try MinitabWorksheetWriting.encode(plan, runs: project.runs)
        for (data, original) in [(normal, true), (limited, false)] {
            let copy = try XCTUnwrap(WorkbookReading.readMinitab(data, isProject: false).sheets.first)
            XCTAssertEqual(copy.columns.count, 22)
            XCTAssertEqual(copy.rowCount, 32)
            XCTAssertEqual(copy.columns.map(\.name), source.columns.map(\.name))
            XCTAssertEqual(copy.columns.map(\.kind), source.columns.map(\.kind))
            XCTAssertEqual(copy.columns.map(\.values), source.columns.map(\.values))
            XCTAssertEqual(copy.taguchiPlan, source.taguchiPlan)
            XCTAssertNotNil(copy.taguchiPlan)
            XCTAssertEqual(copy.minitabIdentity?.taguchiSettings != nil, original)
        }
    }

    func testMissingOptionsSelectionWarnsForStaticAndDynamicTaguchiExports() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let samples = URL(fileURLWithPath: root).appendingPathComponent("20261207-taguchi-windows-beta/Windows/02-Projects")
        for name in ["Taguchi-Static.MPX", "Taguchi-Dynamic.MPX"] {
            var sheet = try XCTUnwrap(WorkbookReading.openProject(samples.appendingPathComponent(name)).workbook.sheets.first)
            XCTAssertNil(TaguchiAnalysis.minitabExportWarning(for: [sheet]), name)
            XCTAssertNil(TaguchiAnalysis.designOnlyCopy(of: sheet), name)
            let source = try XCTUnwrap(sheet.minitabIdentity?.taguchiSettings)
            var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: source.document) as? [String: Any])
            XCTAssertNotNil(fields.removeValue(forKey: "OptionsSelection"))
            let document = try JSONSerialization.data(withJSONObject: fields)
            sheet.minitabIdentity?.taguchiSettings = .init(document: document, columnNames: source.columnNames,
                rowCount: source.rowCount, layout: source.layout, compatibleRevision: source.compatibleRevision,
                columnIDs: source.columnIDs)
            let warning = TaguchiAnalysis.minitabExportWarning(for: [sheet])
            XCTAssertTrue(warning?.contains("OptionsSelection") == true, name)
            XCTAssertEqual(sheet.minitabIdentity?.taguchiSettings?.document, document)
            sheet.columns[0].name += " changed"
            XCTAssertNil(TaguchiAnalysis.minitabExportWarning(for: [sheet]), name)
        }
    }

    func testImportedTaguchiAnalysisSettingsSurviveCompatibleExport() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TAGUCHI_SAMPLES"] else {
            throw XCTSkip("MINITAB_TAGUCHI_SAMPLES is not set")
        }
        let sample = URL(fileURLWithPath: directory).appendingPathComponent("GolfBall.MWX")
        let original = try WorkbookReading.read(sample)
        let saved = try SigmaProject.decode(SigmaProject(workbook: original).encode())

        func design(_ sheet: Worksheet) throws -> [String: Any] {
            let document = try MinitabWorksheetWriting.document(sheet)
            let data = try XCTUnwrap(document["Data"] as? [String: Any])
            return try XCTUnwrap(data["DOE"] as? [String: Any])
        }

        for workbook in [original, saved.workbook,
                         try WorkbookReading.readMinitab(MinitabProjectWriting.encode(saved), isProject: true)] {
            let source = try XCTUnwrap(workbook.sheets.first)
            let exported = try design(source)
            XCTAssertEqual(exported["HasOAAnalysis"] as? Bool, true)
            let options = try XCTUnwrap(exported["OAAnalysis"] as? [String: Any])
            XCTAssertEqual(options["Responses"] as? String, "Driver-Iron")
            XCTAssertEqual(options["NumberOfAnalysis"] as? Int, 0)
            let terms = try XCTUnwrap(options["SelectedTerms"] as? [[String: Any]])
            XCTAssertEqual(terms.compactMap { $0["Name"] as? String },
                           ["A:Material", "B:Diameter", "C:Dimples", "D:Thickness", "AB"])
        }

        let beforeSettings = try XCTUnwrap(try design(XCTUnwrap(original.sheets.first))["OAAnalysis"] as? [String: Any])
        let initialized = try SessionCommands.execute("LET K1=1", workbook: original, sheetID: 0)
        XCTAssertNil(initialized.issue)
        let updated = try SessionCommands.execute("LET K1=2", workbook: initialized.workbook, sheetID: 0)
        XCTAssertNil(updated.issue)
        let afterSettings = try XCTUnwrap(try design(updated.worksheet)["OAAnalysis"] as? [String: Any])
        XCTAssertTrue(NSDictionary(dictionary: beforeSettings).isEqual(to: afterSettings))

        var changed = try XCTUnwrap(saved.workbook.sheets.first)
        try changed.editCell(row: 0, columnID: "C5", text: "999")
        let edited = try design(changed)
        XCTAssertNotEqual(edited["HasOAAnalysis"] as? Bool, true)
        XCTAssertNotNil(edited["OADesign"])

        var renamed = try XCTUnwrap(saved.workbook.sheets.first)
        try renamed.renameColumn(id: "C5", name: "New response")
        XCTAssertNotEqual(try design(renamed)["HasOAAnalysis"] as? Bool, true)
    }

    func testImportedTaguchiResidualGraphSettings() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TAGUCHI_SAMPLES"] else {
            throw XCTSkip("MINITAB_TAGUCHI_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: directory).appendingPathComponent("GolfBall.MWX"))
        var sheet = try XCTUnwrap(book.sheets.first)
        let original = try XCTUnwrap(sheet.minitabIdentity?.taguchiSettings)
        let baseline = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: sheet))
        XCTAssertTrue(baseline.settings.residuals.plots.isEmpty)
        XCTAssertFalse(baseline.settings.residuals.fourPack)
        var options = try XCTUnwrap(JSONSerialization.jsonObject(with: original.document) as? [String: Any])
        func imported(_ overrides: [String: Any]) throws -> TaguchiAnalysis.ImportedSettings {
            options.merge(overrides, uniquingKeysWith: { _, latest in latest })
            sheet.minitabIdentity?.taguchiSettings = .init(
                document: try JSONSerialization.data(withJSONObject: options), columnNames: original.columnNames,
                rowCount: original.rowCount, layout: original.layout, compatibleRevision: original.compatibleRevision)
            return try XCTUnwrap(TaguchiAnalysis.importedInputs(in: sheet)).settings
        }

        let validAxes = try imported(["DisplayPlots": 0, "IntRows": " C2, C1", "IntCols": "C1 C2"])
        XCTAssertEqual(validAxes.plotLayout.rowIDs, ["C2", "C1"])
        XCTAssertEqual(validAxes.plotLayout.columnIDs, ["C1", "C2"])
        let invalidAxes = try imported(["DisplayPlots": 0, "IntRows": "C5", "IntCols": "C1 C999", "GFitted": true])
        XCTAssertTrue(invalidAxes.plotLayout.rowIDs.isEmpty)
        XCTAssertTrue(invalidAxes.plotLayout.columnIDs.isEmpty)
        XCTAssertFalse(invalidAxes.plotLayout.signalScatter)
        let separate = try imported(["DisplayPlots": 1, "IntRows": "C2 C1"])
        XCTAssertTrue(separate.plotLayout.separateInteractions)
        XCTAssertTrue(separate.plotLayout.rowIDs.isEmpty)

        let individual = try imported(["ASN": true, "ResidualsType": 1, "ResHistPlt": true, "ResResVsOrderPlt": true,
                                       "ResResVsVarPlt": true, "ResidualsColumns": "'Driver' - 'Iron'"])
        XCTAssertEqual(individual.residuals.type, 2)
        XCTAssertEqual(individual.residuals.plots, [.histogram, .order])
        XCTAssertFalse(individual.residuals.fourPack)
        XCTAssertEqual(individual.residuals.variableIDs, ["C5", "C6"])

        let combined = try imported(["ResidualsType": 2, "ResFourPack": true, "ResidualsColumns": "C999"])
        XCTAssertEqual(combined.residuals.type, 3)
        XCTAssertTrue(combined.residuals.fourPack)
        XCTAssertTrue(combined.residuals.plots.isEmpty)
        XCTAssertTrue(combined.residuals.variableIDs.isEmpty)

        let disabled = try imported(["ResidualsType": 99, "ResFourPack": false,
                                     "ResResVsVarPlt": false, "ResidualsColumns": "C5"])
        XCTAssertNil(disabled.residuals.type)
        XCTAssertTrue(disabled.residuals.variableIDs.isEmpty)
    }

    func testOriginalTaguchiInputsRestoreNamedResponseRangeAndTerms() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TAGUCHI_SAMPLES"] else {
            throw XCTSkip("MINITAB_TAGUCHI_SAMPLES is not set")
        }
        let folder = URL(fileURLWithPath: directory)
        let golf = try WorkbookReading.read(folder.appendingPathComponent("GolfBall.MWX"))
        let project = try SigmaProject.decode(SigmaProject(workbook: golf).encode())
        let reopened = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(project), isProject: true)
        let sheet = try XCTUnwrap(reopened.sheets.first)
        let inputs = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: sheet))
        XCTAssertEqual(inputs.responseIDs, ["C5", "C6"])
        XCTAssertEqual(inputs.factorIDs, ["C1", "C2", "C3", "C4"])
        XCTAssertEqual(inputs.interactionTerms, ["C1*C2"])
        XCTAssertNil(inputs.signalID)
        let settings = inputs.settings
        XCTAssertEqual(settings.goal, .nominal)
        XCTAssertEqual(settings.tables, [.sn, .mean])
        XCTAssertEqual(settings.models, [])
        XCTAssertEqual(settings.graphs, [.sn, .mean])
        XCTAssertEqual(settings.adjusted, false)
        XCTAssertEqual(settings.logDeviation, false)
        let responses = inputs.responseIDs.joined(separator: " ")
        let terms = (inputs.factorIDs + inputs.interactionTerms).joined(separator: " ")
        let command = "ROBUST \(responses) = \(terms);\n HIGHER;\n TSN."
        let result = try SessionCommands.execute(command, workbook: reopened, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertTrue(result.reports.first?.minitabTables?.isEmpty == false)

        let store = try SessionCommands.execute("ROBUST \(responses) = \(terms);\n SNRATIO 'SNRA1'.",
                                                workbook: reopened, sheetID: sheet.id)
        XCTAssertNil(store.issue)
        let withStorage = try XCTUnwrap(store.workbook.sheets.first)
        XCTAssertEqual(TaguchiAnalysis.importedInputs(in: withStorage)?.settings.storage, [.ratio])
        let reset = try SessionCommands.execute(command, workbook: store.workbook, sheetID: sheet.id)
        XCTAssertNil(reset.issue)
        let updated = try SigmaProject.decode(SigmaProject(workbook: reset.workbook).encode())
        let reimported = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(updated), isProject: true)
        for workbook in [updated.workbook, reimported] {
            let resultSheet = try XCTUnwrap(workbook.sheets.first)
            let restored = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: resultSheet))
            XCTAssertTrue(restored.settings.storage.isEmpty)
            XCTAssertEqual(restored.responseIDs, inputs.responseIDs)
            XCTAssertEqual(restored.settings.graphs, settings.graphs)
            var columns = resultSheet.columns
            XCTAssertEqual(columns.count, withStorage.columns.count)
            guard columns.count == withStorage.columns.count else { continue }
            for index in columns.indices where withStorage.columns[index].importedAutoNumericFormat == nil {
                columns[index].importedAutoNumericFormat = nil
            }
            XCTAssertEqual(columns, withStorage.columns)
        }

        var renamed = sheet
        try renamed.renameColumn(id: "C5", name: "Flight")
        XCTAssertNil(TaguchiAnalysis.importedInputs(in: renamed))
        let basil = try XCTUnwrap(WorkbookReading.read(folder.appendingPathComponent("BasilGrowth.MWX")).sheets.first)
        XCTAssertNil(TaguchiAnalysis.importedInputs(in: basil))
    }

    func testAuthoredTaguchiAnalysisSettingsRoundTrip() throws {
        for dynamic in [false, true] {
            var book = Workbook(name: "DOE", sheets: [])
            let id = try book.addSheet(name: "Plan")
            let signal = dynamic ? ";\n SNAME 'Signal';\n SLEVEL 1:3" : ""
            let plan = try SessionCommands.execute("OADESIGN 8 2 2;\n DESIGN" + signal + ".",
                                                   workbook: book, sheetID: id)
            XCTAssertNil(plan.issue)
            var sheet = plan.worksheet
            let values = (0..<sheet.rowCount).map { row in
                Cell.number(dynamic ? Double(row % 3 + 1) * Double(row / 3 + 2) : Double(row + 2))
            }
            try sheet.storeNumericColumns([Column(id: "", name: "Measured response", kind: .numeric, values: values)])
            book = plan.workbook
            try book.replaceSheet(sheet)
            let response = try XCTUnwrap(sheet.columns.last?.id)
            let mode = dynamic ? "DYNAMIC C3;\n EACHREF 2;\n TSLOPES;\n GSLOPES;\n GSCATTER;\n INTROWS C2 C1;\n INTCOLUMNS C1 C2" : "LOWER;\n TMEANS;\n GMEANS;\n DOE;\n ASN;\n RTYPE 2;\n GHISTOGRAM;\n INTSEP"
            let run = try SessionCommands.execute("ROBUST \(response) = C1 C2 C1 * C2;\n " + mode + ";\n SNRATIO 'SNRA1'.",
                                                  workbook: book, sheetID: id)
            XCTAssertNil(run.issue)
            let document = try MinitabWorksheetWriting.document(run.worksheet)
            let data = try XCTUnwrap(document["Data"] as? [String: Any])
            let design = try XCTUnwrap(data["DOE"] as? [String: Any])
            let settings = try XCTUnwrap(design["OAAnalysis"] as? [String: Any])
            let withConstant = try SessionCommands.execute("LET K1=1", workbook: run.workbook, sheetID: id)
            XCTAssertNil(withConstant.issue)
            let changedConstant = try SessionCommands.execute("LET K1=2", workbook: withConstant.workbook, sheetID: id)
            XCTAssertNil(changedConstant.issue)
            let afterConstant = try MinitabWorksheetWriting.document(changedConstant.worksheet)
            let afterData = try XCTUnwrap(afterConstant["Data"] as? [String: Any])
            let afterDesign = try XCTUnwrap(afterData["DOE"] as? [String: Any])
            let afterSettings = try XCTUnwrap(afterDesign["OAAnalysis"] as? [String: Any])
            XCTAssertTrue(NSDictionary(dictionary: settings).isEqual(to: afterSettings))
            XCTAssertEqual(settings["GFitted"] as? Bool, dynamic)
            XCTAssertEqual(settings["DisplayPlots"] as? Int, dynamic ? 0 : 1)
            XCTAssertEqual(settings["IntRows"] as? String, dynamic ? "C2 C1" : "")
            XCTAssertEqual(settings["IntCols"] as? String, dynamic ? "C1 C2" : "")
            let project = SigmaProject(workbook: run.workbook)
            let nativeSheet = try MinitabWorksheetWriting.encode(run.worksheet)
            let nativeProject = try MinitabProjectWriting.encode(project)
            var duplicated = run.workbook
            let copyID = try duplicated.duplicateSheet(id: id)
            let reopened = try SigmaProject.decode(SigmaProject(workbook: duplicated).encode())
            let duplicate = try XCTUnwrap(reopened.workbook.sheets.first { $0.id == copyID })
            XCTAssertNil(duplicate.minitabIdentity?.id)
            XCTAssertNil(duplicate.minitabIdentity?.uri)
            XCTAssertNotEqual(duplicate.dataRevision, run.worksheet.dataRevision)
            let restored = [run.worksheet, duplicate,
                            try XCTUnwrap(SigmaProject.decode(project.encode()).workbook.sheets.first),
                            try XCTUnwrap(WorkbookReading.readMinitab(nativeSheet, isProject: false).sheets.first),
                            try XCTUnwrap(WorkbookReading.readMinitab(nativeProject, isProject: true).sheets.first)]
            for copy in restored {
                let inputs = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: copy), "Settings unavailable for dynamic=\(dynamic)")
                let characteristic: TaguchiAnalysis.Characteristic = dynamic ? .slope : .mean
                XCTAssertEqual(inputs.responseIDs, [response])
                XCTAssertEqual(inputs.factorIDs, ["C1", "C2"])
                XCTAssertEqual(inputs.signalID, dynamic ? "C3" : nil)
                XCTAssertEqual(inputs.settings.tables, [characteristic])
                XCTAssertEqual(inputs.settings.graphs, [characteristic])
                XCTAssertEqual(inputs.settings.plotLayout.signalScatter, dynamic)
                XCTAssertEqual(inputs.settings.plotLayout.separateInteractions, !dynamic)
                XCTAssertEqual(inputs.settings.plotLayout.rowIDs, dynamic ? ["C2", "C1"] : [])
                XCTAssertEqual(inputs.settings.plotLayout.columnIDs, dynamic ? ["C1", "C2"] : [])
                XCTAssertEqual(inputs.settings.storage, [.ratio])
                XCTAssertEqual(inputs.settings.goal, dynamic ? nil : .smaller)
                XCTAssertEqual(inputs.settings.reference, dynamic ? .average(signal: 2) : nil)
                XCTAssertEqual(inputs.settings.models, dynamic ? [] : [.sn])
                XCTAssertEqual(inputs.settings.residuals.type, dynamic ? 1 : 2)
                XCTAssertEqual(inputs.settings.residuals.plots, dynamic ? [] : [.histogram])
                XCTAssertEqual(copy.columns.map(\.id), run.worksheet.columns.map(\.id))
                XCTAssertEqual(copy.columns.map(\.name), run.worksheet.columns.map(\.name))
                XCTAssertEqual(copy.columns.map(\.kind), run.worksheet.columns.map(\.kind))
                XCTAssertEqual(copy.columns.map(\.values), run.worksheet.columns.map(\.values))
            }
            if dynamic {
                var imported = run.worksheet
                let original = try XCTUnwrap(imported.minitabIdentity?.taguchiSettings)
                var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: original.document) as? [String: Any])
                fields.merge(["UseRef": true, "UseEachRef": true, "SignalRef": "3",
                              "ResponseRef": "4.5", "EachSignalRef": "7"], uniquingKeysWith: { _, new in new })
                func setFields() throws {
                    imported.minitabIdentity?.taguchiSettings = .init(
                        document: try JSONSerialization.data(withJSONObject: fields), columnNames: original.columnNames,
                        rowCount: original.rowCount, layout: original.layout, compatibleRevision: original.compatibleRevision)
                }
                try setFields()
                XCTAssertEqual(TaguchiAnalysis.importedInputs(in: imported)?.settings.reference, .average(signal: 7))
                XCTAssertEqual(TaguchiAnalysis.importedInputs(in: imported)?.settings.hasConflictingReference, true)
                XCTAssertEqual(TaguchiAnalysis.importedInputs(in: imported)?.settings.conflictingFixedReference, .fixed(signal: 3, response: 4.5))
                fields["UseEachRef"] = false
                try setFields()
                XCTAssertEqual(TaguchiAnalysis.importedInputs(in: imported)?.settings.reference, .fixed(signal: 3, response: 4.5))
                XCTAssertEqual(TaguchiAnalysis.importedInputs(in: imported)?.settings.hasConflictingReference, false)
                XCTAssertNil(TaguchiAnalysis.importedInputs(in: imported)?.settings.conflictingFixedReference)
                fields["UseEachRef"] = true
                fields["UseRef"] = false
                try setFields()
                XCTAssertEqual(TaguchiAnalysis.importedInputs(in: imported)?.settings.hasConflictingReference, false)
                fields["UseRef"] = true
                fields["UseSignalFactor"] = false
                try setFields()
                XCTAssertEqual(TaguchiAnalysis.importedInputs(in: imported)?.settings.hasConflictingReference, false)
            }
            let rerunCommand = "ROBUST \(response) = C1 C2;\n " + (dynamic ? "DYNAMIC C3;\n NOREF." : "HIGHER.")
            let reopenedBook = try SigmaProject.decode(project.encode()).workbook
            let repeated = try SessionCommands.execute(rerunCommand, workbook: reopenedBook, sheetID: id)
            XCTAssertNil(repeated.issue)
            let remembered = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: repeated.worksheet)).settings
            XCTAssertTrue(remembered.storage.isEmpty)
            XCTAssertEqual(remembered.goal, dynamic ? nil : .larger)
            XCTAssertEqual(remembered.reference, dynamic ? .free : nil)
            XCTAssertEqual(repeated.worksheet.columns, run.worksheet.columns)

            let nativeBook = try WorkbookReading.readMinitab(nativeProject, isProject: true)
            let switchPlots = dynamic ? "DYNAMIC C3;\n GSLOPES;\n INTSEP." : "GMEANS;\n INTROWS C2 C1;\n INTCOLS C1 C2."
            let editPlots = try SessionCommands.execute("ROBUST \(response) = C1 C2 C1 * C2;\n " + switchPlots,
                                                        workbook: nativeBook, sheetID: nativeBook.sheets[0].id)
            XCTAssertNil(editPlots.issue)
            let newPlots = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: editPlots.worksheet)).settings.plotLayout
            XCTAssertFalse(newPlots.signalScatter)
            XCTAssertEqual(newPlots.separateInteractions, dynamic)
            XCTAssertEqual(newPlots.rowIDs, dynamic ? [] : ["C2", "C1"])
            XCTAssertEqual(newPlots.columnIDs, dynamic ? [] : ["C1", "C2"])

            var edited = run.worksheet
            try edited.editCell(row: 0, columnID: response, text: "99")
            XCTAssertNil(TaguchiAnalysis.importedInputs(in: edited))
        }
    }

    func testOriginalStaticAndDynamicWorksheets() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TAGUCHI_SAMPLES"] else {
            throw XCTSkip("MINITAB_TAGUCHI_SAMPLES is not set")
        }
        let folder = URL(fileURLWithPath: directory)
        let golf = try XCTUnwrap(WorkbookReading.read(folder.appendingPathComponent("GolfBall.MWX")).sheets.first)
        let basil = try XCTUnwrap(WorkbookReading.read(folder.appendingPathComponent("BasilGrowth.MWX")).sheets.first)
        XCTAssertEqual(golf.taguchiPlan?.arrayColumns, [1, 2, 4, 7])
        XCTAssertEqual(golf.taguchiPlan?.interactions, [.init(0, 1)])
        XCTAssertEqual(basil.taguchiPlan?.signalLevels, [3, 5, 7, 9])
        XCTAssertEqual(basil.taguchiPlan?.signal, "C6")

        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Design")
        let staticDesign = try SessionCommands.execute("""
            OADESIGN 8 2 4;
              INTERACTIONS C1 C2;
              DESIGN;
              NAMES "Material" "Diameter" "Dimples" "Thickness";
              LEVELS "Liquid" "Tungsten" 118 156 392 422 0.03 0.06.
            """, workbook: book, sheetID: id)
        XCTAssertNil(staticDesign.issue)
        XCTAssertEqual(staticDesign.worksheet.taguchiPlan, golf.taguchiPlan)
        XCTAssertEqual(staticDesign.worksheet.columns.map(\.values), [
            ["Liquid", "Liquid", "Liquid", "Liquid", "Tungsten", "Tungsten", "Tungsten", "Tungsten"].map(Cell.text),
            [118, 118, 156, 156, 118, 118, 156, 156].map(Cell.number),
            [392, 422, 392, 422, 392, 422, 392, 422].map(Cell.number),
            [0.03, 0.06, 0.06, 0.03, 0.06, 0.03, 0.03, 0.06].map(Cell.number)
        ])
        // The shipped GolfBall worksheet has different measured settings for Thickness than the stock assignment.
        let storedGolf = try SessionCommands.execute("""
            OADESIGN 8 2 4;
              COLUMNS 1 2 4 5;
              DESIGN;
              NAMES "Material" "Diameter" "Dimples" "Thickness";
              LEVELS "Liquid" "Tungsten" 118 156 392 422 0.03 0.06.
            """, workbook: book, sheetID: id)
        XCTAssertNil(storedGolf.issue)
        XCTAssertEqual(storedGolf.worksheet.columns.map(\.values), Array(golf.columns.prefix(4).map(\.values)))

        let dynamicDesign = try SessionCommands.execute("""
            OADESIGN 8 2 5;
              COLUMNS 1 2 4 6 7;
              DESIGN;
              NAMES "Variety" "Light" "Fertilizer" "Water" "Spraying";
              SNAME "Time";
              SLEVEL 3:9/2.
            """, workbook: book, sheetID: id)
        XCTAssertNil(dynamicDesign.issue)
        XCTAssertEqual(dynamicDesign.worksheet.rowCount, 32)
        XCTAssertEqual(dynamicDesign.worksheet.columns.map(\.values), Array(basil.columns.prefix(6).map(\.values)))

        for original in [golf, basil] {
            let output = try MinitabWorksheetWriting.encode(original)
            let reopened = try XCTUnwrap(WorkbookReading.readMinitab(output, isProject: false).sheets.first)
            XCTAssertEqual(reopened.taguchiPlan, original.taguchiPlan)
            XCTAssertEqual(reopened.columns.map(\.values), original.columns.map(\.values))
        }
    }
}
