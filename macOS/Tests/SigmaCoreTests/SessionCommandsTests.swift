import Foundation
import XCTest
@testable import SigmaCore

final class SessionCommandsTests: XCTestCase {
    func testMacroTextCommandsRejectStandaloneUseWithoutChangingConstants() throws {
        let initial = try DelimitedWorkbook.read(Data("Sample Label\n1\n".utf8), name: "Constants")
        let setup = try SessionCommands.execute("LET K1 = \"Mr.\"\nLET K2 = \"Jones\"", workbook: initial, sheetID: 0)
        XCTAssertNil(setup.issue)
        for source in ["kkset K1 \"Other\" K2 \"Name\".", "KKCAT K1 K2 K3.", "KKNAME K4 C1."] {
            let result = try SessionCommands.execute(source, workbook: setup.workbook, sheetID: 0)
            XCTAssertTrue(result.issue?.contains("только внутри макроса") == true, source)
            XCTAssertEqual(result.workbook, setup.workbook)
        }
    }

    func testChangingGraphReferenceConstantMarksHistoricalResult() throws {
        let initial = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,6\n3,8\n".utf8), name: "Constants")
        let setup = try SessionCommands.execute("LET K1=2\nLET K2=3\nMARGPLOT C2*C1;\nREFERENCE 1 K1.", workbook: initial, sheetID: 0)
        XCTAssertNil(setup.issue)
        let report = try XCTUnwrap(setup.reports.first)
        let original = SigmaProject(workbook: setup.workbook, runs: [report])
        XCTAssertFalse(original.isOutdated(report))
        for command in ["LET K1=3", "COPY K2 K1."] {
            let edit = try SessionCommands.execute(command, workbook: original.workbook, sheetID: 0)
            XCTAssertNil(edit.issue, command)
            let changed = SigmaProject(workbook: edit.workbook, runs: [report])
            XCTAssertTrue(changed.isOutdated(report), command)
            let restored = try SigmaProject.decode(changed.encode())
            XCTAssertTrue(restored.isOutdated(try XCTUnwrap(restored.runs.first)), command)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(changed).write(to: url)
            let exchange = try WorkbookReading.openProject(url)
            XCTAssertTrue(exchange.isOutdated(try XCTUnwrap(exchange.runs.first)), command)
        }
        for command in ["LET K1=2", "LET K3=5"] {
            let edit = try SessionCommands.execute(command, workbook: original.workbook, sheetID: 0)
            XCTAssertNil(edit.issue, command)
            XCTAssertFalse(SigmaProject(workbook: edit.workbook, runs: [report]).isOutdated(report), command)
        }
        let builtin = try SessionCommands.execute("MARGPLOT C2*C1;\nREFERENCE 1 K999.", workbook: initial, sheetID: 0)
        XCTAssertNil(builtin.issue)
        let builtinReport = try XCTUnwrap(builtin.reports.first)
        let override = try SessionCommands.execute("LET K999=3", workbook: builtin.workbook, sheetID: 0)
        XCTAssertNil(override.issue)
        XCTAssertTrue(SigmaProject(workbook: override.workbook, runs: [builtinReport]).isOutdated(builtinReport))
    }

    func testGraphWhereKeepsOnlyActualColumnDependencies() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Filter,Group,Unused\n0,0,2,1,A,0\n1,0,7,1,A,0\n4,0,3,1,A,0\n0,3,4,1,A,0\n1,3,9,1,A,0\n4,3,5,0,A,0".utf8), name: "Where")
        let verbs = ["TSPLOT C1", "ARGRAPH C1", "PLOT C2*C1", "MARGPLOT C2 * C1",
                     "BUBBLEPLOT C2 * C1;\nBSIZE C3", "DOTPLOT C1", "INDPLOT C1",
                     "PLTX C3*C2*C1", "SURFACEPLOT C3*C2*C1", "CONTOURPLOT C3*C2*C1"]
        for command in verbs {
            let execution = try SessionCommands.execute(command + ";\nINCLUDE;\nWHERE 'C4 > 0 AND C5 = \"A\"'.", workbook: book, sheetID: 0)
            XCTAssertNil(execution.issue, command)
            let report = try XCTUnwrap(execution.reports.first, command)
            XCTAssertEqual(report.minitabSourceColumns?.filter { $0 == "C4" }.count, 1, command)
            XCTAssertEqual(report.minitabSourceColumns?.filter { $0 == "C5" }.count, 1, command)
            XCTAssertFalse(report.minitabSourceColumns?.contains("C6") ?? true, command)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [report]).encode())
            XCTAssertEqual(project.runs.first?.minitabSourceColumns, report.minitabSourceColumns, command)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let bytes = try MinitabProjectWriting.encode(project)
                try bytes.write(to: url)
                let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first, command)
                XCTAssertEqual(restored.minitabSourceColumns, report.minitabSourceColumns, command)
            } catch { XCTFail("\(command): \(error)") }
        }
        let name = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nWHERE \"'Filter' > 0 AND C4 > 0\".", workbook: book, sheetID: 0)
        XCTAssertNil(name.issue)
        XCTAssertEqual(name.reports.first?.minitabSourceColumns?.filter { $0 == "C4" }.count, 1)
        let overwritten = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nWHERE 'C4 > 0';\nEXCLUDE;\nROWS 1.", workbook: book, sheetID: 0)
        XCTAssertNil(overwritten.issue)
        XCTAssertFalse(overwritten.reports.first?.minitabSourceColumns?.contains("C4") ?? false)
        let expression = try SessionCalculator.evaluateFormulaWithSources("IF(C4 > 0, C1, C2)", in: book.sheets[0], cancellation: {})
        XCTAssertEqual(expression.columns, ["C4", "C1", "C2"])
        XCTAssertEqual(expression.value.cells.map(\.number), [0, 1, 4, 0, 1, 3])
        let indexed = try SessionCalculator.evaluateFormulaWithSources("C4[C6[1] + 1]", in: book.sheets[0], cancellation: {})
        XCTAssertEqual(indexed.columns, ["C6", "C4"])
        XCTAssertEqual(indexed.value.cells.first?.number, 1)
    }

    func testDistributionGraphWhereKeepsConditionSourcesAndLastSelection() throws {
        let data = "Value,Group,Filter,Unused\n1,A,1,9\n2,A,1,9\n4,A,1,9\n5,B,1,9\n7,B,1,9\n8,B,0,9"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Where")
        for graph in ["ECDF C1;\nCONNECT C2", "PPLOT C1;\nSYMBOL C2;\nFITD C2"] {
            let command = graph + ";\nINCLUDE;\nWHERE 'C3 > 0 AND (C2 = \"A\" OR C2 = \"B\")'."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, graph)
            let report = try XCTUnwrap(result.reports.first, graph)
            XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2", "C3"], graph)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [report]).encode())
            XCTAssertEqual(project.runs.first?.minitabSourceColumns, report.minitabSourceColumns, graph)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabSourceColumns, report.minitabSourceColumns, graph)
            let replaced = try SessionCommands.execute(graph + ";\nINCLUDE;\nWHERE 'C3 > 0';\nEXCLUDE;\nROWS 6.", workbook: book, sheetID: 0)
            XCTAssertNil(replaced.issue, graph)
            XCTAssertEqual(replaced.reports.first?.minitabSourceColumns, ["C1", "C2"], graph)
        }
    }

    func testScatterPlotRetainsSourceRowsThroughMissingPairsAndExplicitFilters() throws {
        let data = "X,Y\n1,10\n2,*\n3,30\n3,30\n5,50"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Brush")
        let output = try SessionCommands.execute("PLOT C2*C1;\nINCLUDE;\nROWS 2:4.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let mapping = output.reports.first?.minitabTables?.first { $0.section == "PLOT · Строки листа" }
        XCTAssertEqual(mapping?.rows, [[.number(3)], [.number(4)]])
    }

    func testBrushedRowsSelectCopySubsetAndGraphAndCanReplayWithoutTheBrush() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,10\n2,20\n3,30\n4,40\n5,50".utf8), name: "Brush")
        let sheet = book.sheets[0]
        let brush = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [2, 4])
        let text = """
        PLOT C2*C1;
          INCLUDE;
          BRUSHED.
        COPY C2 C3;
          INCLUDE;
          BRUS.
        SUBSET;
          EXCLUDE;
          BRUSHED;
          NAME 'Remaining'.
        """
        let result = try SessionCommands.execute(text, workbook: book, sheetID: sheet.id, brushedSelections: [sheet.id: brush])
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertEqual(plot.observationRows, [2, 4])
        XCTAssertEqual(result.workbook.sheets[0].columns[2].sampleNumbers, [20, 40])
        XCTAssertEqual(result.workbook.sheets[1].columns[0].sampleNumbers, [1, 3, 5])
        let replay = try SessionCommands.execute(result.history.map(\.text).joined(separator: "\n"), workbook: book, sheetID: sheet.id)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.workbook.sheets.map { $0.columns.map(\.values) }, result.workbook.sheets.map { $0.columns.map(\.values) })

        let outdated = SessionCommands.BrushedSelection(revision: UUID(), rows: [2, 4])
        let rejected = try SessionCommands.execute(text, workbook: book, sheetID: sheet.id, brushedSelections: [sheet.id: outdated])
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
    }
    func testDescribeDefaultsAndGroupedGraphs() throws {
        let book = try DelimitedWorkbook.read(Data("Torque,Machine\n10,1\n14,1\n18,1\n22,1\n,1\n20,2\n24,2\n28,2\n32,2\n".utf8), name: "Torque")
        let output = try execute("DESCRIBE C1;\nBY C2;\nGHISTOGRAM;\nGNHISTOGRAM;\nGINDPLOT;\nGBOXPLOT.", workbook: book)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
        let table = try XCTUnwrap(report.minitabTables?.first)
        XCTAssertEqual(table.headers, ["Переменная", "Machine", "N", "N*", "Mean", "SE Mean", "StDev", "Minimum", "Q1", "Median", "Q3", "Maximum"])
        XCTAssertEqual(table.rows[0][1...4], [.number(1), .number(4), .number(1), .number(16)])
        XCTAssertEqual(Array(table.rows[1].suffix(5)), [20, 21, 26, 31, 32].map { .number(Double($0)) })
        let histograms = report.minitabGraphs?.flatMap { $0.histograms ?? [] } ?? []
        XCTAssertEqual(histograms.map { $0.panels.count }, [2, 2])
        XCTAssertTrue(histograms.last?.panels.allSatisfy { !$0.fit.isEmpty } == true)
        XCTAssertEqual(report.minitabGraphs?.compactMap { $0.individualValuePlots?.first?.panels.first?.groups.count }, [2])
        XCTAssertEqual(report.minitabGraphs?.compactMap { $0.boxplots?.first?.panels.first?.groups.count }, [2])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: output.workbook, runs: output.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let restored = reopened.runs.flatMap { $0.minitabGraphs ?? [] }.flatMap { $0.histograms ?? [] }
        XCTAssertEqual(restored.map { $0.panels.map(\.label) }, histograms.map { $0.panels.map(\.label) })
        XCTAssertEqual(restored.map(\.sharedY), histograms.map(\.sharedY))
        for (actual, expected) in zip(restored, histograms) {
            XCTAssertTrue(actual == expected, "MPX must preserve bin counts and curve coordinates")
        }
    }

    func testDescribeAliasesAndModeKeepMissingAndConstantGroups() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group\n5,A\n5,A\n6,A\n6,A\n*,B\n*,B\n".utf8), name: "Modes")
        let output = try execute("DESC C1;\nBY C2;\nMODE;\nNMissing;\nStDeviation;\nQOne.", workbook: book)
        XCTAssertNil(output.issue)
        let table = try XCTUnwrap(output.reports.first?.minitabTables?.first)
        XCTAssertEqual(table.headers, ["Переменная", "Group", "N*", "StDev", "Q1", "Mode", "N for Mode"])
        XCTAssertEqual(Array(table.rows[0].suffix(2)), [.text("5, 6"), .number(2)])
        XCTAssertEqual(Array(table.rows[1].dropFirst(2)), [.number(2), .missing, .missing, .missing, .missing])
    }

    func testHelpOpensOncePerRequestWithoutAddingOutput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "hElP.\nNOTE HELP.".write(to: root.appendingPathComponent("guide.MTB"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("X\n42\n".utf8), name: "Example")
        func run(_ text: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(text, workbook: book, sheetID: book.sheets[0].id, execDirectory: root)
        }
        let result = try run("EXECUTE 'guide'.")
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.history.map(\.text), ["HELP.", "NOTE HELP."])
        XCTAssertEqual(result.reports.compactMap(\.minitabOutputText), [["HELP."]])
        let replay = try run(XCTUnwrap(result.history.first?.text))
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.workbook, book)
        XCTAssertTrue(replay.reports.isEmpty)
        XCTAssertNotEqual(replay.history.first?.id, result.history.first?.id)
        for text in ["HELP C1.", "HELP;\nTITLE 'Title'.", "HELPER."] {
            let invalid = try run(text)
            XCTAssertNotNil(invalid.issue, text)
            XCTAssertTrue(invalid.history.isEmpty, text)
        }
    }

    func testNotePreservesLiteralTextInExecAndHistory() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let text = " Этап #1; LET C1 = 99. \""
        let command = "nOtE " + text
        try ("MTB > " + command + "\r\nNOTE Итог.").write(to: root.appending(path: "notes.MTB"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("Rating\n1\n2\n".utf8), name: "Ratings")
        func run(_ source: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(source, workbook: book, sheetID: book.sheets[0].id, execDirectory: root)
        }
        let result = try run("EXECUTE 'notes'.")
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.compactMap(\.minitabOutputText), [[text], ["Итог."]])
        XCTAssertEqual(result.worksheet.dataRevision, book.sheets[0].dataRevision)
        XCTAssertEqual(result.worksheet.columns.first?.numbers, [1, 2])
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened.runs.compactMap(\.minitabOutputText), [[text], ["Итог."]])
        XCTAssertEqual(reopened.sessionHistory, result.history)
        let record = try XCTUnwrap(reopened.sessionHistory.first { $0.text == command })
        XCTAssertEqual(try run(record.text).reports.first?.minitabOutputText, [text])
        XCTAssertNotNil(try run("NOTE конец; ").issue)
        XCTAssertNotNil(try run("NOTEBOOK C1").issue)
    }

    func testWorksheetRenameKeepsGraphSourceAfterReopen() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n2\n4\n6\n".utf8), name: "Original")
        let result = try SessionCommands.execute("ECDF C1.\nWORKSHEET 'Original';\nRENAME 'Renamed'.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        var renamed = result.workbook
        let replacement = try renamed.addSheet(name: "Original")
        let project = SigmaProject(workbook: renamed, runs: result.reports)
        let restored = try SigmaProject.decode(project.encode())
        let graph = try XCTUnwrap(restored.runs.first)
        XCTAssertEqual(graph.worksheet, "Original")
        XCTAssertNotEqual(graph.worksheetID, replacement)
        XCTAssertEqual(restored.workbook.sheets.first { $0.id == graph.worksheetID }?.name, "Renamed")
        XCTAssertFalse(restored.isOutdated(graph))
    }

    func testWorksheetRenameUsesLastActionAndKeepsTheOriginalData() throws {
        var book = try DelimitedWorkbook.read(Data("Value\n2\n4\n".utf8), name: "Worksheet 1")
        let other = try book.addSheet(name: "Worksheet 4")
        let renamed = try SessionCommands.execute("WORKSHEET 'Worksheet 4';\nRENAME 'TestSheet'.", workbook: book, sheetID: 0)
        XCTAssertNil(renamed.issue)
        XCTAssertEqual(renamed.worksheet.id, other)
        var expected = book
        try expected.renameSheet(id: other, name: "TestSheet")
        XCTAssertEqual(renamed.workbook, expected)
        XCTAssertEqual(renamed.worksheet, expected.sheets.last)
        let selected = try SessionCommands.execute("WORKSHEET 'TestSheet';\nRENAME 'Ignored';\nCURRENT.",
                                                   workbook: expected, sheetID: 0)
        XCTAssertNil(selected.issue)
        XCTAssertEqual(selected.worksheet.id, other)
        XCTAssertEqual(selected.workbook, expected)
        for option in ["RENAME 'Worksheet 1'", "RENAME ' worksheet 1 '", "RENAME ' '", "RENAME K7",
                       "RENAME 'Temp';\nCLOSE", "CURRENT;\nRENAME"] {
            let rejected = try SessionCommands.execute("WORKSHEET 'TestSheet';\n\(option).", workbook: expected, sheetID: 0)
            XCTAssertNotNil(rejected.issue, option)
            XCTAssertTrue(rejected.history.isEmpty, option)
            XCTAssertEqual(rejected.worksheet.id, 0, option)
            XCTAssertEqual(rejected.workbook, expected, option)
        }
        let result = try SessionCommands.execute("""
            LET K1 = "New Name"
            WORKSHEET "TestSheet";
              CURRENT;
              RENAME K1.
            LET K2 = 7
            WORKSHEET "New Name".
            """, workbook: expected, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.id, other)
        XCTAssertEqual(result.worksheet.name, "New Name")
        XCTAssertEqual(result.worksheet.resolvedConstant(2)?.value, 7)
        XCTAssertEqual(result.workbook.sheets.first?.columns, book.sheets.first?.columns)
    }

    func testWorksheetSwitchInExecUsesCurrentBookAndRejectsAmbiguousNames() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var book = try DelimitedWorkbook.read(Data("Value\n1\n2\n".utf8), name: "Source")
        let other = try book.addSheet(name: "Other sheet")
        try """
            LET C1 = C1 + 1
            LET K1 = "other sheet"
            WORKSHEET K1;
              CURRENT.
            LET K2 = 42
            WORKSHEET "Source".
            """.write(to: root.appending(path: "switch.MTB"), atomically: false, encoding: .utf8)
        let result = try SessionCommands.execute("EXECUTE 'switch'.", workbook: book, sheetID: 0, execDirectory: root)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.id, 0)
        XCTAssertEqual(result.worksheet.columns.first?.numbers, [2, 3])
        XCTAssertTrue(result.updatesFormulaModeOrAllSheets)
        XCTAssertEqual(result.history.first { $0.text.hasPrefix("LET K2") }?.worksheet, "Other sheet")
        let selected = try SessionCommands.execute("WORKSHEET 'Other sheet'.", workbook: result.workbook, sheetID: 0)
        XCTAssertNil(selected.issue)
        XCTAssertEqual(selected.worksheet.id, other)
        XCTAssertEqual(selected.worksheet.resolvedConstant(2)?.value, 42)
        XCTAssertEqual(selected.workbook, result.workbook)
        XCTAssertNil(selected.lastColumnID)
        _ = try book.addSheet(name: "OTHER SHEET")
        for command in ["WORKSHEET 'Other sheet'.", "WORKSHEET 'Absent'.", "WORKSHEET 'Source';\nCLOSE.", "WORKSHEET K1."] {
            let rejected = try SessionCommands.execute(command + "\nLET K2 = 42", workbook: book, sheetID: 0)
            XCTAssertNotNil(rejected.issue, command)
            XCTAssertEqual(rejected.worksheet.id, 0)
            XCTAssertEqual(rejected.workbook, book)
        }
    }

    func testEchoExecSwitchMatchesMinitabTrace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "ECHO.\nNOTE SigmaTrace\nPRINT C1. # hidden\nNOECHO.\nNOTE SigmaEnd".write(
            to: root.appendingPathComponent("reference.MTB"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Test")
        let result = try SessionCommands.execute("EXECUTE 'reference'.", workbook: book, sheetID: 0, execDirectory: root)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.filter { $0.title == "Выполнение Exec — reference.MTB" }.compactMap(\.minitabOutputText),
                       [["NOTE SigmaTrace", "PRINT C1. # hidden", "NOECHO."]])
        XCTAssertEqual(result.reports.filter { $0.title == "Примечание" }.compactMap(\.minitabOutputText), [["SigmaEnd"]])
    }

    func testEchoExecFollowsHistoryAndNestedSwitches() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "SET C2\n4 5\nEND\nEXECUTE 'inner'.\nNOTE finished".write(
            to: root.appendingPathComponent("outer.MTB"), atomically: false, encoding: .utf8)
        try "LET K1 = 2 # hidden\nNOECHO.\nNOTE inner".write(
            to: root.appendingPathComponent("inner.MTB"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("X\n1\n2".utf8), name: "Test")
        let enabled = try SessionCommands.execute("echo.", workbook: book, sheetID: 0)
        XCTAssertNil(enabled.issue)
        XCTAssertTrue(enabled.reports.isEmpty)
        let result = try SessionCommands.execute("EXECUTE 'outer'.", workbook: book, sheetID: 0,
                                                 precedingHistory: enabled.history, execDirectory: root)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.dropFirst().first?.numbers, [4, 5])
        XCTAssertEqual(result.reports.compactMap(\.minitabOutputText),
                       [["inner"], ["LET K1 = 2 # hidden", "NOECHO."], ["finished"],
                        ["SET C2", "EXECUTE 'inner'."]])
        XCTAssertTrue(result.history.contains { $0.text == "NOECHO." })
        let replay = try SessionCommands.execute("EXECUTE 'inner'.", workbook: book, sheetID: 0,
                                                 precedingHistory: enabled.history + result.history, execDirectory: root)
        XCTAssertEqual(replay.reports.compactMap(\.minitabOutputText), [["inner"]])
    }

    func testEchoExecKeepsConnectionDetailsOutOfResults() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "ECHO.\nNOTE stage #1\nODBC;\nCONNECT \"fixture-only\".".write(
            to: root.appendingPathComponent("trace.MTB"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Test")
        let result = try SessionCommands.execute("EXECUTE 'trace'.", workbook: book, sheetID: 0, execDirectory: root)
        XCTAssertNotNil(result.issue)
        XCTAssertEqual(result.reports.compactMap(\.minitabOutputText), [["NOTE stage #1"]])
        for text in ["ECHO 1.", "NOECHO;\nTITLE 'bad'.", "ECHOES."] {
            let invalid = try SessionCommands.execute(text, workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue)
            XCTAssertTrue(invalid.history.isEmpty)
        }
    }

    func testExecReplaysNestedFilesWithSharedWorksheetAndHistory() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let subfolder = root.appending(path: "nested", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "MTB > EXEC \"nested/inner script\".\n".write(to: root.appending(path: "Minitab.MTB"), atomically: false, encoding: .utf8)
        try "LET K1 = K1 + 1\nLET C1 = C1 + K1\n".write(to: subfolder.appending(path: "inner script.MTB"), atomically: false, encoding: .utf16)
        let book = try DelimitedWorkbook.read(Data("Rating\n1\n2\n".utf8), name: "Ratings")
        let result = try SessionCommands.execute("""
            LET K1 = 0
            LET K2 = 2
            EXECUTE "Minitab" K2.
            EXECUTE "missing" 0.
            EXECUTE.
            """, workbook: book, sheetID: book.sheets[0].id, execDirectory: root)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.first?.numbers, [7, 8])
        XCTAssertEqual(result.history.filter { $0.text.hasPrefix("LET C1") }.count, 3)
    }

    func testWorksheetSaveUsesExecDirectoryAndTheSheetAtCommandTime() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let nested = root.appending(path: "nested", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
            SET C1
              1 2
            END
            WSAVE "worksheet snapshot".
            LET C1 = C1 + 10
            """#
        try source.write(to: nested.appending(path: "save.mtb"), atomically: false, encoding: .utf8)
        let sheet = Worksheet(id: 1, name: "Original", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(#"EXECUTE "nested/save.mtb"."#, workbook: book, sheetID: sheet.id,
                                                 execDirectory: root)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.first?.numbers, [11, 12])
        let export = try XCTUnwrap(result.worksheetExports.first)
        let destination = nested.appending(path: "worksheet snapshot.MWX").standardizedFileURL
        XCTAssertEqual(result.worksheetExports.count, 1)
        XCTAssertEqual(export.destination, destination)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        try Data("previous".utf8).write(to: destination)
        try export.write()
        let saved = try WorkbookReading.read(destination)
        XCTAssertEqual(saved.sheets.first?.columns.first?.numbers, [1, 2])
        XCTAssertEqual(book.sheets.first?.columns.count, 0)

        let protected = nested.appending(path: "protected.MWX")
        try Data("protected".utf8).write(to: protected)
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: protected)
        XCTAssertThrowsError(try export.write())
        XCTAssertEqual(try Data(contentsOf: protected), Data("protected".utf8))

        let denied = try SessionCommands.execute(#"WSAVE "snapshot.MWX"."#, workbook: book, sheetID: sheet.id)
        XCTAssertTrue(denied.issue?.contains("локальный каталог") == true)
        XCTAssertTrue(denied.worksheetExports.isEmpty)
        let alternateFormat = try SessionCommands.execute(#"WSAV "snapshot.csv"."#, workbook: book, sheetID: sheet.id,
                                                          execDirectory: root)
        XCTAssertTrue(alternateFormat.issue?.contains("MWX") == true)
        XCTAssertTrue(alternateFormat.worksheetExports.isEmpty)
    }

    func testCDChangesRelativeExecAndWorksheetSaveWithoutChangingProcessDirectory() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let output = root.appending(path: "output set", directoryHint: .isDirectory)
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try #"WSAVE "sheet"."#.write(to: output.appending(path: "save.mtb"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n".utf8), name: "Values")
        let id = book.sheets[0].id
        let base = URL(fileURLWithPath: root.path, isDirectory: false)
        XCTAssertEqual(SessionExec.localURL("saved.MWX", relativeTo: base).path,
                       root.appendingPathComponent("saved.MWX").standardizedFileURL.path)
        let processDirectory = files.currentDirectoryPath
        let result = try SessionCommands.execute(#"""
            CD "output set".
            EXECUTE "save.mtb".
            CD
            CD ..
            CD
            """#, workbook: book, sheetID: id, execDirectory: base)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheetExports.map(\.destination), [output.appending(path: "sheet.MWX").standardizedFileURL])
        XCTAssertEqual(result.reports.compactMap { $0.minitabTables?.first?.rows.first?.first },
                       [.text(output.standardizedFileURL.path), .text(root.standardizedFileURL.path)])
        XCTAssertEqual(result.workingDirectory?.path, root.standardizedFileURL.path)
        let selected = try SessionCommands.execute(#"CD "output set"."#, workbook: book, sheetID: id, execDirectory: root)
        XCTAssertNil(selected.issue)
        let next = try SessionCommands.execute(#"WSAVE "retained.MWX"."#, workbook: book, sheetID: id,
                                               execDirectory: root, workingDirectory: selected.workingDirectory)
        XCTAssertNil(next.issue)
        XCTAssertEqual(next.worksheetExports.map(\.destination),
                       [output.appending(path: "retained.MWX").standardizedFileURL])
        let invalid = try SessionCommands.execute(#"CD "missing"."#, workbook: book, sheetID: id,
                                                  execDirectory: root, workingDirectory: selected.workingDirectory)
        XCTAssertTrue(invalid.issue?.contains("не найден") == true)
        XCTAssertEqual(invalid.workingDirectory, selected.workingDirectory)
        let denied = try SessionCommands.execute("CD", workbook: book, sheetID: id, workingDirectory: root)
        XCTAssertTrue(denied.issue?.contains("локальный каталог") == true)
        XCTAssertNil(denied.workingDirectory)
        XCTAssertEqual(files.currentDirectoryPath, processDirectory)
    }

    func testExecReportsNestedLocationAndKeepsCompletedCommands() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "LET C1 = C1 + 1\nNOTHING\nLET C1 = C1 + 100\n"
            .write(to: root.appending(path: "partial.mtb"), atomically: false, encoding: .utf8)
        try "EXEC \"loop.mtb\"\n".write(to: root.appending(path: "loop.mtb"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("Rating\n1\n2\n".utf8), name: "Ratings")
        let result = try SessionCommands.execute("EXEC \"partial.mtb\"\nLET C1 = C1 + 100", workbook: book,
                                                 sheetID: book.sheets[0].id, execDirectory: root)
        XCTAssertEqual(result.worksheet.columns.first?.numbers, [2, 3])
        XCTAssertTrue(result.issue?.contains("partial.mtb, строка 2") == true)
        let loop = try SessionCommands.execute("EXEC \"loop.mtb\"", workbook: book,
                                               sheetID: book.sheets[0].id, execDirectory: root)
        XCTAssertTrue(loop.issue?.contains("5") == true)
        XCTAssertEqual(loop.workbook, book)
    }

    func testConvertWorksheetColumnsToTextAndConcatenate() throws {
        let book = try DelimitedWorkbook.read(Data("Item,Size,Price\n6501,S,\n6502,L,1.375\n".utf8), name: "Parts")
        let run = try execute("TEXT C1 C1.\nCONCATENATE C1 C2 'Item and size'.\nTEXT C3 C5;\nDECIMALS 2;\nMISSING \"NA\".", workbook: book)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.first?.kind, .text)
        guard run.worksheet.columns.count == 5 else { return XCTFail("Missing converted columns") }
        XCTAssertEqual(run.worksheet.columns.first?.name, "Item")
        XCTAssertEqual(run.worksheet.columns[3].values, [.text("6501S"), .text("6502L")])
        XCTAssertEqual(run.worksheet.columns[4].values, [.text("NA"), .text("1.38")])
        let swap = try execute("TEXT C1-C2 C2-C1.", workbook: book)
        XCTAssertNil(swap.issue)
        XCTAssertEqual(swap.worksheet.columns[0].values, [.text("S"), .text("L")])
        XCTAssertEqual(swap.worksheet.columns[1].values, [.text("6501"), .text("6502")])
        let bad = try execute("TEXT C1 C3 C4 C4.", workbook: book)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }

    func testConcatenateWorksheetTextColumns() throws {
        let book = try DelimitedWorkbook.read(Data("Part,Code,Suffix,N\n192-,42-,A007,4\n123-,45-,B009,5\nX,,Y,6\n".utf8), name: "Parts")
        let result = try execute("CONCATENATE C1-C3 C5.\nCONC 'Part' C3 C1.", workbook: book)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last?.values, [.text("192-42-A007"), .text("123-45-B009"), .text("XY")])
        XCTAssertEqual(result.worksheet.columns.first?.values, [.text("192-A007"), .text("123-B009"), .text("XY")])
        let rejected = try execute("CONC C1 C4 C5.", workbook: result.workbook)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, result.workbook)
    }

    func testDiscreteProbabilityReportsWithoutInput() throws {
        let book = try DelimitedWorkbook.read(Data("X,Mass\n4,0.3\n-2,0.2\n0.5,0.5\n".utf8), name: "Support")
        let run = try execute("PDF;\nINTEGER 1 6.\nCDF;\nDISCRETE C1 C2.\nCDF;\nPOISSON 1.\nPDF;\nGEOM 1;\nTOTAL.", workbook: book)
        XCTAssertNil(run.issue)
        let tables = run.reports.compactMap { $0.minitabTables?.first }
        XCTAssertEqual(tables.count, 4)
        guard tables.count == 4 else { return }
        XCTAssertEqual(tables[0].rows.map { $0[0].number }, [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(tables[0].rows.last?[1].number, 1.0 / 6)
        XCTAssertEqual(tables[1].rows.map { $0[0].number }, [-2, 0.5, 4])
        XCTAssertEqual(tables[1].rows.map { $0[1].number }, [0.2, 0.7, 1])
        XCTAssertEqual(tables[2].rows.first?[0].number, 0)
        XCTAssertEqual(tables[2].rows.last?[0].number, 7)
        XCTAssertEqual(tables[3].rows, [[.number(1), .number(1)]])
        XCTAssertEqual(run.worksheet.columns.count, book.sheets[0].columns.count)
        for command in ["INVCDF;\nPOIS 1.", "CDF;\nNORMAL.", "PDF."] {
            XCTAssertNotNil(try execute(command, workbook: book).issue)
        }
    }

    func testStudentAndFisherRetainSmallOffsetsFromTheMedian() throws {
        let expected = 0.4999960105781934 // scipy.special.stdtr(999999, -1e-5)
        let summary = (count: 1_000_000, mean: 1e-8, stdev: 1.0)
        let t = try Statistics.oneSample(summary, null: 0, confidence: 0.95, alternative: .twoSided)
        XCTAssertEqual(t.statistic, 1e-5, accuracy: 1e-19)
        XCTAssertEqual(t.p, 2 * expected, accuracy: 1e-13)
        XCTAssertEqual(try Statistics.fSurvival(1e-10, numeratorDF: 1, denominatorDF: t.df), t.p, accuracy: 1e-13)
        XCTAssertEqual(try StudentT.survival(-1e-5, df: t.df), 1 - expected, accuracy: 1e-13)
        XCTAssertEqual(try StudentT.inverseSurvival(expected, df: t.df), 1e-5, accuracy: 1e-13)
        let book = try DelimitedWorkbook.read(Data("X\n0.00001\n".utf8), name: "Student")
        let result = try execute("CDF C1 C2;\nT 999999.\nINVCDF C2 C3;\nT 999999.", workbook: book)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        XCTAssertEqual(try XCTUnwrap(columns.first { $0.id == "C2" }?.values.first?.number), 1 - expected, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(columns.first { $0.id == "C3" }?.values.first?.number), 1e-5, accuracy: 1e-13)
    }

    func testLargeFisherCenterConvergesWithoutLosingTheTail() throws {
        let df = 10_000_000.0
        func upper(_ f: Double) throws -> Double {
            try Statistics.fSurvival(f, numeratorDF: df, denominatorDF: df)
        }
        XCTAssertEqual(try upper(1), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try upper(1.0001) + upper(1 / 1.0001), 1, accuracy: 1e-11)
        XCTAssertGreaterThan(try upper(1.01), 0)
        XCTAssertEqual(try Statistics.fSurvival(1, numeratorDF: 1_000_000, denominatorDF: 999_999),
                       0.5000000001329808, accuracy: 1e-11)
        XCTAssertEqual(try Statistics.fSurvival(1, numeratorDF: 1, denominatorDF: df),
                       2 * (try StudentT.survival(1, df: df)), accuracy: 1e-12)
    }

    func testLargeDegreesOfFreedomPreserveStudentAndFisherProbabilities() throws {
        // Independent beta integrals evaluated at 75 decimal digits.
        let df = 10_000_000.0
        XCTAssertEqual(try StudentT.survival(1, df: df), 0.15865526602999297, accuracy: 1e-12)
        let density = try ContinuousDistribution.student.calculate("PDF", x: 0, first: df, second: 0, third: 0)
        XCTAssertEqual(density, 0.3989422704278758, accuracy: 1e-13)
        let upper = try Statistics.fSurvival(0.99, numeratorDF: 1000, denominatorDF: df)
        XCTAssertEqual(upper, 0.5829426676417267, accuracy: 1e-11)
        let nearHalf = try StudentT.inverseSurvival(0.5.nextDown, df: df)
        XCTAssertEqual(nearHalf, (0.5 - 0.5.nextDown) / density, accuracy: 1e-21)
    }

    func testStudentCauchyTailRemainsRepresentableWhenTheSquareOverflows() throws {
        let tail = try StudentT.survival(1e200, df: 1)
        XCTAssertEqual(tail * 1e200, 1 / .pi, accuracy: 1e-14)
        XCTAssertEqual(try StudentT.inverseSurvival(1e-200, df: 1) * 1e-200, 1 / .pi, accuracy: 1e-14)
    }

    func testStudentProbabilityCommandsWithSignedNoncentrality() throws {
        let phi = { (z: Double) in erfc(-z / sqrt(2.0)) / 2 }
        let reference = phi(-1) + exp(-1.0 / 3) * phi(1 / sqrt(3.0)) / sqrt(3.0)
        let book = try DelimitedWorkbook.read(Data("X,P\n-1,0\n0,\(reference)\n1,1\n".utf8), name: "Student")
        let run = try execute("PDF C1 C3;\nT 1.\nCDF C1 C4;\nT 2 1.\nCDF C1 C5;\nT 2 -1.\nINVCDF C2 C6;\nT 2 1.\nINVCDF 0.75 K1;\nT 1.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        XCTAssertEqual(try XCTUnwrap(cols[2].numbers[1]), 1 / Double.pi, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(cols[3].numbers[1]), phi(-1), accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(cols[3].numbers[2]), reference, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(cols[4].numbers[0]), 1 - reference, accuracy: 1e-12)
        XCTAssertNil(cols[5].numbers[0])
        XCTAssertEqual(try XCTUnwrap(cols[5].numbers[1]), 1, accuracy: 1e-11)
        XCTAssertNil(cols[5].numbers[2])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 1, accuracy: 1e-13)
        for command in ["CDF 1;\nT.", "PDF 1;\nT 2 1.", "CDF 1;\nT -2."] {
            XCTAssertNotNil(try execute(command, workbook: book).issue)
        }
    }

    func testFisherProbabilityCommands() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n0,0\n1,0.18393972058572117\n3,1\n".utf8), name: "Ratios")
        let run = try execute("PDF C1 C3;\nF 2 2.\nCDF C1 C4;\nF 2 2 4.\nINVCDF C2 C5;\nF 2 2 4.\nCDF 1 K1;\nF 3 3.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        XCTAssertEqual(try XCTUnwrap(cols[2].numbers[0]), 1)
        XCTAssertEqual(try XCTUnwrap(cols[2].numbers[1]), 0.25, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(cols[3].numbers[1]), exp(-1.0) / 2, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(cols[3].numbers[2]), 0.75 * exp(-0.5), accuracy: 1e-14)
        XCTAssertEqual(cols[4].numbers[0], 0)
        XCTAssertEqual(try XCTUnwrap(cols[4].numbers[1]), 1, accuracy: 1e-13)
        XCTAssertNil(cols[4].numbers[2])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 0.5, accuracy: 1e-14)
        for command in ["CDF 1;\nF 2.", "PDF 1;\nF 2 2 4.", "CDF 1;\nF 2 0.", "CDF 1;\nF 2 2 -1."] {
            XCTAssertNotNil(try execute(command, workbook: book).issue)
        }
    }

    func testChiSquareProbabilityCommands() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n0,0\n2,0.4999683287581669\n4,1\n".utf8), name: "Chi-square")
        let run = try execute("PDF C1 C3;\nCHIS 4.\nCDF C1 C4;\nCHISQUARE 1 4.\nINVCDF C2 C5;\nCHIS 1 4.\nCDF 1600 K1;\nCHIS 1 1600.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        XCTAssertEqual(try XCTUnwrap(cols[2].numbers[1]), exp(-1.0) / 2, accuracy: 1e-14)
        let reference = 0.5 * erf(4 / sqrt(2.0))
        XCTAssertEqual(try XCTUnwrap(cols[3].numbers[2]), reference, accuracy: 1e-14)
        XCTAssertEqual(cols[4].numbers[0], 0)
        XCTAssertEqual(try XCTUnwrap(cols[4].numbers[1]), 4, accuracy: 1e-12)
        XCTAssertNil(cols[4].numbers[2])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 0.5, accuracy: 1e-12)
        for command in ["CDF 2;\nCHIS.", "PDF 2;\nCHIS 1 4.", "CDF 2;\nCHIS 0.", "CDF 2;\nCHIS 1 -1."] {
            XCTAssertNotNil(try execute(command, workbook: book).issue)
        }
    }

    func testDiscreteProbabilityColumnsAndGappedQuantiles() throws {
        let book = try DelimitedWorkbook.read(Data("X,Mass,P\n8,0.2,0\n-2,0.3,0.3\n8,0.1,0.5\n1.5,0.4,1\n12,0,0.9\n".utf8), name: "Weights")
        let run = try execute("PDF C1 C4;\nDISCRETE C1 C2.\nCDF 2 K1;\nDISC C1 C2.\nINVC C3 C5;\nDISC C1 C2.\nINVCDF 0.5;\nDISC 'X' 'Mass'.", workbook: book)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns[4].numbers, [-2, -2, 1.5, 8, 8])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.columns[3].numbers[0]), 0.3, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 0.7, accuracy: 1e-14)
        XCTAssertEqual(run.reports.last?.minitabTables?.first?.rows.map { $0[1].number }, [-2, 1.5])
        XCTAssertEqual(run.reports.last?.minitabSourceColumns, ["C1", "C2"])
        XCTAssertNotNil(try execute("CDF 2;\nDISC C1 C3.", workbook: book).issue)
    }

    func testWaitingTrialDistributionsCountModes() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n1,0.5\n2,0.6\n3,0.875\n".utf8), name: "Trials")
        for (name, events) in [("GEOMETRIC 0.5", 1), ("NEGBINOMIAL 0.5 2", 2)] {
            let run = try execute("INVCDF C2 C3;\n" + name + ";\nTOTAL.\nINVCDF C2 C4;\n" + name + ";\nNONEVENT.\nPDF C1 C5;\n" + name + ".\nCDF C1 C6;\n" + name + ";\nNONE.\nINVCDF 0.6;\n" + name + ";\nTOTA.", workbook: book)
            XCTAssertNil(run.issue)
            let cols = run.worksheet.columns
            XCTAssertEqual(cols[3].numbers, events == 1 ? [0, 1, 2] : [1, 2, 4])
            XCTAssertEqual(cols[2].numbers, cols[3].numbers.map { $0.map { $0 + Double(events) } })
            XCTAssertEqual(try XCTUnwrap(cols[4].numbers[2]), events == 1 ? 0.125 : 0.25, accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(cols[5].numbers[0]), events == 1 ? 0.75 : 0.5, accuracy: 1e-14)
            XCTAssertEqual(run.reports.last?.minitabTables?.first?.rows.map { $0[1].number }, events == 1 ? [1, 2] : [3, 4])
        }
        for clause in ["GEOM 0", "NEGB 0.4 1.5", "NORMAL;\nNONEVENT", "GEOM 0.5;\nTOTAL;\nNONEVENT"] {
            XCTAssertNotNil(try execute("CDF 1;\n" + clause + ".", workbook: book).issue)
        }
    }

    func testIntegerAndHypergeometricProbabilities() throws {
        let book = try DelimitedWorkbook.read(Data("Count,P\n0,0\n1,0.5\n2,1\n".utf8), name: "Selection")
        let run = try execute("PDF C1 C3;\nHYPE 10 3 2.\nCDF C1 C4;\nHYPERGEOMETRIC 10 3 2.\nINVCDF C2 C5;\nHYPE 10 3 2.\nINVCDF 0.25;\nINTEGER -3 2.\nINVCDF 0.5 K1;\nINTE 1 6.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        let pdf = try XCTUnwrap(cols.first { $0.id == "C3" }).numbers
        XCTAssertEqual(try XCTUnwrap(pdf[0]), 21.0 / 45, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(pdf[1]), 21.0 / 45, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(pdf[2]), 3.0 / 45, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(cols.first { $0.id == "C4" }?.numbers[1]), 42.0 / 45, accuracy: 1e-14)
        XCTAssertEqual(cols.first { $0.id == "C5" }?.numbers, [0, 1, 2])
        XCTAssertEqual(run.worksheet.constants?[1]?.value, 3)
        XCTAssertEqual(run.reports.last?.minitabTables?.first?.rows.map { $0[1].number }, [-3, -2])
        for clause in ["HYPE 10 3 11", "HYPE 10 2.5 1", "INTEGER 1.5 2"] {
            XCTAssertNotNil(try execute("PDF 1;\n" + clause + ".", workbook: book).issue)
        }
    }

    func testPoissonComplaintProbabilitiesAndQuantileReport() throws {
        let book = try DelimitedWorkbook.read(Data("Complaints,P\n5,0\n10,0.5\n15,1\n".utf8), name: "Complaints")
        let run = try execute("PDF C1 C3;\nPOISSON 10.\nCDF C1 C4;\nPOIS 10.\nINVCDF C2 C5;\nPOIS 10.\nINVCDF 0.5;\nPOIS 10.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        let mass = try XCTUnwrap(cols.first { $0.id == "C3" }).numbers
        XCTAssertEqual(mass.count, 3)
        for (value, expected) in zip(mass, [0.037833, 0.125110, 0.034718]) {
            XCTAssertEqual(try XCTUnwrap(value), expected, accuracy: 0.0000005)
        }
        XCTAssertEqual(cols.first { $0.id == "C5" }?.numbers, [0, 10, nil])
        let rows = try XCTUnwrap(run.reports.last?.minitabTables?.first?.rows)
        XCTAssertEqual(rows.map { $0[1].number }, [9, 10])
        XCTAssertEqual(try XCTUnwrap(rows[0][2].number), 0.4579297144718523, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(rows[1][2].number), 0.5830397501929855, accuracy: 1e-13)
        for clause in ["POIS", "POIS -1", "POIS 10 1"] {
            XCTAssertNotNil(try execute("PDF 3;\n" + clause + ".", workbook: book).issue)
        }
    }

    func testBinomialInverseReportsBracketingCountsAndStoresUpperCount() throws {
        let book = try DelimitedWorkbook.read(Data("Events,P\n1,0\n2,0.5\n5,1\n".utf8), name: "Trials")
        let run = try execute("PDF C1 C3;\nBINOMIAL 5 0.4.\nCDF C1 C4;\nBINO 5 0.4.\nINVCDF C2 C5;\nBINO 5 0.4.\nINVCDF 0.5;\nBINO 5 0.4.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        XCTAssertEqual(try XCTUnwrap(cols.first { $0.id == "C3" }?.numbers[1]), 0.3456, accuracy: 1e-14)
        XCTAssertEqual(cols.first { $0.id == "C5" }?.numbers, [0, 2, 5])
        let rows = try XCTUnwrap(run.reports.last?.minitabTables?.first?.rows)
        XCTAssertEqual(rows.map { $0[1].number }, [1, 2])
        XCTAssertEqual(try XCTUnwrap(rows[0][2].number), 0.33696, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(rows[1][2].number), 0.68256, accuracy: 1e-14)
        for clause in ["BINO 5", "BINO 1.5 0.5", "BINO 5 1.1"] {
            XCTAssertNotNil(try execute("CDF 2;\n" + clause + ".", workbook: book).issue)
        }
    }

    func testTriangularProbabilityCommands() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n10,0\n50,0.4444444444444444\n75,0.8611111111111111\n100,1\n".utf8), name: "Duration")
        let run = try execute("CDF C1 C3;\nTRIANGULAR 10 50 100.\nPDF C1 C4;\nTRIA 10 50 100.\nINVCDF C2 C5;\nTRIA 10 50 100.\nPDF 0 K1;\nTRIA 0 0 2.\nCDF 1 K2;\nTRIA 0 2 2.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        let expectedColumns: [(String, [Double])] = [("C3", [0, 4.0/9, 31.0/36, 1]),
                                                    ("C4", [0, 1.0/45, 1.0/90, 0]), ("C5", [10, 50, 75, 100])]
        for (id, expected) in expectedColumns {
            let values = try XCTUnwrap(cols.first { $0.id == id }).numbers
            XCTAssertEqual(values.count, expected.count)
            for (value, target) in zip(values, expected) { XCTAssertEqual(try XCTUnwrap(value), target, accuracy: 1e-13) }
        }
        XCTAssertEqual(run.worksheet.constants?[1]?.value, 1)
        XCTAssertEqual(run.worksheet.constants?[2]?.value, 0.25)
        for clause in ["TRIA 0 1", "TRIA 0 3 2", "TRIA 1 1 1"] {
            XCTAssertNotNil(try execute("CDF 1;\n" + clause + ".", workbook: book).issue)
        }
    }

    func testBetaProbabilityCommands() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n0,0\n0.5,0.3125\n1,1\n".utf8), name: "Fractions")
        let run = try execute("CDF C1 C3;\nBETA 3 2.\nPDF C1 C4;\nBETA 3 2.\nINVCDF C2 C5;\nBETA 3 2.\nINVCDF 1e-40 K1;\nBETA 0.5 0.5.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        let cdf = try XCTUnwrap(cols.first { $0.id == "C3" }).numbers
        XCTAssertEqual(cdf[0], 0)
        XCTAssertEqual(try XCTUnwrap(cdf[1]), 0.3125, accuracy: 1e-14)
        XCTAssertEqual(cdf[2], 1)
        let pdf = try XCTUnwrap(cols.first { $0.id == "C4" }).numbers
        XCTAssertEqual(try XCTUnwrap(pdf[1]), 1.5, accuracy: 1e-14)
        let q = try XCTUnwrap(cols.first { $0.id == "C5" }).numbers
        XCTAssertEqual(q[0], 0)
        XCTAssertEqual(try XCTUnwrap(q[1]), 0.5, accuracy: 1e-14)
        XCTAssertEqual(q[2], 1)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value) / 1e-80, pow(Double.pi / 2, 2), accuracy: 1e-12)
        XCTAssertNotNil(try execute("PDF 0.5;\nBETA 1 0.", workbook: book).issue)
    }

    func testGammaProbabilityCommands() throws {
        let book = try DelimitedWorkbook.read(Data("Time,P\n4,0\n5,0.5\n8,1\n".utf8), name: "Waiting time")
        let run = try execute("CDF C1 C3;\nGAMMA 2 3 5.\nPDF C1 C4;\nGAMM 2 3 5.\nINVCDF C2 C5;\nGAMMA 2 3 5.\nINVCDF 1e-40 K1;\nGAMMA 0.5 1.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        let cdf = try XCTUnwrap(cols.first { $0.id == "C3" }).numbers
        XCTAssertEqual(Array(cdf.prefix(2)), [0, 0])
        XCTAssertEqual(try XCTUnwrap(cdf[2]), 1 - 2 / exp(1.0), accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(cols.first { $0.id == "C4" }?.numbers[2]), 1 / (3 * exp(1.0)), accuracy: 1e-14)
        let q = try XCTUnwrap(cols.first { $0.id == "C5" }).numbers
        XCTAssertEqual(q[0], 5)
        XCTAssertEqual(try XCTUnwrap(q[1]), 10.03504097004998, accuracy: 1e-13)
        XCTAssertNil(q[2])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value) / 1e-80, Double.pi / 4, accuracy: 1e-12)
        XCTAssertNotNil(try execute("PDF 1;\nGAMMA -1 2.", workbook: book).issue)
    }

    func testWeibullDistributionCommands() throws {
        let book = try DelimitedWorkbook.read(Data("Time,P\n4,0\n5,0.5\n8,1\n".utf8), name: "Failure times")
        let run = try execute("CDF C1 C3;\nWEIBULL 2 3 5.\nINVCDF C2 C4;\nWEIB 2 3 5.\nPDF 5 K1;\nWEIBULL 1 3 5.", workbook: book)
        XCTAssertNil(run.issue)
        let cdf = try XCTUnwrap(run.worksheet.columns.first { $0.id == "C3" }).numbers
        XCTAssertEqual(Array(cdf.prefix(2)), [0, 0])
        XCTAssertEqual(try XCTUnwrap(cdf[2]), 1 - exp(-1.0), accuracy: 1e-14)
        let q = try XCTUnwrap(run.worksheet.columns.first { $0.id == "C4" }).numbers
        XCTAssertEqual(q[0], 5)
        XCTAssertEqual(try XCTUnwrap(q[1]), 5 + 3 * sqrt(log(2.0)), accuracy: 1e-14)
        XCTAssertNil(q[2])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 1.0 / 3)
        XCTAssertNotNil(try execute("CDF 1;\nWEIBULL 0 3.", workbook: book).issue)
    }

    func testLogDistributionsUseThresholdAfterLocationAndScale() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n4,0\n5,0.5\n6,0.75\n8,1\n".utf8), name: "Shifted")
        for (command, density, quartile) in [("LNORMAL", 1 / sqrt(2 * Double.pi), 6.96303108415826),
                                             ("LLOGISTIC", 0.25, 8.0)] {
            let parameters = ";\n" + command + " 0 1 5."
            let run = try execute(["PDF C1 C3", "CDF C1 C4", "INVCDF C2 C5"].map { $0 + parameters }.joined(separator: "\n")
                + "\nINVCDF 0.5 K1;\n" + command + ".", workbook: book)
            XCTAssertNil(run.issue)
            let cols = run.worksheet.columns
            XCTAssertEqual(try XCTUnwrap(cols.first { $0.id == "C3" }?.numbers[2]), density, accuracy: 1e-14)
            let probabilities = try XCTUnwrap(cols.first { $0.id == "C4" }).numbers
            XCTAssertEqual(Array(probabilities.prefix(3)), [0,0,0.5])
            let quantiles = try XCTUnwrap(cols.first { $0.id == "C5" }).numbers
            XCTAssertEqual(quantiles[0], 5)
            XCTAssertEqual(quantiles[1], 6)
            XCTAssertEqual(try XCTUnwrap(quantiles[2]), quartile, accuracy: 1e-12)
            XCTAssertNil(quantiles[3])
            XCTAssertEqual(run.worksheet.constants?[1]?.value, 1)
        }
        XCTAssertNotNil(try execute("CDF C1;\nNORMAL 0 1 5.", workbook: book).issue)
    }

    func testCauchyDistributionQuantilesDensityAndExtremeTail() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n8,0.25\n10,0.5\n12,0.75\n,1\n".utf8), name: "Cauchy")
        let clause = ";\nCAUCHY 10 2."
        let run = try execute(["PDF C1 C3", "CDF C1 C4", "INVCDF C2 C5"].map { $0 + clause }.joined(separator: "\n")
            + "\nCDF -1e20 K1;\nCAUC.\nINVCDF K1 K2;\nCAUC.", workbook: book)
        XCTAssertNil(run.issue)
        let cols = run.worksheet.columns
        XCTAssertEqual(try XCTUnwrap(cols.first { $0.id == "C3" }?.numbers[0]), 1 / (4 * Double.pi), accuracy: 1e-14)
        XCTAssertEqual(cols.first { $0.id == "C4" }?.numbers, [0.25,0.5,0.75,nil])
        XCTAssertEqual(cols.first { $0.id == "C5" }?.numbers, [8,10,12,nil])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 1e-20 / Double.pi, accuracy: 1e-35)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[2]?.value) / 1e20, -1, accuracy: 1e-14)
        XCTAssertNotNil(try execute("CDF 0;\nCAUCHY 0 0.", workbook: book).issue)
    }

    func testExtremeValueDistributionCommands() throws {
        let book = try DelimitedWorkbook.read(Data("Level,P\n10,0.5\n12,0\n8,1\n".utf8), name: "Extremes")
        for (clause, expectedCDF, median) in [("LEXTREME", 0.3678794411714423, 10.73302584116333),
                                               ("SEXTREME", 0.6321205588285577, 9.266974158836672)] {
            let parameters = ";\n" + clause + " 10 2."
            let run = try execute(["PDF C1 C3", "CDF C1 C4", "INVCDF C2 C5"].map { $0 + parameters }.joined(separator: "\n"), workbook: book)
            XCTAssertNil(run.issue)
            let columns = run.worksheet.columns
            XCTAssertEqual(try XCTUnwrap(columns.first { $0.id == "C3" }?.numbers[0]), 0.1839397205857212, accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(columns.first { $0.id == "C4" }?.numbers[0]), expectedCDF, accuracy: 1e-14)
            let quantiles = try XCTUnwrap(columns.first { $0.id == "C5" }).numbers
            XCTAssertEqual(try XCTUnwrap(quantiles[0]), median, accuracy: 1e-13)
            XCTAssertNil(quantiles[1])
            XCTAssertNil(quantiles[2])
            XCTAssertNotNil(try execute("PDF 0;\n" + clause + " 0 0.", workbook: book).issue)
        }
    }

    func testLogisticAndLaplaceLocationScale() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n8,0.25\n10,0.5\n12,0.75\n,1\n".utf8), name: "Location")
        for (name, density, leftCDF, lowerQuartile) in [
            ("LOGISTIC", 0.125, 0.2689414213699951, 10 - 2 * log(3.0)),
            ("LAPLACE", 0.25, 0.1839397205857212, 10 - 2 * log(2.0))
        ] {
            let clause = ";\n" + name + " 10 2."
            let run = try execute(["PDF C1 C3", "CDF C1 C4", "INVCDF C2 C5"].map { $0 + clause }.joined(separator: "\n"), workbook: book)
            XCTAssertNil(run.issue)
            let columns = run.worksheet.columns
            XCTAssertEqual(try XCTUnwrap(columns.first { $0.id == "C3" }?.numbers[1]), density, accuracy: 1e-14)
            let probabilities = try XCTUnwrap(columns.first { $0.id == "C4" }).numbers
            XCTAssertEqual(try XCTUnwrap(probabilities[0]), leftCDF, accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(probabilities[2]), 1 - leftCDF, accuracy: 1e-14)
            let quantiles = try XCTUnwrap(columns.first { $0.id == "C5" }).numbers
            XCTAssertEqual(try XCTUnwrap(quantiles[0]), lowerQuartile, accuracy: 1e-14)
            XCTAssertEqual(quantiles[1], 10)
            XCTAssertNil(quantiles[3])
            XCTAssertNotNil(try execute("CDF 0;\n" + name + " 0 -1.", workbook: book).issue)
        }
    }

    func testExponentialDistributionParameterOrderAndEndpoints() throws {
        let book = try DelimitedWorkbook.read(Data("Hours,P\n4,0\n5,0.5\n7,1\n,0.95\n".utf8), name: "Lifetimes")
        let run = try execute("PDF C1 C3;\nEXPONENTIAL 2 5.\nCDF C1 C4;\nEXPO 2 5.\nINVCDF C2 C5;\nEXPO 2 5.\nCDF 1e-20 K1;\nEXPO.\nINVCDF 0.5;\nEXPO 2.", workbook: book)
        XCTAssertNil(run.issue)
        let pdf = try XCTUnwrap(run.worksheet.columns.first { $0.id == "C3" }).numbers
        let cdf = try XCTUnwrap(run.worksheet.columns.first { $0.id == "C4" }).numbers
        let inverse = try XCTUnwrap(run.worksheet.columns.first { $0.id == "C5" }).numbers
        XCTAssertEqual(pdf[0], 0)
        XCTAssertEqual(pdf[1], 0.5)
        XCTAssertEqual(try XCTUnwrap(pdf[2]), 0.183939720585721, accuracy: 1e-14)
        XCTAssertEqual(cdf[1], 0)
        XCTAssertEqual(try XCTUnwrap(cdf[2]), 0.632120558828558, accuracy: 1e-14)
        XCTAssertNil(cdf[3])
        XCTAssertEqual(inverse[0], 5)
        XCTAssertEqual(try XCTUnwrap(inverse[1]), 6.38629436111989, accuracy: 1e-14)
        XCTAssertNil(inverse[2])
        XCTAssertEqual(run.worksheet.constants?[1]?.value, 1e-20)
        XCTAssertEqual(try XCTUnwrap(run.reports.first?.minitabTables?.first?.rows.first?.last?.number), 2 * log(2.0), accuracy: 1e-14)
        let invalid = try execute("PDF C1 C3;\nEXPO 0.", workbook: book)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.worksheet.columns.count, 2)
    }

    func testUniformDistributionBoundariesStorageAndReport() throws {
        let book = try DelimitedWorkbook.read(Data("X,P\n-1,0\n2,0.25\n3,0.5\n4,1\n6,1.1\n".utf8), name: "Uniform")
        let run = try execute("PDF C1 C3;\nUNIFORM 2 4.\nCDF C1 C4;\nUNIFORM 2 4.\nINVCDF C2 C5;\nUNIFORM 2 4.\nCDF 0.75;\nUNIFORM.\nPDF 0 K1;\nUNIFORM -1e308 1e308.", workbook: book)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.last(where: { $0.id == "C3" })?.numbers, [0,0.5,0.5,0.5,0])
        XCTAssertEqual(run.worksheet.columns.last(where: { $0.id == "C4" })?.numbers, [0,0,0.5,1,1])
        XCTAssertEqual(run.worksheet.columns.last(where: { $0.id == "C5" })?.numbers, [2,2.5,3,4,nil])
        XCTAssertEqual(run.reports.first?.minitabTables?.first?.rows.first?.last, .number(0.75))
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 5e-309, accuracy: 1e-322)
        for clause in ["UNIFORM 3", "UNIFORM 4 2", "UNIFORM 3 3"] {
            let bad = try execute("PDF C1 C3;\n" + clause + ".", workbook: book)
            XCTAssertNotNil(bad.issue)
            XCTAssertEqual(bad.worksheet.columns.count, 2)
        }
    }

    func testNormalDistributionCommandsReportStoreAndInvert() throws {
        let book = try DelimitedWorkbook.read(Data("Weight,P\n11.5,0.05\n12.5,0.95\n,0\n12,0.5\n".utf8), name: "Fill weights")
        let run = try execute("CDF C1;\nNORMAL 12 0.25.\nINVCDF C2 C3;\nNORMAL 1000 300.\nPDF 0 K1\nINVCDF 1e-100 K2", workbook: book)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.reports.count, 1)
        let rows = try XCTUnwrap(run.reports.first?.minitabTables?.first?.rows)
        XCTAssertEqual(try XCTUnwrap(rows[0][1].number), 0.02275013, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(rows[1][1].number), 0.97724987, accuracy: 1e-8)
        XCTAssertEqual(rows[2][1], .missing)
        let times = try XCTUnwrap(run.worksheet.columns.last(where: { $0.id == "C3" })).numbers
        XCTAssertEqual(try XCTUnwrap(times[0]), 506.54391, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(times[1]), 1493.45609, accuracy: 1e-5)
        XCTAssertNil(times[2])
        XCTAssertEqual(times[3], 1000)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 1 / sqrt(2 * .pi), accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[2]?.value), -21.2734535609653, accuracy: 1e-12)
        let bad = try execute("PDF C1 C3;\nNORMAL 0 0.", workbook: book)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.worksheet.columns.count, 2)
    }

    func testGammaFunctionsUseUnnormalizedIntegralAndPreserveDomain() throws {
        let book = try DelimitedWorkbook.read(Data("Shape,Limit\n0.5,1\n2,1\n3.5,0\n3,2\n-0.5,1\n0,1\n200,1\n".utf8), name: "Gamma")
        let run = try execute("FORMULA C3=GAMMA(C1)\nFORMULA C4=IGAMMA(C2,C1)\nFORMULA C5=LNGAMMA(C1)", workbook: book)
        XCTAssertNil(run.issue)
        let gamma = run.worksheet.columns[2].numbers
        let integral = run.worksheet.columns[3].numbers
        let logGamma = run.worksheet.columns[4].numbers
        XCTAssertEqual(try XCTUnwrap(gamma[0]), sqrt(.pi), accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(gamma[4]), -2 * sqrt(.pi), accuracy: 1e-14)
        XCTAssertNil(gamma[5])
        XCTAssertNil(gamma[6])
        XCTAssertEqual(try XCTUnwrap(integral[1]), 1 - 2 / exp(1.0), accuracy: 1e-14)
        XCTAssertEqual(integral[2], 0)
        XCTAssertEqual(try XCTUnwrap(integral[3]), 2 - 10 / exp(2.0), accuracy: 1e-14)
        XCTAssertNil(integral[4])
        XCTAssertEqual(try XCTUnwrap(integral[6]), 0.001848593963122709, accuracy: 1e-15)
        XCTAssertEqual(try XCTUnwrap(logGamma[2]), 1.20097360234707, accuracy: 1e-14)
        XCTAssertNil(logGamma[4])
        let upper = try execute("LET K1=IGAMMA(10,3)", workbook: book)
        XCTAssertEqual(try XCTUnwrap(upper.worksheet.constants?[1]?.value), 2 - 122 / exp(10.0), accuracy: 1e-14)
    }

    func testFreemanTukeyWorksheetExamples() throws {
        let data = "Count,Trials,Events\n0,260,78\n1,160,24\n2,335,67\n3,100,22\n4,75,69\n,525,273\n-1,0,0\n0.5,10,11\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Counts")
        let run = try execute("FORMULA C4=FTC(C1)\nFORMULA C5=FTP(C2,C3)\nLET K1=FTP(1,0)\nLET K2=FTP(1,1)", workbook: book)
        XCTAssertNil(run.issue)
        for (index, reference) in [0.5,1.20711,1.57313,1.86603,2.11803].enumerated() {
            XCTAssertEqual(try XCTUnwrap(run.worksheet.columns[3].numbers[index]), reference, accuracy: 0.000005)
        }
        for (index, reference) in [0.58047,0.40072,0.46476,0.49152,1.27422,0.80537].enumerated() {
            XCTAssertEqual(try XCTUnwrap(run.worksheet.columns[4].numbers[index]), reference, accuracy: 0.000005)
        }
        XCTAssertEqual(Array(run.worksheet.columns[3].numbers.suffix(3)), [nil,nil,nil])
        XCTAssertEqual(Array(run.worksheet.columns[4].numbers.suffix(2)), [nil,nil])
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), Double.pi / 8, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[2]?.value), 3 * Double.pi / 8, accuracy: 1e-14)
    }

    func testTrigonometryFunctionsAndAssignedAngles() throws {
        let book = try DelimitedWorkbook.read(Data("Angle,Cosine\n45,0.5\n90,2\n,0\n".utf8), name: "Angles")
        let commands = """
            FORMULA C3=RADIANS(C1)
            FORMULA C4=DEGREES(ACOS(C2))
            LET K1=ATAN(25)
            LET K2=ASIN(0.5)
            LET K3=ACSH(COSH(2))
            LET K4=ASNH(SINH(-2))
            LET K5=ATNH(TANH(0.5))
            """
        let result = try execute(commands, workbook: book)
        XCTAssertNil(result.issue)
        let angle = result.worksheet.columns[2].numbers
        XCTAssertEqual(angle.count, 3)
        XCTAssertEqual(try XCTUnwrap(angle[0]), 0.785398163397, accuracy: 1e-12)
        XCTAssertNil(angle[2])
        let inverse = result.worksheet.columns[3].sampleNumbers
        XCTAssertEqual(try XCTUnwrap(inverse[0]), 60, accuracy: 1e-12)
        XCTAssertNil(inverse[1])
        XCTAssertEqual(inverse[2], 90)
        let expected = [1.530817639672, Double.pi / 6, 2, -2, 0.5]
        for (offset, value) in expected.enumerated() {
            XCTAssertEqual(try XCTUnwrap(result.worksheet.constants?[offset + 1]?.value), value, accuracy: 1e-12)
        }
        let updated = try execute("LET C1[1]=180", workbook: result.workbook)
        XCTAssertNil(updated.issue)
        XCTAssertEqual(updated.worksheet.columns[2].sampleNumbers[0], .pi)
    }

    func testCenterKeepsRepresentableResultsAcrossExtremeUnits() throws {
        let huge = 0x1p1023, tiny = Double.leastNonzeroMagnitude
        func check(_ data: [Double], _ options: String, _ expected: [Double]) throws {
            let column = Column(id: "C1", name: "X", kind: .numeric,
                                values: [.missing] + data.map(Cell.number) + [.missing], storedRowCount: data.count + 2)
            let sheet = Worksheet(id: 0, name: "Study", rowCount: data.count + 2, columns: [column])
            let result = try execute("CENTER C1 C2\(options).", workbook: Workbook(name: "Study", sheets: [sheet]))
            XCTAssertNil(result.issue, options)
            guard result.issue == nil else { return }
            XCTAssertEqual(result.worksheet.columns.first, column)
            let output = try XCTUnwrap(result.worksheet.columns.last).sampleNumbers
            XCTAssertEqual(output.count, data.count + 2)
            XCTAssertNil(output.first ?? nil)
            XCTAssertNil(output.last ?? nil)
            for (actual, wanted) in zip(output.dropFirst(), expected) {
                if abs(wanted) < Double.leastNormalMagnitude || options.contains("MINMAX") {
                    XCTAssertEqual(actual, wanted, options)
                } else {
                    XCTAssertEqual(try XCTUnwrap(actual), wanted, accuracy: wanted.ulp * 4, options)
                }
            }
        }
        let z = 1 / sqrt(2.0)
        try check([0, tiny], "", [-z, z])
        try check([-2, 2, tiny] + Array(repeating: 0, count: 197), "",
                  [-sqrt(199.0 / 2), sqrt(199.0 / 2), 5 * tiny] + Array(repeating: 0, count: 197))
        try check([tiny, 2 * tiny, 2], ";\nMINMAX 0 1", [0, tiny, 1])
        try check([-2, -2 * tiny, -tiny], ";\nMINMAX -1 0", [-1, -tiny, 0])
        try check([-1, 0x1p53 - 1, 0x1p53], ";\nMINMAX 0 1", [0, 1.0.nextDown, 1])
        try check([0, tiny], ";\nSCALE", [0, sqrt(2.0)])
        try check([0, tiny], ";\nLOCATION \(tiny);\nSCALE", [-sqrt(2.0), 0])
        try check([0, tiny], ";\nLOCATION;\nSCALE \(tiny)", [-0.5, 0.5])
        try check([-huge, 0, tiny, huge], ";\nLOCATION;\nSCALE 0.75",
                  [-huge / 0.75, 0, tiny, huge / 0.75])
        try check([-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude], ";\nSCALE", [-z, z])
        try check([-huge, huge], ";\nLOCATION \(-huge);\nSCALE", [0, sqrt(2.0)])
        try check([-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude], "", [-z, z])
        try check([-huge, 0, huge], ";\nLOCATION \(-huge);\nSCALE \(huge)", [0, 1, 2])
        try check([-huge, 0, huge], ";\nMINMAX 0 10", [0, 5, 10])
        try check([-0x1p60, -1, 0, 1, 0x1p60], ";\nMINMAX", [-1, -0x1p-60, 0, 0x1p-60, 1])
        try check([-0x1p60, -1, 0, 1, 0x1p61], ";\nMINMAX -2 4", [-2, -0x1p-59, 0, 0x1p-59, 4])
        try check([-huge, -tiny, 0, tiny, huge], ";\nMINMAX \(-huge) \(huge)", [-huge, -tiny, 0, tiny, huge])
    }

    func testCenterPreservesSmallDifferencesAndExplicitLocations() throws {
        let column = Column(id: "C1", name: "X", kind: .numeric,
                            values: [.number(1e16), .missing, .number(1e16 + 2), .number(1e16 + 2)])
        let sheet = Worksheet(id: 0, name: "Study", rowCount: 4, columns: [column])
        let result = try execute("""
            CENTER C1 C2.
            CENT C1 C3;
              LOCATION.
            CENTER C1 C4;
              LOCATION 10000000000000000;
              SCALE.
            """, workbook: Workbook(name: "Study", sheets: [sheet]))
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.first, column)
        let expected = [[-2 / sqrt(3.0), 1 / sqrt(3.0)], [-4.0 / 3, 2.0 / 3], [0, sqrt(3.0)]]
        XCTAssertEqual(result.worksheet.columns.count, 4)
        for (output, pair) in zip(result.worksheet.columns.dropFirst(), expected) {
            let values = output.sampleNumbers
            XCTAssertEqual(try XCTUnwrap(values[0]), pair[0], accuracy: 1e-12)
            XCTAssertNil(values[1])
            XCTAssertEqual(try XCTUnwrap(values[2]), pair[1], accuracy: 1e-12)
            XCTAssertEqual(values[2], values[3])
        }
    }

    func testCenterColumnModesOverlapAndRollback() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,10\n2,20\n,30\n3,40\n".utf8), name: "Center")
        let result = try execute("CENTER C1, C3\nCENTER C1 C4;\nMINMAX 0 10.\nCENTER C1-C2, C2 C1;\nLOCATION 1 10;\nSCALE 2.", workbook: book)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns[0].sampleNumbers, [0,5,10,15])
        XCTAssertEqual(result.worksheet.columns[1].sampleNumbers, [0,0.5,nil,1])
        let z = result.worksheet.columns[2].sampleNumbers
        XCTAssertEqual(try XCTUnwrap(z[0]), -1, accuracy: 1e-12)
        XCTAssertEqual(z[1], 0)
        XCTAssertNil(z[2])
        XCTAssertEqual(try XCTUnwrap(z[3]), 1, accuracy: 1e-12)
        XCTAssertEqual(result.worksheet.columns[3].sampleNumbers, [0,5,nil,10])
        let bad = try execute("CENTER C1-C2 C3-C4;\nSCALE 1 0.", workbook: book)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.worksheet.columns.count, 2)
    }

    func testCombinatorialFunctionsUseColumnsAndConstants() throws {
        let book = try DelimitedWorkbook.read(Data("Items,Choose\n10,3\n6,0\n1,1\n".utf8), name: "Choices")
        let result = try execute("FORMULA C3=COMBINATIONS(C1,C2)\nFORMULA C4=PERMUTATIONS(C1,C2)\nLET K1=FACTORIAL(6)\nLET K2=FACTORIAL(0)\nLET K3=COMBINATIONS(1000,999)\nLET K4=COMBINATIONS(56,24)", workbook: book)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last(where: { $0.id == "C3" })?.sampleNumbers, [120, 1, 1])
        XCTAssertEqual(result.worksheet.columns.last(where: { $0.id == "C4" })?.sampleNumbers, [720, 1, 1])
        XCTAssertEqual(result.worksheet.constants?[1]?.value, 720)
        XCTAssertEqual(result.worksheet.constants?[2]?.value, 1)
        XCTAssertEqual(result.worksheet.constants?[3]?.value, 1000)
        XCTAssertEqual(result.worksheet.constants?[4]?.value, 4_355_031_703_297_275)
        for expression in ["FACTORIAL(2.5)", "COMBINATIONS(2,3)", "PERMUTATIONS(0,0)"] {
            XCTAssertNotNil(try execute("LET K1=" + expression, workbook: book).issue)
        }
        let changed = try execute("LET C2[1]=11", workbook: result.workbook)
        XCTAssertNil(changed.issue)
        XCTAssertEqual(changed.worksheet.columns.last?.values.first, .missing)
    }

    func testRunningTotalsAndProductsRecalculateAfterProjectReopen() throws {
        let data = Data("Values,Labels\n2,A\n5,B\n3,C\n,D\n-1,E\n0,F\n".utf8)
        let book = try DelimitedWorkbook.read(data, name: "Running totals")
        let result = try execute("FORMULA C3=PARS(C1)\nFORMULA C4=PARP(C1)", workbook: book)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last(where: { $0.id == "C3" })?.sampleNumbers, [2, 7, 10, nil, 9, 9])
        XCTAssertEqual(result.worksheet.columns.last(where: { $0.id == "C4" })?.sampleNumbers, [2, 10, 30, nil, -30, 0])
        let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook).encode()).workbook
        let updated = try execute("LET C1[2]=4", workbook: reopened)
        XCTAssertNil(updated.issue)
        XCTAssertEqual(updated.worksheet.columns.last(where: { $0.id == "C3" })?.sampleNumbers, [2, 6, 9, nil, 8, 8])
        XCTAssertEqual(updated.worksheet.columns.last(where: { $0.id == "C4" })?.sampleNumbers, [2, 8, 24, nil, -24, 0])
        XCTAssertNotNil(try execute("LET C5=PARS(C2)", workbook: book).issue)
    }

    func testPredefinedConstantsAndOverridesSurviveFormulaExport() throws {
        let book = try DelimitedWorkbook.read(Data("Diameter\n15\n2\n".utf8), name: "Circles")
        let run = try execute("LET K1=15*K999\nFORMULA C2=C1*K1000\nFORMULA C3=IF(C1<3,K998,C1)", workbook: book)
        XCTAssertNil(run.issue)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.constants?[1]?.value), 40.77422742688567, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(run.worksheet.columns[1].numbers[0]), 47.12388980384689, accuracy: 1e-14)
        XCTAssertNil(run.worksheet.constants?[1000])
        let native = try SigmaProject.decode(SigmaProject(workbook: run.workbook).encode())
        for isProject in [false, true] {
            let data = try isProject ? MinitabProjectWriting.encode(native) : MinitabWorksheetWriting.encode(run.worksheet)
            let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
            let edited = try execute("LET K1000=3\nLET K999=MISS()\nLET K1=K999", workbook: reopened)
            XCTAssertNil(edited.issue)
            XCTAssertEqual(edited.worksheet.columns[1].numbers, [45, 6])
            XCTAssertEqual(edited.worksheet.columns[2].numbers, [15, nil])
            XCTAssertEqual(edited.worksheet.constants?[1]?.cell, .missing)
        }
        XCTAssertNotNil(try execute("LET K1=K997", workbook: book).issue)
    }

    func testWorksheetAndPlotSpreadAfterChangesOfUnits() throws {
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let x = (0...4).map { Cell.number(Double($0) * unit) } + [.missing]
            let columns = [Column(id: "C1", name: "X", kind: .numeric, values: x)]
                + (0...4).map { Column(id: "C\($0 + 2)", name: "Y\($0)", kind: .numeric, values: Array(repeating: x[$0], count: x.count)) }
            let book = Workbook(name: "Control", sheets: [Worksheet(id: 1, name: "Study", rowCount: x.count, columns: columns)])
            let run = try execute("""
                LET K1=STDEV(C1)
                LET K2=VARIANCE(C1)
                RSTDEV C2-C6 C7
                FORMULA C8=C1/STDEV(C1)
                STATS C1;
                STDEV C9;
                SEMEAN C10;
                KURTOSIS C11.
                GSUMMARY C1.
                """, workbook: book)
            XCTAssertNil(run.issue)
            let project = try SigmaProject.decode(SigmaProject(workbook: run.workbook, runs: run.reports).encode())
            let sheet = project.workbook.sheets[0]
            func first(_ id: String) throws -> Double {
                try XCTUnwrap(sheet.columns.first { $0.id == id }?.values.first?.number)
            }
            let rows = try XCTUnwrap(project.runs.last?.minitabTables?.first { $0.title == "Описательная статистика" }?.rows)
            let sd = sqrt(2.5)
            let measures = try [XCTUnwrap(sheet.constants?[1]?.value), first("C7"), first("C9"),
                                XCTUnwrap(rows[2][1].number), XCTUnwrap(HeatmapAnalysis.summarize(x, by: .deviation)),
                                XCTUnwrap(LinePlot.Summary.statistic(.deviation).calculate(x))]
            for value in measures { XCTAssertEqual(value / unit, sd, accuracy: 1e-14) }
            XCTAssertEqual(try first("C10") / unit, sqrt(0.5), accuracy: 1e-14)
            XCTAssertEqual(try first("C11"), -1.2, accuracy: 1e-13)
            let relative = try XCTUnwrap(sheet.columns.first { $0.id == "C8" })
            XCTAssertEqual(try XCTUnwrap(relative.values[4].number), 4 / sd, accuracy: 1e-14)
            XCTAssertEqual(relative.values[5], .missing)

            let variance: Cell = unit == 1 ? .number(2.5) : unit == 0x1p-537 ? .number(2 * Double.leastNonzeroMagnitude) : .missing
            XCTAssertEqual(sheet.constants?[2]?.cell, variance)
            XCTAssertEqual(rows[3][1], variance)
            let stored = try execute("STATS C1;\nVARIANCE C7.", workbook: book)
            if variance == .missing {
                XCTAssertNotNil(stored.issue)
                XCTAssertTrue(project.runs.last?.parameters.contains { $0.contains("Дисперсия") } == true)
            } else {
                XCTAssertNil(stored.issue)
                XCTAssertEqual(stored.worksheet.columns.last?.values.first, variance)
            }
        }
    }

    func testWorksheetVarianceDistinguishesZeroFromRounding() throws {
        let u = 0x1p-537
        for (x, expected) in [([0.0, u, 2 * u, 3 * u], Cell.number(2 * Double.leastNonzeroMagnitude)),
                              ([u, u, u, u], Cell.number(0))] {
            let column = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Study", rowCount: x.count, columns: [column])
            let result = try execute("LET K1=VARIANCE(C1)", workbook: Workbook(name: "Study", sheets: [sheet]))
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.worksheet.constants?[1]?.cell, expected)
        }
    }

    func testCalculatorAndStoredStatisticsAgreeForMixedScales() throws {
        let csv = "X,Y\n1,10000000000000000\n10000000000000000,10000000000000000\n-10000000000000000,10000000000000002"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Readings")
        let result = try execute("""
            LET K1=MEAN(C1)
            LET K2=SUM(C1)
            LET K3=STDEV(C2)
            LET K4=VARIANCE(C2)
            STATS C1;
            SUMS C3;
            TRMEAN C4.
            """, workbook: workbook)
        XCTAssertNil(result.issue)
        let constants = try XCTUnwrap(result.worksheet.constants)
        XCTAssertEqual(try XCTUnwrap(constants[1]?.value), 1.0 / 3, accuracy: 1e-16)
        XCTAssertEqual(constants[2]?.value, 1)
        XCTAssertEqual(try XCTUnwrap(constants[3]?.value), 2 / sqrt(3.0), accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(constants[4]?.value), 4.0 / 3, accuracy: 1e-14)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C3" }?.values.first, .number(1))
        let trimmed = result.worksheet.columns.first { $0.id == "C4" }?.values.first?.number
        XCTAssertEqual(try XCTUnwrap(trimmed), 1.0 / 3, accuracy: 1e-16)
    }

    func testCalculatorMissingAndEulerConstantsInWorksheetFormula() throws {
        let workbook = try DelimitedWorkbook.read(Data("Value\n-2\n3\n9\n".utf8), name: "Values")
        let result = try execute("""
            LET K1=15*E()
            LET C1[2]=MISS()
            FORMULA C2=IF(C1=MISS(),0,C1)
            LET K2=MEAN(C1)
            """, workbook: workbook)
        XCTAssertNil(result.issue)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.constants?[1]?.value), 40.77422742688567, accuracy: 1e-14)
        XCTAssertEqual(result.worksheet.constants?[2]?.value, 3.5)
        XCTAssertEqual(result.worksheet.columns[0].numbers, [-2, nil, 9])
        XCTAssertEqual(result.worksheet.columns[1].numbers, [-2, 0, 9])
        let bytes = try MinitabWorksheetWriting.encode(result.worksheet)
        let reopened = try WorkbookReading.readMinitab(bytes, isProject: false)
        let edited = try execute("LET C1[2]=4", workbook: reopened)
        XCTAssertNil(edited.issue)
        XCTAssertEqual(edited.worksheet.columns[1].numbers, [-2, 4, 9])
        for expression in ["E(1)", "MISS(1)"] {
            XCTAssertNotNil(try execute("LET K1=" + expression, workbook: workbook).issue)
        }
    }

    func testPercentilesGeometricMeanAndNormalScores() throws {
        let csv = "Sample,Probability,Positive,Ranked\n2,0,6,1.1\n3,0.25,3,0.1\n,0.5,,2.3\n5,0.75,15,1.8\n7,1,,0.9\n"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Statistics")
        let result = try execute("FORMULA C5=PERC(C1,C2)\nLET K1=GMEAN(C3)\nLET C6=NSCORES(C4)\nLET K2=PERCENTILE(C1,0.25)", workbook: book)
        XCTAssertNil(result.issue)
        let sheet = result.worksheet
        XCTAssertEqual(sheet.columns.last(where: { $0.id == "C5" })?.sampleNumbers, [2, 2.25, 4, 6.5, 7])
        XCTAssertEqual(try XCTUnwrap(sheet.constants?[1]?.value), 6.4633040701, accuracy: 1e-10)
        XCTAssertEqual(sheet.constants?[2]?.value, 2.25)
        let scores = try XCTUnwrap(sheet.columns.last(where: { $0.id == "C6" })).sampleNumbers
        XCTAssertEqual(scores.count, 5)
        for (score, expected) in zip(scores, [0.0, -1.18, 1.18, 0.50, -0.50]) {
            XCTAssertEqual(try XCTUnwrap(score), expected, accuracy: 0.005)
        }
        let project = SigmaProject(workbook: result.workbook)
        let updated = try execute("LET C1[1]=1", workbook: SigmaProject.decode(project.encode()).workbook)
        XCTAssertNil(updated.issue)
        XCTAssertEqual(updated.worksheet.columns.first(where: { $0.id == "C5" })?.sampleNumbers[1], 1.5)
    }

    func testRowStatisticsCommandsAndAssignedFormula() throws {
        let data = Data("Machine,Shift1,Shift2,Shift3\n1,48,47,48\n2,76,47,32\n3,36,40,34\n4,6,,3\n".utf8)
        let book = try DelimitedWorkbook.read(data, name: "Machines")
        let result = try execute("""
            RSUM C2-C4 'Total'
            RNMISS C2-C4 C6
            FORMULA C7=RMEAN(C2,C3,C4)
            LET K1=RMAX(3,6,15)
            RSTDEV C2-C4 C8
            """, workbook: book)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns[4].sampleNumbers, [143,155,110,9])
        XCTAssertEqual(result.worksheet.columns[5].sampleNumbers, [0,0,0,1])
        XCTAssertEqual(result.worksheet.columns[6].sampleNumbers.last, 4.5)
        XCTAssertEqual(result.worksheet.constants?[1]?.value, 15)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[7].values.last?.number), sqrt(4.5), accuracy: 1e-12)
        let changed = try execute("LET C4[4]=8", workbook: result.workbook)
        XCTAssertNil(changed.issue)
        XCTAssertEqual(changed.worksheet.columns[6].sampleNumbers.last, 7)
    }

    func testColumnStatisticsReportsStorageAndMissingValues() throws {
        let book = try DelimitedWorkbook.read(Data("Mass,Run\n2,A\n,B\n4,C\n6,D\n".utf8), name: "Statistics")
        let commands = ["SUM", "MEAN", "STDEV", "MINIMUM", "MAXIMUM", "RANGE", "MEDIAN", "SSQ", "COUNT", "NMISS", "N"]
        let result = try execute(commands.enumerated().map { "\($1) 'Mass' K\($0 + 1)" }.joined(separator: "\n"), workbook: book)
        XCTAssertNil(result.issue)
        let expected: [Double] = [12, 4, 2, 2, 6, 4, 4, 56, 4, 1, 3]
        XCTAssertEqual(result.reports.count, expected.count)
        for (index, report) in result.reports.enumerated() {
            let displayed = try XCTUnwrap(report.minitabTables?.first?.rows.first?.first?.number)
            XCTAssertEqual(displayed, expected[index], accuracy: 1e-12)
            XCTAssertEqual(result.worksheet.constants?[index + 1]?.value, displayed)
        }
        let named = try execute("MEAN C1 'Sample average'\nSUM C1 'Sample average'\nMEAN C1", workbook: book)
        XCTAssertNil(named.issue)
        XCTAssertEqual(named.worksheet.constants?[1]?.name, "Sample average")
        XCTAssertEqual(named.worksheet.constants?[1]?.value, 12)
        let failed = try execute("MEAN C1 C2", workbook: book)
        XCTAssertNotNil(failed.issue)
        XCTAssertEqual(failed.worksheet, book.sheets[0])
    }

    func testTallyMultipleColumnsAndStoredStatistics() throws {
        let workbook = try DelimitedWorkbook.read(Data("Value,Group\n1,A\n2,B\n1,A\n1,\n3,B\n3,A\n1,B\n1,A\n3,B\n3,A\n".utf8), name: "Tally")
        let result = try execute("TALLY C1-C2;\nALL;\nSTORE C3-C12.", workbook: workbook)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows[1], [.number(2), .number(1), .number(10), .number(6), .number(60)])
        XCTAssertEqual(tables[1].rows.last?.prefix(2), [.text("N*="), .number(1)])
        XCTAssertEqual(result.worksheet.columns[7].values.prefix(3), [.text("A"), .text("B"), .missing])
        let reordered = try execute("TALLY C1;\nPERCENT;\nCOUNT;\nSTORE C3-C5.", workbook: workbook)
        XCTAssertNil(reordered.issue)
        XCTAssertEqual(reordered.worksheet.columns[3].sampleNumbers, [50, 10, 40])
        XCTAssertEqual(reordered.worksheet.columns[4].sampleNumbers, [5, 1, 4])
    }

    func testTextCalculatorValuesAndPublishedFunctionExamples() throws {
        let data = Data("Name,Rating\nDefective,0\nautocontrol,1\nITtechnician,6\n,3\nJoan Smith,2\n".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Text")
        let input = #"""
            LET K1 = "Tag #1: ""checked""" # outside comment
            LET C3 = IF(C2<=2,"low",C2<=4,"medium","high")
            LET C4 = CONCATENATE(K1," ",C3," ",TEXT(C2))
            LET C5 = ANY(C3,"low","high")
            LET C6 = IF(C1="Defective",LEFT(C1,3),C1="autocontrol",RIGHT(C1,7),MID(C1,3,4))
            LET C7 = REPLACE("Joan Smith",1,4,"Ted")
            LET C8 = SUBSTITUTE("600 Pine Lane","0","2",1)
            LET C9[8] = "blue"
            LET C10 = VALUE("22.56") + LEN(TRIM("  a   b  "))
            LET C11 = C1 = ""
            """#
        let result = try execute(input, workbook: workbook)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.history.first?.text, #"LET K1 = "Tag #1: ""checked""""#)
        let byID = Dictionary(uniqueKeysWithValues: result.worksheet.columns.map { ($0.id, $0) })
        XCTAssertEqual(byID["C3"]?.values.prefix(5), [.text("low"), .text("low"), .text("high"), .text("medium"), .text("low")])
        XCTAssertEqual(byID["C4"]?.values.first, .text(#"Tag #1: "checked" low 0"#))
        XCTAssertEqual(byID["C5"]?.sampleNumbers, [1, 1, 1, 0, 1])
        XCTAssertEqual(byID["C6"]?.values.prefix(4), [.text("Def"), .text("control"), .text("tech"), .missing])
        XCTAssertEqual(byID["C7"]?.values.first, .text("Ted Smith"))
        XCTAssertEqual(byID["C8"]?.values.first, .text("620 Pine Lane"))
        XCTAssertEqual(byID["C9"]?.values.last, .text("blue"))
        XCTAssertEqual(byID["C9"]?.kind, .text)
        XCTAssertEqual(byID["C10"]?.values.first, .number(25.56))
        XCTAssertEqual(byID["C11"]?.sampleNumbers, [0, 0, 0, 1, 0])
    }

    func testTextFormulasRoundTripAndFeedNumericFunctionsWithoutCoercion() throws {
        let workbook = try DelimitedWorkbook.read(Data("Label,Amount\nsmall,2\nlarge,4\n".utf8), name: "Text")
        let initial = try execute("""
            LET K1 = "QA#"
            FORMULA C3 = CONCATENATE(K1,UPPER(C1))
            FORMULA K2 = C3[1]
            FORMULA C4 = LEN(C3)
            """, workbook: workbook)
        XCTAssertNil(initial.issue)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: initial.workbook).encode()).workbook
        let updated = try execute("LET K1=\"Lot \"\nLET C1[1]=\"special\"\nLET C5=K2", workbook: reopened)
        XCTAssertNil(updated.issue)
        XCTAssertEqual(updated.worksheet.columns[2].values, [.text("Lot SPECIAL"), .text("Lot LARGE")])
        XCTAssertEqual(updated.worksheet.columns[3].sampleNumbers, [11, 9])
        XCTAssertEqual(updated.worksheet.columns[4].values.first, .text("Lot SPECIAL"))
        let invalid = try execute("LET C6=K1+1\nLET C7=42", workbook: updated.workbook)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, updated.workbook)
        XCTAssertNotNil(try execute("STEST K1 C2", workbook: updated.workbook).issue)
    }

    func testTextConversionsAndBlankImportedCellsRespectBounds() throws {
        let column = Column(id: "C1", name: "Label", kind: .text, values: [.text("x,y,z"), .text(""), .text("abc")])
        let worksheet = Worksheet(id: 0, name: "Labels", rowCount: 3, columns: [column])
        let workbook = Workbook(name: "Labels", sheets: [worksheet])
        let result = try execute("""
            LET C2 = C1=""
            LET C3 = SUBSTITuTE(ITEM(C1,2,","),"y", "yes")
            LET C4 = LAG(C1,1)
            LET C5 = HTOD("1A")
            LET C6 = FIXED(195833.5,-3,1)
            LET C7 = PAD("ok",4)
            LET C8 = WORD("A,,B",2,",")
            LET C9 = PROPER(LOWER("TEST NAME"))
            LET C10 = CLEAN(CONCATENATE("A", C1[2], "B"))
            LET C11 = SEARCH("c*t","Item# C-222-T")
            LET C12 = SEARCH("~*","814*231*2682",5)
            LET C13 = FIND("b7","234b75")
            LET C14 = FIND("B7","234b75")
            LET C15 = FIND("a*b","ab")
            LET C16 = FIND("a*b","acb")
            LET C17 = REPT("na",3)
            """, workbook: workbook)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns[1].sampleNumbers, [0, 1, 0])
        XCTAssertEqual(result.worksheet.columns[2].values, [.text("yes"), .missing, .missing])
        XCTAssertEqual(result.worksheet.columns[3].values, [.missing, .text("x,y,z"), .missing])
        XCTAssertEqual(result.worksheet.columns[4...].map { $0.values[0] }, [
            .number(26), .text("196000"), .text("ok  "), .text("B"), .text("Test Name"), .text("AB"),
            .number(7), .number(8), .number(4), .missing, .missing, .number(1), .text("nanana")
        ])
        let tooLarge = try execute("LET C2=PAD(\"x\",1e15)", workbook: workbook)
        XCTAssertNotNil(tooLarge.issue)
        XCTAssertEqual(tooLarge.workbook, workbook)
    }

    func testAssignedFormulasFollowEditsRenamesAndDependenciesAcrossSave() throws {
        let book = try DelimitedWorkbook.read(Data("Length,Width\n2,3\n4,5\n".utf8), name: "Parts")
        let setup = try execute("""
            FORMULA C3 = 'Length' * Width
            FORM K1 = SUM(C3)
            FORMULA C4 = C3 / K1
            """, workbook: book)
        XCTAssertNil(setup.issue)
        XCTAssertEqual(setup.worksheet.columns[2].sampleNumbers, [6, 20])
        XCTAssertEqual(setup.worksheet.constants?[1]?.value, 26)
        var reopened = try SigmaProject.decode(SigmaProject(workbook: setup.workbook).encode()).workbook
        var draft = try XCTUnwrap(reopened.sheets.first)
        try draft.renameColumn(id: "C1", name: "Размер")
        try draft.editCell(row: 0, columnID: "C1", text: "10")
        try reopened.replaceSheet(draft)
        let changed = reopened.sheets[0]
        XCTAssertEqual(changed.columns[2].sampleNumbers, [30, 20])
        XCTAssertEqual(changed.constants?[1]?.value, 50)
        XCTAssertEqual(changed.columns[3].sampleNumbers, [0.6, 0.4])
        XCTAssertThrowsError(try draft.deleteColumn(id: "C1"))
        XCTAssertThrowsError(try draft.editCell(row: 0, columnID: "C3", text: "100"))

        let cycle = try execute("FORMULA C1=C4", workbook: reopened)
        XCTAssertTrue(try XCTUnwrap(cycle.issue).contains("Цикл"))
        XCTAssertEqual(cycle.workbook, reopened)
        let detach = try execute("RFORMULA C3-C4 K1\nLET C3[1] = 11", workbook: reopened)
        XCTAssertNil(detach.issue)
        XCTAssertEqual(detach.worksheet.columns[2].sampleNumbers, [11, 20])
        XCTAssertEqual(detach.worksheet.columns[3].sampleNumbers, [0.6, 0.4])
        XCTAssertEqual(detach.worksheet.constants?[1]?.value, 50)
    }

    func testManualFormulaCalculationRefreshesEveryWorksheetAndFlowsThroughSession() throws {
        var book = try DelimitedWorkbook.read(Data("Input\n2\n4\n".utf8), name: "Manual")
        let id = book.sheets[0].id
        let other = try book.duplicateSheet(id: id)
        book = try SessionCommands.execute("FORMULA K2=MEAN(C1)\nFORMULA C2=C1-K2", workbook: book, sheetID: id).workbook
        book = try SessionCommands.execute("FORMULA C2=C1*2\nCFMANUALLY", workbook: book, sheetID: other).workbook
        for var sheet in book.sheets {
            try sheet.editCell(row: 0, columnID: "C1", text: "8")
            try book.replaceSheet(sheet)
        }
        XCTAssertTrue(book.usesManualFormulas)
        XCTAssertEqual(book.sheets[0].columns[1].sampleNumbers, [-1, 1])
        XCTAssertEqual(book.sheets[1].columns[1].sampleNumbers, [4, 8])
        XCTAssertEqual(book.sheets[0].formulas?["C2"]?.stale, true)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: book).encode())
        XCTAssertEqual(reopened.workbook, book)
        let result = try execute("CFNOW\nLET C3 = C2 + K2", workbook: reopened.workbook)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook.sheets[0].columns[1].sampleNumbers, [2, -2])
        XCTAssertEqual(result.workbook.sheets[0].columns[2].sampleNumbers, [8, 4])
        XCTAssertEqual(result.workbook.sheets[1].columns[1].sampleNumbers, [16, 8])
        XCTAssertEqual(result.workbook.sheets[0].formulas?["C2"]?.stale, nil)
        let auto = try execute("CFAUTOMATICALLY\nCFNOW", workbook: result.workbook)
        XCTAssertFalse(auto.workbook.usesManualFormulas)
        XCTAssertTrue(try XCTUnwrap(auto.issue).hasPrefix("Строка 2."))
    }

    func testAssignedIndexedFormulaTracksRowsAndRejectsInconsistentSavedReferences() throws {
        let original = try DelimitedWorkbook.read(Data("Measure\n2\n4\n6\n".utf8), name: "Rows")
        let assigned = try execute("LET K2=2\nFORMULA K1=C1[K2]\nFORMULA C2=C1+K1", workbook: original)
        XCTAssertNil(assigned.issue)
        var book = assigned.workbook
        var sheet = assigned.worksheet
        try sheet.insertRows(count: 1, at: 0)
        try book.replaceSheet(sheet)
        XCTAssertEqual(book.sheets[0].constants?[1]?.value, 2)
        XCTAssertEqual(book.sheets[0].columns[1].sampleNumbers, [nil, 4, 6, 8])
        var updated = book.sheets[0]
        try updated.deleteRows(IndexSet(integer: 0))
        try book.replaceSheet(updated)
        XCTAssertEqual(book.sheets[0].constants?[1]?.value, 4)
        let missingIndex = try execute("LET K2='*'", workbook: book)
        XCTAssertNil(missingIndex.issue)
        XCTAssertEqual(missingIndex.worksheet.constants?[1], Worksheet.StoredConstant(value: nil))
        XCTAssertEqual(missingIndex.worksheet.columns[1].sampleNumbers, [nil, nil, nil])
        _ = try SigmaProject.decode(SigmaProject(workbook: missingIndex.workbook).encode())

        var damaged = missingIndex.workbook
        damaged.sheets[0].formulas?["K1"] = Worksheet.Formula(expression: "C1 [ K2 ]", dependencies: ["C1"])
        XCTAssertThrowsError(try SigmaProject.decode(SigmaProject(workbook: damaged).encode()))
    }

    func testCalculatorPrecedenceMissingValuesAndColumnExtent() throws {
        let workbook = try DelimitedWorkbook.read(Data("A # sample,B\n2,1\n*,3\n8,\n".utf8), name: "Calculator")
        let result = try execute("""
            MTB > let k1=MEAN('A # sample') # comment
            LET K2 = -2^2 + 2^3^2 + 2^-1 + .5 + 1e-2.
            LET K3 = ROUND(-2.136, 1) + MOD(-5, 3) + LOGTEN(1000)
            LET C3=C1-K1
            LET C4 = C1-C2
            LET C5 = C1 / (C2-C2)
            LET C6 = (C1 >= K1) AND NOT (C1 < 2)
            LET C3[4] = C1[3] + K1
            LET K4 = C3[4] + COUNT(C1) + NMISS(C1)
            LET K5 = SQRT(-1)
            LET C7 = C1 = '*'
            """, workbook: workbook)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.history.count, 11)
        XCTAssertEqual(result.history.first?.text, "LET k1=MEAN('A # sample')")
        func values(_ id: String) -> [Double?]? { result.worksheet.columns.first { $0.id == id }?.sampleNumbers }
        XCTAssertEqual(values("C3"), [-3, nil, 3, 13])
        XCTAssertEqual(values("C4"), [1, nil, nil])
        XCTAssertEqual(values("C5"), [nil, nil, nil])
        XCTAssertEqual(values("C6"), [0, nil, 1])
        XCTAssertEqual(values("C7"), [0, 1, 0])
        let constants = try XCTUnwrap(result.worksheet.constants)
        XCTAssertEqual(constants[1]?.value, 5)
        XCTAssertEqual(try XCTUnwrap(constants[2]?.value), 61.01, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(constants[3]?.value), 1.9, accuracy: 1e-12)
        XCTAssertEqual(constants[4]?.value, 17)
        XCTAssertEqual(constants[5], Worksheet.StoredConstant(value: nil))
    }

    func testCalculatorConstantsSurviveSaveAndFeedOtherSessionCommands() throws {
        var workbook = try DelimitedWorkbook.read(Data("Measure\n2\n4\n6\n8\n10\n".utf8), name: "Source")
        let other = try workbook.addSheet(name: "Other")
        let result = try execute("LET K1 = MEDIAN(C1)\nLET K2 = -1\nLET K3 = 95", workbook: workbook)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.dataRevision, workbook.sheets.first?.dataRevision)
        try workbook.replaceSheet(result.worksheet)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: workbook).encode())
        let continued = try execute("STEST K1 C1;\nALTE K2.\nSINT K3 C1", workbook: reopened.workbook)
        let reference = try execute("STEST 6 C1;\nALTE -1.\nSINT 95 C1", workbook: workbook)
        XCTAssertNil(continued.issue)
        XCTAssertEqual(continued.reports.map(\.oneSampleNonparametric), reference.reports.map(\.oneSampleNonparametric))
        let isolated = try SessionCommands.execute("LET K1 = K1 + 1", workbook: reopened.workbook, sheetID: other)
        XCTAssertEqual(isolated.history.count, 0)
        XCTAssertNil(isolated.worksheet.constants)
        XCTAssertNotNil(isolated.issue)

        let failed = try execute("LET K1 = 9\nLET C10[8] = C1\nLET K2 = 100", workbook: reopened.workbook)
        XCTAssertEqual(failed.history.count, 1)
        XCTAssertEqual(failed.worksheet.rowCount, workbook.sheets[0].rowCount)
        XCTAssertEqual(failed.worksheet.columns, workbook.sheets[0].columns)
        XCTAssertEqual(failed.worksheet.constants?[1]?.value, 9)
        XCTAssertEqual(failed.worksheet.constants?[2]?.value, -1)
        XCTAssertTrue(try XCTUnwrap(failed.issue).hasPrefix("Строка 2."))
    }

    func testPairwiseCommandsResolveInputsAndStoreIndexedResults() throws {
        let data = Data("A # sample,B,Y,X\n2,1,1,3\n5,3,7,5\n,,4,9\n".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Pairs")
        let input = """
            MTB > walsh 'A # sample' C9 'Index i' 'Index j' # keep the hash in the name
            WDIF C1-C2 C10
            WSLO C3 C4 C11 C12 C13.
            """
        let outcome = try execute(input, workbook: workbook)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.history.map(\.text), [
            "walsh 'A # sample' C9 'Index i' 'Index j'", "WDIF C1-C2 C10", "WSLO C3 C4 C11 C12 C13."
        ])
        XCTAssertEqual(outcome.worksheet.columns.first { $0.id == "C9" }?.numbers, [2, 3.5, 5, nil])
        XCTAssertEqual(outcome.worksheet.columns.first { $0.name == "Index i" }?.numbers, [1, 1, 2, nil])
        XCTAssertEqual(outcome.worksheet.columns.first { $0.name == "Index j" }?.numbers, [1, 2, 2, nil])
        XCTAssertEqual(outcome.worksheet.columns.first { $0.id == "C10" }?.numbers, [1, -1, 4, 2])
        XCTAssertEqual(outcome.worksheet.columns.first { $0.id == "C11" }?.numbers, [3, 0.5, -0.75, nil])
        XCTAssertEqual(outcome.worksheet.columns.first { $0.id == "C12" }?.numbers, [2, 3, 3, nil])
        XCTAssertEqual(outcome.worksheet.columns.first { $0.id == "C13" }?.numbers, [1, 1, 2, nil])
        XCTAssertEqual(outcome.lastColumnID, "C13")
        XCTAssertEqual(workbook.sheets[0].columns.count, 4)
        var saved = SigmaProject(workbook: Workbook(name: "Pairs", sheets: [outcome.worksheet]))
        saved.sessionHistory = outcome.history
        XCTAssertEqual(try SigmaProject.decode(saved.encode()), saved)
    }

    func testPublishedSignWilcoxonAndRunsCommands() throws {
        let steel = try sample("StainlessSteelComposition", variable: "MINITAB_ONE_SAMPLE_SAMPLES")
        let sign = try execute("STEST 18 '%Chromium'\nSINT 0.95 C1", workbook: steel)
        XCTAssertNil(sign.issue)
        guard case .median(let report)? = sign.reports.first?.oneSampleNonparametric,
              case .sign(let outcome) = report.outcome else { return XCTFail("Missing sign test") }
        XCTAssertEqual(outcome.p, 0.3876953125, accuracy: 1e-12)
        XCTAssertEqual(sign.reports.count, 2)
        guard case .median(let estimate)? = sign.reports[1].oneSampleNonparametric,
              case .intervals(let ci) = estimate.outcome else { return XCTFail("Missing sign interval") }
        XCTAssertEqual(ci[1].bounds.confidence, 0.95)

        let antacid = try sample("AntacidReactionTime", variable: "MINITAB_ONE_SAMPLE_SAMPLES")
        let wilcoxon = try execute("WTEST 12 C1;\r\nSUBC > ALTE -1.\r\nWINT 95 C1", workbook: antacid)
        XCTAssertNil(wilcoxon.issue)
        guard case .median(let report)? = wilcoxon.reports.first?.oneSampleNonparametric,
              case .signedRanks(let outcome) = report.outcome else { return XCTFail("Missing Wilcoxon test") }
        XCTAssertEqual(outcome.statistic, 53)
        XCTAssertEqual(try XCTUnwrap(outcome.p), 0.22669446631313372, accuracy: 1e-12)
        XCTAssertEqual(wilcoxon.history.first?.text, "WTEST 12 C1;\nALTE -1.")
        guard case .median(let estimate)? = wilcoxon.reports.last?.oneSampleNonparametric,
              case .intervals(let ci) = estimate.outcome else { return XCTFail("Missing Wilcoxon interval") }
        XCTAssertEqual(ci[0].bounds.lower, 9.2)
        XCTAssertEqual(ci[0].bounds.upper, 12.6)

        let treatment = try sample("TreatmentAssignments", variable: "MINITAB_ONE_SAMPLE_SAMPLES")
        let runs = try execute("RUNS C1\nRUNS 1.5 C1", workbook: treatment)
        XCTAssertNil(runs.issue)
        guard case .runs(let defaultCutoff)? = runs.reports.first?.oneSampleNonparametric,
              case .runs(let manualCutoff)? = runs.reports.last?.oneSampleNonparametric else { return XCTFail("Missing runs reports") }
        XCTAssertEqual(defaultCutoff.observed, 17)
        XCTAssertTrue(defaultCutoff.usesMean)
        XCTAssertEqual(manualCutoff.cutoff, 1.5)
        XCTAssertEqual(try XCTUnwrap(manualCutoff.p), 0.9304170119168873, accuracy: 1e-12)
    }

    func testRankAndBlockCommandsUsePublishedExamples() throws {
        let paint = try sample("HighwayPaint", variable: "MINITAB_RANK_SAMPLES")
        let mann = try execute("MANN 0.95 C1 C2;\nALTERNATIVE -1\n.", workbook: paint)
        XCTAssertNil(mann.issue)
        XCTAssertEqual(mann.reports.first?.rankTest?.test.statistic, 76.5)
        XCTAssertNil(mann.reports.first?.rankTest?.shift?.lower)

        let hospitals = try sample("HospitalBeds", variable: "MINITAB_RANK_SAMPLES")
        let kw = try execute("KRUS 'Beds' 'Hospital'", workbook: hospitals)
        XCTAssertNil(kw.issue)
        XCTAssertEqual(try XCTUnwrap(kw.reports.first?.rankTest?.adjusted?.statistic), 7.053535860360, accuracy: 1e-10)

        let advertising = try sample("AdvertisingEffectiveness", variable: "MINITAB_BLOCK_MEDIAN_SAMPLES")
        let friedman = try execute("FRIE 'Response' 'Advtype' 'Company' C8 C9", workbook: advertising)
        XCTAssertNil(friedman.issue)
        let ad = try XCTUnwrap(friedman.reports.first?.friedman)
        XCTAssertEqual(try XCTUnwrap(friedman.worksheet.columns.first { $0.id == "C8" }?.numbers), ad.diagnostics.residuals)
        XCTAssertEqual(try XCTUnwrap(friedman.worksheet.columns.first { $0.id == "C9" }?.numbers), ad.diagnostics.fitted)

        let fish = try sample("FishWeights", variable: "MINITAB_BLOCK_MEDIAN_SAMPLES")
        let mood = try execute("MOOD 'Weight' 'Temp' 'Residual' 'Fit'", workbook: fish)
        XCTAssertNil(mood.issue)
        let report = try XCTUnwrap(mood.reports.first)
        XCTAssertEqual(try XCTUnwrap(report.moodMedian?.test.p), 0.696537297140, accuracy: 1e-10)
        XCTAssertEqual(mood.worksheet.columns.first { $0.name == "Residual" }?.numbers[0], 3)
        XCTAssertEqual(mood.worksheet.columns.first { $0.name == "Fit" }?.numbers[0], 19)
        let saved = SigmaProject(workbook: Workbook(name: "FishWeights", sheets: [mood.worksheet]), runs: mood.reports)
        XCTAssertFalse(saved.isOutdated(report))
    }

    func testStopsAtErrorAndPreservesOnlySuccessfulCommands() throws {
        let workbook = try DelimitedWorkbook.read(Data("Column,Other\n1,2\n3,5\n".utf8), name: "Data")
        let result = try execute("WALSH C1 C4\nWDIFF C1 C2 C9 C9 C10\nWALSH C1 C7", workbook: workbook)
        XCTAssertEqual(result.history.count, 1)
        XCTAssertEqual(result.worksheet.columns.map(\.id), ["C1", "C2", "C4"])
        XCTAssertTrue(try XCTUnwrap(result.issue).hasPrefix("Строка 2."))
        let unterminated = try execute("RUNS C1\nSTEST 0 C1;\nALTERNATIVE -1", workbook: workbook)
        XCTAssertEqual(unterminated.reports.count, 1)
        XCTAssertTrue(try XCTUnwrap(unterminated.issue).contains("точкой"))
        let malformed = try execute("STEST C1;\nALTE 3.\nRUNS C1", workbook: workbook)
        XCTAssertTrue(try XCTUnwrap(malformed.issue).hasPrefix("Строка 2."))
        XCTAssertEqual(malformed.history.count, 0)
        XCTAssertThrowsError(try SessionCommands.execute("RUNS C1", workbook: workbook, sheetID: 0) {
            throw CancellationError()
        })
    }

    func testUnavailableExternalCommandsAreRejectedWithoutSideEffects() throws {
        let workbook = try DelimitedWorkbook.read(Data("Column,Other\n1,2\n3,5\n".utf8), name: "Data")
        for (verb, target) in [("PYSC", "Python"), ("RSCR", "R"), ("XPPOINT", "PowerPoint"), ("XWORD", "Word")] {
            let result = try execute(verb.lowercased() + ".\nLET C1 = C1 + 1.", workbook: workbook)
            let issue = try XCTUnwrap(result.issue)
            XCTAssertTrue(issue.hasPrefix("Строка 1. Команда \(verb) недоступна."), issue)
            XCTAssertTrue(issue.contains("Бета-версия"), issue)
            XCTAssertTrue(issue.hasSuffix(" \(target)."), issue)
            XCTAssertTrue(result.reports.isEmpty, verb)
            XCTAssertTrue(result.history.isEmpty, verb)
            XCTAssertTrue(result.graphExports.isEmpty, verb)
            XCTAssertTrue(result.worksheetExports.isEmpty, verb)
            XCTAssertEqual(result.workbook, workbook, verb)
        }
    }

    private func execute(_ text: String, workbook: Workbook) throws -> SessionCommands.Result {
        try SessionCommands.execute(text, workbook: workbook, sheetID: XCTUnwrap(workbook.sheets.first).id)
    }

    private func sample(_ name: String, variable: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment[variable] else {
            throw XCTSkip("\(variable) is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent(name + ".MWX"))
    }
}
