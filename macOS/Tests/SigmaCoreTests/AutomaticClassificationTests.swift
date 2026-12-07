import XCTest
@testable import SigmaCore

final class AutomaticClassificationTests: XCTestCase {
    func testLogisticPredictionEquationUsesOriginalScaleAndFactorLevels() throws {
        let rows = (0..<120).map { index -> String in
            let x = index % 20 - 8
            let group = index / 20 % 2
            let y = (index * 7 + index / 20) % 19 < 6 + x / 2 + group * 2 ? 1 : 0
            return "\(x),\(group == 0 ? "A" : "B"),\(y)"
        }
        let workbook = try DelimitedWorkbook.read(Data((["X,Group,Y"] + rows).joined(separator: "\n").utf8),
                                                   name: "Equations")
        let sheet = workbook.sheets[0]
        let x = sheet.columns[0], group = sheet.columns[1], response = sheet.columns[2]
        let fit = try BinaryLogistic.fit(response: response, event: .number(1), predictors: [x, group],
            categorical: [group.id], explicitTerms: [.init([x.id]), .init([group.id]), .init([x.id, group.id]), .init([x.id, x.id])])
        func saved(_ fit: BinaryLogistic.Result, alternative: Bool) -> AnalysisRun {
            var report = fit.report(in: sheet)
            report.automaticClassificationModel = .init(id: 1, classes: [.number(1), .number(0)], kind: .numeric,
                                                         threshold: 0.5, logisticAlternative: alternative)
            return report
        }
        for verb in ["ACTPREDICT", "LRPREDICT"] {
            let source = saved(fit, alternative: verb == "LRPREDICT")
            let command = """
                \(verb) 1;
                  KPREDICTORS 2 'A';
                  KPREDICTORS 2 'B';
                  TPREDICTION;
                  TEQUATION.
                """
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id, availableModels: [source])
            XCTAssertNil(result.issue)
            guard result.issue == nil else { return }
            let table = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Уравнение регрессии" })
            XCTAssertEqual(table.rows.map { $0.first }, [.text("A"), .text("B")])
            for row in table.rows {
                let label = try XCTUnwrap(row.first)
                let equation = try XCTUnwrap(row.last?.text.components(separatedBy: " = ").last)
                let addends = equation.replacingOccurrences(of: " − ", with: " + -").components(separatedBy: " + ")
                let eta = try addends.reduce(0.0) { sum, term in
                    let pieces = term.components(separatedBy: " · ")
                    let coefficient = try XCTUnwrap(Double(pieces[0].replacingOccurrences(of: ",", with: ".")))
                    let power = pieces.count > 1 ? pieces[1].components(separatedBy: " × ").count : 0
                    return sum + coefficient * pow(2, Double(power))
                }
                let prediction = try fit.model.predict([.number(2), label])
                XCTAssertEqual(1 / (1 + exp(-eta)), prediction.probability, accuracy: 1e-10)
            }
        }
        let stored = try SessionCommands.execute("LRPREDICT 1;\nCPREDICTORS C1 C2;\nSPCLASS C4;\nTEQU.",
                                                  workbook: workbook, sheetID: sheet.id,
                                                  availableModels: [saved(fit, alternative: true)])
        XCTAssertNil(stored.issue)
        XCTAssertEqual(stored.worksheet.columns.last?.values.count, rows.count)
        XCTAssertEqual(stored.reports.first?.minitabTables?.map(\.title), ["Уравнение регрессии"])
        let reopened = try SigmaProject.decode(SigmaProject(workbook: stored.workbook, runs: stored.reports).encode())
        XCTAssertEqual(reopened.runs.first?.minitabTables, stored.reports.first?.minitabTables)

        let categorical = try BinaryLogistic.fit(response: response, event: .number(1), predictors: [group],
                                                  categorical: [group.id])
        let result = try SessionCommands.execute("LRPREDICT 1;\nKPREDICTORS 'A';\nTEQUATION.", workbook: workbook,
                                                  sheetID: sheet.id, availableModels: [saved(categorical, alternative: true)])
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Уравнение регрессии" })
        XCTAssertEqual(table.rows.count, 1)
        XCTAssertTrue(table.rows.first?.first?.text.contains("I(Group = B)") == true)
    }

    func testForwardValidationUsesHoldoutAndSurvivesModelSelection() throws {
        let rows = (0..<120).map { index -> String in
            let x = index % 20
            let z = (index * 23) % 37
            let event = (index * 7 + index / 20) % 19 < 3 + x / 2 + z / 10 ? 1 : 0
            return "\(x),\(z),\(event)"
        }
        let workbook = try DelimitedWorkbook.read(Data((["X,Z,Y"] + rows).joined(separator: "\n").utf8),
                                                   name: "Forward validation")
        let sheet = workbook.sheets[0]
        let command = """
            ATCLASS;
              RESPONSE C3;
              EVENT 1;
              CONTINUOUS C1 C2;
              TERMS C1 C2;
              FVALIDATION;
              TEST 0.3;
              MAXLKH;
              NTREE 8 24;
              LRATE 0.1;
              SUBSAMPLE 0.7;
              SSAMPLE C4;
              SMODEL.
            """
        for criterion in ["MAXLKH", "ROC", "MISCLASS"] {
            let result = try SessionCommands.execute(command.replacingOccurrences(of: "MAXLKH;", with: "\(criterion);"),
                                                       workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { return }
            let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let alternative = try SessionCommands.execute("ACTMODEL 1.", workbook: saved.workbook,
                                                            sheetID: sheet.id, availableModels: saved.runs)
            XCTAssertNil(alternative.issue)
            let model = try XCTUnwrap(alternative.reports.first?.binaryLogistic)
            let sample = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
            let holdout = sample.values.indices.filter { sample.values[$0] == .text("Test") }.map { $0 + 1 }
            XCTAssertFalse(holdout.isEmpty)
            XCTAssertEqual(model.testValidation?.observations.map(\.row), holdout)
            XCTAssertEqual(model.observations.count + holdout.count, rows.count)
            XCTAssertFalse(try XCTUnwrap(model.model.explicitTerms).isEmpty)
        }
        for incompatible in ["CVTEST 4;", ""] {
            let result = try SessionCommands.execute(command.replacingOccurrences(of: "TEST 0.3;", with: incompatible),
                                                       workbook: workbook, sheetID: sheet.id)
            XCTAssertTrue(result.issue?.contains("FVALIDATION") == true)
            XCTAssertEqual(result.worksheet, sheet)
        }
    }

    func testATCLASSComparesFourFamiliesAndStoresWinningProbabilities() throws {
        let rows = (0..<80).map { index -> String in
            let x = index % 20
            let group = index / 20 % 2
            let event = (index / 20 + x * 3) % 10 < 2 + x / 4 ? 1 : 0
            return "\(x),\(group),\(event)"
        }
        let workbook = try DelimitedWorkbook.read(Data((["X,Group,Y"] + rows).joined(separator: "\n").utf8),
                                                   name: "Classification")
        let sheet = workbook.sheets[0]
        let command = """
            ATCLASS;
              RESPONSE C3;
              EVENT 1;
              CONTINUOUS C1;
              CATEGORICAL C2;
              TERMS C1 C2;
              NONE;
              CVTEST 4;
              ROC;
              NTREE 8 24;
              LRATE 0.1;
              SUBSAMPLE 0.7;
              NOSPLIT 5;
              SSAMPLE C4;
              SPCLASS C5;
              SEPROB C6 C7;
              SMODEL.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let comparison = try XCTUnwrap(report.minitabTables?.first { $0.title == "Сравнение моделей" })
        XCTAssertEqual(comparison.rows.count, 4)
        XCTAssertTrue(comparison.rows.allSatisfy { $0[2].number != nil && $0[3].number != nil && $0[4].number != nil })
        XCTAssertEqual(comparison.rows[0].last, .text("Да"))
        XCTAssertEqual(comparison.rows[0][3].number, comparison.rows.compactMap { $0[3].number }.max())
        XCTAssertEqual(Set(result.worksheet.columns[3].values), Set((1...4).map { .number(Double($0)) }))
        for index in rows.indices {
            let probability = try XCTUnwrap(result.worksheet.columns[5].values[index].number)
            let complement = try XCTUnwrap(result.worksheet.columns[6].values[index].number)
            XCTAssertEqual(probability + complement, 1, accuracy: 1e-12)
            XCTAssertNotEqual(result.worksheet.columns[4].values[index], .missing)
        }
        let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        XCTAssertEqual(saved.runs.first?.minitabTables, report.minitabTables)
        XCTAssertEqual(saved.workbook.sheets[0].columns, result.worksheet.columns)
        let prediction = try SessionCommands.execute("""
            ACTPREDICT 1;
              CPREDICTORS C1 C2;
              SPCLASS C8;
              SEPROB C9 C10;
              TPREDICTION.
            """, workbook: saved.workbook, sheetID: sheet.id, availableModels: saved.runs)
        XCTAssertNil(prediction.issue)
        guard prediction.issue == nil else { return }
        XCTAssertEqual(prediction.worksheet.columns[7].values, result.worksheet.columns[4].values)
        for (scored, fitted) in [(8, 5), (9, 6)] {
            for (p, q) in zip(prediction.worksheet.columns[scored].values, result.worksheet.columns[fitted].values) {
                XCTAssertEqual(try XCTUnwrap(p.number), try XCTUnwrap(q.number), accuracy: 1e-12)
            }
        }
        XCTAssertEqual(prediction.reports.first?.minitabTables?.first?.rows.count, rows.count)
        let constants = try SessionCommands.execute("""
            ACTPREDICT 1;
              KPREDICTORS 0 0;
              KPREDICTORS 1 0.
            """, workbook: saved.workbook, sheetID: sheet.id, availableModels: saved.runs)
        XCTAssertNil(constants.issue)
        XCTAssertEqual(constants.reports.first?.minitabTables?.first?.rows.map { Array($0.suffix(3)) },
                       prediction.reports.first?.minitabTables?.first?.rows.prefix(2).map { Array($0.suffix(3)) })
        let invalid = try SessionCommands.execute("ACTPREDICT 1; KPREDICTORS 0 0; SPCLASS C8.",
                                                   workbook: saved.workbook, sheetID: sheet.id, availableModels: saved.runs)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.worksheet.columns, saved.workbook.sheets[0].columns)
        let second = try SessionCommands.execute(command, workbook: saved.workbook, sheetID: sheet.id)
        XCTAssertNil(second.issue)
        XCTAssertEqual(second.reports.first?.automaticClassificationModel?.id, 2)
        let missingModel = try SessionCommands.execute("ACTPREDICT 1; KPREDICTORS 0 0.",
                                                        workbook: second.workbook, sheetID: sheet.id, availableModels: second.reports)
        XCTAssertNotNil(missingModel.issue)
        var edited = saved.workbook
        try edited.sheets[0].editCell(row: 0, columnID: "C1", text: "999")
        let alternatives = try SessionCommands.execute("""
            ACTMODEL 1.
            ACTMODEL 1;
              CART.
            ACTMODEL 1;
              TN 1.
            ACTMODEL 1;
              RF 1.
            ACTMODEL 1;
              TN;
              LRATE 0.12;
              SUBSAMPLE 0.6;
              MAXNODE 4;
              NTREE 6;
              NPRED 2.
            ACTMODEL 1;
              RF;
              NTREE 20;
              NPRED 2;
              NOSPLIT 4.
            """, workbook: edited, sheetID: sheet.id, availableModels: saved.runs)
        XCTAssertNil(alternatives.issue)
        guard alternatives.issue == nil else { return }
        XCTAssertEqual(alternatives.reports.count, 6)
        XCTAssertNotNil(alternatives.reports[0].binaryLogistic)
        XCTAssertNotNil(alternatives.reports[1].cartObjectID)
        XCTAssertNotNil(alternatives.reports[2].treeNetClassificationObjectID)
        XCTAssertNotNil(alternatives.reports[3].randomForestClassificationObjectID)
        XCTAssertEqual(alternatives.reports[4].storedTreeNetClassification?.rate, 0.12)
        XCTAssertEqual(alternatives.reports[5].storedRandomForestClassification?.trees.count, 20)
        XCTAssertEqual(alternatives.worksheet.columns.prefix(7), edited.sheets[0].columns.prefix(7))
        XCTAssertEqual(alternatives.worksheet.columns[7].values, saved.workbook.sheets[0].columns[3].values)
        XCTAssertEqual(alternatives.worksheet.columns[7].name, "Sample_Id_1")
        let reopened = try SigmaProject.decode(SigmaProject(workbook: alternatives.workbook, runs: saved.runs + alternatives.reports).encode())
        let logisticPrediction = try SessionCommands.execute("LRPREDICT 1;\nKPREDICTORS 0 0.", workbook: reopened.workbook,
                                                             sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(logisticPrediction.issue)
        let probability = try XCTUnwrap(logisticPrediction.reports.first?.minitabTables?.first?.rows.first?[3].number)
        let expected = try XCTUnwrap(alternatives.reports[0].binaryLogistic).model.predict([.number(0), .number(0)])
        XCTAssertEqual(probability, expected.probability, accuracy: 1e-12)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mpx = folder.appendingPathComponent("ATCLASS.mpx")
        let encoded = try MinitabProjectWriting.encode(reopened)
        XCTAssertNoThrow(try encoded.write(to: mpx, options: .atomic))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mpx.path))
        let restored = try WorkbookReading.openProject(mpx)
        let restoredSheet = try XCTUnwrap(restored.workbook.sheets.first)
        let root = try XCTUnwrap(restored.runs.first { $0.automaticClassificationModel?.logisticAlternative != true
            && $0.automaticClassificationModel?.id == 1 })
        let training = try XCTUnwrap(root.automaticClassificationModel?.training)
        XCTAssertEqual(training, report.automaticClassificationModel?.training)
        XCTAssertEqual(training.sheet.columns.first { $0.id == "C1" }?.values.first, .number(0))
        XCTAssertEqual(restoredSheet.columns.first { $0.id == "C1" }?.values.first, .number(999))
        XCTAssertTrue(restored.isOutdated(root))
        let summary = try XCTUnwrap(alternatives.reports[1].minitabTables?.first { $0.title == "Сводка модели" })
        XCTAssertTrue(restored.runs.first { $0.storedCARTClassification != nil }?.minitabTables?.contains(summary) == true)
        XCTAssertEqual(root.minitabTables?.first, report.minitabTables?.first)
        for verb in ["ACTPREDICT", "LRPREDICT"] {
            let command = "\(verb) 1;\nKPREDICTORS 0 0."
            let expected = try SessionCommands.execute(command, workbook: reopened.workbook,
                sheetID: sheet.id, availableModels: reopened.runs)
            let actual = try SessionCommands.execute(command, workbook: restored.workbook,
                sheetID: restoredSheet.id, availableModels: restored.runs)
            XCTAssertNil(actual.issue)
            XCTAssertEqual(actual.reports.first?.minitabTables, expected.reports.first?.minitabTables)
        }
        let newAlternative = try SessionCommands.execute("ACTMODEL 1.", workbook: restored.workbook,
            sheetID: restoredSheet.id, availableModels: [root])
        XCTAssertNil(newAlternative.issue)
        XCTAssertEqual(newAlternative.reports.first?.automaticClassificationModel?.id, 2)
        let newRoot = try SessionCommands.execute(command, workbook: restored.workbook, sheetID: restoredSheet.id)
        XCTAssertNil(newRoot.issue)
        XCTAssertEqual(newRoot.reports.first?.automaticClassificationModel?.id, 2)

        let unavailable = try SessionCommands.execute("ACTMODEL 1;\nTN 999.", workbook: edited, sheetID: sheet.id,
                                                       availableModels: saved.runs)
        XCTAssertNotNil(unavailable.issue)
        XCTAssertEqual(unavailable.worksheet.columns, edited.sheets[0].columns)

        let holdout = try SessionCommands.execute(command.replacingOccurrences(of: "CVTEST 4;", with: "TEST 0.3;"),
                                                   workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(holdout.issue)
        let holdoutTable = try XCTUnwrap(holdout.reports.first?.minitabTables?.first)
        XCTAssertEqual(holdoutTable.rows.count, 4)
        XCTAssertTrue(holdoutTable.rows.allSatisfy { $0[1] == .text("Тестовая выборка") })
        XCTAssertEqual(Set(holdout.worksheet.columns[3].values), [.text("Training"), .text("Test")])

        let duplicate = try SessionCommands.execute(command.replacingOccurrences(of: "SEPROB C6 C7;", with: "SEPROB C6 C6;"),
                                                     workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(duplicate.issue)
        XCTAssertEqual(duplicate.worksheet.columns, sheet.columns)
        XCTAssertTrue(duplicate.reports.isEmpty)
    }
}
