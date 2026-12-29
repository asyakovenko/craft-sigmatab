import Foundation
import XCTest
@testable import SigmaCore

final class AssistantMonitoringChartsTests: XCTestCase {
    func testMonitoringSignalsUseOriginalPrecisionAndSurviveReopening() throws {
        func report(_ command: String, _ x: [Double]) throws -> AnalysisRun {
            let c = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Process", rowCount: x.count, columns: [c])
            let book = Workbook(name: sheet.name, sheets: [sheet])
            let session = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(session.issue)
            let project = SigmaProject(workbook: session.workbook, runs: session.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            XCTAssertEqual(restored.workbook, book)
            let run = try XCTUnwrap(restored.runs.first)
            let charts = try XCTUnwrap(run.controlCharts)
            let count = charts.reduce(0) { $0 + $1.signals.count }
            XCTAssertEqual(run.minitabTables?.first?.rows.first?[1].number, Double(count))
            return run
        }

        for cmd in ["XXRCHART", "XXSCHART"] {
            let fixed = try report("\(cmd);\nONECOLUMN C1 2;\nFCLIMITS -2 0 3 0 1 9.",
                                   [3, 3, 3.0.nextUp, 3, -2, -2, (-2.0).nextDown, -2])
            XCTAssertEqual(fixed.controlCharts?.first?.signals.map(\.index), [2, 4])
            XCTAssertEqual(fixed.minitabTables?.first?.rows.first?[1].number, 2)
        }

        for b in [0.0, 0x1p53, -0x1p53] {
            let individuals = try report("XIMRCHART C1.", [b, b, b, b, b+4])
            XCTAssertEqual(individuals.controlCharts?.first?.signals.map(\.index), [5])
            // Each group contains -4, -2, 0, 2, 4 except group 11 shifted by 10.
            let groups = (0..<23).flatMap { i in [-4.0, -2, 0, 2, 4].map { b + $0 + (i == 10 ? 10 : 0) } }
            for cmd in ["XXRCHART", "XXSCHART"] {
                let r = try report("\(cmd);\nONECOLUMN C1 5.", groups)
                let chart = try XCTUnwrap(r.controlCharts?.first)
                XCTAssertEqual(chart.signals.map(\.index), [9, 10, 11, 20, 21, 22, 23])
                XCTAssertEqual(chart.points[10].tests, [1])
                XCTAssertEqual(chart.points[22].tests, [2, 7])
                XCTAssertEqual(r.minitabTables?.first?.rows.first?[1].number, 7)
            }
        }
    }

    func testKnownLimitsOmitLaneyAndBoxCoxThroughSession() throws {
        let measurements = [10.0, 11, 12, 30, 11, 12, 10, 12, 11, 13, 11, 12]
        let counts = [10.0, 1, 2, 4, 2, 3, 1, 4, 2, 3, 1, 2]
        let columns = [measurements, counts, Array(repeating: 100.0, count: 12)].enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: "Data \(index + 1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Monitor", rowCount: 12, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            XIMRChart C1;
              FCLimits 9 11 14 0 1 5.
            XIMRChart C1;
              Omit 4.
            XIMRChart C1;
              BoxCox 0;
              FCLimits 1 2.4 3 0 0.1 2.
            XXRChart;
              OneColumn C1 3;
              FCLimits 9 11 13 0 2 7.
            XXSChart;
              RSubgroups C1 C2.
            XPChart C2 C3;
              FCLimits 0 0.03 0.07.
            XUChart C2 100;
              Laney;
              Omit 1.
            XIMRChart C1;
              Omit 4;
              BoxCox.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.map { $0.controlCharts?.map(\.kind) ?? [] },
                       [[.individuals, .movingRange], [.individuals, .movingRange], [.individuals, .movingRange],
                        [.mean, .range], [.mean, .standardDeviation], [.p], [.laneyU], [.individuals, .movingRange]])
        let fixed = try XCTUnwrap(result.reports.first?.controlCharts?.first?.points)
        XCTAssertEqual(fixed[3].limits, .init(lower: 9, center: 11, upper: 14))
        XCTAssertEqual(fixed[3].tests, [1])
        let omitted = try XCTUnwrap(result.reports.dropFirst().first?.controlCharts?.first?.points)
        XCTAssertEqual(omitted[3].value, 30)
        XCTAssertEqual(try XCTUnwrap(omitted[3].limits?.center), 125.0 / 11.0, accuracy: 1e-12)
        let transformed = try XCTUnwrap(result.reports.dropFirst(2).first?.controlCharts?.first?.points.first?.value)
        XCTAssertEqual(transformed, log(10), accuracy: 1e-12)
        XCTAssertTrue(result.reports.last?.parameters.contains { $0.hasPrefix("Преобразование Бокса — Кокса, λ") } == true)
        let project = SigmaProject(workbook: workbook, runs: result.reports)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.map(\.controlCharts), result.reports.map(\.controlCharts))
    }
}
