import XCTest
@testable import SigmaCore

final class PreferenceProfilesTests: XCTestCase {
    func testClipboardMarkerValidationAndProfileTransfer() throws {
        var profiles = PreferenceProfiles()
        var edits = ApplicationPreferences()
        edits.clipboardMissing = "НД"
        let id = try profiles.add("Custom", options: edits)
        var imported = PreferenceProfiles()
        let copy = try imported.importProfile(profiles.exportProfile(id))
        imported.activate(copy)
        XCTAssertEqual(imported.effective.clipboardMissing, "НД")
        for marker in ["", "12", "a\tb", "a\nb", "a b", "\"", String(repeating: "x", count: 17)] {
            edits.clipboardMissing = marker
            XCTAssertThrowsError(try imported.applyOptions(edits))
            XCTAssertEqual(imported.effective.clipboardMissing, "НД")
        }
    }

    func testNewColumnWidthPreservesBlankSheetAndExistingWidths() throws {
        var profiles = PreferenceProfiles()
        var book = Workbook(name: "Data", sheets: [])
        _ = try book.addSheet(name: "Old")
        var edits = ApplicationPreferences()
        for width in [1, 80] {
            edits.newColumnWidth = width
            try profiles.applyOptions(edits)
            let saved = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
            _ = try book.addSheet(name: "Sheet \(width)", enterAcross: true, columnWidth: saved.effective.newColumnWidth)
            XCTAssertTrue(book.sheets.last?.isBlankForDesign == true)
        }
        for width in [0, 81] {
            edits.newColumnWidth = width
            XCTAssertThrowsError(try profiles.applyOptions(edits))
            XCTAssertThrowsError(try book.addSheet(name: "Invalid", columnWidth: width))
        }
        let reopened = try SigmaProject.decode(SigmaProject(workbook: book).encode())
        XCTAssertEqual(reopened.workbook.sheets.map(\.defaultColumnWidth), [nil, 1, 80])
        XCTAssertEqual(profiles.effective.newColumnWidth, 80)
    }

    func testEnterDirectionIsCapturedOnlyWhenCreatingBlankSheets() throws {
        var profiles = PreferenceProfiles()
        var book = Workbook(name: "Data", sheets: [])
        _ = try book.addSheet(name: "Before")
        var options = ApplicationPreferences()
        options.enterAcross = true
        try profiles.applyOptions(options)
        let saved = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
        _ = try book.addSheet(name: "Across", enterAcross: saved.effective.enterAcross ?? false)
        options.enterAcross = false
        try profiles.applyOptions(options)
        _ = try book.addSheet(name: "Down", enterAcross: profiles.effective.enterAcross ?? true)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: book).encode())
        XCTAssertEqual(reopened.workbook.sheets.map { $0.enterAcross ?? false }, [false, true, false])
    }

    func testWorksheetPrintSettingsInheritIndependentlyAcrossProfiles() throws {
        var profiles = PreferenceProfiles()
        let upper = try profiles.add("Upper")
        var base = ApplicationPreferences()
        base.printRowLabels = false
        base.printColumnLabels = false
        base.printColumnNames = false
        base.printGrid = false
        let lower = try profiles.add("Lower", options: base)
        profiles.activate(upper)
        profiles.activate(lower)
        var edits = ApplicationPreferences()
        edits.printGrid = true
        try profiles.applyOptions(edits)
        var saved = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
        XCTAssertEqual(saved.effective.printRowLabels, false)
        XCTAssertEqual(saved.effective.printColumnLabels, false)
        XCTAssertEqual(saved.effective.printColumnNames, false)
        XCTAssertEqual(saved.effective.printGrid, true)
        saved.deactivate(upper)
        XCTAssertEqual(saved.effective, base)
        saved.deactivateAll()
        XCTAssertEqual(saved.effective, ApplicationPreferences())
    }

    func testHeaderlessImportDistinguishesDecimalCommasFromFieldSeparators() throws {
        var options = DelimitedWorkbook.Options()
        options.hasHeaders = false
        options.decimal = .comma
        options.skipBlankRows = true
        func read(_ text: String) throws -> [[Cell]] {
            try DelimitedWorkbook.read(Data(text.utf8), name: "Values", options: options).sheets[0].columns.map(\.values)
        }
        for separator in [";", "\t"] {
            XCTAssertEqual(try read("\r\n1,25\(separator)2,50\r\n-3,75\(separator)4,00"),
                           [[.number(1.25), .number(-3.75)], [.number(2.5), .number(4)]])
        }
        XCTAssertEqual(try read("1,2,3"), [[.number(1)], [.number(2)], [.number(3)]])
        XCTAssertEqual(try read("\"1,25\",\"2,50\""), [[.number(1.25)], [.number(2.5)]])
        XCTAssertEqual(try read("1,2,3;4"), [[.number(1)], [.number(2)], [.text("3;4")]])
        XCTAssertEqual(try read("1,25;3"), [[.number(1.25)], [.number(3)]])
        XCTAssertEqual(try read("A;B,C,D"), [[.text("A;B")], [.text("C")], [.text("D")]])
        options.field = ","
        XCTAssertEqual(try read("1,25;2,50"), [[.number(1)], [.text("25;2")], [.number(50)]])
    }

    func testDefaultBlankRowsMatchUncheckedImportOption() throws {
        for separator in [",", ";", "\t"] {
            let data = Data("A\(separator)B\r\n1\(separator)2\r\n\r\n3\(separator)4\r\n".utf8)
            var options = DelimitedWorkbook.Options()
            let sheet = try DelimitedWorkbook.read(data, name: "Rows").sheets[0]
            XCTAssertEqual(sheet.columns.map(\.values), [[.number(1), .missing, .number(3)],
                                                       [.number(2), .missing, .number(4)]])
            options.skipBlankRows = false
            XCTAssertEqual(try DelimitedWorkbook.read(data, name: "Rows", options: options).sheets[0], sheet)
            options.skipBlankRows = true
            XCTAssertEqual(try DelimitedWorkbook.read(data, name: "Rows", options: options).sheets[0].rowCount, 2)
        }
        XCTAssertThrowsError(try DelimitedWorkbook.read(Data("A,B\n1\n".utf8), name: "Short"))
        XCTAssertThrowsError(try DelimitedWorkbook.clipboardRows("A\tB\n\n1\t2"))
    }

    func testAutoDelimiterSkipsLeadingBlankRecordsWhenRequested() throws {
        var options = DelimitedWorkbook.Options()
        options.skipBlankRows = true
        for separator in [";", "\t", ","] {
            let data = Data("\r\n  \nLabel\(separator)Count\r\nТест\(separator)12\r\n".utf8)
            let sheet = try DelimitedWorkbook.read(data, name: "Leading blanks", options: options).sheets[0]
            XCTAssertEqual(sheet.columns.map(\.name), ["Label", "Count"])
            XCTAssertEqual(sheet.columns.map(\.values), [[.text("Тест")], [.number(12)]])
        }
        for separator in [";", "\t"] {
            let data = Data("\"\"\r\n\"  \"\nLabel\(separator)Count\nName\(separator)12".utf8)
            let sheet = try DelimitedWorkbook.read(data, name: "Quoted blanks", options: options).sheets[0]
            XCTAssertEqual(sheet.columns.map(\.name), ["Label", "Count"])
            XCTAssertEqual(sheet.columns.map(\.values), [[.text("Name")], [.number(12)]])
        }
        let escaped = Data("\"\"\"\"\nA;B".utf8)
        let literal = try DelimitedWorkbook.read(escaped, name: "Literal quote", options: options).sheets[0]
        XCTAssertEqual(literal.columns.map(\.name), ["\""])
        XCTAssertEqual(literal.columns.map(\.values), [[.text("A;B")]])
        let leadingTab = Data("\n\tCount\nName\t12\n".utf8)
        let sheet = try DelimitedWorkbook.read(leadingTab, name: "Unnamed", options: options).sheets[0]
        XCTAssertEqual(sheet.columns.map(\.name), ["C1", "Count"])
        let multiline = Data("\t\r\n\"A,\nB\";Count\nName;12\n".utf8)
        let quoted = try DelimitedWorkbook.read(multiline, name: "Quoted", options: options).sheets[0]
        XCTAssertEqual(quoted.columns.map(\.name), ["A,\nB", "Count"])
        options.skipBlankRows = false
        let retained = try DelimitedWorkbook.read(Data("\nLabel;Count\nName;12".utf8), name: "Keep", options: options)
        XCTAssertEqual(retained.sheets[0].columns.map(\.name), ["C1"])
        XCTAssertEqual(retained.sheets[0].rowCount, 2)
    }

    func testWSAVEQuotedMarkersStayTextBesideNumericMissingValues() throws {
        let columns = [
            Column(id: "C1", name: "Codes", kind: .text, values: [.text("*"), .text("-99"), .text("42")]),
            Column(id: "C2", name: "Values", kind: .numeric, values: [.missing, .number(1.5), .number(2)]),
            Column(id: "C3", name: "Dates", kind: .text, values: [.text("15.03.2023"), .missing, .text("*")])
        ]
        let sheet = Worksheet(id: 1, name: "Markers", rowCount: 3, columns: columns)
        for headers in [true, false] {
            for separator: Character in [";", ",", "\t"] {
                let bytes = try DelimitedWorkbook.encode(sheet, options: .init(
                    separator: separator, includesHeaders: headers, decimalComma: true,
                    minitabWorksheet: true, missingNumeric: "-99"))
                if headers && separator == "," {
                    let expected = "\u{FEFF}\"Codes\",\"Values\",\"Dates\"\r\n\"*\",-99,\"15.03.2023\"\r\n\"-99\",\"1,5\",\r\n\"42\",2,\"*\"\r\n"
                    XCTAssertEqual(bytes, Data(expected.utf8))
                }
                var options = DelimitedWorkbook.Options()
                options.field = String(separator)
                options.hasHeaders = headers
                options.decimal = .comma
                options.numericMissing = "-99"
                options.minitabText = true
                let book = try DelimitedWorkbook.read(bytes, name: "Markers", options: options)
                let restored = try SigmaProject.decode(SigmaProject(workbook: book, runs: []).encode())
                XCTAssertEqual(restored.workbook.sheets[0].columns.map(\.values), columns.map(\.values))
                options.minitabText = false
                let plain = try DelimitedWorkbook.read(bytes, name: "CSV", options: options)
                XCTAssertEqual(plain.sheets[0].columns[0].values, [.missing, .missing, .number(42)])
            }
        }
        var options = DelimitedWorkbook.Options()
        options.minitabText = true
        options.skipBlankRows = true
        let source = Data("\"Number\";\"Code\"\r\n\" \";\r\n1;\"42\"\r\n2;\"100\"\r\n".utf8)
        let values = try DelimitedWorkbook.read(source, name: "Codes", options: options).sheets[0]
        XCTAssertEqual(values.columns.map(\.values), [[.number(1), .number(2)], [.text("42"), .text("100")]])
    }

    func testMixedWSAVEImportSurvivesProjectReopen() throws {
        // Minitab 22.6 B4, observed.csv and missing-final.csv. Preserve the original inner quotes.
        let rows = [
            #""Number";"Label";"Day";"Column_4-T";"Column_5""#,
            #"1,5;"А;Б";15.03.2023;"present";1"#,
            #"*;"двойная "кавычка"";*;" ";*"#,
            "6;;17.03.2023;;3",
            #"8;"simple";18.03.2023;"tail";4"#,
            ""
        ]
        var options = DelimitedWorkbook.Options()
        options.minitabText = true
        options.windows1251WithoutBOM = true
        options.decimal = .comma
        options.numericMissing = "-99"
        options.textMissing = "NA"
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for withMarkers in [false, true] {
            var records = rows
            if withMarkers { records[2] = #"-99;"двойная "кавычка"";-99;"NA";-99"# }
            let text = records.joined(separator: "\r\n")
            let data = withMarkers ? Data(("\u{FEFF}" + text).utf8) : try XCTUnwrap(text.data(using: .windowsCP1251))
            let book = try DelimitedWorkbook.read(data, name: "Mixed", options: options)
            let reopened = try SigmaProject.decode(SigmaProject(workbook: book, runs: []).encode())
            let exported = try DelimitedWorkbook.encode(reopened.workbook.sheets[0], options: .init(
                separator: ";", decimalComma: true, encoding: withMarkers ? .utf8 : .windowsCP1251,
                minitabWorksheet: true, missingNumeric: withMarkers ? "-99" : nil))
            let format = withMarkers ? "U8CSV" : "CSV"
            var commands = [#"WSAVE "mixed.csv""#, "FTYPE", format, "FIELD", "SEMICOLON", "DECSP", "COMMA"]
            if withMarkers { commands += ["MISSING", #"NUMERIC "*" -99"#, #"TEXT " " "NA""#] }
            let script = commands.joined(separator: ";\n") + ".\n"
            try script.write(to: directory.appending(path: "export.mtb"), atomically: true, encoding: .utf8)
            let result = try SessionCommands.execute(#"EXECUTE "export.mtb"."#, workbook: reopened.workbook,
                                                     sheetID: reopened.workbook.sheets[0].id, execDirectory: directory)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, reopened.workbook)
            XCTAssertEqual(result.worksheetExports.count, 1)
            let file = try XCTUnwrap(result.worksheetExports.first)
            XCTAssertEqual(file.data, exported)
            let reimported = try DelimitedWorkbook.read(file.data, name: "Mixed", options: options)
            for sheet in [book.sheets[0], reopened.workbook.sheets[0], reimported.sheets[0]] {
                XCTAssertEqual(sheet.columns.map(\.name), ["Number", "Label", "Day", "Column_4-T", "Column_5"])
                XCTAssertEqual(sheet.columns.map(\.kind), [.numeric, .text, .dateSerial, .text, .numeric])
                XCTAssertEqual(sheet.columns[2].dateDisplay, .date)
                XCTAssertEqual(sheet.columns[2].displayText(for: sheet.columns[2].values[0]), "15.03.2023")
                XCTAssertEqual(sheet.columns.map(\.values), [
                    [.number(1.5), .missing, .number(6), .number(8)],
                    [.text("А;Б"), .text("двойная \"кавычка\""), .missing, .text("simple")],
                    [.number(45000), .missing, .number(45002), .number(45003)],
                    [.text("present"), withMarkers ? .missing : .text(" "), .missing, .text("tail")],
                    [.number(1), .missing, .number(3), .number(4)]
                ])
            }
        }
    }

    func testWSAVEReopensISODateWithoutConvertingTextOrMixedMasks() throws {
        let data = Data("""
        Day;Code;Mixed;Invalid
        *;"2023-03-15";15.03.2023;2023-02-29
        2023-03-15;"2023-03-16";2023-03-16;2023-03-16
        """.utf8)
        var options = DelimitedWorkbook.Options()
        options.minitabText = true
        let sheet = try DelimitedWorkbook.read(data, name: "Dates", options: options).sheets[0]
        XCTAssertEqual(sheet.columns.map(\.kind), [.dateSerial, .text, .text, .text])
        XCTAssertEqual(sheet.columns[0].values, [.missing, .number(45000)])
        XCTAssertEqual(sheet.columns[0].displayText(for: .number(45000)), "2023-03-15")
        XCTAssertEqual(sheet.columns[1].values, [.text("2023-03-15"), .text("2023-03-16")])
        XCTAssertEqual(try DelimitedWorkbook.read(data, name: "Strict").sheets[0].columns[0].kind, .text)
    }

    func testLegacyWSAVEDatesAndQuotesInUnicode() throws {
        let source = "Label;Day;Code\r\n\"двойная \"кавычка\"\";15.03.2023;01.02.2024\r\nNA;-99;31.02.2024\r\n"
        var settings = ApplicationPreferences()
        settings.textImport.minitabText = true
        settings.textImport.numericMissing = "-99"
        settings.textImport.textMissing = "NA"
        var profiles = PreferenceProfiles()
        try profiles.applyOptions(settings)
        let restored = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
        for data in [Data(source.utf8), Data(("\u{FEFF}" + source).utf8), try XCTUnwrap(source.data(using: .utf16))] {
            XCTAssertThrowsError(try DelimitedWorkbook.read(data, name: "Strict"))
            let sheet = try DelimitedWorkbook.read(data, name: "Mixed", options: restored.effective.textImport).sheets[0]
            XCTAssertEqual(sheet.columns[0].values, [.text("двойная \"кавычка\""), .missing])
            XCTAssertEqual(sheet.columns[1].kind, .dateSerial)
            XCTAssertEqual(sheet.columns[1].dateDisplay, .date)
            XCTAssertEqual(sheet.columns[1].values, [.number(45000), .missing])
            XCTAssertEqual(sheet.columns[2].values, [.text("01.02.2024"), .text("31.02.2024")])
        }
        let data = Data("Day\n15.03.2023\n*\n".utf8)
        XCTAssertEqual(try DelimitedWorkbook.read(data, name: "Strict").sheets[0].columns[0].kind, .text)
        XCTAssertEqual(try DelimitedWorkbook.read(data, name: "Mixed", options: settings.textImport)
            .sheets[0].columns[0].values, [.number(45000), .missing])
    }

    func testLegacyTextEncodingFollowsProfileOnlyForUnmarkedFiles() throws {
        var profiles = PreferenceProfiles()
        var options = ApplicationPreferences()
        options.textImport.windows1251WithoutBOM = true
        try profiles.applyOptions(options)
        let restored = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
        let source = "Label,Value\r\nАБ,1\r\n"
        let legacy = try XCTUnwrap(source.data(using: .windowsCP1251))
        let defaults = try JSONDecoder().decode(DelimitedWorkbook.Options.self, from: Data("{}".utf8))
        XCTAssertThrowsError(try DelimitedWorkbook.read(legacy, name: "Mixed", options: defaults))
        let unicode = "Label,Value\r\n中文,1\r\n"
        for (data, expected) in [(legacy, "АБ"), (Data(("\u{FEFF}" + unicode).utf8), "中文"),
                                 (try XCTUnwrap(unicode.data(using: .utf16)), "中文")] {
            let book = try DelimitedWorkbook.read(data, name: "Mixed", options: restored.effective.textImport)
            XCTAssertEqual(book.sheets[0].columns[0].name, "Label")
            XCTAssertEqual(book.sheets[0].columns[0].values, [.text(expected)])
            XCTAssertEqual(book.sheets[0].columns[1].values, [.number(1)])
        }
        options.textImport.windows1251WithoutBOM = false
        try profiles.applyOptions(options)
        let book = try DelimitedWorkbook.read(Data(unicode.utf8), name: "Mixed", options: profiles.effective.textImport)
        XCTAssertEqual(book.sheets[0].columns[0].values, [.text("中文")])
    }

    func testLegacyMinitabQuotedSuffixDoesNotConsumeOtherFields() throws {
        var options = DelimitedWorkbook.Options()
        options.windows1251WithoutBOM = true
        options.field = ";"
        let row = "A;B\r\n\"двойная \"кавычка\"\";2\r\n"
        let bytes = try XCTUnwrap(row.data(using: .windowsCP1251))
        let sheet = try DelimitedWorkbook.read(bytes, name: "Mixed", options: options).sheets[0]
        XCTAssertEqual(sheet.columns[0].values, [.text("двойная \"кавычка\"")])
        XCTAssertEqual(sheet.columns[1].values, [.number(2)])
        XCTAssertThrowsError(try DelimitedWorkbook.read(Data(row.utf8), name: "Strict"))
        for bad in ["\"a \"b", "\"a \"b\"", "\"a \"b;c\"\"", "\"a \"b\nc\"\"", "\"a \"b\"extra\""] {
            XCTAssertThrowsError(try DelimitedWorkbook.read(Data(("Label\n" + bad).utf8), name: "Bad", options: options))
        }
    }

    func testEffectiveProfileSettingsDriveTextImportAndSurviveExport() throws {
        var profiles = PreferenceProfiles()
        var base = ApplicationPreferences()
        base.textImport.hasHeaders = false
        base.textImport.field = ";"
        base.textImport.decimal = .comma
        base.textImport.skipBlankRows = true
        base.textImport.padShortRows = true
        base.textImport.numericMissing = "-99"
        base.textImport.qualifier = .single
        base.fileDirectory = "/tmp/quality"
        let intake = try profiles.add("Журнал", options: base)
        var priority = ApplicationPreferences()
        priority.textImport.normalizeTextCase = true
        priority.descriptiveMetrics = [.mean, .median]
        priority.fileDirectory = "/tmp/inspection"
        let inspection = try profiles.add("Приёмка", options: priority)
        profiles.activate(intake)
        profiles.activate(inspection)
        profiles.move(inspection, by: -1)

        let settings = profiles.effective
        XCTAssertEqual(settings.fileDirectory, "/tmp/inspection")
        XCTAssertEqual(settings.descriptiveMetrics, [.mean, .median])
        let data = Data("1,5;'ALPHA;A'\n\n-99;'alpha;a'\n2,0\n".utf8)
        let sheet = try DelimitedWorkbook.read(data, name: "Контроль", options: settings.textImport).sheets[0]
        XCTAssertEqual(sheet.columns.map(\.name), ["C1", "C2"])
        XCTAssertEqual(sheet.columns[0].values, [.number(1.5), .missing, .number(2)])
        XCTAssertEqual(sheet.columns[1].values, [.text("ALPHA;A"), .text("ALPHA;A"), .missing])

        var imported = PreferenceProfiles()
        let copy = try imported.importProfile(profiles.exportProfile(inspection))
        XCTAssertThrowsError(try imported.add("приёмка"))
        imported.activate(copy)
        XCTAssertEqual(imported.effective.descriptiveMetrics, [.mean, .median])
        let restored = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
        XCTAssertEqual(restored.effective, settings)
        profiles.deactivate(inspection)
        XCTAssertEqual(profiles.effective.fileDirectory, "/tmp/quality")
        profiles.deactivate(intake)
        XCTAssertNil(profiles.effective.fileDirectory)
    }

    func testStorageRejectsInheritedDelimiterMatchingQuoteUntilCorrected() throws {
        var profiles = PreferenceProfiles()
        var base = ApplicationPreferences()
        base.textImport.field = "'"
        let lower = try profiles.add("Разделитель", options: base)
        let upper = try profiles.add("Кавычки", options: ApplicationPreferences())
        profiles.activate(upper)
        profiles.activate(lower)
        let saved = try profiles.encodedForStorage()
        var edits = ApplicationPreferences()
        edits.textImport.qualifier = .single
        try profiles.applyOptions(edits)
        XCTAssertThrowsError(try profiles.encodedForStorage())
        XCTAssertNil(try JSONDecoder().decode(PreferenceProfiles.self, from: saved).effective.textImport.qualifier)
        profiles.deactivate(lower)
        XCTAssertNoThrow(try profiles.encodedForStorage())
        profiles.activate(lower)
        XCTAssertThrowsError(try profiles.encodedForStorage())
        edits.textImport.field = ";"
        try profiles.applyOptions(edits)
        let restored = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
        XCTAssertEqual(restored.effective.textImport.field, ";")
        XCTAssertEqual(restored.effective.textImport.qualifier, .single)
        XCTAssertEqual(restored.active.last?.options.textImport.field, "'")
    }

    func testFormulaPreferencesInheritExplicitFalseAndSurviveProfileExport() throws {
        var profiles = PreferenceProfiles()
        var base = ApplicationPreferences()
        base.automaticFormulas = false
        base.calculateBeforeSaving = true
        let lower = try profiles.add("Базовый", options: base)
        let upper = try profiles.add("Текущий", options: ApplicationPreferences())
        profiles.activate(upper)
        profiles.activate(lower)
        XCTAssertEqual(profiles.effective, base)
        var override = ApplicationPreferences()
        override.calculateBeforeSaving = false
        try profiles.applyOptions(override)
        let restored = try JSONDecoder().decode(PreferenceProfiles.self, from: profiles.encodedForStorage())
        XCTAssertEqual(restored.effective.automaticFormulas, false)
        XCTAssertEqual(restored.effective.calculateBeforeSaving, false)
        var imported = PreferenceProfiles()
        let copy = try imported.importProfile(profiles.exportProfile(upper))
        imported.activate(copy)
        XCTAssertNil(imported.effective.automaticFormulas)
        XCTAssertEqual(imported.effective.calculateBeforeSaving, false)
        profiles.deactivate(upper)
        XCTAssertEqual(profiles.effective, base)
    }

    func testFormulaSavePromptOverridesAndRestoresLegacyChoice() throws {
        var profiles = PreferenceProfiles()
        let legacy = try JSONDecoder().decode(ApplicationPreferences.self, from: Data(#"{"calculateBeforeSaving":true,"textImport":{}}"#.utf8))
        XCTAssertEqual(legacy.formulaSavePolicy, .always)
        let lower = try profiles.add("Base", options: legacy)
        let upper = try profiles.add("Override", options: ApplicationPreferences())
        profiles.activate(upper)
        profiles.activate(lower)
        var edits = ApplicationPreferences()
        edits.formulaSavePolicy = .ask
        try profiles.applyOptions(edits)
        XCTAssertEqual(profiles.effective.formulaSavePolicy, .ask)
        var imported = PreferenceProfiles()
        let copy = try imported.importProfile(profiles.exportProfile(upper))
        imported.activate(copy)
        XCTAssertEqual(imported.effective.formulaSavePolicy, .ask)
        edits.formulaSavePolicy = .never
        try profiles.applyOptions(edits)
        XCTAssertEqual(profiles.effective.calculateBeforeSaving, false)
        XCTAssertEqual(profiles.effective.formulaSavePolicy, .never)
        profiles.deactivate(upper)
        XCTAssertEqual(profiles.effective.formulaSavePolicy, .always)
    }

    func testInvalidProfileImportsPreserveProfilesAndActivationOrder() throws {
        var profiles = PreferenceProfiles()
        let id = try profiles.add("Контроль")
        profiles.activate(id)
        let other = try profiles.add("Резерв")
        profiles.activate(other)
        let original = profiles
        for (json, reason) in [
            ("{", "Не удалось прочитать"),
            (#"{"version":2}"#, "Версия файла"),
            (#"{"version":1,"name":"контроль","options":{"textImport":{}}}"#, "уже существует"),
            (#"{"version":1,"name":"A\u0000B","options":{"textImport":{}}}"#, "название"),
            (#"{"version":1,"name":"A","options":{"textImport":{"field":"ab"}}}"#, "разделитель"),
            (#"{"version":1,"name":"A","options":{"textImport":{},"macroDirectory":"/tmp/a\u0000b"}}"#, "папки")
        ] {
            XCTAssertThrowsError(try profiles.importProfile(Data(json.utf8))) { error in
                XCTAssertTrue(error.localizedDescription.contains(reason), error.localizedDescription)
            }
            XCTAssertEqual(profiles, original)
        }
    }

    func testDeactivateAllPreservesProfilesAndLeavesOriginalUntouched() throws {
        var original = PreferenceProfiles()
        var settings = ApplicationPreferences()
        settings.fileDirectory = "/tmp/work"
        let first = try original.add("Первый", options: settings)
        let second = try original.add("Второй")
        try original.add("Резерв")
        original.activate(second)
        original.activate(first)

        var draft = original
        draft.deactivateAll()
        XCTAssertEqual(original.activeIDs, [second, first])
        XCTAssertEqual(original.effective.fileDirectory, "/tmp/work")
        XCTAssertEqual(draft.effective, ApplicationPreferences())
        var restored = try JSONDecoder().decode(PreferenceProfiles.self, from: draft.encodedForStorage())
        XCTAssertTrue(restored.activeIDs.isEmpty)
        XCTAssertEqual(restored.available, original.profiles)
        restored.activate(first)
        XCTAssertEqual(restored.effective.fileDirectory, "/tmp/work")
    }

    func testLowerProfileChangeInheritedByUpperProfile() throws {
        var profiles = PreferenceProfiles()
        var edits = ApplicationPreferences()
        edits.fileDirectory = "/tmp/a"

        let lowerID = try profiles.add("нижний", options: edits)
        let upperID = try profiles.add("верхний", options: ApplicationPreferences())
        profiles.activate(upperID)
        profiles.activate(lowerID)

        XCTAssertEqual(profiles.effective.fileDirectory, "/tmp/a")

        profiles.move(lowerID, by: -1)
        edits.fileDirectory = "/tmp/b"
        try profiles.applyOptions(edits)
        profiles.move(upperID, by: -1)

        XCTAssertEqual(profiles.effective.fileDirectory, "/tmp/b")

        edits.fileDirectory = ""
        try profiles.applyOptions(edits)

        XCTAssertEqual(profiles.effective.fileDirectory, "")

        profiles.deactivate(upperID)

        XCTAssertEqual(profiles.effective.fileDirectory, "/tmp/b")
    }
}
