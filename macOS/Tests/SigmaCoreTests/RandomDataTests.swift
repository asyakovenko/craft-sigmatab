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

    func testMultivariateNormalMatchesPublishedCorrelatedRows() throws {
        let sheet = Worksheet(id: 0, name: "Correlated normal data", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let source = """
            SET C1
            2 100.1 151.3
            END
            READ 3 3 M1
            13.0321 2.6544 0.0899
            2.6544 6.5883 1.4438
            0.0899 1.4438 12.2219
            END
            BASE 5
            RANDOM 18 C6-C8;
              MNORMAL C1 M1.
            """
        let result = try SessionCommands.execute(source, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let expected = [[1.61033, 0.45883, -0.46745], [99.192, 96.093, 101.041], [148.814, 144.679, 148.936]]
        for (offset, values) in expected.enumerated() {
            let column = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C\(offset + 6)" })
            XCTAssertEqual(column.dataRowCount, 18)
            for (cell, reference) in zip(column.values, values) {
                XCTAssertEqual(try XCTUnwrap(cell.number), reference, accuracy: offset == 0 ? 0.0000051 : 0.00051)
            }
        }
        let invalid = try SessionCommands.execute("RANDOM 2 C9 C10;\n  MNORMAL C1 M1.", workbook: result.workbook, sheetID: 0,
                                                  initialRandomState: result.randomState)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.randomState, result.randomState)
        XCTAssertEqual(invalid.workbook, result.workbook)
    }

    func testLognormalDrawsReuseTheNativeNormalPair() throws {
        let sheet = Worksheet(id: 0, name: "Lognormal", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let output = try SessionCommands.execute("BASE 1\nRANDOM 4 C1;\n  LNORMAL 2 0.5 3.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let values = try XCTUnwrap(output.worksheet.columns.first?.values)
        let normals = [0.0306380308970736, -0.236800664354922, -1.191982020702, 0.818436333505924]
        for (observed, normal) in zip(values, normals) {
            XCTAssertEqual(try XCTUnwrap(observed.number), 3 + exp(2 + 0.5 * normal), accuracy: 1e-11)
        }
    }

    func testDiscreteRowsUseTheNativeAliasOrder() throws {
        let sheet = Worksheet(id: 0, name: "Discrete", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let source = """
            SET C1
            0 1 2 3 4
            END
            SET C2
            0.03 0.13 0.70 0.10 0.04
            END
            BASE 1
            RANDOM 5 C3;
              DISCRETE C1 C2.
            """
        let result = try SessionCommands.execute(source, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last?.values.compactMap(\.number), [2, 3, 2, 2, 2])
    }

    func testNativeBetaGammaBranchesAndDerivedDistributions() throws {
        let sheet = Worksheet(id: 0, name: "Additional generators", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        func run(_ distribution: String, seed: Int = 1) throws -> SessionCommands.Result {
            try SessionCommands.execute("BASE \(seed)\nRANDOM 1 C1;\n  \(distribution).", workbook: book, sheetID: 0)
        }
        let fixtures: [(String, Double)] = [
            ("BETA 2 3", 0.047064004784034136),
            ("BETA 0.65 3", 0.127781819073319),
            ("BETA 3 0.65", 0.8722181809266809),
            ("GAMMA 0.6 3 7", 7 + 3 * 0.001792021638142556),
            ("GAMMA 1 1", 0.018595975696411162),
            ("GAMMA 2.5 1", 2.919969697482598),
            ("GAMMA 4 1", 4.391103237201397),
            ("GAMMA 5 1", 9.143209677439089),
            ("GAMMA 12 1", 18.347601575581283),
            ("CHISQUARE 5", 2 * 2.919969697482598),
            ("F 4 6", 1.5 * 0.047064004784034136 / (1 - 0.047064004784034136)),
            ("GEOMETRIC .5;\n  NONEVENT", 0),
            ("GEOMETRIC .5;\n  TOTAL", 1)
        ]
        for (distribution, expected) in fixtures {
            let result = try run(distribution)
            XCTAssertNil(result.issue, distribution)
            let value = try XCTUnwrap(result.worksheet.columns.first?.values.first?.number, distribution)
            XCTAssertEqual(value, expected, accuracy: 1e-11, distribution)
        }
        let tail = try run("GAMMA 32 1", seed: 220)
        XCTAssertNil(tail.issue)
        XCTAssertEqual(try XCTUnwrap(tail.worksheet.columns.first?.values.first?.number), 51.51160264670248, accuracy: 1e-11)
        let f = try run("F 1 6")
        let t = try run("T 6")
        let tValue = try XCTUnwrap(t.worksheet.columns.first?.values.first?.number)
        XCTAssertEqual(tValue * tValue, try XCTUnwrap(f.worksheet.columns.first?.values.first?.number), accuracy: 1e-12)
        let negative = try run("NEGBINOMIAL .25 3;\n  NONEVENT")
        let total = try run("NEGBINOMIAL .25 3;\n  TOTAL")
        XCTAssertNil(negative.issue)
        XCTAssertNil(total.issue)
        XCTAssertEqual(try XCTUnwrap(negative.worksheet.columns.first?.values.first?.number) + 3,
                       try XCTUnwrap(total.worksheet.columns.first?.values.first?.number))
        XCTAssertEqual(negative.randomState, total.randomState)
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
