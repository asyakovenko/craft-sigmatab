import XCTest
@testable import SigmaCore

final class GeneralLinearModelTests: XCTestCase {
    func testCancellingNormalizationErrorsPreserveIntercept() throws {
        let data = Data("""
            {"response":"Y","predictors":[{"id":"C2","name":"X","levels":[]},{"id":"C3","name":"Z","levels":[]}],
             "confidence":0.95,"yCenter":1,"centers":[0,0,0],"scales":[2,3,3],
             "coefficients":[0,1.6069380442589903e60,-1.6069380442589903e60],
             "inverse":[[1,0,0],[0,1,0],[0,0,1]],"s":1,"critical":2}
            """.utf8)
        let model = try JSONDecoder().decode(LinearRegressionModel.self, from: data)
        XCTAssertEqual(try model.predict([.number(1), .number(1)]).value, 1)
    }

    func testSingleFactorInteractionAndWholeModelAgree() throws {
        let x = (0..<12).map { $0 % 2 == 0 ? -1.0 : 1.0 }
        let y = x.indices.map { 1.1911471682225427 * Double($0/4 - 1) * x[$0] + ($0 % 4 < 2 ? -1 : 1) }
        let response = Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number))
        let covariate = Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number))
        let factor = Column(id: "C3", name: "G", kind: .text, values: x.indices.map { .text(["A", "B", "C"][$0/4]) })
        let model = try LinearRegression.fit(response: response, predictors: [covariate, factor],
            factorCoding: .effects, explicitTerms: [RegressionTerm(["C2", "C3"])])
        XCTAssertGreaterThan(try XCTUnwrap(model.anova[0].p), 0.05)
        XCTAssertEqual(model.anova[0].p, model.anova[1].p)
    }

    func testInteractionUsesAllFactorContrastsBeforeRounding() throws {
        for (k, effect, reject) in [(2, 1.3342449194285673, false), (3, 1.6036291419440967, false),
                                    (3, 1.603629141944097, true)] {
            let n = k == 2 ? 16 : 12
            var y = [Cell](), x = [Cell](), group = [Cell](), weights = [Cell]()
            for i in 0..<n {
                let j = (i / 4) % k, a = i % 2 == 0 ? -1.0 : 1.0
                let effectAtLevel = (Double(j) - Double(k-1)/2) * a * effect
                y.append(.number(effectAtLevel + Double((i/2)%2)*2 - 1))
                x.append(.number(a))
                group.append(.text(["A", "B", "C"][j]))
                weights.append(.number(k == 2 && j == 1 ? 2 : 1))
            }
            let columns = [y, x, group, weights].enumerated().map { i, values in
                Column(id: "C\(i+1)", name: "C\(i+1)", kind: i == 2 ? .text : .numeric, values: values)
            }
            let book = Workbook(name: "Effect", sheets: [Worksheet(id: 1, name: "W", rowCount: n, columns: columns)])
            for mode in ["REGRESS", "GLM"] {
                for coding in ["BINARY", "EFFECT"] {
                    let command = "\(mode);\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\n\(coding);\nWEIGHT C4;\nTERMS C2 C3 C2*C3"
                    let full = try SessionCommands.execute(command + ".", workbook: book, sheetID: 1)
                    let model = try XCTUnwrap(full.reports.first?.regression)
                    XCTAssertEqual(model.anova[3].df, k-1)
                    XCTAssertEqual(try XCTUnwrap(model.anova[3].p) < 0.05, reject)
                    let selection = try SessionCommands.execute(command + ";\nFORWARD;\nAENTER 0.05;\nFORCE C2 C3.",
                                                                workbook: book, sheetID: 1)
                    XCTAssertNil(selection.issue)
                    XCTAssertEqual(selection.reports.first?.regression?.coefficients.count, reject ? 2*k : k+1)
                }
            }
        }
    }

    func testCoefficientUncertaintyUsesTheWorksheetOriginAfterReopening() throws {
        // With two x values per level the fitted lines are fixed by the cell means.
        // Moving the origins together changes B. Moving them apart changes the intercept.
        let small = 0.38822255259889715, large = 2.388222552598897
        let y = [small, -large, large, -small, -large, small, -small, large]
        let levels: [Cell] = y.indices.map { .text($0 < 4 ? "A" : "B") }
        for (a, b, coding, index, error, upper) in [
            (-4096.0, 4096.0, "BINARY", 2, 4096.000122070311, 11372.319489811682),
            (-0x1p40, 0x1p40, "EFFECT", 0, 0x1p39, 2.8896500819969676e-5),
            (0x1p40, 0x1p40, "BINARY", 2, 0x1p40, 5.779300163993935e-5)
        ] {
            let x: [Cell] = y.indices.map { .number(($0 < 4 ? a : b) + ($0 % 2 == 0 ? -1 : 1)) }
            let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number)),
                           Column(id: "C2", name: "X", kind: .numeric, values: x),
                           Column(id: "C3", name: "Group", kind: .text, values: levels)]
            let book = Workbook(name: "Levels", sheets: [Worksheet(id: 1, name: "W", rowCount: y.count, columns: columns)])
            for mode in ["REGRESS", "GLM"] {
                let cmd = "\(mode);\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\n\(coding);\nTERMS C2 C3 C2*C3."
                let output = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
                XCTAssertNil(output.issue)
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let fit = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first?.regression)
                let row = fit.coefficients[index]
                XCTAssertEqual(row.standardError, error, accuracy: 2 * error.ulp)
                XCTAssertLessThan(row.lower, 0)
                XCTAssertEqual(row.upper, upper, accuracy: 1e-8)
                XCTAssertGreaterThan(try XCTUnwrap(row.p), 0.05)
            }
        }
    }

    func testInteractionWithDifferentCovariateOriginsByLevel() throws {
        // Each cell has two observations with opposite unit errors.
        // Moving the origin within a level cannot change that level's slope.
        for (k, slope, p, se) in [(2, 1.3882211643763445, 0.05000014204770669, 1.0),
                                  (3, 1.7975032172128096, 0.05.nextDown, 1.5275252316519465)] {
            var y = [Cell](), x = [Cell](), group = [Cell](), weights = [Cell]()
            for i in 0..<(k*4) {
                let j = i/4, code = Double(2*j+1-k)
                let offset = i % 2 == 0 ? -1.0 : 1.0
                let mean = code / Double(k-1) * offset * slope
                y.append(.number(mean + Double((i/2)%2)*2 - 1))
                x.append(.number(code * 0x1p40 + offset))
                group.append(.text(["A", "B", "C"][j]))
                weights.append(.number(k == 2 ? 1 : Double(1 << j)))
            }
            let columns = [y, x, group, weights].enumerated().map { i, values in
                Column(id: "C\(i+1)", name: "C\(i+1)", kind: i == 2 ? .text : .numeric, values: values)
            }
            let book = Workbook(name: "Levels", sheets: [Worksheet(id: 1, name: "W", rowCount: y.count, columns: columns)])
            for mode in ["REGRESS", "GLM"] {
                for coding in ["BINARY", "EFFECT"] {
                    let command = "\(mode);\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\n\(coding);\nWEIGHT C4;\nTERMS C2 C3 C2*C3"
                    let full = try SessionCommands.execute(command + ".", workbook: book, sheetID: 1)
                    XCTAssertNil(full.issue)
                    let saved = SigmaProject(workbook: full.workbook, runs: full.reports)
                    let fit = try XCTUnwrap(SigmaProject.decode(saved.encode()).runs.first?.regression)
                    let area = try XCTUnwrap(fit.anova[3].p)
                    XCTAssertEqual(area, p, accuracy: 1e-12)
                    XCTAssertEqual(area < 0.05, p < 0.05)
                    let pred = try fit.model.predict([x[0], group[0]])
                    XCTAssertEqual(pred.value, slope, accuracy: 1e-12)
                    XCTAssertEqual(pred.standardError, se, accuracy: 1e-12)
                    let selected = try SessionCommands.execute(command + ";\nFORWARD;\nAENTER 0.05;\nFORCE C2 C3.",
                                                               workbook: book, sheetID: 1)
                    XCTAssertNil(selected.issue)
                    XCTAssertEqual(selected.reports.first?.regression?.coefficients.count, p < 0.05 ? 2*k : k+1)
                }
            }
        }
    }

    func testDominantSlopePreservesFittedCellMeans() throws {
        for main in [12288.0, 196608.0] {
            let x = [-1.0, 1, -1, 1, -1, 1, -1, 1]
            let z = [-1.0, -1, 1, 1, -1, -1, 1, 1]
            let mean = x.indices.map { main * x[$0] + 1.7352781907486215 * x[$0] * z[$0] }
            let y = x.indices.map { mean[$0] + ($0 < 4 ? -1 : 1) }
            let columns = [y, x, z, x.map { $0 > 0 ? 4.0 : 1.0 }].enumerated().map { i, data in
                Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: data.map(Cell.number))
            }
            let fit = try LinearRegression.fit(response: columns[0], predictors: [columns[1], columns[2]],
                                               additionalTerms: [RegressionTerm(["C2", "C3"])], weights: columns[3])
            for i in 0..<4 {
                let prediction = try fit.model.predict([.number(x[i]), .number(z[i])])
                XCTAssertEqual(prediction.value, mean[i], accuracy: mean[i].ulp)
            }
        }
    }

    func testShiftedCovariateRetainsEachFactorContrastAndFractionalMean() throws {
        let shift = 1e16
        var x: [Cell] = [], group: [Cell] = [], y: [Cell] = []
        for g in 0..<3 {
            for a in [-4.0, -2, 0, 2, 4, 6] {
                for noise in [-0.125, 0.125] {
                    let effect = Double(g) * (4 + 2 * a)
                    x.append(.number(shift + a))
                    group.append(.text(["A", "B", "C"][g]))
                    y.append(.number(1 + a + a * a / 8 + effect + noise))
                }
            }
        }
        let sheet = Worksheet(id: 1, name: "Study", rowCount: y.count, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: y),
            Column(id: "C2", name: "Group", kind: .text, values: group),
            Column(id: "C3", name: "X", kind: .numeric, values: x)
        ])
        for coding in ["BINARY", "EFFECT"] {
            let result = try SessionCommands.execute("""
                GLM;
                  RESPONSE C1;
                  CONTINUOUS C3;
                  CATEGORICAL C2;
                  TERMS C3 C2 C3*C3 C2*C3;
                  \(coding);
                  MEANS C2.
                """, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let run = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            let fit = try XCTUnwrap(run.regression)
            let comparison = try run.compare(in: sheet, terms: [RegressionTerm(["C2"])],
                                             methods: [.fisher], cancellation: {})
            let groups = try XCTUnwrap(comparison.families.first?.groups)
            // The true mean shift + 1 lies between two adjacent representable inputs.
            for (i, label) in ["A", "B", "C"].enumerated() {
                let expected = 2.125 + 6 * Double(i)
                let adjusted = try XCTUnwrap(fit.marginalMeans?.first { $0.level.text == label })
                XCTAssertEqual(adjusted.prediction.value, expected, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(groups.first { $0.level == label }).mean, expected, accuracy: 1e-10)
                let point = fit.model.predictors.map { $0.id == "C2" ? Cell.text(label) : .number(shift + 2) }
                XCTAssertEqual(try fit.model.predict(point).value, 3.5 + 8 * Double(i), accuracy: 1e-10)
            }
        }
    }

    func testCompareUnbalancedGLMUsesFittedCovariance() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GLM_SAMPLES"] else {
            throw XCTSkip("MINITAB_GLM_SAMPLES is not set")
        }
        var workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("LightOutput.MWX"))
        var sheet = try XCTUnwrap(workbook.sheets.first)
        try sheet.deleteRows(IndexSet([0, 3, 10, 14, 16]))
        try workbook.replaceSheet(sheet)
        let result = try SessionCommands.execute("""
            GLM;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3;
              TERMS C2 C3 C2*C3;
              EFFECT.
            COMPARE C1;
              PAIRWISE C3;
              TUKEY;
              TGROUPING;
              TMTEST.
            COMPARE C1;
              MCONTROL C3;
              LEVELS C3 1;
              DUNNETT;
              ALTERNATIVE 1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let pairwise = try XCTUnwrap(result.reports[1].mixedComparisons?.families.first)
        let pair = try XCTUnwrap(pairwise.pairs.first)
        XCTAssertEqual(pairwise.groups[0].mean, 1049.9696969696965, accuracy: 1e-8)
        XCTAssertEqual(pairwise.groups[1].mean, 968.2366771159872, accuracy: 1e-8)
        XCTAssertEqual(pair.difference, -81.73301985370925, accuracy: 1e-8)
        XCTAssertEqual(pair.standardError, 71.15892050719799, accuracy: 1e-8)
        XCTAssertEqual(pair.df, 16)
        XCTAssertEqual(try XCTUnwrap(pair.p), 0.4994309272082742, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(pair.lower), -265.34658027143456, accuracy: 1e-6)
        let controlled = try XCTUnwrap(result.reports[2].mixedComparisons?.families.first)
        let dunnett = try XCTUnwrap(controlled.pairs.first)
        XCTAssertEqual(controlled.groups.filter(\.control).map(\.level), ["1"])
        XCTAssertEqual(try XCTUnwrap(dunnett.p), 0.9470543302907792, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(dunnett.lower), -227.71302964016667, accuracy: 1e-5)
        XCTAssertNil(dunnett.upper)
        let original = SigmaProject(workbook: result.workbook, runs: result.reports)
        let reopened = try SigmaProject.decode(original.encode())
        XCTAssertEqual(reopened, original)
        let repeated = try SessionCommands.execute("COMPARE C1;\nPAIRWISE C3;\nTUKEY.", workbook: reopened.workbook,
                                                  sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(repeated.issue)
        XCTAssertEqual(repeated.reports.first?.mixedComparisons?.families.first, pairwise)
        let correlation = try StudentizedRange.CorrelatedNormal([[1, 0.25, 0.4], [0.25, 1, 0.55], [0.4, 0.55, 1]], cancellation: {})
        let probability = try StudentizedRange(count: 4).dunnettSurvival(2.1, df: 12, twoSided: true, normal: correlation)
        XCTAssertEqual(probability, 0.14162458409055245, accuracy: 0.0001)
    }

    func testStoredInteractionPredictsEverySinteringCell() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GLM_SAMPLES"] else {
            throw XCTSkip("MINITAB_GLM_SAMPLES is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("SinteringTime.MWX"))
        let sheet = project.workbook.sheets[0]
        let model = try XCTUnwrap(project.runs.first?.storedLinearRegression)
        for time in [100.0, 150, 200] {
            for metal in [1.0, 2, 3] {
                let values = sheet.columns[2].values.indices.compactMap { i -> Double? in
                    guard sheet.columns[0].values[i] == .number(time), sheet.columns[1].values[i] == .number(metal) else { return nil }
                    return sheet.columns[2].values[i].number
                }
                XCTAssertEqual(values.count, 3)
                let prediction = try model.predict([.number(time), .number(metal)])
                XCTAssertEqual(prediction.value, values.reduce(0, +) / Double(values.count), accuracy: 1e-12)
            }
        }
    }

    func testStoredGLMTransfersThroughMWXAndMPXWithPredictionAndComparisons() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GLM_SAMPLES"] else {
            throw XCTSkip("MINITAB_GLM_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("LightOutput.MWX")
        let imported = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(imported.workbook.sheets.first)
        let original = try XCTUnwrap(imported.runs.first { $0.storedLinearRegression != nil })
        let originalRecord = try XCTUnwrap(original.minitabLinearRegressionRecord)
        let originalModel = try XCTUnwrap(original.storedLinearRegression)
        let prediction = try originalModel.predict([.number(125), .number(3)])
        XCTAssertEqual(prediction.value, 1054.6666666667, accuracy: 1e-8)
        XCTAssertEqual(prediction.meanLower, 1031.476492937, accuracy: 1e-8)

        let fresh = try SessionCommands.execute("""
            GLM;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3;
              TERMS C2 C3 C2*C2 C2*C3 C2*C2*C3;
              EFFECT.
            """, workbook: imported.workbook, sheetID: sheet.id)
        XCTAssertNil(fresh.issue)
        let calculated = SigmaProject(workbook: fresh.workbook, runs: fresh.reports)
        for project in [imported, calculated] {
            let projectSheet = try XCTUnwrap(project.workbook.sheets.first)
            let worksheetData = try MinitabWorksheetWriting.encode(projectSheet, runs: project.runs)
            let projectData = try MinitabProjectWriting.encode(project)
            for (data, suffix) in [(worksheetData, "mwx"), (projectData, "mpx")] {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                defer { try? FileManager.default.removeItem(at: url) }
                try data.write(to: url)
                let reopened = try WorkbookReading.openProject(url)
                let restored = try XCTUnwrap(reopened.runs.first { $0.storedLinearRegression != nil })
                let recoveredRecord = try XCTUnwrap(restored.minitabLinearRegressionRecord)
                if project.runs.first?.storedLinearRegression != nil { XCTAssertEqual(recoveredRecord, originalRecord) }
                let model = try XCTUnwrap(restored.storedLinearRegression)
                let recovered = try model.predict([.number(125), .number(3)])
                XCTAssertEqual(recovered.value, prediction.value, accuracy: 1e-8)
                XCTAssertEqual(recovered.predictionLower, prediction.predictionLower, accuracy: 1e-8)
                let restoredSheet = try XCTUnwrap(reopened.workbook.sheets.first)
                let result = try SessionCommands.execute("""
                    PREDICT C1;
                      KPREDICTORS 125 3;
                      PFITS C4.
                    COMPARE C1;
                      PAIRWISE C3;
                      TUKEY.
                    """, workbook: reopened.workbook, sheetID: restoredSheet.id, availableModels: reopened.runs)
                XCTAssertNil(result.issue)
                XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[3].values[0].number), prediction.value, accuracy: 1e-8)
                let comparison = try XCTUnwrap(result.reports.last?.mixedComparisons?.families.first)
                XCTAssertEqual(comparison.groups.map(\.level), ["1", "2", "3"])
                XCTAssertEqual(comparison.groups[2].mean, prediction.value, accuracy: 1e-8)
                XCTAssertEqual(comparison.pairs.first?.df, 18)
            }
        }
    }

    func testPublishedLightOutputModel() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GLM_SAMPLES"] else {
            throw XCTSkip("MINITAB_GLM_SAMPLES is not set")
        }
        let columns = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("LightOutput.MWX"))
            .sheets[0].columns
        let response = try XCTUnwrap(columns.first { $0.name == "LightOutput" })
        let temperature = try XCTUnwrap(columns.first { $0.name == "Temperature" })
        let glass = try XCTUnwrap(columns.first { $0.name == "GlassType" })
        let t = temperature.id, g = glass.id
        let result = try LinearRegression.fit(response: response, predictors: [temperature, glass],
                                              categorical: [g], factorCoding: .effects,
                                              additionalTerms: [RegressionTerm([t, t]), RegressionTerm([g, t]), RegressionTerm([t, g, t])])

        XCTAssertEqual(result.observations.count, 27)
        XCTAssertEqual(result.errorDF, 18)
        XCTAssertEqual(result.s, 19.1185, accuracy: 0.00005)
        XCTAssertEqual(result.rSquared, 0.9973, accuracy: 0.00005)
        XCTAssertEqual(result.adjustedRSquared, 0.9961, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(result.predictedRSquared), 0.9939, accuracy: 0.00005)
        let terms = Array(result.anova[1...5])
        XCTAssertEqual(terms.map(\.df), [1, 2, 1, 2, 2])
        for (row, expected) in zip(terms, [262884.0, 41416, 190579, 51126, 64374]) {
            XCTAssertEqual(row.sumSquares, expected, accuracy: 0.51)
        }
        for (row, expected) in zip(terms, [719.21, 56.65, 521.39, 69.94, 88.06]) {
            XCTAssertEqual(try XCTUnwrap(row.f), expected, accuracy: 0.0051)
        }
        let estimates = [-4969.0, 83.87, 1323, 1554, -0.2852, -24.40, -27.87, 0.1124, 0.1220]
        let tolerances = [0.51, 0.0051, 0.51, 0.51, 0.000051, 0.0051, 0.0051, 0.000051, 0.000051]
        XCTAssertEqual(result.coefficients.count, estimates.count)
        for (index, expected) in estimates.enumerated() {
            XCTAssertEqual(result.coefficients[index].estimate, expected, accuracy: tolerances[index])
        }
        XCTAssertEqual(result.observations[10].residual, 35, accuracy: 0.000001)
        XCTAssertEqual(result.observations[16].residual, -35, accuracy: 0.000001)
        XCTAssertNil(result.model.predictors[1].referenceLevel)
        let means = try XCTUnwrap(result.marginalMeans)
        XCTAssertEqual(means.map(\.level), [.number(1), .number(2), .number(3)])
        let lastMean = try XCTUnwrap(means.last).prediction
        XCTAssertEqual(lastMean.value, 1054.666666667, accuracy: 1e-8)
        XCTAssertEqual(lastMean.meanLower, 1031.476492937, accuracy: 1e-8)
        XCTAssertEqual(lastMean.meanUpper, 1077.856840401, accuracy: 1e-8)
        let tMean = temperature.values.compactMap(\.number).reduce(0, +) / 27
        for mean in means {
            let predicted = try result.model.predict([.number(tMean), mean.level])
            XCTAssertEqual(mean.prediction, predicted)
        }

        let run = AnalysisRun(title: "GLM", worksheet: "Sample", inputs: [response.name], metrics: [], regression: result)
        let project = SigmaProject(workbook: Workbook(name: "Sample", sheets: []), runs: [run])
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened, project)
        let model = try XCTUnwrap(reopened.runs.first?.regression?.model)
        for (index, row) in result.observations.enumerated() {
            let predicted = try model.predict([temperature.values[index], glass.values[index]])
            XCTAssertEqual(predicted.value, row.fitted, accuracy: 1e-8)
        }
    }

    func testGLMCommandReproducesLightOutputAndStoresItsModel() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GLM_SAMPLES"] else {
            throw XCTSkip("MINITAB_GLM_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("LightOutput.MWX")
        let workbook = try WorkbookReading.read(file)
        let result = try SessionCommands.execute("""
            GLM;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3;
              TERMS C2 C3 C2*C2 C2*C3 C2*C3*C2;
              EFFECT;
              MEANS C3 C2;
              TEST C2 / ERROR;
              TEXPAND;
              TDIAGNOSTICS 1;
              FITS C4;
              RESIDUALS C5;
              COEFFICIENTS C6;
              SMEANS C7;
              XMATRIX M1.
            PREDICT C1;
              KPREDICTORS 125 3;
              PFITS C8.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let first = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(first.title, "Общая линейная модель")
        let fit = try XCTUnwrap(first.regression)
        XCTAssertEqual(fit.errorDF, 18)
        XCTAssertEqual(fit.s, 19.1185, accuracy: 0.00005)
        XCTAssertEqual(fit.rSquared, 0.9973, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(fit.anova[1].f), 719.21, accuracy: 0.0051)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[4].values[10].number), 35, accuracy: 1e-9)
        XCTAssertEqual(result.worksheet.columns[5].values.prefix(9).compactMap(\.number), fit.coefficients.map(\.estimate))
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[6].values[2].number), 1054.666666667, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[7].values[0].number), 1054.666666667, accuracy: 1e-8)
        let matrix = try result.worksheet.matrixColumns(1)
        XCTAssertEqual(matrix.compactMap { $0.values.first?.number }, [1, 100, 1, 0, 10_000, 100, 0, 10_000, 0])
        XCTAssertEqual(matrix.map { $0.values.count }, Array(repeating: 27, count: 9))
        let tables = try XCTUnwrap(first.minitabTables)
        let custom = try XCTUnwrap(tables.first { $0.title == "Пользовательские F-тесты" })
        XCTAssertEqual(try XCTUnwrap(custom.rows.first?[4].number), try XCTUnwrap(fit.anova[1].f), accuracy: 1e-10)
        XCTAssertTrue(tables.contains { $0.title == "Расширенная ANOVA" && $0.headers.contains("Последовательная сумма квадратов") })
        XCTAssertEqual(tables.first { $0.title == "Диагностика наблюдений" }?.rows.count, 27)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testGLMCommandAddsNestedTermAndHonorsRequestedTables() throws {
        let values: [[Double]] = [
            [1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2],
            [1, 1, 1, 2, 2, 2, 1, 1, 1, 2, 2, 2],
            [9, 10, 11, 13, 14, 15, 19, 20, 21, 27, 28, 29]
        ]
        let columns = zip(["Plant", "Device", "Y"], values).enumerated().map { index, item in
            Column(id: "C\(index + 1)", name: item.0, kind: .numeric, values: item.1.map(Cell.number))
        }
        let sheet = Worksheet(id: 0, name: "Nested", rowCount: values[0].count, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            GLM;
              RESPONSE C3;
              CATEGORICAL C1 C2;
              TERMS C1;
              NESTED C2(C1);
              NODEFAULT;
              TMEANS;
              MEANS C2.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(run.generalLinearTablesOnly, true)
        XCTAssertEqual(run.regression?.anova[2].source, "Device (Plant)")
        XCTAssertEqual(run.regression?.anova[2].df, 2)
        XCTAssertEqual(run.minitabTables?.compactMap(\.title), ["Скорректированные средние"])
        let means = try XCTUnwrap(run.regression?.marginalMeans)
        XCTAssertEqual(means.map(\.context), ["Plant = 1", "Plant = 1", "Plant = 2", "Plant = 2"])
        for (actual, expected) in zip(means.map(\.prediction.value), [10.0, 14, 20, 28]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-11)
        }
    }

    func testUnbalancedFactorInteractionAndModelValidation() throws {
        let groups = Array(repeating: "A", count: 3) + Array(repeating: "B", count: 2)
            + Array(repeating: "A", count: 2) + Array(repeating: "B", count: 4)
        let a = Column(id: "A", name: "Group", kind: .text, values: groups.map(Cell.text))
        let b = Column(id: "B", name: "Site", kind: .text,
                       values: (Array(repeating: "East", count: 5) + Array(repeating: "West", count: 6)).map(Cell.text))
        let y = Column(id: "Y", name: "Y", kind: .numeric,
                       values: [9.0, 10, 11, 18, 22, 29, 31, 45, 48, 52, 55].map(Cell.number))
        let result = try LinearRegression.fit(response: y, predictors: [a, b], factorCoding: .effects,
                                              additionalTerms: [RegressionTerm([a.id, b.id])])
        let means = try XCTUnwrap(result.marginalMeans)
        XCTAssertEqual(means[0].prediction.value, 20, accuracy: 1e-10)
        XCTAssertEqual(means[1].prediction.value, 35, accuracy: 1e-10)
        XCTAssertEqual(means[2].prediction.value, 15, accuracy: 1e-10)
        XCTAssertEqual(means[3].prediction.value, 40, accuracy: 1e-10)
        let varianceOfContrast = [3, 2, 2, 4].reduce(0.0) { $0 + 1 / Double($1) }
        XCTAssertEqual(result.anova[3].sumSquares, 100 / varianceOfContrast, accuracy: 1e-9)
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [a, b], factorCoding: .effects,
                                                      additionalTerms: [RegressionTerm([a.id, a.id])]))
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [a, b], factorCoding: .effects,
                                                      additionalTerms: [RegressionTerm(["missing", b.id])]))
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [a, b], factorCoding: .effects,
                                                      additionalTerms: [RegressionTerm([a.id, b.id]), RegressionTerm([b.id, a.id])]))
        let x = Column(id: "X", name: "X", kind: .numeric, values: y.values.indices.map { .number(Double($0)) })
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [x, a], factorCoding: .effects,
                                                      additionalTerms: [RegressionTerm([x.id, x.id]), RegressionTerm([x.id, x.id, a.id])])) {
            XCTAssertTrue($0.localizedDescription.contains("X × Group"))
        }
    }

    func testWeightedPolynomialGLMAndSavedPrediction() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GLM_SAMPLES"] else {
            throw XCTSkip("MINITAB_GLM_SAMPLES is not set")
        }
        let columns = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("LightOutput.MWX"))
            .sheets[0].columns
        let response = try XCTUnwrap(columns.first { $0.name == "LightOutput" })
        let temperature = try XCTUnwrap(columns.first { $0.name == "Temperature" })
        let glass = try XCTUnwrap(columns.first { $0.name == "GlassType" })
        let t = temperature.id, g = glass.id
        let pattern = [1.0, 2, 4, 2, 3, 5, 4, 5, 1].map(Cell.number)
        var weights = Column(id: "W", name: "Precision", kind: .numeric, values: pattern + pattern + pattern)
        weights.values[10] = .number(0)
        weights.values[15] = .missing
        let result = try LinearRegression.fit(response: response, predictors: [temperature, glass],
                                              categorical: [g], factorCoding: .effects,
                                              additionalTerms: [RegressionTerm([t, t]), RegressionTerm([t, g]), RegressionTerm([t, t, g])],
                                              weights: weights)
        XCTAssertEqual(result.errorDF, 16)
        XCTAssertEqual(result.s, 25.294284304015818, accuracy: 1e-8)
        XCTAssertEqual(result.rSquared, 0.9982584672504821, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.press), 33536.5101605566, accuracy: 1e-5)
        for (row, expected) in zip(result.anova[1...5], [652322.759382882, 116446.80200557376, 480834.90006386704,
                                                       150118.51611482247, 194483.72796210958]) {
            XCTAssertEqual(row.sumSquares, expected, accuracy: 1e-5)
        }
        let mean = try XCTUnwrap(result.marginalMeans?.last?.prediction)
        XCTAssertEqual(mean.value, 1063.4477485671534, accuracy: 1e-7)
        let run = AnalysisRun(title: "GLM", worksheet: "Sample", inputs: [response.name], metrics: [], regression: result)
        let project = SigmaProject(workbook: Workbook(name: "Sample", sheets: []), runs: [run])
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened, project)
        let model = try XCTUnwrap(reopened.runs.first?.regression?.model)
        let prediction = try model.predict([.number(125), .number(3)])
        XCTAssertEqual(prediction.value, 1057.9, accuracy: 1e-7)
        XCTAssertEqual(prediction.predictionLower, 1001.661309625783, accuracy: 1e-7)
    }

    func testFurnaceFixedHierarchyMatchesPublishedSumsOfSquares() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_NESTED_SAMPLES"] else {
            throw XCTSkip("MINITAB_NESTED_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("FurnaceTemperature.MWX")
        let columns = try WorkbookReading.read(url).sheets[0].columns
        func find(_ name: String) throws -> Column { try XCTUnwrap(columns.first { $0.name == name }) }
        let y = try find("Temp"), plant = try find("Plant"), operatorColumn = try find("Operator"), shift = try find("Shift")
        let predictors = [plant, operatorColumn, shift]
        let result = try LinearRegression.fit(response: y, predictors: predictors, categorical: Set(predictors.map(\.id)),
                                              factorCoding: .effects,
                                              nesting: [RegressionNesting(operatorColumn.id, within: [plant.id]),
                                                        RegressionNesting(shift.id, within: [operatorColumn.id])])
        XCTAssertEqual(result.observations.count, 192)
        XCTAssertEqual(result.errorDF, 128)
        let terms = result.anova[1...3]
        XCTAssertEqual(terms.map(\.source), ["Plant", "Operator (Plant)", "Shift (Plant, Operator)"])
        XCTAssertEqual(terms.map(\.df), [3, 12, 48])
        for (term, expected) in zip(terms, [731.515625, 499.8125, 1534.9166666666667]) {
            XCTAssertEqual(term.sumSquares, expected, accuracy: 1e-7)
        }
        for (term, expected) in zip(terms, [19.654492023509714, 3.357262804366073, 2.5775258886090144]) {
            XCTAssertEqual(try XCTUnwrap(term.f), expected, accuracy: 1e-9)
        }
        XCTAssertEqual(result.anova[4].sumSquares, 1588, accuracy: 1e-7)
        let mean = try XCTUnwrap(result.marginalMeans?.first { $0.factor == "Operator" && $0.context == "Plant = 1" && $0.level == .number(1) })
        XCTAssertEqual(mean.prediction.value, 475.4166666666667, accuracy: 1e-8)
        let run = AnalysisRun(title: "GLM", worksheet: "Sample", inputs: [y.name], metrics: [], regression: result)
        let project = SigmaProject(workbook: Workbook(name: "Sample", sheets: []), runs: [run])
        let reopened = try SigmaProject.decode(project.encode())
        let model = try XCTUnwrap(reopened.runs.first?.regression?.model)
        XCTAssertEqual(reopened, project)
        let fit = try model.predict([.number(1), .number(1), .number(1)])
        XCTAssertEqual(fit.value, 476.6666666666667, accuracy: 1e-9)
        XCTAssertEqual(fit.meanLower, 472.64289625695164, accuracy: 1e-8)
    }

    func testNestedCellWithTwoParentsAndNestedByCovariateInteraction() throws {
        var samples: [(a: Double, b: Double, c: Double, x: Double, y: Double)] = []
        for a in 0...1 {
            for b in 0...1 {
                for c in 1...(a + b == 0 ? 1 : 2) {
                    for (x, noise) in [(-1.0, 0.5), (0, -1), (1, 0.5)] {
                        let intercept = Double(10 + 4 * a + 6 * b + a * b + 2 * (c - 1))
                        let y = intercept + Double(3 + c) * x + noise
                        samples.append((Double(a), Double(b), Double(c), x, y))
                    }
                }
            }
        }
        func column(_ name: String, values: [Double]) -> Column {
            Column(id: name, name: name, kind: .numeric, values: values.map(Cell.number))
        }
        let a = column("A", values: samples.map(\.a)), b = column("B", values: samples.map(\.b))
        let c = column("C", values: samples.map(\.c)), x = column("X", values: samples.map(\.x))
        let y = column("Y", values: samples.map(\.y))
        let result = try LinearRegression.fit(response: y, predictors: [a, b, c, x], categorical: ["A", "B", "C"],
                                              factorCoding: .effects, additionalTerms: [RegressionTerm(["A", "B"]), RegressionTerm(["C", "X"]),
                                                                                       RegressionTerm(["A", "X"]), RegressionTerm(["B", "X"]),
                                                                                       RegressionTerm(["A", "B", "X"])],
                                              nesting: [RegressionNesting("C", within: ["B", "A"])])
        XCTAssertEqual(result.anova[3].source, "C (A, B)")
        XCTAssertEqual(result.anova[3].df, 3)
        XCTAssertEqual(result.anova[6].df, 3)
        XCTAssertEqual(result.marginalMeans?.filter { $0.factor == "C" }.count, 7)
        XCTAssertEqual(try result.model.predict([.number(0), .number(0), .number(1), .number(0)]).value, 10, accuracy: 1e-10)
        XCTAssertEqual(try result.model.predict([.number(1), .number(1), .number(2), .number(1)]).value, 28, accuracy: 1e-10)
        XCTAssertThrowsError(try result.model.predict([.number(0), .number(0), .number(2), .number(0)]))
        XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [a, b, c, x], categorical: ["A", "B", "C"],
                                                      factorCoding: .effects,
                                                      nesting: [RegressionNesting("A", within: ["C"]), RegressionNesting("C", within: ["A"])])) {
            XCTAssertTrue($0.localizedDescription.contains("цикл"))
        }
    }

    func testInteractionOfNestedFactorsKeepsOnlyCompatibleBlocks() throws {
        let keys = (0..<16).map { (plant: $0 / 8, operatorID: $0 / 4 % 2, tester: $0 / 2 % 2) }
        let a = Column(id: "A", name: "A", kind: .numeric, values: keys.map { .number(Double($0.plant)) })
        let b = Column(id: "B", name: "B", kind: .numeric, values: keys.map { .number(Double($0.operatorID)) })
        let c = Column(id: "C", name: "C", kind: .numeric, values: keys.map { .number(Double($0.tester)) })
        let y = Column(id: "Y", name: "Y", kind: .numeric, values: keys.enumerated().map { i, key in
            let effect = key.operatorID == key.tester ? key.plant + 1 : -(key.plant + 1)
            return .number(Double(10 + 4 * key.plant + effect + (i.isMultiple(of: 2) ? -1 : 1)))
        })
        let result = try LinearRegression.fit(response: y, predictors: [a, b, c], categorical: ["A", "B", "C"],
                                              factorCoding: .effects, additionalTerms: [RegressionTerm(["B", "C"])],
                                              nesting: [RegressionNesting("B", within: ["A"]), RegressionNesting("C", within: ["A"])])
        XCTAssertEqual(result.anova[4].df, 2)
        XCTAssertEqual(result.anova[4].sumSquares, 40, accuracy: 1e-10)
        XCTAssertEqual(result.errorDF, 8)
        XCTAssertEqual(try result.model.predict([.number(1), .number(1), .number(1)]).value, 16, accuracy: 1e-10)
    }
}
