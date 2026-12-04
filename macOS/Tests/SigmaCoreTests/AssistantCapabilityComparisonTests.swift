import XCTest
@testable import SigmaCore

final class AssistantCapabilityComparisonTests: XCTestCase {
    func testReplayComparesThreeModelsAndRoundTripsReport() throws {
        let measurements = [7.8, 8.5, 10.1, 12.2, 11.8, 8.9, 13.4, 11.3, 8.2, 11.8, 9.7, 10]
        let samples = [measurements, measurements.map { 10 + ($0 - 10) / 2 },
                       [7, 6, 5, 8, 6, 4, 7, 5, 6, 7, 5, 6], [2, 3, 2, 2, 3, 2, 4, 1, 3, 2, 2, 2],
                       Array(repeating: 200, count: 12)]
        let sheet = Worksheet(id: 1, name: "Stages", rowCount: 12, columns: samples.enumerated().map { offset, values in
            Column(id: "C\(offset + 1)", name: "Sample \(offset + 1)", kind: .numeric, values: values.map(Cell.number))
        })
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            XCapa;
              Baseline;
                OneColumn C1 1;
              Improved;
                OneColumn C2 1;
              LSpec 6;
              USpec 14.
            XBCapa;
              Baseline C3 100;
              Improved C4 100;
              Maximum 10.
            XPCapa;
              Baseline C3 100;
              Improved C4 C5;
              Laney;
              Maximum 0.1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        let continuous = try XCTUnwrap(result.reports.first)
        let binomial = try XCTUnwrap(result.reports.dropFirst().first)
        let poisson = try XCTUnwrap(result.reports.dropFirst(2).first)
        func values(_ report: AnalysisRun, _ label: String) throws -> [Double] {
            let row = try XCTUnwrap(report.minitabTables?.first?.rows.first { $0.first == .text(label) })
            return row.compactMap(\.number)
        }
        let ppk = try values(continuous, "Ppk")
        XCTAssertGreaterThan(ppk[1], ppk[0])
        let deviations = try values(continuous, "Стандартное отклонение")
        XCTAssertEqual(deviations[1], deviations[0] / 2, accuracy: 1e-12)
        let ppm = try values(continuous, "Ожидаемо вне допуска, PPM")
        XCTAssertLessThan(ppm[1], ppm[0])
        XCTAssertEqual(continuous.controlCharts?.first?.points.filter { $0.startsStage == true }.map(\.stage), ["До", "После"])
        let percent = try values(binomial, AttributeCapability.Model.binomial.rateLabel)
        XCTAssertEqual(percent[0], 72.0 / 12, accuracy: 1e-12)
        XCTAssertEqual(percent[1], 28.0 / 12, accuracy: 1e-12)
        let rate = try values(poisson, AttributeCapability.Model.poisson.rateLabel)
        XCTAssertEqual(rate[0], 72.0 / 1200, accuracy: 1e-12)
        XCTAssertEqual(rate[1], 28.0 / 2400, accuracy: 1e-12)
        XCTAssertEqual(poisson.controlCharts?.map(\.kind), [.u, .laneyU])
        XCTAssertEqual(try XCTUnwrap(binomial.minitabTables?[1].rows[0].last?.number), 4.125925265689787e-6, accuracy: 1e-15)
        XCTAssertEqual(try XCTUnwrap(poisson.minitabTables?[1].rows[0].last?.number), 3.212925491969365e-15, accuracy: 1e-23)
        XCTAssertNotNil(continuous.minitabTables?[1].rows[1].last?.number)
        let project = SigmaProject(workbook: workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }
}
