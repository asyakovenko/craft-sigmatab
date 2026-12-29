import XCTest
@testable import SigmaCore

final class ShortRunChartTests: XCTestCase {
    func testRangeRulesDistinguishTheCenterFromAdjacentMeasurements() throws {
        for method in ["EQUAL", "PROP"] {
            for estimator in ["AMR", "MMR"] {
                for adjacent in [false, true] {
                    var x = [Cell](), parts = [Cell]()
                    for i in 0..<48 {
                        let base = method == "PROP" ? (i < 24 ? 1.0 : 4.0) : 0
                        let high = method == "PROP" ? 2*base : 1
                        let right = i >= 24 && adjacent ? high.nextUp : high
                        x.append(.number(i.isMultiple(of: 2) ? base : right))
                        parts.append(.text(i < 24 ? "A" : "B"))
                    }
                    let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: x),
                                   Column(id: "C2", name: "Part", kind: .text, values: parts)]
                    let sheet = Worksheet(id: 1, name: "W", rowCount: x.count, columns: columns)
                    let cmd = "ZMRCHART C1 C2;\n\(method);\n\(estimator);\nTEST 1:8;\nPPOINTS C3-C4;\nCENLINE C5-C6."
                    let result = try SessionCommands.execute(cmd, workbook: Workbook(name: "Z", sheets: [sheet]), sheetID: 1)
                    XCTAssertNil(result.issue)
                    let charts = try XCTUnwrap(result.reports.first?.controlCharts)
                    let expected = adjacent ? Array(10...24) + Array(34...48) : []
                    XCTAssertEqual(charts[1].signals.map(\.index), expected, cmd)
                    XCTAssertTrue(charts[1].signals.allSatisfy { $0.tests == [2] })
                    if !adjacent {
                        XCTAssertTrue(charts[1].points.allSatisfy { $0.value == nil || $0.value == $0.limits?.center })
                    }
                }
            }
        }
    }

    func testProportionalRulesUseRatiosBeforeRoundingLogs() throws {
        func run(_ groups: [[Double]], _ estimator: String = "AMR") throws -> [ControlChartSeries] {
            let x = groups.flatMap { $0.map(Cell.number) }
            let ids = groups.enumerated().flatMap { i, g in g.map { _ in Cell.number(Double(i)) } }
            let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: x),
                           Column(id: "C2", name: "Part", kind: .numeric, values: ids)]
            let sheet = Worksheet(id: 1, name: "W", rowCount: x.count, columns: columns)
            let result = try SessionCommands.execute("ZMRCHART C1 C2;\nPROP;\n\(estimator);\nTEST 1:4.",
                                                     workbook: Workbook(name: "Z", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.controlCharts)
        }
        func pair(_ a: Double, _ b: Double) -> [Double] { Array(repeating: [a, b], count: 5).flatMap { $0 } }
        for method in ["AMR", "MMR"] {
            for (ratio, scale) in [(5.0, 7.0), (7.0, 3.0)] {
                let tied = try run([pair(1, ratio), pair(scale, ratio*scale)], method)
                XCTAssertEqual(tied[1].signals.map(\.index), [])
            }
            let near = try run([pair(1, 8), pair(1, 8.nextUp)], method)
            XCTAssertEqual(near[1].signals.map(\.index), [10, 20])
            let middle = try run([pair(1, 2), pair(1, 4), pair(1, 8)], method)
            XCTAssertEqual(middle[1].signals.map(\.index), [10, 30])
        }
        let centered = try run([[27, 75] + Array(repeating: 45, count: 9)])
        XCTAssertEqual(centered[0].signals.filter { $0.tests.contains(2) }.map(\.index), [])
        let edge = 9.623301432586919
        for peak in [edge.nextDown, edge] {
            let chart = try run([[1, 2, 1, peak]], "MMR")[1]
            XCTAssertEqual(chart.signals.map(\.index), peak == edge ? [4] : [])
        }
        for (rule, last) in [(3, 6), (4, 14)] {
            let values = (0...last).map { i in
                let n = rule == 3 ? i*(i+1)/2 : i/2
                return Double(sign: .plus, exponent: 7*i, significand: 1 + Double(n)*Double.ulpOfOne)
            }
            let chart = try run([values])[1]
            XCTAssertEqual(chart.points.last?.tests, [rule])
            let mixed = try run([values, Array(repeating: [1.0, 512.0], count: 16).flatMap { $0 }])[1]
            XCTAssertTrue(mixed.points[last].tests.contains(rule))
        }
    }

    func testZScoresPreserveSmallDifferencesAndStoredSignals() throws {
        // Four measurements with one nonzero adjacent difference. For PROP
        // the size of that difference changes, but cancels in the z-scores.
        let d2 = 2 / sqrt(Double.pi)
        let expected = [9.0, -3, -3, -3].map { $0 * d2 / 4 }
        for method in ["SEPARATE", "POOLED", "EQUAL", "PROP"] {
            let origins: [Double] = method == "PROP" ? [0x1p-500, 1, 0x1p53, 0x1p500] : [0, 0x1p53, -0x1p53]
            for origin in origins {
                let peak = method == "PROP" ? origin.nextUp : origin + 2
                let x = Column(id: "C1", name: "X", kind: .numeric, values: [peak, origin, origin, origin].map(Cell.number))
                let part = Column(id: "C2", name: "Part", kind: .text, values: Array(repeating: .text("A"), count: 4))
                let sheet = Worksheet(id: 1, name: "Short runs", rowCount: 4, columns: [x, part])
                let output = try SessionCommands.execute("ZMRCHART C1 C2;\n\(method);\nPPOINTS C3-C4.",
                                                         workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(output.issue, "\(method) at \(origin)")
                guard output.issue == nil else { continue }
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let restored = try SigmaProject.decode(project.encode())
                XCTAssertEqual(restored, project)
                let z = try XCTUnwrap(restored.runs.first?.controlCharts?.first)
                XCTAssertTrue(z.signals.isEmpty, "\(method) at \(origin)")
                let stored = restored.workbook.sheets[0].columns[2].values
                XCTAssertEqual(stored, z.points.map { $0.value.map(Cell.number) ?? .missing })
                XCTAssertEqual(stored.count, expected.count)
                for (value, reference) in zip(stored, expected) {
                    XCTAssertEqual(try XCTUnwrap(value.number), reference, accuracy: 1e-12)
                }
            }
        }
    }

    func testRelativeMedianRangesSurviveDistantFirstObservation() throws {
        for first in [1e4, 1e-4, 0, -1] {
            let b = 1.0
            let data = [first, b, b.nextUp, b, b.nextUp, b, b.nextUp, b]
            let x = Column(id: "C1", name: "X", kind: .numeric, values: data.map(Cell.number))
            let part = Column(id: "C2", name: "Part", kind: .text, values: Array(repeating: .text("A"), count: data.count))
            let sheet = Worksheet(id: 1, name: "Parts", rowCount: data.count, columns: [x, part])
            let book = Workbook(name: sheet.name, sheets: [sheet])
            let result = try SessionCommands.execute("ZMRCHART C1 C2;\nPROP;\nMMR;\nPPOINTS C3-C4.",
                                                     workbook: book, sheetID: 1)
            if first <= 0 {
                XCTAssertNotNil(result.issue)
                XCTAssertEqual(result.workbook, book)
                continue
            }
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let charts = try XCTUnwrap(result.reports.first?.controlCharts)
            XCTAssertEqual(charts[1].signals.map(\.index), [2])
            // Six of seven log ranges equal the median. After scaling each equals d4(2).
            for point in charts[1].points.dropFirst(2) {
                XCTAssertEqual(try XCTUnwrap(point.value), 0.954, accuracy: 1e-12)
            }
        }
    }

    func testRepeatedPartAndRunBoundaries() throws {
        let data = "X,Part\n1,A\n3,A\n8,B\n12,B\n5,A\n11,A"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Parts")
        func run(_ method: String) throws -> [ControlChartSeries] {
            let result = try SessionCommands.execute("ZMRCHART C1 C2;\n" + method + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.controlCharts)
        }
        let separate = try run("SEPARATE"), pooled = try run("POOLED")
        let d2 = 2 / sqrt(Double.pi)
        // All A observations share mean 5, while the runs have mean ranges of 2 and 6.
        XCTAssertEqual(try XCTUnwrap(separate[0].points[0].value), -2 * d2, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(pooled[0].points[0].value), -d2, accuracy: 1e-10)
        XCTAssertEqual(pooled[1].points.filter { $0.value == nil }.map(\.index), [1,3,5])
        let common = try run("EQUAL;\nMMR")
        XCTAssertEqual(try XCTUnwrap(common[1].points[1].limits?.center), 0.954, accuracy: 0.001)

        let stored = try SessionCommands.execute("ZMRCHART C1 C2;\nPOOLED;\nPPOINTS C3-C4;\nCENLINE C5-C6.",
                                                 workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(stored.issue)
        XCTAssertEqual(stored.reports.first?.worksheetRevision, stored.worksheet.dataRevision)
        let overwritten = try SessionCommands.execute("ZMRCHART C1 C2;\nPPOINTS C1 C3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(overwritten.issue)
        XCTAssertNotEqual(overwritten.reports.first?.worksheetRevision, overwritten.worksheet.dataRevision)
        let columns = stored.worksheet.columns
        guard columns.count == 6 else { return XCTFail("Ожидались четыре выходных столбца.") }
        XCTAssertEqual(columns[3].values, pooled[1].points.map { $0.value.map(Cell.number) ?? .missing })
        XCTAssertEqual(columns[4].values, Array(repeating: .number(0), count: 6))
    }
}
