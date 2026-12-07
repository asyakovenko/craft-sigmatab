import XCTest
@testable import SigmaCore

final class PredictiveModelDiagramTests: XCTestCase {
    func testInjectionProcessDiagramKeepsPredictorMembershipAndRoundTrips() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let original = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let selector = #"MDIAGRAM "classification_random_forest|1" "mars_regression|1" "regression_treenet|1""#
        let result = try SessionCommands.execute(selector + ".", workbook: original.workbook, sheetID: sheet.id,
                                                availableModels: original.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, original.workbook)
        let diagram = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(diagram.parameters.first, "model_diagram|1")
        let models = try XCTUnwrap(diagram.minitabTables?.first { $0.title == "Модели" })
        XCTAssertEqual(models.rows.map { $0[0].text }, ["Fill State", "Extra Weight", "Strength"])
        XCTAssertEqual(models.rows.map { $0[1].text }, ["classification_random_forest|1", "mars_regression|1", "regression_treenet|1"])
        let quality = try XCTUnwrap(models.headers.firstIndex(of: "Оценка (%)"))
        XCTAssertEqual(models.rows.map { $0[2].text }, ["Вневыборочная оценка (OOB)",
                                                         "Перекрёстная проверка, 5 блоков", "Перекрёстная проверка, 5 блоков"])
        XCTAssertEqual(try XCTUnwrap(models.rows[0][quality].number), 7.2443181818, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(models.rows[1][quality].number), 87.9653521415, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(models.rows[2][quality].number), 89.9190340943, accuracy: 1e-8)
        let variables = try XCTUnwrap(diagram.minitabTables?.first { $0.title == "Диапазоны переменных" })
        XCTAssertEqual(variables.rows.count, 9)
        let idColumn = try XCTUnwrap(variables.headers.firstIndex(of: "ID"))
        let publishedIDs = ["Mold Temperature": 9, "Injection Pressure": 1, "Cooling Temperature": 2,
            "Plastic Temperature": 5, "Back Pressure": 4, "Hold Pressure": 3, "Plastic Flow Rate": 6,
            "Machine": 7, "Injection Temperature": 8]
        for row in variables.rows {
            let expected = try XCTUnwrap(publishedIDs[row[0].text])
            XCTAssertEqual(row[idColumn], .number(Double(expected)), row[0].text)
        }
        let temperature = try XCTUnwrap(variables.rows.first { $0[0] == .text("Mold Temperature") })
        XCTAssertEqual(temperature[1], .text("C11"))
        XCTAssertEqual(temperature[2], .number(30.1))
        XCTAssertEqual(temperature[3], .number(1649.5))
        XCTAssertEqual(temperature.last, .text("Extra Weight, Strength"))
        let importance = try XCTUnwrap(variables.headers.firstIndex(of: "Средняя важность (%)"))
        XCTAssertEqual(try XCTUnwrap(temperature[importance].number), 200.0 / 3, accuracy: 1e-8)
        XCTAssertEqual(variables.rows.map { $0[0].text }, ["Mold Temperature", "Injection Pressure", "Cooling Temperature",
            "Plastic Temperature", "Back Pressure", "Hold Pressure", "Plastic Flow Rate", "Machine", "Injection Temperature"])
        for (row, expected) in zip(variables.rows, [66.6667, 53.7347, 46.8183, 33.3333, 28.5955, 25.1115, 23.3546, 19.5256, 0.9739]) {
            XCTAssertEqual(try XCTUnwrap(row[importance].number), expected, accuracy: 0.00005, row[0].text)
        }
        let bars = try XCTUnwrap(diagram.minitabGraphs?.first?.bars)
        XCTAssertEqual(bars.horizontal, true)
        XCTAssertEqual(bars.categories, variables.rows.map { $0[0].text })
        XCTAssertEqual(bars.values.first, variables.rows.map { $0[importance].number })

        var project = original
        project.runs.append(diagram)
        let decoded = try SigmaProject.decode(project.encode())
        XCTAssertEqual(decoded.runs.last, diagram)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let mpx = try WorkbookReading.openProject(url)
        let archived = try XCTUnwrap(mpx.runs.first { $0.parameters.first == "model_diagram|1" })
        XCTAssertEqual(archived.parameters, diagram.parameters)
        XCTAssertEqual(archived.minitabTables, diagram.minitabTables)
        XCTAssertEqual(archived.minitabGraphs?.first?.bars, bars)

        let repeated = try SessionCommands.execute(selector + ";\nTVARIABLE.", workbook: decoded.workbook,
                                                  sheetID: sheet.id, availableModels: decoded.runs)
        XCTAssertNil(repeated.issue)
        XCTAssertEqual(repeated.reports.first?.parameters.first, "model_diagram|2")
        XCTAssertEqual(repeated.reports.first?.minitabTables?.map(\.title), ["Диапазоны переменных"])
        XCTAssertEqual(repeated.reports.first?.minitabTables?.first, variables)
        XCTAssertNil(repeated.reports.first?.minitabGraphs)

        let reordered = try SessionCommands.execute(
            #"MDIAGRAM "mars_regression|1" "classification_random_forest|1" "regression_treenet|1"."#,
            workbook: mpx.workbook, sheetID: sheet.id, availableModels: mpx.runs)
        XCTAssertNil(reordered.issue)
        let reorderedTable = try XCTUnwrap(reordered.reports.first?.minitabTables?.first { $0.title == variables.title })
        let byID = reorderedTable.rows.sorted { ($0[idColumn].number ?? 0) < ($1[idColumn].number ?? 0) }
        XCTAssertEqual(byID.map { $0[0].text }, ["Machine", "Injection Pressure", "Injection Temperature", "Cooling Temperature",
            "Mold Temperature", "Hold Pressure", "Back Pressure", "Plastic Temperature", "Plastic Flow Rate"])

        let top = try SessionCommands.execute(selector + ";\nGIMPORTANCE 50.", workbook: original.workbook,
                                             sheetID: sheet.id, availableModels: original.runs)
        XCTAssertNil(top.issue)
        XCTAssertEqual(top.reports.first?.minitabTables, [])
        XCTAssertEqual(top.reports.first?.minitabGraphs?.first?.bars?.categories, Array(bars.categories.prefix(5)))
        let all = try SessionCommands.execute(#"MDIAGRAM "regression_treenet|2";"# + "\nGIMPORTANCE 0.",
                                             workbook: original.workbook, sheetID: sheet.id, availableModels: original.runs)
        XCTAssertNil(all.issue)
        XCTAssertEqual(all.reports.first?.minitabGraphs?.first?.bars?.categories.last, "Injection Temperature")
        XCTAssertEqual(all.reports.first?.minitabGraphs?.first?.bars?.values.first?.last, .some(0))
        for command in [
            #"MDIAGRAM "regression_treenet|1" "regression_treenet|2"."#,
            #"MDIAGRAM "regression_treenet|999"."#,
            selector + ";\nGIMPORTANCE 101."
        ] {
            let invalid = try SessionCommands.execute(command, workbook: original.workbook, sheetID: sheet.id,
                                                      availableModels: original.runs)
            XCTAssertNotNil(invalid.issue, command)
            XCTAssertTrue(invalid.reports.isEmpty)
            XCTAssertEqual(invalid.workbook, original.workbook)
        }
    }
}
