import XCTest
@testable import SigmaCore

final class MatrixCommandTests: XCTestCase {
    func testNativeScatterMatrixAndBubblesKeepSeparateRowSelections() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent("releases/20261218_D54_D58_ACCEPTANCE/D54-D58-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let tables = project.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.tables)
        let scatter = try XCTUnwrap(tables.compactMap(MarginalPlot.init(tables:)).first)
        XCTAssertEqual(scatter.observationRows, Array(1...24))
        XCTAssertEqual(scatter.points.first?.x, 1)
        XCTAssertEqual(scatter.points.first?.y, 12.1)
        XCTAssertEqual(scatter.x.ticks, [1, 1.2, 1.4, 1.6, 1.8, 2])
        let matrix = try XCTUnwrap(tables.compactMap(CorrelationMatrixPlot.init(tables:)).first)
        XCTAssertFalse(matrix.boundaryLabels)
        XCTAssertEqual(matrix.names, ["C1", "C2", "C3"])
        XCTAssertEqual(matrix.columns.map { $0.compactMap { $0 }.count }, [24, 24, 23])
        XCTAssertEqual(Array(matrix.columns[2][12...14]), [0, -1, nil])
        let bubble = try XCTUnwrap(tables.flatMap { BubblePlot.panels(in: $0) }.first?.plot)
        XCTAssertEqual(bubble.points.map(\.row), Array(1...12) + Array(16...24))
        XCTAssertEqual(bubble.points.map(\.value), bubble.points.map { Double($0.row) })
        XCTAssertEqual(bubble.x.domain, 0.94...2.06)
        XCTAssertEqual(bubble.y.domain, 10.898...12.834)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testNativeScatterPrefixRequiresAllCompletePairs() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent(
            "releases/20261218_D54_D58_ACCEPTANCE/D54-D58-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        var sheet = try XCTUnwrap(project.workbook.sheets.first)
        let raw = try XCTUnwrap(project.runs.compactMap(\.minitabGraphCommand)
            .compactMap { $0.members["commands/7/figures/8/figure.json"] }.first)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var figure = try XCTUnwrap(document["Figure"] as? [String: Any])
        var models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
        var rows = try XCTUnwrap(models[0]["Rows"] as? [String: Any])
        rows["RowCt"] = 22
        models[0]["Rows"] = rows
        figure["GraphModels"] = models
        document["Figure"] = figure
        let plot = try JSONDecoder().decode(MinitabScatterDocument.self,
                                            from: JSONSerialization.data(withJSONObject: document))
        XCTAssertNil(plot.tables(source: sheet), "Two complete pairs would disappear")
        let x = try XCTUnwrap(sheet.columns.firstIndex { $0.id == "C2" })
        sheet.columns[x].storedRowCount = 24
        sheet.columns[x].values[22] = .missing
        sheet.columns[x].values[23] = .missing
        let tables = try XCTUnwrap(plot.tables(source: sheet))
        XCTAssertEqual(MarginalPlot(tables: tables)?.observationRows, Array(1...22))
        sheet.columns[x].values[10] = .missing
        XCTAssertNil(plot.tables(source: sheet), "A missing point inside the prefix needs its own row selection")
    }

    func testNativeScatterDoesNotUseRecreatedColumn() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent(
            "releases/20261218_D54_D58_ACCEPTANCE/D54-D58-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        var sheet = try XCTUnwrap(project.workbook.sheets.first)
        let plots = project.runs.compactMap(\.minitabGraphCommand).flatMap { $0.members }.compactMap { key, data in
            key.hasSuffix("/figure.json") ? try? JSONDecoder().decode(MinitabScatterDocument.self, from: data) : nil
        }.filter { $0.tables(source: sheet) != nil }
        XCTAssertEqual(plots.count, 3)
        try sheet.moveColumns(["C1"], before: nil)
        XCTAssertTrue(plots.allSatisfy { $0.tables(source: sheet) != nil })
        let original = try XCTUnwrap(sheet.columns.last)
        try sheet.deleteColumn(id: "C1")
        try sheet.addColumn(name: original.name, kind: original.kind)
        XCTAssertEqual(sheet.columns.last?.id, "C1")
        sheet.columns[sheet.columns.count - 1].values = original.values
        XCTAssertTrue(plots.allSatisfy { $0.tables(source: sheet) == nil })
    }

    func testHistoricalScatterPanelsSurvivePreviewUpgradeAfterSheetEdit() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent(
            "releases/20261218_D54_D58_ACCEPTANCE/D54-D58-Graph-1218.MPX")
        var project = try WorkbookReading.openProject(file)
        let indices = project.runs.indices.filter { i in
            project.runs[i].minitabGraphs?.first?.tables != nil
        }
        XCTAssertEqual(indices.count, 3)
        var current = project
        for i in indices {
            current.runs[i].minitabGraphCommand?.previewVersion = 66
            current.runs[i].minitabGraphs = project.runs[i].minitabGraphs?.map { .init(title: $0.title) }
        }
        XCTAssertTrue(try SigmaProject.decode(current.encode()) == project)

        let first = try XCTUnwrap(indices.first)
        let sheet = try XCTUnwrap(project.workbook.sheets.firstIndex { $0.id == project.runs[first].worksheetID })
        try project.workbook.sheets[sheet].editCell(row: 0, columnID: "C1", text: "99")
        for i in indices {
            project.runs[i].minitabGraphCommand?.previewVersion = 63
            XCTAssertTrue(project.isOutdated(project.runs[i]))
        }
        let restored = try SigmaProject.decode(project.encode())
        for i in indices {
            XCTAssertTrue(restored.runs[i].minitabGraphs == project.runs[i].minitabGraphs,
                          project.runs[i].minitabCommandLines?.first ?? "")
            XCTAssertTrue(restored.isOutdated(restored.runs[i]))
            XCTAssertEqual(restored.runs[i].minitabGraphCommand?.previewVersion, MinitabGraphCommand.currentPreviewVersion)
        }
        XCTAssertEqual(restored.workbook, project.workbook)
        XCTAssertTrue(try SigmaProject.decode(restored.encode()) == restored)
    }

    func testMatrixPlotKeepsSeparateAxisRolesAndMissingCoordinates() throws {
        let source = Data("A,B,C\n2,9,7\n*,6,8\n4,3,9\n5,*,10".utf8)
        let book = try DelimitedWorkbook.read(source, name: "Scatter")
        let script = "MATRIXPLOT (C2-C3) * (C1 C3).\nMATRIXPLOT C1-C3;\nLL;\nBOUNDARY."
        let result = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let rectangular = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(CorrelationMatrixPlot.init))
        XCTAssertEqual(rectangular.rowVariables, 2)
        XCTAssertEqual(rectangular.names, ["B", "C", "A", "C"])
        XCTAssertEqual(rectangular.columns[2], [2, nil, 4, 5])
        let triangle = try XCTUnwrap(result.reports.last?.minitabTables.flatMap(CorrelationMatrixPlot.init))
        XCTAssertEqual(triangle.layout, .LL)
        XCTAssertTrue(triangle.boundaryLabels)
        let invalid = try SessionCommands.execute("MATRIXPLOT (C2) * (C1);\nLL.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testCorrelationScatterMatrixRestoresOriginalCoordinatesAfterExport() throws {
        let input = Data("A,B,C\n2,9,7\n*,6,8\n4,3,9\n5,*,10\n6,2,11".utf8)
        let book = try DelimitedWorkbook.read(input, name: "Scatter")
        let command = "CORRELATION C1-C3;\nNODEFAULT;\nGMPLOT;\nUR;\nRPVALUES."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        let projectFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: projectFile) }
        let native = try SigmaProject.decode(project.encode())
        try MinitabProjectWriting.encode(native).write(to: projectFile)
        let exported = try WorkbookReading.openProject(projectFile)
        for copy in [native, exported] {
            let tables = try XCTUnwrap(copy.runs.first?.minitabTables)
            let matrix = try XCTUnwrap(CorrelationMatrixPlot(tables: tables))
            XCTAssertEqual(matrix.layout, .UR)
            XCTAssertEqual(matrix.annotation, .RPVALUES)
            XCTAssertEqual(matrix.names, ["A", "B", "C"])
            XCTAssertEqual(matrix.columns, [[2, nil, 4, 5, 6], [9, 6, 3, nil, 2], [7, 8, 9, 10, 11]])
            XCTAssertTrue(matrix.summary(row: 0, column: 1)?.contains("p =") == true)
        }
    }

    func testCorrelationDecisionUsesUnroundedCrossProducts() throws {
        for (copies, a, b, reject) in [(1, 1.328684105178863, 0.6713158948211372, true),
                                       (16, 4.939029549404195, -2.939029549404195, false)] {
            for order in [[0, 1, 2, 3], [1, 3, 2, 0], [2, 0, 3, 1]] {
                let indices = Array(repeating: order, count: copies).flatMap { $0 }
                let x = [-1.0, -1, 1, 1], y = [-a, -b, b, a]
                let columns = [Column(id: "C1", name: "X", kind: .numeric, values: indices.map { .number(x[$0] * 0x1p600) }),
                               Column(id: "C2", name: "Y", kind: .numeric, values: indices.map { .number(y[$0] * 0x1p-600) })]
                let sheet = Worksheet(id: 1, name: "Data", rowCount: indices.count, columns: columns)
                let cmd = "CORRELATION C1 C2;\nNODEFAULT;\nTPCORRELATION;\nSPVALUES M1."
                let result = try SessionCommands.execute(cmd, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                let row = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows.first)
                let p = try XCTUnwrap(row[6].number)
                XCTAssertEqual(p < 0.05, reject)
                XCTAssertEqual(p, 0.05, accuracy: 1e-16)
                XCTAssertEqual(result.worksheet.matrices?[1]?[1][0], p)
            }
        }
    }

    func testCorrelationRetainsTailWhenReportedCoefficientRoundsToOne() throws {
        let d = 0x1p-35
        let x = Column(id: "C1", name: "X", kind: .numeric, values: [-1.0, -1, 1, 1].map(Cell.number))
        for sign in [-1.0, 1] {
            let y = Column(id: "C2", name: "Y", kind: .numeric, values: [-1-d, -1+d, 1-d, 1+d].map { .number(sign * $0) })
            let pair = try CorrelationAnalysis.calculate(x, y, spearman: false, quantile: 1.96, cancellation: {})
            XCTAssertEqual(pair.coefficient, sign)
            // With n = 4 the two-sided probability is 1 - |r|.
            let root = sqrt(1 + d*d)
            XCTAssertEqual(try XCTUnwrap(pair.probability) / (d*d / (root * (1 + root))), 1, accuracy: 1e-12)
        }
    }

    func testOrthogonalColumnsHaveZeroCovarianceInEitherOrder() throws {
        for unit in [1.0, 0x1p511] {
            let columns = [Column(id: "C1", name: "X", kind: .numeric, values: [-unit, -unit, unit, unit].map(Cell.number)),
                           Column(id: "C2", name: "Y", kind: .numeric, values: [-unit, unit, -unit, unit].map(Cell.number))]
            let sheet = Worksheet(id: 1, name: "Data", rowCount: 4, columns: columns)
            let cmd = "COVARIANCE C1 C2.\nCOVARIANCE C2 C1 M1."
            let result = try SessionCommands.execute(cmd, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.first?.minitabTables?.first?.rows.first?.first?.number, 0)
            let matrix = try XCTUnwrap(result.worksheet.matrices?[1])
            XCTAssertEqual(matrix[1][0], 0)
            XCTAssertEqual(matrix[0][1], 0)
            XCTAssertEqual(try XCTUnwrap(matrix[0][0]) / unit / unit, 4.0/3, accuracy: 1e-14)
        }
    }

    func testLargeOffsetsRetainAllCrossProductTerms() throws {
        let a = 0x1p52
        let x = Column(id: "C1", name: "X", kind: .numeric, values: [a, a, a+2, a+3].map(Cell.number))
        let y = Column(id: "C2", name: "Y", kind: .numeric, values: [-a, -a, -a+1, -a+1].map(Cell.number))
        let pair = try CorrelationAnalysis.calculate(x, y, spearman: false, quantile: 1.96, cancellation: {})
        XCTAssertEqual(try XCTUnwrap(pair.coefficient), 10 / sqrt(108), accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(pair.probability), 1 - 10 / sqrt(108), accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(CorrelationAnalysis.covariance(x, y, cancellation: {})), 10.0 / 12)
        let u = Column(id: "C1", name: "U", kind: .numeric, values: [a, a+1, a+3, a+3].map(Cell.number))
        let v = Column(id: "C2", name: "V", kind: .numeric, values: [-a, -a+1, -a+2, -a+3].map(Cell.number))
        let other = try CorrelationAnalysis.calculate(u, v, spearman: false, quantile: 1.96, cancellation: {})
        XCTAssertEqual(try XCTUnwrap(other.probability), 0.05327073759374257, accuracy: 1e-14)
    }

    func testCovarianceRetainsProductsOfReciprocalScales() throws {
        for a in [0x1p537, 0x1p600, 0x1p1023] {
            let x = Column(id: "C1", name: "X", kind: .numeric, values: [-a, a, 0].map(Cell.number))
            let y = Column(id: "C2", name: "Y", kind: .numeric, values: [1/a, 0, a].map(Cell.number))
            let pair = try SessionCommands.execute("COVARIANCE C1 C2.",
                workbook: Workbook(name: "Data", sheets: [Worksheet(id: 1, name: "Data", rowCount: 3, columns: [x, y])]), sheetID: 1)
            XCTAssertNil(pair.issue)
            XCTAssertEqual(pair.reports.first?.minitabTables?.first?.rows.first?.first?.number, -0.5)
        }
    }

    func testSmallSampleTailsSurviveSquaringTinyResiduals() throws {
        func p(_ x: [Double], _ y: [Double]) throws -> Double {
            let a = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
            let b = Column(id: "C2", name: "Y", kind: .numeric, values: y.map(Cell.number))
            return try XCTUnwrap(CorrelationAnalysis.calculate(a, b, spearman: false, quantile: 1.96, cancellation: {}).probability)
        }
        let d = 0x1p-600
        XCTAssertEqual(try p([-1, 0, 1], [-1, d, 1]) / d, 2 / (.pi * sqrt(3)), accuracy: 1e-12)
        let h = 0x1p-520
        XCTAssertEqual(try p([-1, 0, 0, 1], [-1, h, -h, 1]), 0x1p-1041, accuracy: Double.leastNonzeroMagnitude)
        XCTAssertEqual(try p([0, 0, 1, 1], [0, 0x1p-538, 1, 1]), 0)
        let a = 0x1p52
        for multiplier in [0.5, 2.5] {
            let tiny = multiplier * 0x1p-510
            let expected = (sqrt(3) / .pi * multiplier) * 0x1p-1022
            XCTAssertEqual(try p([a, a, a+1], [0, tiny, 0x1p512]), expected, accuracy: 3 * Double.leastNonzeroMagnitude)
        }
    }

    func testCorrelationRanksCompletePairsAndStoresInference() throws {
        let source = """
            A,B,Constant
            45,23,1
            78,25,1
            24,25,1
            51,25,1
            13,34,1
            13,30,1
            100,*,1
            *,100,1
            """
        let book = try DelimitedWorkbook.read(Data(source.utf8), name: "Correlation")
        let script = "CORRELATION C1-C3;\nSPEARMAN;\nNODEFAULT;\nTPCORRELATION;\nSCORRELATION M1;\nSPVALUES M2;\nSCIS M3 M4."
        let result = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let rows = try XCTUnwrap(report.minitabTables?.first?.rows)
        XCTAssertEqual(rows[0][2], .number(6))
        XCTAssertEqual(try XCTUnwrap(rows[0][3].number), -0.678, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(rows[0][6].number), 0.139, accuracy: 0.0005)
        XCTAssertEqual(rows[1][3], .missing)
        XCTAssertEqual(rows[2][6], .missing)
        let matrices = try XCTUnwrap(result.worksheet.matrices)
        for (id, column) in [(1, 3), (2, 6), (3, 4), (4, 5)] {
            XCTAssertEqual(matrices[id]?[1][0], rows[0][column].number)
            XCTAssertEqual(matrices[id]?[0][1], rows[0][column].number)
        }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertFalse(project.isOutdated(report))
        let mpx = try MinitabProjectWriting.encode(project)
        let reopened = try WorkbookReading.readMinitab(mpx, isProject: true)
        XCTAssertEqual(reopened.sheets[0].matrices, matrices)
    }

    func testCovarianceUsesPairwiseRowsAndStoresSymmetricMatrix() throws {
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: [.number(1e12 + 1), .number(1e12 + 2), .number(1e12 + 3), .missing]),
            Column(id: "C2", name: "B", kind: .numeric, values: [.number(2), .number(4), .missing, .number(8)]),
            Column(id: "C3", name: "C", kind: .numeric, values: [.missing, .number(9), .number(7), .missing])
        ]
        let book = Workbook(name: "Data", sheets: [Worksheet(id: 0, name: "Data", rowCount: 4, columns: columns)])
        let result = try SessionCommands.execute("COVARIANCE C1 C2.\nCOVARIANCE C1-C3.\nCOVARIANCE C1-C3 M1.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        XCTAssertEqual(result.reports.first?.minitabTables?.first?.rows, [[.number(1)]])
        let matrix = result.worksheet.matrices?[1]
        let values = try XCTUnwrap(matrix)
        XCTAssertEqual(values[0], [1, 1, -1])
        XCTAssertEqual(values[2], [-1, nil, 2])
        XCTAssertEqual(values[1][0], 1)
        XCTAssertEqual(try XCTUnwrap(values[1][1]), 28.0 / 3, accuracy: 1e-12)
        XCTAssertNil(values[1][2])
        XCTAssertEqual(result.reports.last?.minitabTables?.first?.rows.last, [.text("C"), .number(-1), .missing, .number(2)])

        let restored = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        XCTAssertEqual(restored.workbook.sheets[0].matrices?[1], matrix)
        let mpx = try MinitabProjectWriting.encode(restored)
        XCTAssertEqual(try WorkbookReading.readMinitab(mpx, isProject: true).sheets[0].matrices?[1], matrix)
        let invalid = try SessionCommands.execute("COVARIANCE C1 C1 M2.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.worksheet.storedMatrixIDs.isEmpty)
    }

    func testInfoListsWorksheetObjectsAndRestrictsSelectedColumns() throws {
        let book = try DelimitedWorkbook.read(Data("A,Label\n1,a\n*,b\n3,c\n".utf8), name: "Data")
        let setup = try SessionCommands.execute("LET K1 = 2\nFORMULA C3=C1*K1\nCFMANUALLY\nCOPY C1 M1.", workbook: book, sheetID: 0)
        XCTAssertNil(setup.issue)
        let result = try SessionCommands.execute("INFO.\nINFO 'Label' C1.", workbook: setup.workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, setup.workbook)
        let all = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(all.map(\.rows.count), [3, 1, 1])
        XCTAssertEqual(Array(all[0].rows[0][3...4]), [.number(3), .number(1)])
        XCTAssertEqual(all[0].rows[2].last, .text("Ручной"))
        XCTAssertEqual(all[1].rows[0].last, .number(2))
        XCTAssertEqual(Array(all[2].rows[0].suffix(2)), [.number(3), .number(1)])
        let filtered = try XCTUnwrap(result.reports.last?.minitabTables)
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].rows.map { $0[1] }, [.text("C2"), .text("C1")])
        XCTAssertEqual(filtered[0].rows[0][0], .text("T"))
        let bad = try SessionCommands.execute("INFO C1 M1.", workbook: setup.workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertTrue(bad.reports.isEmpty)
    }

    func testEraseMixedVariablesIsAtomicAndProtectsSurvivingFormulas() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,Keep\n1,2,3\n".utf8), name: "Erase")
        let setup = try SessionCommands.execute("LET K1 = 2\nLET K2 = 3\nFORMULA C4 = C2 * K1\nREAD 1 1 M1\n7\nEND\nNAME M1 'Weights'.", workbook: book, sheetID: 0)
        XCTAssertNil(setup.issue)
        for command in ["ERASE C1 K1.", "ERASE C1 'Absent'.", "ERASE M1 C2."] {
            let failed = try SessionCommands.execute(command, workbook: setup.workbook, sheetID: 0)
            XCTAssertNotNil(failed.issue)
            XCTAssertEqual(failed.workbook, setup.workbook)
        }
        let run = try SessionCommands.execute("ERAS C2-C1 C4 K1-K2 'Weights'.", workbook: setup.workbook, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.displayVariables.map(\.id), ["C3"])
        XCTAssertEqual(run.worksheet.columns.first?.values, [.number(3)])
        XCTAssertNil(run.worksheet.formulas)
        XCTAssertNil(run.worksheet.matrixName(1))
    }

    func testNumericFormatCommandPreservesDataAndRoundTrips() throws {
        let columns = ["Revenue", "Cost"].enumerated().map { index, name in
            Column(id: "C" + String(index + 1), name: name, kind: .numeric, values: [.number(-1.125), .missing])
        }
        let book = Workbook(name: "Formats", sheets: [.init(id: 0, name: "Data", rowCount: 2, columns: columns)])
        let fixed = try SessionCommands.execute("FNUM C1-C2;\nFIXED 1.", workbook: book, sheetID: 0)
        XCTAssertNil(fixed.issue)
        XCTAssertEqual(fixed.worksheet.columns.compactMap(\.fixedDecimalPlaces), [1, 1])
        let notation = try SessionCommands.execute("FNUM C1;\nPERCENTAGE 2.\nFNUM C2;\nEXPONENTIAL 2.", workbook: fixed.workbook, sheetID: 0)
        XCTAssertNil(notation.issue)
        let nativeColumn = try MinitabWorksheetWriting.variable(notation.worksheet.columns[1], number: 2, type: 3)
        let body = try XCTUnwrap(nativeColumn["WorksheetVarBody"] as? [String: Any])
        let format = try XCTUnwrap(body["Format"] as? [String: Any])
        let detail = try XCTUnwrap(format["Value"] as? [String: Any])
        XCTAssertEqual(detail["Numeric"] as? Int, 1)
        XCTAssertEqual(detail["Subtype"] as? Int, 2)
        for project in [true, false] {
            let bytes = project ? try MinitabProjectWriting.encode(SigmaProject(workbook: notation.workbook)) : try MinitabWorksheetWriting.encode(notation.worksheet)
            let sheet = try WorkbookReading.readMinitab(bytes, isProject: project).sheets[0]
            XCTAssertEqual(sheet.columns.map(\.numericNotation), [.percentage, .exponential])
            XCTAssertEqual(sheet.columns[0].displayText(for: .number(0.12)), 0.12.formatted(.percent.precision(.fractionLength(2))))
            let separator = Locale.current.decimalSeparator ?? "."
            XCTAssertEqual(sheet.columns[1].displayText(for: .number(0.12)), "1" + separator + "20E-01")
            XCTAssertEqual(sheet.columns.map(\.values), columns.map(\.values))
        }
        let money = try SessionCommands.execute("FNUMERIC 'Cost';\nCURRENCY 30;\nSYMBOL \"€\";\nNEGATIVE 2.", workbook: fixed.workbook, sheetID: 0)
        XCTAssertNil(money.issue)
        let saved = try SigmaProject.decode(SigmaProject(workbook: money.workbook).encode())
        let decoded = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(saved), isProject: true)
        let cost = decoded.sheets[0].columns[1]
        XCTAssertEqual(cost.values, columns[1].values)
        XCTAssertEqual(cost.currencyFormat?.decimals, 30)
        XCTAssertEqual(cost.currencyFormat?.symbol, "€")
        XCTAssertTrue(cost.displayText(for: .number(-1.125)).hasPrefix("("))
        let auto = try SessionCommands.execute("FNUM C1-C2;\nAUTO.", workbook: decoded, sheetID: 0)
        XCTAssertNil(auto.issue)
        XCTAssertTrue(auto.worksheet.columns.allSatisfy { $0.currencyFormat == nil && $0.fixedDecimalPlaces == nil })
        let invalid = try SessionCommands.execute("FNUM C1-C2;\nCURRENCY 31.", workbook: money.workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, money.workbook)
    }

    func testUnstackGroupsWithMissingValuesAndConstants() throws {
        let data = Column(id: "C2", name: "Data", kind: .numeric, values: [.number(1),.number(2),.number(3),.missing,.number(5),.number(6)])
        let key = Column(id: "C1", name: "Group", kind: .text, values: [.missing,.text("A"),.missing,.text("B"),.text("A"),.text("B")])
        let book = Workbook(name: "Data", sheets: [Worksheet(id: 0, name: "Input", rowCount: 6, columns: [key,data])])
        let run = try SessionCommands.execute("UNSTACK C2;\nSUBS C1;\nAFTER;\nVARNAMES.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.suffix(2).map(\.name), ["Data_A","Data_B"])
        XCTAssertEqual(run.worksheet.columns.suffix(2).map(\.sampleNumbers), [[2,5],[nil,6]])
        let new = try SessionCommands.execute("UNST (C1 C2);\nSUBS C1;\nMISSINGS;\nNEWWS 'Groups'.", workbook: book, sheetID: 0)
        XCTAssertNil(new.issue)
        XCTAssertEqual(new.workbook.sheets.last?.columns.count, 6)
        XCTAssertEqual(new.workbook.sheets.last?.columns[1].sampleNumbers, [1,3])
        let constants = try SessionCommands.execute("UNST C2 K1 K2 K3 K4 K5 K6.", workbook: book, sheetID: 0)
        XCTAssertNil(constants.issue)
        XCTAssertEqual(constants.worksheet.constants?[5]?.value, 5)
        let invalid = try SessionCommands.execute("UNST C2 C3 C3;\nSUBS C1.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testAppendWorksheetsPreservesMasterFormulas() throws {
        let sheets = [[2.0, 3], [4.0]].enumerated().map { i, values in
            Worksheet(id: i, name: i == 0 ? "Master" : "Incoming", rowCount: values.count,
                      columns: [Column(id: "C1", name: "Input", kind: .numeric, values: values.map(Cell.number))])
        }
        let book = Workbook(name: "Formula", sheets: sheets)
        let assigned = try SessionCommands.execute("FORMULA C2=C1*2\nFORMULA C3=C2+1", workbook: book, sheetID: 0)
        XCTAssertNil(assigned.issue)
        let command = "WSTACK 'Master' 'Incoming';\nAPPEND."
        let auto = try SessionCommands.execute(command, workbook: assigned.workbook, sheetID: 0)
        XCTAssertNil(auto.issue)
        XCTAssertEqual(auto.worksheet.columns[2].sampleNumbers, [5,7,9])
        XCTAssertEqual(auto.reports.first?.worksheetRevision, auto.worksheet.dataRevision)
        let manual = try SessionCommands.execute("CFMANUALLY\n" + command, workbook: assigned.workbook, sheetID: 0)
        XCTAssertNil(manual.issue)
        XCTAssertEqual(manual.worksheet.formulas?["C3"]?.stale, true)
        XCTAssertEqual(manual.worksheet.columns[2].sampleNumbers, [5,7])
        let reopened = try SigmaProject.decode(SigmaProject(workbook: manual.workbook).encode())
        let refreshed = try SessionCommands.execute("CFNOW", workbook: reopened.workbook, sheetID: 0)
        XCTAssertNil(refreshed.issue)
        XCTAssertEqual(refreshed.worksheet.columns[2].sampleNumbers, [5,7,9])
        let collision = try SessionCommands.execute("LET C2=C1", workbook: assigned.workbook, sheetID: 1)
        let rejected = try SessionCommands.execute(command, workbook: collision.workbook, sheetID: 0)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, collision.workbook)
    }

    func testStackWorksheetsByNameAndAppend() throws {
        let a = Worksheet(id: 0, name: "Q1", rowCount: 2, columns: [
            Column(id: "C2", name: "Sales", kind: .numeric, values: [20,22].map(Cell.number)),
            Column(id: "C5", name: "Source", kind: .text, values: ["Old","Old"].map(Cell.text))])
        let b = Worksheet(id: 1, name: "Q2", rowCount: 1, columns: [
            Column(id: "C1", name: "Note", kind: .text, values: [.text("June")]),
            Column(id: "C2", name: "Sales", kind: .numeric, values: [.number(27)])])
        let book = Workbook(name: "Sales", sheets: [a,b])
        let run = try SessionCommands.execute("WSTACK 'Q1' 'Q2';\nNEWWS 'All'.", workbook: book, sheetID: 1)
        XCTAssertNil(run.issue)
        let result = try XCTUnwrap(run.workbook.sheets.last)
        XCTAssertEqual(result.name, "All")
        XCTAssertEqual(result.columns[0].sampleNumbers, [20,22,27])
        XCTAssertEqual(result.columns[2].values, [.missing,.missing,.text("June")])
        XCTAssertEqual(result.columns[3].values, ["Q1","Q1","Q2"].map(Cell.text))
        XCTAssertEqual(run.reports.first?.metrics.map(\.value), [2,1])
        let appended = try SessionCommands.execute("WSTA 'Q1' 'Q2';\nAPPEND;\nSOURCE 'Source';\nNODEFAULT.", workbook: book, sheetID: 1)
        XCTAssertNil(appended.issue)
        XCTAssertEqual(appended.workbook.sheets.count, 2)
        XCTAssertEqual(appended.workbook.sheets[0].columns[1].id, "C5")
        XCTAssertEqual(appended.workbook.sheets[0].columns[1].values, ["Old","Old","Q2"].map(Cell.text))
        XCTAssertEqual(appended.workbook.sheets[1], b)
        XCTAssertTrue(appended.reports.isEmpty)
        let invalid = try SessionCommands.execute("WSTACK 'Q1' 'Q2';\nAPPEND;\nSOURCE 'Sales'.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testValueOrderControlsCategoriesAndSurvivesEditing() throws {
        let values = ["M","XS","XL","S","L","M"].map(Cell.text)
        let sizes = Column(id: "C1", name: "Size", kind: .text, values: values)
        let other = Column(id: "C2", name: "Ranks", kind: .text, values: ["XS","S","M","L","XL"].map(Cell.text) + [.missing])
        let book = Workbook(name: "Sizes", sheets: [Worksheet(id: 0, name: "Orders", rowCount: 6, columns: [sizes,other])])
        let run = try SessionCommands.execute("VORDER C1;\nVALUES \"First\";\nVALUES C2.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns[0].values, values)
        XCTAssertEqual(try run.worksheet.columns[0].indicatorLevels(), ["XS","S","M","L","XL"].map(Cell.text))
        let literal = try SessionCommands.execute("VORDER C1;\nVALUES \"Ranks\".", workbook: book, sheetID: 0)
        XCTAssertEqual(literal.worksheet.columns[0].levelOrder, [.text("Ranks")])
        let dynamic = try SessionCommands.execute("VORDER C1-C2;\nWORKSHEET.", workbook: book, sheetID: 0)
        let saved = try SigmaProject.decode(SigmaProject(workbook: dynamic.workbook).encode())
        var col = saved.workbook.sheets[0].columns[0]
        col.values[0] = .text("S")
        XCTAssertEqual(try col.indicatorLevels(), ["S","XS","XL","L","M"].map(Cell.text))
        let reset = try SessionCommands.execute("VORD C1;\nALPH.", workbook: dynamic.workbook, sheetID: 0)
        XCTAssertNil(reset.worksheet.columns[0].levelOrder)
        let bad = try SessionCommands.execute("VORD C1-C2;\nVALUES \"S\" \"S\".", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }

    func testSideBySideMergeKeepsWorksheetOrderAndLengths() throws {
        let sources = [[2.0,1],[3],[4,5,6]].enumerated().map { i, values in
            Worksheet(id: i, name: "Site " + String(i), rowCount: values.count,
                      columns: [Column(id: "C1", name: "Reading", kind: .numeric, values: values.map(Cell.number))])
        }
        let book = Workbook(name: "Sites", sheets: sources)
        let run = try SessionCommands.execute("LET K2=\"Site 2\"\nLET K3=\"Combined\"\nRMERGE K2 'Site 0' 'Site 1';\nNAME K3.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let output = try XCTUnwrap(run.workbook.sheets.last)
        XCTAssertEqual(output.name, "Combined")
        XCTAssertEqual(output.columns.map(\.name), ["Reading:Site 2","Reading:Site 0","Reading:Site 1"])
        XCTAssertEqual(output.columns.map(\.numbers), [[4,5,6],[2,1,nil],[3,nil,nil]])
        XCTAssertEqual(output.columns.map(\.dataRowCount), [3,2,1])
        XCTAssertNil(output.constants)
        let rejected = try SessionCommands.execute("RMERGE 'Site 1' 'Site 0';\nBY C1.", workbook: book, sheetID: 0)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
    }

    func testMergeWorksheetKeysAndRepeatedObservations() throws {
        func sheet(_ id: Int, _ names: [String], _ values: [[Double]]) -> Worksheet {
            Worksheet(id: id, name: "Plant" + String(id), rowCount: 4, columns: names.indices.map {
                Column(id: "C" + String($0 + 1), name: names[$0], kind: .numeric, values: values[$0].map(Cell.number))
            })
        }
        let left = sheet(1, ["Plant","Profit"], [[2,1,2,4],[23,24,29,30]])
        let right = sheet(2, ["Facility","Expense"], [[1,4,2,4],[12,10,14,15]])
        let book = Workbook(name: "Plants", sheets: [left,right])
        let cmd = "MERGE;\nWORKSHEET 'Plant1';\nBY C1;\nWORKSHEET 'Plant2';\nBY C1."
        let run = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.workbook.sheets.last?.columns.map(\.sampleNumbers), [[1,2,2,4,4],[24,23,29,30,30],[1,2,2,4,4],[12,14,14,10,15]])
        let unique = try SessionCommands.execute(cmd.replacingOccurrences(of: "BY C1;", with: "BY C1;\nNOMULTIPLES;"), workbook: book, sheetID: 1)
        XCTAssertEqual(unique.workbook.sheets.last?.columns[1].sampleNumbers, [24,23,30,30])
        let side = try SessionCommands.execute("MERGE;\nWORK 'Plant1';\nINCLUDE C2;\nWORK 'Plant2';\nINCLUDE C2.", workbook: book, sheetID: 1)
        XCTAssertEqual(side.workbook.sheets.last?.columns.map(\.sampleNumbers), [[23,24,29,30],[12,10,14,15]])
        let bad = try SessionCommands.execute(cmd.replacingOccurrences(of: "BY C1.", with: "BY C1 C2."), workbook: book, sheetID: 1)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }

    func testStackColumnsAndBlocks() throws {
        let book = Workbook(name: "Stack", sheets: [Worksheet(id: 0, name: "Source", rowCount: 0, columns: [])])
        let data = try SessionCommands.execute("READ C1-C4\n66 130 70 155\n64 125 66 145\n65 115 69 160\nEND", workbook: book, sheetID: 0)
        let run = try SessionCommands.execute("STACK (C3 C4) (C1 C2) (C5 C6);\nSUBSCRIPTS C7.", workbook: data.workbook, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.suffix(3).map(\.sampleNumbers), [[70,66,69,66,64,65],[155,145,160,130,125,115],[1,1,1,2,2,2]])
        let single = try SessionCommands.execute("STACK (C1 C3 67 63) C10.", workbook: data.workbook, sheetID: 0)
        XCTAssertNil(single.issue)
        XCTAssertEqual(single.worksheet.columns.last?.sampleNumbers, [66,64,65,70,66,69,67,63])
        let fresh = try SessionCommands.execute("STACK (C3-C4) (C1-C2);\nNEWWS 'Combined';\nUSENAMES.", workbook: data.workbook, sheetID: 0)
        XCTAssertNil(fresh.issue)
        XCTAssertEqual(fresh.workbook.sheets.first, data.worksheet)
        XCTAssertEqual(fresh.workbook.sheets.last?.name, "Combined")
        XCTAssertEqual(fresh.workbook.sheets.last?.columns.last?.values, ["C3","C3","C3","C1","C1","C1"].map(Cell.text))
        let bad = try SessionCommands.execute("STACK (C3 C4) (C1 C2) (C5 C5).", workbook: data.workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, data.workbook)
    }

    func testStackRowsCitySales() throws {
        let names = ["Quarter", "Seattle", "Boston", "New York", "Advertising"]
        let values: [[Double]] = [[1,2,3,4], [63,71,68,66], [36,32,35,29], [52,46,51,50], [63,75,68,79]]
        let columns = names.indices.map { Column(id: "C\($0 + 1)", name: names[$0], kind: .numeric, values: values[$0].map(Cell.number)) }
        let book = Workbook(name: "Sales", sheets: [Worksheet(id: 0, name: "Cities", rowCount: 4, columns: columns)])
        let run = try SessionCommands.execute("ROWTOC C2-C4 C6;\nSUBSCRIPTS C7;\nCSUBS C8;\nEXPAND C5;\nEXSTORE C9.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let output = Array(run.worksheet.columns.suffix(4))
        XCTAssertEqual(output[0].sampleNumbers, [63,36,52,71,32,46,68,35,51,66,29,50])
        XCTAssertEqual(output[1].sampleNumbers, [1,1,1,2,2,2,3,3,3,4,4,4])
        XCTAssertEqual(output[2].values, Array(repeating: ["Seattle","Boston","New York"].map(Cell.text), count: 4).flatMap { $0 })
        XCTAssertEqual(output[3].sampleNumbers, [63,63,63,75,75,75,68,68,68,79,79,79])
        let invalid = try SessionCommands.execute("ROWTOC C2-C4 C6;\nSUBS C6.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testSetRangeRepeatAndFixedWidthFile() throws {
        let book = Workbook(name: "Pattern", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let script = "LET K1 = 2\nLET K2 = 4\nSET C3\n4:1 1:3/.5\nK1(1:3)2 K1-K2 *\nEND"
        let result = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.first?.numbers, [4, 3, 2, 1, 1, 1.5, 2, 2.5, 3,
                                                                 1, 1, 2, 2, 3, 3, 1, 1, 2, 2, 3, 3, 2, 4, nil])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dat")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("header\n01020304050607080910\n11121314151617181920\n".utf8).write(to: url)
        let file = try SessionCommands.execute("SET C1;\nFILE '\(url.path)';\nFORMAT(10F2);\nSKIP 1;\nNOBS 12.", workbook: book, sheetID: 0)
        XCTAssertNil(file.issue)
        XCTAssertEqual(file.worksheet.columns.first?.numbers, (1...12).map { Double($0) })
        for pattern in ["1:10/0", "1:10/-1", "1:", "1:100000000", "1(2(3))"] {
            let bad = try SessionCommands.execute("SET C3\n" + pattern + "\nEND", workbook: result.workbook, sheetID: 0)
            XCTAssertNotNil(bad.issue)
            XCTAssertEqual(bad.workbook, result.workbook)
        }
    }

    func testSplitByMultipleKeysWithMatricesConstantsAndMissingValues() throws {
        let a = Column(id: "C1", name: "Shift", kind: .text, values: [.text("A"),.text("B"),.text("A"),.missing,.text("A")])
        let b = Column(id: "C2", name: "Line", kind: .numeric, values: [1,1,2,2,1].map(Cell.number))
        let y = Column(id: "C3", name: "Yield", kind: .numeric, values: [10,20,30,40,50].map(Cell.number))
        var source = Worksheet(id: 0, name: "Data", rowCount: 5, columns: [a,b,y])
        source.constants = [4: .init(value: 12)]
        source.setMatrix([[1,2,3,4,5],[6,7,8,9,10]], id: 2)
        let book = Workbook(name: "Split", sheets: [source])
        let run = try SessionCommands.execute("SPLIT;\nBY C1 C2;\nCOLUMNS C3;\nMATRICES M2.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let sheets = Array(run.workbook.sheets.dropFirst())
        XCTAssertEqual(sheets.map(\.name), ["Shift=A, Line=1","Shift=B, Line=1","Shift=A, Line=2"])
        XCTAssertEqual(sheets.map { $0.columns[0].sampleNumbers }, [[10,50],[20],[30]])
        XCTAssertEqual(sheets.first?.matrices?[2], [[1,5],[6,10]])
        XCTAssertEqual(sheets.last?.constants?[4]?.value, 12)
        XCTAssertEqual(run.workbook.sheets[0], source)
        let all = try SessionCommands.execute("SPLIT;\nBY C1;\nMISSINGS;\nNOMATRICES;\nNOCONSTANTS.", workbook: book, sheetID: 0)
        XCTAssertNil(all.issue)
        XCTAssertEqual(all.workbook.sheets.dropFirst().map(\.rowCount), [3,1,1])
        XCTAssertNil(all.workbook.sheets.last?.matrices)
        XCTAssertNil(all.workbook.sheets.last?.constants)
        let invalid = try SessionCommands.execute("SPLIT;\nBY C1;\nMATRICES M1.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testSubsetWorksheetCopiesMatchingRowsWithoutChangingSource() throws {
        let day = Column(id: "C1", name: "Day", kind: .text, values: [.text("Fri"), .text("Sat"), .missing, .text("Mon")])
        let elapsed = Column(id: "C2", name: "Time", kind: .numeric, values: [10, 2, 6, 7].map(Cell.number))
        var source = Worksheet(id: 0, name: "Baseline", rowCount: 4, columns: [day, elapsed])
        source.constants = [1: .init(value: 3)]
        source.setMatrix([[1, 2, 3, 4]], id: 1)
        let book = Workbook(name: "Subset", sheets: [source])
        let formula = #"""
            SUBSET;
              INCLUDE;
              WHERE "C1 = ""Fri"" OR C1 = ""Mon""";
              NAME "Working days".
            """#
        let run = try SessionCommands.execute(formula, workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let selected = try XCTUnwrap(run.workbook.sheets.last)
        XCTAssertEqual(selected.name, "Working days")
        XCTAssertEqual(selected.columns[1].sampleNumbers, [10, 7])
        XCTAssertEqual(selected.matrices?[1], [[1, 4]])
        XCTAssertEqual(selected.constants?[1]?.value, 3)
        XCTAssertEqual(run.worksheet, source)
        XCTAssertTrue(run.updatesFormulaModeOrAllSheets)
        let replay = try SessionCommands.execute(try XCTUnwrap(run.history.first?.text), workbook: book, sheetID: 0)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.workbook.sheets.last?.columns, selected.columns)
        let exclude = try SessionCommands.execute("SUBSET;\nEXCLUDE;\nROWS 2:4/2;\nNOMATRICES.", workbook: book, sheetID: 0)
        XCTAssertNil(exclude.issue)
        XCTAssertEqual(exclude.workbook.sheets.last?.columns[1].sampleNumbers, [10, 6])
        XCTAssertNil(exclude.workbook.sheets.last?.matrices)
        let interval = try SessionCommands.execute("SUBSET;\nINCLUDE;\nLELE 2 C2 7.", workbook: book, sheetID: 0)
        XCTAssertNil(interval.issue)
        XCTAssertEqual(interval.workbook.sheets.last?.columns[1].sampleNumbers, [2, 6, 7])
        let invalid = try SessionCommands.execute("SUBSET;\nINCLUDE;\nROWS 0.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testSubsetByConditionalFormattingUsesCurrentValues() throws {
        let columns = [Column(id: "C1", name: "Difference", kind: .numeric,
                              values: [.number(-1), .number(0), .number(4), .missing, .number(2)])]
        let source = Worksheet(id: 0, name: "Sales", rowCount: 5, columns: columns)
        let book = Workbook(name: "Sales", sheets: [source])
        let format = "CFORMAT C1;\nGT 0;\nCOLOR 121;\nTCOLOR 9."
        let include = "SUBSET;\nINCLUDE;\nCFORMAT C1;\nNAME 'Positive'."
        let exclude = "SUBSET;\nEXCLUDE;\nCFORMAT C1;\nNAME 'Other'."
        let result = try SessionCommands.execute([format, include, exclude].joined(separator: "\n"), workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook.sheets.map(\.name), ["Sales", "Positive", "Other"])
        XCTAssertEqual(result.workbook.sheets.map { $0.columns[0].values },
                       [columns[0].values, [.number(4), .number(2)], [.number(-1), .number(0), .missing]])
        XCTAssertEqual(result.workbook.sheets.map { $0.columns[0].lightGreenHighlightThreshold }, [0, 0, 0])
        let invalid = try SessionCommands.execute(include, workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
        let raisedThreshold = try SessionCommands.execute("LET C1[5] = 0.\n" + include, workbook: result.workbook, sheetID: 0)
        XCTAssertNil(raisedThreshold.issue)
        XCTAssertEqual(raisedThreshold.workbook.sheets.last?.columns[0].values, [.number(4)])
    }

    func testDeleteReferenceAndSelectedColumnRanges() throws {
        let book = Workbook(name: "Delete", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let source = try SessionCommands.execute("READ C2-C4\n23 4 154\n31 5 175\n22 4 143\n26 3 153\n32 6 167\n30 6 158\n24 4 155\nEND", workbook: book, sheetID: 0)
        let run = try SessionCommands.execute("DELETE 2 5 6 C2-C4", workbook: source.workbook, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.map(\.sampleNumbers), [[23,22,26,24],[4,4,3,4],[154,143,153,155]])
        let partial = try SessionCommands.execute("LET K1=5\nDELE 2 K1:6 C2", workbook: source.workbook, sheetID: 0)
        XCTAssertNil(partial.issue)
        XCTAssertEqual(partial.worksheet.rowCount, 7)
        XCTAssertEqual(partial.worksheet.columns[0].sampleNumbers, [23,22,26,24])
        XCTAssertEqual(partial.worksheet.columns.suffix(2), source.worksheet.columns.suffix(2))
        let invalid = try SessionCommands.execute("DELETE 1:8 C2", workbook: source.workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, source.workbook)
    }

    func testSortReferenceAndMixedDirectionStorage() throws {
        let book = Workbook(name: "Sort", sheets: [Worksheet(id: 0, name: "Input", rowCount: 0, columns: [])])
        let script = "READ C2-C4\n2 10 -1\n3 11 -1\n1 12 -3\n4 13 -1\n5 14 -1\nEND\nSORT C2-C4 C12-C14."
        let run = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.suffix(3).map(\.sampleNumbers), [[1,2,3,4,5],[12,10,11,13,14],[-3,-1,-1,-1,-1]])
        let sorted = try SessionCommands.execute("SORT C2-C4;\nBY C4 C2;\nDESCENDING C2;\nNEWWS 'Sorted'.", workbook: run.workbook, sheetID: 0)
        XCTAssertNil(sorted.issue)
        XCTAssertEqual(sorted.workbook.sheets.last?.name, "Sorted")
        XCTAssertEqual(sorted.workbook.sheets.last?.columns.first?.sampleNumbers, [1,5,4,3,2])
        let after = try SessionCommands.execute("SORT C3;\nBY C2;\nDESCENDING C2;\nAFTER 'Sorted'.", workbook: sorted.workbook, sheetID: 0)
        XCTAssertNil(after.issue)
        XCTAssertEqual(after.workbook.sheets.last?.columns.last?.sampleNumbers, [14,13,11,10,12])
        let short = try SessionCommands.execute("SET C5\n2 3\nEND", workbook: run.workbook, sheetID: 0)
        let bad = try SessionCommands.execute("SORT C5 C6;\nBY C2.", workbook: short.workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, short.workbook)
        let padded = try SessionCommands.execute("SORT C5 C6;\nBY C2;\nUNEQUAL.", workbook: short.workbook, sheetID: 0)
        XCTAssertNil(padded.issue)
        XCTAssertEqual(padded.worksheet.columns.first(where: { $0.id == "C6" })?.sampleNumbers, [nil,2,3,nil,nil])
    }

    func testSortSwapsOverlappingColumnsWithTheirNumberFormats() throws {
        let plain = Column(id: "C1", name: "Units", kind: .numeric, values: [.number(2), .number(1)])
        var cost = Column(id: "C2", name: "Price", kind: .numeric, values: [.number(9.5), .number(7)])
        cost.currencyFormat = Column.CurrencyFormat(locale: Locale(identifier: "en_US"))
        var rate = Column(id: "C3", name: "Rate", kind: .numeric, values: [.number(0.25), .number(0.15)])
        rate.fixedDecimalPlaces = 3
        let sheet = Worksheet(id: 0, name: "Data", rowCount: 2, columns: [plain, cost, rate])
        let book = Workbook(name: "Formats", sheets: [sheet])
        let run = try SessionCommands.execute("SORT C1 C2 C3 C3 C1 C2.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let output = run.worksheet.columns
        XCTAssertEqual(output.map(\.sampleNumbers), [[7,9.5],[0.15,0.25],[1,2]])
        XCTAssertEqual(output.map(\.currencyFormat), [cost.currencyFormat,nil,nil])
        XCTAssertEqual(output.map(\.fixedDecimalPlaces), [nil,3,nil])
        let plainOverCurrency = try SessionCommands.execute("SORT C1 C2.", workbook: book, sheetID: 0)
        XCTAssertNil(plainOverCurrency.issue)
        XCTAssertNil(plainOverCurrency.worksheet.columns[1].currencyFormat)
    }

    func testCalculatorSortReferenceAndAssignedFormula() throws {
        let book = Workbook(name: "Sort", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let script = "SET C1\n1 11 7 9 4\nEND\nLET C2 = SORT(C1)\nFORMULA C3 = SORT(C1)"
        let run = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.map(\.sampleNumbers), [[1,11,7,9,4],[1,4,7,9,11],[1,4,7,9,11]])
        let edited = try SessionCommands.execute("SET C1\n4 * 7 * -3\nEND", workbook: run.workbook, sheetID: 0)
        XCTAssertNil(edited.issue)
        XCTAssertEqual(edited.worksheet.columns.last?.sampleNumbers, [-3,4,7,nil,nil])
        for invalid in ["SORT(3)", "SORT(C1,C2)", "SORT(DATE(C1))"] {
            let rejected = try SessionCommands.execute("LET C4 = " + invalid, workbook: run.workbook, sheetID: 0)
            XCTAssertNotNil(rejected.issue)
            XCTAssertEqual(rejected.workbook, run.workbook)
        }
    }

    func testRankSessionAndCalculatorKeepTiesAndMissingPositions() throws {
        let book = Workbook(name: "Rank", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let script = "SET C1\n0.5 1 * 1.5 1 2 0 *\nEND\nRANK C1 C2.\nLET C3 = RANK(C1)"
        let run = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let expected: [Double?] = [2,3.5,nil,5,3.5,6,1,nil]
        XCTAssertEqual(run.worksheet.columns.dropFirst().map(\.numbers), [expected,expected])
        let inPlace = try SessionCommands.execute("RANK C1 C1.", workbook: run.workbook, sheetID: 0)
        XCTAssertNil(inPlace.issue)
        XCTAssertEqual(inPlace.worksheet.columns.first?.sampleNumbers, expected)
    }

    func testIndicatorReferencePreservesMissingAndDestinations() throws {
        let book = Workbook(name: "Indicators", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let source = try SessionCommands.execute("SET C2\n2 2 5 3 6 5 *\nEND", workbook: book, sheetID: 0)
        let run = try SessionCommands.execute("INDICATOR C2, C11-C14.", workbook: source.workbook, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns.dropFirst().map(\.id), ["C11","C12","C13","C14"])
        XCTAssertEqual(run.worksheet.columns.dropFirst().map(\.numbers), [
            [1,1,0,0,0,0,nil], [0,0,0,1,0,0,nil], [0,0,1,0,0,1,nil], [0,0,0,0,1,0,nil]
        ])
        for command in ["INDICATOR C2 C3-C5.", "INDICATOR C2 C11 C12 C13 C11."] {
            let bad = try SessionCommands.execute(command, workbook: run.workbook, sheetID: 0)
            XCTAssertNotNil(bad.issue)
            XCTAssertEqual(bad.workbook, run.workbook)
        }
    }

    func testMeshGridOrderAndEggCartonReference() throws {
        let book = Workbook(name: "Mesh", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let result = try SessionCommands.execute("MESH X Y;\nEGGCARTON Z.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let cols = result.worksheet.columns
        XCTAssertEqual(cols.map(\.name), ["X", "Y", "Z"])
        guard cols.count == 3 else { return }
        XCTAssertEqual(cols[0].dataRowCount, 121)
        XCTAssertEqual(Array(cols[0].numbers.prefix(3)), [-5,-4,-3])
        XCTAssertEqual(Array(cols[1].numbers.prefix(3)), [-5,-5,-5])
        for (index, expected) in [0.544021,-0.222669,0.411718].enumerated() {
            XCTAssertEqual(try XCTUnwrap(cols[2].numbers[index]), expected, accuracy: 0.0000005)
        }
        let grid = try SessionCommands.execute("MESH C1 C2;\nXMESH 0 2 3;\nYMESH -1 1 2;\nBOWL C3;\nPARAMS 2 1 2.", workbook: book, sheetID: 0)
        XCTAssertNil(grid.issue)
        XCTAssertEqual(grid.worksheet.columns.last?.numbers, [0.5,0.625,1,0.5,0.625,1])
        let bad = try SessionCommands.execute("MESH X Y;\nBOWL X.", workbook: result.workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, result.workbook)
    }

    func testCalendarPatternsUseCalendarAndClockSteps() throws {
        let book = Workbook(name: "Calendar", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 0, columns: [])])
        func dates(_ start: String, _ end: String, _ step: String) throws -> [Double?] {
            let command = "DSET C1;\nDSTART \"\(start)\";\nDEND \"\(end)\";\n\(step)."
            let run = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(run.issue)
            return try XCTUnwrap(run.worksheet.columns.first).sampleNumbers
        }
        XCTAssertEqual(try dates("2024-01-01", "2024-01-09", "DAY 3"), ["2024-01-01","2024-01-04","2024-01-07"].map(WorksheetDates.parse))
        XCTAssertEqual(try dates("2024-01-31", "2024-04-01", "MONTH 1"), ["2024-01-31","2024-02-29","2024-03-31"].map(WorksheetDates.parse))
        XCTAssertEqual(try dates("2024-03-01", "2024-03-05", "WDAY 1"), ["2024-03-01","2024-03-04","2024-03-05"].map(WorksheetDates.parse))
        XCTAssertEqual(try dates("00:00:00.998", "00:00:01", "THOUSANDTHS 1"), [998,999,1000].map { Double($0) / 86_400_000 })
        let bad = try SessionCommands.execute("DSET C1;\nDSTART \"1 Jan\";\nDEND \"3 Jan\";\nDAY 1;\nWEEK 1.", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }

    func testDatePatternListStoresTypedValuesAndRejectsInvalidDate() throws {
        let book = Workbook(name: "Pattern", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let input = "LET K1 = \"5 Jan\"\nDSET C1;\nLIST K1 \"10 Jan\" \"12 Jan\";\nRVALUE 2;\nRLIST 3."
        let run = try SessionCommands.execute(input, workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let dates = try XCTUnwrap(run.worksheet.columns.first)
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        let block = [5, 5, 10, 10, 12, 12].map { WorksheetDates.parse("\(year)-01-\($0)") }
        XCTAssertEqual(dates.kind, .dateSerial)
        XCTAssertEqual(dates.dateDisplay, .date)
        XCTAssertEqual(dates.numbers, block + block + block)
        let clocks = try SessionCommands.execute("DSET C2;\nLIST \"00:00\" \"12:00\".", workbook: run.workbook, sheetID: 0)
        XCTAssertNil(clocks.issue)
        XCTAssertEqual(clocks.worksheet.columns.last?.dateDisplay, .time)
        XCTAssertEqual(clocks.worksheet.columns.last?.sampleNumbers, [0, 0.5])
        let bad = try SessionCommands.execute("DSET C1;\nLIST \"31 Feb\".", workbook: run.workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, run.workbook)
    }

    func testTextPatternReferenceAndFile() throws {
        let book = Workbook(name: "Pattern", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let setup = try SessionCommands.execute("LET K1 = \"Low\"\nLET K2 = 10", workbook: book, sheetID: 0)
        XCTAssertNil(setup.issue)
        let pattern = "5(K1 \"Medium\" \"High\")K2 K1 K1"
        let result = try SessionCommands.execute("TSET C1\n" + pattern + "\nEND.", workbook: setup.workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let block = ["Low", "Medium", "High"].flatMap { Array(repeating: Cell.text($0), count: 10) }
        XCTAssertEqual(result.worksheet.columns.first?.values, (0..<5).flatMap { _ in block } + [.text("Low"), .text("Low")])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dat")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data((pattern + "\nEND\n").utf8).write(to: file)
        let imported = try SessionCommands.execute("TSET C1;\nFILE '\(file.path)'.", workbook: setup.workbook, sheetID: 0)
        XCTAssertNil(imported.issue)
        XCTAssertEqual(imported.worksheet.columns, result.worksheet.columns)
        let invalid = try SessionCommands.execute("TSET C1\n5(K1 \"Medium\")K1\nEND", workbook: result.workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, result.workbook)
    }

    func testReadColumnsReplacesTargetsPadsShortRowsAndReadsFileOptions() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n9,10\n8,11\n7,12\n".utf8), name: "Columns")
        let id = book.sheets[0].id
        let inline = try SessionCommands.execute("READ C1 C5.\n1 2 # pair\n3,4\n5\nEND.", workbook: book, sheetID: id)
        XCTAssertNil(inline.issue)
        XCTAssertEqual(inline.worksheet.columns.map(\.id), ["C1", "C2", "C5"])
        XCTAssertEqual(inline.worksheet.columns[0].values, [.number(1), .number(3), .number(5)])
        XCTAssertEqual(inline.worksheet.columns[1], book.sheets[0].columns[1])
        XCTAssertEqual(inline.worksheet.columns[2].values, [.number(2), .number(4), .missing])
        let bad = try SessionCommands.execute("READ C1 C6.\n1 2\n3 4 5\nEND.", workbook: inline.workbook, sheetID: id)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, inline.workbook)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dat")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("\r\nLabels\r\n1,5\t-2,5\r\n9,8 7,6\r\n".utf8).write(to: url)
        let file = try SessionCommands.execute("READ C1-C2;\nFILE '\(url.path)';\nSKIP 2;\nNOBS 1;\nDECIMAL ','.", workbook: book, sheetID: id)
        XCTAssertNil(file.issue)
        XCTAssertEqual(file.worksheet.columns.map(\.values), [[.number(1.5), .missing, .missing], [.number(-2.5), .missing, .missing]])
    }

    func testReadFixedWidthFieldsFromSessionAndFile() throws {
        let book = Workbook(name: "Import", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let records = "A #B__0231.5 1/02/24\nZ   __  *   12/31/24"
        let format = "FORMAT(A4,2X,2F3.1,DT8m/d/yy)."
        let command = "READ C1-C4;\n" + format + "\n" + records + "\nEND."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.map(\.kind), [.text, .numeric, .numeric, .dateSerial])
        XCTAssertEqual(result.worksheet.columns.map(\.values), [
            [.text("A #B"), .text("Z")], [.number(2.3), .missing], [.number(1.5), .missing],
            [.number(45293), .number(45657)]
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dat")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data((records + "\n").utf8).write(to: url)
        let file = try SessionCommands.execute("READ C1-C4;\nFILE '\(url.path)';\n" + format, workbook: book, sheetID: 0)
        XCTAssertNil(file.issue)
        XCTAssertEqual(file.worksheet.columns, result.worksheet.columns)
        let invalid = command.replacingOccurrences(of: "12/31/24", with: "13/31/24")
        let failed = try SessionCommands.execute(invalid, workbook: result.workbook, sheetID: 0)
        XCTAssertNotNil(failed.issue)
        XCTAssertEqual(failed.workbook, result.workbook)
    }

    func testReadNumericFormatsFromMinitabReference() throws {
        let book = Workbook(name: "Numeric fields", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let command = "READ C1-C6;\nFORMAT(F7.3,I7,E11.6,G7,D8.2,C7.2).\n"
        let record = ["123.456", "    123", "1.23456E+02", "123.456", " 123D+02", " -€1234"].joined()
        let result = try SessionCommands.execute(command + record + "\nEND.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.map(\.numbers), [[123.456], [123], [123.456], [123.456], [123], [-12.34]])
        for invalid in ["   1.23", "    1E2"] {
            let bad = record.replacingOccurrences(of: "    123", with: invalid)
            let failed = try SessionCommands.execute(command + bad + "\nEND.", workbook: result.workbook, sheetID: 0)
            XCTAssertNotNil(failed.issue)
            XCTAssertEqual(failed.workbook, result.workbook)
        }
    }

    func testReadRepeatedFieldsAcrossRecords() throws {
        let book = Workbook(name: "READ", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let format = "FORMAT (F2.1, 2(1X,F3), F4/F2)."
        let records = "15 123 4567890\n42\n28 321 6549876\n13"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dat")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(("header\n" + records + "\n").utf8).write(to: url)
        let file = "READ C11-C15;\nFILE '\(url.path)';\nSKIP 1;\nNOBS 1;\n" + format
        let limited = try SessionCommands.execute(file, workbook: book, sheetID: 0)
        XCTAssertNil(limited.issue)
        XCTAssertEqual(limited.worksheet.columns.map(\.numbers), [[1.5], [123], [456], [7890], [42]])
        let command = "READ C11-C15;\n" + format + "\n" + records
        let inline = try SessionCommands.execute(command + "\nEND.", workbook: book, sheetID: 0)
        XCTAssertNil(inline.issue)
        XCTAssertEqual(inline.worksheet.columns.map(\.numbers), [[1.5, 2.8], [123, 321], [456, 654], [7890, 9876], [42, 13]])
        let truncated = try SessionCommands.execute(command.dropLast(3) + "\nEND.", workbook: book, sheetID: 0)
        XCTAssertNotNil(truncated.issue)
        XCTAssertEqual(truncated.workbook, book)
    }

    func testReadMatrixInlineAndFileWithAtomicFailure() throws {
        let book = Workbook(name: "Import", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let inline = try SessionCommands.execute("READ 2 3 M1\n1,2,3\n4 * 6\nEND.\nPRINT M1.", workbook: book, sheetID: 0)
        XCTAssertNil(inline.issue)
        XCTAssertEqual(inline.worksheet.matrices?[1], [[1, 4], [2, nil], [3, 6]])
        XCTAssertEqual(inline.history.count, 2)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dat")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("\u{FEFF}1,2,3\r\n4\t*\t6\r\n".utf8).write(to: url)
        let file = try SessionCommands.execute("READ 2 3 M1;\nFILE '\(url.path)'.", workbook: book, sheetID: 0)
        XCTAssertNil(file.issue)
        XCTAssertEqual(file.worksheet.matrices, inline.worksheet.matrices)
        for command in ["READ 2 3 M1\n1 2 3\nEND", "READ 1 2 M1\n1 2\n", "READ 1 2 M1\n1 NaN\nEND"] {
            let failed = try SessionCommands.execute(command, workbook: file.workbook, sheetID: 0)
            XCTAssertNotNil(failed.issue)
            XCTAssertEqual(failed.workbook, file.workbook)
        }
    }

    func testMatrixArithmeticAndScalarBroadcast() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,C\n1,2,3\n4,5,6\n".utf8), name: "Arithmetic")
        let id = book.sheets[0].id
        let run = try SessionCommands.execute("""
            COPY C1-C3 M1.
            TRANSPOSE M1 M2.
            MULTIPLY M1 M2 M3.
            MULTIPLY M1 11 M2.
            ADD M1 M2 M2.
            SUBTRACT 100 M2 M4.
            LET K1 = 2
            ADD K1 C1 C2 C4.
            MULTIPLY C1 C2 C5.
            """, workbook: book, sheetID: id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.matrices?[3], [[14, 32], [32, 77]])
        XCTAssertEqual(run.worksheet.matrices?[2], [[12, 48], [24, 60], [36, 72]])
        XCTAssertEqual(run.worksheet.matrices?[4], [[88, 52], [76, 40], [64, 28]])
        XCTAssertEqual(run.worksheet.columns[3].values, [.number(5), .number(11)])
        XCTAssertEqual(run.worksheet.columns[4].values, [.number(2), .number(20)])
        let bad = try SessionCommands.execute("MULTIPLY M1 M1 M3.", workbook: run.workbook, sheetID: id)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, run.workbook)
    }

    func testPrintMixesNamedMatricesConstantsAndColumnsInMinitabOrder() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,3\n2,4\n".utf8), name: "Data")
        let setup = try SessionCommands.execute("COPY C1-C2 M1.\nLET K2 = 5\nNAME M1 \"Pair\" K2 \"Scale\".", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(setup.issue)
        let run = try SessionCommands.execute("PRINT C2 \"Pair\" \"scale\" C1.", workbook: setup.workbook, sheetID: book.sheets[0].id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.workbook, setup.workbook)
        let tables = try XCTUnwrap(run.reports.first?.minitabTables)
        XCTAssertEqual(tables.count, 3)
        XCTAssertEqual(tables[0].title, "M1 · Pair")
        XCTAssertEqual(tables[0].rows, [[.number(1), .number(3)], [.number(2), .number(4)]])
        XCTAssertEqual(tables[1].rows, [[.number(5)]])
        XCTAssertEqual(tables[2].headers, ["B", "A"])
        XCTAssertEqual(tables[2].rows, [[.number(3), .number(1)], [.number(4), .number(2)]])
        let failed = try SessionCommands.execute("PRINT C1 M9.", workbook: setup.workbook, sheetID: book.sheets[0].id)
        XCTAssertNotNil(failed.issue)
        XCTAssertTrue(failed.reports.isEmpty)
    }

    func testNamedMatrixOperandsAndAtomicNamePairs() throws {
        let book = try DelimitedWorkbook.read(Data("X\n2\n4\n".utf8), name: "Data")
        let id = book.sheets[0].id
        let run = try SessionCommands.execute("""
            DIAGONAL C1 M1.
            LET K1 = 1
            NAME M1"First Matrix" C1"Values" K1"Scale".
            INVERT "first matrix" M2.
            NAME M2 "Inverse".
            TRANSPOSE "First Matrix" "Inverse".
            COPY "inverse" C2-C3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.matrixName(1), "First Matrix")
        XCTAssertEqual(run.worksheet.constants?[1]?.name, "Scale")
        XCTAssertEqual(run.worksheet.columns.first?.name, "Values")
        XCTAssertEqual(run.worksheet.columns.last?.values, [.number(0), .number(4)])
        let failed = try SessionCommands.execute("NAME M2 \"New\" M1 \"values\".", workbook: run.workbook, sheetID: id)
        XCTAssertNotNil(failed.issue)
        XCTAssertEqual(failed.workbook, run.workbook)
        let erase = try SessionCommands.execute("NAME \"FIRST MATRIX\" \" \".", workbook: run.workbook, sheetID: id)
        XCTAssertNil(erase.issue)
        XCTAssertNil(erase.worksheet.matrixName(1))
    }

    func testNamedRectangularMatrixSurvivesWorksheetAndProjectExport() throws {
        var book = try DelimitedWorkbook.read(Data("A,B\n1,4\n2,*\n3,6\n".utf8), name: "Data")
        let matrix: [[Double?]] = [[1, 2, 3], [4, nil, 6]]
        book.sheets[0].setMatrix(matrix, id: 7)
        book.sheets[0].matrixIdentities = [7: .init(name: "Loadings", uuid: "5542ed65-07d5-4cf1-92af-4f8245c1267a")]
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: []).encode())
        let mwx = try MinitabWorksheetWriting.encode(native.workbook.sheets[0])
        let mpx = try MinitabProjectWriting.encode(native)
        for (data, project) in [(mwx, false), (mpx, true)] {
            let opened = try WorkbookReading.readMinitab(data, isProject: project).sheets[0]
            XCTAssertEqual(opened.storedMatrixIDs, [7])
            XCTAssertEqual(opened.matrices?[7], matrix)
            XCTAssertEqual(opened.matrixIdentities, book.sheets[0].matrixIdentities)
        }
        book.sheets[0].unimportedMatrixCount = 1
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(book.sheets[0]))
        XCTAssertThrowsError(try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [])))
    }

    func testDuplicateImportedMatrixSheetKeepsIdentitiesAndFormulasIndependent() throws {
        var source = try DelimitedWorkbook.read(Data("A,B\n1,4\n2,5\n".utf8), name: "Data")
        source.sheets[0].setMatrix([[1, 2], [nil, 5]], id: 7)
        source.sheets[0].matrixIdentities = [7: .init(name: "Loadings", uuid: "5542ed65-07d5-4cf1-92af-4f8245c1267a")]
        let initial = try SessionCommands.execute("FORMULA C3 = C1 * 2", workbook: source, sheetID: source.sheets[0].id)
        XCTAssertNil(initial.issue)
        let bytes = try MinitabProjectWriting.encode(SigmaProject(workbook: initial.workbook))
        var book = try WorkbookReading.readMinitab(bytes, isProject: true)
        let sourceID = book.sheets[0].id
        let copyID = try book.duplicateSheet(id: sourceID)
        _ = try book.duplicateSheet(id: sourceID)
        XCTAssertEqual(Set(book.sheets.map(\.name)).count, 3)
        XCTAssertEqual(Set(book.sheets.compactMap { $0.matrixIdentities?[7]?.uuid }).count, 3)
        // Reproduce a saved copy from before matrix IDs were renewed on duplication.
        book.sheets[1].matrixIdentities = book.sheets[0].matrixIdentities
        let restored = try SigmaProject.decode(SigmaProject(workbook: book).encode())
        let edited = try SessionCommands.execute("LET C1[1] = 9", workbook: restored.workbook, sheetID: copyID)
        XCTAssertNil(edited.issue)
        let output = try MinitabProjectWriting.encode(SigmaProject(workbook: edited.workbook))
        let sheets = try WorkbookReading.readMinitab(output, isProject: true).sheets
        XCTAssertEqual(sheets.map { $0.columns[2].values[0] }, [2, 18, 2].map(Cell.number))
        XCTAssertEqual(sheets.map { $0.matrixName(7) }, Array(repeating: "Loadings", count: 3))
        XCTAssertTrue(sheets.allSatisfy { $0.matrices?[7] == source.sheets[0].matrices?[7] })
        XCTAssertEqual(sheets[0].matrixIdentities, source.sheets[0].matrixIdentities)
        XCTAssertEqual(Set(sheets.compactMap { $0.matrixIdentities?[7]?.uuid }).count, 3)
    }

    func testEigenCommandStoresPublishedSpectrumAndRejectsAsymmetry() throws {
        let book = try DelimitedWorkbook.read(Data("X\n11\n22\n33\n44\n".utf8), name: "Eigen")
        let id = book.sheets[0].id
        let run = try SessionCommands.execute("DIAG C1 M1.\nEIGEN M1 C1 M1.", workbook: book, sheetID: id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.worksheet.columns[0].values, [44, 33, 22, 11].map(Cell.number))
        XCTAssertEqual(run.worksheet.matrices?[1], [[0, 0, 0, 1], [0, 0, 1, 0], [0, 1, 0, 0], [1, 0, 0, 0]])
        let mixed = try DelimitedWorkbook.read(Data("X,Y\n-3,1\n1,-3\n".utf8), name: "Mixed")
        let values = try SessionCommands.execute("COPY C1-C2 M1.\nEIGEN M1 C3.", workbook: mixed, sheetID: mixed.sheets[0].id)
        XCTAssertNil(values.issue)
        let numbers = values.worksheet.columns.last?.values.compactMap { cell -> Double? in
            if case let .number(value) = cell { return value }
            return nil
        }
        XCTAssertEqual(try XCTUnwrap(numbers?.first), -4, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(numbers?.last), -2, accuracy: 1e-12)
        let asymmetric = try SessionCommands.execute("COPY C1 C1 M2.", workbook: values.workbook, sheetID: mixed.sheets[0].id)
        XCTAssertNil(asymmetric.issue)
        let invalid = try SessionCommands.execute("EIGEN M2 C3 M1.", workbook: asymmetric.workbook, sheetID: mixed.sheets[0].id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, asymmetric.workbook)
    }

    func testPublishedInverseAndAtomicFailure() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,C\n1,3,3\n1,4,3\n1,3,4\n".utf8), name: "Inverse")
        let sheetID = book.sheets[0].id
        let result = try SessionCommands.execute("COPY C1-C3 M1.\nINVERT M1 M1.", workbook: book, sheetID: sheetID)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.matrices?[1], [[7, -1, -1], [-3, 1, 0], [-3, 0, 1]])
        let singular = try SessionCommands.execute("DEFINE 1 2 2 M2.", workbook: result.workbook, sheetID: sheetID)
        let failed = try SessionCommands.execute("INVE M2 M1.", workbook: singular.workbook, sheetID: sheetID)
        XCTAssertNotNil(failed.issue)
        XCTAssertEqual(failed.workbook, singular.workbook)
    }

    func testRectangularTransposeAndDiagonalThroughSession() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Data")
        let sheet = book.sheets[0]
        let result = try SessionCommands.execute("""
            COPY C1-C2 M1.
            TRAN M1 M1.
            DIAGONAL M1 C3.
            DIAG C3 M2.
            DEFINE 1 4 3 M3.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let output = result.worksheet
        XCTAssertEqual(output.matrices?[1], [[1, 4], [2, 5], [3, 6]])
        XCTAssertEqual(output.matrices?[2], [[1, 0], [0, 5]])
        XCTAssertEqual(output.matrices?[3], Array(repeating: [1, 1, 1, 1], count: 3))
        XCTAssertEqual(output.columns.last?.values, [.number(1), .number(5), .missing])
        let invalid = try SessionCommands.execute("TRAN M1 C1.", workbook: result.workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, result.workbook)
    }

    func testNamesLabelsAndBothWorksheetDestinations() throws {
        let book = try DelimitedWorkbook.read(Data("Quarter,Liner,Valve\nQ1,25,109\nQ2,34,103\n".utf8), name: "Data")
        for destination in ["AFTER", "NEWWS \"Quarters\""] {
            let run = try SessionCommands.execute("TRAN C2-C3;\nVARNAMES C1;\n" + destination + ".",
                                                  workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(run.issue)
            let sheet = try XCTUnwrap(run.workbook.sheets.last)
            let output = Array(sheet.columns.suffix(3))
            XCTAssertEqual(output.map(\.name), ["Labels", "Q1", "Q2"])
            XCTAssertEqual(output[0].values, [.text("Liner"), .text("Valve")])
            XCTAssertEqual(output[1].values, [.number(25), .number(109)])
            XCTAssertEqual(output[2].values, [.number(34), .number(103)])
        }
    }
}
