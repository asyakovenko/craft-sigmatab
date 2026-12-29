import XCTest
@testable import SigmaCore

final class MarginalPlotTests: XCTestCase {
    func testMarginalHistogramsAgainstMinitab24PairGraph() throws {
        // Minitab 22.6 graph, 20261213_A5_A10_2649cca/D59-Minitab.mpx:
        // figure 2 is X, figure 3 is Y; edges and counts are stored in each graph model.
        let y: [Double] = [12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.2, 12.1,
                           11.4, 12.6, 12, 11.7, 11.6, 11.7, 11.2, 11.5,
                           11.9, 11.3, 11.8, 11.4, 11.7, 11, 11.2, 11.6]
        let x = (1...24).map(Double.init)
        let sheet = Worksheet(id: 0, name: "D59", rowCount: y.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
        ])
        let book = Workbook(name: "D59", sheets: [sheet])
        let output = try SessionCommands.execute("MARGPLOT C1 * C2.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let references: [([HistogramBin], [Double], [Int])] = [
            (plot.x.bins, [-1.5, 1.5, 4.5, 7.5, 10.5, 13.5, 16.5, 19.5, 22.5, 25.5],
             [1, 3, 3, 3, 3, 3, 3, 3, 2]),
            (plot.y.bins, [10.9, 11.1, 11.3, 11.5, 11.7, 11.9, 12.1, 12.3, 12.5, 12.7],
             [1, 2, 3, 4, 5, 3, 3, 1, 2])
        ]
        for (bins, edges, counts) in references {
            XCTAssertEqual(bins.map(\.count), counts)
            XCTAssertEqual(bins.map(\.count).reduce(0, +), 24)
            XCTAssertEqual(bins.count + 1, edges.count)
            for (bin, edge) in zip(bins, zip(edges, edges.dropFirst())) {
                XCTAssertEqual(bin.lower, edge.0, accuracy: 1e-12)
                XCTAssertEqual(bin.upper, edge.1, accuracy: 1e-12)
            }
        }
    }

    func testMarginalPlotAcceptsCompactAsteriskWithoutSplittingQuotedNames() throws {
        let book = try DelimitedWorkbook.read(Data("X*first,Y*second,Frequency\n1,5,1\n2,6,2\n3,7,1\n4,8,1\n".utf8), name: "Pairs")
        let options = ";\nFREQUENCY C3;\nINCLUDE;\nWHERE 'C1*2 > 2'."
        let baseline = try SessionCommands.execute("MARGPLOT 'Y*second' * 'X*first'" + options, workbook: book, sheetID: 0)
        XCTAssertNil(baseline.issue)
        let expected = try XCTUnwrap(baseline.reports.first?.minitabTables)
        let plot = try XCTUnwrap(MarginalPlot(tables: expected))
        XCTAssertEqual(plot.observationRows, [2, 3, 4])
        XCTAssertEqual(plot.points.map(\.count), [2, 1, 1])
        for command in ["MARGPLOT Y*second * X*first", "MARG Y*second * X*first", "MARGPLOT Y*second * 'X*first'"] {
            let legacy = try SessionCommands.execute(command + options, workbook: book, sheetID: 0)
            XCTAssertNil(legacy.issue, command)
            XCTAssertEqual(legacy.reports.first?.minitabTables, expected, command)
        }
        let quoted = try SessionSyntax.read("MARG 'Y''s*part'*'X*part'."[...], number: 1)
        XCTAssertEqual(quoted.tokens.map(\.value), ["MARG", "Y's*part", "*", "X*part"])
        XCTAssertEqual(quoted.tokens.map(\.quoted), [false, true, false, true])
        let overridden = try SessionSyntax.read("MARG C2*C1."[...], number: 1, modelOperators: "-")
        XCTAssertEqual(overridden.tokens.map(\.value), ["MARG", "C2*C1"])
        for command in ["MARGPLOT C2*C1", "MARGPLOT C2* C1", "MARGPLOT C2 *C1", "MARG C2*C1",
                        "MARGPLOT 'Y*second'*'X*first'", "MARG 'Y*second'*'X*first'"] {
            let result = try SessionCommands.execute(command + options, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            XCTAssertEqual(result.reports.first?.minitabTables, expected, command)
            XCTAssertEqual(result.workbook, book, command)
        }
        for command in ["MARGPLOT C2**C1", "MARGPLOT *C1", "MARGPLOT C2*", "MARGPLOT C2*C1*C3"] {
            let result = try SessionCommands.execute(command + ".", workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue, command)
            XCTAssertTrue(result.reports.isEmpty, command)
            XCTAssertEqual(result.workbook, book, command)
        }
        let sheet = book.sheets[0]
        let brush = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [1, 3])
        let selected = try SessionCommands.execute("MARGPLOT 'Y*second'*'X*first';\nINCLUDE;\nBRUSHED.",
                                                   workbook: book, sheetID: sheet.id, brushedSelections: [sheet.id: brush])
        XCTAssertNil(selected.issue)
        let report = try XCTUnwrap(selected.reports.first)
        XCTAssertEqual(report.minitabTables.flatMap(MarginalPlot.init(tables:))?.observationRows, [1, 3])
        let replay = try SessionCommands.execute(selected.history.map(\.text).joined(separator: "\n"), workbook: book, sheetID: sheet.id)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.reports.first?.minitabTables, report.minitabTables)
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [report]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, report.minitabTables)
    }

    func testScatterSymbolAttributesSupportPointsAndGroups() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group,Colors\n1,5,B,25\n2,6,A,74\n3,7,B,26\n4,8,A,27\n".utf8), name: "Styles")
        for command in ["PLOT C2*C1;\nSYMBOL;\nCOLOR 25 74;\nTYPE 2 3;\nSIZE 1 2.",
                        "PLOT C2*C1;\nSYMBOL C3;\nCOLOR C4;\nTYPE 2 3."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            let run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let plot = try XCTUnwrap(MarginalPlot(tables: tables))
            let styles = try XCTUnwrap(plot.pointSymbols)
            if command.contains("SYMBOL C3") {
                XCTAssertEqual(plot.groupLabels, ["A", "B"])
                XCTAssertEqual(styles.map(\.type), [3, 2, 3, 2])
                XCTAssertEqual(styles.map(\.color), [74, 25, 74, 25])
                XCTAssertTrue(run.minitabSourceColumns?.contains("C4") == true)
            } else {
                XCTAssertEqual(styles.map(\.type), [2, 3, nil, nil])
                XCTAssertEqual(styles.map(\.color), [25, 74, nil, nil])
                XCTAssertEqual(styles.map(\.size), [1, 2, nil, nil])
            }
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, tables)
        }
        let filtered = try SessionCommands.execute("PLOT C2*C1;\nSYMBOL;\nCOLOR 25 74 26;\nEXCLUDE;\nROWS 2.", workbook: book, sheetID: 0)
        XCTAssertNil(filtered.issue)
        let plot = try XCTUnwrap(filtered.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.observationRows, [1, 3, 4])
        XCTAssertEqual(plot.pointSymbols?.map(\.color), [25, 26, nil])
        for invalid in ["COLOR 99", "TYPE 31", "TYPE C3", "SIZE -1"] {
            XCTAssertNotNil(try SessionCommands.execute("PLOT C2*C1;\nSYMBOL;\n\(invalid).", workbook: book, sheetID: 0).issue, invalid)
        }
        let columns = try DelimitedWorkbook.read(Data("X,Y,Types,Sizes\n1,5,2,1\n2,6,3,2\n3,7,,3\n4,8,4,4\n".utf8), name: "Columns")
        let columnResult = try SessionCommands.execute("PLOT C2*C1;\nSYMBOL;\nTYPE C3;\nSIZE C4.", workbook: columns, sheetID: 0)
        XCTAssertNil(columnResult.issue)
        let columnRun = try XCTUnwrap(columnResult.reports.first)
        let columnStyles = try XCTUnwrap(columnRun.minitabTables.flatMap(MarginalPlot.init(tables:))?.pointSymbols)
        XCTAssertEqual(columnStyles.map(\.type), [2, 3, nil, 4])
        XCTAssertEqual(columnStyles.map(\.size), [1, 2, 3, 4])
        XCTAssertEqual(columnRun.minitabSourceColumns, ["C2", "C1", "C3", "C4"])
        let one = try SessionCommands.execute("PLOT C2*C1;\nSYMBOL C3;\nCOLOR 25;\nTYPE 2;\nSIZE 1.5.", workbook: book, sheetID: 0)
        XCTAssertNil(one.issue)
        let oneTables = try XCTUnwrap(one.reports.first?.minitabTables)
        let scalar = try XCTUnwrap(MarginalPlot(tables: oneTables)?.pointSymbols)
        XCTAssertEqual(scalar.map(\.color), [25, 25, 25, 25])
        XCTAssertEqual(scalar.map(\.type), [2, 2, 2, 2])
        XCTAssertEqual(scalar.map(\.size), [1.5, 1.5, 1.5, 1.5])
        var corrupted = oneTables
        let index = try XCTUnwrap(corrupted.firstIndex { $0.section == "PLOT · Символы точек" })
        var rows = oneTables[index].rows
        rows[0][0] = .number(31)
        corrupted[index] = .init(section: oneTables[index].section, title: nil, headers: oneTables[index].headers, rows: rows)
        XCTAssertNil(MarginalPlot(tables: corrupted))
        rows = oneTables[index].rows
        rows.removeLast()
        corrupted[index] = .init(section: oneTables[index].section, title: nil, headers: oneTables[index].headers, rows: rows)
        XCTAssertNil(MarginalPlot(tables: corrupted))
    }

    func testMarginalSymbolSettingsRoundTripWithoutLosingData() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Frequency\n1,3,2\n2,4,1\n3,8,1\n".utf8), name: "Symbols")
        let command = "MARGPLOT C2 * C1;\nSYMBOL;\nTYPE 3;\nCOLOR 25;\nSIZE 2;\nFREQUENCY C3."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let table = try XCTUnwrap(run.minitabTables?.first { $0.section == "MARGPLOT · Символ" })
        XCTAssertEqual(table.headers, ["Тип", "Цвет", "Размер"])
        XCTAssertEqual(table.rows, [[.number(3), .number(25), .number(2)]])
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.points.map(\.count), [2, 1, 1])
        XCTAssertEqual(plot.observationRows, [1, 2, 3])
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(native).write(to: file)
        let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(restored.minitabTables?.first { $0.section == table.section }?.rows, table.rows)
        XCTAssertNotNil(restored.minitabTables.flatMap(MarginalPlot.init(tables:)))
        var corrupted = try XCTUnwrap(run.minitabTables)
        let index = try XCTUnwrap(corrupted.firstIndex { $0.section == table.section })
        corrupted[index] = .init(section: table.section, title: nil, headers: table.headers, rows: [[.number(31), .number(25), .number(2)]])
        XCTAssertNil(MarginalPlot(tables: corrupted))
        corrupted[index] = table
        corrupted.append(table)
        XCTAssertNil(MarginalPlot(tables: corrupted))
        for bad in ["SYMBOL;\nTYPE 0", "SYMBOL;\nTYPE 31", "SYMBOL;\nCOLOR 99", "SYMBOL;\nSIZE 0", "TYPE 1", "SYMBOL;\nTYPE 1;\nTYPE 2", "SYMBOL;\nSCALE 1;\nTYPE 2"] {
            XCTAssertNotNil(try SessionCommands.execute("MARGPLOT C2 * C1;\n\(bad).", workbook: book, sheetID: 0).issue, bad)
        }
    }

    func testMarginalHistogramsAgainstNativeHistogramVectors() throws {
        struct Reference: Decodable {
            let observations: [Double]
            let edges: [Double]
            let frequencies: [Int]
        }
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent("20261125-analysis-components/mpx-native-plots/hcut-edge-native-matrix.json")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Native histogram vectors are unavailable") }
        let cases = try JSONDecoder().decode([Reference].self, from: Data(contentsOf: file))
        XCTAssertEqual(cases.count, 90)
        var distinctPairs = 0
        var weightedCases = 0
        for (index, reference) in cases.enumerated() {
            let other = cases.first { $0.observations.count == reference.observations.count && $0.edges != reference.edges } ?? reference
            if other.edges != reference.edges { distinctPairs += 1 }
            let x = Column(id: "C1", name: "X", kind: .numeric, values: reference.observations.map(Cell.number))
            let y = Column(id: "C2", name: "Y", kind: .numeric, values: other.observations.map(Cell.number))
            let sheet = Worksheet(id: 0, name: "Reference", rowCount: reference.observations.count, columns: [x, y])
            let book = Workbook(name: "Reference", sheets: [sheet])
            let result = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue, "Case \(index + 1)")
            guard let run = result.reports.first, let plot = run.minitabTables.flatMap(MarginalPlot.init(tables:)) else {
                XCTFail("Missing plot for case \(index + 1)")
                continue
            }
            for (bins, expectedReference) in [(plot.x.bins, reference), (plot.y.bins, other)] {
                XCTAssertEqual(bins.map(\.count), expectedReference.frequencies, "Case \(index + 1)")
                guard let first = bins.first else { XCTFail("Empty bins for case \(index + 1)"); continue }
                let edges = [first.lower] + bins.map(\.upper)
                XCTAssertEqual(edges.count, expectedReference.edges.count, "Case \(index + 1)")
                for (actual, expected) in zip(edges, expectedReference.edges) {
                    XCTAssertEqual(actual, expected, accuracy: max(abs(actual), abs(expected)) * 1e-13 + 1e-30, "Case \(index + 1)")
                }
            }
            var counts: [Double: Int] = [:]
            var unique: [Double] = []
            for value in reference.observations {
                if counts[value] == nil { unique.append(value) }
                counts[value, default: 0] += 1
            }
            if unique.count < reference.observations.count {
                weightedCases += 1
                let values: [Cell] = unique.map(Cell.number) + [.number(1e100), .missing, .number(unique[0])]
                let weights: [Cell] = unique.map { .number(Double(counts[$0]!)) } + [.number(0), .number(1), .number(0)]
                let columns = [Column(id: "C1", name: "X", kind: .numeric, values: values),
                               Column(id: "C2", name: "Y", kind: .numeric, values: values),
                               Column(id: "C3", name: "Frequency", kind: .numeric, values: weights)]
                let sheet = Worksheet(id: 0, name: "Weighted", rowCount: values.count, columns: columns)
                let book = Workbook(name: "Weighted", sheets: [sheet])
                let weighted = try SessionCommands.execute("MARGPLOT C2 * C1;\nFREQUENCY C3.", workbook: book, sheetID: 0)
                XCTAssertNil(weighted.issue, "Weighted case \(index + 1)")
                let result = try XCTUnwrap(weighted.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
                for bins in [result.x.bins, result.y.bins] {
                    XCTAssertEqual(bins.map(\.count), reference.frequencies, "Weighted case \(index + 1)")
                    let edges = try [XCTUnwrap(bins.first).lower] + bins.map(\.upper)
                    XCTAssertEqual(edges.count, reference.edges.count, "Weighted case \(index + 1)")
                    for (actual, expected) in zip(edges, reference.edges) {
                        XCTAssertEqual(actual, expected, accuracy: max(abs(actual), abs(expected)) * 1e-13 + 1e-30,
                                       "Weighted case \(index + 1)")
                    }
                }
            }
            if index == 0 {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
                defer { try? FileManager.default.removeItem(at: url) }
                try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: url)
                let reopened = try WorkbookReading.openProject(url)
                let restored = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
                XCTAssertEqual(restored.x.bins.map(\.count), reference.frequencies)
                XCTAssertEqual(restored.y.bins.map(\.count), other.frequencies)
                XCTAssertEqual(restored.x.bins.map(\.lower), plot.x.bins.map(\.lower))
                XCTAssertEqual(restored.x.bins.map(\.upper), plot.x.bins.map(\.upper))
                XCTAssertEqual(restored.y.bins.map(\.lower), plot.y.bins.map(\.lower))
                XCTAssertEqual(restored.y.bins.map(\.upper), plot.y.bins.map(\.upper))
                XCTAssertEqual(reopened.workbook.sheets.first?.columns.first?.sampleNumbers.compactMap { $0 }, reference.observations)
            }
        }
        XCTAssertGreaterThan(distinctPairs, 70)
        XCTAssertGreaterThan(weightedCases, 50)
    }

    func testAxisLabelsReadTextColumnsAndPreserveSources() throws {
        let sheet = Worksheet(id: 0, name: "Axes", rowCount: 3, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: [.number(1), .number(2), .number(3)]),
            Column(id: "C2", name: "Y", kind: .numeric, values: [.number(2), .number(4), .number(6)]),
            Column(id: "C3", name: "Size", kind: .numeric, values: [.number(1), .number(2), .number(3)]),
            Column(id: "C4", name: "X source", kind: .text, values: [.text("Time"), .missing, .missing]),
            Column(id: "C5", name: "Y source", kind: .text, values: [.text("Weight"), .missing, .missing]),
            Column(id: "C6", name: "Many", kind: .text, values: [.text("A"), .text("B"), .missing]),
            Column(id: "C7", name: "Empty", kind: .text, values: [.missing, .missing, .missing])
        ])
        let book = Workbook(name: "Axes", sheets: [sheet])
        for verb in ["MARGPLOT", "PLOT", "BUBBLEPLOT"] {
            let size = verb == "BUBBLEPLOT" ? ";\nBSIZE C3" : ""
            let command = "\(verb) C2 * C1" + size + ";\nAXLABEL 1 C4;\nAXLABEL 2 C5."
            let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(output.issue, verb)
            let run = try XCTUnwrap(output.reports.first)
            let table = try XCTUnwrap(run.minitabTables?.first { $0.section == "MARGPLOT · Наблюдения" })
            XCTAssertEqual(Array(table.headers.prefix(2)), ["Time", "Weight"], verb)
            XCTAssertTrue(run.minitabSourceColumns?.contains("C4") == true, verb)
            XCTAssertTrue(run.minitabSourceColumns?.contains("C5") == true, verb)
            let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(native).write(to: url)
            let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
            XCTAssertEqual(restored.minitabSourceColumns, run.minitabSourceColumns, verb)
            XCTAssertEqual(restored.minitabTables?.first { $0.section == "MARGPLOT · Наблюдения" }?.headers, table.headers, verb)
            for invalid in ["C1", "C6", "C7", "C99"] {
                let result = try SessionCommands.execute("\(verb) C2 * C1" + size + ";\nAXLABEL 1 " + invalid + ".", workbook: book, sheetID: 0)
                XCTAssertNotNil(result.issue, "\(verb) \(invalid)")
            }
            let replaced = try SessionCommands.execute("\(verb) C2 * C1" + size + ";\nAXLABEL 1 C4;\nAXLABEL 1 C5;\nAXLABEL 2 C4;\nAXLABEL 2 \"C4\".", workbook: book, sheetID: 0)
            XCTAssertNil(replaced.issue, verb)
            XCTAssertFalse(replaced.reports.first?.minitabSourceColumns?.contains("C4") ?? true, verb)
            XCTAssertEqual(replaced.reports.first?.minitabSourceColumns?.filter { $0 == "C5" }.count, 1, verb)
        }
    }

    func testReferenceColumnsAreRecordedAsSourcesAndTextIsRejected() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Ref,Text\n1,2,2,1.5,a\n2,4,3,2.5,b\n3,6,4,3.5,c".utf8), name: "References")
        for verb in ["MARGPLOT", "PLOT", "BUBBLEPLOT"] {
            let size = verb == "BUBBLEPLOT" ? ";\nBSIZE C3" : ""
            let output = try SessionCommands.execute("\(verb) C2 * C1" + size + ";\nREFERENCE 1 C4.", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue, verb)
            let report = try XCTUnwrap(output.reports.first)
            XCTAssertTrue(report.minitabSourceColumns?.contains("C4") == true, verb)
            let project = SigmaProject(workbook: book, runs: [report])
            let native = try SigmaProject.decode(project.encode())
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            XCTAssertTrue(try WorkbookReading.openProject(file).runs.first?.minitabSourceColumns?.contains("C4") == true, verb)
            let invalid = try SessionCommands.execute("\(verb) C2 * C1" + size + ";\nREFERENCE 1 C5.", workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue, verb)
        }
        let repeated = try SessionCommands.execute("MARGPLOT C2 * C1;\nREFERENCE 1 C4;\nREFERENCE 2 C4.", workbook: book, sheetID: 0)
        XCTAssertEqual(repeated.reports.first?.minitabSourceColumns?.filter { $0 == "C4" }.count, 1)
        let dates = Column(id: "C3", name: "Dates", kind: .dateSerial, values: [.number(46000), .number(46001)], dateDisplay: .date)
        let sheet = Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [book.sheets[0].columns[0], book.sheets[0].columns[1], dates])
        let datedBook = Workbook(name: "Dates", sheets: [sheet])
        let dated = try SessionCommands.execute("MARGPLOT C2 * C1;\nREFERENCE 1 C3.", workbook: datedBook, sheetID: 0)
        XCTAssertNil(dated.issue)
        XCTAssertEqual(dated.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:))?.x.references, [46000, 46001])
        let absent = try SessionCommands.execute("MARGPLOT C2 * C1;\nREFERENCE 1 C99.", workbook: book, sheetID: 0)
        XCTAssertNotNil(absent.issue)
    }

    func testMajorTickCountCommandsAndProjectRoundTrips() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30\n".utf8), name: "Major")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 0;\nMAX 20;\nNMAJOR 3;\nNMINOR 2;\nMGRID 1;\nSCALE 2;\nNMAJOR 4."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(run.minitabTables?.first(where: { $0.section == "MARGPLOT · Число основных делений" })?.rows, [[.number(3), .number(4)]])
        XCTAssertEqual(plot.x.majorTickCount, 3)
        XCTAssertEqual(plot.y.majorTickCount, 4)
        XCTAssertEqual(plot.x.minorTickCount, 2)
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(reopened.x.majorTickCount, 3)
        XCTAssertEqual(reopened.y.majorTickCount, 4)
        XCTAssertEqual(reopened.x.minorTickCount, 2)
        for suffix in ["NMAJOR 3", "SCALE 1; NMAJOR 1", "SCALE 1; NMAJOR 2.5", "SCALE 1; NMAJOR 3; NMAJOR 4", "SCALE 1; NMAJOR 3; TICK 0 1", "SCALE 1; TICK 0 1; NMAJOR 3"] {
            let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\n" + suffix + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(invalid.issue, suffix)
        }
        let scatter = try SessionCommands.execute("PLOT C2 * C1;\nSCALE 1;\nNMAJOR 3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(scatter.issue)
        XCTAssertEqual(scatter.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:))?.x.majorTickCount, 3)
    }

    func testAutomaticHistogramKeepsSmallSpreadAtLargeOffset() throws {
        for (base, step) in [(1e15, 1.0), (-1e15, 1.0), (1e-100, 1e-110)] {
            let values = [base, base + step, base + 2 * step]
            let input = "X,Y\n" + values.enumerated().map { "\($0.offset + 1),\($0.element)" }.joined(separator: "\n")
            let book = try DelimitedWorkbook.read(Data(input.utf8), name: "Precision")
            let output = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(plot.points.map(\.y), values)
            XCTAssertEqual(plot.y.bins.reduce(0) { $0 + $1.count }, 3)
            XCTAssertLessThanOrEqual(plot.y.domain.upperBound - plot.y.domain.lowerBound, 20 * (values[2] - values[0]))
            let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
            let reopened = try XCTUnwrap(native.runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(reopened.y.domain, plot.y.domain)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            let mpx = try XCTUnwrap(WorkbookReading.openProject(file).runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(mpx.y.domain, plot.y.domain)
            XCTAssertEqual(mpx.y.bins, plot.y.bins)
        }
        let equal = try HistogramAnalysis.automaticHistogram([1e15, 1e15, 1e15])
        XCTAssertEqual(equal.reduce(0) { $0 + $1.count }, 3)
        XCTAssertTrue(equal.allSatisfy { $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper })
    }

    func testAutomaticHistogramContainsExtremeValuesAfterDecimalRounding() throws {
        // CAPA 9039. The outside edge rounded one ULP inside the data.
        for sign in [1.0, -1.0] {
            let values = Array(repeating: [-2.7e-151, 2.8e-151, 0, 1e-152], count: 6)
                .flatMap { $0 }.map { $0 * sign }
            let bins = try HistogramAnalysis.automaticHistogram(values)
            XCTAssertLessThanOrEqual(try XCTUnwrap(bins.first).lower, try XCTUnwrap(values.min()))
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(bins.last).upper, try XCTUnwrap(values.max()))
            XCTAssertEqual(bins.reduce(0) { $0 + $1.count }, values.count)
        }
    }

    func testHistogramBoundariesRemainDistinctAtLargeOffset() throws {
        let base = 1e15
        let values: [Double?] = [base, base + 0.5, base + 1, base + 1.5, base + 2]
        let edges = [base, base + 1, base + 2]
        let bins = try Statistics.histogram(values, cutpoints: edges)
        XCTAssertEqual(bins.map(\.count), [2, 3])
        XCTAssertThrowsError(try Statistics.histogram([base + 2.5], cutpoints: edges))
        let decimal = try Statistics.histogram([(0.3).nextDown], cutpoints: [0.0, 0.3, 0.6])
        XCTAssertEqual(decimal.map(\.count), [0, 1])
    }

    func testHighAxisDisplaySurvivesProjectAndRejectsInvalidInput() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,100\n10,200\n20,300".utf8), name: "Axes")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nTICK 0 10 20;\nNMINOR 3;\nHDISPLAY 0 1 1 1;\nSCALE 2;\nHDISPLAY 1 0 1 0."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.highDisplay, .init(line: false, majorTicks: true, majorLabels: true, minorTicks: true))
        XCTAssertEqual(plot.y.highDisplay, .init(line: true, majorTicks: false, majorLabels: true, minorTicks: false))
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(native).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let restored = try XCTUnwrap(reopened.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(restored.x.highDisplay, plot.x.highDisplay)
        XCTAssertEqual(restored.y.highDisplay, plot.y.highDisplay)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
        let legacy = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: book.sheets[0].id)
        let legacyPlot = try XCTUnwrap(legacy.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(legacyPlot.x.highDisplay, .init(line: true, majorTicks: false, majorLabels: false, minorTicks: false))
        for suffix in ["HDISPLAY 1 1 1 1", "SCALE 1; HDISPLAY 1 1 1", "SCALE 1; HDISPLAY 1 1 1 2", "SCALE 1; HDISPLAY 1 1 1 0; HDISPLAY 1 1 1 1", "SCALE 1; TICK 0:1000; NMINOR 33; HDISPLAY 1 1 1 1"] {
            let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\n" + suffix.replacingOccurrences(of: "; ", with: ";\n") + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(invalid.issue, suffix)
            XCTAssertTrue(invalid.reports.isEmpty)
            XCTAssertEqual(invalid.workbook, book)
        }
    }

    func testLowAxisDisplaySurvivesProjectAndRejectsInvalidInput() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,100\n10,200\n20,300".utf8), name: "Axes")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nTICK 0 10 20;\nNMINOR 3;\nLDISPLAY 1 0 0 1;\nSCALE 2;\nLDISPLAY 0 1 1 0."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.lowDisplay, .init(line: true, majorTicks: false, majorLabels: false, minorTicks: true))
        XCTAssertEqual(plot.y.lowDisplay, .init(line: false, majorTicks: true, majorLabels: true, minorTicks: false))
        let project = SigmaProject(workbook: book, runs: [run])
        let native = try SigmaProject.decode(project.encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(native).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let restored = try XCTUnwrap(reopened.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(restored.x.lowDisplay, plot.x.lowDisplay)
        XCTAssertEqual(restored.y.lowDisplay, plot.y.lowDisplay)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
        let legacy = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: book.sheets[0].id)
        let legacyPlot = try XCTUnwrap(legacy.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(legacyPlot.x.lowDisplay, .init(line: true, majorTicks: true, majorLabels: true, minorTicks: false))
        XCTAssertEqual(legacyPlot.points.map(\.x), plot.points.map(\.x))
        for suffix in ["LDISPLAY 1 1 1 1", "SCALE 1; LDISPLAY 1 1 1", "SCALE 1; LDISPLAY 1 1 1 2", "SCALE 1; LDISPLAY 1 1 1 0; LDISPLAY 1 1 1 1", "SCALE 1; TICK 0:1000; NMINOR 33; LDISPLAY 1 1 1 1"] {
            let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\n" + suffix.replacingOccurrences(of: "; ", with: ";\n") + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(invalid.issue, suffix)
            XCTAssertTrue(invalid.reports.isEmpty)
            XCTAssertEqual(invalid.workbook, book)
        }
    }

    func testMinorTickCountsSurviveNativeAndMPXAndRejectInvalidCommands() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30\n".utf8), name: "Minor")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nTICK 0 10 20;\nNMINOR 3;\nMGRID 1;\nSCALE 2;\nTICK 10 20 30;\nNMINOR 0;\nMGRID 2."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.minorTickCount, 3)
        XCTAssertEqual(plot.y.minorTickCount, 0)
        XCTAssertTrue(plot.x.minorGrid)
        XCTAssertTrue(plot.y.minorGrid)
        let project = SigmaProject(workbook: book, runs: [run])
        let native = try SigmaProject.decode(project.encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(native).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let restored = try XCTUnwrap(reopened.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(restored.x.minorTickCount, 3)
        XCTAssertEqual(restored.y.minorTickCount, 0)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
        let dense = try SessionCommands.execute("MARGPLOT C2 * C1;\nSCALE 1;\nTICK 0:1000;\nNMINOR 33.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(dense.issue)
        for suffix in ["NMINOR 2", "SCALE 1; NMINOR -1", "SCALE 1; NMINOR 1.5", "SCALE 1; NMINOR 1; NMINOR 2", "SCALE 1; TICK 0:1000; NMINOR 33; MGRID 1"] {
            let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\n" + suffix.replacingOccurrences(of: "; ", with: ";\n") + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(invalid.issue, suffix)
            if suffix.contains("1000") { XCTAssertTrue(invalid.issue?.contains("Слишком много дополнительных отметок или линий сетки") == true) }
            XCTAssertTrue(invalid.reports.isEmpty)
            XCTAssertEqual(invalid.workbook, book)
        }
        let legacy = try SessionCommands.execute("MARGPLOT C2 * C1;\nMGRID 1.", workbook: book, sheetID: book.sheets[0].id)
        let legacyPlot = try XCTUnwrap(legacy.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertNil(legacyPlot.x.minorTickCount)
        let scatter = try SessionCommands.execute("PLOT C2 * C1;\nSCALE 1;\nNMINOR 2;\nMGRID 1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(scatter.issue)
        let scatterPlot = try XCTUnwrap(scatter.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(scatterPlot.x.minorTickCount, 2)
        XCTAssertTrue(scatterPlot.x.minorGrid)
    }

    func testExplicitTicksUseRangesAndColumnsAndSurviveMPX() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Ticks\n1,4,4\n2,5,5\n3,6,6\n".utf8), name: "Ticks")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 0;\nMAX 4;\nTICK 0:4/2;\nSCALE 2;\nMIN 4;\nMAX 6;\nTICK C3."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.first(where: { $0.section == "MARGPLOT · Деления X" })?.rows, [[.number(0)], [.number(2)], [.number(4)]])
        XCTAssertEqual(tables.first(where: { $0.section == "MARGPLOT · Деления Y" })?.rows, [[.number(4)], [.number(5)], [.number(6)]])
        XCTAssertTrue(run.minitabSourceColumns?.contains("C3") == true)
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        XCTAssertEqual(restored.minitabTables, run.minitabTables)
        XCTAssertNoThrow(try ResultOutputExport.prepare(restored, source: .current))
        for suffix in ["TICK 1", "SCALE 1; TICK 1; TICK 2", "SCALE 1; TICK 1; NMAJOR 3"] {
            let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\n" + suffix + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(invalid.issue, suffix)
        }
    }

    func testExplicitScaleBoundsSurviveProjectRoundTrips() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Data")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 1.5;\nMAX 4;\nSCALE 2;\nMIN 3;\nMAX 5.5."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.domain, 1.5...4)
        XCTAssertEqual(plot.y.domain, 3...5.5)
        XCTAssertEqual(plot.points.count, 3)
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let restored = try XCTUnwrap(reopened.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(restored.x.domain, plot.x.domain)
        XCTAssertEqual(restored.y.domain, plot.y.domain)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
        for bad in ["SCALE 1; MIN 4; MAX 3", "MIN 1", "SCALE 1; MIN 0; MIN 1"] {
            let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\n" + bad + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(invalid.issue, bad)
        }
    }

    func testMarginalAcceptsSubtitlesAndFootnotes() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Data")
        let command = "MARGPLOT C2 * C1;\nSUBTITLE \"Первая\";\nSUBTITLE \"Вторая\";\nFOOTNOTE \"Примечание\"."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.subtitles, ["Первая", "Вторая"])
        XCTAssertEqual(plot.footnotes, ["Примечание"])
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let restored = try XCTUnwrap(reopened.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(restored.subtitles, plot.subtitles)
        XCTAssertEqual(restored.footnotes, plot.footnotes)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
    }

    func testHistogramLabelsSurviveNativeAndMPXRoundTrips() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Weight\n1,2,1\n2,3,3\n3,4,2\n4,5,1\n".utf8), name: "Data")
        let output = try SessionCommands.execute("MARGPLOT C2 * C1;\nHLABEL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertTrue(plot.showsHistogramLabels)
        let baseline = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: book.sheets[0].id)
        let defaultPlot = try XCTUnwrap(baseline.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertFalse(defaultPlot.showsHistogramLabels)
        XCTAssertEqual(plot.x.bins, defaultPlot.x.bins)
        XCTAssertEqual(plot.y.bins, defaultPlot.y.bins)
        let weighted = try SessionCommands.execute("MARGPLOT C2 * C1;\nFREQUENCY C3;\nHLABEL.", workbook: book, sheetID: book.sheets[0].id)
        let weightedPlot = try XCTUnwrap(weighted.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertTrue(weightedPlot.showsHistogramLabels)
        XCTAssertEqual(weightedPlot.x.bins.reduce(0) { $0 + $1.count }, 7)
        XCTAssertEqual(weightedPlot.y.bins.reduce(0) { $0 + $1.count }, 7)
        let invalid = try SessionCommands.execute("PLOT C2 * C1;\nHLABEL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNotNil(invalid.issue)
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        XCTAssertTrue(try XCTUnwrap(native.runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:))).showsHistogramLabels)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertTrue(try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:))).showsHistogramLabels)
        XCTAssertNoThrow(try ResultOutputExport.prepare(XCTUnwrap(reopened.runs.first), source: .current))
    }

    func testDateAxisPreservesLabelsAndReferenceLines() throws {
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(46_000), .number(46_001)], dateDisplay: .date)
        let response = Column(id: "C2", name: "Value", kind: .numeric, values: [.number(3), .number(4)])
        let book = Workbook(name: "Marginal", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 2, columns: [dates, response])])
        let output = try SessionCommands.execute("MARGPLOT C2 * C1;\nAXLABEL 1 \"Sampling date\";\nREFERENCE 1 45999;\nMGRID 2;\nNOGRID 2.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init))
        XCTAssertEqual(plot.x.name, "Sampling date")
        XCTAssertEqual(plot.x.dateDisplay, .date)
        XCTAssertEqual(plot.x.references, [45_999])
        XCTAssertTrue(plot.x.domain.contains(45_999))
        XCTAssertFalse(plot.y.grid)
        XCTAssertTrue(plot.y.minorGrid)
        let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\nOPTION 4.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testScatterplotMultiplePairsKeepsMissingRowsAlignedAndReopens() throws {
        let first = Column(id: "C1", name: "Time", kind: .dateSerial,
                           values: [.number(46000), .number(46001), .number(46003)], dateDisplay: .date)
        let second = Column(id: "C2", name: "After", kind: .numeric, values: [.number(5), .missing, .number(2)])
        let third = Column(id: "C3", name: "Before", kind: .numeric, values: [.number(4), .number(8), .number(7)])
        let book = Workbook(name: "Scatter", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [first, second, third])])
        let output = try SessionCommands.execute("PLOT (C2 C3)*C1 C1*C3;\nSYMBOL;\nWTITLE 'Observations'.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.map(\.inputs), [["After", "Time"], ["Before", "Time"], ["Time", "Before"]])
        XCTAssertEqual(output.reports.map(\.minitabSourceColumns), [["C2", "C1"], ["C3", "C1"], ["C1", "C3"]])
        XCTAssertEqual(output.reports.map(\.title), Array(repeating: "Observations", count: 3))
        let project = SigmaProject(workbook: book, runs: output.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertEqual(plot.margins, .none)
        XCTAssertEqual(plot.points.map(\.x), [46000, 46003])
        XCTAssertEqual(plot.points.map(\.y), [5, 2])
        XCTAssertEqual(plot.x.dateDisplay, .date)
        XCTAssertTrue(plot.x.bins.isEmpty)
        XCTAssertTrue(plot.y.bins.isEmpty)
        let invalid = try SessionCommands.execute("PLOT C2*.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testScatterGroupsKeepSymbolsAndWeightedRegressionSeparate() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Type,Weight\n1,2,A,1\n3,6,A,1\n5,0,A,0\n2,5,B,2\n3,3,B,1\n3,8,B,3\n4,*,B,1".utf8), name: "Groups")
        let output = try SessionCommands.execute("PLOT C2*C1;\nSYMBOL C3;\nREGRESS C3;\nFREQUENCY C4.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(report.minitabSourceColumns, ["C2", "C1", "C3", "C4"])
        let plot = try XCTUnwrap(report.minitabTables.flatMap(MarginalPlot.init))
        XCTAssertEqual(plot.groupLabels, ["A", "B"])
        XCTAssertEqual(plot.points.map(\.group), [0, 0, 1, 1, 1])
        XCTAssertEqual(plot.regressionLines.map(\.group), [0, 1])
        XCTAssertEqual(plot.regressionLines.map(\.xEnd), [3, 3])
        XCTAssertEqual(plot.regressionLines[0].yEnd, 6, accuracy: 1e-12)
        XCTAssertEqual(plot.regressionLines[1].yStart, 5, accuracy: 1e-12)
        XCTAssertEqual(plot.regressionLines[1].yEnd, 6.75, accuracy: 1e-12)
        XCTAssertTrue(plot.showsSymbols)
        let onlyLine = try SessionCommands.execute("PLOT C2*C1;\nREGRESS.", workbook: book, sheetID: 0)
        let restored = try XCTUnwrap(onlyLine.reports.first?.minitabTables.flatMap(MarginalPlot.init))
        XCTAssertFalse(restored.showsSymbols)
        XCTAssertEqual(restored.regressionLines.count, 1)
    }

    func testWeightedCompletePairsAndAxisChoicesRoundTrip() throws {
        let workbook = try DelimitedWorkbook.read(Data("Time,Recovery,Count\n1,5,2\n2,4,3\n3,*,1\n4,2,0\n5,1,1".utf8), name: "Marginal")
        let command = """
        MARGPLOT C2 * C1;
          FREQUENCY C3;
          OPTION 1.
        MARGPLOT C2 * C1;
          OPTION 2;
          MARGIN 1;
          EXCLUDE;
          ROWS 1.
        MARGPLOT C2 * C1;
          OPTION 3;
          MARGIN 2.
        """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.count, 3)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let plots = restored.runs.compactMap { $0.minitabTables.flatMap(MarginalPlot.init) }
        XCTAssertEqual(plots.count, 3)
        let histogram = try XCTUnwrap(plots.first)
        XCTAssertEqual(histogram.x.name, "Time")
        XCTAssertEqual(histogram.y.name, "Recovery")
        XCTAssertEqual(histogram.points.map(\.x), [1, 2, 5])
        XCTAssertEqual(histogram.points.map(\.y), [5, 4, 1])
        XCTAssertEqual(histogram.points.map(\.count), [2, 3, 1])
        XCTAssertEqual(histogram.x.bins.reduce(0) { $0 + $1.count }, 6)
        XCTAssertEqual(histogram.y.bins.reduce(0) { $0 + $1.count }, 6)
        let box = try XCTUnwrap(plots.dropFirst().first)
        XCTAssertEqual(box.x.box?.median, 4)
        XCTAssertNil(box.y.box)
        let dots = try XCTUnwrap(plots.last)
        XCTAssertTrue(dots.x.bins.isEmpty)
        XCTAssertEqual(dots.y.bins.reduce(0) { $0 + $1.count }, 4)
    }
}
