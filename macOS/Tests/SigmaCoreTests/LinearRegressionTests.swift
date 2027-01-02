import XCTest
@testable import SigmaCore

final class LinearRegressionTests: XCTestCase {
    func testClosePredictorsSkipRedundantTermAfterGrowingPivots() throws {
        // Eleven forced effects plus an intercept, then an exact duplicate.
        for order in [Array(0...11) + [0,0], [0] + Array((1...11).reversed()) + [0,0]] {
            let terms: [[Double]] = (0..<11).map { j in order.map { i in j < i ? -1.0 : 1.0 } }
            var y = terms[0]
            y[12] += 1
            y[13] -= 1
            let columns = ([y] + terms + [terms[10]]).enumerated().map { j, v in
                Column(id: "C\(j+1)", name: "C\(j+1)", kind: .numeric, values: v.map(Cell.number))
            }
            let w = Worksheet(id: 1, name: "W", rowCount: y.count, columns: columns)
            let names = columns.dropFirst().map(\.id)
            let predictors = names.joined(separator: " ")
            let forced = names.dropLast().joined(separator: " ")
            for verb in ["REGRESS","GLM"] {
                let script = "\(verb);\nRESPONSE C1;\nCONTINUOUS \(predictors);\nTERMS \(predictors);\nFORWARD;\nFORCE \(forced)."
                let cmd = try SessionCommands.execute(script, workbook: Workbook(name: "W", sheets: [w]), sheetID: 1)
                XCTAssertNil(cmd.issue)
                let model = try XCTUnwrap(cmd.reports.first?.regression)
                XCTAssertEqual(model.coefficients.map(\.term).dropFirst(), names.dropLast())
                XCTAssertEqual(model.s, 1, accuracy: 1e-12)
            }
        }
    }

    func testClosePredictorsSkipRedundantSixthTermRegardlessOfRowOrder() throws {
        // C7 = C6. The first nonzero pivot can be tiny despite a well
        // conditioned forced model. SSE = 2 with two residual degrees of freedom.
        let data: [[Double]] = [
            [1,0,0,0,0,0,0,-1],
            [0,0x1p-130,1,1,1,1,1,0], [0,0,1,1,1,1,0,0],
            [0,0,0,1,1,1,0,0], [0,0,0,0,1,1,0,0],
            [0,0,0,0,0,1,0,0], [0,0,0,0,0,1,0,0]
        ]
        for order in [Array(0..<8), [0,6,2,3,4,5,1,7]] {
            let columns = data.enumerated().map { j, values in
                Column(id: "C\(j+1)", name: "C\(j+1)", kind: .numeric, values: order.map { Cell.number(values[$0]) })
            }
            let w = Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)
            for verb in ["REGRESS","GLM"] {
                for selection in ["FORWARD","STEPWISE"] {
                    let script = "\(verb);\nRESPONSE C1;\nCONTINUOUS C2 C3 C4 C5 C6 C7;\nTERMS C2 C3 C4 C5 C6 C7;\n\(selection);\nAENTER 0.05;\nFORCE C2 C3 C4 C5 C6."
                    let cmd = try SessionCommands.execute(script, workbook: Workbook(name: "W", sheets: [w]), sheetID: 1)
                    XCTAssertNil(cmd.issue)
                    if let model = cmd.reports.first?.regression {
                        XCTAssertEqual(model.coefficients.map(\.term).suffix(5), ["C2","C3","C4","C5","C6"])
                        XCTAssertEqual(model.s, 1, accuracy: 1e-12)
                    } else { XCTFail("Missing selected model") }
                }
            }
        }
    }

    func testClosePredictorsSkipOnlyProvenAliasesDuringSelection() throws {
        // C4 = C2/3 + C3 exactly, although 1/3 cannot be represented in Double.
        let u = [1.0,1,1,1,-1,-1,-1,-1]
        let v = [1.0,1,-1,-1,1,1,-1,-1]
        let noise = [1.0,-1,1,-1,1,-1,1,-1]
        let y = u.indices.map { 2*u[$0] + v[$0] + noise[$0] }
        let alias = u.indices.map { u[$0]+v[$0] }
        let unknown = u.indices.map { alias[$0] == 0 ? 0x1p-80 : alias[$0] }
        func run(_ z: [Double], _ command: String, _ method: String) throws -> (String?, LinearRegressionResult?) {
            let inputs = [y,u.map { 3*$0 },v,z]
            let columns = inputs.enumerated().map { j, values in
                Column(id: "C\(j+1)", name: "C\(j+1)", kind: .numeric, values: values.map(Cell.number))
            }
            let w = Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)
            let clause = method.isEmpty ? "" : ";\n\(method);\nAENTER 0.05;\nFORCE C2 C3"
            let script = "\(command);\nRESPONSE C1;\nCONTINUOUS C2 C3 C4;\nTERMS C2 C3 C4\(clause)."
            let r = try SessionCommands.execute(script, workbook: Workbook(name: "W", sheets: [w]), sheetID: 1)
            return (r.issue,r.reports.first?.regression)
        }
        for command in ["REGRESS","GLM"] {
            let (reason,full) = try run(alias,command,"")
            XCTAssertNil(full)
            XCTAssertTrue(reason?.contains("Предикторы линейно зависимы.") == true, reason ?? command)
            for method in ["FORWARD","STEPWISE"] {
                for candidate in [alias, Array(repeating:0.0,count:8), Array(repeating:1.0,count:8)] {
                    let (issue,model) = try run(candidate,command,method)
                    XCTAssertNil(issue)
                    let fitted = try XCTUnwrap(model)
                    XCTAssertEqual(fitted.coefficients.map(\.term).suffix(2), ["C2","C3"])
                    XCTAssertEqual(fitted.s, sqrt(8.0/5), accuracy: 1e-12)
                }
                let (issue,model) = try run(unknown,command,method)
                XCTAssertNil(model)
                XCTAssertTrue(issue?.contains("с повышенной точностью") == true, issue ?? command)
            }
        }
    }

    func testClosePredictorsKeepForecastSEAfterOppositeTranslations() throws {
        // With four orthogonal signs (including the intercept), h is 4/32.
        // Moving the predictors' origins cannot change a training-row forecast.
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let rows = 0..<32
        func signs(_ mask: Int) -> [Double] { rows.map { $0 & mask == 0 ? 1 : -1 } }
        let a = signs(1), b = signs(2), u = signs(4), noise = signs(8)
        let y = rows.map { i in 2*a[i] + 0.5*b[i] + 0.375*u[i] + noise[i] }
        for combined in [false,true] {
            let z = rows.map { i in a[i] + (combined ? b[i] : 0) + 0x1p-48*u[i] - 0.25 }
            let terms = [column("C2", a.map { $0 + 0.25 }), column("C3", b.map { $0 + 0.25 }), column("C4", z)]
            let fit = try LinearRegression.fit(response: column("C1", y), predictors: terms)
            for i in [0,4] {
                let p = try fit.model.predict(terms.map { $0.values[i] })
                XCTAssertEqual(p.value, y[i]-noise[i], accuracy: 1e-12)
                XCTAssertEqual(p.standardError, sqrt(1.0/7), accuracy: 1e-12)
            }
        }
    }

    func testClosePredictorsWithThirdColumnAndThroughOrigin() throws {
        // Orthogonal signs give t = c * sqrt(df) for the last term. The
        // small independent component must survive even in a sum of columns.
        let order = [3,10,9,15,8,12,0,1,5,11,13,4,14,7,2,6]
        func signs(_ mask: Int) -> [Double] { order.map { $0 & mask == 0 ? 1 : -1 } }
        let a = signs(1), b = signs(2), u = signs(4), noise = signs(8)
        let cases: [(String, Double, Double, Double)] = [
            ("combo", 0x1p-44, 0.6289690805714018, 0.05000000195061715),
            ("extra", 0x1p-25, 0.6289690931507834, 0.04999999804938274),
            ("origin", 0x1p-30, 0.5732183481179641, 0.050000001996040724)
        ]
        for (kind, gap, c, expected) in cases {
            let origin = kind == "origin"
            let z = a.indices.map { i in a[i] + (kind == "combo" ? b[i] : 0) + gap * u[i] }
            let y = a.indices.map { i -> Double in
                let base = 2*a[i] + (origin ? 0 : 0.5*b[i])
                return base + c*u[i] + noise[i]
            }
            let data = origin ? [y,a,z] : [y,a,b,z]
            let columns = data.enumerated().map { i, values in
                Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: values.map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "W", rowCount: 16, columns: columns)
            let terms = origin ? "C2 C3" : "C2 C3 C4"
            for cmd in origin ? ["REGRESS"] : ["REGRESS","GLM"] {
                let clause = origin ? "NOCONSTANT;\n" : ""
                let script = "\(cmd);\nRESPONSE C1;\nCONTINUOUS \(terms);\n\(clause)TERMS \(terms)."
                let run = try SessionCommands.execute(script, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
                XCTAssertNil(run.issue, kind)
                guard run.issue == nil else { continue }
                let project = SigmaProject(workbook: run.workbook, runs: run.reports)
                let saved = try SigmaProject.decode(project.encode())
                let r = try XCTUnwrap(saved.runs.first?.regression)
                let last = try XCTUnwrap(r.coefficients.last)
                XCTAssertEqual(try XCTUnwrap(last.p), expected, accuracy: 1e-13, kind)
                XCTAssertEqual(try XCTUnwrap(r.anova[data.count-1].p), expected, accuracy: 1e-13, kind)
                XCTAssertEqual(last.lower > 0, expected < 0.05, kind)
                if kind == "extra" { XCTAssertEqual(try XCTUnwrap(r.coefficients[2].vif), 1, accuracy: 1e-12) }
                let h = origin ? 0.125 : 0.25
                for i in [0,7,11] {
                    let prediction = try r.model.predict(data.dropFirst().map { .number($0[i]) })
                    XCTAssertEqual(prediction.value, y[i]-noise[i], accuracy: 1e-12, kind)
                    XCTAssertEqual(prediction.standardError, r.s*sqrt(h), accuracy: 1e-12, kind)
                    XCTAssertEqual(r.observations[i].leverage, h, accuracy: 1e-12, kind)
                }
            }
        }
    }

    func testClosePredictorsKeepInferenceAndPredictionAfterRestore() throws {
        let x = [-1.0, 1, -1, -1, 1, -1, 1, 1]
        let z = zip(x, [1.0, 1, -1, -1, -1, 1, 1, -1]).map { $0 + 0x1p-48 * $1 }
        let y = [-1.8504008662541929, 4.149599133745808, -2.149599133745807, -4.149599133745808,
                 1.8504008662541929, 0.14959913374580713, 2.149599133745807, -0.14959913374580713]
        let columns = [y,x,z,Array(repeating: 1.0, count: 8)].enumerated().map { i, values in
            Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)
        for command in ["REGRESS","GLM"] {
            for clause in ["", "WEIGHT C4;\n", "FORWARD;\nAENTER 0.05;\nFORCE C2;\n"] {
                let script = "\(command);\nRESPONSE C1;\nCONTINUOUS C2 C3;\n\(clause)TERMS C2 C3."
                let run = try SessionCommands.execute(script, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
                XCTAssertNil(run.issue, script)
                guard run.issue == nil else { continue }
                let project = SigmaProject(workbook: run.workbook, runs: run.reports)
                let saved = try SigmaProject.decode(project.encode())
                XCTAssertEqual(saved, project)
                let result = try XCTUnwrap(saved.runs.first?.regression)
                if clause.isEmpty {
                    let archive = try MinitabProjectWriting.fileContents(saved)
                    XCTAssertTrue(archive.compatibilityWarning?.contains(".sigmatab") == true)
                    let book = try WorkbookReading.readMinitab(archive.data, isProject: true)
                    let restored = try XCTUnwrap(book.sheets.first)
                    for i in 0..<3 { XCTAssertEqual(restored.columns[i].values, columns[i].values) }
                }
                if clause.hasPrefix("FORWARD") {
                    XCTAssertEqual(result.coefficients.count, 2)
                    continue
                }
                let b = try XCTUnwrap(result.coefficients.last)
                XCTAssertEqual(try XCTUnwrap(b.p), 0.05000000155971535, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(b.lower), -3235833.926856113, accuracy: 0.0003)
                let pred = try result.model.predict([.number(x[0]), .number(z[0])])
                XCTAssertEqual(pred.value, -0.8504008662541929, accuracy: 1e-12)
                XCTAssertEqual(pred.standardError, 0.7745966692414834, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(result.press), 20.48, accuracy: 1e-10)
            }
        }
    }

    func testClosePredictorsDistinguishExactAliasFromUnresolvedPivot() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let y = column("C1", [1,2,-2,3,-1,2,4,0])
        let x = column("C2", [-1,0,1,-1,0,1,1,-1])
        for gap in [0.0, 0x1p-80] {
            let z = column("C3", [-1,gap,1,-1,0,1,1,-1])
            XCTAssertThrowsError(try LinearRegression.fit(response: y, predictors: [x,z])) { error in
                let reason = gap == 0 ? "Предикторы линейно зависимы." : "с повышенной точностью"
                XCTAssertTrue(error.localizedDescription.contains(reason), error.localizedDescription)
            }
        }
    }

    func testClosePredictorsKeepRankAndInterceptAfterTranslation() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let base = 0x1p52
        let x = column("C2", [0.0,1,2,3].map { base + $0 })
        let z = column("C3", [-0x1p-50, 1 + 3*0x1p-50, 2 - 3*0x1p-50, 3 + 0x1p-50])
        let y = column("C1", [1,-1,-1,1])
        let w = column("C2", [-1.0,1,-1,1,-1,1,-1,1].map { base + 4096*$0 })
        let v = [-1.0,-1,1,1,-1,-1,1,1]
        let u = column("C3", zip(w.values, v).map { ($0.number ?? 0) + $1 })
        let response = column("C1", v.indices.map { 0.25 + 1.25*v[$0] + ($0 < 4 ? -0.125 : 0.125) })
        let fit = try LinearRegression.fit(response: response, predictors: [w,u])
        let constant = fit.coefficients[0]
        XCTAssertEqual(constant.estimate, 0.25, accuracy: 1e-12)
        // x=z=0 is far beyond the observations. In the orthogonal (1,u,v)
        // coordinates this is (1,-2^40,0), not the sample center.
        let error = 0.125 * sqrt((1 + 0x1p80) / 5)
        XCTAssertEqual(constant.standardError, error, accuracy: error * 1e-12)
        XCTAssertEqual(try XCTUnwrap(constant.p), 0.999999999996912, accuracy: 1e-13)
        XCTAssertEqual(constant.lower, -157999703434.08853, accuracy: 0.001)
        let model = try LinearRegression.fit(response: y, predictors: [x,z])
        // The response is orthogonal to the intercept and both predictors.
        // Small errors hidden in the training fits grow at the origin.
        for term in model.coefficients {
            XCTAssertEqual(term.estimate, 0, accuracy: 1e-12)
        }
        let atOrigin = try model.model.predict([.number(0),.number(0)])
        XCTAssertEqual(atOrigin.value, 0, accuracy: 1e-12)
        for i in 0..<4 {
            let prediction = try model.model.predict([x.values[i],z.values[i]])
            XCTAssertEqual(prediction.value, 0, accuracy: 1e-12)
            XCTAssertEqual(prediction.standardError, sqrt(3), accuracy: 1e-12)
            XCTAssertEqual(model.observations[i].leverage, 0.75, accuracy: 1e-12)
        }
    }

    func testClosePredictorsKeepSubtractionRemainderForExtrapolation() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let x = [1.0,1.5,1,1.5,1,1.5,1,1.5]
        let v = [-1.0,-1,1,1,-1,-1,1,1]
        let z = zip(x,v).map { $0 + 0x1p-48*$1 }
        let y = v.indices.map { 0.25 + v[$0] + ($0 < 4 ? -0.125 : 0.125) }
        let model = try LinearRegression.fit(response: column("C1", y), predictors: [column("C2", x), column("C3", z)]).model
        let result = try model.predict([.number(0.5.nextDown), .number(0.5.nextDown)])
        XCTAssertEqual(result.value, 0.25, accuracy: 1e-12)
        XCTAssertEqual(result.standardError, 0.125*sqrt(2), accuracy: 1e-12)
    }

    func testClosePredictorsDoNotCreateSignificanceFromTinyResidual() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let t = 0x1p-120
        let x = column("C2", [-1,1,-1,1,-1,1,0,0,0,0])
        let z = column("C3", [-1-0x1p-20,1+0x1p-20,-1,1,-1,1,0,0,0,0])
        let y = column("C1", [-1,1,-1,1,-1,1,-t,t,-t,t])
        let fit = try LinearRegression.fit(response: y, predictors: [x,z])
        XCTAssertEqual(fit.coefficients[2].p, 1)
        XCTAssertEqual(fit.s / t, 2/sqrt(7), accuracy: 1e-12)

        let other = column("C1", [-1-0x1p-20,1+0x1p-20,-1,1,-1,1,-t,t,-t,t])
        let repeated = try LinearRegression.fit(response: other, predictors: [x,z])
        XCTAssertEqual(repeated.coefficients[1].p, 1)
        XCTAssertEqual(repeated.s / t, 2/sqrt(7), accuracy: 1e-12)
    }

    func testClosePredictorsKeepSmallEndpointEvenAtAdjacentSignificance() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let x = [-1.0,1,-1,1,-1,1,-1,1]
        let z = zip(x, [-1.0,-1,1,1,-1,-1,1,1]).map { $0 + 0x1p-48 * $1 }
        let y = [-4.149599145241798,-0.14959914524179863,-1.8504008547582014,2.1495991452417984,
                 -2.1495991452417984,1.8504008547582014,0.14959914524179863,4.149599145241798]
        let result = try LinearRegression.fit(response: column("C1",y), predictors: [column("C2",x), column("C3",z)])
        let slope = try XCTUnwrap(result.coefficients.last)
        XCTAssertGreaterThan(try XCTUnwrap(slope.p), 0.05)
        XCTAssertEqual(slope.lower, -0.01593113973874235, accuracy: 1e-12)
    }

    func testClosePredictorsKeepANOVAWhenWeightsAreLarge() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let x = [-1.0,1,-1,1,-1,1,-1,1]
        let v = [-1.0,-1,1,1,-1,-1,1,1]
        let z = zip(x,v).map { $0 + 9 * 0x1p-13 * $1 }
        let y = x.indices.map { i in (2*x[i] + 1.25*v[i] + (i < 4 ? -1 : 1)) * 0x1p-494 }
        // In the orthogonal (1,x,v) basis the partial F is 5 * 1.25².
        // Multiplying all weights by the same number cannot change it.
        for weight in [0x1p987, 0x1p1000] {
            let fit = try LinearRegression.fit(response: column("C1",y), predictors: [column("C2",x), column("C3",z)],
                                               weights: column("C4",Array(repeating:weight, count:8)))
            let term = fit.anova[2]
            XCTAssertEqual(try XCTUnwrap(term.f), 7.8125, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(term.p), 0.0382146793901803, accuracy: 1e-13)
            XCTAssertEqual(try XCTUnwrap(term.p), try XCTUnwrap(fit.coefficients[2].p), accuracy: 1e-13)
        }
    }

    func testClosePredictorsWithUnequalWeightsKeepCoefficientInterval() throws {
        func column(_ id: String, _ x: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: x.map(Cell.number))
        }
        let x = column("C2", [-0.375,-0.125,0.25,0.125,-0.5,0,0.375,-0.25])
        let z = column("C3", [-0.6874999991874443,-0.31250000003323963,0.250000000777389,0.06250000035132641,
                              -0.8750000008827425,-0.12500000055001217,0.4375000008731936,-0.499999999159344])
        let y = column("C1", [0.7627474426970089,-0.38350440790120527,1.1823188942104683,-0.05788685502202909,
                              -1.1399882092206837,-1.5222891025476253,-0.16406841037732164,0.9594656610218002])
        let w = column("C4", [0.25,4,4,0.5,4,0.5,2,0.5])
        let result = try LinearRegression.fit(response: y, predictors: [x,z], weights: w)
        let b = try XCTUnwrap(result.coefficients.last)
        XCTAssertEqual(try XCTUnwrap(b.p), 0.050000001559715394, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(b.lower), -15.99433264599665, accuracy: 1e-9)
        XCTAssertEqual(result.observations[0].fitted, 1.3664136529949504, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.press), 9.282005271789263, accuracy: 1e-10)
    }

    func testRegressionMissingRowsUseTheExtentOfModelColumns() throws {
        let other = Column(id: "C1", name: "Other", kind: .numeric, values: Array(repeating: .number(1), count: 12))
        let book = Workbook(name: "Book", sheets: [Worksheet(id: 1, name: "W", rowCount: 12, columns: [other])])
        for (extraY, extraX, missing) in [("", "", 0), (" *", "", 1), ("", " * *", 2), (" *", " *", 1)] {
            let input = "SET C2\n1 0 1 0 1 0 1 0\(extraY)\nEND\nSET C3\n0 0 0 1 1 1 2 2\(extraX)\nEND\n"
            for model in ["REGRESS", "GLM", "GZLM;\nBINOMIAL", "GZLM;\nPOISSON"] {
                let cmd = input + model + ";\nRESPONSE C2;\nCONTINUOUS C3;\nTERMS C3;\nFITS C4;\nRESIDUALS C5;\nCOEFFICIENTS C6."
                let result = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
                XCTAssertNil(result.issue, model)
                let project = SigmaProject(workbook: result.workbook, runs: result.reports)
                let saved = try SigmaProject.decode(project.encode())
                let sheet = try XCTUnwrap(saved.workbook.sheets.first)
                XCTAssertEqual(sheet.columns.suffix(3).map(\.dataRowCount), [8 + missing, 8 + missing, 2], model)
                let report = try XCTUnwrap(saved.runs.first)
                let count = report.regression?.missing ?? report.binaryLogistic?.missing ?? report.poissonRegression?.missing
                XCTAssertEqual(count, missing, model)
                let metric = report.regression == nil ? "Исключено строк" : "Пропущено строк"
                XCTAssertEqual(report.metrics.first { $0.name == metric }?.value, Double(missing), model)
            }
            let run = try SessionCommands.execute(input + "FITLINE C2 C3;\nFITS C4.\nBREG C2 C3.", workbook: book, sheetID: 1)
            XCTAssertNil(run.issue)
            XCTAssertEqual(run.reports.first?.fittedLine?.fit.missing, missing)
            XCTAssertEqual(run.workbook.sheets.first?.columns.last?.dataRowCount, 8 + missing)
            XCTAssertEqual(run.reports.last?.metrics.first { $0.name == "Пропущено строк" }?.value, Double(missing))
        }
    }

    func testRegressionKeepsOriginalExtentWhenMaskingIncompleteRows() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number)
                   + Array(repeating: .missing, count: 12 - values.count))
        }
        let y = column("C1", [1, 4, 2, 5, 1, 5, 3, 5, 10])
        let x = column("C2", [-1, 1, -1, 1, -1, 1, -1, 1])
        let z = column("C3", [-1, -1, 1, 1, -1, -1, 1, 1])
        let sheet = Worksheet(id: 1, name: "W", rowCount: 12, columns: [y, x, z])
        let assistant = try AssistantRegression.multiple(response: y, continuous: [x, z], factor: nil, order: 1,
                                                          timeOrder: false, sheet: sheet, lines: [], cancellation: {})
        XCTAssertEqual(assistant.regression?.missing, 1)
        XCTAssertEqual(try FactorialAnalysis.fit(response: y, factors: [x, z]).result.fit.missing, 1)
        XCTAssertEqual(try FullyNestedANOVA.fit(response: y, factors: [x]).missing, 1)
    }

    func testRestoredRegressionRetainsProductAndSumRoundingErrors() throws {
        let predictors = ["C2", "C3"].map {
            RegressionPredictor(id: $0, name: $0, levels: [], coding: nil, nested: nil)
        }
        let model = try LinearRegressionModel.restoredLeastSquares(
            response: "Y", predictors: predictors, terms: predictors.map { RegressionTerm([$0.id]) },
            coefficients: [1.5e16, 1, -9999999999999998],
            inverseCrossProduct: [[0.125, 0, 0], [0, 0.125, 0], [0, 0, 0.125]],
            confidence: 0.95, errorDF: 5, meanSquareError: 1, coding: nil, responsePower: nil)
        // 15000000000000000 + 1 - 14999999999999997, with both operations inexact.
        let prediction = try model.predict([.number(1), .number(1.5)])
        XCTAssertEqual(prediction.value, 4)
        let columns = [4.0, 1, 1.5].enumerated().map { i, value in
            Column(id: "C\(i + 1)", name: "C\(i + 1)", kind: .numeric, values: [.number(value)])
        }
        let sheet = Worksheet(id: 1, name: "Imported", rowCount: 1, columns: columns)
        let rows = try XCTUnwrap(model.worksheetDiagnostics(response: columns[0], in: sheet, rows: IndexSet(integer: 0), cancellation: {}))
        XCTAssertEqual(rows.first?.residual, 0)
    }

    func testShiftedResponseKeepsResidualsInterceptAndPredictionBounds() throws {
        for origin in [1e16, -1e16] {
            let x = Column(id: "C2", name: "X", kind: .numeric, values: (0..<5).map { .number(Double($0)) })
            let y = Column(id: "C1", name: "Y", kind: .numeric, values: [0.0, 0, 0, 2, 2].map { .number(origin + $0) })
            let fit = try LinearRegression.fit(response: y, predictors: [x])
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 5, columns: [y, x])
            let rows = try XCTUnwrap(fit.model.worksheetDiagnostics(response: y, in: sheet, rows: IndexSet(integersIn: 0..<5), cancellation: {}))
            XCTAssertEqual(rows.count, 5)
            for (row, expected) in zip(rows, [0.4, -0.2, -0.8, 0.6, 0]) {
                XCTAssertEqual(row.residual, expected, accuracy: 1e-12)
            }
            // In worksheet units the spacing is 2. Round each endpoint once.
            let constant = fit.coefficients[0]
            XCTAssertEqual(constant.estimate, origin)
            XCTAssertEqual(constant.lower, origin - 2)
            XCTAssertEqual(constant.upper, origin + 2)
            let export = try XCTUnwrap(fit.model.leastSquaresExportParameters())
            XCTAssertEqual(export.estimates[0], constant.estimate)
            let mean = try fit.model.predict([.number(2)])
            XCTAssertEqual(mean.meanLower, origin)
            XCTAssertEqual(mean.meanUpper, origin + 2)
            XCTAssertEqual(mean.predictionLower, origin - 2)
            XCTAssertEqual(mean.predictionUpper, origin + 4)
            let extrapolated = try fit.model.predict([.number(6)])
            XCTAssertEqual(extrapolated.meanLower, origin)
            // An imported model can store the entire offset inside the intercept.
            let restored = try LinearRegressionModel.restoredLeastSquares(
                response: "Y", predictors: fit.model.predictors, terms: fit.model.modelTerms,
                coefficients: [origin, 0.25], inverseCrossProduct: [[0.6, -0.2], [-0.2, 0.1]],
                confidence: 0.95, errorDF: 3, meanSquareError: 0.4, coding: nil, responsePower: nil)
            let diagnostics = try XCTUnwrap(restored.worksheetDiagnostics(response: y, in: sheet, rows: IndexSet(integer: 1), cancellation: {}))
            XCTAssertEqual(diagnostics.first?.residual, -0.25)
            XCTAssertEqual(try restored.predict([.number(2)]).meanUpper, origin + 2)
        }
    }

    func testModelSignificanceUsesUnroundedWeightedResponseCenter() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let x = column("C2", [0, 1, 2, 3, 4])
        let weights = column("C3", [1, 2, 3, 4, 5])
        for shift in [0.0, 1e12, 1e16, -1e16] {
            let y = column("C1", [0.0, 0, 0, 2, 2].map { $0 + shift })
            for w in [nil, weights] {
                let fit = try LinearRegression.fit(response: y, predictors: [x], weights: w)
                XCTAssertEqual(try XCTUnwrap(fit.anova.last).sumSquares, w == nil ? 4.8 : 14.4, accuracy: 1e-12)
                XCTAssertEqual(fit.rSquared, w == nil ? 0.75 : 16.0 / 21, accuracy: 1e-12)
                let modelP = try XCTUnwrap(fit.anova[0].p)
                XCTAssertEqual(modelP, try XCTUnwrap(fit.anova[1].p), accuracy: 1e-12)
                XCTAssertGreaterThan(modelP, 0.05)
            }
        }
    }

    func testZeroSlopeHasNoModelEffectAfterResponseTranslation() throws {
        let x = Column(id: "C2", name: "X", kind: .numeric, values: (0..<10).map { .number(Double($0)) })
        let offsets = [0.0, 0, 0, 2, 2, 2, 2, 0, 0, 0]
        for shift in [0.0, 1e16] {
            let y = Column(id: "C1", name: "Y", kind: .numeric, values: offsets.map { .number(shift + $0) })
            let fit = try LinearRegression.fit(response: y, predictors: [x])
            XCTAssertEqual(fit.anova[0].sumSquares, 0, accuracy: 1e-24)
            XCTAssertEqual(try XCTUnwrap(fit.anova[0].p), 1, accuracy: 1e-12)
            XCTAssertEqual(fit.rSquared, 0, accuracy: 1e-24)
        }
    }

    func testTinyResponseKeepsInferenceAndDistinguishesUnrepresentableSquares() throws {
        let x = Column(id: "C2", name: "X", kind: .numeric, values: (0..<8).map { .number(Double($0)) })
        func response(_ step: Double) -> Column {
            let origin = step * 0x1p52
            let values = Array(repeating: Cell.number(origin), count: 4) + Array(repeating: .number(origin + step), count: 4)
            return Column(id: "C1", name: "Y", kind: .numeric, values: values)
        }
        let base = try LinearRegression.fit(response: response(1), predictors: [x])
        for step in [0x1p-512, 0x1p-530, 0x1p-536] as [Double] {
            let result = try LinearRegression.fit(response: response(step), predictors: [x])
            XCTAssertEqual(result.rSquared, 16.0 / 21, accuracy: 1e-12)
            XCTAssertEqual(result.s / step, base.s, accuracy: 1e-12)
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 8, columns: [response(step), x])
            let tables = try result.glmTables(in: sheet, requested: ["TEXPAND"], diagnostics: nil,
                                              tests: [GLMTermTest(numerators: [RegressionTerm(["C2"])], denominator: nil)],
                                              means: [])
            let bic = try XCTUnwrap(tables.first { $0.headers.contains("BIC") }?.rows[0].last?.number)
            let logSSE = 2 * log(base.s) + 2 * log(step) + log(6.0)
            XCTAssertEqual(bic, 8 * (log(2 * Double.pi) + 1 + logSSE - log(8.0)) + 3 * log(8.0), accuracy: 1e-10)
            let p = try XCTUnwrap(tables.first { $0.title == "Пользовательские F-тесты" }?.rows[0].last?.number)
            XCTAssertEqual(p, 0.00465921494399392, accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(result.predictedRSquared), try XCTUnwrap(base.predictedRSquared), accuracy: 1e-12)
            for i in [0, 1] {
                XCTAssertEqual(try XCTUnwrap(result.anova[i].p), 0.00465921494399392, accuracy: 1e-14)
            }
        }
        // SSE is 10/21 of the least positive double. The mandatory SS column cannot represent it.
        XCTAssertThrowsError(try LinearRegression.fit(response: response(0x1p-537), predictors: [x])) { error in
            XCTAssertTrue(String(describing: error).contains("диапазон"))
        }
    }

    func testSubnormalANOVAKeepsCustomRatioAndRefusesToStoreZeroMSE() throws {
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let x = column("C2", [-1, 1, -1, 1])
        let z = column("C3", [-1, 1, 1, -1])
        let y = column("C1", [-99.0, 99, -85, 85].map { $0 * 0x1p-541 })
        let fit = try LinearRegression.fit(response: y, predictors: [x, z])
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: [y, x, z])
        let tests = [GLMTermTest(numerators: [RegressionTerm(["C2"])], denominator: RegressionTerm(["C3"]))]
        let tables = try fit.glmTables(in: sheet, requested: [], diagnostics: nil, tests: tests, means: [])
        let ratio = try XCTUnwrap(tables.last?.rows.first)
        XCTAssertEqual(try XCTUnwrap(ratio[4].number), 8464.0 / 49, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(ratio[5].number), 0.0483453105730432, accuracy: 1e-14)

        let steps = (0..<8).map(Double.init)
        let predictor = column("C2", steps)
        for offsets in [[-1.0, -1, 1, 1, 1, 1, -1, -1], steps] {
            let response = column("C1", offsets.map { $0 * 0x1p-512 })
            let exact = try LinearRegression.fit(response: response, predictors: [predictor])
            XCTAssertEqual(exact.rSquared, offsets == steps ? 1 : 0, accuracy: 1e-24)
        }
        let response = column("C1", [0.0, 0, 0, 0, 1, 1, 1, 1].map { $0 * 0x1p-536 })
        var source = Worksheet(id: 1, name: "Study", rowCount: 8, columns: [response, predictor])
        try source.storeValue(.scalar(17), at: "K1")
        let book = Workbook(name: "Study", sheets: [source])
        let out = try SessionCommands.execute("REGRESS;\nRESPONSE C1;\nCONTINUOUS C2;\nMSE K1.", workbook: book, sheetID: 1)
        XCTAssertNotNil(out.issue)
        XCTAssertEqual(out.worksheet.constants?[1]?.value, 17)
    }

    func testPureErrorKeepsSmallReplicateContributions() throws {
        let values = [1e8, -1e8] + (0..<512).map { $0.isMultiple(of: 2) ? 0.5 : -0.5 }
        let x = Column(id: "C1", name: "Group", kind: .numeric,
                       values: Array(repeating: Cell.number(0), count: values.count) + [.number(1), .number(2)])
        let y = Column(id: "C2", name: "Response", kind: .numeric, values: (values + [0, 0]).map(Cell.number))
        let fit = try LinearRegression.fit(response: y, predictors: [x])
        let pure = try XCTUnwrap(fit.anova.first { $0.source == "Чистая ошибка" })
        XCTAssertEqual(pure.df, 513)
        XCTAssertEqual(pure.sumSquares, 2e16 + 128, accuracy: 4)
    }

    func testQuadraticFitKeepsCoefficientsAndDesignInWorksheetUnits() throws {
        let shift = 1e9
        var x: [Cell] = [], z: [Cell] = [], y: [Cell] = []
        for a in [-4.0, -2, 0, 2, 4] {
            for b in [-2.0, 0, 2] {
                for noise in [-0.125, 0.125] {
                    x.append(.number(a + shift))
                    z.append(.number(b + shift))
                    y.append(.number(1 + a + b / 2 + a * a / 8 - a * b / 16 + noise))
                }
            }
        }
        let sheet = Worksheet(id: 1, name: "Study", rowCount: y.count, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: y),
            Column(id: "C2", name: "X", kind: .numeric, values: x),
            Column(id: "C3", name: "Z", kind: .numeric, values: z)
        ])
        for verb in ["REGRESS", "GLM"] {
            let result = try SessionCommands.execute("""
                \(verb);
                  RESPONSE C1;
                  CONTINUOUS C2 C3;
                  TERMS C2 C3 C2*C2 C2*C3;
                  COEFFICIENTS C4\(verb == "GLM" ? ";\n  XMATRIX M1" : "").
                """, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let fit = try XCTUnwrap(result.reports.first?.regression)
            XCTAssertEqual(fit.s * fit.s, 30.0 / 25 / 64, accuracy: 1e-12)
            // Expand x = X − 10⁹, z = Z − 10⁹ and apply the same map to the covariance.
            let expected = [6.24999985e16, -187499999, 62500000.5, 0.125, -0.0625]
            let stored = result.worksheet.columns[3].values.prefix(5).compactMap(\.number)
            XCTAssertEqual(stored, fit.coefficients.map(\.estimate))
            for (value, target) in zip(stored, expected) {
                XCTAssertEqual(value, target, accuracy: 1e-12 * abs(target))
            }
            XCTAssertEqual(fit.coefficients[1].standardError, 9224990.321326707, accuracy: 1e-5)
            XCTAssertEqual(try XCTUnwrap(fit.coefficients[2].p), 1.6314411462340674e-11, accuracy: 1e-20)
            XCTAssertEqual(try XCTUnwrap(fit.coefficients[4].vif) / 1e17, 5, accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(fit.anova[1].f), 413.11474969180335, accuracy: 1e-8)
            if verb == "GLM" {
                let matrix = try result.worksheet.matrixColumns(1)
                XCTAssertEqual(matrix.compactMap { $0.values.first?.number },
                               [1, shift - 4, shift - 2, pow(shift - 4, 2), (shift - 4) * (shift - 2)])
            }
            let estimate = try fit.model.predict([.number(shift + 2), .number(shift - 2)])
            XCTAssertEqual(estimate.value, 2.75, accuracy: 1e-10)
        }
    }

    func testHouseholderReflectionPreservesPrefixRankAndCancellationForTallInputs() throws {
        for size in [1, 63, 64, 127, 128, 129, 513, 8744] {
            let input = (0..<size).map { sin(Double($0)) }
            let scale = sqrt(Double(size))
            let direction = Array(repeating: 1 / scale, count: size)
            let twiceMean = 2 * input.reduce(0, +) / Double(size)
            var output = [7.0, 9.0] + input
            LinearRegression.reflect(direction, from: 2, in: &output)
            XCTAssertEqual(Array(output.prefix(2)), [7, 9])
            for i in input.indices {
                XCTAssertEqual(output[i + 2], input[i] - twiceMean, accuracy: 1e-12)
            }
        }
        let x = (0..<513).map { Double($0) / 512 }
        let y = x.map { 2 + 3 * $0 }
        let columns = [Array(repeating: 1.0, count: x.count), x, x]
        let factor = try LinearRegression.qrFactor(columns, rhs: y, cancellation: {})
        XCTAssertEqual(factor.rank, 2)
        var calls = 0
        XCTAssertThrowsError(try LinearRegression.qrFactor(columns, rhs: y) {
            calls += 1
            if calls == 2 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls, 2)
    }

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

    func testMPXWarnsWhenOnlyTheWeightedRegressionReportCanBeSaved() throws {
        let csv = "X,Y,W\n1,2,1\n2,3,2\n3,7,3\n4,7,4\n5,11,5"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Study")
        let sheet = try XCTUnwrap(book.sheets.first)
        let forecast = try SessionCommands.execute("""
            REGRESS;
              RESPONSE C2;
              CONTINUOUS C1;
              WEIGHT C3;
              NOCONSTANT;
              BOXCOX 0.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(forecast.issue)
        let run = try XCTUnwrap(forecast.reports.first)
        var project = SigmaProject(workbook: book, runs: [run])
        let file = try MinitabProjectWriting.fileContents(project)
        XCTAssertTrue(file.compatibilityWarning?.contains("прогноз") == true)
        XCTAssertTrue(file.compatibilityWarning?.contains(".sigmatab") == true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try file.data.write(to: url)
        let restored = try WorkbookReading.openProject(url)
        XCTAssertEqual(restored.runs.map(\.title), [run.title])
        XCTAssertNil(restored.runs.first?.predictionFit)
        XCTAssertNotNil(try SigmaProject.decode(project.encode()).runs.first?.predictionFit)
        project.workbook.sheets[0].dataRevision = UUID()
        XCTAssertNil(try MinitabProjectWriting.fileContents(project).compatibilityWarning)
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

    func testInteractionUsesTrainingScaleForSelectionAndMallowsCP() throws {
        for order in [[2, 4, 0, 1, 7, 5, 6, 3], [4, 2, 0, 7, 3, 5, 6, 1], Array(0..<8)] {
            let x = order.map { $0 & 1 == 0 ? -1.0 : 1.0 }
            let z = order.map { $0 & 2 == 0 ? -1.0 : 1.0 }
            let y = x.indices.map { 25769803776 * x[$0] + 1.3882225525988972 * x[$0] * z[$0] + (order[$0] < 4 ? -1.0 : 1.0) }
            func col(_ id: String, _ values: [Double]) -> Column {
                Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
            }
            let split = col("C4", Array(repeating: 0.0, count: 8) + [1, 1])
            let parents = [RegressionTerm(["C2"]), RegressionTerm(["C3"])]
            let product = RegressionTerm(["C2", "C3"])
            var selection = RegressionSelection(method: .stepwise)
            selection.alphaEnter = 0.05
            selection.alphaRemove = 0.05
            selection.force = parents
            selection.showDetails = true
            let checked = try LinearRegression.fit(response: col("C1", y + [1e16, -1e16]),
                predictors: [col("C2", x + [0, 0]), col("C3", z + [0, 0])], explicitTerms: parents + [product],
                selection: selection, validation: .testColumn(split, testLevel: .number(1)))
            XCTAssertEqual(checked.coefficients.count, 3)
            selection.method = .backward
            let model = try LinearRegression.fit(response: col("C1", y), predictors: [col("C2", x), col("C3", z)],
                explicitTerms: parents + [product], selection: selection)
            XCTAssertEqual(try XCTUnwrap(model.selection?.steps.first?.mallowsCP), 4, accuracy: 1e-12)
            let sequential = try LinearRegression.fit(response: col("C1", y), predictors: [col("C2", x), col("C3", z)],
                explicitTerms: [product] + parents, sequentialSS: true)
            XCTAssertEqual(try XCTUnwrap(sequential.anova[1].p), 0.050000083073913, accuracy: 1e-12)
        }
    }

    func testSmallInteractionAgainstDominantMainEffect() throws {
        for (main, weighted, reject) in [(201326592.0, false, false), (402653184.0, false, true), (402653184.0, true, false)] {
            for order in [Array(0..<8), [4, 2, 0, 7, 3, 5, 6, 1]] {
                let x = order.map { $0 & 1 == 0 ? -1.0 : 1.0 }
                let z = order.map { $0 & 2 == 0 ? -1.0 : 1.0 }
                let w = x.map { weighted && $0 > 0 ? 4.0 : 1.0 }
                let effect = 1.3882225525988972 * (weighted ? 1.25 : 1)
                let y = x.indices.map { main * x[$0] + effect * x[$0] * z[$0] + (order[$0] < 4 ? -1.0 : 1.0) }
                let columns = [y, x, z, w].enumerated().map { i, data in
                    Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: data.map(Cell.number))
                }
                let book = Workbook(name: "Scale", sheets: [Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)])
                for mode in ["REGRESS", "GLM"] {
                    let command = "\(mode);\nRESPONSE C1;\nCONTINUOUS C2 C3;\nWEIGHT C4;\nTERMS C2 C3 C2*C3"
                    let result = try SessionCommands.execute(command + ".", workbook: book, sheetID: 1)
                    let model = try XCTUnwrap(result.reports.first?.regression)
                    let b = try XCTUnwrap(model.coefficients.last)
                    XCTAssertEqual(b.estimate, (main + effect) - main, accuracy: 1e-12)
                    XCTAssertEqual(b.standardError, weighted ? 0.625 : 0.5, accuracy: 1e-12)
                    XCTAssertEqual(try XCTUnwrap(b.p) < 0.05, reject)
                    XCTAssertEqual(b.lower > 0, reject)
                    for row in model.observations { XCTAssertEqual(abs(row.residual), 1, accuracy: 1e-12) }
                    let selected = try SessionCommands.execute(command + ";\nFORWARD;\nAENTER 0.05;\nFORCE C2 C3.",
                                                               workbook: book, sheetID: 1)
                    let terms = try XCTUnwrap(selected.reports.first?.regression?.coefficients)
                    XCTAssertEqual(terms.count, reject ? 4 : 3)
                }
            }
        }
    }

    func testInteractionCustomAndSequentialTestsUseUnroundedProbability() throws {
        let x = [-1.0, 1, -1, 1, -1, 1, -1, 1]
        let z = [-1.0, -1, 1, 1, -1, -1, 1, 1]
        let y = x.indices.map { 1.3882225525988974 * x[$0] * z[$0] + ($0 < 4 ? -1.0 : 1.0) }
        let columns = [y, x, z].enumerated().map { i, data in
            Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: [4, 2, 0, 7, 3, 5, 6, 1].map { .number(data[$0]) })
        }
        let book = Workbook(name: "Tests", sheets: [Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)])
        for terms in ["C2 C3 C2*C3", "C2*C3 C2 C3;\nSSQUARES"] {
            let command = "GLM;\nRESPONSE C1;\nCONTINUOUS C2 C3;\nTERMS \(terms);\nTEST C2*C3 / ERROR."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            let run = try XCTUnwrap(result.reports.first)
            let model = try XCTUnwrap(run.regression)
            let term = try XCTUnwrap(model.anova.first { $0.source.contains("C2") && $0.source.contains("C3") })
            let custom = try XCTUnwrap(run.minitabTables?.first { $0.title == "Пользовательские F-тесты" })
            XCTAssertLessThan(try XCTUnwrap(term.p), 0.05)
            XCTAssertEqual(custom.rows.first?[5].number, term.p)
        }
    }

    func testShiftedInteractionRetainsOneSidedLimitsAtTwoSidedThreshold() throws {
        for sign in [1.0, -1.0] {
            let x = [-1.0, 1, -1, 1, -1, 1, -1, 1]
            let z = [-1.0, -1, 1, 1, -1, -1, 1, 1]
            let y = x.indices.map { sign * 1.3882225525988972 * x[$0] * z[$0] + ($0 < 4 ? -1.0 : 1.0) }
            let columns = [y, x.map { $0 + 4096 }, z].enumerated().map { i, data in
                Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: data.map(Cell.number))
            }
            let book = Workbook(name: "Shift", sheets: [Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)])
            for mode in ["REGRESS", "GLM"] {
                let command = "\(mode);\nRESPONSE C1;\nCONTINUOUS C2 C3;\nTERMS C2 C3 C2*C3;\nITYPE \(sign > 0 ? -1 : 1)."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                XCTAssertNil(result.issue)
                let fit = try XCTUnwrap(result.reports.first?.regression)
                XCTAssertTrue(fit.model.acceptsSurfaceInputs)
                let term = try XCTUnwrap(fit.coefficients.last)
                XCTAssertEqual(sign > 0 ? term.lower : -term.upper, 0.32229915943557, accuracy: 1e-12)
            }
        }
    }

    func testInteractionDecisionIsIndependentOfRowOrderAndSelectionPath() throws {
        // Four replicated cells, df=4. With u=|t|/sqrt(4+t²) the exact
        // two-sided tail is 1-(3u-u³)/2 on the stored binary64 responses.
        for (effect, reject) in [(1.3882225525988972, false), (1.3882225525988974, true)] {
            for order in [Array(0..<8), [4, 2, 0, 7, 3, 5, 6, 1]] {
                let x = order.map { $0 & 1 == 0 ? -1.0 : 1.0 }
                let z = order.map { $0 & 2 == 0 ? -1.0 : 1.0 }
                let y = order.indices.map { effect * x[$0] * z[$0] + (order[$0] < 4 ? -1.0 : 1.0) }
                let columns = [y, x, z].enumerated().map { i, data in
                    Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: data.map(Cell.number))
                }
                let book = Workbook(name: "Interaction", sheets: [Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)])
                for mode in ["REGRESS", "GLM"] {
                    for method in ["", "FORWARD;\nAENTER 0.05", "BACKWARD;\nAREMOVE 0.05",
                                   "STEPWISE;\nAENTER 0.05;\nAREMOVE 0.05"] {
                        let select = method.isEmpty ? "" : ";\n\(method);\nFORCE C2 C3;\nHIERARCHICAL;\nALWAYS;\nSINGLE;\nTMSDETAILS;\nFULL"
                        let command = "\(mode);\nRESPONSE C1;\nCONTINUOUS C2 C3;\nTERMS C2 C3 C2*C3\(select)."
                        let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                        XCTAssertNil(result.issue)
                        let run = try XCTUnwrap(result.reports.first?.regression)
                        XCTAssertEqual(run.coefficients.count, method.isEmpty || reject ? 4 : 3, command)
                        if run.coefficients.count == 4 {
                            let b = run.coefficients[3]
                            XCTAssertEqual(try XCTUnwrap(b.p) < 0.05, reject)
                            XCTAssertEqual(try XCTUnwrap(run.anova[3].p) < 0.05, reject)
                            XCTAssertEqual(b.lower > 0, reject)
                        }
                        if let path = run.selection {
                            for step in path.steps {
                                if let terms = step.coefficients, terms.count == 4 {
                                    XCTAssertEqual(try XCTUnwrap(terms[3].p) < 0.05, reject)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func testHierarchicalSelectionKeepsQuadraticAndInteractionAfterTranslation() throws {
        func fit(_ shift: Double, _ method: String) throws -> LinearRegressionResult {
            var a: [Cell] = [], b: [Cell] = [], response: [Cell] = []
            for x in [-6.0, -4, -2, 0, 2, 4, 6] {
                for y in [-4.0, -2, 0, 2, 4] {
                    let center = x + y / 2 + x * x / 8 - x * y / 32
                    for noise in [-0.125, 0.125] {
                        a.append(.number(shift + x))
                        b.append(.number(shift + y))
                        response.append(.number(center + noise))
                    }
                }
            }
            let sheet = Worksheet(id: 0, name: "Study", rowCount: a.count, columns: [
                Column(id: "C1", name: "R", kind: .numeric, values: response),
                Column(id: "C2", name: "X", kind: .numeric, values: a),
                Column(id: "C3", name: "Y", kind: .numeric, values: b)
            ])
            let result = try SessionCommands.execute("""
                REGRESS;
                RESPONSE C1;
                CONTINUOUS C2 C3;
                TERMS C2 C3 C2*C2 C2*C3;
                \(method);
                HIERARCHICAL;
                ALWAYS;
                MULTIPLE;
                TMSDETAILS;
                FULL.
                """, workbook: Workbook(name: "Regression", sheets: [sheet]), sheetID: 0)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            return try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first?.regression)
        }
        for method in ["STEPWISE", "FORWARD", "BACKWARD", "FINFORMATION"] {
            let base = try fit(0, method)
            XCTAssertEqual(base.model.explicitTerms?.count, 4)
            for shift in [1e9, 1e16, -1e16] {
                let actual = try fit(shift, method)
                let selection = try XCTUnwrap(actual.selection)
                XCTAssertEqual(selection.steps.map(\.terms), base.selection?.steps.map(\.terms))
                XCTAssertEqual(actual.model.explicitTerms, base.model.explicitTerms)
                XCTAssertEqual(actual.rSquared, base.rSquared, accuracy: 1e-12)
                let step = try XCTUnwrap(selection.steps[selection.selectedStep].coefficients)
                XCTAssertEqual(step.map(\.estimate), actual.coefficients.map(\.estimate))
                XCTAssertEqual(step.map(\.p), actual.coefficients.map(\.p))
                if actual.model.predictors.count == 2 {
                    let prediction = try actual.model.predict([.number(shift + 2), .number(shift - 4)])
                    XCTAssertEqual(prediction.value, 0.75, accuracy: 1e-10)
                }
            }
        }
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

    func testClosePredictorsDetectedInsideHoldoutBeforeProjectSave() throws {
        // The entire design is well conditioned. Only the eight training rows
        // have z = x + gap*v. Test responses may change without changing the fit.
        let gap = 0x1p-43
        let x = [1.0,1,1,1,-1,-1,-1,-1]
        let v = [1.0,1,-1,-1,1,1,-1,-1]
        let e = [1.0,-1,1,-1,1,-1,1,-1]
        for alias in [false, true] {
            for noise in [1.0, 7.0] {
                var values = Array(repeating: [Double](), count: 4)
                for i in x.indices {
                    let trainZ = alias ? x[i] : x[i] + gap*v[i]
                    let trainY = 2*x[i] + 3*v[i] + e[i]
                    let testY = 2*x[i] + (alias ? 0 : 3/gap)*v[i] + noise*e[i]
                    values[0] += [testY, trainY]
                    values[1] += [x[i], x[i]]
                    values[2] += [x[i] + v[i], trainZ]
                    values[3] += [1, 0]
                }
                let columns = values.enumerated().map { j, cells in
                    Column(id: "C\(j+1)", name: "C\(j+1)", kind: .numeric, values: cells.map(Cell.number))
                }
                let w = Worksheet(id: 1, name: "W", rowCount: 16, columns: columns)
                let script = "REGRESS;\nRESPONSE C1;\nCONTINUOUS C2 C3;\nFVALIDATION;\nFORCE C2;\nTEST C4 1;\nTMSDETAILS;\nFULL."
                let run = try SessionCommands.execute(script, workbook: Workbook(name: "W", sheets: [w]), sheetID: 1)
                XCTAssertNil(run.issue)
                let project = SigmaProject(workbook: run.workbook, runs: run.reports)
                let saved = try SigmaProject.decode(project.encode())
                XCTAssertEqual(saved, project)
                let fit = try XCTUnwrap(saved.runs.first?.regression)
                let report = try XCTUnwrap(fit.selection)
                XCTAssertEqual(report.selectedStep, alias ? 0 : 1)
                XCTAssertEqual(report.steps.count, alias ? 1 : 2)
                let step = try XCTUnwrap(report.steps.last)
                XCTAssertEqual(try XCTUnwrap(step.validationS), noise, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(step.validationMAD), noise, accuracy: 1e-12)
                XCTAssertEqual(fit.observations.count, 8)
                XCTAssertEqual(try XCTUnwrap(fit.observations.first?.fitted), alias ? 2 : 5, accuracy: 1e-12)
                if !alias {
                    let b = try XCTUnwrap(fit.coefficients.last)
                    XCTAssertEqual(b.estimate * gap, 3, accuracy: 1e-12)
                    XCTAssertEqual(b.standardError * gap, 1 / sqrt(5.0), accuracy: 1e-12)
                    let prediction = try fit.model.predict([.number(1), .number(2)])
                    XCTAssertEqual(prediction.value, 2 + 3/gap)
                }
            }
        }
    }

    func testClosePredictorsUseOnlyTrainingRowsForValidation() throws {
        // Each fold is a balanced cube. z = x + gap*v, y = 2*x + b*v + noise.
        // On the other fold the residual is ±v + noise, with MSE 2 and MAD 1.
        let gap = 0x1p-40
        func column(_ id: String, _ value: (Int) -> Double) -> Column {
            Column(id: id, name: id, kind: .numeric, values: (0..<16).map { .number(value($0)) })
        }
        let x = column("C2") { $0 & 2 == 0 ? 1 : -1 }
        let z = column("C3") { ($0 & 2 == 0 ? 1 : -1) + ($0 & 4 == 0 ? gap : -gap) }
        let y = column("C1") { i in
            let b = i & 1 == 0 ? 3.0 : 4.0
            return (i & 2 == 0 ? 2 : -2) + (i & 4 == 0 ? b : -b) + (i & 8 == 0 ? 1 : -1)
        }
        let split = column("C4") { Double($0 & 1) }
        let weights = column("C5") { $0 & 1 == 0 ? 1 : 4 }
        for method in [RegressionSelection.Method.validation, .stepwise] {
            var selection = RegressionSelection(method: method)
            selection.force = [RegressionTerm(["C2"])]
            selection.showDetails = true
            for holdout in [true, false] {
                let partition: LinearRegression.Validation = holdout
                    ? .testColumn(split, testLevel: .number(1)) : .foldsColumn(split)
                let fit = try LinearRegression.fit(response: y, predictors: [x,z], weights: weights,
                                                   selection: selection, validation: partition)
                let report = try XCTUnwrap(fit.selection)
                guard report.selectedStep == 1, fit.anova.count > 2 else { return XCTFail("Missing validation step") }
                let step = try XCTUnwrap(report.steps.last)
                let slope = holdout ? 3.0 : 3.8
                XCTAssertEqual(try XCTUnwrap(fit.coefficients.last?.estimate) * gap, slope, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(step.coefficients?.last?.estimate) * gap, slope, accuracy: 1e-12)
                XCTAssertEqual(fit.errorDF, holdout ? 5 : 13)
                // I_x(df/2, 1/2), x = SSE / (SSE + adjSS) = 1/10 or 29/390.
                let expectedP = holdout ? 0.0011144375415074219 : 1.034596118215414e-8
                XCTAssertEqual(try XCTUnwrap(fit.anova[2].p), expectedP, accuracy: 1e-12 * expectedP)
                XCTAssertEqual(try XCTUnwrap(fit.coefficients.last?.p), expectedP, accuracy: 1e-12 * expectedP)
                XCTAssertEqual(fit.observations.first?.fitted ?? .nan, 2 + slope, accuracy: 1e-12)
                XCTAssertEqual(try fit.model.predict([.number(1), .number(1 + gap)]).value, 2 + slope, accuracy: 1e-12)
                let rmse = try XCTUnwrap(step.validationS ?? report.modelValidation?.rmse)
                let mad = try XCTUnwrap(step.validationMAD ?? report.modelValidation?.mad)
                XCTAssertEqual(rmse, sqrt(holdout ? 8.0 : 5.0), accuracy: 1e-12)
                XCTAssertEqual(mad, 1, accuracy: 1e-12)
            }
        }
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
