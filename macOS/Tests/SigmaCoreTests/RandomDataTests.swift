import XCTest
@testable import SigmaCore

final class RandomDataTests: XCTestCase {
    func testPublishedSampleAndNormalDataUseTheMinitabSeed() throws {
        let names = ["Amal", "Ana", "Chloe", "Fin", "Joon", "Jordon", "Luis", "Michael", "Sam", "Sarah"]
        let sheet = Worksheet(id: 0, name: "Applicants", rowCount: names.count, columns: [
            Column(id: "C1", name: "Name", kind: .text, values: names.map(Cell.text)),
            Column(id: "C2", name: "ID", kind: .numeric, values: names.indices.map { .number(Double($0 + 1)) })
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let seed = try SessionCommands.execute("BASE 1", workbook: book, sheetID: 0)
        XCTAssertNil(seed.issue)
        XCTAssertEqual(seed.workbook, book)
        let sample = try SessionCommands.execute("SAMPLE 5 C1-C2 'Selected names' C4.", workbook: book,
                                                 sheetID: 0, initialRandomState: seed.randomState)
        XCTAssertNil(sample.issue)
        XCTAssertEqual(sample.worksheet.columns[2].values.prefix(5).map(\.text), ["Amal", "Luis", "Joon", "Sarah", "Ana"])
        XCTAssertEqual(sample.worksheet.columns[3].values.prefix(5).compactMap(\.number), [1, 7, 5, 10, 2])
        XCTAssertEqual(sample.worksheet.columns[2].dataRowCount, 5)
        XCTAssertEqual(sample.worksheet.columns[0], sheet.columns[0])

        let normal = try SessionCommands.execute("RANDOM 40 C3-C7;\nNORMAL 10 2.", workbook: book, sheetID: 0,
                                                 initialRandomState: seed.randomState)
        XCTAssertNil(normal.issue)
        let expected = [[10.0613, 9.5264, 7.6160], [8.4648, 7.1687, 7.8190], [7.9726, 4.4360, 11.1446],
                        [10.5831, 11.3124, 8.8531], [9.8932, 11.2211, 9.3126]]
        for (column, reference) in zip(normal.worksheet.columns.dropFirst(2), expected) {
            XCTAssertEqual(column.values.count, 40)
            for (cell, value) in zip(column.values, reference) {
                XCTAssertEqual(try XCTUnwrap(cell.number), value, accuracy: 0.000051)
            }
        }
    }

    func testRandomDataKernelsUseTheNativeDrawOrder() throws {
        let sheet = Worksheet(id: 0, name: "Random", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let u = 0.01842413735616249
        let exponential = -log(1 - u)
        let fixtures: [(String, Double)] = [
            ("UNIFORM -4 6", -4 + 10 * u),
            ("INTEGER -3 8", -3),
            ("BERNOULLI 0.01", 0),
            ("BINOMIAL 5 0.3", 3),
            ("HYPERGEOMETRIC 10 4 5", 3),
            ("POISSON 4", 1),
            ("EXPONENTIAL 3 7", 7 + 3 * exponential),
            ("CAUCHY 2 3", 2 + 3 * tan(.pi * (u - 0.5))),
            ("LAPLACE 2 3", 2 + 3 * log(2 * u)),
            ("LEXTREME 2 3", 2 - 3 * log(-log(u))),
            ("LOGISTIC 2 3", 2 + 3 * log(u / (1 - u))),
            ("LLOGISTIC 2 3 7", 7 + exp(2 + 3 * log(u / (1 - u)))),
            ("SEXTREME 2 3", 2 + 3 * log(exponential)),
            ("TRIANGULAR 2 4 8", 2 + sqrt(u * 6 * 2)),
            ("WEIBULL 2 3 7", 7 + 3 * sqrt(exponential))
        ]
        for (parameters, expected) in fixtures {
            let result = try SessionCommands.execute("BASE 1\nRANDOM 1 C1;\n  \(parameters).", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, parameters)
            let value = try XCTUnwrap(result.worksheet.columns.first?.values.first?.number, parameters)
            XCTAssertEqual(value, expected, accuracy: max(abs(expected), 1) * 1e-10, parameters)
        }
    }

    func testRandomStreamAdvancesAcrossCommandsAndOnlyForSuccessfulWrites() throws {
        let sheet = Worksheet(id: 0, name: "Data", rowCount: 3, columns: [
            Column(id: "C1", name: "Values", kind: .numeric, values: [1, 2, 3].map(Cell.number))
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let first = try SessionCommands.execute("BASE 1\nRANDOM 2 C2;\nUNIFORM.", workbook: book, sheetID: 0)
        XCTAssertNil(first.issue)
        let draws = first.worksheet.columns[1].values.prefix(2).compactMap(\.number)
        XCTAssertEqual(draws.count, 2)
        XCTAssertEqual(try XCTUnwrap(draws.first), 0.01842413735616249, accuracy: 1e-15)
        XCTAssertEqual(try XCTUnwrap(draws.last), 0.7074028243622108, accuracy: 1e-15)
        for failed in ["RANDOM 2 C3 C3;\nUNIFORM.", "SAMPLE 4 C1 C3.", "BASE 1.5"] {
            let invalid = try SessionCommands.execute(failed, workbook: first.workbook, sheetID: 0,
                                                      initialRandomState: first.randomState)
            XCTAssertNotNil(invalid.issue)
            XCTAssertEqual(invalid.workbook, first.workbook)
            XCTAssertEqual(invalid.randomState, first.randomState)
        }
        let next = try SessionCommands.execute("SAMPLE 4 C1 C1;\nREPLACE.", workbook: first.workbook, sheetID: 0,
                                                initialRandomState: first.randomState)
        XCTAssertNil(next.issue)
        XCTAssertEqual(next.worksheet.columns[0].values.compactMap(\.number), [2, 1, 1, 3])
    }
}
