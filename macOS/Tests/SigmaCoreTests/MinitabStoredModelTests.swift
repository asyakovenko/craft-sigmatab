import Foundation
import XCTest
@testable import SigmaCore

final class MinitabStoredModelTests: XCTestCase {
    func testNativeExportBlocksOnlySelectedLiveLinearModels() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,6\n3,7\n4,10\n5,12\n6,11\n".utf8), name: "Study")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("REGRESS;\nRESPONSE C2;\nCONTINUOUS C1;\nTERMS C1.",
                                                 workbook: book, sheetID: sheet.id)
        let run = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: result.workbook, runs: [run])
        let updated = result.worksheet
        XCTAssertThrowsError(try MinitabWorksheetWriting.fileContents(updated, runs: [run], manualFormulas: false)) {
            XCTAssertTrue($0.localizedDescription.contains("Predict"))
        }
        XCTAssertThrowsError(try MinitabProjectWriting.fileContents(project)) {
            XCTAssertTrue($0.localizedDescription.contains("Predict"))
        }
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(project))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertNoThrow(try MinitabWorksheetWriting.encode(updated))
        var stale = project
        stale.workbook.sheets[0].dataRevision = UUID()
        XCTAssertNoThrow(try MinitabProjectWriting.fileContents(stale))
        let commands = ["WSAVE 'Study'.", "WSAVE 'Study';\nFTYPE;\nU8CSV.", "WSAVE 'Study';\nFTYPE;\nXLSX."]
        for (index, command) in commands.enumerated() {
            let output = try SessionCommands.execute(command, workbook: result.workbook, sheetID: sheet.id,
                                                     availableModels: [run], execDirectory: FileManager.default.temporaryDirectory)
            if index == 0 {
                XCTAssertTrue(output.issue?.contains("Predict") == true)
                XCTAssertTrue(output.worksheetExports.isEmpty)
            } else {
                XCTAssertNil(output.issue)
                XCTAssertEqual(output.worksheetExports.count, 1)
            }
        }
    }

    func testOriginalCreditSurveyPreservesBothModelsAndTheirCovariance() throws {
        let project = try open("CreditSurvey.MWX", folder: "MINITAB_LOGISTIC_SAMPLES")
        XCTAssertEqual(project.runs.map(\.title), ["Модель Minitab · American Express", "Модель Minitab · MasterCard"])
        let american = try binary(project.runs.first)
        XCTAssertEqual(american.event, .number(1))
        XCTAssertEqual(american.predictors.map(\.name), ["Cash", "Annual Income"])
        XCTAssertEqual(american.estimates[0], -7.711411826919033)
        XCTAssertEqual(american.estimates.last, -3.044220622876807e-06)
        let prediction = try american.predict([.number(75), .number(10_000)])
        XCTAssertEqual(prediction.probability, 0.998870027551436, accuracy: 1e-11)
        XCTAssertEqual(prediction.standardError, 0.005583196380588146, accuracy: 1e-10)
        XCTAssertEqual(prediction.interval.lower, 0.05162665052533602, accuracy: 1e-8)
        XCTAssertEqual(prediction.interval.upper, 0.9999999303353719, accuracy: 1e-10)

        let master = try binary(project.runs.last)
        let masterPrediction = try master.predict([.number(75), .number(10_000)])
        XCTAssertEqual(masterPrediction.probability, 0.19668214640518297, accuracy: 1e-11)
        XCTAssertEqual(masterPrediction.standardError, 0.23435992526946814, accuracy: 1e-10)
    }

    func testOriginalResinDefectsPreservesTheReferenceAndNonReferenceLevel() throws {
        let project = try open("ResinDefects.MWX", folder: "MINITAB_POISSON_SAMPLES")
        XCTAssertEqual(project.runs.count, 1)
        let run = try XCTUnwrap(project.runs.first)
        let model = try poisson(run)
        XCTAssertEqual(model.predictors.last?.referenceLevel, .text("large"))
        XCTAssertEqual(run.storedGeneralizedModel?.coefficients.last?.term, "Size of Screw = small")
        XCTAssertEqual(model.estimates.last, -0.1545719985611077)
        let prediction = try model.predict([.number(6), .number(115), .text("large")])
        XCTAssertEqual(prediction.count, 72.1681678945694, accuracy: 1e-10)
        XCTAssertEqual(prediction.standardError, 2.4362806187968853, accuracy: 1e-9)
        XCTAssertEqual(prediction.lower, 67.54768864314775, accuracy: 1e-8)
        XCTAssertEqual(prediction.upper, 77.10470279410657, accuracy: 1e-8)
        let small = try model.predict([.number(6), .number(115), .text("small")])
        XCTAssertEqual(small.count / prediction.count, exp(-0.1545719985611077), accuracy: 1e-12)
    }

    func testProjectRoutesModelsAcrossTwoSheetsAndRoundTripsWithWorksheetRevisions() throws {
        var project = try open("StoredModels.MPX", folder: "MINITAB_STORED_MODEL_SAMPLES")
        XCTAssertEqual(project.workbook.sheets.map(\.name), ["CreditSurvey", "ResinDefects"])
        XCTAssertEqual(project.runs.map(\.worksheetID), [0, 0, 1])
        XCTAssertTrue(project.runs.allSatisfy { !project.isOutdated($0) })
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        project.workbook.sheets[0].dataRevision = UUID()
        XCTAssertEqual(project.runs.map { project.isOutdated($0) }, [true, true, false])

        var damaged = try open("DamagedStoredModels.MPX", folder: "MINITAB_STORED_MODEL_SAMPLES")
        XCTAssertEqual(damaged.workbook.sheets.count, 2)
        XCTAssertEqual(damaged.runs.map(\.title), ["Модель Minitab · MasterCard", "Модель Minitab · Discoloration Defects"])
        XCTAssertTrue(damaged.workbook.unhandled.contains("CreditSurvey: сохранённые модели без импорта (2)"))
        XCTAssertEqual(damaged.workbook.sheets[0].unimportedModelCount, 2)
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(damaged))
        XCTAssertThrowsError(try MinitabProjectWriting.encode(damaged))
        XCTAssertNoThrow(try MinitabWorksheetWriting.encode(damaged.workbook.sheets[1], runs: damaged.runs))
        damaged.workbook.sheets[0].unimportedModelCount = nil
        var reopened = try SigmaProject.decode(damaged.encode())
        XCTAssertEqual(reopened.workbook.sheets[0].unimportedModelCount, 2)
        reopened.workbook.sheets[0].name = "Переименованный лист"
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(reopened.workbook.sheets[0], runs: reopened.runs)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Переименованный лист"))
        }

    }

    func testImportsAndNewFitsKeepGeneralizedModelsInMWXAndMPX() throws {
        let credit = try open("CreditSurvey.MWX", folder: "MINITAB_LOGISTIC_SAMPLES")
        let resin = try open("ResinDefects.MWX", folder: "MINITAB_POISSON_SAMPLES")
        let cases: [(SigmaProject, String, [Cell], Int)] = [
            (credit, """
                GZLM;
                  BINOMIAL;
                  RESPONSE C6;
                  CONTINUOUS C4 C5;
                  TERMS C4 C5 C4*C4 C4*C5.
                """, [.number(75), .number(10_000)], 7),
            (resin, """
                GZLM;
                  POISSON;
                  RESPONSE C4;
                  CONTINUOUS C1 C3;
                  CATEGORICAL C2;
                  TERMS C1 C3 C2.
                """, [.number(6), .number(115), .text("small")], 9),
        ]
        for (imported, command, point, family) in cases {
            let source = try XCTUnwrap(imported.workbook.sheets.first)
            let fitted = try SessionCommands.execute(command, workbook: imported.workbook, sheetID: source.id)
            XCTAssertNil(fitted.issue)
            let calculated = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
            for project in [try SigmaProject.decode(imported.encode()), calculated] {
                let sheet = try XCTUnwrap(project.workbook.sheets.first)
                let files = [(try MinitabWorksheetWriting.encode(sheet, runs: project.runs), "mwx"),
                             (try MinitabProjectWriting.encode(project), "mpx")]
                for (data, extensionName) in files {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension(extensionName)
                    defer { try? FileManager.default.removeItem(at: url) }
                    try data.write(to: url)
                    let reopened = try WorkbookReading.openProject(url)
                    let models = reopened.runs.compactMap(\.generalizedFit)
                    XCTAssertEqual(models.count, project.runs.count)
                    for (model, run) in zip(models, project.runs) {
                        let expected = try XCTUnwrap(run.generalizedFit).estimate(point)
                        let actual = try model.estimate(point)
                        XCTAssertEqual(actual.fit, expected.fit, accuracy: 1e-9)
                        XCTAssertEqual(actual.standardError, expected.standardError, accuracy: 1e-9)
                        XCTAssertEqual(try XCTUnwrap(actual.lower), try XCTUnwrap(expected.lower), accuracy: 1e-9)
                        XCTAssertEqual(try XCTUnwrap(actual.upper), try XCTUnwrap(expected.upper), accuracy: 1e-9)
                    }
                    let records = reopened.runs.compactMap(\.minitabGeneralizedRecord)
                    XCTAssertEqual(records.count, project.runs.count)
                    if project.runs.first?.storedGeneralizedModel != nil {
                        XCTAssertEqual(records, project.runs.compactMap(\.minitabGeneralizedRecord))
                    } else {
                        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(records.first)) as? [String: Any])
                        XCTAssertEqual(record["ModelType"] as? Int, family)
                        let sample = try XCTUnwrap(record["RowsToUse"] as? NSDictionary)
                        let original = try XCTUnwrap(imported.runs.first?.minitabGeneralizedRecord)
                        let sourceRecord = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
                        XCTAssertEqual(sample, sourceRecord["RowsToUse"] as? NSDictionary)
                    }
                }
            }
        }
        var stale = credit
        stale.workbook.sheets[0].dataRevision = UUID()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(stale).write(to: url)
        XCTAssertTrue(try WorkbookReading.openProject(url).runs.compactMap(\.storedGeneralizedModel).isEmpty)
    }

    func testAdditionalStoredLinksAndWrongFamilyCodes() throws {
        let migrated = try open("StoredLinkChecks.MPX", folder: "MINITAB_STORED_LINK_SAMPLES")
        let project = try SigmaProject.decode(migrated.encode())
        XCTAssertEqual(project, migrated)
        XCTAssertEqual(project.workbook.sheets.count, 6)
        XCTAssertEqual(project.runs.map(\.title), [
            "Модель Minitab · Normit Check", "Модель Minitab · Gompit Check",
            "Модель Minitab · Sqrt Check", "Модель Minitab · Identity Check",
        ])
        XCTAssertTrue(project.workbook.unhandled.contains("Invalid Binary: сохранённые модели без импорта (1)"))
        XCTAssertTrue(project.workbook.unhandled.contains("Invalid Poisson: сохранённые модели без импорта (1)"))

        let binaryCases: [(BinaryLogistic.Link, [Double])] = [
            (.normit, [0.7501621175282229, 0.04100216583457498, 0.6634955670475353, 0.8232904759125144]),
            (.gompit, [0.8597085137203601, 0.035564322123049344, 0.7823881419519962, 0.9202923133787951]),
        ]
        for (index, item) in binaryCases.enumerated() {
            let model = try binary(project.runs[index])
            XCTAssertEqual(model.link, item.0)
            let p = try model.predict([.number(75), .number(10_000)])
            checkForecast([p.probability, p.standardError, p.interval.lower, p.interval.upper], item.1)
        }

        let poissonCases: [(PoissonRegression.Link, [Double])] = [
            (.sqrt, [39.69, 5.101444207280916, 30.321064221771213, 50.318358052593375]),
            (.identity, [6.3, 0.4048765243873742, 5.5064565940149945, 7.093543405985007]),
        ]
        for (index, item) in poissonCases.enumerated() {
            let model = try poisson(project.runs[index + 2])
            XCTAssertEqual(model.link, item.0)
            let p = try model.predict([.number(6), .number(115), .text("small")])
            checkForecast([p.count, p.standardError, p.lower, p.upper], item.1)
        }
    }

    func testWorksheetImportPreservesStoredSidesInForecastsAndCoefficientBounds() throws {
        let binaryProject = try open("CreditLowerBound.MWX", folder: "MINITAB_STORED_INTERVAL_SAMPLES")
        let binaryRun = try XCTUnwrap(binaryProject.runs.first)
        let american = try XCTUnwrap(binaryRun.storedGeneralizedModel)
        XCTAssertEqual(american.fit.intervalKind, .lower)
        XCTAssertEqual(american.fit.confidence, 0.92)
        let point = [.number(75), .number(10_000)] as [Cell]
        let predicted = try american.fit.estimate(point)
        XCTAssertEqual(predicted.fit, 0.998870027551436, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(predicted.lower), 0.4586238493462367, accuracy: 1e-9)
        XCTAssertNil(predicted.upper)
        let binaryBound = american.bounds(for: try XCTUnwrap(american.coefficients.first))
        XCTAssertEqual(try XCTUnwrap(binaryBound.lower), -13.073666021841001, accuracy: 1e-10)
        XCTAssertNil(binaryBound.upper)
        XCTAssertEqual(binaryProject.runs.last?.generalizedFit?.intervalKind, .twoSided)
        XCTAssertNotNil(try american.fit.estimate(point, interval: .twoSided).upper)

        let poissonProject = try open("ResinUpperBound.MWX", folder: "MINITAB_STORED_INTERVAL_SAMPLES")
        let resin = try XCTUnwrap(poissonProject.runs.first?.storedGeneralizedModel)
        XCTAssertEqual(resin.fit.intervalKind, .upper)
        XCTAssertEqual(resin.fit.confidence, 0.97)
        let forecast = try resin.fit.estimate([.number(6), .number(115), .text("large")])
        XCTAssertEqual(forecast.fit, 72.1681678945694, accuracy: 1e-10)
        XCTAssertNil(forecast.lower)
        XCTAssertEqual(try XCTUnwrap(forecast.upper), 76.89890298151326, accuracy: 1e-9)
        let poissonBound = resin.bounds(for: try XCTUnwrap(resin.coefficients.first))
        XCTAssertNil(poissonBound.lower)
        XCTAssertEqual(try XCTUnwrap(poissonBound.upper), 4.516331772867953, accuracy: 1e-10)
    }

    func testProjectImportKeepsBothSavedSidesAndLetsPredictUseItsOwnDefaults() throws {
        let imported = try open("StoredIntervalChecks.MPX", folder: "MINITAB_STORED_INTERVAL_SAMPLES")
        let project = try SigmaProject.decode(imported.encode())
        XCTAssertEqual(project, imported)
        XCTAssertEqual(project.runs.compactMap { $0.generalizedFit?.intervalKind }, [.lower, .upper])
        XCTAssertTrue(project.workbook.unhandled.contains("CreditSurvey: сохранённые модели без импорта (1)"))

        let resin = try XCTUnwrap(project.runs.last?.generalizedFit)
        let batch = try resin.predict(in: project.workbook.sheets[1], columns: ["C6", "C7", "C8"])
        XCTAssertEqual(batch.intervalKind, .upper)
        XCTAssertEqual(batch.confidence, 0.97)
        XCTAssertEqual(try XCTUnwrap(batch.rows.first?.estimate?.upper), 76.89890298151326, accuracy: 1e-9)

        let explicit = try SessionCommands.execute("""
            PREDICT C4;
              KPREDICTORS 6 115 'large'.
            """, workbook: project.workbook, sheetID: 1, availableModels: project.runs)
        XCTAssertNil(explicit.issue)
        let reported = try XCTUnwrap(explicit.reports.first?.generalizedPrediction)
        XCTAssertEqual(reported.intervalKind, .twoSided)
        XCTAssertEqual(reported.confidence, 0.95)
        XCTAssertEqual(try XCTUnwrap(reported.rows.first?.estimate?.lower), 67.54768864314775, accuracy: 1e-9)
    }

    private func checkForecast(_ values: [Double], _ expected: [Double], line: UInt = #line) {
        for (value, reference) in zip(values, expected) {
            XCTAssertEqual(value, reference, accuracy: 1e-8, line: line)
        }
    }

    private func open(_ file: String, folder: String) throws -> SigmaProject {
        guard let path = ProcessInfo.processInfo.environment[folder] else {
            throw XCTSkip("Set \(folder) to the reference archive directory.")
        }
        return try WorkbookReading.openProject(URL(fileURLWithPath: path).appending(path: file))
    }

    func testBinaryLogisticCrossedFactorsRoundTripAndRejectsDamagedGrid() throws {
        let rates = [[2, 7], [6, 3], [8, 4]]
        let first = ["Grade A", "Grade B", "Grade C"]
        let second = ["Shop x", "Shop y"]
        let rows = first.indices.flatMap { i in
            second.indices.flatMap { j in
                (0..<10).map { "\($0 < rates[i][j] ? 1 : 0),\(first[i]),\(second[j])" }
            }
        }
        let book = try DelimitedWorkbook.read(Data((["Response,Grade,Shop"] + rows).joined(separator: "\n").utf8),
                                              name: "Crossed factors")
        let run = try SessionCommands.execute("""
            GZLM;
              RESPONSE C1;
              BINOMIAL;
              CATEGORICAL C2 C3;
              TERMS C2 C3 C2*C3.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(run.issue)
        let original = try XCTUnwrap(run.reports.first?.binaryLogistic?.model)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        let fits = [(try MinitabProjectWriting.encode(project), "mpx"),
                    (try MinitabWorksheetWriting.encode(run.workbook.sheets[0], runs: run.reports), "mwx")]
        for (data, format) in fits {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(format)
            defer { try? FileManager.default.removeItem(at: file) }
            try data.write(to: file)
            let report = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            let restored = try binary(report)
            XCTAssertEqual(restored.predictors.map(\.id), ["C2", "C3"])
            for i in first.indices {
                for j in second.indices {
                    let row: [Cell] = [.text(first[i]), .text(second[j])]
                    let before = try original.predict(row)
                    let after = try restored.predict(row)
                    XCTAssertEqual(after.probability, Double(rates[i][j]) / 10, accuracy: 1e-8)
                    XCTAssertEqual(after.standardError, before.standardError, accuracy: 1e-8)
                }
            }

            let bytes = try XCTUnwrap(report.minitabGeneralizedRecord)
            var record = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            var termList = try XCTUnwrap(record["ModelTermList"] as? [String: Any])
            var terms = try XCTUnwrap(termList["ModelTerms"] as? [[String: Any]])
            let crossed = try XCTUnwrap(terms.firstIndex { ($0["PredictorIds"] as? [Int])?.count == 2 })
            var coefficients = try XCTUnwrap(terms[crossed]["Coefficients"] as? [Double])
            XCTAssertEqual(coefficients.count, 6)
            XCTAssertEqual(coefficients.first, 0)
            coefficients[0] = 1
            terms[crossed]["Coefficients"] = coefficients
            termList["ModelTerms"] = terms
            record["ModelTermList"] = termList
            let damaged = try JSONSerialization.data(withJSONObject: record)
            XCTAssertFalse(MinitabStoredModel.canReadRecord(damaged, family: 7, worksheet: run.workbook.sheets[0]))
        }
    }

    private func binary(_ run: AnalysisRun?) throws -> BinaryLogistic.Model {
        guard case let .binary(model)? = run?.storedGeneralizedModel?.fit else {
            throw SigmaError.invalid("Отсутствует сохранённая логистическая модель.")
        }
        return model
    }

    private func poisson(_ run: AnalysisRun) throws -> PoissonRegression.Model {
        guard case let .poisson(model)? = run.storedGeneralizedModel?.fit else {
            throw SigmaError.invalid("Отсутствует сохранённая модель Пуассона.")
        }
        return model
    }
}
