import AppKit
import XCTest
@testable import SigmaCore

final class ResultTableExportTests: XCTestCase {
    func testStandaloneMinitabDiagnosticRequiresMatchingVisibleMessage() throws {
        let json = """
        {"ErrorText":"* ERROR * Check trials.","Outputs":[{"Visible":true,"GraphDoc":"","Outputs":[],
          "Data":{"ClassId":401,"Severity":3,"Base":"Check trials.","SentenceValues":[]}}]}
        """
        var budget = 100
        let actual = try MinitabProjectOutput.decode(Data(json.utf8)).results(budget: &budget) { _ in nil }
        XCTAssertEqual(actual.text, ["* ERROR * Check trials."])
        XCTAssertTrue(actual.complete)
        XCTAssertTrue(actual.tables.isEmpty && actual.graphs.isEmpty)
        for (old, new) in [
            ("* ERROR * Check trials.", "* ERROR * Other."),
            ("401", "400"), ("\"Severity\":3", "\"Severity\":1"),
            ("\"GraphDoc\":\"\"", "\"GraphDoc\":\"/missing\""),
            ("\"Outputs\":[]", "\"Outputs\":[{}]"),
            ("\"SentenceValues\":[]", "\"SentenceValues\":[{\"Key\":2,\"Value\":{\"Value\":\"Extra\"}}]")
        ] {
            let altered = json.replacingOccurrences(of: old, with: new)
            let result = try MinitabProjectOutput.decode(Data(altered.utf8)).results(budget: &budget) { _ in nil }
            XCTAssertFalse(result.complete, old)
            XCTAssertTrue(result.text.isEmpty, old)
        }
        let hidden = json.replacingOccurrences(of: "true", with: "false")
        let filtered = try MinitabProjectOutput.decode(Data(hidden.utf8)).results(budget: &budget) { _ in nil }
        XCTAssertTrue(filtered.text.isEmpty)
    }

    func testNativeTTestRestoresIntervalAndGroupedHypothesisWithoutPartialTables() throws {
        let json = """
        {"Outputs":[
          {"Data":{"ClassId":406,"LiveLinkingId":"descriptive_stat_table_context_message_section","TableCol":[
            {"Value":{"ClassId":412,"UnformattedLabels":[{"Label":"N"}],"Values":[63]}},
            {"Value":{"ClassId":412,"UnformattedLabels":[],"Tag":"Lower Bound","SpanningLabelExists":true,
                      "SpanningLabel":{"SpanColumnCt":1,"Label":"90% CI for μ"},"Values":[10.399]}},
            {"Value":{"ClassId":412,"UnformattedLabels":[],"Tag":"Upper Bound","Values":[11.347]}}
          ]}},
          {"Data":{"ClassId":1364,"LiveLinkingId":"test_table_group_context_message_section","Tables":[
            {"ClassId":406,"LiveLinkingId":"hypothesis_table_test_table_group_context_message_section","TableCol":[
              {"Value":{"ClassId":410,"StringValues":[{"Value":{"Base":"Null hypothesis"}}]}},
              {"Value":{"ClassId":410,"StringValues":[{"Value":{"ClassId":397,"Base":"H₀: μ = %1","MakeSubstitutions":true,
                "SentenceValues":[{"Key":1,"Value":{"FormatType":0,"DecimalPlaceCt":-1,"Value":10}}]}}]}}
            ]},
            {"ClassId":406,"LiveLinkingId":"statistics_table_test_table_group_context_message_section","TableCol":[
              {"Value":{"ClassId":412,"UnformattedLabels":[{"Label":"P-Value"}],"Values":[0.0031]}}
            ]}
          ]}}
        ]}
        """
        let output = try MinitabProjectOutput.decode(Data(json.utf8))
        var budget = 6
        let result = output.results(budget: &budget) { _ in nil }
        XCTAssertTrue(result.complete)
        XCTAssertFalse(result.recode)
        XCTAssertEqual(result.tables.map(\.headers), [["N", "90% CI for μ · Lower Bound", "90% CI for μ · Upper Bound"], ["", ""], ["P-Value"]])
        XCTAssertEqual(result.tables.map(\.rows), [
            [[.number(63), .number(10.399), .number(11.347)]],
            [[.text("Null hypothesis"), .text("H₀: μ = 10")]], [[.number(0.0031)]]
        ])
        XCTAssertEqual(budget, 0)
        budget = 5
        let limited = output.results(budget: &budget) { _ in nil }
        XCTAssertFalse(limited.complete)
        XCTAssertEqual(limited.tables.count, 1)
        XCTAssertEqual(budget, 2)
        let damaged = json.replacingOccurrences(of: "Upper Bound", with: "Other")
            .replacingOccurrences(of: "\"Key\":1", with: "\"Key\":2")
        budget = 6
        let invalid = try MinitabProjectOutput.decode(Data(damaged.utf8)).results(budget: &budget) { _ in nil }
        XCTAssertFalse(invalid.complete)
        XCTAssertTrue(invalid.tables.isEmpty)
        XCTAssertEqual(budget, 6)
    }

    func testNativeAliasPairIsAtomicAndCannotMixTables() throws {
        let json = """
        {"Outputs":[{"Data":{"ClassId":1364,"Tables":[
            {"ClassId":406,"Tag":"AliasHeader","LiveLinkingId":"alias_header_table",
             "IsGroupedToPreviousTable":false,"IsNextTableGrouped":true,"Footnotes":[],
             "TableCol":[
              {"Value":{"ClassId":410,"UnformattedLabels":[{"Label":"Factor"}],"StringValues":[{"Value":{"ClassId":402,"Base":"A"}}]}},
              {"Value":{"ClassId":410,"UnformattedLabels":[{"Label":"Name"}],"StringValues":[{"Value":{"ClassId":402,"Base":"Temp"}}]}}
             ]},
            {"ClassId":406,"Tag":"ALIAS","LiveLinkingId":"alias_table",
             "IsGroupedToPreviousTable":true,"IsNextTableGrouped":false,"Footnotes":[],
             "TableCol":[
              {"Value":{"ClassId":410,"UnformattedLabels":[{"Label":"Aliases"}],"StringValues":[{"Value":{"ClassId":402,"Base":"A + BC"}}]}}
             ]}
        ]}}]}
        """
        for (old, new, limit) in [("ALIAS", "ALIAS", 3), ("ALIAS", "ALIAS", 2),
                                  ("alias_table", "other_table", 3), ("A + BC", "", 3),
                                  ("\"IsNextTableGrouped\":true", "\"IsNextTableGrouped\":false", 3)] {
            let input = json.replacingOccurrences(of: old, with: new)
            let valid = input == json && limit == 3
            var budget = limit
            let result = try MinitabProjectOutput.decode(Data(input.utf8)).results(budget: &budget) { _ in nil }
            XCTAssertEqual(result.complete, valid)
            XCTAssertEqual(result.tables.count, valid ? 2 : 0)
            XCTAssertEqual(budget, valid ? 0 : limit)
        }
    }

    func testNativeSamplingGroupRequiresBothLinkedTablesAndLiteralNotes() throws {
        let json = """
        {"Outputs":[{"Data":{"ClassId":1364,"Tag":"","LiveLinkingId":"","Tables":[
          {"ClassId":406,"Tag":"","LiveLinkingId":"","IsGroupedToPreviousTable":false,"IsNextTableGrouped":true,
           "Titles":[{"Value":{"ClassId":402,"Base":"Compare"}}],
           "Footnotes":[{"Value":{"ClassId":402,"Base":"Accept when Z ≥ k"}}],
           "TableCol":[
            {"Value":{"ClassId":410,"StringValues":[{"Value":{"Base":"Sample Size"}},{"Value":{"Base":"Distance"}}]}},
            {"Value":{"ClassId":412,"Values":[5,0.05]}}
           ]},
          {"ClassId":406,"Tag":"","LiveLinkingId":"","IsGroupedToPreviousTable":true,"IsNextTableGrouped":false,
           "Footnotes":[],"TableCol":[
            {"Value":{"ClassId":412,"UnformattedLabels":[{"Label":"Fraction"}],"Values":[0.4,0.5]}},
            {"Value":{"ClassId":412,"UnformattedLabels":[{"Label":"Accept"}],"Values":[1.23456e30,0.6958]}},
            {"Value":{"ClassId":412,"UnformattedLabels":[{"Label":"Reject"}],"Values":[1.23456e30,0.3042]}}
           ]}
        ]}}]}
        """
        var budget = 11
        let actual = try MinitabProjectOutput.decode(Data(json.utf8)).results(budget: &budget) { _ in nil }
        XCTAssertTrue(actual.complete)
        XCTAssertEqual(budget, 0)
        XCTAssertEqual(actual.tables.map(\.rows), [
            [[.text("Sample Size"), .number(5)], [.text("Distance"), .number(0.05)]],
            [[.text("Accept when Z ≥ k")]],
            [[.number(0.4), .missing, .missing], [.number(0.5), .number(0.6958), .number(0.3042)]]
        ])
        for (old, new) in [
            ("\"IsNextTableGrouped\":true", "\"IsNextTableGrouped\":false"),
            ("\"Tag\":\"\"", "\"Tag\":\"other\""),
            ("\"ClassId\":402,\"Base\":\"Accept", "\"ClassId\":397,\"Base\":\"Accept"),
            ("[5,0.05]", "[5]"), ("[1.23456e30,0.3042]", "[0.3042]"),
            ("", "")
        ] {
            let altered = json.replacingOccurrences(of: old, with: new)
            let limit = old.isEmpty ? 10 : 11
            budget = limit
            let result = try MinitabProjectOutput.decode(Data(altered.utf8)).results(budget: &budget) { _ in nil }
            XCTAssertFalse(result.complete)
            XCTAssertTrue(result.tables.isEmpty)
            XCTAssertEqual(budget, limit)
        }
    }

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
