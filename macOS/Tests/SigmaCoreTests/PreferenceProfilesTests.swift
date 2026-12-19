import XCTest
@testable import SigmaCore

final class PreferenceProfilesTests: XCTestCase {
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
