import XCTest
@testable import SigmaCore
@testable import CraftSigmaTab

@MainActor
final class GroupedBarHeatmapTests: XCTestCase {
    func testCategoricalChartSelectionPreservesOptionalityAndRejectsStaleOrWrongTypedColumns() throws {
        let sheet = makeSparseSheet()

        let emptyBar = try AnalysisInspector.categoricalChartSelection(
            in: sheet, method: .barChart, categoriesID: "C1", seriesID: nil,
            responseID: nil, statistic: .count)
        XCTAssertEqual(emptyBar.categories.id, "C1")
        XCTAssertNil(emptyBar.series)
        XCTAssertNil(emptyBar.response)

        let grouped = try AnalysisInspector.categoricalChartSelection(
            in: sheet, method: .barChart, categoriesID: "C1", seriesID: "C2",
            responseID: "C3", statistic: .mean)
        XCTAssertEqual(grouped.series?.id, "C2")
        XCTAssertEqual(grouped.response?.id, "C3")

        XCTAssertThrowsError(try AnalysisInspector.categoricalChartSelection(
            in: sheet, method: .barChart, categoriesID: "C1", seriesID: "C99",
            responseID: "C3", statistic: .mean)) {
            XCTAssertEqual($0.localizedDescription, "Выберите столбец для рядов.")
        }
        XCTAssertThrowsError(try AnalysisInspector.categoricalChartSelection(
            in: sheet, method: .barChart, categoriesID: "C1", seriesID: "C2",
            responseID: "C99", statistic: .count)) {
            XCTAssertEqual($0.localizedDescription, "Выберите столбец для показателя «Количество».")
        }
        XCTAssertThrowsError(try AnalysisInspector.categoricalChartSelection(
            in: sheet, method: .heatmap, categoriesID: "C1", seriesID: nil,
            responseID: "C3", statistic: .mean)) {
            XCTAssertEqual($0.localizedDescription, "Выберите столбец для строк тепловой карты.")
        }
        XCTAssertThrowsError(try AnalysisInspector.categoricalChartSelection(
            in: sheet, method: .barChart, categoriesID: "C1", seriesID: "C2",
            responseID: nil, statistic: .missing)) {
            XCTAssertEqual($0.localizedDescription, "Выберите столбец для показателя «Число пропусков».")
        }

        let missing = try AnalysisInspector.categoricalChartSelection(
            in: sheet, method: .heatmap, categoriesID: "C1", seriesID: "C2",
            responseID: "C3", statistic: .missing)
        XCTAssertEqual(missing.response?.id, "C3")

        var dateResponse = sheet
        dateResponse.columns[2].kind = .dateSerial
        for statistic in [HeatmapAnalysis.Statistic.count, .missing] {
            XCTAssertThrowsError(try AnalysisInspector.categoricalChartSelection(
                in: dateResponse, method: .barChart, categoriesID: "C1", seriesID: "C2",
                responseID: "C3", statistic: statistic))
        }

        var textResponse = sheet
        textResponse.columns[2] = Column(id: "C3", name: "Amount", kind: .text,
                                         values: Array(repeating: Cell.text("x"), count: 9))
        let textCount = try AnalysisInspector.categoricalChartSelection(
            in: textResponse, method: .barChart, categoriesID: "C1", seriesID: "C2",
            responseID: "C3", statistic: .count)
        XCTAssertEqual(textCount.response?.id, "C3")
        XCTAssertThrowsError(try AnalysisInspector.categoricalChartSelection(
            in: textResponse, method: .barChart, categoriesID: "C1", seriesID: "C2",
            responseID: "C3", statistic: .mean))
    }

    func testGroupedBarKeepsUnequalFrequenciesMissingValuesAndStackedModes() throws {
        let sheet = makeSparseSheet()
        let categories = sheet.columns[0], series = sheet.columns[1], response = sheet.columns[2]

        let clustered = try BarChartAnalysis.report(in: sheet, categories: categories, series: series,
                                                     response: response, statistic: .mean, stacked: false)
        let clusteredBars = try XCTUnwrap(clustered.minitabGraphs?.first?.bars)
        XCTAssertEqual(clusteredBars.categories, ["A", "B"])
        XCTAssertEqual(clusteredBars.labels, ["G1", "G2"])
        XCTAssertEqual(clusteredBars.values, [[15, nil], [30, 45]])
        XCTAssertFalse(clusteredBars.stacked)
        XCTAssertEqual(clusteredBars.seriesAxis, "Group")
        XCTAssertEqual(clusteredBars.categoryAxis, "Category")
        XCTAssertEqual(clusteredBars.valueAxis, "Среднее (Amount)")
        XCTAssertEqual(clustered.minitabCommandLines, [
            "NCHART C1 C2;\n", "FUNCTION C3;\n", "MEAN;\n", "OVERLAY;\n", "CLUSTER C2;\n", "CATONLY.\n"
        ])
        XCTAssertEqual(clustered.minitabSourceColumns, ["C1", "C2", "C3"])

        let stacked = try BarChartAnalysis.report(in: sheet, categories: categories, series: series,
                                                   response: response, statistic: .mean, stacked: true)
        let stackedBars = try XCTUnwrap(stacked.minitabGraphs?.first?.bars)
        XCTAssertTrue(stackedBars.stacked)
        XCTAssertEqual(stackedBars.values, [[15, nil], [30, 45]])
        XCTAssertTrue(stacked.minitabCommandLines?.contains("STACK C2;\n") == true)

        let counts = try BarChartAnalysis.report(in: sheet, categories: categories, series: series,
                                                  response: response, statistic: .count)
        let countBars = try XCTUnwrap(counts.minitabGraphs?.first?.bars)
        XCTAssertEqual(countBars.values, [[2, 0], [1, 2]])
        XCTAssertEqual(counts.minitabCommandLines, [
            "NCHART C1 C2;\n", "FUNCTION C3;\n", "N;\n", "OVERLAY;\n", "CLUSTER C2;\n", "CATONLY.\n"
        ])

        let missing = try BarChartAnalysis.report(in: sheet, categories: categories, series: series,
                                                   response: response, statistic: .missing)
        let missingBars = try XCTUnwrap(missing.minitabGraphs?.first?.bars)
        XCTAssertEqual(missingBars.values, [[1, 2], [0, 1]])
        XCTAssertEqual(missing.minitabCommandLines, [
            "NCHART C1 C2;\n", "FUNCTION C3;\n", "NMISSING;\n", "OVERLAY;\n", "CLUSTER C2;\n", "CATONLY.\n"
        ])

        let rowCounts = try BarChartAnalysis.report(in: sheet, categories: categories, series: nil,
                                                     response: nil, statistic: .count, stacked: true)
        let rowCountBars = try XCTUnwrap(rowCounts.minitabGraphs?.first?.bars)
        XCTAssertEqual(rowCountBars.labels, ["Количество"])
        XCTAssertEqual(rowCountBars.values, [[4, 5]])
        XCTAssertFalse(rowCountBars.stacked)
        XCTAssertNil(rowCountBars.seriesAxis)
        XCTAssertEqual(rowCounts.minitabCommandLines, ["NCHART C1;\n", "CATONLY.\n"])
    }

    func testHeatmapKeepsZeroTilesOmitsAbsentMeansAndAppliesCenter() throws {
        let sheet = makeSparseSheet()
        let categories = sheet.columns[0], rows = sheet.columns[1], response = sheet.columns[2]

        let centered = try HeatmapAnalysis.report(in: sheet, rows: rows, columns: categories,
                                                   response: response, statistic: .mean, center: 20)
        let centeredMap = try XCTUnwrap(centered.minitabGraphs?.first?.heatmap)
        XCTAssertEqual(centeredMap.columns, ["A", "B"])
        XCTAssertEqual(centeredMap.rows, ["G1", "G2"])
        XCTAssertEqual(centeredMap.tiles, [
            .init(x: 0, y: 0, value: 15),
            .init(x: 0, y: 1, value: 30),
            .init(x: 1, y: 1, value: 45)
        ])
        XCTAssertEqual(centeredMap.low, -5)
        XCTAssertEqual(centeredMap.high, 45)
        XCTAssertEqual(centeredMap.center, 20)
        XCTAssertEqual(centeredMap.statistic, "Среднее (Amount)")
        XCTAssertEqual(centeredMap.rowAxis, "Group")
        XCTAssertEqual(centeredMap.columnAxis, "Category")
        XCTAssertEqual(centered.minitabCommandLines, [
            "HMAP C3;\n", "MEAN;\n", "RVARIABLE C2;\n", "CVARIABLE C1;\n", "GRADIENT;\n",
            "DIVERGING 20.0.\n"
        ])

        let automatic = try HeatmapAnalysis.report(in: sheet, rows: rows, columns: categories,
                                                    response: response, statistic: .mean)
        let automaticMap = try XCTUnwrap(automatic.minitabGraphs?.first?.heatmap)
        XCTAssertEqual(automaticMap.low, 15)
        XCTAssertEqual(automaticMap.high, 45)
        XCTAssertNil(automaticMap.center)
        XCTAssertEqual(automatic.minitabCommandLines?.last, "DIVERGING.\n")

        let counted = try HeatmapAnalysis.report(in: sheet, rows: rows, columns: categories,
                                                  response: response, statistic: .count, center: 1)
        let countMap = try XCTUnwrap(counted.minitabGraphs?.first?.heatmap)
        XCTAssertEqual(countMap.tiles, [
            .init(x: 0, y: 0, value: 2),
            .init(x: 1, y: 0, value: 0),
            .init(x: 0, y: 1, value: 1),
            .init(x: 1, y: 1, value: 2)
        ])
        XCTAssertEqual(countMap.low, 0)
        XCTAssertEqual(countMap.high, 2)
        XCTAssertEqual(countMap.center, 1)

        let missing = try HeatmapAnalysis.report(in: sheet, rows: rows, columns: categories,
                                                  response: response, statistic: .missing)
        let missingMap = try XCTUnwrap(missing.minitabGraphs?.first?.heatmap)
        XCTAssertEqual(missingMap.tiles.map(\.value), [1, 2, 0, 1])
        XCTAssertThrowsError(try HeatmapAnalysis.report(in: sheet, rows: rows, columns: categories,
                                                         response: nil, statistic: .missing))
    }

    func testGroupedBarAndHeatmapSurviveWorksheetEditAndReopen() throws {
        let sheet = makeSparseSheet()
        let bar = try BarChartAnalysis.report(in: sheet, categories: sheet.columns[0], series: sheet.columns[1],
                                              response: sheet.columns[2], statistic: .mean, stacked: true)
        let heatmap = try HeatmapAnalysis.report(in: sheet, rows: sheet.columns[1], columns: sheet.columns[0],
                                                 response: sheet.columns[2], statistic: .mean, center: 20)
        let project = SigmaProject(workbook: Workbook(name: sheet.name, sheets: [sheet]), runs: [bar, heatmap])
        let stored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(stored.runs.map(\.id), [bar.id, heatmap.id])
        XCTAssertEqual(try XCTUnwrap(stored.workbook.sheets.first).dataRevision, sheet.dataRevision)
        XCTAssertFalse(stored.isOutdated(bar))
        XCTAssertFalse(stored.isOutdated(heatmap))
        let originalBars = try XCTUnwrap(stored.runs[0].minitabGraphs?.first?.bars)
        let originalMap = try XCTUnwrap(stored.runs[1].minitabGraphs?.first?.heatmap)
        XCTAssertTrue(originalBars.stacked)
        XCTAssertEqual(originalBars.values, [[15, nil], [30, 45]])
        XCTAssertEqual(originalMap.tiles.map(\.value), [15, 30, 45])
        XCTAssertEqual(originalMap.center, 20)

        var edited = stored
        try edited.workbook.sheets[0].editCell(row: 4, columnID: "C3", text: "100")
        XCTAssertEqual(edited.workbook.sheets[0].columns[2].values[4], .number(100))
        XCTAssertTrue(edited.isOutdated(edited.runs[0]))
        XCTAssertTrue(edited.isOutdated(edited.runs[1]))
        XCTAssertEqual(edited.runs, stored.runs)

        let saved = try SigmaProject.decode(edited.encode())
        XCTAssertEqual(saved.workbook.sheets[0].columns[2].values[4], .number(100))
        XCTAssertTrue(saved.isOutdated(try XCTUnwrap(saved.runs.first)))
        XCTAssertEqual(saved.runs.map(\.minitabGraphs), stored.runs.map(\.minitabGraphs))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(saved).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let reopenedSheet = try XCTUnwrap(reopened.workbook.sheets.first { $0.id == sheet.id })
        XCTAssertEqual(reopenedSheet.columns[2].values[4], .number(100))
        XCTAssertEqual(reopened.runs.map(\.id), stored.runs.map(\.id))
        XCTAssertEqual(reopened.runs.map(\.minitabGraphs), stored.runs.map(\.minitabGraphs))
        XCTAssertEqual(reopened.runs.map(\.minitabCommandLines), stored.runs.map(\.minitabCommandLines))
        XCTAssertTrue(reopened.runs.allSatisfy(reopened.isOutdated))

        let updatedBar = try BarChartAnalysis.report(in: reopenedSheet, categories: reopenedSheet.columns[0],
                                                      series: reopenedSheet.columns[1], response: reopenedSheet.columns[2],
                                                      statistic: .mean, stacked: true)
        let updatedBars = try XCTUnwrap(updatedBar.minitabGraphs?.first?.bars)
        XCTAssertTrue(updatedBars.stacked)
        XCTAssertEqual(updatedBars.values, [[15, 100], [30, 45]])
        let updatedMapRun = try HeatmapAnalysis.report(in: reopenedSheet, rows: reopenedSheet.columns[1],
                                                        columns: reopenedSheet.columns[0], response: reopenedSheet.columns[2],
                                                        statistic: .mean, center: 20)
        let updatedMap = try XCTUnwrap(updatedMapRun.minitabGraphs?.first?.heatmap)
        XCTAssertEqual(updatedMap.tiles, [
            .init(x: 0, y: 0, value: 15),
            .init(x: 1, y: 0, value: 100),
            .init(x: 0, y: 1, value: 30),
            .init(x: 1, y: 1, value: 45)
        ])
        XCTAssertEqual(updatedMap.low, -60)
        XCTAssertEqual(updatedMap.high, 100)
        XCTAssertEqual(updatedMap.center, 20)
    }

    private func makeSparseSheet() -> Worksheet {
        var sheet = Worksheet(id: 0, name: "Sparse", rowCount: 9, columns: [
            Column(id: "C1", name: "Category", kind: .text, values: [
                .text("A"), .text("A"), .text("A"), .text("A"),
                .text("B"), .text("B"), .text("B"), .text("B"), .text("B")
            ]),
            Column(id: "C2", name: "Group", kind: .text, values: [
                .text("G1"), .text("G1"), .text("G1"), .text("G2"),
                .text("G1"), .text("G1"), .text("G2"), .text("G2"), .text("G2")
            ]),
            Column(id: "C3", name: "Amount", kind: .numeric, values: [
                .number(10), .number(20), .missing, .number(30),
                .missing, .missing, .number(40), .number(50), .missing
            ], storedRowCount: 9)
        ])
        sheet.dataRevision = UUID()
        return sheet
    }
}
