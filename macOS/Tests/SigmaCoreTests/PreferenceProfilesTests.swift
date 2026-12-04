import XCTest
@testable import SigmaCore

final class PreferenceProfilesTests: XCTestCase {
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
        let restored = try JSONDecoder().decode(PreferenceProfiles.self, from: JSONEncoder().encode(profiles))
        XCTAssertEqual(restored.effective, settings)
        profiles.deactivate(inspection)
        XCTAssertEqual(profiles.effective.fileDirectory, "/tmp/quality")
        profiles.deactivate(intake)
        XCTAssertNil(profiles.effective.fileDirectory)
    }
}
