import XCTest
@testable import SigmaCore

final class MARSRegressionTests: XCTestCase {
    func testBackwardPruningMatchesNativeRegularizedRefits() throws {
        let x = (0..<32).map { $0 & 1 == 0 ? -1.0 : 1.0 }
        let contrast = (0..<32).map { $0 & 2 == 0 ? -1.0 : 1.0 }
        let w = (0..<32).map { $0 & 4 == 0 ? -1.0 : 1.0 }
        let gap = 0.02
        let z = x.indices.map { x[$0] + gap * contrast[$0] }
        let weightOfW = sqrt(4 / (1 + gap * gap) - 4e-7)
        let y = x.indices.map { 2 * contrast[$0] + weightOfW * w[$0] }
        let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
                       Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
                       Column(id: "C3", name: "Z", kind: .numeric, values: z.map(Cell.number)),
                       Column(id: "C4", name: "W", kind: .numeric, values: w.map(Cell.number))]
        let book = Workbook(name: "Backward pruning", sheets: [.init(id: 1, name: "Data", rowCount: y.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2-C4;\nNTRANSFORM C2-C4;\nBFUNCTIONS 3;\nNTEST."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let path = try XCTUnwrap(result.reports.first?.fittedMARS?.selection)
        XCTAssertEqual(path.basis.count, 3)
        let candidate = path.candidates[2]
        let remaining = candidate.terms.compactMap { path.basis[$0].column }
        XCTAssertEqual(Set(remaining), [1, 2])
        let wIndex = try XCTUnwrap(remaining.firstIndex(of: 2)) + 1
        // W is orthogonal to Z. Its normalized basis is (W + 1) / 2.
        XCTAssertEqual(candidate.coefficients[wIndex], 2 * weightOfW / (1 + 1e-7), accuracy: 1e-12)
    }

    func testForwardGrowthStopsAtEffectiveDegreesOfFreedom() throws {
        let x = (0..<8).map { $0 & 1 == 0 ? -1.0 : 1.0 }
        let z = (0..<8).map { $0 & 2 == 0 ? -1.0 : 1.0 }
        let w = (0..<8).map { $0 & 4 == 0 ? -1.0 : 1.0 }
        let v = zip(x, z).map(*)
        let y = x.indices.map { 8 * x[$0] + 4 * z[$0] + 2 * w[$0] + v[$0] }
        for (firstWeight, linearOnly, expected) in [(1.0, "", 1), (1.0, ";\nNTRANSFORM C2-C5", 3),
                                                     (1.0, ";\nNTRANSFORM C2 C3", 2), (16.0, "", 0)] {
            let columns = [
                Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
                Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
                Column(id: "C3", name: "Z", kind: .numeric, values: z.map(Cell.number)),
                Column(id: "C4", name: "W", kind: .numeric, values: w.map(Cell.number)),
                Column(id: "C5", name: "V", kind: .numeric, values: v.map(Cell.number)),
                Column(id: "C6", name: "Weight", kind: .numeric, values: x.indices.map { .number($0 == 0 ? firstWeight : 1) })
            ]
            let book = Workbook(name: "Forward growth", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2-C5;\nWEIGHT C6;\nBFUNCTIONS 7;\nNTEST" + linearOnly + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let model = try XCTUnwrap(result.reports.first?.fittedMARS)
            XCTAssertEqual(model.selection?.basis.count, expected)
            XCTAssertEqual(model.factors.count, expected)
        }
    }

    func testForwardSelectionKeepsFirstPredictorWithinRelativeTolerance() throws {
        let x = (0..<24).map { $0.isMultiple(of: 2) ? 1.0 : -1.0 }
        let z = (0..<24).map { ($0 / 2).isMultiple(of: 2) ? 1.0 : -1.0 }
        for (difference, expected) in [(2e-13, 0), (2e-12, 1)] {
            let columns = [
                Column(id: "C1", name: "Y", kind: .numeric, values: zip(x, z).map { .number($0 + (1 + difference) * $1) }),
                Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
                Column(id: "C3", name: "Z", kind: .numeric, values: z.map(Cell.number))
            ]
            let book = Workbook(name: "Near ties", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2 C3;\nBFUNCTIONS 1;\nNTEST."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let model = try XCTUnwrap(result.reports.first?.fittedMARS)
            XCTAssertEqual(model.factors, [.hinge(column: expected, knot: -1, direction: 1, scale: 2)])
        }
    }

    func testFinalSelectionUsesRelativeComparisonAtSmallResponseScale() throws {
        let x = (1...12).map(Double.init)
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: x.map { .number($0 * 1e-9) }),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
        ]
        let book = Workbook(name: "Small responses", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nBFUNCTIONS 1;\nNTEST."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let model = try XCTUnwrap(result.reports.first?.fittedMARS)
        XCTAssertEqual(model.factors.count, 1)
        XCTAssertEqual(model.trainingR2, 1, accuracy: 1e-13)
    }

    func testForwardKnotPairMustImproveOnLinearEntryAtEffectiveSampleSize() throws {
        let x = (1...25).map(Double.init)
        for (curvature, oddWeight, weightScale, expectedTerms) in [
            (0.10, 1.0, 1.0, 1), (0.20, 1.0, 1.0, 2),
            (0.08, 9.0, 1.0, 1), (0.10, 9.0, 1.0, 2), (0.10, 9.0, 10.0, 2)
        ] {
            let columns = [
                Column(id: "C1", name: "Y", kind: .numeric, values: x.map { value in
                    let even = Int(value).isMultiple(of: 2)
                    return .number(2 * value + curvature * abs(value - 13) + (even ? 1 : -1))
                }),
                Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
                Column(id: "C3", name: "W", kind: .numeric, values: x.map {
                    .number(weightScale * (Int($0).isMultiple(of: 2) ? 1 : oddWeight))
                })
            ]
            let book = Workbook(name: "Pair comparison", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nWEIGHT C3;\nBFUNCTIONS 2;\nMINOBS 1;\nNTEST."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let model = try XCTUnwrap(result.reports.first?.fittedMARS)
            XCTAssertEqual(model.factors.count, expectedTerms, "curvature=\(curvature), oddWeight=\(oddWeight)")
        }
    }

    func testForwardSelectionRequiresSixPositiveWeightRows() throws {
        let x = (1...7).map(Double.init)
        for supportedRows in [5, 6] {
            let columns = [
                Column(id: "C1", name: "Y", kind: .numeric, values: x.map { .number(2 * $0) }),
                Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
                Column(id: "C3", name: "W", kind: .numeric,
                       values: x.map { .number($0 <= Double(supportedRows) ? 1 : 0) })
            ]
            let book = Workbook(name: "Support", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nWEIGHT C3;\nBFUNCTIONS 1;\nNTEST."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let model = try XCTUnwrap(result.reports.first?.fittedMARS)
            XCTAssertEqual(model.factors.count, supportedRows == 5 ? 0 : 1)
            XCTAssertEqual(model.trainingMAD, supportedRows == 5 ? 2.4 : 3e-7 / (1 + 1e-7), accuracy: 1e-12)
        }
    }

    func testContinuousPredictorEntersWithLinearTermOrHingePair() throws {
        let x = (1...25).map(Double.init)
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: x.map { .number(abs($0 - 16)) }),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
        ]
        let book = Workbook(name: "Entry type", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nMINOBS 1;\nNTEST"
        for settings in ["BFUNCTIONS 1", "BFUNCTIONS 6;\nNTRANSFORM 'X'"] {
            let result = try SessionCommands.execute(command + ";\n" + settings + ".", workbook: book, sheetID: 1)
            if let issue = result.issue {
                XCTFail(issue)
                continue
            }
            let model = try XCTUnwrap(result.reports.first?.fittedMARS)
            XCTAssertEqual(model.factors, [.hinge(column: 0, knot: 1, direction: 1, scale: 24)])
            let midpoint = try model.predict([.number(13)])
            let endpoints = try (model.predict([.number(1)]) + model.predict([.number(25)])) / 2
            XCTAssertEqual(midpoint, endpoints, accuracy: 1e-12)
        }
        let unconstrained = try SessionCommands.execute(command + ";\nBFUNCTIONS 2.", workbook: book, sheetID: 1)
        XCTAssertNil(unconstrained.issue)
        let hingePair = try XCTUnwrap(unconstrained.reports.first?.fittedMARS)
        XCTAssertEqual(hingePair.factors.count, 2)
        XCTAssertLessThan(hingePair.trainingMAD, 1e-6)
        let invalid = try SessionCommands.execute(command + ";\nNTRANSFORM C1.", workbook: book, sheetID: 1)
        XCTAssertNotNil(invalid.issue)
    }

    func testForwardKnotScanKeepsLargerKnotWhenGainsTie() throws {
        let x = (Array(-32 ... -1) + Array(1...32)).map(Double.init)
        let y = x.map { Cell.number(max(0, abs($0) - 3)) }
        let book = Workbook(name: "Tied knots", sheets: [
            .init(id: 1, name: "Data", rowCount: x.count, columns: [
                Column(id: "C1", name: "Y", kind: .numeric, values: y),
                Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
            ])
        ])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nMINOBS 1;\nBFUNCTIONS 2;\nNTEST."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let path = try XCTUnwrap(result.reports.first?.fittedMARS?.selection)
        XCTAssertEqual(path.basis, [.hinge(column: 0, knot: 1, direction: 1, scale: 64),
                                    .hinge(column: 0, knot: 1, direction: -1, scale: 64)])
    }

    func testForwardLinearEntryUsesRelativeRankTolerance() throws {
        let x = (Array(-32 ... -1) + Array(1...32)).map(Double.init)
        for (perturbation, expectedCount) in [(0.01, 1), (0.04, 2)] {
            let columns = [
                Column(id: "C1", name: "Y", kind: .numeric, values: x.map { .number(10 * $0 - 0.5 * abs($0)) }),
                Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
                Column(id: "C3", name: "Z", kind: .numeric, values: x.map { .number($0 + perturbation * abs($0)) })
            ]
            let book = Workbook(name: "Relative rank", sheets: [
                .init(id: 1, name: "Data", rowCount: x.count, columns: columns)
            ])
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2 C3;\nNTRANSFORM C2 C3;\nBFUNCTIONS 2;\nNTEST."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let basis = try XCTUnwrap(result.reports.first?.fittedMARS?.selection?.basis)
            XCTAssertEqual(basis.count, expectedCount)
            XCTAssertEqual(basis.first?.column, 0)
        }
    }

    func testForwardRepeatedPredictorCanEnterWithSingleHinge() throws {
        let coordinates = (Array(-32 ... -1) + Array(1...32)).map(Double.init)
        let x = coordinates.flatMap { [$0, $0] }
        let y = x.enumerated().map { row, value in
            Cell.number(10 * value + 0.3 * max(value - 1, 0) + (row.isMultiple(of: 2) ? 10 : -10))
        }
        let book = Workbook(name: "Repeated predictor", sheets: [
            .init(id: 1, name: "Data", rowCount: x.count, columns: [
                .init(id: "C1", name: "Y", kind: .numeric, values: y),
                .init(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
            ])
        ])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nMINOBS 1;\nBFUNCTIONS 3;\nNTEST."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let basis = try XCTUnwrap(result.reports.first?.fittedMARS?.selection?.basis)
        XCTAssertEqual(basis, [.hinge(column: 0, knot: -32, direction: 1, scale: 64),
                               .hinge(column: 0, knot: 1, direction: 1, scale: 64)])
    }

    func testForwardCategorySearchUsesProjectedGainForEachRemainingLevel() throws {
        let offsets = [-2.0, -7, 0, 15, 0, -1]
        let effects = [6.0, 5, 3, 2, 8, -3]
        let rows = offsets.indices.flatMap { level in
            (0..<16).map { (level, offsets[level] + Double($0) / 4) }
        }
        let book = Workbook(name: "Category search", sheets: [
            .init(id: 1, name: "Data", rowCount: rows.count, columns: [
                Column(id: "C1", name: "Y", kind: .numeric, values: rows.map { .number(10 * $0.1 + effects[$0.0]) }),
                Column(id: "C2", name: "X", kind: .numeric, values: rows.map { .number($0.1) }),
                Column(id: "C3", name: "Group", kind: .numeric, values: rows.map { .number(Double($0.0)) })
            ])
        ])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\nNTRANSFORM C2;\nMINOBS 1;\nBFUNCTIONS 2;\nNTEST."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let path = try XCTUnwrap(result.reports.first?.fittedMARS?.selection)
        XCTAssertEqual(path.basis.count, 2)
        XCTAssertEqual(path.basis.last, .categories(column: 1, levels: [.number(3), .number(5)]))
    }

    func testForwardLimitCountsBothSidesOfACategoricalSplit() throws {
        let rows = Array(0..<64)
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: rows.map { .number(Double(10 * ($0 & 1) + 3 * (($0 >> 1) & 1))) }),
            Column(id: "C2", name: "Category", kind: .numeric, values: rows.map { .number(Double($0 & 1)) }),
            Column(id: "C3", name: "Other", kind: .numeric, values: rows.map { .number(Double(($0 >> 1) & 1)) })
        ]
        let book = Workbook(name: "Categorical limit", sheets: [
            .init(id: 1, name: "Data", rowCount: rows.count, columns: columns)
        ])
        for (limit, expectedColumns) in [(1, [0]), (2, [0]), (3, [0, 1])] {
            let command = "MARS;\nRESPONSE C1;\nCATEGORICAL C2 C3;\nMINOBS 1;\nBFUNCTIONS \(limit);\nNTEST."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let path = try XCTUnwrap(result.reports.first?.fittedMARS?.selection)
            XCTAssertEqual(path.basis.compactMap(\.column), expectedColumns, "BFUNCTIONS \(limit)")
        }
    }

    func testNoValidationUsesNativeKnotSpacing() throws {
        let x = (1...25).map(Double.init)
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: x.map { .number(abs($0 - 16)) }),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
        ]
        let book = Workbook(name: "Knot spacing", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
        // The native forward scan visits 17, 13, 9 by default and includes 16 with MINOBS 1 or 3.
        for (minimum, knot) in [(0, 17.0), (1, 16.0), (3, 16.0)] {
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nBFUNCTIONS 2;\nMINOBS \(minimum);\nNTEST."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            if let issue = result.issue { return XCTFail(issue) }
            let fitted = try XCTUnwrap(result.reports.first?.fittedMARS)
            let knots = fitted.factors.compactMap { factor -> Double? in
                if case .hinge(_, let knot, _, _) = factor { return knot }
                return nil
            }
            XCTAssertEqual(knots, [knot, knot])
        }
    }

    func testRandomTestAssignmentsMatchMinitabAmongEligibleRows() throws {
        let cases: [(Int, Double, Int, [Int], Set<Int>)] = [
            (14, 0.3, 12, [5], [2, 7]),
            (19, 0.5, 12345, [1, 2, 4, 6, 8, 9, 11, 12, 13, 16], []),
            (40, 0.3, 2147483646, [2, 6, 7, 12, 14, 16, 23, 25, 28, 34, 38, 40], [])
        ]
        for (count, fraction, seed, testRows, excluded) in cases {
            let rows = 1...count
            let columns = [
                Column(id: "C1", name: "Y", kind: .numeric, values: rows.map { $0 == 2 && excluded.contains($0) ? .missing : .number(Double($0)) }),
                Column(id: "C2", name: "X", kind: .numeric, values: rows.map { .number(Double($0)) }),
                Column(id: "C3", name: "W", kind: .numeric, values: rows.map { .number($0 == 7 && excluded.contains($0) ? 0 : 1) })
            ]
            let book = Workbook(name: "Holdout", sheets: [.init(id: 1, name: "Data", rowCount: count, columns: columns)])
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nWEIGHT C3;\nTEST \(fraction);\nRANDOMIZE \(seed);\nSSAMPLE 'Sample_Id';\nSFIT 'Fits'."
            let fit = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            if let issue = fit.issue { return XCTFail(issue) }
            let assigned = try XCTUnwrap(fit.worksheet.columns.first { $0.name == "Sample_Id" })
            XCTAssertEqual(assigned.kind, .text)
            XCTAssertEqual(assigned.values, rows.map {
                if excluded.contains($0) { return Cell.missing }
                return .text(testRows.contains($0) ? "Test" : "Training")
            })
            XCTAssertEqual(fit.worksheet.columns.first { $0.name == "Fits" }?.kind, .numeric)
        }
    }

    func testPredictorsCompleteInTrainingUseTrainingReplacements() throws {
        let initialColumns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: [10, 30, 14, 34, 38, 18, 14, 36].map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric,
                   values: [.number(0), .number(0), .number(2), .number(2), .number(4), .number(4), .missing, .number(3)]),
            Column(id: "C3", name: "Group", kind: .text,
                   values: [.text("A"), .text("Z"), .text("A"), .text("Z"), .text("Z"), .text("A"), .missing, .text("Z")]),
            Column(id: "C4", name: "Sample", kind: .numeric, values: [0, 0, 0, 0, 0, 0, 1, 1].map(Cell.number))
        ]
        let trainingRows = 24
        let columns = initialColumns.map { source in
            var column = source
            // Keep enough observations on both sides of the categorical split.
            let repeated = Array(repeating: Array(source.values.prefix(6)), count: trainingRows / 6)
            column.values = repeated.flatMap { $0 } + Array(source.values.dropFirst(6))
            return column
        }
        let book = Workbook(name: "Missing", sheets: [
            .init(id: 1, name: "Data", rowCount: trainingRows + 2, columns: columns)
        ])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\nTEST C4 1;\nSMARS."
        let fitted = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        if let issue = fitted.issue { return XCTFail(issue) }
        let model = try XCTUnwrap(fitted.reports.first?.fittedMARS)
        XCTAssertEqual(model.factors.count, 2)
        XCTAssertEqual(try XCTUnwrap(model.testMAD), 11e-7 / (1 + 1e-7), accuracy: 1e-10)
        let missingFit = 24 - 10 / (1 + 1e-7)
        XCTAssertEqual(try XCTUnwrap(model.fits[trainingRows]), missingFit, accuracy: 1e-10)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: fitted.workbook, runs: fitted.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let predicted = try SessionCommands.execute("MSPREDICT 1;\nKPREDICTORS * *;\nSFIT 'Forecast'.",
                                                     workbook: reopened.workbook, sheetID: reopened.workbook.sheets[0].id,
                                                     availableModels: reopened.runs)
        if let issue = predicted.issue { return XCTFail(issue) }
        let forecast = try XCTUnwrap(predicted.worksheet.columns.first { $0.name == "Forecast" }?.values.first?.number)
        XCTAssertEqual(forecast, missingFit, accuracy: 1e-10)
    }

    func testMissingIndicatorEntersWithItsPredictor() throws {
        let x = [-5, -4, -3, -2, -1, 1, 2, 3, 4, 5].map(Double.init)
        let y = x.map { 100 + 2 * $0 } + [100, 100]
        let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
                       Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number) + [.missing, .missing],
                              storedRowCount: y.count)]
        let book = Workbook(name: "Missing", sheets: [.init(id: 1, name: "Data", rowCount: y.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nNTEST;\nBFUNCTIONS 2;\nSMARS."
        let fitted = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        if let issue = fitted.issue { return XCTFail(issue) }
        let model = try XCTUnwrap(fitted.reports.first?.fittedMARS)
        XCTAssertTrue(model.factors.contains(.observed(column: 0)))
        XCTAssertLessThan(model.trainingMAD, 2e-6)
        XCTAssertEqual(try model.predict([.missing]), 100, accuracy: 1e-6)

        let alternative = try SessionCommands.execute("SAMARS 1 2.", workbook: fitted.workbook, sheetID: 1,
                                                      availableModels: fitted.reports)
        XCTAssertNil(alternative.issue)
        let report = try XCTUnwrap(alternative.reports.first)
        let reducedModel = try XCTUnwrap(report.fittedMARS)
        XCTAssertEqual(reducedModel.factors.count, 1)
        XCTAssertFalse(reducedModel.factors.contains(.observed(column: 0)))
        XCTAssertEqual(try reducedModel.predict([.missing]), reducedModel.coefficients[0], accuracy: 1e-12)
        let equation = try XCTUnwrap(report.minitabTables?.first { $0.title == "Уравнение регрессии" })
        XCTAssertTrue(equation.rows[1][0].text.contains("× I(X не пропущен)"))
        let indicators = try XCTUnwrap(report.minitabTables?.first { $0.title == "Индикаторы пропусков" })
        XCTAssertEqual(indicators.rows, [[.text("I(X не пропущен)"), .number(1), .number(0)]])
    }

    func testInteractionScopeAndPredictionAfterOpeningMPX() throws {
        let x = (0...10).flatMap { Array(repeating: Double($0), count: 4) }
        let group = (0...10).flatMap { _ in ["A", "A", "B", "B"] }
        let auxiliary = (0...10).flatMap { _ in [0.0, 1.0, 0.0, 1.0] }
        let y = zip(x, group).map { 4 + ($1 == "B" ? 27 : 2) * $0 }
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C3", name: "Group", kind: .text, values: group.map(Cell.text)),
            Column(id: "C4", name: "Auxiliary", kind: .numeric, values: auxiliary.map(Cell.number))
        ]
        let workbook = Workbook(name: "Interaction", sheets: [.init(id: 1, name: "Data", rowCount: y.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2 C4;\nCATEGORICAL C3;\nNTEST;\nBFUNCTIONS 12;\nMINOBS 1;\nSMARS;"
        let fitted = try SessionCommands.execute(command + "\nSINTERACT 2 C2 C3.", workbook: workbook, sheetID: 1)
        if let issue = fitted.issue { return XCTFail(issue) }
        let model = try XCTUnwrap(fitted.reports.first?.fittedMARS)
        XCTAssertLessThan(model.trainingMAD, 2e-5)
        XCTAssertTrue(model.factors.map { $0.label(model.inputs) }.contains { $0.contains(" × ") })

        for setting in ["NINTERACT", "SINTERACT 2 C2 C4"] {
            let excluded = try SessionCommands.execute(command + "\n\(setting).", workbook: workbook, sheetID: 1)
            if let issue = excluded.issue { return XCTFail(issue) }
            XCTAssertGreaterThan(try XCTUnwrap(excluded.reports.first?.fittedMARS).trainingMAD, 15)
        }

        let project = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let forecast = try SessionCommands.execute("MSPREDICT 1;\nKPREDICTORS 8.5 0 'B';\nSFIT 'Forecast'.",
                                                     workbook: reopened.workbook, sheetID: reopened.workbook.sheets[0].id,
                                                     availableModels: reopened.runs)
        if let issue = forecast.issue { return XCTFail(issue) }
        let expected = try model.predict([.number(8.5), .number(0), .text("B")])
        XCTAssertEqual(expected, 233.5, accuracy: 5e-5)
        XCTAssertEqual(try XCTUnwrap(forecast.worksheet.columns.first { $0.name == "Forecast" }?.values.first?.number),
                       expected, accuracy: 1e-12)
    }

    func testInteractionOrderLimitsFourPredictorProduct() throws {
        // Eight repetitions of each combination give a three-predictor parent enough support to expand.
        let rows = (0..<128).map { mask in (0..<4).map { Double((mask >> $0) & 1) } }
        let y = rows.map { x -> Double in
            let pair = x[0] * x[1]
            let triple = pair * x[2]
            return 2 + 4 * x[0] + 6 * pair + 8 * triple + 16 * triple * x[3]
        }
        var columns = [Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number))]
        for index in 0..<4 {
            columns.append(Column(id: "C\(index + 2)", name: "X\(index + 1)", kind: .numeric,
                                  values: rows.map { .number($0[index]) }))
        }
        let workbook = Workbook(name: "Interaction", sheets: [.init(id: 1, name: "Data", rowCount: y.count, columns: columns)])
        let base = "MARS;\nRESPONSE C1;\nCONTINUOUS C2-C5;\nNTEST;\nMINOBS 1;"
        for order in [3, 4] {
            let result = try SessionCommands.execute(base + "\nSINTERACT \(order).", workbook: workbook, sheetID: 1)
            if let issue = result.issue { return XCTFail(issue) }
            let model = try XCTUnwrap(result.reports.first?.fittedMARS)
            if order == 4 {
                XCTAssertLessThan(model.trainingMAD, 1e-6)
            } else {
                XCTAssertGreaterThan(model.trainingMAD, 0.1)
            }
            XCTAssertEqual(model.factors.map { $0.atoms.count }.max(), order)
        }
    }

    func testCrossValidationScoresHeldOutRows() throws {
        let y: [Double] = [1, 2, 3, 11, 12, 13, 21, 22, 23]
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: y.map { _ in .number(1) }),
            Column(id: "C3", name: "Fold", kind: .text,
                   values: ["A", "A", "A", "B", "B", "B", "C", "C", "C"].map(Cell.text))
        ]
        let workbook = Workbook(name: "Example", sheets: [.init(id: 1, name: "Series", rowCount: y.count, columns: columns)])
        let specified = try SessionCommands.execute(
            "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCVTEST C3;\nGFIT;\nGRBOX;\nRTYPE 2;\nTPERROR 100;\nSMARS.",
            workbook: workbook, sheetID: 1
        )
        if let issue = specified.issue { return XCTFail(issue) }
        let model = try XCTUnwrap(specified.reports.first?.fittedMARS)
        XCTAssertEqual(try XCTUnwrap(model.testMAD), 92.0 / 9, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(model.testR2), 1 - 1_356.0 / 606, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(model.fits.first ?? nil), 12, accuracy: 1e-12)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: specified.workbook, runs: specified.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.first?.minitabGraphs, specified.reports.first?.minitabGraphs)
        let alternative = try SessionCommands.execute("SAMARS 1 1.", workbook: restored.workbook,
                                                       sheetID: try XCTUnwrap(restored.workbook.sheets.first?.id),
                                                       availableModels: restored.runs)
        if let issue = alternative.issue { return XCTFail(issue) }
        for report in [try XCTUnwrap(specified.reports.first), try XCTUnwrap(alternative.reports.first)] {
            let metrics = Dictionary(uniqueKeysWithValues: report.metrics.map { ($0.name, $0.value) })
            XCTAssertEqual(try XCTUnwrap(metrics["MSE обучения"]), 606.0 / 9, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(metrics["RMSE обучения"]), sqrt(606.0 / 9), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(metrics["MSE проверки"]), 1_356.0 / 9, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(metrics["RMSE проверки"]), sqrt(1_356.0 / 9), accuracy: 1e-12)
        }
        let heldOut: [Double] = [17, 17, 17, 12, 12, 12, 7, 7, 7]
        let originalFit = try XCTUnwrap(specified.reports.first?.minitabGraphs?.compactMap(\.xy).last)
        let originalBox = try XCTUnwrap(specified.reports.first?.minitabGraphs?.compactMap(\.boxplots).first?.first)
        XCTAssertEqual(originalFit.equalityLine, true)
        XCTAssertEqual(originalFit.separatePanels, true)
        XCTAssertEqual(originalFit.series[0].points.map(\.y), Array(repeating: 12, count: y.count))
        XCTAssertEqual(originalFit.series[1].points.map(\.x), y)
        for (point, expected) in zip(originalFit.series[1].points, heldOut) {
            XCTAssertEqual(point.y, expected, accuracy: 1e-12)
        }
        XCTAssertEqual(originalBox.valueAxis, "Процентные остатки")
        let percentageResiduals = try XCTUnwrap(originalBox.panels[0].groups[1].observations)
        XCTAssertEqual(percentageResiduals.count, y.count)
        for (actual, expected) in zip(percentageResiduals, zip(y, heldOut).map({ 100 * (($0 - $1) / $0) })) {
            XCTAssertEqual(actual, expected, accuracy: 1e-12)
        }
        let errorTable = try XCTUnwrap(specified.reports.first?.minitabTables?.last)
        XCTAssertEqual(errorTable.title, MARSPercentError.title)
        let firstRow = try XCTUnwrap(errorTable.rows.first)
        XCTAssertEqual(firstRow.suffix(4).first, .number(1))
        XCTAssertEqual(try XCTUnwrap(firstRow.suffix(3).first?.number), 100 * (256.0 / 1356), accuracy: 1e-10)
        for report in [restored.runs.first, alternative.reports.first] {
            XCTAssertEqual(report?.minitabGraphs?.compactMap(\.xy).last, originalFit)
            XCTAssertEqual(report?.minitabGraphs?.compactMap(\.boxplots).first?.first, originalBox)
            XCTAssertEqual(report?.minitabTables?.last, errorTable)
        }
        let filtered = try SessionCommands.execute("MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nNTEST;\nNODEFAULT;\nGFIT.",
                                                   workbook: workbook, sheetID: 1)
        if let issue = filtered.issue { return XCTFail(issue) }
        XCTAssertEqual(filtered.reports.first?.minitabGraphs?.count, 1)
        XCTAssertEqual(filtered.reports.first?.minitabGraphs?.first?.xy?.series.count, 1)
        XCTAssertNil(filtered.reports.first?.minitabTables)
    }

    func testSelectionGraphUsesCriterionAndSurvivesMPX() throws {
        let rows = Array(1...24)
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: rows.map { .number(Double(3 * $0 + ($0 % 2))) }),
            Column(id: "C2", name: "X", kind: .numeric, values: rows.map { .number(Double($0)) }),
            Column(id: "C3", name: "Sample", kind: .numeric, values: rows.map { .number($0.isMultiple(of: 4) ? 1 : 0) })
        ]
        let workbook = Workbook(name: "Selection graph", sheets: [
            .init(id: 1, name: "Data", rowCount: rows.count, columns: columns)
        ])
        let base = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nBFUNCTIONS 3"
        let defaultOutput = try SessionCommands.execute(base + ";\nNTEST.", workbook: workbook, sheetID: 1)
        XCTAssertNil(defaultOutput.issue)
        let report = try XCTUnwrap(defaultOutput.reports.first)
        let model = try XCTUnwrap(report.fittedMARS)
        let path = try XCTUnwrap(model.selection)
        let rSquared = try XCTUnwrap(report.minitabGraphs?.first?.xy)
        XCTAssertEqual(rSquared.yAxis, "R² (%)")
        XCTAssertEqual(rSquared.series.count, 1)
        XCTAssertEqual(rSquared.series[0].points.map(\.x), path.candidates.indices.map(Double.init))
        XCTAssertEqual(rSquared.series[0].points.map(\.y), path.candidates.map { max(0, $0.trainingR2) * 100 })
        XCTAssertEqual(rSquared.referenceX, Double(model.factors.count))

        let graphOnly = try SessionCommands.execute(base + ";\nTEST C3 1;\nMAD;\nNODEFAULT;\nGRSQ.",
                                                    workbook: workbook, sheetID: 1)
        if let issue = graphOnly.issue { return XCTFail(issue) }
        let graphReport = try XCTUnwrap(graphOnly.reports.first)
        let chart = try XCTUnwrap(graphReport.minitabGraphs?.first?.xy)
        let selected = try XCTUnwrap(graphReport.fittedMARS)
        let candidates = try XCTUnwrap(selected.selection?.candidates)
        XCTAssertTrue(graphReport.metrics.isEmpty)
        XCTAssertNil(graphReport.minitabTables)
        XCTAssertEqual(chart.yAxis, "MAD")
        XCTAssertEqual(chart.series.map(\.label), ["Обучение", "Тестовая выборка"])
        XCTAssertEqual(chart.series[1].points.map(\.y), candidates.compactMap(\.testMAD))
        XCTAssertEqual(chart.referenceX, Double(selected.factors.count))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: graphOnly.workbook, runs: graphOnly.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertNotNil(reopened.runs.first?.fittedMARS)
        XCTAssertEqual(reopened.runs.first?.minitabGraphs?.first?.xy, chart)
        XCTAssertEqual(reopened.runs.first?.metrics, [])
        XCTAssertNil(reopened.runs.first?.minitabTables)
    }

    func testForwardPenaltiesChangeTheWinningPredictor() throws {
        func firstPredictor(_ columns: [Column], rows: Int, command: String) throws -> Int {
            let workbook = Workbook(name: "MARS penalties", sheets: [.init(id: 1, name: "Data", rowCount: rows, columns: columns)])
            let output = try SessionCommands.execute(command, workbook: workbook, sheetID: 1)
            if let issue = output.issue { throw SigmaError.invalid(issue) }
            let basis = try XCTUnwrap(output.reports.first?.fittedMARS?.selection?.basis)
            return try XCTUnwrap(basis.first(where: { if case .observed = $0 { return false }; return true })?.column)
        }

        let missingRows = Array(0..<40)
        let y = missingRows.map { $0.isMultiple(of: 2) ? 1.0 : -1.0 }
        let noisy = missingRows.map { index in y[index] + (index % 4 < 2 ? 2 : -2) }
        let missing = [
            Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C2", name: "Sparse", kind: .numeric, values: missingRows.map { $0 % 4 >= 2 ? .number(y[$0]) : .missing }),
            Column(id: "C3", name: "Full", kind: .numeric, values: noisy.map(Cell.number))
        ]
        let missingCommand = "MARS;\nRESPONSE C1;\nCONTINUOUS C2 C3;\nNTRANSFORM C2 C3;\nMINOBS 1;\nBFUNCTIONS 2;\nNTEST"
        XCTAssertEqual(try firstPredictor(missing, rows: 40, command: missingCommand + "."), 0)
        XCTAssertEqual(try firstPredictor(missing, rows: 40, command: missingCommand + ";\nMPENALTY 2."), 1)

        let categoryRows = Array(0..<96)
        let signal = categoryRows.map { ($0 / 8).isMultiple(of: 2) ? 1.0 : -1.0 }
        let response = categoryRows.map { index in signal[index] + (index.isMultiple(of: 2) ? 0.5 : -0.5) }
        let continuous = categoryRows.map { index in signal[index] + (index % 4 < 2 ? 1 : -1) }
        let category = [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Continuous", kind: .numeric, values: continuous.map(Cell.number)),
            Column(id: "C3", name: "Levels", kind: .numeric, values: categoryRows.map { .number(Double($0 / 8)) })
        ]
        let categoryCommand = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\nNTRANSFORM C2;\nMINOBS 1;\nBFUNCTIONS 2;\nNTEST"
        XCTAssertEqual(try firstPredictor(category, rows: 96, command: categoryCommand + "."), 1)
        XCTAssertEqual(try firstPredictor(category, rows: 96, command: categoryCommand + ";\nCPENALTY 5."), 0)
    }

    func testPreservesNativeMARSModelMemberWithItsUnchangedSource() throws {
        let rows = (1...9).map { Cell.number(Double($0)) }
        let sample: [Cell] = [.text("Training"), .text("Test"), .text("Training"), .missing,
                              .text("Training"), .text("Test"), .text("Training"), .text("Test"), .text("Training")]
        let sheet = Worksheet(id: 1, name: "Data", rowCount: rows.count, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: Array(rows.prefix(3)) + [.missing] + rows.dropFirst(3).dropLast()),
            Column(id: "C2", name: "Predictor", kind: .numeric, values: rows),
            Column(id: "C3", name: "Category", kind: .text, values: ["B", "B", "A", "B", "A", "A", "B", "A", "B"].map(Cell.text)),
            Column(id: "C4", name: "Sample_Id", kind: .text, values: sample)
        ])
        let workbook = Workbook(name: "Native MARS contract", sheets: [sheet])
        var report = AnalysisRun(title: "MARS Regression", worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: ["Response", "Predictor", "Category"],
                                 parameters: [], metrics: [])
        report.minitabTables = [.init(section: nil, title: "Model Summary", headers: ["Statistic", "Training"],
                                      rows: [[.text("R-squared"), .number(100)]])]
        report.minitabCommandLines = ["MARS;", "RESPONSE C1;", "CONTINUOUS C2;", "CATEGORICAL C3;", "SMARS."]
        report.minitabSourceColumns = ["C1", "C2", "C3"]
        let template = try MinitabProjectWriting.encode(.init(workbook: workbook, runs: [report]))
        let zip = try WorkbookReading.Zip(template, malformed: WorkbookReading.archiveError)
        let rootKey = "project_metadata_20.json"
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: zip.contents(at: rootKey)) as? [String: Any])
        var models = try XCTUnwrap(root["Models"] as? [String: Any])
        var types = try XCTUnwrap(models["Items"] as? [[String: Any]])
        let family = try XCTUnwrap(types.firstIndex { $0["Type"] as? String == "MarsRegression" })
        let commands = try XCTUnwrap(root["Commands"] as? [String: Any])
        let entries = try XCTUnwrap(commands["Items"] as? [[String: Any]])
        let command = try XCTUnwrap(entries.first)
        let commandID = try XCTUnwrap(command["Id"] as? String)
        let sheetID = try XCTUnwrap(command["InputWorksheet"] as? String)
        let columnIDs = try XCTUnwrap(command["DependentColumns"] as? [String])
        let member = "models/22/MarsRegression7/23/.json"
        types[family]["NextTreeId"] = 11
        types[family]["Items"] = [["Id": 7, "Columns": [], "Data": "/models/22/MarsRegression7/23/", "Class_Version": [2]] as [String: Any]]
        models["Items"] = types
        root["Models"] = models
        let terms: [(Int, Bool, Int, Bool, Double, [Int])] = [
            (0, true, 0, false, 0, [1]), (0, false, 1, false, 2, []),
            (0, false, 0, true, 4, []), (1, false, 0, false, 0, [0]),
            (1, false, 2, false, 0, [1]), (0, true, 0, false, 0, [0])
        ]
        let basis = terms.enumerated().map { index, term -> [String: Any] in
            ["number": index + 1, "source_predictor": term.0, "missing_variable_indicator": term.1,
             "parent_bf": term.2, "reversed_sense": term.3, "knot": term.4, "knot_levels": term.5]
        }
        let native: [String: Any] = ["Model": [
            "metadata": ["worksheet_id": sheetID, "command_id": commandID, "model_type": "mars_regression",
                         "output_group": [["output_group_id": commandID]]],
            "model_information": ["input_state": [
                "max_basis_functions": 12, "criteria": "mean_absolute_deviation",
                "storage": ["store_fits": true, "store_residuals": true, "store_percent_residuals": true, "store_sample": true]
            ]],
            "variables": ["target": ["name": "Response", "id": columnIDs[0], "variable_id": 1, "data_type": "numeric"],
                          "predictors": [
                              ["name": "Category", "id": columnIDs[2], "variable_id": 3, "data_type": "text",
                               "user_predictor_order": 1, "scoring_index": 1],
                              ["name": "Predictor", "id": columnIDs[1], "variable_id": 2, "data_type": "numeric",
                               "user_predictor_order": 0, "scoring_index": 0]
                          ]],
            "post_analysis_data": ["mars_model": ["initialized": true, "n_true_predictors": 2,
                "optimal_model_index": 1, "basis_functions": basis, "predictor_imputed_value": [3.0, 1.0], "mvi_index": [3, 0],
                "test_method": "test_sample", "row_indices": ["training": [0, 2, 4, 6, 8], "test": [1, 5, 7]],
                "model_meta_data": ["predictors": [
                    ["variable_type": "continuous", "number_of_classes": 0, "class_map": []],
                    ["variable_type": "discrete_string", "number_of_classes": 2,
                     "string_classes": ["A", "B"], "class_map": [0, 2, 1]]
                ]],
                "sub_models": [["intercept": 5.0, "initialized": true, "n_basis_functions": 0,
                                "rsq_learn": 0.0, "mad_learn": 2.2, "mse_learn": 6.2,
                                "rsq_test": 0.0, "mad_test": 5.0 / 3.0, "mse_test": 13.0 / 3.0],
                               ["intercept": 10.0, "initialized": true, "n_basis_functions": 5,
                                "rsq_learn": 0.4, "mad_learn": 1.5, "rsq_test": 0.3, "mad_test": 1.25]],
                "basis_function_coefficients": [["coefficients": [0, 0, 0, 0, 0, 0]],
                                                ["coefficients": [0, 3, -1, 2, 4, 5]]]]]
        ]]
        let payload = try JSONSerialization.data(withJSONObject: native, options: [.sortedKeys])
        let unchanged = try zip.entries.keys.filter { $0 != rootKey }.map { ("/" + $0, try zip.contents(at: $0)) }
        let document = try MinitabWorksheetWriting.archive([("/" + rootKey, root)], preserving: unchanged + [("/" + member, payload)])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try document.write(to: file)
        let opened = try WorkbookReading.openProject(file)
        XCTAssertFalse(opened.workbook.unhandled.contains(Workbook.unsupportedModels))
        let saved = try MinitabProjectWriting.encode(opened)
        let result = try WorkbookReading.Zip(saved, malformed: WorkbookReading.archiveError)
        XCTAssertEqual(try result.contents(at: member), payload)
        let savedMetadata = try XCTUnwrap(JSONSerialization.jsonObject(with: result.contents(at: rootKey)) as? [String: Any])
        XCTAssertEqual((savedMetadata["Models"] as? NSDictionary), models as NSDictionary)
        let loadedSheet = try XCTUnwrap(opened.workbook.sheets.first)
        let predict = "MSPREDICT 7;\nKPREDICTORS 3 'A';\nKPREDICTORS 3 'B';\nKPREDICTORS * 'A'."
        let predicted = try SessionCommands.execute(predict, workbook: opened.workbook, sheetID: loadedSheet.id,
                                                     availableModels: opened.runs)
        XCTAssertNil(predicted.issue)
        XCTAssertEqual(predicted.reports.first?.minitabTables?.first?.rows.compactMap { $0.last?.number }, [16, 14, 14])
        let byColumn = try SessionCommands.execute("MSPREDICT 7;\nCPREDICTORS C2 C3.", workbook: opened.workbook,
                                                   sheetID: loadedSheet.id, availableModels: opened.runs)
        XCTAssertNil(byColumn.issue)
        XCTAssertEqual(byColumn.worksheet.columns.last?.values[4].number, 31)
        XCTAssertEqual(byColumn.worksheet.columns.last?.values.first?.number, 9)
        let roundTrip = try SigmaProject.decode(opened.encode())
        let reopened = try SessionCommands.execute("MSPREDICT 7;\nKPREDICTORS * 'B'.", workbook: roundTrip.workbook,
                                                    sheetID: loadedSheet.id, availableModels: roundTrip.runs)
        XCTAssertNil(reopened.issue)
        XCTAssertEqual(reopened.reports.first?.minitabTables?.first?.rows.first?.last?.number, 16)
        let unknown = try SessionCommands.execute("MSPREDICT 7;\nKPREDICTORS 3 'Unknown'.", workbook: opened.workbook,
                                                   sheetID: loadedSheet.id, availableModels: opened.runs)
        XCTAssertNotNil(unknown.issue)
        let fit = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nNTEST;\nSMARS."
        let next = try SessionCommands.execute(fit, workbook: opened.workbook, sheetID: loadedSheet.id,
                                              availableModels: opened.runs)
        XCTAssertNil(next.issue)
        XCTAssertEqual(next.reports.first?.marsObjectID, 11)

        var savedModel = try XCTUnwrap(roundTrip.runs.first { $0.marsObjectID == 7 })
        savedModel.minitabCommandLines = ["MARS;", "NODEFAULT;", "GRSQ;", "GFIT;", "TMETHOD;", "TRESPONSE;", "TSUMMARY;", "TPERROR 50."]
        let alternative = try SessionCommands.execute("SAMARS 7 1.", workbook: roundTrip.workbook,
                                                      sheetID: loadedSheet.id, availableModels: [savedModel])
        XCTAssertNil(alternative.issue)
        let reportWithHoldout = try XCTUnwrap(alternative.reports.first)
        XCTAssertEqual(reportWithHoldout.minitabTables?.map(\.title), ["Сводка модели", MARSPercentError.title])
        let summary = try XCTUnwrap(reportWithHoldout.minitabTables?.first)
        XCTAssertEqual(summary.rows.first { $0.first == .text("Максимум базисных функций") }?[1], .number(12))
        let selection = try XCTUnwrap(reportWithHoldout.minitabGraphs?.first { $0.xy?.referenceX == 0 }?.xy)
        XCTAssertEqual(selection.yAxis, "MAD")
        XCTAssertEqual(selection.series.map { $0.points.map(\.y) }, [[2.2, 1.5], [5.0 / 3.0, 1.25]])
        let groups = try XCTUnwrap(reportWithHoldout.minitabGraphs?.first { $0.xy?.equalityLine == true }?.xy?.series)
        XCTAssertEqual(groups.map(\.label), ["Обучение", "Тестовая выборка"])
        XCTAssertEqual(groups.map { $0.points.map(\.x) }, [[1, 3, 4, 6, 8], [2, 5, 7]])
        let errors = try XCTUnwrap(reportWithHoldout.minitabTables?.first { $0.title == MARSPercentError.title }?.rows.last)
        let expected = [50.0, 3, 93.54838709677419, 81.81818181818181, 92.36641221374045, 2, 100, 100, 100]
        XCTAssertEqual(errors.count, expected.count)
        for (actual, reference) in Swift.zip(errors, expected) {
            XCTAssertEqual(try XCTUnwrap(actual.number), reference, accuracy: 1e-10)
        }
        savedModel.minitabCommandLines = ["MARS;", "NODEFAULT;", "SSAMPLE C4."]
        let storedOnly = try SessionCommands.execute("SAMARS 7 1.", workbook: roundTrip.workbook,
                                                     sheetID: loadedSheet.id, availableModels: [savedModel])
        XCTAssertNil(storedOnly.issue)
        XCTAssertNil(storedOnly.reports.first?.minitabGraphs)
        let stored = Array(storedOnly.worksheet.columns.dropFirst(loadedSheet.columns.count))
        XCTAssertEqual(stored.map(\.name), ["Fit[1]", "Resid[1]", "PResid[1]"])
        XCTAssertEqual(storedOnly.worksheet.columns.first { $0.id == "C4" }?.values, sample)
        XCTAssertEqual(stored.first?.values, [.number(5), .number(5), .number(5), .missing] + Array(repeating: .number(5), count: 5))
        XCTAssertEqual(stored.dropFirst().first?.values, [.number(-4), .number(-3), .number(-2), .missing] + (-1...3).map { .number(Double($0)) })
        let percent = try XCTUnwrap(stored.last?.values)
        XCTAssertEqual(percent.first, .number(-400))
        XCTAssertEqual(percent[3], .missing)
        XCTAssertEqual(percent.last, .number(37.5))

        var detached = opened
        detached.runs = []
        XCTAssertThrowsError(try MinitabProjectWriting.encode(detached))
        var changed = opened
        var edited = loadedSheet
        try edited.editCell(row: 0, columnID: "C2", text: "11")
        try changed.workbook.replaceSheet(edited)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(changed))
    }

    func testImportsOriginalMARSReportChartsFromInjectionProcess() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let imported = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let run = try XCTUnwrap(imported.runs.first { $0.marsObjectID == 1 })
        let graphs = try XCTUnwrap(run.minitabGraphs)
        XCTAssertEqual(graphs.map(\.title), ["R-squared vs Number of Basis Functions Plot",
                                              "Relative Variable Importance", "Scatterplot of Response Fits vs Actual Values"])

        let selection = try XCTUnwrap(graphs[0].xy)
        XCTAssertTrue(selection.connected)
        XCTAssertEqual(selection.referenceX, 8)
        XCTAssertEqual(selection.series.map(\.label), ["Training", "Cross-validation"])
        XCTAssertEqual(selection.series.map { $0.points.count }, [20, 20])
        XCTAssertEqual(selection.series[0].points[1], .init(x: 1, y: 75.79472562661019))
        XCTAssertEqual(selection.series[1].points[1], .init(x: 1, y: 72.20709006344596))

        let importance = try XCTUnwrap(graphs[1].bars)
        XCTAssertEqual(importance.horizontal, true)
        XCTAssertEqual(importance.categories, ["Mold Temperature", "Injection Pressure", "Cooling Temperature", "Injection Temperature"])
        XCTAssertEqual(importance.values, [[100, 38.71852096573332, 4.021837821766652, 2.9216785897271054]])

        let fits = try XCTUnwrap(graphs[2].xy)
        XCTAssertEqual(fits.equalityLine, true)
        XCTAssertEqual(fits.separatePanels, true)
        XCTAssertEqual(fits.series.map(\.label), ["Training", "Cross-validation"])
        XCTAssertEqual(fits.series.map { $0.points.count }, [1_408, 1_408])
        XCTAssertEqual(fits.series[0].points.first, .init(x: 0.54983, y: 0.561586232589993))
        XCTAssertEqual(fits.series[1].points.first?.y, 0.5559688763902803)

        let saved = try SigmaProject.decode(imported.encode())
        XCTAssertEqual(saved.runs.first { $0.marsObjectID == 1 }?.minitabGraphs, graphs)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(saved).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let importedBlobs = try XCTUnwrap(run.minitabGraphCommand?.blobs)
        XCTAssertEqual(Set(importedBlobs.keys), ["blobs/blob51", "blobs/blob52"])
        let restored = try XCTUnwrap(reopened.runs.first { $0.marsObjectID == 1 })
        XCTAssertEqual(restored.minitabGraphs, graphs)
        XCTAssertEqual(restored.minitabGraphCommand?.blobs, importedBlobs)
    }

    func testSelectsAlternateMARSFromOfficialInjectionProcessProject() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let imported = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let project = try SigmaProject.decode(imported.encode())
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let original = try XCTUnwrap(project.runs.first { $0.marsObjectID == 1 })
        XCTAssertEqual(original.marsAlternativeModelIndices, (1...20).filter { $0 != 9 })

        let selected = try SessionCommands.execute("SAMARS 1 7.", workbook: project.workbook, sheetID: sheet.id,
                                                    availableModels: project.runs)
        XCTAssertNil(selected.issue)
        let alternate = try XCTUnwrap(selected.reports.first)
        XCTAssertTrue(alternate.minitabTables?.contains { $0.title == "Сводка модели" } == true)
        XCTAssertTrue(alternate.minitabGraphs?.contains { $0.xy?.referenceX == 6 } == true)
        let example = "MSPREDICT 1;\nKPREDICTORS 121.6 93.6917 40.7931 532.008 36.7306 4."
        let prediction = try SessionCommands.execute(example, workbook: project.workbook, sheetID: sheet.id,
                                                     availableModels: [alternate])
        XCTAssertNil(prediction.issue)
        let fit = try XCTUnwrap(prediction.reports.first?.minitabTables?.first?.rows.first?.last?.number)
        XCTAssertEqual(fit, 0.9822350252342915, accuracy: 1e-12)
        let baseline = try SessionCommands.execute(example, workbook: project.workbook, sheetID: sheet.id,
                                                   availableModels: [alternate, original])
        let baseFit = try XCTUnwrap(baseline.reports.first?.minitabTables?.first?.rows.first?.last?.number)
        XCTAssertEqual(baseFit, 0.978895647483842, accuracy: 1e-12)
        let diagnostic = try XCTUnwrap(alternate.minitabGraphs?.first { $0.xy?.equalityLine == true }?.xy)
        XCTAssertEqual(diagnostic.series.map { $0.points.count }, [1_408, 1_408])
        XCTAssertEqual(try XCTUnwrap(diagnostic.series.last?.points.first?.y), 0.5595061506843351, accuracy: 1e-12)

        var storageSource = original
        storageSource.minitabCommandLines?.append("SFIT C25.")
        let stored = try SessionCommands.execute("SAMARS 1 7.", workbook: project.workbook, sheetID: sheet.id,
                                                 availableModels: [storageSource])
        XCTAssertNil(stored.issue)
        XCTAssertEqual(stored.worksheet.columns.first { $0.name == "Fit[7]" }?.values.compactMap(\.number).count, 1_408)

        let combined = SigmaProject(workbook: project.workbook, runs: project.runs + [alternate])
        let saved = try SigmaProject.decode(combined.encode())
        XCTAssertEqual(saved.runs.last?.nativeMARS, alternate.nativeMARS)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(saved).write(to: file)
        let exchanged = try WorkbookReading.openProject(file)
        let restored = try XCTUnwrap(exchanged.runs.first { $0.nativeMARS?.alternativeIndex == 7 })
        XCTAssertEqual(restored.nativeMARS, alternate.nativeMARS)
        XCTAssertEqual(restored.minitabGraphs, alternate.minitabGraphs)
    }

    func testNativeAlternateMARSRestoresPercentErrorsAndDependence() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        var original = try XCTUnwrap(project.runs.first { $0.marsObjectID == 1 })
        original.minitabCommandLines = ["MARS;", "NODEFAULT;", "TPERROR 23.5;", "GPLOT2D."]
        let result = try SessionCommands.execute("SAMARS 1 7.", workbook: project.workbook, sheetID: sheet.id,
                                                 availableModels: [original])
        XCTAssertNil(result.issue)
        let alternate = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(alternate.minitabTables)
        XCTAssertEqual(tables.map(\.title), [MARSPercentError.title])
        let row = try XCTUnwrap(tables.first?.rows.last).compactMap(\.number)
        let expected = [23.5, 331, 73.01897759576396, 50.35177851733421, 51.10046960048932,
                        331, 73.55393266963075, 50.78934299192571, 51.328733645998355]
        XCTAssertEqual(row.count, expected.count)
        for (actual, reference) in zip(row, expected) { XCTAssertEqual(actual, reference, accuracy: 1e-10) }

        let plots = try XCTUnwrap(alternate.minitabGraphs)
        XCTAssertEqual(plots.compactMap { $0.xy?.xAxis }, ["Injection Pressure", "Mold Temperature"])
        let pressure = try XCTUnwrap(plots.first?.xy?.series.first?.points)
        let mold = try XCTUnwrap(plots.last?.xy?.series.first?.points)
        XCTAssertEqual(pressure.count, 100)
        XCTAssertEqual(mold.count, 100)
        XCTAssertEqual(try XCTUnwrap(pressure.last?.y), 0.15335442016123235, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(mold.last?.x), 1649.499999999997, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(mold.last?.y), 1.7707883062618675, accuracy: 1e-12)
    }

    func testPredictsFromOfficialInjectionProcessMARSProject() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let model = try XCTUnwrap(project.runs.first { $0.marsObjectID == 1 })
        XCTAssertEqual(model.marsPredictionInputs.map(\.name),
                       ["Injection Pressure", "Injection Temperature", "Cooling Temperature",
                        "Mold Temperature", "Hold Pressure", "Machine"])
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let command = "MSPREDICT 1;\nKPREDICTORS 121.6 93.6917 40.7931 532.008 36.7306 4."
        let result = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id,
                                                 availableModels: project.runs)
        XCTAssertNil(result.issue)
        let fit = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows.first?.last?.number)
        XCTAssertEqual(fit, 0.978895647483842, accuracy: 1e-12)
        XCTAssertEqual((fit * 1_000_000).rounded() / 1_000_000, 0.978896)

        let source = try WorkbookReading.Zip(Data(contentsOf: URL(fileURLWithPath: path)), malformed: WorkbookReading.archiveError)
        let saved = try SigmaProject.decode(project.encode())
        let exported = try MinitabProjectWriting.encode(saved)
        let archive = try WorkbookReading.Zip(exported, malformed: WorkbookReading.archiveError)
        for prefix in ["models/", "commands/"] {
            let members = source.entries.keys.filter { $0.hasPrefix(prefix) }.sorted()
            XCTAssertFalse(members.isEmpty)
            XCTAssertEqual(archive.entries.keys.filter { $0.hasPrefix(prefix) }.sorted(), members)
            for member in members {
                XCTAssertEqual(try archive.contents(at: member), try source.contents(at: member), member)
            }
        }
        let metadataPath = "project_metadata_20.json"
        let before = try XCTUnwrap(JSONSerialization.jsonObject(with: source.contents(at: metadataPath)) as? NSDictionary)
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: archive.contents(at: metadataPath)) as? NSDictionary)
        XCTAssertEqual(before["Models"] as? NSDictionary, after["Models"] as? NSDictionary)
        XCTAssertEqual(before["Commands"] as? NSDictionary, after["Commands"] as? NSDictionary)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try exported.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.first { $0.marsObjectID == 1 }?.nativeMARS, model.nativeMARS)
        let exportedSheet = try XCTUnwrap(reopened.workbook.sheets.first)
        XCTAssertEqual(exportedSheet.columns.map(\.id), sheet.columns.map(\.id))
        XCTAssertEqual(exportedSheet.columns.map(\.values), sheet.columns.map(\.values))

        var detached = project
        detached.runs.removeAll { $0.minitabGraphCommand?.prefix == "commands/25" }
        XCTAssertLessThan(detached.runs.count, project.runs.count)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(detached))
        var edited = project
        var changedSheet = sheet
        try changedSheet.editCell(row: 0, columnID: "C22", text: "1500")
        try edited.workbook.replaceSheet(changedSheet)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(edited))
    }

    func testSMARSControlsModelRegistrationAndSurvivesMPX() throws {
        let values = (1...10).map { Cell.number(Double($0)) }
        let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: values),
                       Column(id: "C2", name: "X", kind: .numeric, values: values)]
        let workbook = Workbook(name: "MARS storage", sheets: [.init(id: 1, name: "Data", rowCount: 10, columns: columns)])
        let fit = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nNTRANSFORM C2;\nNTEST"
        let preview = try SessionCommands.execute(fit + ".", workbook: workbook, sheetID: 1)
        XCTAssertNil(preview.issue)
        let report = try XCTUnwrap(preview.reports.first)
        XCTAssertTrue(report.minitabTables?.contains { $0.title == "Уравнение регрессии" } == true)
        XCTAssertFalse(report.minitabTables?.contains { $0.title?.contains("SAMARS") == true } == true)

        let predict = "MSPREDICT 1;\nKPREDICTORS 4."
        let unavailable = try SessionCommands.execute(predict, workbook: preview.workbook, sheetID: 1,
                                                      availableModels: preview.reports)
        XCTAssertNotNil(unavailable.issue)
        let unavailableAlternative = try SessionCommands.execute("SAMARS 1 1.", workbook: preview.workbook, sheetID: 1,
                                                                 availableModels: preview.reports)
        XCTAssertNotNil(unavailableAlternative.issue)

        let saved = try SessionCommands.execute(fit + ";\nNODEFAULT;\nSMARS.",
                                                workbook: preview.workbook, sheetID: 1, availableModels: preview.reports)
        XCTAssertNil(saved.issue)
        XCTAssertTrue(saved.updatesFormulaModeOrAllSheets)
        let savedReport = try XCTUnwrap(saved.reports.first)
        XCTAssertNil(savedReport.minitabTables)
        XCTAssertNil(savedReport.minitabGraphs)
        XCTAssertEqual(savedReport.fittedMARS?.objectID, 1)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: saved.workbook, runs: preview.reports + saved.reports)
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        let sheetID = try XCTUnwrap(restored.workbook.sheets.first?.id)
        let forecast = try SessionCommands.execute(predict, workbook: restored.workbook, sheetID: sheetID,
                                                   availableModels: restored.runs)
        XCTAssertNil(forecast.issue)
        XCTAssertEqual(try XCTUnwrap(forecast.reports.first?.minitabTables?.first?.rows.first?.last?.number), 4, accuracy: 1e-5)
        let alternative = try SessionCommands.execute("SAMARS 1 1.", workbook: restored.workbook, sheetID: sheetID,
                                                      availableModels: restored.runs)
        XCTAssertNil(alternative.issue)
        XCTAssertEqual(alternative.reports.first?.fittedMARS?.alternativeIndex, 1)
        let missingID = try SessionCommands.execute("MSPREDICT 0;\nKPREDICTORS 4.", workbook: restored.workbook,
                                                    sheetID: sheetID, availableModels: restored.runs)
        XCTAssertNotNil(missingID.issue)

        let byColumn = try SessionCommands.execute("MSPREDICT 1;\nCPREDICTORS C2.", workbook: restored.workbook,
                                                  sheetID: sheetID, availableModels: restored.runs)
        XCTAssertNil(byColumn.issue)
        XCTAssertTrue(byColumn.reports.isEmpty)
        let fits = try XCTUnwrap(byColumn.worksheet.columns.first { $0.name == "Fit" })
        XCTAssertEqual(try XCTUnwrap(fits.values[3].number), 4, accuracy: 1e-5)

        let noReports = SigmaProject(workbook: byColumn.workbook, runs: [])
        try MinitabProjectWriting.encode(noReports).write(to: file)
        let withoutHistory = try WorkbookReading.openProject(file)
        let next = try SessionCommands.execute(fit + ";\nSMARS.", workbook: withoutHistory.workbook,
                                              sheetID: try XCTUnwrap(withoutHistory.workbook.sheets.first?.id))
        XCTAssertNil(next.issue)
        XCTAssertEqual(next.reports.first?.marsObjectID, 2)
    }

    func testMARSReportTablesCanBeSelectedAndRestored() throws {
        let values = (1...8).map { Cell.number(Double($0)) }
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: values),
            Column(id: "C2", name: "X", kind: .numeric, values: values)
        ]
        let workbook = Workbook(name: "MARS tables", sheets: [.init(id: 1, name: "Data", rowCount: 8, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nNTEST;\nBFUNCTIONS 4;\nNODEFAULT"
        let titles = [
            "TMETHOD": "Метод", "TRESPONSE": "Сведения об отклике",
            "TSUMMARY": "Сводка модели", "TEQUATION": "Уравнение регрессии"
        ]
        for (option, title) in titles {
            let result = try SessionCommands.execute(command + ";\n" + option + ".", workbook: workbook, sheetID: 1)
            XCTAssertNil(result.issue, option)
            let report = try XCTUnwrap(result.reports.first, option)
            let tables = try XCTUnwrap(report.minitabTables)
            XCTAssertEqual(tables.map(\.title), [title])
            XCTAssertNil(report.minitabGraphs)
            if option == "TRESPONSE" {
                let row = try XCTUnwrap(tables.first?.rows.first)
                XCTAssertEqual(row[1], .number(8))
                XCTAssertEqual(try XCTUnwrap(row[2].number), 4.5, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(row[3].number), sqrt(6), accuracy: 1e-12)
                XCTAssertEqual(Array(row.suffix(5)), [1, 2.25, 4.5, 6.75, 8].map(Cell.number))
            }
        }
        let sample = Column(id: "C3", name: "Sample", kind: .numeric, values: values.indices.map { .number($0 < 5 ? 0 : 1) })
        let weights = Column(id: "C4", name: "Weights", kind: .numeric, values: [15, 1, 0, 1, 1, 7, 1, 1].map(Cell.number))
        let weightedBook = Workbook(name: "Weighted MARS tables",
            sheets: [.init(id: 1, name: "Data", rowCount: 8, columns: columns + [sample, weights])])
        let weighted = try SessionCommands.execute(command.replacingOccurrences(of: "NTEST", with: "TEST C3 1;\nWEIGHT C4")
            + ";\nTRESPONSE;\nTSUMMARY;\nSMARS.", workbook: weightedBook, sheetID: 1)
        XCTAssertNil(weighted.issue)
        let split = try XCTUnwrap(weighted.reports.first?.minitabTables?.first)
        XCTAssertEqual(split.rows.map { $0[1] }, [.number(4), .number(3)])
        XCTAssertEqual(try XCTUnwrap(split.rows.first?[2].number), 400.0 / 7, accuracy: 1e-12)
        XCTAssertEqual(split.rows.map { $0[3] }, [.number(3), .number(7)])
        let weightedAlternative = try SessionCommands.execute("SAMARS 1 1.", workbook: weighted.workbook, sheetID: 1,
                                                                availableModels: weighted.reports)
        XCTAssertNil(weightedAlternative.issue)
        XCTAssertEqual(weightedAlternative.reports.first?.minitabTables?.map(\.title), ["Сводка модели"])

        let suffix = ";\nTMETHOD;\nTRESPONSE;\nTSUMMARY;\nTEQUATION;\nSMARS."
        let output = try SessionCommands.execute(command + suffix, workbook: workbook, sheetID: 1)
        let report = try XCTUnwrap(output.reports.first)
        let summary = try XCTUnwrap(report.minitabTables?.first { $0.title == "Сводка модели" })
        XCTAssertEqual(summary.rows.first?.dropFirst().first, .number(1))
        XCTAssertEqual(summary.rows[2].dropFirst().first, .number(4))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: output.workbook, runs: output.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.first?.minitabTables, report.minitabTables)
        let alternative = try SessionCommands.execute("SAMARS 1 1.", workbook: restored.workbook,
            sheetID: try XCTUnwrap(restored.workbook.sheets.first?.id), availableModels: restored.runs)
        XCTAssertNil(alternative.issue)
        XCTAssertEqual(alternative.reports.first?.minitabTables?.map(\.title), ["Уравнение регрессии", "Сводка модели"])
    }

    func testLargestResidualTableUsesNativeWeightThresholdAndRelativeRanking() throws {
        let values: [Double] = [2, 4, 6, 8, 100, 2, 0, -5]
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: values.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: values.map { _ in .number(1) }),
            Column(id: "C3", name: "Sample", kind: .numeric, values: values.indices.map { .number($0 < 4 ? 0 : 1) }),
            Column(id: "C4", name: "Weight", kind: .numeric, values: [1, 1, 1, 1, 1, 1, 8, 1].map(Cell.number))
        ]
        let workbook = Workbook(name: "Largest residuals", sheets: [.init(id: 1, name: "Data", rowCount: values.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nTEST C3 1;\nWEIGHT C4;\nNODEFAULT;\nTPERROR 25;\nSMARS."
        let output = try SessionCommands.execute(command, workbook: workbook, sheetID: 1)
        if let issue = output.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(output.reports.first)
        XCTAssertNil(report.minitabGraphs)
        XCTAssertEqual(report.minitabTables?.count, 1)
        let table = try XCTUnwrap(report.minitabTables?.first)
        XCTAssertEqual(table.rows.compactMap { $0.first?.number }, [1, 2, 2.5, 3, 4, 5, 7.5, 10, 15, 20, 25])
        let row = try XCTUnwrap(table.rows.last)
        XCTAssertEqual(Array(row.suffix(5).prefix(2)), [.number(3), .number(10)])
        XCTAssertEqual(try XCTUnwrap(row.suffix(3).first?.number), 100 * (9150.0 / 9159.0), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(row.suffix(2).first?.number), 100 * (110.0 / 113.0), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(row.last?.number), 100 * (2 / 4.45), accuracy: 1e-10)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: output.workbook, runs: output.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.first?.minitabTables, [table])
        let alternative = try SessionCommands.execute("SAMARS 1 1.", workbook: restored.workbook,
            sheetID: try XCTUnwrap(restored.workbook.sheets.first?.id), availableModels: restored.runs)
        if let issue = alternative.issue { return XCTFail(issue) }
        XCTAssertEqual(alternative.reports.first?.minitabTables, [table])
    }

    func testPartialDependenceUsesTrainingRangeAndSelectedAdditiveTerms() throws {
        let training: [Double] = (0..<40).map { Double($0 / 2) }
        let x = training + [-100, 100]
        let levels = x.indices.map { $0.isMultiple(of: 2) ? "A" : "B" }
        let y: [Double] = zip(x, levels).map { value, level in
            let groupEffect: Double = level == "A" ? 0 : 40
            return 3 * min(value, 10) + groupEffect
        }
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C3", name: "Group", kind: .text, values: levels.map(Cell.text)),
            Column(id: "C4", name: "Sample", kind: .numeric, values: x.indices.map { .number($0 < 40 ? 0 : 1) })
        ]
        let workbook = Workbook(name: "Dependence", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\nBFUNCTIONS 6;\nMINOBS 1;\nTEST C4 1;\nNODEFAULT;\nGPLOT2D;\nSMARS"
        let output = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: 1)
        if let issue = output.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(output.reports.first)
        let graphs = try XCTUnwrap(report.minitabGraphs)
        XCTAssertEqual(graphs.count, 1)
        XCTAssertNil(report.minitabTables)
        let plot = try XCTUnwrap(graphs.first?.xy)
        XCTAssertEqual(plot.xAxis, "X")
        XCTAssertEqual(plot.connected, true)
        let points = plot.series[0].points
        XCTAssertEqual(points.count, 100)
        XCTAssertEqual(points.first?.x, 0)
        XCTAssertEqual(points.last?.x, 19)
        for point in points { XCTAssertEqual(point.y, 3 * min(point.x, 10), accuracy: 1e-4) }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: output.workbook, runs: output.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.first?.minitabGraphs, graphs)
        let count = try XCTUnwrap(report.fittedMARS).factors.count
        let alternatives: [(Int, [MinitabProjectGraph]?)] = [(count + 1, graphs), (1, nil)]
        for (index, expected) in alternatives {
            let alternate = try SessionCommands.execute("SAMARS 1 \(index).", workbook: restored.workbook,
                sheetID: try XCTUnwrap(restored.workbook.sheets.first?.id), availableModels: restored.runs)
            if let issue = alternate.issue { return XCTFail(issue) }
            XCTAssertEqual(alternate.reports.first?.minitabGraphs, expected)
        }

        let interaction = try SessionCommands.execute(command + ";\nSINTERACT 2.", workbook: workbook, sheetID: 1)
        if let issue = interaction.issue { return XCTFail(issue) }
        XCTAssertNil(interaction.reports.first?.minitabGraphs)
    }

    func testImportanceRefitsTrainingDataAndFollowsAlternativeModels() throws {
        let rows = Array(0..<64)
        let x = rows.map { $0.isMultiple(of: 2) ? 1.0 : -1.0 }
        let z = rows.map { ($0 >> 1).isMultiple(of: 2) ? 1.0 : -1.0 }
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: zip(x, z).map { .number(3 * $0 + $1) }),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C3", name: "Z", kind: .numeric, values: z.map(Cell.number)),
            Column(id: "C4", name: "Constant", kind: .numeric, values: rows.map { _ in .number(1) }),
            Column(id: "C5", name: "Sample", kind: .numeric, values: rows.map { .number($0 >= 48 ? 1 : 0) }),
            Column(id: "C6", name: "Weights", kind: .numeric,
                   values: rows.map { .number($0 < 48 ? 2 : ($0.isMultiple(of: 2) ? 1 : 100)) })
        ]
        let workbook = Workbook(name: "Importance", sheets: [.init(id: 1, name: "Data", rowCount: rows.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2 C3 C4;\nBFUNCTIONS 2;\nWEIGHT C6;\nTEST C5 1;\nSMARS"
        let fit = try SessionCommands.execute(command + ";\nGIMPORTANCE 0.", workbook: workbook, sheetID: 1)
        if let issue = fit.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(fit.reports.first)
        let bars = try XCTUnwrap(report.minitabGraphs?.compactMap(\.bars).first)
        XCTAssertEqual(bars.categories, ["X", "Z", "Constant"])
        XCTAssertEqual(try XCTUnwrap(bars.values[0][0]), 100, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(bars.values[0][1]), 100.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(bars.values[0][2], 0)

        let limited = try SessionCommands.execute(command + ";\nNODEFAULT;\nGIMPORTANCE 50.", workbook: workbook, sheetID: 1)
        if let issue = limited.issue { return XCTFail(issue) }
        let limitedReport = try XCTUnwrap(limited.reports.first)
        XCTAssertEqual(limitedReport.minitabGraphs?.count, 1)
        XCTAssertEqual(limitedReport.minitabGraphs?.first?.bars?.categories, ["X"])
        XCTAssertNil(limitedReport.minitabTables)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: fit.workbook, runs: fit.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let restoredGraphs = try XCTUnwrap(reopened.runs.first?.minitabGraphs)
        XCTAssertNotNil(restoredGraphs.first?.xy)
        XCTAssertEqual(restoredGraphs.compactMap(\.bars).first, bars)
        let alternate = try SessionCommands.execute("SAMARS 1 2.", workbook: reopened.workbook,
                                                    sheetID: try XCTUnwrap(reopened.workbook.sheets.first?.id),
                                                    availableModels: reopened.runs)
        if let issue = alternate.issue { return XCTFail(issue) }
        XCTAssertEqual(alternate.reports.first?.minitabGraphs?.compactMap(\.bars).first?.values, [[100, 0, 0]])
    }

    func testRandomFoldIDsMatchMinitabCommandAndDriveValidation() throws {
        // Minitab 22.6 CreateTheBins on the 19 eligible responses, including tied values.
        var response: [Cell] = [2, 3, 10, 1, 4, 7, 4, 1, 3, 1, 7, 6, 3, 9, 2, 10, 6, 4, 1].map(Cell.number)
        var expected: [Cell] = [1, 3, 2, 2, 4, 4, 1, 4, 1, 5, 1, 4, 5, 3, 2, 5, 3, 2, 3].map(Cell.number)
        response.insert(.missing, at: 1)
        response.insert(.number(20), at: 9)
        expected.insert(.missing, at: 1)
        expected.insert(.missing, at: 9)
        let rows = response.indices
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: response),
            Column(id: "C2", name: "X", kind: .numeric, values: rows.map { .number(Double($0)) }),
            Column(id: "C3", name: "Weight", kind: .numeric, values: rows.map { .number($0 == 9 ? 0 : 1) }),
            Column(id: "C4", name: "Fold", kind: .numeric, values: expected)
        ]
        let book = Workbook(name: "Example", sheets: [.init(id: 1, name: "Series", rowCount: rows.count, columns: columns)])
        let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nWEIGHT C3;\nBFUNCTIONS 1"
        let explicit = try SessionCommands.execute(command + ";\nCVTEST C4.", workbook: book, sheetID: 1)
        if let issue = explicit.issue { return XCTFail(issue) }
        let model = try XCTUnwrap(explicit.reports.first?.fittedMARS)
        for mode in ["", ";\nCVTEST 5", ";\nCVTEST 5;\nRANDOMIZE 12", ";\nCVTEST 5;\nRANDOMIZE 2147483646"] {
            let fit = try SessionCommands.execute(command + mode + ";\nSSAMPLE 'Sample_Id'.", workbook: book, sheetID: 1)
            if let issue = fit.issue { return XCTFail(issue) }
            let ids = try XCTUnwrap(fit.worksheet.columns.first { $0.name == "Sample_Id" })
            XCTAssertEqual(ids.kind, .numeric)
            XCTAssertEqual(ids.values, expected)
            let randomized = try XCTUnwrap(fit.reports.first?.fittedMARS)
            XCTAssertEqual(try XCTUnwrap(randomized.testMAD), try XCTUnwrap(model.testMAD), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(randomized.testR2), try XCTUnwrap(model.testR2), accuracy: 1e-12)
        }
    }

    func testSessionUsesDocumentedAutomaticValidationUnlessDisabled() throws {
        for count in [4, 500, 501] {
            let x = (1...count).map(Double.init)
            let columns = [
                Column(id: "C1", name: "Y", kind: .numeric, values: x.map { .number(2 * $0) }),
                Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
            ]
            let book = Workbook(name: "Example", sheets: [.init(id: 1, name: "Series", rowCount: count, columns: columns)])
            let command = "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nBFUNCTIONS 1"
            let automatic = try SessionCommands.execute(command + ".", workbook: book, sheetID: 1)
            if let issue = automatic.issue { return XCTFail(issue) }
            let model = try XCTUnwrap(automatic.reports.first?.fittedMARS)
            XCTAssertEqual(model.foldCount, count > 500 ? nil : min(5, count))
            XCTAssertNotNil(model.testMAD)
            let disabled = try SessionCommands.execute(command + ";\nNTEST.", workbook: book, sheetID: 1)
            if let issue = disabled.issue { return XCTFail(issue) }
            XCTAssertNil(try XCTUnwrap(disabled.reports.first?.fittedMARS).testMAD)
            if count == 501 {
                let weights = Column(id: "C3", name: "W", kind: .numeric, values: x.map { .number($0 == 1 ? 0 : 1) })
                let weightedBook = Workbook(name: "Weighted", sheets: [.init(id: 1, name: "Series", rowCount: count,
                                                                            columns: columns + [weights])])
                let weighted = try SessionCommands.execute(command + ";\nWEIGHT C3.", workbook: weightedBook, sheetID: 1)
                if let issue = weighted.issue { return XCTFail(issue) }
                XCTAssertEqual(try XCTUnwrap(weighted.reports.first?.fittedMARS).foldCount, 5)
            }
        }
    }

    func testHingeAndCategoricalModelWithWorksheetStorage() throws {
        let levels = ["A", "B", "C"]
        let x = (0...24).flatMap { value in Array(repeating: Double(value), count: levels.count) }
        let groups = (0...24).flatMap { _ in levels }
        let y: [Double] = zip(x, groups).map { value, group in
            let line = 25 + 2 * value
            let hinge = 4 * max(0, value - 12)
            let adjustment: Double = group == "B" ? 80 : 0
            return line + hinge + adjustment
        }
        let columns = [
            Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C3", name: "Group", kind: .text, values: groups.map(Cell.text))
        ]
        let workbook = Workbook(name: "Example", sheets: [.init(id: 1, name: "Series", rowCount: y.count, columns: columns)])
        let command = """
            MARS;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3;
              NTEST;
              MINOBS 2;
              BFUNCTIONS 5;
              SMARS;
              SFIT 'Fits';
              SRESID 'Errors'.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 1)
        if let issue = result.issue { return XCTFail(issue) }
        XCTAssertEqual(result.reports.count, 1)
        let model = try XCTUnwrap(result.reports.first?.fittedMARS)
        let fits = try XCTUnwrap(result.worksheet.columns.first { $0.name == "Fits" })
        let errors = try XCTUnwrap(result.worksheet.columns.first { $0.name == "Errors" })
        for row in y.indices {
            let prediction = try XCTUnwrap(model.fits[row])
            XCTAssertEqual(prediction, y[row], accuracy: 2e-5)
            XCTAssertEqual(try XCTUnwrap(fits.values[row].number), prediction, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(errors.values[row].number), y[row] - prediction, accuracy: 1e-12)
        }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.first?.fittedMARS, project.runs.first?.fittedMARS)
        let alternative = try SessionCommands.execute("SAMARS 1 1.", workbook: reopened.workbook,
                                                       sheetID: reopened.workbook.sheets[0].id, availableModels: reopened.runs)
        if let issue = alternative.issue { return XCTFail(issue) }
        let alternativeFit = try XCTUnwrap(alternative.worksheet.columns.first { $0.name == "Fit[1]" })
        XCTAssertEqual(try XCTUnwrap(alternativeFit.values.first?.number), y.reduce(0, +) / Double(y.count), accuracy: 1e-8)
        XCTAssertNotNil(alternative.worksheet.columns.first { $0.name == "Resid[1]" })
        let predicted = try SessionCommands.execute("MSPREDICT 1;\nKPREDICTORS 30 'B';\nSFIT 'Forecast'.",
                                                     workbook: alternative.workbook, sheetID: reopened.workbook.sheets[0].id,
                                                     availableModels: alternative.reports + reopened.runs)
        if let issue = predicted.issue { return XCTFail(issue) }
        let forecast = try XCTUnwrap(predicted.worksheet.columns.first { $0.name == "Forecast" }?.values.first?.number)
        let expected = try model.predict([.number(30), .text("B")])
        XCTAssertEqual(expected, 237, accuracy: 2e-5)
        XCTAssertEqual(forecast, expected, accuracy: 1e-12)
    }
}
