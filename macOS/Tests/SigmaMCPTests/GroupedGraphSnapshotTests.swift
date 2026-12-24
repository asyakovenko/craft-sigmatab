import AppKit
import PDFKit
@testable import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class GroupedGraphSnapshotTests: XCTestCase {
    func testReplacingColumnsClearsStaleGraphInputsAndKeepsValidOptions() throws {
        let sheet = Worksheet(id: 1, name: "Changed", rowCount: 2, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [.number(1), .number(2)]),
            Column(id: "C2", name: "Group", kind: .text, values: [.text("A"), .text("B")]),
            Column(id: "C3", name: "Old frequency", kind: .text, values: [.text("a"), .text("b")])
        ])
        var interval = AnalysisInspector.IntervalPlotInputs()
        interval.responses = ["C1", "C4"]
        interval.groups = ["C2", "C5"]
        interval.by = ["C6"]
        interval.frequency = "C3"
        interval.frequenciesByResponse = ["C1": "C3", "C4": "C1"]
        interval.confidence = "90"
        interval.sanitize(for: sheet)
        XCTAssertEqual(interval.responses, ["C1"])
        XCTAssertEqual(interval.groups, ["C2"])
        XCTAssertTrue(interval.by.isEmpty)
        XCTAssertNil(interval.frequency)
        XCTAssertTrue(interval.frequenciesByResponse.isEmpty)
        XCTAssertEqual(interval.confidence, "90")

        var line = LinePlotForm()
        line.responses = ["C1", "C4"]
        line.x = "C2"
        line.group = "C5"
        line.panel = "C6"
        line.frequency = "C3"
        line.sanitize(for: sheet)
        XCTAssertEqual(line.responses, ["C1"])
        XCTAssertNil(line.group)
        XCTAssertNil(line.panel)
        XCTAssertNil(line.frequency)
        XCTAssertTrue(try line.command(in: sheet).first?.contains("(C1)*C2") == true)
        line.x = "C5"
        line.sanitize(for: sheet)
        XCTAssertNil(line.x)
        XCTAssertThrowsError(try line.command(in: sheet))
    }

    func testBoxplotSnapshotSurvivesWorksheetEditAndReopen() throws {
        _ = NSApplication.shared
        let (original, run, project) = try runEditSave("BOXPLOT C1 * C2.")
        XCTAssertEqual(run, original)
        XCTAssertEqual(run.title, "Диаграмма размаха")
        XCTAssertEqual(run.inputs, ["Value"])
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2"])
        XCTAssertTrue(run.minitabCommandLines?.first?.hasPrefix("BOXPLOT") == true)
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        XCTAssertEqual(graph.title, "Диаграмма размаха · Value")
        let panel = try XCTUnwrap(graph.boxplots?.first?.panels.first)
        XCTAssertEqual(panel.label, "")
        let groups = panel.groups
        guard groups.count == 3 else { return XCTFail("Expected three groups including missing values") }
        XCTAssertEqual(groups.map(\.label), ["Alpha", "Beta", "*"])
        XCTAssertEqual(groups.map(\.count), [2, 3, 2])
        XCTAssertEqual(groups.compactMap { $0.summary?.median }, [11, 22, 7])
        XCTAssertEqual(try XCTUnwrap(groups[0].observations), [10, 12])
        XCTAssertEqual(try XCTUnwrap(groups[1].observations), [20, 22, 28])
        XCTAssertEqual(try XCTUnwrap(groups[2].observations), [6, 8])
        let table = try XCTUnwrap(run.minitabTables?.first)
        guard table.rows.count == groups.count, table.rows.allSatisfy({ $0.count >= 6 }) else { return XCTFail("Unexpected summary shape") }
        XCTAssertEqual(table.section, graph.title)
        XCTAssertEqual(table.title, "Сводка по группам")
        XCTAssertEqual(table.headers, ["Панель", "Группа", "N", "Среднее", "Q1", "Медиана", "Q3", "Нижний ус", "Верхний ус", "Выбросы"])
        XCTAssertEqual(table.rows.map { $0[0] }, [.missing, .missing, .missing])
        XCTAssertEqual(table.rows.map { $0[1] }, [.text("Alpha"), .text("Beta"), .text("*")])
        XCTAssertEqual(table.rows.map { $0[2] }, [.number(2), .number(3), .number(2)])
        XCTAssertEqual(table.rows.map { $0[5] }, [.number(11), .number(22), .number(7)])
        let means = table.rows.compactMap { $0[3].number }
        guard means.count == 3 else { return XCTFail("Expected three means") }
        XCTAssertEqual(means[0], 11, accuracy: 1e-12)
        XCTAssertEqual(means[1], 70.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(means[2], 7, accuracy: 1e-12)
        try assertCategoryExport(run, graph: graph, table: table)
        let text = try printText(run, project: project)
        XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
        XCTAssertTrue(text.contains("Диаграмма размаха"))
        XCTAssertTrue(text.contains("Сводка по группам"))
        XCTAssertTrue(text.contains("Alpha"))
        XCTAssertTrue(text.contains("Beta"))
        XCTAssertFalse(text.contains("Gamma"))
    }

    func testIntervalPlotSnapshotSurvivesWorksheetEditAndReopen() throws {
        _ = NSApplication.shared
        let (original, run, project) = try runEditSave("INTPLOT C1 * C2.")
        XCTAssertEqual(run, original)
        XCTAssertEqual(run.title, "Интервальный график")
        XCTAssertEqual(run.inputs, ["Value"])
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2"])
        XCTAssertTrue(run.minitabCommandLines?.first?.hasPrefix("INTPLOT") == true)
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        XCTAssertEqual(graph.title, "Интервальный график · Value")
        let plot = try XCTUnwrap(graph.individualValuePlots?.first)
        XCTAssertEqual(plot.showsIndividualSymbols, false)
        let panel = try XCTUnwrap(plot.panels.first)
        XCTAssertEqual(plot.panels.count, 1)
        XCTAssertEqual(panel.label, "")
        let groups = panel.groups
        guard groups.count == 3 else { return XCTFail("Expected three groups including missing values") }
        XCTAssertEqual(groups.map(\.label), ["Alpha", "Beta", "*"])
        XCTAssertTrue(groups.allSatisfy { $0.values.count == 1 })
        let means = groups.compactMap(\.mean)
        guard means.count == 3 else { return XCTFail("Expected three means") }
        XCTAssertEqual(means[0], 11, accuracy: 1e-12)
        XCTAssertEqual(means[1], 70.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(means[2], 7, accuracy: 1e-12)
        for (index, group) in groups.enumerated() {
            XCTAssertEqual(try XCTUnwrap(group.values.first), means[index], accuracy: 1e-12)
            let interval = try XCTUnwrap(group.confidenceInterval)
            XCTAssertEqual(interval.level, 0.95)
            XCTAssertLessThan(try XCTUnwrap(interval.lower), means[index])
            XCTAssertGreaterThan(try XCTUnwrap(interval.upper), means[index])
        }
        let table = try XCTUnwrap(run.minitabTables?.first)
        guard table.rows.count == groups.count, table.rows.allSatisfy({ $0.count >= 5 }) else { return XCTFail("Unexpected summary shape") }
        XCTAssertEqual(table.section, graph.title)
        XCTAssertTrue(table.title?.hasPrefix("Доверительные интервалы · ") == true)
        XCTAssertEqual(table.headers, ["Группа", "N", "Среднее", "Нижняя граница", "Верхняя граница"])
        XCTAssertEqual(table.rows.map { $0[0] }, [.text("Alpha"), .text("Beta"), .text("*")])
        XCTAssertEqual(table.rows.map { $0[1] }, [.number(2), .number(3), .number(2)])
        for (index, group) in groups.enumerated() {
            let row = table.rows[index]
            XCTAssertEqual(try XCTUnwrap(row[2].number), try XCTUnwrap(group.mean), accuracy: 1e-12)
            let interval = try XCTUnwrap(group.confidenceInterval)
            XCTAssertEqual(try XCTUnwrap(row[3].number), try XCTUnwrap(interval.lower), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(row[4].number), try XCTUnwrap(interval.upper), accuracy: 1e-12)
        }
        try assertCategoryExport(run, graph: graph, table: table)
        let text = try printText(run, project: project)
        XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
        XCTAssertTrue(text.contains("Интервальный график"))
        XCTAssertTrue(text.contains("Alpha"))
        XCTAssertTrue(text.contains("Beta"))
        XCTAssertFalse(text.contains("Gamma"))
    }

    func testIndividualValuePlotRowLinksAndSnapshotSurviveWorksheetEdit() throws {
        _ = NSApplication.shared
        let (original, run, project) = try runEditSave("INDPLOT C1 * C2.")
        XCTAssertEqual(run, original)
        XCTAssertEqual(run.title, "График отдельных значений")
        XCTAssertEqual(run.inputs, ["Value"])
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2"])
        XCTAssertTrue(run.minitabCommandLines?.first?.hasPrefix("INDPLOT") == true)
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        XCTAssertEqual(graph.title, "График отдельных значений · Value")
        let panel = try XCTUnwrap(graph.individualValuePlots?.first?.panels.first)
        XCTAssertEqual(panel.label, "")
        let groups = panel.groups
        guard groups.count == 3 else { return XCTFail("Expected three groups including missing values") }
        XCTAssertEqual(groups.map(\.label), ["Alpha", "Beta", "*"])
        XCTAssertEqual(groups.map(\.values), [[10, 12], [20, 22, 28], [6, 8]])
        XCTAssertEqual(try XCTUnwrap(groups[0].sourceRows), [1, 3])
        XCTAssertEqual(try XCTUnwrap(groups[1].sourceRows), [4, 5, 6])
        XCTAssertEqual(try XCTUnwrap(groups[2].sourceRows), [7, 8])
        let table = try XCTUnwrap(run.minitabTables?.first)
        guard table.rows.count == groups.count, table.rows.allSatisfy({ $0.count >= 4 }) else { return XCTFail("Unexpected summary shape") }
        XCTAssertEqual(table.section, graph.title)
        XCTAssertEqual(table.title, "Сводка по группам")
        XCTAssertEqual(table.headers, ["Панель", "Группа", "N", "Среднее"])
        XCTAssertEqual(table.rows.map { $0[0] }, [.missing, .missing, .missing])
        XCTAssertEqual(table.rows.map { $0[1] }, [.text("Alpha"), .text("Beta"), .text("*")])
        XCTAssertEqual(table.rows.map { $0[2] }, [.number(2), .number(3), .number(2)])
        let means = table.rows.compactMap { $0[3].number }
        guard means.count == 3 else { return XCTFail("Expected three means") }
        XCTAssertEqual(means[0], 11, accuracy: 1e-12)
        XCTAssertEqual(means[1], 70.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(means[2], 7, accuracy: 1e-12)
        try assertCategoryExport(run, graph: graph, table: table)
        let text = try printText(run, project: project)
        XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
        XCTAssertTrue(text.contains("График отдельных значений"))
        XCTAssertTrue(text.contains("Alpha"))
        XCTAssertTrue(text.contains("Beta"))
        XCTAssertFalse(text.contains("Gamma"))
    }

    func testLinePlotGroupsAndSeriesSurviveWorksheetEditAndReopen() throws {
        _ = NSApplication.shared
        let command = "LPLOT MEAN(C1) * C3;\nGROUP C2."
        let (original, run, project) = try runEditSave(command)
        XCTAssertEqual(run, original)
        XCTAssertEqual(run.title, "Линейный график")
        XCTAssertEqual(run.inputs, ["Value", "Segment", "Group"])
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C3", "C2"])
        XCTAssertTrue(run.minitabCommandLines?.first?.hasPrefix("LPLOT") == true)
        XCTAssertNil(run.minitabGraphs)
        XCTAssertNil(run.minitabTables)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertEqual(plot.options.categoricalLinePlot, true)
        XCTAssertEqual(plot.options.timeAxis.scale?.labels(for: 1), ["Early"])
        XCTAssertEqual(plot.options.timeAxis.scale?.labels(for: 2), ["Late"])
        XCTAssertEqual(plot.series.map(\.name), ["—", "Alpha", "Beta"])
        XCTAssertEqual(plot.series.map(\.sampleNumbers), [[6, 8], [11, nil], [20, 25]])
        let parts = try ResultOutputExport.prepare(run, source: .changed)
        XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
        XCTAssertTrue(parts.contains(.text(run.title)))
        XCTAssertTrue(parts.contains(.text("Value · Segment · Group")))
        XCTAssertTrue(parts.contains(.timeSeriesGraph(plot)))
        let blocks = try ResultDocumentExport.blocks(for: run, source: .changed)
        let blockTexts = textBlocks(blocks)
        XCTAssertTrue(blockTexts.contains("Данные изменились после этого расчёта"))
        XCTAssertTrue(blockTexts.contains("Линейный график"))
        XCTAssertTrue(blockTexts.contains("Value · Segment · Group"))
        XCTAssertTrue(blockTexts.contains("Ряды: — · Alpha · Beta"))
        XCTAssertFalse(blockTexts.contains { $0.contains("Gamma") })
        let images = try imageBlocks(blocks)
        XCTAssertFalse(images.isEmpty)
        XCTAssertTrue(images.allSatisfy { $0.pixelsWide > 0 && $0.pixelsHigh > 0 })
        let text = try printText(run, project: project)
        XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
        XCTAssertTrue(text.contains("Линейный график"))
        XCTAssertTrue(text.contains("Value"))
        XCTAssertTrue(text.contains("Segment"))
        XCTAssertTrue(text.contains("Group"))
        XCTAssertFalse(text.contains("Gamma"))
    }

    private func runEditSave(_ command: String) throws -> (original: AnalysisRun, saved: AnalysisRun, project: SigmaProject) {
        let workbook = makeWorkbook()
        let output = try SessionCommands.execute(command, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(output.issue, command)
        XCTAssertEqual(output.reports.count, 1, command)
        let original = try XCTUnwrap(output.reports.first, command)
        XCTAssertEqual(original.worksheet, "Grouped")
        XCTAssertEqual(original.worksheetID, workbook.sheets[0].id)
        XCTAssertEqual(original.worksheetRevision, workbook.sheets[0].dataRevision)
        let stored = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
        XCTAssertFalse(stored.isOutdated(original))
        XCTAssertEqual(stored.runs.first, original)
        var edited = stored
        try edited.workbook.sheets[0].editCell(row: 0, columnID: "C1", text: "999")
        try edited.workbook.sheets[0].editCell(row: 3, columnID: "C2", text: "Gamma")
        XCTAssertEqual(edited.workbook.sheets[0].columns[0].values[0], .number(999))
        XCTAssertEqual(edited.workbook.sheets[0].columns[1].values[3], .text("Gamma"))
        XCTAssertNotEqual(edited.workbook.sheets[0].dataRevision, original.worksheetRevision)
        XCTAssertTrue(edited.isOutdated(original))
        let saved = try SigmaProject.decode(edited.encode())
        XCTAssertEqual(saved.runs.count, 1, command)
        let savedRun = try XCTUnwrap(saved.runs.first, command)
        XCTAssertTrue(saved.isOutdated(savedRun))
        XCTAssertEqual(savedRun.worksheetRevision, original.worksheetRevision)
        XCTAssertEqual(saved.workbook.sheets[0].columns[0].values[0], .number(999))
        XCTAssertEqual(saved.workbook.sheets[0].columns[1].values[3], .text("Gamma"))
        return (original: original, saved: savedRun, project: saved)
    }

    private func makeWorkbook() -> Workbook {
        var sheet = Worksheet(id: 1, name: "Grouped", rowCount: 8, columns: [
            Column(id: "C1", name: "Value", kind: .numeric,
                   values: [.number(10), .missing, .number(12), .number(20), .number(22), .number(28), .number(6), .number(8)]),
            Column(id: "C2", name: "Group", kind: .text,
                   values: [.text("Alpha"), .text("Alpha"), .text("Alpha"), .text("Beta"), .text("Beta"), .text("Beta"), .missing, .missing]),
            Column(id: "C3", name: "Segment", kind: .text,
                   values: [.text("Early"), .text("Early"), .text("Early"), .text("Early"), .text("Late"), .text("Late"), .text("Early"), .text("Late")])
        ])
        sheet.dataRevision = UUID()
        return Workbook(name: sheet.name, sheets: [sheet])
    }

    private func assertCategoryExport(_ run: AnalysisRun, graph: MinitabProjectGraph, table: MinitabProjectTable) throws {
        let parts = try ResultOutputExport.prepare(run, source: .changed)
        XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
        XCTAssertTrue(parts.contains(.text(run.title)))
        XCTAssertTrue(parts.contains(.text(run.inputs.joined(separator: " · "))))
        XCTAssertTrue(parts.contains(.categoryGraph(graph)))
        XCTAssertTrue(parts.contains(.text(ResultOutputExport.tablesHeading)))
        XCTAssertTrue(parts.contains(.table(table)))
        let blocks = try ResultDocumentExport.blocks(for: run, source: .changed)
        let texts = textBlocks(blocks)
        XCTAssertTrue(texts.contains("Данные изменились после этого расчёта"))
        XCTAssertTrue(texts.contains(run.title))
        XCTAssertTrue(texts.contains(run.inputs.joined(separator: " · ")))
        let exported = try XCTUnwrap(headedTables(blocks).first)
        XCTAssertEqual(exported.headers, table.headers)
        XCTAssertEqual(exported.rows, table.rows.map { row in row.map(\.text) })
        let images = try imageBlocks(blocks)
        XCTAssertFalse(images.isEmpty)
        XCTAssertTrue(images.allSatisfy { $0.pixelsWide > 0 && $0.pixelsHigh > 0 })
    }

    private func printText(_ run: AnalysisRun, project: SigmaProject) throws -> String {
        let workspace = Workspace()
        workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        XCTAssertGreaterThan(pdf.pageCount, 0)
        if let graph = run.minitabGraphs?.first, graph.boxplots != nil || graph.individualValuePlots != nil {
            let title = try XCTUnwrap(run.minitabTables?.first?.title)
            let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string?.replacingOccurrences(of: "ĸ", with: "к") }
            let summary = try XCTUnwrap(pages.first { page in
                page.filter { !$0.isWhitespace }.contains(title.filter { !$0.isWhitespace })
            }, "Missing \(title) in \(pages)")
            XCTAssertTrue(summary.contains("Среднее") && summary.contains("Alpha"), summary)
        }
        return try XCTUnwrap(pdf.string).replacingOccurrences(of: "ĸ", with: "к")
    }

    private func textBlocks(_ blocks: [ResultRTF.Block]) -> [String] {
        blocks.compactMap { block -> String? in
            guard case .text(let text) = block else { return nil }
            return text
        }
    }

    private func headedTables(_ blocks: [ResultRTF.Block]) -> [(headers: [String], rows: [[String]])] {
        blocks.compactMap { block -> (headers: [String], rows: [[String]])? in
            guard case .headedTable(let headers, let rows) = block else { return nil }
            return (headers, rows)
        }
    }

    private func imageBlocks(_ blocks: [ResultRTF.Block]) throws -> [NSBitmapImageRep] {
        try blocks.compactMap { block -> NSBitmapImageRep? in
            guard case .image(let data) = block else { return nil }
            return try XCTUnwrap(NSBitmapImageRep(data: data))
        }
    }
}
