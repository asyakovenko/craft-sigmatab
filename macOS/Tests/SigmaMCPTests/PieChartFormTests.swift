import XCTest
import Foundation
@testable import SigmaCore
@testable import CraftSigmaTab

final class PieChartFormTests: XCTestCase {
    func testCommandsRejectColumnsMissingAfterSheetSwitch() throws {
        let columns = fixtureColumns()
        let switched = Array(columns.prefix(1))

        var summaryForm = baseForm()
        summaryForm.summary = "C2"
        assertInvalid(summaryForm, columns: switched, contains: "столбец значений")

        var frequencyForm = baseForm()
        frequencyForm.frequency = "C3"
        assertInvalid(frequencyForm, columns: switched, contains: "столбец частот")

        var groupForm = baseForm()
        groupForm.groups = ["C1", "C4"]
        assertInvalid(groupForm, columns: switched, contains: "столбцы группировки")

        var categoryForm = PieChartForm()
        categoryForm.category = "C9"
        assertInvalid(categoryForm, columns: columns, contains: "столбец категорий")
    }

    func testCommandsValidateTypesAfterColumnTypeChange() throws {
        let columns = fixtureColumns()

        var textSummary = baseForm()
        textSummary.summary = "C4"
        assertInvalid(textSummary, columns: columns, contains: "Для значений нельзя выбрать текстовый столбец")

        var textFrequency = baseForm()
        textFrequency.frequency = "C4"
        assertInvalid(textFrequency, columns: columns, contains: "Для частот выберите числовой столбец")

        var dateFrequency = baseForm()
        dateFrequency.frequency = "C5"
        assertInvalid(dateFrequency, columns: columns, contains: "Для частот выберите числовой столбец")

        var tooManyGroups = baseForm()
        tooManyGroups.groups = ["C1", "C2", "C3", "C4"]
        assertInvalid(tooManyGroups, columns: columns, contains: "до трёх столбцов группировки")
    }

    func testCommandsKeepAllowedColumnCombinationsAndOrder() throws {
        let columns = fixtureColumns()

        var dateSummary = baseForm()
        dateSummary.summary = "C5"
        XCTAssertEqual(try command(dateSummary, columns: columns), ["PIECHART C5 * C1"])

        var mixed = PieChartForm()
        mixed.category = "C2"
        mixed.summary = "C5"
        mixed.frequency = "C3"
        mixed.groups = ["C4", "C2"]
        XCTAssertEqual(try command(mixed, columns: columns), [
            "PIECHART C5 * C2",
            "PANEL C2 C4",
            "FREQUENCY C3"
        ])

        var dateGroup = baseForm()
        dateGroup.groups = ["C5"]
        XCTAssertEqual(try command(dateGroup, columns: columns), ["PIECHART C1", "PANEL C5"])
    }

    func testCommandsRunWithGroupingFrequencyAndOptions() throws {
        let workbook = executionWorkbook()
        var form = PieChartForm()
        form.category = "C1"
        form.summary = "C2"
        form.frequency = "C3"
        form.groups = ["C4"]
        form.style = .donut
        form.order = .decreasing
        form.combinedPercent = "10"
        form.angle = "45"
        form.omitsMissing = true
        form.legend = false
        form.categoryLabel = true
        form.quantityLabel = true
        form.percentLabel = true

        let lines = try command(form, columns: workbook.sheets[0].columns)
        XCTAssertEqual(lines, [
            "PIECHART C2 * C1",
            "PANEL C4",
            "FREQUENCY C3",
            "DONUT",
            "DECREASING",
            "COMBINE 10.0",
            "START 45.0",
            "NOMISS",
            "NOLEGEND",
            "SLABEL",
            "PCATEGORY",
            "PFREQUENCY",
            "PERCENT"
        ])
        let text = lines.joined(separator: ";\n") + "."
        let first = try SessionCommands.execute(text, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(first.issue, text)
        XCTAssertEqual(first.workbook, workbook)
        XCTAssertEqual(first.reports.count, 1)
        let run = try XCTUnwrap(first.reports.first)
        XCTAssertEqual(run.title, "Круговая диаграмма · Category")
        XCTAssertEqual(run.inputs, ["Category", "Value", "Frequency", "Panel"])
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2", "C3", "C4"])
        let table = try XCTUnwrap(run.minitabTables?.first)
        let chart = try XCTUnwrap(PieChart(table: table))
        XCTAssertEqual(chart.style, .donut)
        XCTAssertEqual(chart.angle, 45, accuracy: 1e-12)
        XCTAssertFalse(chart.legend)
        XCTAssertTrue(chart.labels.contains(.category))
        XCTAssertTrue(chart.labels.contains(.amount))
        XCTAssertTrue(chart.labels.contains(.percent))
        XCTAssertNil(chart.columns)
        XCTAssertNil(chart.margin)
        guard chart.panels.count == 2 else { return XCTFail("Ожидались две панели") }
        XCTAssertEqual(chart.panels.map(\.name), ["Panel = North", "Panel = South"])
        XCTAssertEqual(chart.panels[0].slices.map(\.name), ["A", "B"])
        XCTAssertEqual(chart.panels[0].slices.map(\.amount), [60, 40])
        XCTAssertEqual(try XCTUnwrap(chart.panels[0].slices.first?.fraction), 0.6, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.panels[0].slices.last?.fraction), 0.4, accuracy: 1e-12)
        XCTAssertEqual(chart.panels[1].slices.map(\.name), ["C", "B", "A", "Другие"])
        XCTAssertEqual(chart.panels[1].slices.map(\.amount), [15, 12, 7, 2])
        for (slice, expected) in zip(chart.panels[1].slices, [15.0 / 36, 12.0 / 36, 7.0 / 36, 2.0 / 36]) {
            XCTAssertEqual(try XCTUnwrap(slice.fraction), expected, accuracy: 1e-12)
        }
        let repeatOutput = try SessionCommands.execute(text, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(repeatOutput.issue, text)
        XCTAssertEqual(repeatOutput.workbook, workbook)
        XCTAssertEqual(repeatOutput.reports.first?.minitabTables, first.reports.first?.minitabTables)
    }

    private func baseForm() -> PieChartForm {
        var form = PieChartForm()
        form.category = "C1"
        return form
    }

    private func fixtureColumns() -> [Column] {
        [
            Column(id: "C1", name: "Category", kind: .text, values: [.text("A"), .text("B")]),
            Column(id: "C2", name: "Value", kind: .numeric, values: [.number(10), .number(20)]),
            Column(id: "C3", name: "Frequency", kind: .numeric, values: [.number(1), .number(2)]),
            Column(id: "C4", name: "Panel", kind: .text, values: [.text("North"), .text("South")]),
            Column(id: "C5", name: "Date", kind: .dateSerial, values: [.number(45_000), .number(45_001)]),
            Column(id: "C6", name: "Note", kind: .text, values: [.text("x"), .text("y")])
        ]
    }

    private func executionWorkbook() -> Workbook {
        let sheet = Worksheet(id: 1, name: "Pie", rowCount: 8, columns: [
            Column(id: "C1", name: "Category", kind: .text,
                   values: [.text("A"), .text("B"), .text("A"), .text("B"), .text("A"), .text("C"), .text("D"), .missing], storedRowCount: 8),
            Column(id: "C2", name: "Value", kind: .numeric,
                   values: [10, 20, 25, 12, 7, 15, 2, 100].map(Cell.number)),
            Column(id: "C3", name: "Frequency", kind: .numeric,
                   values: [1, 2, 2, 1, 1, 1, 1, 1].map(Cell.number)),
            Column(id: "C4", name: "Panel", kind: .text,
                   values: [.text("North"), .text("North"), .text("North"), .text("South"), .text("South"), .text("South"), .text("South"), .text("South")])
        ])
        return Workbook(name: sheet.name, sheets: [sheet])
    }

    private func command(_ form: PieChartForm, columns: [Column]) throws -> [String] {
        try form.commands(columns: columns) { input, name in
            let token = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard let value = Double(token), value.isFinite else {
                throw SigmaError.invalid("Введите число в поле «\(name)».")
            }
            return value
        }
    }

    private func assertInvalid(_ form: PieChartForm, columns: [Column], contains fragment: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try command(form, columns: columns), file: file, line: line) { error in
            XCTAssertTrue(error.localizedDescription.contains(fragment),
                          "Ожидался текст «\(fragment)», получено: \(error.localizedDescription)", file: file, line: line)
        }
    }
}
