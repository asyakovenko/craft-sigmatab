import XCTest
@testable import SigmaCore

final class EmpiricalCDFTests: XCTestCase {
    func testDistributionGraphsSubsetBeforeFittingAndReplayBrushedRows() throws {
        let data = Data("Value,Group,Count\n10,A,1\n2,A,2\n15,B,1\n6,A,1\n9,B,2\n30,B,1\n80,A,1\n3,B,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Distributions")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let brush = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [2, 4, 5, 8])
        let graphs = ["ECDF C1;\nCONNECT C2;\nFREQUENCY C3", "PPLOT C1;\nSYMBOL C2;\nFITD C2;\nFREQUENCY C3"]
        for graph in graphs {
            let command = graph + ";\nINCLUDE;\nBRUSHED."
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id,
                                                     brushedSelections: [sheet.id: brush])
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, workbook)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            if graph.hasPrefix("ECDF") {
                let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
                XCTAssertEqual(plot.series.map { $0.points.map(\.sourceRows) }, [[[2], [4]], [[8], [5]]])
                XCTAssertEqual(plot.series[0].points[0].probability, 2.0 / 3.0)
            } else {
                let plot = try XCTUnwrap(GroupedProbabilityPlot(tables: tables))
                XCTAssertEqual(plot.groups.map(\.sourceRows), [[0: 2, 1: 2, 2: 4], [0: 8, 1: 5, 2: 5]])
                XCTAssertEqual(try XCTUnwrap(plot.groups[0].fit.firstParameter), 10.0 / 3.0, accuracy: 1e-12)
            }
            let history = try XCTUnwrap(result.history.first?.text)
            XCTAssertTrue(history.contains("ROWS 2 4:5 8"))
            let replay = try SessionCommands.execute(history, workbook: workbook, sheetID: sheet.id)
            XCTAssertEqual(replay.reports.first?.minitabTables, tables)
            let explicit = try SessionCommands.execute(graph + ";\nINCLUDE;\nROWS 2:8/2.", workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(explicit.issue)
            let filtered = try SessionCommands.execute(graph + ";\nINCLUDE;\nROWS 1 3;\nEXCLUDE;\nWHERE \"C1 = 10 OR C1 = 15 OR C1 = 9 OR C1 = 80\".",
                                                       workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(filtered.issue)
            XCTAssertEqual(filtered.reports.first?.minitabTables, explicit.reports.first?.minitabTables)
            let absent = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(absent.issue)
            XCTAssertTrue(absent.reports.isEmpty)
        }
    }

    func testGroupedFrequencyCurvePreservesTiesAndMissingRowsThroughMPX() throws {
        let data = Data("Value,Group,Count\n1,A,1\n1,A,2\n2,A,1\n5,A,0\n3,B,1\n6,B,1\n*,B,3\n8,B,*\n9,,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "ECDF")
        let command = "ECDF C1;\nCONNECT C2;\nFREQUENCY C3;\nNOMISS;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL;\nPTILES 50;\nPSHOW 2;\nPTILES 2;\nDVALUE;\nPSHOW 3."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
        let empirical = tables.filter { $0.section == EmpiricalCDF.section(for: .probability) }
        XCTAssertEqual(empirical.map { $0.rows.map { $0.last?.text } }, [["1 2", "3"], ["5", "6"]])
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.scale, .probability)
        XCTAssertEqual(plot.series.map(\.name), ["Group = A", "Group = B"])
        XCTAssertEqual(plot.series[0].points.map(\.x), [1, 2])
        XCTAssertEqual(plot.series[0].points.map(\.probability), [0.75, 1])
        XCTAssertEqual(plot.series[0].points.map(\.sourceRows), [[1, 2], [3]])
        XCTAssertEqual(plot.series[1].points.map(\.x), [3, 6])
        XCTAssertEqual(plot.series[1].points.map(\.probability), [0.5, 1])
        XCTAssertEqual(plot.series[1].points.map(\.sourceRows), [[5], [6]])
        XCTAssertEqual(try XCTUnwrap(plot.series[0].fit.first(where: { $0.x == 1.25 })).probability, 0.5, accuracy: 1e-12)
        let references = plot.series[0].references
        XCTAssertEqual(references.count, 2)
        XCTAssertEqual(references[0].point.x, 1.25)
        XCTAssertEqual(references[0].point.probability, 0.5)
        XCTAssertEqual(references[0].labels, .value)
        XCTAssertEqual(references[1].point.x, 2)
        XCTAssertEqual(references[1].point.probability, 0.9331927987311419, accuracy: 1e-12)
        XCTAssertEqual(references[1].labels, .probability)
        XCTAssertTrue(plot.series[0].fit.allSatisfy { $0.sourceRows.isEmpty })
        XCTAssertTrue(references.allSatisfy { $0.point.sourceRows.isEmpty })

        let previous = MinitabProjectTable(section: empirical[0].section, title: empirical[0].title,
                                          headers: Array(empirical[0].headers.dropLast()),
                                          rows: empirical[0].rows.map { Array($0.dropLast()) })
        let previousPoints = try XCTUnwrap(EmpiricalCDF(tables: [previous])?.series.first?.points)
        XCTAssertEqual(previousPoints.map(\.probability), [0.75, 1])
        XCTAssertTrue(previousPoints.allSatisfy { $0.sourceRows.isEmpty })

        let bad = try SessionCommands.execute("ECDF C1;\nFREQUENCY C2.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }
    func testHistoricalLognormalPercentileExtendsFitOutsideObservedRange() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n5\n6".utf8), name: "ECDF")
        let command = "ECDF C1;\nDISTRIBUTION;\nLNORMAL;\nHPARAMETERS 0 1;\nPTILES 50."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let series = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(series.points.first?.x, 5)
        XCTAssertEqual(series.fit.first?.x, 1)
        XCTAssertEqual(series.references.first?.point.probability, 0.5)
        let invalid = try SessionCommands.execute("ECDF C1;\nPTILES 50.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

}
