import XCTest
@testable import SigmaCore

final class GeneralizedPredictionBatchTests: XCTestCase {
    func testMPXRetainsGeneralizedPredictionsWithoutOriginalWorksheetRecords() throws {
        var project = try sample()
        project.runs = project.runs.filter { $0.storedGeneralizedModel != nil }
        let expected = project.runs
        let originals = project.runs.compactMap(\.storedGeneralizedModel)
        XCTAssertEqual(originals.count, 3)
        for i in project.runs.indices { project.runs[i].minitabGeneralizedRecord = nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for _ in 0..<2 {
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertTrue(file.compatibilityWarning?.contains("прогноз") == true)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, originals.count)
            for original in originals {
                let restored = try XCTUnwrap(project.runs.first { $0.storedGeneralizedModel == original })
                let source = try XCTUnwrap(expected.first { $0.storedGeneralizedModel == original })
                XCTAssertEqual(restored.inputs, source.inputs)
                XCTAssertEqual(restored.parameters, source.parameters)
                XCTAssertFalse(project.isOutdated(restored))
                XCTAssertNil(restored.minitabGeneralizedRecord)
                let sheet = try XCTUnwrap(project.workbook.sheets.first { $0.id == restored.worksheetID })
                let ids = original.fit.predictors.map(\.id)
                let fit = try XCTUnwrap(restored.generalizedFit)
                XCTAssertEqual(try fit.predict(in: sheet, columns: ids).rows,
                               try original.fit.predict(in: sheet, columns: ids).rows)
            }
        }
    }

    func testMPXChecksSupplementalModelAndDetectsOutdatedWorksheet() throws {
        var project = try sample()
        let run = try XCTUnwrap(project.runs.first { $0.storedGeneralizedModel != nil })
        project.runs = [run]
        XCTAssertFalse(try MinitabProjectWriting.fileContents(project).compatibilityWarning?.contains("прогноз") == true)
        let model = try XCTUnwrap(run.storedGeneralizedModel)
        let broken = StoredGeneralizedModel(fit: model.fit, coefficients: [])
        let snapshot = MinitabProjectOutput.TableSnapshot(report: broken, inputs: [], parameters: [])
        let text = try MinitabProjectOutput.Snapshot(result: snapshot, historical: false).encodedText()
        let data = try JSONSerialization.data(withJSONObject: [
            "Outputs": [], "ExtraInformation": [MinitabProjectOutput.ExtraKey.generalizedModel.rawValue: text]
        ])
        let damaged = try JSONDecoder().decode(MinitabProjectOutput.self, from: data)
        XCTAssertTrue(damaged.damagedSnapshot)
        XCTAssertNil(damaged.generalizedModel)

        let index = try XCTUnwrap(project.workbook.sheets.firstIndex { $0.id == run.worksheetID })
        project.workbook.sheets[index].dataRevision = UUID()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.fileContents(project).data.write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let restored = try XCTUnwrap(reopened.runs.first)
        XCTAssertTrue(reopened.isOutdated(restored))
        XCTAssertNil(restored.generalizedFit)
        XCTAssertTrue(restored.minitabTables?.contains(model.exportTables[0]) == true)
    }

    func testLatestGeneralizedModelWinsOverEarlierNativeOrReportModel() throws {
        let project = try sample()
        let native = try XCTUnwrap(project.runs.first { $0.minitabGeneralizedRecord != nil })
        let sheet = try XCTUnwrap(project.workbook.sheets.first { $0.id == native.worksheetID })
        var separate = native
        separate.id = UUID()
        separate.minitabGeneralizedRecord = nil
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        var copy = project
        copy.runs = [native, separate]
        let mwx = try MinitabWorksheetWriting.fileContents(sheet, runs: copy.runs, manualFormulas: false)
        XCTAssertTrue(mwx.compatibilityWarning?.contains("прогноз") == true)
        let worksheet = url.deletingPathExtension().appendingPathExtension("mwx")
        defer { try? FileManager.default.removeItem(at: worksheet) }
        try mwx.data.write(to: worksheet)
        XCTAssertTrue(try WorkbookReading.openProject(worksheet).runs.isEmpty)
        try MinitabProjectWriting.fileContents(copy).data.write(to: url)
        var reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(Set(reopened.runs.map(\.id)), [native.id, separate.id])
        XCTAssertTrue(reopened.runs.allSatisfy { $0.minitabGeneralizedRecord == nil })
        XCTAssertEqual(reopened.runs.last { $0.generalizedFit != nil }?.id, separate.id)
        var latest = native
        latest.id = UUID()
        reopened.runs.append(latest)
        let current = try MinitabWorksheetWriting.fileContents(sheet, runs: reopened.runs, manualFormulas: false)
        XCTAssertNil(current.compatibilityWarning)
        try MinitabProjectWriting.fileContents(reopened).data.write(to: url)
        let again = try WorkbookReading.openProject(url)
        XCTAssertNotNil(again.runs.last { $0.generalizedFit != nil }?.minitabGeneralizedRecord)
    }

    func testMPXRetainsPredictionRowsAndBindsOnlyToCurrentWorksheet() throws {
        let source = try sample()
        var sheet = source.workbook.sheets[1]
        sheet.dataRevision = UUID()
        let model = try XCTUnwrap(source.runs.last { $0.worksheetID == sheet.id })
        let fit = try XCTUnwrap(model.storedGeneralizedModel?.fit)
        let batch = try fit.predict(in: sheet, columns: ["C6", "C7", "C8"], interval: .upper)
        let saved = batch.report(in: sheet, model: model)
        var project = SigmaProject(workbook: Workbook(name: "Check", sheets: [sheet]), runs: [saved])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }

        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            let run = try XCTUnwrap(project.runs.first)
            let result = try XCTUnwrap(run.generalizedPrediction)
            XCTAssertEqual(result.rows, batch.rows)
            XCTAssertEqual(result.intervalKind, .upper)
            XCTAssertEqual(run.inputs, saved.inputs)
            XCTAssertEqual(run.parameters, saved.parameters)
            XCTAssertNil(run.minitabTables)
            XCTAssertEqual(project.isOutdated(run), stale)
            var book = project.workbook
            if stale {
                XCTAssertThrowsError(try book.storeGeneralizedPredictions(result, statistics: [.fit]))
                XCTAssertEqual(book, project.workbook)
            } else {
                try book.storeGeneralizedPredictions(result, statistics: [.fit, .confidence])
                XCTAssertEqual(book.sheets[0].columns.count, sheet.columns.count + 2)
                XCTAssertEqual(book.sheets[0].columns.last?.values[3], .missing)
                let text = try ResultOutputExport.plainText(run)
                XCTAssertTrue(text.contains(GeneralizedPredictionBatch.Issue.unknownLevel.rawValue))
                XCTAssertTrue(text.contains("Верхняя ДГ"))
                XCTAssertFalse(text.contains("Нижняя ДГ"))
            }
        }
    }

    func testPredictionExportKeepsFixedBatchTableOnceAndRejectsMisalignedWeights() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_STABILITY_SAMPLES"] else {
            throw XCTSkip("MINITAB_STABILITY_SAMPLES is not set")
        }
        let source = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("ShelfLife_model.MWX"))
        let sheet = source.workbook.sheets[0]
        let result = try SessionCommands.execute("PREDICT C4;\nKPREDICTORS 53.18 \"1\";\nKPREDICTORS 53.18 \"2\".",
                                                 workbook: source.workbook, sheetID: sheet.id, availableModels: source.runs)
        let run = try XCTUnwrap(result.reports.first)
        var batch = try XCTUnwrap(run.generalizedPrediction)
        batch.constantWeights = [1]
        XCTAssertThrowsError(try batch.validate())
        let text = try ResultOutputExport.plainText(run)
        XCTAssertTrue(text.contains("Month"))
        XCTAssertEqual(text.components(separatedBy: "Нижняя ПГ").count, 2)
        let file = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: [run]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try file.write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let saved = try XCTUnwrap(reopened.runs.first { $0.generalizedPrediction != nil })
        XCTAssertEqual(saved.minitabTables, run.minitabTables)
        XCTAssertEqual(try ResultOutputExport.plainText(saved), text)
    }

    func testStoredBinaryBatchPersistsAlignedColumnsAndWorksheetRevision() throws {
        var project = try sample()
        let sheet = project.workbook.sheets[0]
        let model = try XCTUnwrap(project.runs.first { $0.inputs == ["American Express"] })
        let fit = try XCTUnwrap(model.storedGeneralizedModel?.fit)
        let batch = try fit.predict(in: sheet, columns: ["C11", "C12"])
        XCTAssertEqual(batch.rows.count, 14)
        XCTAssertEqual(batch.fittedCount, 12)
        XCTAssertEqual(batch.rows[2], .skipped(.missing))
        XCTAssertEqual(batch.rows[13], .skipped(.missing))
        XCTAssertEqual(try XCTUnwrap(batch.rows[0].estimate).fit, 0.998870027551436, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(batch.rows[1].estimate).standardError, 0.35982267625664155, accuracy: 1e-10)
        let saved = batch.report(in: sheet, model: model)
        project.runs.append(saved)
        try project.workbook.storeGeneralizedPredictions(batch, statistics: [.fit, .standardError, .confidence])
        try project.workbook.storeGeneralizedPredictions(batch, statistics: [.fit, .confidence])
        let updated = project.workbook.sheets[0]
        XCTAssertEqual(Array(updated.columns.prefix(sheet.columns.count)), sheet.columns)
        XCTAssertEqual(updated.columns.dropFirst(sheet.columns.count).map(\.name),
                       ["PFITS", "PSEFITS", "CLIM", "CLIM_1", "PFITS_1", "CLIM_2", "CLIM_3"])
        let output = updated.columns[sheet.columns.count]
        XCTAssertEqual(output.values.count, sheet.rowCount)
        XCTAssertEqual(output.storedRowCount, batch.rows.count)
        XCTAssertEqual(output.values[2], .missing)
        XCTAssertEqual(output.values[13], .missing)
        XCTAssertEqual(output.values[14], .missing)
        XCTAssertFalse(project.isOutdated(saved))
        XCTAssertFalse(project.isOutdated(model))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        try project.workbook.sheets[0].editCell(row: 0, columnID: "C11", text: "90")
        let snapshot = project
        XCTAssertTrue(project.isOutdated(saved))
        XCTAssertThrowsError(try project.workbook.storeGeneralizedPredictions(batch, statistics: [.fit]))
        XCTAssertEqual(project, snapshot)
    }

    func testPoissonBatchMatchesSingleForecastsAndReportsMissingAndUnseenLevels() throws {
        let project = try sample()
        let sheet = project.workbook.sheets[1]
        let model = try XCTUnwrap(project.runs.last { $0.worksheetID == sheet.id })
        let fit = try XCTUnwrap(model.storedGeneralizedModel?.fit)
        guard case let .poisson(poisson) = fit else { return XCTFail("Ожидается модель Пуассона") }
        let batch = try fit.predict(in: sheet, columns: ["C6", "C7", "C8"])
        XCTAssertEqual(batch.rows.count, 6)
        XCTAssertEqual(batch.fittedCount, 3)
        XCTAssertEqual(batch.rows[2], .skipped(.missing))
        XCTAssertEqual(batch.rows[3], .skipped(.unknownLevel))
        XCTAssertEqual(batch.rows[4], .skipped(.missing))
        let single = try poisson.predict([.number(6), .number(115), .text("small")])
        let small = try XCTUnwrap(batch.rows[1].estimate)
        XCTAssertEqual(small.fit, 61.832372998127255, accuracy: 1e-10)
        XCTAssertEqual(small.fit, single.count)
        XCTAssertEqual(small.standardError, single.standardError)
        XCTAssertEqual(small.lower, single.lower)
        XCTAssertEqual(small.upper, single.upper)

        XCTAssertThrowsError(try fit.predict(in: sheet, columns: ["C8", "C7", "C6"]))
        XCTAssertThrowsError(try fit.predict(in: sheet, columns: ["C6", "C7", "C8"], cancellation: {
            throw CancellationError()
        })) { XCTAssertTrue($0 is CancellationError) }
    }

    func testPredictCommandResolvesRenamedResponseAndStoresColumnResults() throws {
        var project = try sample()
        try project.workbook.sheets[0].renameColumn(id: "C6", name: "Renamed response")
        let outcome = try SessionCommands.execute("""
            PREDICT 'Renamed response';
              CPREDICTORS C11-C12;
              CONFIDENCE 90;
              PFITS C13;
              PSEFITS 'Бизнес SE';
              TPREDICTION.
            """, workbook: project.workbook, sheetID: 0, availableModels: project.runs)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.history.count, 1)
        XCTAssertEqual(outcome.lastColumnID, "C14")
        let batch = try XCTUnwrap(outcome.reports.first?.generalizedPrediction)
        XCTAssertEqual(batch.response, "American Express")
        XCTAssertEqual(batch.confidence, 0.90)
        XCTAssertEqual(batch.fittedCount, 12)
        let first = try XCTUnwrap(batch.rows[0].estimate)
        XCTAssertEqual(first.fit, 0.998870027551436, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(first.lower), 0.20554555790137152, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(first.upper), 0.9999996689018916, accuracy: 1e-10)
        XCTAssertEqual(outcome.worksheet.columns[12].id, "C13")
        XCTAssertEqual(outcome.worksheet.columns[13].name, "Бизнес SE")
        XCTAssertEqual(outcome.worksheet.columns[12].values[0], .number(first.fit))
        XCTAssertEqual(outcome.worksheet.columns[13].values[0], .number(first.standardError))
        XCTAssertEqual(outcome.worksheet.columns[12].values[2], .missing)
        XCTAssertEqual(outcome.worksheet.dataRevision, project.workbook.sheets[0].dataRevision)
        project.workbook = outcome.workbook
        project.runs += outcome.reports
        project.sessionHistory = outcome.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPredictCommandEvaluatesRepeatedConstantsAndFindsAModelFromTheSameSession() throws {
        let project = try sample()
        let constants = try SessionCommands.execute("""
            LET K1 = 6
            LET K2 = "large"
            PREDICT C4;
              KPREDICTORS K1 115 K2;
              KPREDICTORS 6 115 'small';
              TPREDICTION.
            """, workbook: project.workbook, sheetID: 1, availableModels: project.runs)
        XCTAssertNil(constants.issue)
        XCTAssertEqual(constants.history.count, 3)
        let forecast = try XCTUnwrap(constants.reports.first?.generalizedPrediction)
        XCTAssertEqual(forecast.constantInputs, [[.number(6), .number(115), .text("large")], [.number(6), .number(115), .text("small")]])
        XCTAssertEqual(try XCTUnwrap(forecast.rows[0].estimate).fit, 72.1681678945694, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(forecast.rows[1].estimate).fit, 61.832372998127255, accuracy: 1e-10)

        let refitted = try SessionCommands.execute("""
            GZLM;
              POISSON;
              RESPONSE C4;
              CONTINUOUS C1 C3;
              CATEGORICAL C2;
              SQRT.
            PRED C4;
              CPRE C6-C8;
              PFITS C9;
              NODEFAULT.
            """, workbook: project.workbook, sheetID: 1, availableModels: project.runs)
        XCTAssertNil(refitted.issue)
        XCTAssertEqual(refitted.history.count, 2)
        XCTAssertEqual(refitted.reports.count, 1)
        XCTAssertEqual(refitted.reports.first?.poissonRegression?.model.link, .sqrt)
        XCTAssertEqual(try XCTUnwrap(refitted.worksheet.columns.last?.values[0].number), 71.5636395576, accuracy: 1e-6)
    }

    func testPredictCommandRejectsMixedInputsAndDuplicateStorageAtomically() throws {
        let project = try sample()
        for command in [
            "PREDICT C6;\n CPREDICTORS C11 C12;\n KPREDICTORS 75 10000;\n PFITS C13.",
            "PREDICT C6;\n KPREDICTORS 75 10000;\n PFITS C13;\n PSEFITS C13.",
        ] {
            let outcome = try SessionCommands.execute(command, workbook: project.workbook, sheetID: 0,
                                                      availableModels: project.runs)
            XCTAssertNotNil(outcome.issue)
            XCTAssertEqual(outcome.workbook, project.workbook)
            XCTAssertTrue(outcome.history.isEmpty)
            XCTAssertTrue(outcome.reports.isEmpty)
        }
    }

    func testOneSidedPredictionCommandsPersistOnlyTheirRequestedBound() throws {
        var project = try sample()
        let lower = try SessionCommands.execute("""
            PREDICT C6;
              CPREDICTORS C11-C12;
              ITYPE -1.
            """, workbook: project.workbook, sheetID: 0, availableModels: project.runs)
        XCTAssertNil(lower.issue)
        let left = try XCTUnwrap(lower.reports.first?.generalizedPrediction)
        XCTAssertEqual(left.intervalKind, .lower)
        let leftFit = try XCTUnwrap(left.rows.first?.estimate)
        XCTAssertEqual(try XCTUnwrap(leftFit.lower), 0.20554555790137805, accuracy: 1e-9)
        XCTAssertNil(leftFit.upper)

        let upper = try SessionCommands.execute("""
            PREDICT C4;
              KPREDICTORS 6 115 'large';
              ITYPE 1.
            """, workbook: project.workbook, sheetID: 1, availableModels: project.runs)
        XCTAssertNil(upper.issue)
        let right = try XCTUnwrap(upper.reports.first?.generalizedPrediction)
        XCTAssertEqual(right.intervalKind, .upper)
        let rightFit = try XCTUnwrap(right.rows.first?.estimate)
        XCTAssertNil(rightFit.lower)
        XCTAssertEqual(try XCTUnwrap(rightFit.upper), 76.28883968724926, accuracy: 1e-9)
        XCTAssertEqual(rightFit.fit, 72.1681678945694, accuracy: 1e-10)

        try project.workbook.storeGeneralizedPredictions(left, statistics: [.confidence])
        try project.workbook.storeGeneralizedPredictions(right, statistics: [.confidence])
        XCTAssertEqual(project.workbook.sheets.map { $0.columns.last?.name }, ["CLIM", "CLIM"])
        XCTAssertEqual(project.workbook.sheets.map { $0.columns.count }, [13, 9])
        XCTAssertEqual(project.workbook.sheets[0].columns.last?.values[0].number, leftFit.lower)
        XCTAssertEqual(project.workbook.sheets[1].columns.last?.values[0].number, rightFit.upper)
        project.runs += lower.reports + upper.reports
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let invalid = try SessionCommands.execute("""
            PREDICT C6;
              CPREDICTORS C11-C12;
              ITYPE 2;
              PFITS C17.
            """, workbook: project.workbook, sheetID: 0, availableModels: project.runs)
        XCTAssertEqual(invalid.issue, "Строка 3. Укажите ITYPE -1, 0 или 1.")
        XCTAssertEqual(invalid.workbook, project.workbook)
    }

    func testOneSidedBoundsUseStoredAlternativeLinksAndTransformBeforeOrdering() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_STORED_LINK_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_STORED_LINK_SAMPLES to the reference archive directory.")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path).appending(path: "StoredLinkChecks.MPX"))
        let cases: [(String, [Cell], Double, Double)] = [
            ("Normit Check", [.number(75), .number(10_000)], 0.6782082396381504, 0.812542837274122),
            ("Gompit Check", [.number(75), .number(10_000)], 0.7957371582383242, 0.911837851811685),
            ("Sqrt Check", [.number(-28), .number(115), .text("small")], 0.8261599474166994, 1.5102773310849886),
            ("Identity Check", [.number(-27), .number(115), .text("small")], 1e-12, 1.0722779549648265),
        ]
        for (response, point, expectedLower, expectedUpper) in cases {
            let model = try XCTUnwrap(project.runs.first { $0.inputs == [response] }?.generalizedFit)
            let lower = try model.estimate(point, interval: .lower)
            let upper = try model.estimate(point, interval: .upper)
            XCTAssertEqual(try XCTUnwrap(lower.lower), expectedLower, accuracy: 1e-10, response)
            XCTAssertNil(lower.upper)
            XCTAssertNil(upper.lower)
            XCTAssertEqual(try XCTUnwrap(upper.upper), expectedUpper, accuracy: 1e-10, response)
            XCTAssertEqual(lower.fit, upper.fit)
            XCTAssertEqual(lower.standardError, upper.standardError)
        }
    }

    private func sample() throws -> SigmaProject {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BATCH_PREDICTION_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_BATCH_PREDICTION_SAMPLES to the reference archive directory.")
        }
        return try WorkbookReading.openProject(URL(fileURLWithPath: folder).appending(path: "BatchPredictChecks.MPX"))
    }
}
