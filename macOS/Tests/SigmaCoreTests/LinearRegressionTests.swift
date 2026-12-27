import XCTest
@testable import SigmaCore

final class LinearRegressionTests: XCTestCase {
    func testPublishedWrinkleResistanceModel() throws {
        let result = try fit("WrinkleResistance", response: "Rating", predictors: ["Conc", "Ratio", "Temp", "Time"])
        XCTAssertEqual(result.observations.count, 32)
        XCTAssertEqual(result.errorDF, 27)
        XCTAssertEqual(result.coefficients[0].estimate, -0.756, accuracy: 0.00051)
        XCTAssertEqual(result.coefficients[2].estimate, 0.2171, accuracy: 0.000051)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[4].p), 0.094, accuracy: 0.00051)
        XCTAssertEqual(result.s, 0.811840, accuracy: 0.00000051)
        XCTAssertEqual(result.rSquared, 0.7292, accuracy: 0.000051)
        XCTAssertEqual(result.adjustedRSquared, 0.6890, accuracy: 0.000051)
        XCTAssertEqual(try XCTUnwrap(result.predictedRSquared), 0.6281, accuracy: 0.000051)
        XCTAssertEqual(result.anova[0].sumSquares, 47.9096, accuracy: 0.000051)
        XCTAssertEqual(result.anova[2].sumSquares, 31.0216, accuracy: 0.000051)
        let lack = try XCTUnwrap(result.anova.first { $0.source == "Недостаток согласия" })
        XCTAssertEqual(lack.df, 25)
        XCTAssertEqual(lack.sumSquares, 17.7836, accuracy: 0.000051)
        XCTAssertEqual(try XCTUnwrap(lack.p), 0.008, accuracy: 0.00051)
        let pure = try XCTUnwrap(result.anova.first { $0.source == "Чистая ошибка" })
        XCTAssertEqual(pure.df, 2)
        XCTAssertEqual(pure.sumSquares, 0.0117, accuracy: 0.000051)
    }

    func testPublishedThermalPredictionAndRoundTrip() throws {
        let fit = try fit("ThermalEnergyTest", response: "Heat Flux", predictors: ["East", "South", "North"])
        let model = fit.model
        let result = try model.predict([.number(35), .number(34), .number(16)])
        XCTAssertEqual(result.value, 258.242, accuracy: 0.00051)
        XCTAssertEqual(result.standardError, 2.35414, accuracy: 0.0000051)
        XCTAssertEqual(result.meanLower, 253.393, accuracy: 0.00051)
        XCTAssertEqual(result.meanUpper, 263.090, accuracy: 0.00051)
        XCTAssertEqual(result.predictionLower, 239.882, accuracy: 0.00051)
        XCTAssertEqual(result.predictionUpper, 276.601, accuracy: 0.00051)
        let run = AnalysisRun(title: "Regression", worksheet: "Sample", inputs: ["Heat Flux"], metrics: [], regression: fit)
        let project = SigmaProject(workbook: Workbook(name: "Sample", sheets: []), runs: [run])
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened, project)
        XCTAssertEqual(try reopened.runs.first?.regression?.model.predict([.number(35), .number(34), .number(16)]), result)
    }

    func testArchivedFitDoesNotReplaceActiveWorksheetModelOnResave() throws {
        let csv = "X,Y,Z\n1,4,0\n2,6,1\n3,7,0\n4,10,2\n5,12,1\n6,11,0\n"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Study")
        let sheet = try XCTUnwrap(book.sheets.first)
        func fit(_ id: String) throws -> AnalysisRun {
            let command = "REGRESS;\nRESPONSE C2;\nCONTINUOUS \(id);\nTERMS \(id)."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            return try XCTUnwrap(result.reports.first)
        }
        let current = try fit("C1")
        let next = try fit("C3")
        var snapshot = next
        snapshot.minitabGraphCommand = .init(prefix: "commands/1", metadata: Data(), members: [:])
        func selected(_ runs: [AnalysisRun]) throws -> [UUID] {
            var ids: [UUID] = []
            _ = try MinitabModelWriting.graph(runs, sheet: sheet, uri: "/sheets/1/sheet") { run, _ in
                ids.append(run.id)
            }
            return ids
        }
        XCTAssertEqual(try selected([current, snapshot]), [current.id])
        XCTAssertEqual(try selected([snapshot]), [snapshot.id])
        XCTAssertEqual(try selected([current, next]), [next.id])
    }

    func testStoredThermalModelsSurviveSigmaTabAndBlockNativeExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let root = URL(fileURLWithPath: folder)
        let source = root.appendingPathComponent("ThermalEnergyTest.MWX")
        var project = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let original = project.runs.compactMap(\.storedLinearRegression)
        let records = project.runs.compactMap(\.minitabLinearRegressionRecord)
        XCTAssertEqual(original.map(\.response), ["Heat Flux", "Insolation"])
        XCTAssertEqual(records.count, 2)
        let point = [35, 34, 16].map(Cell.number)
        let heat = try XCTUnwrap(original.first).predict(point)
        XCTAssertEqual(heat.value, 258.2417921403299, accuracy: 1e-8)
        XCTAssertEqual(heat.predictionLower, 239.88248324765857, accuracy: 1e-8)
        XCTAssertEqual(heat.predictionUpper, 276.6011010330012, accuracy: 1e-8)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        func reopen(_ data: Data, suffix: String) throws -> SigmaProject {
            let path = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
            defer { try? FileManager.default.removeItem(at: path) }
            try data.write(to: path)
            return try WorkbookReading.openProject(path)
        }
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(sheet, runs: project.runs)) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        let worksheet = try roundTripLinearRecords(project.runs, in: sheet)
        XCTAssertEqual(worksheet.compactMap(\.minitabLinearRegressionRecord), records)
        XCTAssertEqual(worksheet.compactMap(\.storedLinearRegression), original)

        _ = try project.workbook.addSheet(name: "Первый лист")
        project.workbook.sheets.swapAt(0, 1)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(project)) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        let exported = try SigmaProject.decode(project.encode())
        XCTAssertEqual(try SigmaProject.decode(exported.encode()), project)
        XCTAssertEqual(exported.runs.filter { $0.storedLinearRegression != nil }.map(\.worksheetID), [sheet.id, sheet.id])
        XCTAssertEqual(exported.runs.compactMap(\.minitabLinearRegressionRecord), records)
        project.workbook.sheets[1].dataRevision = UUID()
        let stale = try reopen(MinitabProjectWriting.encode(project), suffix: "mpx")
        XCTAssertEqual(stale.runs.count, original.count)
        XCTAssertTrue(stale.runs.compactMap(\.storedLinearRegression).isEmpty)

        let fit = try LinearRegression.fit(response: sheet.columns[1], predictors: Array(sheet.columns[2...4]),
                                           additionalTerms: [.init(["C3", "C4"])])
        let run = AnalysisRun(title: "Регрессия", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: ["Insolation"], metrics: [], regression: fit)
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(sheet, runs: [run])) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        let calculated = try roundTripLinearRecords([run], in: sheet)
        let model = try XCTUnwrap(calculated.first?.storedLinearRegression)
        let forecast = try model.predict(point)
        XCTAssertEqual(forecast.value, try fit.model.predict(point).value, accuracy: 1e-8)
        XCTAssertEqual(forecast.meanUpper, try fit.model.predict(point).meanUpper, accuracy: 1e-8)

        let wrinkle = try WorkbookReading.openProject(root.appendingPathComponent("WrinkleResistance.MWX"))
        let rating = try XCTUnwrap(wrinkle.runs.first?.storedLinearRegression)
        XCTAssertEqual(rating.explicitTerms?.count, 8)
        XCTAssertTrue(try rating.predict([6, 6, 150, 12].map(Cell.number)).value.isFinite)
    }

    func testPredictStoredLinearModelWithWeightsAndIntervalStorage() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("ThermalEnergyTest.MWX")
        var project = try WorkbookReading.openProject(source)
        let constants = try SessionCommands.execute("""
            PREDICT "multiple_regression|1";
              KPREDICTORS 35 34 16;
              KWEIGHT 4;
              PFITS C7;
              PSEFITS C8;
              CLIMITS C9, C10;
              PLIMITS C11, C12.
            """, workbook: project.workbook, sheetID: 0, availableModels: project.runs)
        XCTAssertNil(constants.issue)
        let forecast = try XCTUnwrap(constants.reports.first?.generalizedPrediction)
        XCTAssertEqual(forecast.response, "Heat Flux")
        XCTAssertEqual(forecast.constantWeights, [4])
        let expected = [258.2417921403299, 2.354139793073194, 253.393350477925, 263.0902338027348,
                        248.14740777725763, 268.33617650340216]
        for (column, reference) in zip(constants.worksheet.columns[6...11], expected) {
            XCTAssertEqual(try XCTUnwrap(column.values[0].number), reference, accuracy: 1e-8)
        }

        try project.workbook.sheets[0].renameColumn(id: "C1", name: "Renamed heat")
        let columns: [[Cell]] = [[.number(35), .missing], [34, 34].map(Cell.number),
                                 [16, 16].map(Cell.number), [1, 4].map(Cell.number)]
        try project.workbook.sheets[0].storeNumericColumns(columns.enumerated().map { index, values in
            Column(id: "C\(index + 7)", name: "X\(index)", kind: .numeric, values: values, storedRowCount: 2)
        })
        let batch = try SessionCommands.execute("""
            PREDICT 'Renamed heat';
              CPREDICTORS C7-C9;
              CWEIGHT C10;
              CONFIDENCE 90;
              ITYPE 1;
              PLIMITS C11 C12.
            """, workbook: project.workbook, sheetID: 0, availableModels: project.runs)
        XCTAssertNil(batch.issue)
        let output = try XCTUnwrap(batch.reports.first?.generalizedPrediction)
        XCTAssertEqual(output.rows.count, 2)
        XCTAssertEqual(output.rows.last, .skipped(.missing))
        let estimate = try XCTUnwrap(output.rows.first?.estimate)
        XCTAssertNil(estimate.lower)
        XCTAssertNil(estimate.predictionLower)
        XCTAssertEqual(try XCTUnwrap(estimate.upper), 261.3406524573273, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(estimate.predictionUpper), 269.97606425009815, accuracy: 1e-8)
        XCTAssertEqual(batch.worksheet.columns[10].values[0], .missing)
        XCTAssertEqual(batch.worksheet.columns[11].values[0], .number(try XCTUnwrap(estimate.predictionUpper)))
        project.workbook = batch.workbook
        project.runs += constants.reports + batch.reports
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testRegressAndPredictUseTheNewWrinkleResistanceModel() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("WrinkleResistance.MWX")
        let workbook = try WorkbookReading.read(file)
        let command = """
            REGRESS;
              RESPONSE C5;
              CONTINUOUS C1-C4;
              TERMS C1 C2 C3 C4;
              SSQUARES;
              FITS C6;
              RESIDUALS C7;
              COEFFICIENTS C8;
              MSE K1.
            PREDICT C5;
              KPREDICTORS 6 6 150 12;
              PFITS C9.
            """
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.history.count, 2)
        let fit = try XCTUnwrap(outcome.reports.first?.regression)
        XCTAssertEqual(fit.errorDF, 27)
        XCTAssertEqual(fit.coefficients[0].estimate, -0.75601401, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.constants?[1]?.value), 0.6590845076045077, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns[5].values[0].number), 2.5236825295592373, accuracy: 1e-10)
        XCTAssertEqual(outcome.worksheet.columns[6].values[0].number, fit.observations[0].residual)
        XCTAssertEqual(outcome.worksheet.columns[7].values[0].number, fit.coefficients[0].estimate)
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns[8].values[0].number), 4.2301264650044175, accuracy: 1e-10)
        XCTAssertEqual(fit.anova[0].sumSquares, fit.anova[1...4].reduce(0) { $0 + $1.sumSquares }, accuracy: 1e-9)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testRegressWeightedNoConstantAndBoxCoxAndExplicitReference() throws {
        let x = Column(id: "C1", name: "X", kind: .numeric, values: (1...5).map { .number(Double($0)) })
        let y = Column(id: "C2", name: "Y", kind: .numeric, values: [2, 3, 7, 7, 11].map(Cell.number))
        let w = Column(id: "C3", name: "W", kind: .numeric, values: x.values)
        let sheet = Worksheet(id: 0, name: "Weights", rowCount: 5, columns: [x, y, w])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            REGRESS;
              RESPONSE C2;
              CONTINUOUS C1;
              WEIGHT C3;
              NOCONSTANT;
              BOXCOX 0;
              CONFIDENCE 90;
              ITYPE -1;
              BCRESP C4;
              BFITS C5.
            PREDICT C2;
              KPREDICTORS 3;
              BPFITS C6.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let fit = try XCTUnwrap(outcome.reports.first?.regression)
        XCTAssertFalse(fit.model.hasConstant)
        XCTAssertEqual(fit.model.intervalKind, .lower)
        XCTAssertEqual(fit.coefficients.map(\.term), ["X"])
        XCTAssertEqual(fit.coefficients[0].estimate, 0.5052565861403311, accuracy: 1e-12)
        XCTAssertEqual(fit.coefficients[0].lower, 0.46216664655154993, accuracy: 1e-12)
        XCTAssertEqual(fit.rSquared, 0.9877751172824628, accuracy: 1e-12)
        XCTAssertEqual(outcome.worksheet.columns[3].values[0].number, log(2))
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns[4].values[2].number), 4.552924430244342, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns[5].values[0].number), 4.552924430244342, accuracy: 1e-12)

        let group = Column(id: "C1", name: "Group", kind: .text, values: ["A", "A", "A", "B", "B", "B"].map(Cell.text))
        let scores = Column(id: "C2", name: "Score", kind: .numeric, values: [1, 3, 5, 4, 6, 8].map(Cell.number))
        let grouped = Workbook(name: "Groups", sheets: [.init(id: 0, name: "Groups", rowCount: 6, columns: [group, scores])])
        let encoded = try SessionCommands.execute("""
            REGRESS;
              RESPONSE C2;
              CATEGORICAL C1;
              BINARY;
              REFERENCE C1 "B".
            """, workbook: grouped, sheetID: 0)
        XCTAssertNil(encoded.issue)
        let model = try XCTUnwrap(encoded.reports.first?.regression)
        XCTAssertEqual(model.model.predictors[0].referenceLevel, .text("B"))
        XCTAssertEqual(model.coefficients[0].estimate, 6, accuracy: 1e-12)
        XCTAssertEqual(model.coefficients[1].estimate, -3, accuracy: 1e-12)
    }

    func testRegressSelectionPathsAndPredictionOnWrinkleResistance() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("WrinkleResistance.MWX"))
        let header = "REGRESS;\nRESPONSE C5;\nCONTINUOUS C1-C4;"
        let command = """
            \(header)
            STEPWISE;
            TMSDETAILS;
            FULL.
            \(header)
            FORWARD.
            \(header)
            BACKWARD;
            AREMOVE 0.05.
            \(header)
            FINFORMATION;
            AICCORRECTED.
            \(header)
            FINFORMATION;
            BICRITERION.
            PREDICT C5;
            KPREDICTORS 6 6 150;
            PFITS C6.
            """
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let models = outcome.reports.compactMap(\.regression)
        XCTAssertEqual(models.count, 5)
        let reports = models.compactMap(\.selection)
        XCTAssertEqual(reports.count, 5)
        guard reports.count == 5 else { return }
        let forwardPath = ["Начальная модель", "+ Ratio", "+ Conc", "+ Temp", "+ Time"]
        XCTAssertEqual(reports[0].steps.map(\.change), forwardPath)
        XCTAssertEqual(reports[1].steps.map(\.change), forwardPath)
        XCTAssertEqual(reports[2].steps.map(\.change), ["Начальная модель", "− Time"])
        XCTAssertEqual(reports[2].selectedStep, 1)
        XCTAssertEqual(reports[3].selectedStep, 4)
        XCTAssertEqual(reports[4].selectedStep, 3)
        let final = reports[4].steps[3]
        XCTAssertEqual(try XCTUnwrap(final.p), 0.026770629124592923, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(final.bic), 92.74533983083755, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(reports[3].steps[4].aicc), 87.39438441711795, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(reports[0].steps[4].mallowsCP), 5, accuracy: 1e-10)
        XCTAssertEqual(reports[0].steps.last?.coefficients?.map(\.estimate), models[0].coefficients.map(\.estimate))
        XCTAssertEqual(models[4].model.predictors.map(\.id), ["C1", "C2", "C3"])
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns[5].values[0].number), 3.45343106976479, accuracy: 1e-10)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let selection = SigmaProject(workbook: workbook, runs: [outcome.reports[4]])
        XCTAssertThrowsError(try MinitabProjectWriting.encode(selection)) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        let reopened = try roundTripLinearRecords(selection.runs, in: workbook.sheets[0])
        let exported = try XCTUnwrap(reopened.compactMap(\.storedLinearRegression).first)
        XCTAssertEqual(exported.predictors.map(\.id), ["C1", "C2", "C3"])
        XCTAssertEqual(try exported.predict([6, 6, 150].map(Cell.number)).value, 3.45343106976479, accuracy: 1e-10)
    }

    func testRegressSelectionHierarchyAndFixedRows() throws {
        let x = [-1.0, -1, -1, -1, 1, 1, 1, 1]
        let z = [-1.0, -1, 1, 1, -1, -1, 1, 1]
        let y = x.indices.map { 10 + 4 * x[$0] * z[$0] + ($0.isMultiple(of: 2) ? 0.5 : -0.5) }
        let values = [x.map(Cell.number) + [.number(1)], z.map(Cell.number) + [.missing],
                      y.map(Cell.number) + [.number(100)]]
        let columns = zip(["X", "Z", "Y"], values).enumerated().map { i, entry in
            Column(id: "C\(i + 1)", name: entry.0, kind: .numeric, values: entry.1)
        }
        let workbook = Workbook(name: "Hierarchy", sheets: [.init(id: 0, name: "Hierarchy", rowCount: 9, columns: columns)])
        let header = "REGRESS;\nRESPONSE C3;\nCONTINUOUS C1 C2;\nTERMS C1 C2 C1 * C2;"
        let command = """
            \(header)
            FORWARD;
            HIERARCHICAL;
            ALWAYS;
            SINGLE.
            \(header)
            FORWARD;
            HIERARCHICAL;
            ALWAYS;
            MULTIPLE.
            \(header)
            FORWARD;
            HIERARCHICAL;
            ATEND.
            \(header)
            STEPWISE;
            ENTER C1;
            FORCE C2;
            NOHIERARCHICAL.
            """
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let models = outcome.reports.compactMap(\.regression)
        XCTAssertEqual(models.count, 4)
        guard models.count == 4 else { return }
        XCTAssertTrue(models[0].model.predictors.isEmpty)
        XCTAssertEqual(try models[0].model.predict([]).value, 10, accuracy: 1e-12)
        XCTAssertEqual(models[1].selection?.steps.map(\.change), ["Начальная модель", "+ X, Z, X × Z"])
        XCTAssertEqual(models[2].selection?.steps.map(\.change), ["Начальная модель", "+ X × Z", "+ X, Z"])
        XCTAssertEqual(models[3].selection?.steps.map(\.change), ["Начальная модель", "− X", "+ X × Z"])
        XCTAssertEqual(models[3].model.explicitTerms, [RegressionTerm(["C2"]), RegressionTerm(["C1", "C2"])])
        XCTAssertEqual(models.map(\.missing), [1, 1, 1, 1])
        XCTAssertEqual(models.map { $0.observations.count }, [8, 8, 8, 8])
        XCTAssertEqual(try XCTUnwrap(models[1].coefficients.last?.estimate), 4, accuracy: 1e-12)
    }

    func testATREGRESSComparesFiveFamiliesAndStoresSharedFolds() throws {
        let responses: [Cell] = (0..<48).map { row in
            let value = 3 + 2 * row + row % 3
            return .number(Double(value))
        }
        let predictors: [Cell] = (0..<48).map { .number(Double($0)) }
        let sheet = Worksheet(id: 1, name: "Model comparison", rowCount: 50, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: responses + [.missing, .missing], storedRowCount: 50),
            Column(id: "C2", name: "X", kind: .numeric, values: predictors + [.missing, .missing], storedRowCount: 50)
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let output = try SessionCommands.execute("""
            ATREGRESS;
              RESPONSE C1;
              CONTINUOUS C2;
              CVTEST 3;
              TERMS C2;
              NTREE 12 25;
              LRATE 0.1;
              SUBSAMPLE 0.7;
              NOSPLIT 2;
              BFUNCTIONS 8;
              SSAMPLE C3;
              SFIT 'Fit';
              SRESID 'Resi'.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let comparison = try XCTUnwrap(output.reports.first?.minitabTables?.first { $0.title == "Выбор модели" })
        XCTAssertEqual(Set(comparison.rows.compactMap { $0.first?.text }),
                       ["Линейная регрессия", "CART", "TreeNet", "Random Forests", "MARS"])
        XCTAssertEqual(comparison.rows.first?.first, .text("Линейная регрессия"))
        XCTAssertEqual(comparison.rows.first?[3], .text("Да"))
        XCTAssertTrue(comparison.rows.allSatisfy { $0[1].number != nil && $0[2].number != nil })
        XCTAssertNotNil(output.reports.last?.regression)
        let folds = try XCTUnwrap(output.worksheet.columns.first { $0.id == "C3" })
        XCTAssertEqual(folds.id, "C3")
        XCTAssertEqual(folds.dataRowCount, 50)
        XCTAssertEqual(Array(folds.values.suffix(2)), [.missing, .missing])
        for number in 1...3 {
            XCTAssertEqual(folds.values.filter { $0 == .number(Double(number)) }.count, 16)
        }

        let fits = try XCTUnwrap(output.worksheet.columns.first { $0.name == "Fit" })
        let residuals = try XCTUnwrap(output.worksheet.columns.first { $0.name == "Resi" })
        let model = try XCTUnwrap(output.reports.last?.regression)
        let stepwise = try XCTUnwrap(model.selection)
        XCTAssertEqual(stepwise.settings.method, .stepwise)
        XCTAssertEqual(stepwise.settings.hierarchy, .none)
        XCTAssertEqual(stepwise.steps[stepwise.selectedStep].terms, ["X"])
        let cv = try XCTUnwrap(stepwise.modelValidation)
        XCTAssertEqual(try XCTUnwrap(comparison.rows.first?[1].number), 100 * cv.rSquared, accuracy: 1e-12)
        let y = responses.compactMap(\.number)
        func regressionErrors(test: Set<Int>) -> [Double] {
            let train = y.indices.filter { !test.contains($0) }
            let meanX = train.map(Double.init).reduce(0, +) / Double(train.count)
            let meanY = train.map { y[$0] }.reduce(0, +) / Double(train.count)
            let cross = train.reduce(0.0) { $0 + (Double($1) - meanX) * (y[$1] - meanY) }
            let squares = train.reduce(0.0) { $0 + pow(Double($1) - meanX, 2) }
            let slope = cross / squares
            return test.sorted().map { y[$0] - (meanY + slope * (Double($0) - meanX)) }
        }
        let errors = (1...3).flatMap { fold in
            regressionErrors(test: Set(y.indices.filter { folds.values[$0] == .number(Double(fold)) }))
        }
        XCTAssertEqual(cv.mad, errors.map(abs).reduce(0, +) / Double(y.count), accuracy: 1e-12)
        XCTAssertEqual(cv.rmse, sqrt(errors.map { $0 * $0 }.reduce(0, +) / Double(y.count)), accuracy: 1e-12)
        XCTAssertEqual(fits.dataRowCount, 50)
        XCTAssertEqual(residuals.dataRowCount, 50)
        for row in model.observations {
            XCTAssertEqual(fits.values[row.row - 1], .number(row.fitted))
            XCTAssertEqual(residuals.values[row.row - 1], .number(row.residual))
        }
        XCTAssertEqual(Array(fits.values.suffix(2)), [.missing, .missing])
        XCTAssertEqual(Array(residuals.values.suffix(2)), [.missing, .missing])

        let holdout = try SessionCommands.execute("""
            ATREGRESS;
              RESPONSE C1;
              CONTINUOUS C2;
              TEST 0.25;
              RANDOMIZE 12345;
              LAD;
              TERMS C2;
              STEPWISE;
              NTREE 12 25;
              LRATE 0.1;
              SUBSAMPLE 0.7;
              NOSPLIT 2;
              BFUNCTIONS 8;
              SSAMPLE 'Sample_Id';
              SFIT 'Fit';
              SRESID 'Resi'.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(holdout.issue)
        let holdoutComparison = try XCTUnwrap(holdout.reports.first?.minitabTables?.first { $0.title == "Выбор модели" })
        let deviations = holdoutComparison.rows.compactMap { $0[2].number }
        XCTAssertEqual(deviations.count, 5)
        XCTAssertEqual(deviations, deviations.sorted())
        let assignments = try XCTUnwrap(holdout.worksheet.columns.first { $0.name == "Sample_Id" })
        XCTAssertEqual(assignments.name, "Sample_Id")
        let testRows: Set<Int> = [4, 6, 8, 12, 13, 20, 22, 23, 24, 26, 31, 32, 34, 38, 42, 45]
        let errorsOnTest = regressionErrors(test: Set(testRows.map { $0 - 1 }))
        let linear = try XCTUnwrap(holdoutComparison.rows.first { $0.first == .text("Линейная регрессия") })
        XCTAssertEqual(try XCTUnwrap(linear[2].number), errorsOnTest.map(abs).reduce(0, +) / Double(testRows.count),
                       accuracy: 1e-12)
        let expected = (1...48).map { Cell.text(testRows.contains($0) ? "Test" : "Training") }
        XCTAssertEqual(assignments.values, expected + [.missing, .missing])
        let holdoutFits = try XCTUnwrap(holdout.worksheet.columns.first { $0.name == "Fit" })
        let holdoutResiduals = try XCTUnwrap(holdout.worksheet.columns.first { $0.name == "Resi" })
        for index in responses.indices {
            let fit = try XCTUnwrap(holdoutFits.values[index].number)
            let residual = try XCTUnwrap(holdoutResiduals.values[index].number)
            XCTAssertEqual(residual, try XCTUnwrap(responses[index].number) - fit, accuracy: 1e-12)
        }
    }

    func testATREGRESSReportsCrossValidationOfTheSelectedIllnessModel() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Illness.MWX")
        let workbook = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let output = try SessionCommands.execute("""
            ATREGRESS;
              RESPONSE C9;
              CONTINUOUS C1;
              CATEGORICAL C2-C8;
              FVALIDATION;
              NTREE 3 3;
              LRATE 0.1;
              SUBSAMPLE 0.7;
              NOSPLIT 5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let comparison = try XCTUnwrap(output.reports.first?.minitabTables?.first { $0.title == "Выбор модели" })
        let row = try XCTUnwrap(comparison.rows.first { $0.first?.text == "Линейная регрессия" })
        XCTAssertEqual(try XCTUnwrap(row[1].number), 91.23, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(row[2].number), 3.1011, accuracy: 0.00005)

        let report = try XCTUnwrap(output.reports.last)
        let selection = try XCTUnwrap(report.regression?.selection)
        XCTAssertEqual(selection.selectedStep, 11)
        XCTAssertEqual(try XCTUnwrap(selection.steps[selection.selectedStep].validationRSquared),
                       0.9119275997444632, accuracy: 1e-10)
        let rmse = try XCTUnwrap(report.metrics.first { $0.name == "S перекрёстной проверки" }?.value)
        XCTAssertEqual(rmse, 4.1679, accuracy: 0.00005)
    }

    func testAutomaticRegressionPredictionSurvivesBothProjectFormats() throws {
        let x = (0..<30).map(Double.init)
        let y = x.map { 1 + 2 * $0 + (Int($0).isMultiple(of: 2) ? 0.1 : -0.1) }
        let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
                       Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))]
        let workbook = Workbook(name: "Automatic regression", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
        let command = "ATREGRESS;\nRESPONSE C1;\nCONTINUOUS C2;\nTERMS C2;\nNONE;\nCVTEST 3;\nNTREE 3 12;\n"
            + "SUBSAMPLE 0.7;\nLRATE 0.1;\nNOSPLIT 2;\nBFUNCTIONS 3"
        let preview = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: 1)
        XCTAssertNil(preview.issue)
        let forecastCommand = "ARTPREDICT 1;\nKPREDICTORS 6;\nTPREDICTION;\nTEQUATION."
        XCTAssertNotNil(try SessionCommands.execute(forecastCommand, workbook: preview.workbook, sheetID: 1,
                                                   availableModels: preview.reports).issue)
        let saved = try SessionCommands.execute(command + ";\nSMODEL.", workbook: workbook, sheetID: 1)
        XCTAssertNil(saved.issue)
        let model = try XCTUnwrap(saved.reports.last?.regression?.model)
        let expected = try model.predict([.number(6)])
        let project = SigmaProject(workbook: saved.workbook, runs: saved.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try writeHistoricalReport(project, to: file)
        let fromMPX = try WorkbookReading.openProject(file)
        for restored in [try SigmaProject.decode(project.encode()), fromMPX] {
            let sheetID = try XCTUnwrap(restored.workbook.sheets.first?.id)
            let forecast = try SessionCommands.execute(forecastCommand, workbook: restored.workbook, sheetID: sheetID,
                                                        availableModels: restored.runs)
            XCTAssertNil(forecast.issue)
            XCTAssertEqual(try XCTUnwrap(forecast.reports.first?.minitabTables?.first?.rows.first?[1].number),
                           expected.value, accuracy: 1e-12)
            XCTAssertTrue(forecast.reports.first?.minitabTables?.contains { $0.title == "Уравнение регрессии" } == true)
            let batch = try SessionCommands.execute("ARTPREDICT 1;\nCPREDICTORS C2;\nSFIT C3;\nSSEFIT C4;\nSCLIMITS C5-C6;\nSPLIMITS C7-C8.",
                                                     workbook: restored.workbook, sheetID: sheetID, availableModels: restored.runs)
            XCTAssertNil(batch.issue)
            let stored = Array(batch.worksheet.columns.dropFirst(2))
            XCTAssertEqual(stored.count, 6)
            let statistics = [expected.value, expected.standardError, expected.meanLower, expected.meanUpper,
                              expected.predictionLower, expected.predictionUpper]
            for (column, value) in zip(stored, statistics) {
                XCTAssertEqual(try XCTUnwrap(column.values[6].number), value, accuracy: 1e-12)
            }
        }
        try MinitabProjectWriting.encode(SigmaProject(workbook: project.workbook, runs: [])).write(to: file)
        let empty = try WorkbookReading.openProject(file)
        let nextSheet = try XCTUnwrap(empty.workbook.sheets.first?.id)
        let next = try SessionCommands.execute(command + ";\nSMODEL.", workbook: empty.workbook, sheetID: nextSheet)
        XCTAssertNil(next.issue)
        XCTAssertNil(try SessionCommands.execute("ARTPREDICT 2;\nKPREDICTORS 6.", workbook: next.workbook, sheetID: nextSheet,
                                                 availableModels: next.reports).issue)
    }

    func testAutomaticRegressionPredictionRestoresCARTTerminalNodesInMPX() throws {
        let values = [5.0, 20, -5]
        let x: [Cell] = (0..<60).map { .number(Double($0 % 3)) }
        let y: [Cell] = (0..<60).map { .number(values[$0 % 3]) }
        let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: y),
                       Column(id: "C2", name: "X", kind: .numeric, values: x)]
        let workbook = Workbook(name: "CART comparison", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
        let saved = try SessionCommands.execute("""
            ATREGRESS;
              RESPONSE C1;
              CONTINUOUS C2;
              TERMS C2;
              NONE;
              CVTEST 3;
              NTREE 3 3;
              SUBSAMPLE 0.7;
              LRATE 0.1;
              NOSPLIT 2;
              BFUNCTIONS 1;
              MINERROR;
              SMODEL.
            """, workbook: workbook, sheetID: 1)
        XCTAssertNil(saved.issue)
        XCTAssertNotNil(saved.reports.last?.storedCARTRegression)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: saved.workbook, runs: saved.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        let sheetID = try XCTUnwrap(restored.workbook.sheets.first?.id)
        let result = try SessionCommands.execute("ARTPREDICT 1;\nCPREDICTORS C2;\nSFIT C3;\nSTNID C4.",
                                                 workbook: restored.workbook, sheetID: sheetID, availableModels: restored.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C3" }?.values, y)
        let nodes = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        XCTAssertEqual(Set(nodes.values).count, 3)
        XCTAssertFalse(nodes.values.contains(.missing))
    }

    func testARTMODELReopensAndScoresAlternativesWithoutChangingTheWinner() throws {
        let x = (0..<54).map(Double.init)
        let y = x.map { 3 + 2 * $0 + Double(Int($0) % 3) }
        let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
                       Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))]
        let workbook = Workbook(name: "Alternatives", sheets: [.init(id: 1, name: "Data", rowCount: x.count, columns: columns)])
        let saved = try SessionCommands.execute("""
            ATREGRESS;
              RESPONSE C1;
              CONTINUOUS C2;
              TERMS C2;
              NONE;
              CVTEST 3;
              NTREE 3 12;
              SUBSAMPLE 0.5 0.7;
              LRATE 0.1;
              NOSPLIT 2 5;
              BFUNCTIONS 3;
              SFIT 'Fit';
              SRESID 'Resi';
              SMODEL.
            """, workbook: workbook, sheetID: 1)
        XCTAssertNil(saved.issue)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try writeHistoricalReport(.init(workbook: saved.workbook, runs: saved.reports), to: file)
        let restored = try WorkbookReading.openProject(file)
        let sheetID = try XCTUnwrap(restored.workbook.sheets.first?.id)
        let savedModel = try XCTUnwrap(restored.runs.first { $0.automaticRegressionObjectID == 1 })
        XCTAssertTrue(savedModel.hasAutomaticRegressionAlternatives)
        let pickerTables = savedModel.automaticRegressionAlternativeTables
        XCTAssertEqual(pickerTables.first { $0.section == "TreeNet" }?.rows.map { $0[0] }, [.number(1), .number(2)])
        XCTAssertEqual(pickerTables.first { $0.section == "Random Forests" }?.rows.map { $0[0] }, [.number(1), .number(2)])
        XCTAssertEqual(pickerTables.first { $0.section == "MARS" }?.rows.first?.first, .number(1))
        var edited = restored.workbook
        edited.sheets[0].columns[0].values = x.map(Cell.number)
        edited.sheets[0].dataRevision = UUID()
        let result = try SessionCommands.execute("""
            ARTMODEL 1.
            MRPREDICT 1;
              KPREDICTORS 6.
            ARTMODEL 1;
              CART.
            ARTMODEL 1;
              TN 2.
            ARTMODEL 1;
              RF 2.
            ARTMODEL 1;
              MARS 1.
            ARTMODEL 1;
              RF;
              NTREE 5;
              NPRED 1;
              NOSPLIT 2 5.
            BRPREDICT 1;
              KPREDICTORS 6.
            RRPREDICT 1;
              KPREDICTORS 6.
            MSPREDICT 1;
              KPREDICTORS 6.
            ARTPREDICT 1;
              KPREDICTORS 6.
            """, workbook: edited, sheetID: sheetID, availableModels: restored.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 11)
        guard result.reports.count == 11 else { return }
        XCTAssertEqual(result.reports.first?.multipleRegressionObjectID, 1)
        for (verb, model) in [("ARTPREDICT", savedModel), ("MRPREDICT", result.reports[0])] {
            var duplicate = model
            duplicate.id = UUID()
            let rejected = try SessionCommands.execute("\(verb) 1;\nKPREDICTORS 6.", workbook: edited, sheetID: sheetID,
                                                       availableModels: [model, duplicate])
            XCTAssertTrue(rejected.issue?.contains("неоднозначен") == true, verb)
            XCTAssertTrue(rejected.reports.isEmpty)
            XCTAssertEqual(rejected.workbook, edited)
        }
        let forecast = try XCTUnwrap(result.reports[1].minitabTables?.first?.rows.first?[1].number)
        XCTAssertEqual(try XCTUnwrap(result.reports.last?.minitabTables?.first?.rows.first?[1].number), forecast, accuracy: 1e-12)
        XCTAssertEqual(result.reports.compactMap(\.cartRegressionObjectID), [1])
        XCTAssertEqual(result.reports.compactMap(\.treeNetRegressionObjectID), [1])
        XCTAssertEqual(result.reports.compactMap(\.randomForestRegressionObjectID), [1, 2])
        XCTAssertEqual(result.reports.compactMap(\.marsObjectID), [1])
        XCTAssertEqual(result.worksheet.columns.first { $0.name == "Fit" }?.values,
                       result.worksheet.columns.first { $0.name == "Fit_1" }?.values)
        XCTAssertNotNil(result.worksheet.columns.first { $0.name == "Resi_6" })
    }

    func testForwardValidationSelectsByWeightedMeanAbsoluteDeviation() throws {
        let x = [-4.0, -3, -2, -1, 1, 2, 3, 4, 1, 1, 1, 1]
        let y = [-3.8, -3.2, -2.2, -0.8, 1.2, 1.8, 2.8, 4.2, 1, 1, 1, -20]
        let predictor = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
        let response = Column(id: "C2", name: "Y", kind: .numeric, values: y.map(Cell.number))
        let groups = Column(id: "C3", name: "Split", kind: .text,
                            values: Array(repeating: .text("Train"), count: 8) + Array(repeating: .text("Test"), count: 4))
        let weights = Column(id: "C4", name: "Weight", kind: .numeric,
                             values: (Array(repeating: 1.0, count: 8) + [1, 2, 3, 4]).map(Cell.number))
        let partition = LinearRegression.Validation.testColumn(groups, testLevel: .text("Test"))
        var selection = RegressionSelection(method: .validation)
        let leastSquares = try LinearRegression.fit(response: response, predictors: [predictor], weights: weights,
                                                    selection: selection, validation: partition)
        selection.validationCriterion = .leastAbsolute
        let minimumMAD = try LinearRegression.fit(response: response, predictors: [predictor], weights: weights,
                                                  selection: selection, validation: partition)
        let steps = try XCTUnwrap(minimumMAD.selection)
        XCTAssertEqual(leastSquares.selection?.selectedStep, 0)
        XCTAssertEqual(steps.selectedStep, 1)
        XCTAssertEqual(try XCTUnwrap(steps.steps.first?.validationMAD), 8.6, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(steps.steps.last?.validationMAD), 8.4, accuracy: 1e-12)
        let report = minimumMAD.report(in: Worksheet(id: 0, name: "Validation", rowCount: x.count,
                                                    columns: [predictor, response, groups, weights]))
        XCTAssertEqual(try XCTUnwrap(report.metrics.first { $0.name == "MAD тестовой выборки" }?.value), 8.4, accuracy: 1e-12)
    }

    func testRegressForwardValidationHoldoutAndCrossValidation() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        var workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("WrinkleResistance.MWX"))
        let rows = workbook.sheets[0].rowCount
        let indicator = (0..<rows).map { Cell.number($0 % 4 == 2 ? 1 : 0) }
        try workbook.sheets[0].storeNumericColumns([.init(id: "C6", name: "Test", kind: .numeric, values: indicator)])
        let header = "REGRESS;\nRESPONSE C5;\nCONTINUOUS C1-C4;\nFVALIDATION;"
        let outcome = try SessionCommands.execute("""
            \(header)
            TEST C6 1;
            TMSDETAILS;
            FULL;
            GRSQUARE.
            \(header)
            CVTEST C4.
            PREDICT C5;
            KPREDICTORS 6;
            PFITS C7.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let models = outcome.reports.compactMap(\.regression)
        XCTAssertEqual(models.count, 2)
        guard models.count == 2 else { return }
        let holdout = try XCTUnwrap(models[0].selection)
        let cross = try XCTUnwrap(models[1].selection)
        XCTAssertEqual(holdout.selectedStep, 2)
        XCTAssertEqual(holdout.steps.count, 5)
        XCTAssertEqual(holdout.validation?.testRows, 8)
        XCTAssertEqual(holdout.validation?.showPlot, true)
        XCTAssertEqual(models[0].model.predictors.map(\.id), ["C1", "C2"])
        XCTAssertEqual(models[0].observations.count, 24)
        XCTAssertEqual(models[0].missing, 0)
        XCTAssertEqual(models[0].errorDF, 21)
        XCTAssertEqual(try XCTUnwrap(holdout.steps[2].validationRSquared), 0.705766410623721, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(holdout.steps[2].validationS), 0.802698939024424, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(holdout.steps[2].validationMAD), 0.6369948534783194, accuracy: 1e-11)
        XCTAssertEqual(models[0].coefficients[2].estimate, 0.24210886634811526, accuracy: 1e-11)
        XCTAssertEqual(cross.selectedStep, 1)
        XCTAssertEqual(cross.steps.count, 5)
        XCTAssertEqual(cross.validation?.foldCount, 4)
        XCTAssertEqual(cross.validation?.showPlot, false)
        XCTAssertEqual(models[1].model.predictors.map(\.id), ["C2"])
        XCTAssertEqual(models[1].observations.count, 32)
        XCTAssertEqual(try XCTUnwrap(cross.steps[1].validationRSquared), 0.48315023980168803, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(cross.steps[1].validationMAD), 0.8741497587172171, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(cross.steps[4].validationRSquared), 0.23465750163516208, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns[6].values[0].number), 3.324290484140236, accuracy: 1e-10)

        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let seeded = "\(header)\nTEST 0.25 123.\n\(header)\nCVTEST 4 123."
        let first = try SessionCommands.execute(seeded, workbook: workbook, sheetID: 0)
        let second = try SessionCommands.execute(seeded, workbook: workbook, sheetID: 0)
        XCTAssertNil(first.issue)
        XCTAssertNil(second.issue)
        let seededReports = first.reports.compactMap { $0.regression?.selection }
        XCTAssertEqual(seededReports.map { $0.validation?.seed }, [123, 123])
        XCTAssertEqual(seededReports, second.reports.compactMap { $0.regression?.selection })
    }

    func testMainEffectsCodingAdjustedSSAndMissingRows() throws {
        let x = [1.0, 3, 5, 7, 1, 3, 5, 7, 1, 3, 5, 7]
        let levels = Array(repeating: "A", count: 4) + Array(repeating: "B", count: 4) + Array(repeating: "C", count: 4)
        let offsets = [0.0, 4, -3]
        let noise = [1.0, -1, -1, 1]
        let y = x.indices.map { i in 10 + 2 * x[i] + offsets[i / 4] + noise[i % 4] }
        let response = Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number) + [.missing])
        let continuous = Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number) + [.number(99)])
        let factor = Column(id: "C3", name: "Group", kind: .text, values: levels.map(Cell.text) + [.text("D")])
        let result = try LinearRegression.fit(response: response, predictors: [continuous, factor])
        XCTAssertEqual(result.missing, 1)
        XCTAssertEqual(result.model.predictors[1].levels, [.text("A"), .text("B"), .text("C")])
        for (term, expected) in zip(result.coefficients, [10.0, 2, 4, -3]) {
            XCTAssertEqual(term.estimate, expected, accuracy: 1e-11)
        }
        XCTAssertEqual(result.anova[1].sumSquares, 240, accuracy: 1e-10)
        XCTAssertEqual(result.anova[2].sumSquares, 98.66666666666667, accuracy: 1e-10)
        XCTAssertEqual(result.anova[2].df, 2)
        XCTAssertEqual(result.s, sqrt(1.5), accuracy: 1e-12)
        XCTAssertEqual(try result.model.predict([.number(5), .text("C")]).value, 17, accuracy: 1e-11)
        XCTAssertThrowsError(try result.model.predict([.number(5), .text("D")]))
        let groups = Column(id: "C3", name: "Group", kind: .numeric,
                            values: (0..<12).map { .number(Double($0 / 4)) } + [.number(3)])
        let numericFactor = try LinearRegression.fit(response: response, predictors: [continuous, groups], categorical: [groups.id])
        XCTAssertEqual(numericFactor.model.predictors[1].levels, [.number(0), .number(1), .number(2)])
        XCTAssertEqual(try numericFactor.model.predict([.number(5), .number(2)]).value, 17, accuracy: 1e-11)
        var aliased = continuous
        aliased.id = "C4"
        XCTAssertThrowsError(try LinearRegression.fit(response: response, predictors: [continuous, aliased]))
    }

    func testPredictionStableWhenPredictorHasLargeOffset() throws {
        let x = [0.0, 1, 2, 3, 4, 5]
        let y = [1.0, 3, 2.5, 6, 7, 9]
        let response = Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number))
        let raw = Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
        let shifted = Column(id: "C2", name: "X", kind: .numeric, values: x.map { .number($0 + 1e12) })
        let ordinary = try LinearRegression.fit(response: response, predictors: [raw])
        let big = try LinearRegression.fit(response: response, predictors: [shifted])
        let a = try ordinary.model.predict([.number(4)])
        let b = try big.model.predict([.number(1e12 + 4)])
        XCTAssertEqual(a.value, b.value, accuracy: 1e-11)
        XCTAssertEqual(a.meanUpper, b.meanUpper, accuracy: 1e-11)
        let sheet = Worksheet(id: 0, name: "Large Offset", rowCount: x.count, columns: [response, shifted])
        let run = AnalysisRun(title: "Regression", worksheet: sheet.name, worksheetID: sheet.id,
                              inputs: [response.name], metrics: [], regression: big)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mwx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabWorksheetWriting.encode(sheet, runs: [run]).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns[1].values, shifted.values)
        XCTAssertTrue(reopened.runs.isEmpty)
        XCTAssertFalse(reopened.workbook.unhandled.contains { $0.contains("сохранённые модели без импорта") })
    }

    func testObservationWeightsForANOVAAndDiagnostics() throws {
        let y = Column(id: "Y", name: "Y", kind: .numeric, values: [1.0, 2, 2, 5, 5, 7, 100, -100, 12].map(Cell.number))
        let x = Column(id: "X", name: "X", kind: .numeric, values: [0.0, 0, 1, 1, 2, 3, 4, 5, 6].map(Cell.number))
        let w = Column(id: "W", name: "Precision", kind: .numeric,
                       values: [1.0, 3, 4, 1, 2, 2, 0].map(Cell.number) + [.missing, .number(1)])
        let result = try LinearRegression.fit(response: y, predictors: [x], weights: w)
        XCTAssertEqual(result.model.weightColumn, "Precision")
        XCTAssertEqual(result.observations.map(\.row), [1, 2, 3, 4, 5, 6, 9])
        XCTAssertEqual(result.errorDF, 5)
        XCTAssertEqual(result.missing, 1)
        XCTAssertEqual(result.excludedZeroWeights, 1)
        XCTAssertEqual(result.coefficients[0].estimate, 1.3380281690140854, accuracy: 1e-12)
        XCTAssertEqual(result.coefficients[1].estimate, 1.7746478873239435, accuracy: 1e-12)
        XCTAssertEqual(result.coefficients[1].standardError, 0.2396850409710719, accuracy: 1e-12)
        XCTAssertEqual(result.anova[1].sumSquares, 111.80281690140845, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.anova[1].f), 54.82044198895028, accuracy: 1e-10)
        XCTAssertEqual(result.anova[2].sumSquares, 10.19718309859155, accuracy: 1e-10)
        XCTAssertEqual(result.anova[3].sumSquares, 2.24718309859155, accuracy: 1e-10)
        XCTAssertEqual(result.anova[4].sumSquares, 7.95, accuracy: 1e-10)
        XCTAssertEqual(result.anova[5].sumSquares, 122, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.press), 19.038611403818546, accuracy: 1e-10)
        XCTAssertEqual(result.rSquared, 0.9164165319787578, accuracy: 1e-12)
        XCTAssertEqual(result.observations[0].leverage, 0.13480885311871224, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.observations[0].standardizedResidual), -0.2544730253324869, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.observations[0].cooksDistance), 0.005044984746122314, accuracy: 1e-12)
        let prediction = try result.model.predict([.number(2.5)])
        XCTAssertEqual(prediction.value, 5.774647887323944, accuracy: 1e-12)
        XCTAssertEqual(prediction.meanLower, 4.616108119070587, accuracy: 1e-11)
        XCTAssertEqual(prediction.predictionUpper, 9.62413996102682, accuracy: 1e-11)

        var changed = w
        changed.values = w.values.map { $0.number.map { .number($0 * 4) } ?? .missing }
        let scaled = try LinearRegression.fit(response: y, predictors: [x], weights: changed)
        let scaledPrediction = try scaled.model.predict([.number(2.5)])
        XCTAssertEqual(scaledPrediction.value, prediction.value, accuracy: 1e-12)
        XCTAssertEqual(scaledPrediction.standardError, prediction.standardError, accuracy: 1e-12)
        XCTAssertEqual(scaled.s, 2 * result.s, accuracy: 1e-12)
        changed.values[2] = .number(-1)
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [x], weights: changed)) {
            XCTAssertTrue($0.localizedDescription.contains("строка 3"))
        }
        changed.values = Array(repeating: .number(0), count: y.values.count)
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [x], weights: changed))
        changed.values.removeLast()
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [x], weights: changed))
    }

    private func fit(_ name: String, response: String, predictors: [String]) throws -> LinearRegressionResult {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).MWX")
        let columns = try WorkbookReading.read(url).sheets[0].columns
        func find(_ label: String) throws -> Column { try XCTUnwrap(columns.first { $0.name == label }, label) }
        return try LinearRegression.fit(response: find(response), predictors: predictors.map(find))
    }
}

// Test the independent report snapshot in MPX after the worksheet model becomes stale.
func writeHistoricalReport(_ project: SigmaProject, to file: URL) throws {
    XCTAssertThrowsError(try MinitabProjectWriting.encode(project)) {
        XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
    }
    var historical = project
    historical.workbook.sheets[0].dataRevision = UUID()
    try MinitabProjectWriting.encode(historical).write(to: file)
}


// Exercise the native model codec in memory without delivering an unsafe worksheet to Minitab.
func roundTripLinearRecords(_ runs: [AnalysisRun], in sheet: Worksheet,
                            restoringInto destination: Worksheet? = nil) throws -> [AnalysisRun] {
    var records: [[String: Any]] = []
    _ = try MinitabModelWriting.graph(runs, sheet: sheet, uri: "/sheets/1/sheet") { _, record in
        if record["ModelType"] as? Int == 5 { records.append(record) }
    }
    records.reverse()
    let bytes = try JSONSerialization.data(withJSONObject: records)
    let entries = try JSONDecoder().decode([MinitabStoredModel.Entry].self, from: bytes)
    let restored = MinitabStoredModel.restore(entries.map { ($0, 5) }, objects: entries, sheetURI: "sheets/1/sheet",
                                             worksheet: destination ?? sheet, archive: records)
    XCTAssertEqual(restored.count, records.count)
    return restored
}
