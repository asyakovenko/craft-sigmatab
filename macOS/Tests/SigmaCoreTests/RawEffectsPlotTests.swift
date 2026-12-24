import XCTest
@testable import SigmaCore

final class RawEffectsPlotTests: XCTestCase {
    func testTruncatedFactorialColumnsFailWithoutChangingWorkbook() throws {
        func column(_ id: String, _ values: [Double], rows: Int = 4) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number), storedRowCount: rows)
        }
        let sheet = Worksheet(id: 1, name: "DOE", rowCount: 5, columns: [
            column("C1", [-1, -1, 1, 1]), column("C2", [-1, 1, -1, 1]),
            column("C3", [2, 4, 8, 6]), column("C4", [1, 1, 1]),
            column("C5", [1, 1, 1, 1]), column("C6", [2, 4, 8, 6], rows: 5)
        ])
        let book = Workbook(name: "DOE", sheets: [sheet])
        for (verb, end) in [("FFMAIN", "C4."), ("FFINT", "C4."),
                            ("FFCUBE", "C5;\nFMEANS C6."), ("FFMAIN", "C5;\nFMEANS C6.")] {
            let command = verb + " C1 C2;\nRESPONSE C3;\nINUNIT 0;\nLEVELS 1 2 10 20;\nCTPT " + end
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNotNil(result.issue, command)
            XCTAssertTrue(result.reports.isEmpty)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testFittedMeansFollowNativePanelOrderAndKeepObservedCenter() throws {
        func column(_ index: Int, _ numbers: [Double]) -> Column {
            Column(id: "C\(index)", name: "C\(index)", kind: .numeric,
                   values: numbers.map(Cell.number) + Array(repeating: .missing, count: 19 - numbers.count))
        }
        let sheet = Worksheet(id: 1, name: "DOE", rowCount: 19, columns: [
            column(1, [-1, -1, 1, 1, 0]), column(2, [1, -1, 1, -1, 0]),
            column(3, [2, 4, 8, 6, 10]), column(4, [1, 1, 1, 1, 0]),
            column(5, [11, 22, 33, 44, 25]), column(6, [11, 22, 33, 44]),
            column(7, [1, -1, -1, 1, 0]), column(8, (1...19).map(Double.init)),
            column(9, (1...9).map { Double($0) * 11 })
        ])
        let book = Workbook(name: "Fitted", sheets: [sheet])
        let base = " C1 C2;\nRESPONSE C3;\nINUNIT 0;\nLEVELS 1 2 10 20;\nCTPT C4;\nFMEANS "
        let result = try SessionCommands.execute("FFMAIN" + base + "C5.\nFFINT" + base + "C9.", workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let restored = try SigmaProject.decode(SigmaProject(workbook: book, runs: result.reports).encode())
        let main = try XCTUnwrap(restored.runs.first?.minitabTables)
        XCTAssertEqual(main.first?.rows.first?[2].number, 25)
        XCTAssertEqual(main.dropFirst().map { $0.rows.map { $0[2].number } }, [[11, 10, 22], [33, 10, 44]])
        let interaction = try XCTUnwrap(restored.runs.last?.minitabTables?.last)
        XCTAssertEqual(interaction.rows.map { $0[2].number }, [55, 66, 10, 77, 88])
        let matrix = try SessionCommands.execute("""
            FFINT C1 C2 C7;
            RESPONSE C3;
            INUNIT 0;
            LEVELS 1 2 10 20 5 6;
            CTPT C4;
            FULL;
            FMEANS C8.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(matrix.issue)
        let panels = try XCTUnwrap(matrix.reports.first?.minitabTables).dropFirst()
        let corners = panels.map { panel in panel.rows.filter { $0[0] != .number(0) }.compactMap { $0[2].number } }
        XCTAssertEqual(corners, [[7,8,9,10], [11,12,13,14], [7,9,8,10], [15,16,17,18], [11,13,12,14], [15,17,16,18]])
        for request in ["FFMAIN" + base + "C6.", "FFINT" + base + "C5.", "FFINT" + base + "C6."] {
            let failed = try SessionCommands.execute(request, workbook: book, sheetID: 1)
            XCTAssertNotNil(failed.issue)
            XCTAssertEqual(failed.workbook, book)
            XCTAssertTrue(failed.reports.isEmpty)
        }
    }

    func testNativeTwoFactorProcessMeansAndInteraction() throws {
        let sheet = Worksheet(id: 1, name: "Process", rowCount: 5, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [1, 1, 2, 2, 1].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .numeric, values: [20, 10, 20, 10, 20].map(Cell.number)),
            Column(id: "C3", name: "Y", kind: .numeric, values: [2, 4, 8, 6, 10].map(Cell.number))
        ])
        let book = Workbook(name: "Mixture", sheets: [sheet])
        let parameters = " C1 C2;\nRESPONSE C3;\nINUNIT 1;\nLEVELS 1 2 10 20;\nMIXTURE."
        let result = try SessionCommands.execute("FFMAIN" + parameters + "\nFFINT" + parameters, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        XCTAssertEqual(result.reports.count, 2)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let main = try XCTUnwrap(reopened.runs.first?.minitabTables)
        let interaction = try XCTUnwrap(reopened.runs.last?.minitabTables)
        guard main.count == 3, interaction.count == 2 else { return XCTFail("Unexpected panel count") }
        XCTAssertEqual(main[0].rows.first?[2].number, 6)
        for (panel, means) in zip(main.dropFirst(), [[16.0 / 3, 7.0], [5.0, 20.0 / 3]] as [[Double]]) {
            XCTAssertEqual(panel.rows.count, means.count)
            for (row, mean) in zip(panel.rows, means) {
                XCTAssertEqual(try XCTUnwrap(row[2].number), mean, accuracy: 1e-12)
            }
        }
        XCTAssertEqual(interaction[1].headers, ["B", "A", "Y"])
        XCTAssertEqual(interaction[1].rows.map { $0[2].number }, [4, 6, 6, 8])
        var coded = sheet
        coded.columns[0].values = [-1, -1, 1, 1, -1].map(Cell.number)
        coded.columns[1].values = [1, -1, 1, -1, 1].map(Cell.number)
        coded.columns.append(Column(id: "C4", name: "Center", kind: .numeric, values: Array(repeating: .number(1), count: 5)))
        let codedOptions = parameters.replacingOccurrences(of: "INUNIT 1", with: "INUNIT 0")
            .replacingOccurrences(of: "MIXTURE", with: "CTPT C4")
        let codedResult = try SessionCommands.execute("FFMAIN" + codedOptions + "\nFFINT" + codedOptions,
                                                      workbook: Workbook(name: "Coded", sheets: [coded]), sheetID: 1)
        XCTAssertNil(codedResult.issue)
        let panels = try XCTUnwrap(codedResult.reports.first?.minitabTables)
        for panel in panels.dropFirst() {
            XCTAssertEqual(panel.rows.map { $0[0].number }, [-1, 1])
        }
        let pairs = try XCTUnwrap(codedResult.reports.last?.minitabTables?.last)
        XCTAssertEqual(pairs.rows.map { $0[0].number }, [-1, -1, 1, 1])
        XCTAssertEqual(pairs.rows.map { $0[1].number }, [-1, 1, -1, 1])
        XCTAssertEqual(pairs.rows.map { $0[2].number }, [4, 6, 6, 8])
        for i in [0, 1, 3] { coded.columns[i].values[4] = .number(0) }
        let withCenter = try SessionCommands.execute("FFMAIN" + codedOptions + "\nFFINT" + codedOptions,
                                                     workbook: Workbook(name: "Center", sheets: [coded]), sheetID: 1)
        XCTAssertNil(withCenter.issue)
        let centered = try XCTUnwrap(withCenter.reports.first?.minitabTables)
        XCTAssertEqual(centered.first?.rows.first?[2].number, 6)
        XCTAssertEqual(centered.dropFirst().map { $0.rows.map { $0[2].number } }, [[3, 10, 7], [5, 10, 5]])
        let matrix = try XCTUnwrap(withCenter.reports.last?.minitabTables?.last)
        XCTAssertEqual(matrix.rows.map { $0[2].number }, [4, 6, 10, 2, 8])
        XCTAssertEqual(matrix.rows.filter { $0[1] == .text("Центр") }, [[.number(0), .text("Центр"), .number(10)]])
        for invalid in ["INUNIT 1;\n", "LEVELS 1 2 10 20;\n", ";\nMIXTURE"] {
            let failed = try SessionCommands.execute("FFMAIN" + parameters.replacingOccurrences(of: invalid, with: ""),
                                                     workbook: book, sheetID: 1)
            XCTAssertNotNil(failed.issue)
            XCTAssertEqual(failed.workbook, book)
        }
    }

    func testImportedTaguchiInteractionsKeepIndependentAxisOrder() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        func tables(_ name: String) throws -> [MinitabProjectTable] {
            let file = URL(fileURLWithPath: root)
                .appendingPathComponent("releases/20261218_TAGUCHI_ACCEPTANCE/" + name + "-native.MPX")
            let project = try WorkbookReading.openProject(file)
            let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
            return try XCTUnwrap(graphs.first { $0.title.hasPrefix("Interaction Plot") }?.tables)
        }
        let dynamic = try tables("A8-Dynamic")
        XCTAssertEqual(dynamic.map(\.headers), [["Строки", "Столбцы"], ["A", "B", "Slopes"], ["B", "A", "Slopes"]])
        let settings = try XCTUnwrap(dynamic.first)
        XCTAssertEqual(settings.section, TaguchiAnalysis.interactionMatrixSection)
        XCTAssertEqual(settings.rows, [[.text("B"), .text("A")], [.text("A"), .text("B")]])
        let panels = dynamic.dropFirst().map { $0.rows.compactMap { $0[2].number } }
        XCTAssertEqual(panels, [[2.5, 4.5, 6.5, 8.5], [2.5, 6.5, 4.5, 8.5]])
        let separate = try tables("A7-Static")
        XCTAssertEqual(separate.map(\.headers), [["Строки", "Столбцы"], ["A", "B", "Means"]])
        XCTAssertEqual(separate.last?.rows, dynamic.dropFirst().first?.rows)
    }

    func testNativeTaguchiMainEffectsPreserveLevelsAndReference() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_TAGUCHI_ACCEPTANCE/A5-Storage-native.MPX")
        let project = try WorkbookReading.openProject(file)
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
        let tables = try XCTUnwrap(graphs.first { $0.title == "Main Effects Plot for Means" }?.tables)
        XCTAssertEqual(tables.count, 5)
        let settings = try XCTUnwrap(tables.first)
        XCTAssertEqual(settings.section, RawEffectsPlot.optionsSection)
        XCTAssertEqual(try XCTUnwrap(settings.rows.first?[2].number), 110.4, accuracy: 1e-12)
        XCTAssertEqual(tables.dropFirst().map(\.title), ["Material", "Diameter", "Dimples", "Thickness"])
        XCTAssertEqual(tables[1].rows.map { $0[0].text }, ["Liquid", "Tungsten"])
        XCTAssertEqual(tables[4].rows.map { $0[0].text }, ["0,03", "0,06"])
        XCTAssertEqual(tables[4].rows.map { $0[2].number }, [87.5625, 133.2375])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testUnbalancedMeansTextOrderAndFullMatrix() throws {
        let sheet = Worksheet(id: 1, name: "Analysis", rowCount: 5, columns: [
            Column(id: "C1", name: "A", kind: .text, values: ["z", "a", "z", "z", "a"].map(Cell.text)),
            Column(id: "C2", name: "B", kind: .numeric, values: [2, 1, 2, 1, 2].map(Cell.number)),
            Column(id: "C3", name: "C", kind: .numeric, values: [1, 2, 1, 2, 2].map(Cell.number)),
            Column(id: "C4", name: "Y", kind: .numeric, values: [.number(2), .number(4), .number(8), .number(2), .missing])
        ])
        let book = Workbook(name: "Analysis", sheets: [sheet])
        let result = try SessionCommands.execute("""
            MAIN C1-C2;
              RESPONSE C4;
              TITLE "Raw means";
              YMIN 0;
              YMAX 10.
            INTERACT C1-C3;
              RESPONSE C4;
              FULL.
            INTERACT C1-C3;
              RESPONSE C4.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let main = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(main[0].title, "Raw means")
        XCTAssertEqual(main[0].rows[0][2...4].map(\.number), [4, 0, 10])
        XCTAssertEqual(main[1].rows.map { $0[0].text }, ["z", "a"])
        XCTAssertEqual(main[1].rows.map { $0[2].number }, [4, 4])
        XCTAssertEqual(main[2].rows.map { $0[2].number }, [3, 5])
        let full = try XCTUnwrap(result.reports[1].minitabTables)
        XCTAssertEqual(full.count, 7)
        XCTAssertEqual(result.reports[2].minitabTables?.count, 4)
        XCTAssertEqual(full[1].rows.count, 3)
        XCTAssertEqual(Array(full[1].headers.prefix(2)), ["B", "A"])
        XCTAssertEqual(full[1].rows.map { $0[2].number }, [2, 4, 5])
        XCTAssertEqual(full[3].rows.map { $0[2].number }, [2, 5, 4])
    }
}
