import Foundation
import XCTest
@testable import SigmaCore

final class NormalityTestTests: XCTestCase {
    func testNormalityIsInvariantWhenMeasurementsShiftTogether() throws {
        let data = [0.0, 2, 2, 4, 4, 6, 8, 10]
        for method in NormalityTest.Method.allCases {
            func fit(_ shift: Double) throws -> NormalProbabilityPlot {
                let column = Column(id: "C1", name: "Value", kind: .numeric, values: data.map { .number(shift + $0) })
                return try NormalityTest.fit(column, method: method, scale: .percent, graphTitle: nil,
                                             probabilities: [], labelsReferenceValues: false, cancellation: {}).plot
            }
            let expected = try fit(0)
            for shift in [-1e16, 1e16] {
                let actual = try fit(shift)
                XCTAssertEqual(actual.sigma, expected.sigma, accuracy: 1e-13)
                XCTAssertEqual(actual.test.statistic, expected.test.statistic, accuracy: 1e-13)
                XCTAssertEqual(actual.test.pValue, expected.test.pValue, accuracy: 1e-13)
            }
        }
    }

    func testNativeProbabilityPlotKeepsConfidenceLimits() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D60_D63_ACCEPTANCE/D60-D63-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let raw = try XCTUnwrap(project.runs.compactMap {
            $0.minitabGraphCommand?.members["commands/7/figures/8/figure.json"]
        }.first)
        let figure = try JSONDecoder().decode(MinitabProbabilityPlotDocument.self, from: raw)
        let plot = try XCTUnwrap(figure.Figure.plot)
        XCTAssertEqual(plot.points.map(\.x), project.workbook.sheets[0].columns[0].values.compactMap(\.number))
        let x = try XCTUnwrap(plot.xScale)
        let y = try XCTUnwrap(plot.yScale)
        XCTAssertEqual(x.lower, 10.2535)
        XCTAssertEqual(x.upper, 13.554)
        XCTAssertEqual(x.ticks, [10.5, 11, 11.5, 12, 12.5, 13, 13.5])
        XCTAssertTrue(x.grid && y.grid)
        XCTAssertEqual(y.lower, -2.3263478740043597, accuracy: 1e-12)
        XCTAssertEqual(y.upper, 2.3263478740043593, accuracy: 1e-12)
        XCTAssertEqual(y.ticks.map { Int((GroupedProbabilityPlot.Distribution.normal.probability($0) * 100).rounded()) },
                       [1, 5, 10, 20, 30, 40, 50, 60, 70, 80, 90, 95, 99])
        var invalid = plot
        invalid.xScale = .init(lower: 10, upper: 14, ticks: [11, 10.5], grid: false)
        XCTAssertFalse(invalid.isValid)
        invalid.xScale = nil
        XCTAssertFalse(invalid.isValid)
        invalid.yScale = nil
        XCTAssertTrue(invalid.isValid)
        XCTAssertEqual(plot.fit.count, 229)
        let limits = try XCTUnwrap(plot.limits)
        XCTAssertEqual(limits.lower.count, plot.fit.count)
        XCTAssertEqual(limits.upper.count, plot.fit.count)
        XCTAssertEqual(limits.lower[114].x, 11.592610460455182, accuracy: 1e-12)
        XCTAssertEqual(plot.fit[114].x, 11.766666666666667, accuracy: 1e-12)
        XCTAssertEqual(limits.upper[114].x, 11.940722872878153, accuracy: 1e-12)
        var damaged = plot
        damaged.limits = .init(lower: limits.upper, upper: limits.lower)
        XCTAssertFalse(damaged.isValid)
        damaged.limits = .init(lower: Array(limits.lower.dropLast()), upper: limits.upper)
        XCTAssertFalse(damaged.isValid)
        XCTAssertEqual(try JSONDecoder().decode(type(of: plot), from: JSONEncoder().encode(plot)), plot)
    }

    func testNativeProbabilityProjectRestoresGraph() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D60_D63_ACCEPTANCE/D60-D63-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
        let plot = try XCTUnwrap(graphs.compactMap { $0.probabilityPlots?.first }.first)
        XCTAssertNotNil(plot.limits)
        XCTAssertEqual(plot.yScale?.ticks.count, 13)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        var legacy = project
        let index = try XCTUnwrap(legacy.runs.firstIndex { $0.minitabCommandLines?.first?.hasPrefix("PPLOT ") == true })
        legacy.runs[index].minitabGraphCommand?.previewVersion = 63
        let title = try XCTUnwrap(legacy.runs[index].minitabGraphs?.first?.title)
        legacy.runs[index].minitabGraphs = [MinitabProjectGraph(title: title)]
        XCTAssertTrue(try SigmaProject.decode(legacy.encode()) == project)
    }

    func testPublishedFatContentMethodsAndProjectRoundTrip() throws {
        let values = [15.2, 12.4, 15.4, 16.5, 15.9, 17.1, 16.9, 14.3, 19.1, 18.2,
                      18.5, 16.3, 20, 19.2, 12.3, 12.8, 17.9, 16.3, 18.7, 16.2]
        let sheet = Worksheet(id: 1, name: "FatContent", rowCount: values.count + 1, columns: [
            Column(id: "C1", name: "Percent Fat", kind: .numeric, values: values.map(Cell.number) + [.missing])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = [
            ("NORMTEST C1;\nSPVALUE C2;\nTITLE \"Fat Content\";\nPTILES 25 50 75;\nDVALUE.", 0.33932249302216, 0.46311974161432, ""),
            ("NORMTEST C1;\nRJTEST.", 0.97978982365431, 0.1, ">"),
            ("NORMTEST C1;\nKSTEST;\nPROBABILITY.", 0.10416824098227, 0.15, ">")
        ]
        for (command, statistic, p, qualifier) in commands {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let row = try XCTUnwrap(report.minitabTables?.first?.rows.first)
            let normality = try XCTUnwrap(report.minitabTables.flatMap(NormalityTest.read))
            XCTAssertEqual(normality.plot.points.count, 20)
            XCTAssertEqual(row[2], .number(20))
            XCTAssertEqual(try XCTUnwrap(row[3].number), 16.46, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(row[5].number), statistic, accuracy: 1e-10)
            if qualifier.isEmpty {
                XCTAssertEqual(try XCTUnwrap(row[6].number), p, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.last?.values.first?.number), p, accuracy: 1e-10)
                XCTAssertEqual(report.minitabTables?.last?.rows.map { $0.first?.number }, [0.25, 0.5, 0.75])
                XCTAssertEqual(normality.graphTitle, "Fat Content")
                XCTAssertTrue(normality.labelsReferenceValues)
            } else {
                XCTAssertEqual(row[6], .text(qualifier + String(p)))
            }
            let native = SigmaProject(workbook: result.workbook, runs: result.reports)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.first?.inputs, ["Percent Fat"])
            XCTAssertEqual(reopened.runs.first?.minitabTables, report.minitabTables)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(NormalityTest.read), normality)
            XCTAssertEqual(try SigmaProject.decode(native.encode()).runs.first?.minitabTables, report.minitabTables)
        }
    }
}
