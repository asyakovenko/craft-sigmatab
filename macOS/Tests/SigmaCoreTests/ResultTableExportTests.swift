import AppKit
import XCTest
@testable import SigmaCore

final class ResultTableExportTests: XCTestCase {
    func testVisibleTableRetainsTitleHeadersValuesAndMissingCells() throws {
        let table = MinitabProjectTable(section: "Сводка", title: "Измерения <A>",
                                        headers: ["Образец", "Значение"],
                                        rows: [[.text("А&B"), .number(12.5)], [.text("Нет данных"), .missing]])
        let blocks = try ResultTableExport.blocks(for: table)
        let html = try ResultHTML.encode(blocks)
        let rtf = try ResultRTF.encode(blocks)
        for (data, type) in [(html, NSAttributedString.DocumentType.html), (rtf, .rtf)] {
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for value in ["Сводка", "Измерения <A>", "Образец", "Значение", "А&B", Cell.number(12.5).text, "Нет данных", "—"] {
                XCTAssertTrue(text.contains(value), "Missing \(value) in \(type)")
            }
        }
    }

    func testDescribeResultTableExportsToBothFormats() throws {
        let workbook = try DelimitedWorkbook.read(Data("Измерение\n10\n12\n14\n".utf8), name: "Пример")
        let result = try SessionCommands.execute("DESCRIBE C1.", workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let blocks = try ResultTableExport.blocks(for: table)
        for (data, type) in [(try ResultHTML.encode(blocks), NSAttributedString.DocumentType.html),
                             (try ResultRTF.encode(blocks), .rtf)] {
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for value in table.headers where !value.isEmpty { XCTAssertTrue(text.contains(value), value) }
            for row in table.rows { for cell in row { XCTAssertTrue(text.contains(cell.text), cell.text) } }
        }
    }

    func testRejectsMalformedSourceTable() {
        let table = MinitabProjectTable(section: nil, title: nil, headers: ["A", "B"], rows: [[.text("x")]])
        XCTAssertThrowsError(try ResultTableExport.blocks(for: table))
    }

    func testIncompletePreviewKeepsBothSavedTextGroups() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n1\n".utf8), name: "Pilot")
        let sheet = book.sheets[0]
        var run = AnalysisRun(title: "Report", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: [], parameters: [], metrics: [])
        run.minitabOutputText = ["First", "Second"]
        run.minitabTables = [.init(section: "Data", title: "Table", headers: ["Value"], rows: [[.number(1)]])]
        run.minitabGraphs = [.init(title: "Plot 1"), .init(title: "Plot 2")]
        let metadata = #"{"OutputGroups":[{"Uri":"/commands/1/groups/2/group"},{"Uri":"/commands/1/groups/3/group"}]}"#
        let group = #"{"Outputs":[{"Data":{"ClassId":403,"Strings":[{"Value":{"ClassId":398,"Base":"First"}}]}}]}"#
        let command = MinitabGraphCommand(prefix: "commands/1", metadata: Data(metadata.utf8),
            members: ["commands/1/command.json": Data(#"{"Cmnds":[]}"#.utf8),
                      "commands/1/groups/2/group.json": Data(group.utf8)], previewVersion: 64)
        XCTAssertEqual(command.rebuildPreview(treeBudget: .init()).text, ["First"])
        run.minitabGraphCommand = command
        var project = SigmaProject(workbook: book, runs: [run])
        for _ in 0..<2 {
            project = try SigmaProject.decode(project.encode())
            XCTAssertEqual(project.runs[0].minitabOutputText, ["First", "Second"])
            XCTAssertEqual(project.runs[0].minitabTables, run.minitabTables)
            XCTAssertEqual(project.runs[0].minitabGraphs, run.minitabGraphs)
        }
    }

    func testQuickSummaryAndHistogramIncludeMinitabQuartiles() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n2\n4\n6\n8\n10\n12\n14\n".utf8), name: "Pilot")
        let sheet = book.sheets[0]
        let d7 = try Statistics.describe([12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.2, 12.1, 11.4, 12.6, 12, 11.7,
                                          11.6, 11.7, 11.2, 11.5, 11.9, 11.3, 11.8, 11.4, 11.7, 11, 11.2, 11.6])
        XCTAssertEqual(d7.lowerQuartile, 11.425, accuracy: 1e-12)
        XCTAssertEqual(d7.upperQuartile, 12.075, accuracy: 1e-12)
        let quick = try Statistics.describe(sheet.columns[0].numbers).metrics
        let histogram = try HistogramAnalysis.reports(in: sheet, columns: [sheet.columns[0]], includeSummary: true)
        XCTAssertEqual(histogram.first?.metrics, quick)
        for (input, q1, q3) in [([2, 4, 6, 8, 10, 12, 14] as [Double?], 4.0, 12.0),
                                ([nil, 8], 8, 8), ([8, nil, 6, 2, 4], 2.5, 7.5)] {
            let metrics = try Statistics.describe(input).metrics
            XCTAssertEqual(metrics.first { $0.name == "Первый квартиль (Q1)" }?.value, q1)
            XCTAssertEqual(metrics.first { $0.name == "Третий квартиль (Q3)" }?.value, q3)
        }
    }

    func testDescribeFromAnalysisFormExportsSavedMetrics() throws {
        let workbook = try DelimitedWorkbook.read(Data("Измерение\n10\n12\n14\n".utf8), name: "Пример")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let column = try XCTUnwrap(sheet.columns.first)
        let metrics = try Statistics.describe(column.numbers).metrics
        let run = AnalysisRun(title: DescriptiveStatistics.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: [column.name], parameters: [], metrics: metrics)
        let data = try SigmaProject(workbook: workbook, runs: [run]).encode()
        let restored = try XCTUnwrap(SigmaProject.decode(data).runs.first)
        XCTAssertEqual(try ResultOutputExport.prepare(restored, source: .changed), [
            .text(sheet.name), .text("Данные изменились после этого расчёта"), .text(run.title),
            .text(column.name), .metrics(metrics)
        ])
        var unexpected = restored
        unexpected.minitabOutputText = ["Дополнительный результат"]
        XCTAssertThrowsError(try ResultOutputExport.prepare(unexpected, source: .current))
    }
}
