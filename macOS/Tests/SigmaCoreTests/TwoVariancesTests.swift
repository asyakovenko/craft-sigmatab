import Foundation
import XCTest
@testable import SigmaCore

final class TwoVariancesTests: XCTestCase {
    func testPlotsUseBothSamplesAndSurviveProjectExchange() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = """
            TWOVARIANCES 'Rating' 'Hospital';
              STACKED;
              STDEV;
              NODEFAULT;
              GINTERVAL;
              GHISTOGRAM;
              GINDPLOT.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.minitabTables?.count, 2)
        let summary = try XCTUnwrap(report.twoVarianceSummary)
        XCTAssertEqual(summary.samples.map(\.label), ["A", "B"])
        XCTAssertEqual(summary.ratios.map(\.label), ["Бонетт", "Левен"])
        XCTAssertEqual(try XCTUnwrap(summary.ratios.first?.lower), 0.37247022750186387, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.ratios.last?.p), 0.21411116901496924, accuracy: 1e-9)
        let graphs = try XCTUnwrap(report.minitabGraphs)
        let histogram = try XCTUnwrap(graphs.compactMap(\.histograms).flatMap { $0 }.first)
        XCTAssertEqual(histogram.panels.map(\.label), ["A", "B"])
        XCTAssertEqual(histogram.panels[0].bins.map(\.lower), histogram.panels[1].bins.map(\.lower))
        XCTAssertEqual(histogram.panels.map { $0.bins.map(\.count).reduce(0, +) }, [20, 20])
        let groups = try XCTUnwrap(graphs.compactMap(\.individualValuePlots).first?.first?.panels.first?.groups)
        XCTAssertEqual(groups.map { $0.values.count }, [20, 20])
        XCTAssertEqual(groups.first?.values.first, 81)
        XCTAssertEqual(graphs.compactMap(\.boxplots).first?.first?.panels.first?.groups.map(\.label), ["A", "B"])

        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.twoVarianceSummary, summary)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        let restored = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(restored.twoVarianceSummary, summary)
        let intervals = try XCTUnwrap(restored.minitabGraphs).flatMap { $0.individualValuePlots ?? [] }
            .filter { $0.showsIndividualSymbols == false }
        XCTAssertEqual(intervals.count, 2)
        XCTAssertEqual(intervals.first?.reference, 1)
        for (plot, expected) in zip(intervals, [summary.ratios, summary.samples]) {
            let rows = try XCTUnwrap(plot.panels.first?.groups)
            XCTAssertEqual(rows.map(\.label), expected.map(\.label))
            XCTAssertEqual(rows.map(\.mean), expected.map { Optional($0.estimate) })
            XCTAssertEqual(rows.map { $0.confidenceInterval?.lower }, expected.map(\.lower))
            XCTAssertEqual(rows.map { $0.confidenceInterval?.upper }, expected.map(\.upper))
            XCTAssertEqual(rows.map { $0.confidenceInterval?.level }, expected.map { _ in Optional(0.95) })
        }
        XCTAssertEqual(restored.minitabGraphs?.compactMap(\.histograms).flatMap { $0 }.flatMap(\.panels).map(\.bins),
                       histogram.panels.map(\.bins))
        XCTAssertEqual(restored.minitabGraphs?.flatMap { $0.individualValuePlots ?? [] }
            .first(where: { $0.showsIndividualSymbols != false })?.panels.first?.groups, groups)
        func boxGeometry(_ graphs: [MinitabProjectGraph]) -> [[Double]] {
            graphs.flatMap { $0.boxplots ?? [] }.flatMap(\.panels).flatMap(\.groups).compactMap(\.summary).map { box in
                [box.low, box.lowerQuartile, box.median, box.upperQuartile, box.high] + box.outliers.sorted()
            }
        }
        XCTAssertEqual(boxGeometry(try XCTUnwrap(restored.minitabGraphs)), boxGeometry(graphs))
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertNoThrow(try MinitabProjectWriting.encode(reopened))
    }

    func testPublishedHospitalWithBonettAndLeveneAndProjectRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let bytes = try Data(contentsOf: source)
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nSTDEV.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[1] }, [.number(20), .number(20)])
        XCTAssertEqual(try XCTUnwrap(tables[0].rows[0][4].number), 5.893082359056654, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[0].rows[1][5].number), 19.70933207416674, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), 0.6582409221864715, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 0.37247022750186387, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][3].number), 1.214985556093331, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[1][2].number), 0.3777933980238707, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[1][3].number), 1.29619362177113, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.1484651042219438, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][4].number), 0.21411116901496924, accuracy: 1e-9)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testSummaryScaleOneSidedAndNamedSamples() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "TWOVARIANCES 8 5 12 1;\nVTEST 4;\nCONFIDENCE 90;\nALTERNATIVE 1;\nSNAMES 'First' 'Second'.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[0] }, [.text("First"), .text("Second")])
        XCTAssertEqual(tables[1].rows[0][1], .number(5))
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 2.1353234077475682, accuracy: 1e-10)
        XCTAssertEqual(tables[1].rows[0][3], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][1].number), 1.25, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.3553487829397519, accuracy: 1e-12)
        let bad = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nVTEST 4;\nSTEST 2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
        let summary = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nNODEFAULT;\nGINTERVAL.",
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(summary.issue)
        XCTAssertEqual(summary.reports.first?.twoVarianceSummary?.ratios.first?.estimate, 5)
        let invalidGraph = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nGHISTOGRAM.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalidGraph.issue)
    }

    func testOneSidedVarianceIntervalExportKeepsOnlyFiniteEndpoints() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "TWOVARIANCES 8 5 12 1;\nVTEST 4;\nCONFIDENCE 90;\nALTERNATIVE 1;\nNODEFAULT;\nGINTERVAL.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let data = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let graphs = try XCTUnwrap(reopened.runs.first?.minitabGraphs)
        let plot = try XCTUnwrap(graphs.first?.individualValuePlots?.first)
        XCTAssertEqual(plot.showsIndividualSymbols, false)
        XCTAssertEqual(plot.reference, 4)
        let interval = try XCTUnwrap(plot.panels.first?.groups.first?.confidenceInterval)
        XCTAssertEqual(try XCTUnwrap(interval.lower), 2.1353234077475682, accuracy: 1e-10)
        XCTAssertNil(interval.upper)
        XCTAssertEqual(interval.level, 0.9)
        XCTAssertEqual(graphs.count, 2)
    }

    func testUnequalSamplesUseInvertedBonettTest() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let original = try WorkbookReading.read(source)
        let columns = try XCTUnwrap(original.sheets.first?.columns)
        let pairs = Array(zip(columns[0].values, columns[1].values))
        let a = Array(pairs.filter { $0.1 == .text("A") }.map { $0.0 }.dropLast(4))
        let b = pairs.filter { $0.1 == .text("B") }.map { $0.0 }
        let sheet = Worksheet(id: 1, name: "Unbalanced", rowCount: 20, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: a + Array(repeating: .missing, count: 4)),
            Column(id: "C2", name: "B", kind: .numeric, values: b)
        ])
        let result = try SessionCommands.execute("TWOVARIANCES C1 C2;\nSTEST 0.8.",
                                                 workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[1] }, [.number(16), .number(20)])
        XCTAssertEqual(tables[2].rows[0][1], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.6505491408890252, accuracy: 1e-9)
    }
}
