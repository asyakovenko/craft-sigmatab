import XCTest
import Foundation
@testable import SigmaCore
@testable import CraftSigmaTab

final class ParallelCoordinatesFormTests: XCTestCase {
    func testCommandsRejectMissingOrRetypedAxes() throws {
        let columns = fixtureColumns()
        var changed = columns
        changed[1].kind = .text

        var form = ParallelCoordinatesForm()
        form.axes = ["C1", "C2"]
        assertInvalid(form, columns: changed, contains: "оси отсутствуют")

        form.axes = ["C1", "C2", "C9"]
        assertInvalid(form, columns: columns, contains: "оси отсутствуют")

        form.axes = ["C1"]
        assertInvalid(form, columns: columns, contains: "не менее двух")

        form.axes = []
        assertInvalid(form, columns: columns, contains: "не менее двух")
    }

    func testCommandsRejectMissingOrRetypedGroupLabelsAndPanels() throws {
        let columns = fixtureColumns()
        var form = ParallelCoordinatesForm()
        form.axes = ["C1", "C2"]
        form.mean = true

        form.group = "C8"
        assertInvalid(form, columns: columns, contains: "Столбец групп")
        form.group = "C9"
        assertInvalid(form, columns: columns, contains: "Столбец групп")

        form.mean = false
        form.group = "C4"
        form.labels = "C8"
        assertInvalid(form, columns: columns, contains: "Столбец подписей строк")
        form.labels = "C9"
        assertInvalid(form, columns: columns, contains: "Столбец подписей строк")

        form.labels = nil
        form.panels = ["C6", "C8"]
        assertInvalid(form, columns: columns, contains: "Столбцы панелей")
        form.panels = ["C9"]
        assertInvalid(form, columns: columns, contains: "Столбцы панелей")
    }

    func testCommandsIgnoreHiddenInactiveSettings() throws {
        let columns = fixtureColumns()
        var form = ParallelCoordinatesForm()
        form.axes = ["C3", "C1"]
        form.mean = true
        form.panels = ["C6"]
        form.independent = true
        form.sort = true
        XCTAssertEqual(try form.commands(columns: columns), [
            "PARPLOT C3 C1",
            "MULTIPLE C6"
        ])

        for stale in ["C8", "C9"] {
            var meanForm = ParallelCoordinatesForm()
            meanForm.axes = ["C1", "C2"]
            meanForm.group = "C4"
            meanForm.mean = true
            meanForm.labels = stale
            meanForm.independent = true
            XCTAssertEqual(try meanForm.commands(columns: columns), [
                "PARPLOT C1 C2",
                "MEAN C4"
            ])
        }
    }

    func testCommandsPreserveAxisAndOptionOrder() throws {
        let columns = fixtureColumns()
        var form = ParallelCoordinatesForm()
        form.axes = ["C3", "C1"]
        form.group = "C4"
        form.labels = "C5"
        form.panels = ["C7", "C6"]
        form.independent = true
        form.scale = .standard
        form.sort = true
        XCTAssertEqual(try form.commands(columns: columns), [
            "PARPLOT C3 C1",
            "GROUP C4",
            "RLABEL C5",
            "MULTIPLE C6 C7",
            "INDEPENDENT",
            "SCALE 2",
            "STANDARD",
            "SORT"
        ])

        form.mean = true
        form.panels = ["C6"]
        form.scale = .shared
        form.sort = false
        XCTAssertEqual(try form.commands(columns: columns), [
            "PARPLOT C3 C1",
            "MEAN C4",
            "MULTIPLE C6",
            "SCALE 2",
            "SHARED"
        ])
    }

    func testCommandsRunDefaultWithRowLabels() throws {
        let book = profilesWorkbook()
        var form = ParallelCoordinatesForm()
        form.axes = ["C2", "C1"]
        form.labels = "C5"
        let lines = try form.commands(columns: book.sheets[0].columns)
        XCTAssertEqual(lines, ["PARPLOT C2 C1", "RLABEL C5"])

        let output = try execute(lines, workbook: book)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let run = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(run.title, "Параллельные координаты")
        XCTAssertEqual(run.inputs, ["Y", "X", "Label"])
        XCTAssertEqual(run.minitabSourceColumns, ["C2", "C1", "C5"])
        let table = try XCTUnwrap(run.minitabTables?.first)
        let plot = try XCTUnwrap(ParallelCoordinates(table: table))
        XCTAssertEqual(plot.scale, .minmax)
        XCTAssertEqual(plot.legend, "Label")
        XCTAssertEqual(plot.axes.map(\.label), ["Y", "X"])
        XCTAssertEqual(plot.profiles.map(\.label), ["one", "two", "three", "four"])
        XCTAssertEqual(try XCTUnwrap(plot.profiles.first).values, [10, 0])
        XCTAssertEqual(try XCTUnwrap(plot.profiles.last).values, [40, 3])
    }

    func testCommandsRunGroupedPanelsIndependentStandardScaleAndSort() throws {
        let book = profilesWorkbook()
        var form = ParallelCoordinatesForm()
        form.axes = ["C1", "C2", "C3"]
        form.group = "C4"
        form.labels = "C5"
        form.panels = ["C7", "C6"]
        form.independent = true
        form.scale = .standard
        form.sort = true
        let lines = try form.commands(columns: book.sheets[0].columns)
        XCTAssertEqual(lines, [
            "PARPLOT C1 C2 C3",
            "GROUP C4",
            "RLABEL C5",
            "MULTIPLE C6 C7",
            "INDEPENDENT",
            "SCALE 2",
            "STANDARD",
            "SORT"
        ])

        let output = try execute(lines, workbook: book)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let run = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2", "C3", "C5", "C4", "C6", "C7"])
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.map(\.title), ["PanelA = P1", "PanelA = P2", "PanelB = Q1", "PanelB = Q2"])
        let plots = tables.compactMap(ParallelCoordinates.init(table:))
        XCTAssertEqual(plots.count, 4)
        let first = try XCTUnwrap(plots.first)
        XCTAssertEqual(first.scale, .standard)
        XCTAssertEqual(first.legend, "Team")
        XCTAssertEqual(first.axes.map(\.label), ["Y", "X", "Z"])
        XCTAssertEqual(first.profiles.map(\.label), ["one", "two"])
        XCTAssertEqual(first.profiles.map(\.style), [0, 0])
        XCTAssertEqual(try XCTUnwrap(first.profiles.first).values, [10, 0, 5])
    }

    func testCommandsRunMeanSharedScaleWithInactiveLabels() throws {
        let book = profilesWorkbook()
        var form = ParallelCoordinatesForm()
        form.axes = ["C2", "C1"]
        form.group = "C4"
        form.mean = true
        form.labels = "C8"
        form.panels = ["C6"]
        form.independent = true
        form.scale = .shared
        let lines = try form.commands(columns: book.sheets[0].columns)
        XCTAssertEqual(lines, ["PARPLOT C2 C1", "MEAN C4", "MULTIPLE C6", "SCALE 2", "SHARED"])

        let output = try execute(lines, workbook: book)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let run = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(run.inputs, ["Y", "X", "Team", "PanelA"])
        XCTAssertEqual(run.minitabSourceColumns, ["C2", "C1", "C4", "C6"])
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.map(\.title), ["PanelA = P1", "PanelA = P2"])
        let first = try XCTUnwrap(ParallelCoordinates(table: XCTUnwrap(tables.first)))
        XCTAssertEqual(first.scale, .shared)
        XCTAssertEqual(first.legend, "Team")
        XCTAssertEqual(first.axes.map(\.label), ["Y", "X"])
        XCTAssertEqual(first.axes.map(\.bounds), [0...40, 0...40])
        XCTAssertEqual(first.profiles.map(\.label), ["A"])
        XCTAssertNil(try XCTUnwrap(first.profiles.first).row)
        XCTAssertEqual(try XCTUnwrap(first.profiles.first).values, [15, 0.5])
        let second = try XCTUnwrap(ParallelCoordinates(table: XCTUnwrap(tables.last)))
        XCTAssertEqual(second.profiles.map(\.label), ["B"])
        XCTAssertEqual(try XCTUnwrap(second.profiles.first).values, [35, 2.5])
    }

    func testCodableRoundTripPreservesAxesOrderScaleAndOptions() throws {
        let columns = fixtureColumns()
        var form = ParallelCoordinatesForm()
        form.axes = ["C3", "C1", "C2"]
        form.group = "C4"
        form.labels = "C5"
        form.panels = ["C6", "C7"]
        form.independent = true
        form.scale = .shared
        form.sort = true
        let data = try JSONEncoder().encode(form)
        let restored = try JSONDecoder().decode(ParallelCoordinatesForm.self, from: data)
        XCTAssertEqual(restored, form)
        XCTAssertEqual(try restored.commands(columns: columns), [
            "PARPLOT C3 C1 C2",
            "GROUP C4",
            "RLABEL C5",
            "MULTIPLE C6 C7",
            "INDEPENDENT",
            "SCALE 2",
            "SHARED",
            "SORT"
        ])
        for scale in ParallelCoordinates.Scale.allCases {
            form.scale = scale
            form.sort = scale != .minmax
            let decoded = try JSONDecoder().decode(ParallelCoordinatesForm.self, from: try JSONEncoder().encode(form))
            XCTAssertEqual(decoded.scale, scale)
        }
    }

    func testSanitizeDropsMissingOrRetypedColumnsPreservingOrder() {
        var retyped = fixtureColumns()
        retyped[1].kind = .text
        var form = ParallelCoordinatesForm()
        form.axes = ["C1", "C2", "C3"]
        form.group = "C8"
        form.labels = "C9"
        form.panels = ["C6", "C8", "C9"]
        form.scale = .standard
        form.sort = true
        form.sanitize(for: Worksheet(id: 1, name: "Sheet", rowCount: 2, columns: retyped))
        XCTAssertEqual(form.axes, ["C1", "C3"])
        XCTAssertNil(form.group)
        XCTAssertNil(form.labels)
        XCTAssertEqual(form.panels, ["C6"])
        XCTAssertEqual(form.scale, .standard)
        XCTAssertTrue(form.sort)
    }

    private func fixtureColumns() -> [Column] {
        [
            Column(id: "C1", name: "X", kind: .numeric, values: [.number(1), .number(2)]),
            Column(id: "C2", name: "Y", kind: .numeric, values: [.number(3), .number(4)]),
            Column(id: "C3", name: "Z", kind: .numeric, values: [.number(5), .number(6)]),
            Column(id: "C4", name: "Team", kind: .text, values: [.text("A"), .text("B")]),
            Column(id: "C5", name: "Label", kind: .text, values: [.text("one"), .text("two")]),
            Column(id: "C6", name: "PanelA", kind: .text, values: [.text("P1"), .text("P2")]),
            Column(id: "C7", name: "PanelB", kind: .numeric, values: [.number(7), .number(8)]),
            Column(id: "C8", name: "When", kind: .dateSerial, values: [.number(45_000), .number(45_001)])
        ]
    }

    private func profilesWorkbook() -> Workbook {
        let sheet = Worksheet(id: 1, name: "Profiles", rowCount: 4, columns: [
            Column(id: "C1", name: "X", kind: .numeric,
                   values: [.number(0), .number(1), .number(2), .number(3)]),
            Column(id: "C2", name: "Y", kind: .numeric,
                   values: [.number(10), .number(20), .number(30), .number(40)]),
            Column(id: "C3", name: "Z", kind: .numeric,
                   values: [.number(5), .number(5), .number(5), .number(5)]),
            Column(id: "C4", name: "Team", kind: .text,
                   values: [.text("A"), .text("A"), .text("B"), .text("B")]),
            Column(id: "C5", name: "Label", kind: .text,
                   values: [.text("one"), .text("two"), .text("three"), .text("four")]),
            Column(id: "C6", name: "PanelA", kind: .text,
                   values: [.text("P1"), .text("P1"), .text("P2"), .text("P2")]),
            Column(id: "C7", name: "PanelB", kind: .text,
                   values: [.text("Q1"), .text("Q1"), .text("Q1"), .text("Q2")])
        ])
        return Workbook(name: sheet.name, sheets: [sheet])
    }

    private func execute(_ lines: [String], workbook: Workbook) throws -> SessionCommands.Result {
        try SessionCommands.execute(lines.joined(separator: ";\n") + ".", workbook: workbook,
                                    sheetID: workbook.sheets[0].id)
    }

    private func assertInvalid(_ form: ParallelCoordinatesForm, columns: [Column], contains fragment: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try form.commands(columns: columns), file: file, line: line) { error in
            XCTAssertTrue(error.localizedDescription.contains(fragment),
                          "Ожидался текст «\(fragment)», получено: \(error.localizedDescription)", file: file, line: line)
        }
    }
}
