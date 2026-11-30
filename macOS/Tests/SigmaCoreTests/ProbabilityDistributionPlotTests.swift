import XCTest
@testable import SigmaCore

final class ProbabilityDistributionPlotTests: XCTestCase {
    func testDocumentedNormalMiddleAndDiscreteRightTailSurviveProjectExport() throws {
        let workbook = try DelimitedWorkbook.read(Data("Value,Mass\n0,0.2\n4,0.3\n9,0.5".utf8), name: "DPLOT")
        let command = """
            DPLOT;
            DISTRIBUTION;
            NORMAL 12 0.25;
            SHADE 4;
            SHTYPE 2;
            SHVALUE 11.5 12.5;
            DISTRIBUTION;
            DISCRETE C1 C2;
            SHADE 1;
            SHTYPE 2;
            SHVALUE 4.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: file)
        let tables = try XCTUnwrap(WorkbookReading.openProject(file).runs.first?.minitabTables)
        let plot = try XCTUnwrap(ProbabilityDistributionPlot(tables: tables))
        XCTAssertEqual(plot.series.map(\.discrete), [false, true])
        XCTAssertEqual(plot.series[0].points.filter { $0.shadedRegion == 1 }.first?.x, 11.5)
        XCTAssertEqual(plot.series[0].points.filter { $0.shadedRegion == 1 }.last?.x, 12.5)
        XCTAssertEqual(plot.series[1].points.filter { $0.shadedRegion == 1 }.map(\.x), [4, 9])
        let regions = tables.filter { $0.headers == ["Нижняя граница", "Верхняя граница", "Вероятность"] }
        XCTAssertEqual(regions.count, 2)
        let middle = try XCTUnwrap(regions.first?.rows.first)
        XCTAssertEqual(middle[0], .number(11.5))
        XCTAssertEqual(middle[1], .number(12.5))
        XCTAssertEqual(try XCTUnwrap(middle[2].number), 0.9544997361036416, accuracy: 1e-12)
        let right = try XCTUnwrap(regions.last?.rows.first)
        XCTAssertEqual(right[0], .number(4))
        XCTAssertEqual(try XCTUnwrap(right[2].number), 0.8, accuracy: 1e-12)
    }

    func testProbabilityInputUsesRightTailAndSplitsBothTails() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "DPLOT")
        let command = """
            DPLOT;
            DISTRIBUTION;
            NORMAL 0 1;
            SHADE 3;
            SHTYPE 1;
            SHVALUE 0.05;
            DISTRIBUTION;
            EXPONENTIAL 2 3;
            SHADE 1;
            SHTYPE 1;
            SHVALUE 0.01.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let normalTails = try XCTUnwrap(tables.first { $0.section == "Оба хвоста" }).rows
        XCTAssertEqual(normalTails.count, 2)
        XCTAssertEqual(try XCTUnwrap(normalTails[0][1].number), -1.959963984540054, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(normalTails[1][0].number), 1.959963984540054, accuracy: 1e-10)
        for row in normalTails {
            XCTAssertEqual(try XCTUnwrap(row[2].number), 0.025, accuracy: 1e-10)
        }
        let exponential = try XCTUnwrap(tables.first { $0.section == "Правый хвост" }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(exponential[0].number), 3 - 2 * log(0.01), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(exponential[2].number), 0.01, accuracy: 1e-12)
        let invalid = try SessionCommands.execute("DPLOT;\nDISTRIBUTION;\nNORMAL 0 1;\nSHADE 4;\nSHVALUE 0.8 0.2.",
                                                  workbook: workbook, sheetID: 0)
        XCTAssertTrue(invalid.issue?.contains("границы области") == true)
    }

    func testAllDistributionsCanBeComparedOrShownSeparately() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,P\n1,1".utf8), name: "DPLOT")
        let options = """
            NORMAL 0 1; UNIFORM -1 1; EXPONENTIAL 3; LOGISTIC 0 1; LAPLACE 0 1; CAUCHY 0 1;
            LNORMAL 0 1 2; LLOGISTIC 0 1; WEIBULL 0.5 2; GAMMA 2 2; BETA 0.5 0.5;
            TRIANGULAR 0 1 2; BINOMIAL 10 0.5; POISSON 2; GEOMETRIC 0.5; NEGBINOMIAL 0.5 2;
            CHISQUARE 2; F 3 10; T 3; DISCRETE C1 C2; INTEGER -2 2; HYPERGEOMETRIC 10 2 3;
            LEXTREME 0 1; SEXTREME 0 1
            """
        let blocks = options.split(separator: ";").map {
            "DISTRIBUTION;\n" + $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        XCTAssertEqual(blocks.count, ContinuousDistribution.allCases.count)
        let command = "DPLOT;\n" + blocks.joined(separator: ";\n")
        let combined = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: 0)
        XCTAssertNil(combined.issue)
        XCTAssertEqual(combined.reports.count, 1)
        let plot = try XCTUnwrap(combined.reports.first?.minitabTables.flatMap(ProbabilityDistributionPlot.init))
        XCTAssertEqual(plot.series.count, blocks.count)
        XCTAssertTrue(plot.series.allSatisfy { $0.points.contains { $0.height > 0 } })
        let separate = try SessionCommands.execute(command + ";\nSEPARATE.", workbook: workbook, sheetID: 0)
        XCTAssertNil(separate.issue)
        XCTAssertEqual(separate.reports.count, blocks.count)
    }
}
