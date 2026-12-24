import XCTest
@testable import SigmaCore

final class FullyNestedANOVATests: XCTestCase {
    func testNestedCommandMultipleResponsesAndInvalidModels() throws {
        let book = try DelimitedWorkbook.read(Data("""
            First,Second,Site,Batch
            5,8,A,1
            3,2,A,1
            6,3,A,2
            4,5,A,2
            5,8,A,2
            5,9,B,1
            4,5,B,2
            6,4,B,2
            5,4,B,3
            3,6,B,3
            4,5,B,3
            6,7,B,3
            ,9,B,3
            """.utf8), name: "Nested")
        let sheet = book.sheets[0]
        let output = try SessionCommands.execute("NESTED C1-C2='Site' C4.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 2)
        XCTAssertEqual(output.workbook, book)
        for (index, report) in output.reports.enumerated() {
            let result = try XCTUnwrap(report.fullyNestedANOVA)
            XCTAssertEqual(result.missing, index == 0 ? 1 : 0)
            XCTAssertFalse(result.balanced)
            XCTAssertTrue(result.rows.allSatisfy { $0.f == nil && $0.p == nil })
            XCTAssertEqual(result, try FullyNestedANOVA.fit(response: sheet.columns[index], factors: Array(sheet.columns[2...3])))
            XCTAssertEqual(report.minitabSourceColumns, ["C\(index + 1)", "C3", "C4"])
        }
        let project = SigmaProject(workbook: book, runs: output.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        for args in ["C1", "C1 = ", "C1 C1 = C3", "C1 = C3 C3", "C1 = C1", "C1 = C3 = C4",
                     "C1 C3 = C4", "C1 = C3; OMIT 2", "C1-C51 = C3", "C1 = C3-C12"] {
            let invalid = try SessionCommands.execute("NESTED \(args).", workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(invalid.issue, args)
            XCTAssertTrue(invalid.reports.isEmpty, args)
            XCTAssertEqual(invalid.workbook, book)
        }
    }

    func testPublishedRandomFactorsAndReplicatedError() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_NESTED_SAMPLES"] else {
            throw XCTSkip("MINITAB_NESTED_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("FurnaceTemperature.MWX")
        let workbook = try WorkbookReading.read(url)
        let columns = try XCTUnwrap(workbook.sheets.first).columns
        let factors = Array(columns[1...4])
        let result = try FullyNestedANOVA.fit(response: columns[0], factors: factors)

        let session = try SessionCommands.execute("NEST C1 = C2-C5.", workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(session.issue)
        XCTAssertEqual(session.reports.first?.fullyNestedANOVA, result)
        XCTAssertTrue(result.balanced)
        XCTAssertEqual(result.observations, 192)
        XCTAssertEqual(result.missing, 0)
        XCTAssertEqual(result.rows.map(\.source), ["Plant", "Operator", "Shift", "Batch"])
        XCTAssertEqual(result.rows.map(\.df), [3, 12, 48, 128])
        for (row, expected) in zip(result.rows, [731.515625, 499.8125, 1534.9166666666667, 1588]) {
            XCTAssertEqual(row.sumSquares, expected, accuracy: 1e-8)
        }
        for (row, expected) in zip(result.rows, [5.8543203702, 1.3025137087, 2.5775258886]) {
            XCTAssertEqual(try XCTUnwrap(row.f), expected, accuracy: 1e-9)
        }
        XCTAssertEqual(try XCTUnwrap(result.rows[0].p), 0.01058510606, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.rows[1].p), 0.24829841779, accuracy: 1e-10)
        XCTAssertNil(result.rows[3].f)
        XCTAssertNil(result.rows[3].p)
        for (row, expected) in zip(result.rows, [4.2122395833, 0.8061342593, 6.5237268519, 12.40625]) {
            XCTAssertEqual(row.varianceComponent, expected, accuracy: 1e-9)
        }
        XCTAssertEqual(result.totalVariance, 23.9483506944, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(result.rows[3].share), 0.5180419378, accuracy: 1e-9)
        for (row, expected) in zip(result.rows, [[48.0, 12, 3, 1], [0, 12, 3, 1], [0, 0, 3, 1], [0, 0, 0, 1]]) {
            for (coefficient, target) in zip(row.expectedMeanSquare, expected) {
                XCTAssertEqual(coefficient, target, accuracy: 1e-10)
            }
        }

        let replicated = try FullyNestedANOVA.fit(response: columns[0], factors: Array(factors.dropLast()))
        XCTAssertEqual(replicated.rows.last?.source, "Ошибка")
        XCTAssertEqual(replicated.rows.map(\.df), result.rows.map(\.df))
        for (withError, batch) in zip(replicated.rows, result.rows) {
            XCTAssertEqual(withError.varianceComponent, batch.varianceComponent, accuracy: 1e-9)
        }
        let run = AnalysisRun(title: "Fully nested", worksheet: "Furnace", inputs: [], metrics: [], fullyNestedANOVA: result)
        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testUnbalancedNestingAndNegativeMoments() throws {
        let a = Column(id: "A", name: "Site", kind: .text,
                       values: Array(repeating: .text("N"), count: 5) + Array(repeating: .text("S"), count: 7) + [.text("unused")])
        let b = Column(id: "B", name: "Lot", kind: .numeric,
                       values: [1.0, 1, 2, 2, 2, 1, 2, 2, 3, 3, 3, 3, 1].map(Cell.number))
        let y = Column(id: "Y", name: "Value", kind: .numeric,
                       values: [5.0, 3, 6, 4, 5, 5, 4, 6, 5, 3, 4, 6].map(Cell.number) + [.missing])
        let result = try FullyNestedANOVA.fit(response: y, factors: [a, b])

        XCTAssertFalse(result.balanced)
        XCTAssertEqual(result.observations, 12)
        XCTAssertEqual(result.missing, 1)
        XCTAssertEqual(result.rows.map(\.df), [1, 3, 7])
        XCTAssertTrue(result.rows.allSatisfy { $0.f == nil && $0.p == nil })
        XCTAssertEqual(result.rows[0].expectedMeanSquare[0], 5.833333333333333, accuracy: 1e-11)
        XCTAssertEqual(result.rows[0].expectedMeanSquare[1], 2.766666666666666, accuracy: 1e-11)
        XCTAssertEqual(result.rows[1].expectedMeanSquare[1], 2.133333333333334, accuracy: 1e-11)
        XCTAssertEqual(result.rows[0].varianceComponent, -0.0341836734694, accuracy: 1e-11)
        XCTAssertEqual(result.rows[1].varianceComponent, -0.4821428571429, accuracy: 1e-11)
        XCTAssertEqual(result.rows[2].varianceComponent, 1.5714285714286, accuracy: 1e-11)
        XCTAssertEqual(result.rows.map(\.share), [0, 0, 1])
        XCTAssertNil(result.rows[0].standardDeviation)
        XCTAssertEqual(result.totalSS, 12.6666666666667, accuracy: 1e-11)
        XCTAssertThrowsError(try FullyNestedANOVA.fit(response: y, factors: [a, a]))
    }

    func testDefinedMomentsWithZeroDenominator() throws {
        let a = Column(id: "A", name: "A", kind: .numeric, values: [1.0, 1, 2, 2].map(Cell.number))
        let y = Column(id: "Y", name: "Y", kind: .numeric, values: [2.0, 2, 4, 4].map(Cell.number))
        let result = try FullyNestedANOVA.fit(response: y, factors: [a])
        XCTAssertTrue(result.balanced)
        XCTAssertNil(result.rows[0].f)
        XCTAssertNil(result.rows[0].p)
        XCTAssertEqual(result.rows[0].varianceComponent, 2, accuracy: 1e-12)
        XCTAssertEqual(result.rows[1].varianceComponent, 0, accuracy: 1e-12)
    }
}
