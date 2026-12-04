import Foundation
import XCTest
@testable import SigmaCore

final class AssistantMonitoringChartsTests: XCTestCase {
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
