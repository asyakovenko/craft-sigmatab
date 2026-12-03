import Foundation

extension StabilityStudy {
    static let randomResultOptions: Set<String> = ["NODEFAULT","TMETHOD","TFACTOR","TVARIANCE","TCOVARIANCE","TMSELECTION",
                                                    "TSUMMARY","TCOEFFICIENTS","TRANDOM","TEQUATION","TSHELFLIFE","TSIMPLE","TEXPAND"]
    static func randomBatches(time: Column, response: Column, batch: Column, lower: Double?, upper: Double?,
                              confidence: Double, percent: Double, alpha: Double, oneSpec: Bool, graph: Bool,
                              sheet: Worksheet, results: Set<String>, diagnostics: [String:Int], plots: Set<MovingAverage.ResidualPlot>, variables: [Column], marginal: Bool, standardized: Bool,
                              cancellation: () throws -> Void) throws -> AnalysisRun {
        guard time.kind == .numeric, response.kind == .numeric, lower != nil || upper != nil,
              lower == nil || upper == nil || lower! < upper!, confidence > 50, confidence < 100,
              percent > 0, percent < 100, alpha > 0, alpha < 1 else {
            throw SigmaError.invalid("Проверьте границы спецификации, уровень доверия и долю продукции.")
        }
        let interceptTerm = RegressionTerm([batch.id]), interaction = RegressionTerm([time.id,batch.id])
        func fit(_ terms: [RegressionTerm]) throws -> MixedEffectsModel.Result {
            try MixedEffectsModel.fit(response: response, fixed: [time], random: [.init(batch)], confidence: confidence/100,
                                      randomTerms: terms, cancellation: cancellation)
        }
        let full = try fit([interceptTerm,interaction]), reduced = try fit([interceptTerm])
        let delta = max(0, reduced.deviance - full.deviance)
        let pInteraction = (erfc(sqrt(delta/2)) + exp(-delta/2))/2
        var selection: [[Cell]] = [[.text("Срок + партия + взаимодействие"),.number(full.deviance),.missing,.missing],
                                   [.text("Срок + партия"),.number(reduced.deviance),.number(delta),.number(pInteraction)]]
        let points = try full.observations.map { obs -> (Double,Double) in
            guard let x = time.values[obs.row-1].number else { throw Statistics.rangeError }
            return (x,obs.observed)
        }
        let xs = points.map(\.0), ys = points.map(\.1)
        let mx = try Statistics.center(xs), my = try Statistics.center(ys)
        let dx = xs.map { $0-mx }, dy = ys.map { $0-my }, n = Double(xs.count)
        let xx = LinearRegression.dot(dx,dx)
        guard n > 2, xx > 0 else { throw Statistics.rangeError }
        var selected: MixedEffectsModel.Result? = full
        let pooledSlope = LinearRegression.dot(dx,dy)/xx
        let residuals = zip(dx,dy).map { $1-pooledSlope*$0 }
        let mse = LinearRegression.dot(residuals,residuals)/(n-2)
        guard mse > 0, mse.isFinite else { throw Statistics.rangeError }
        if pInteraction >= alpha {
            let deviance = (n-2)*(log(2*Double.pi*mse)+1) + log(n) + log(xx)
            let diff = max(0,deviance-reduced.deviance)
            let pBatch = erfc(sqrt(diff/2))/2
            selected = pBatch < alpha ? reduced : nil
            selection.append([.text("Срок"),.number(deviance),.number(diff),.number(pBatch)])
        }

        let beta: [Double], variances: [Double], fixed: [[Double]], uncertainty: [[Double]]
        if let selected {
            guard let model = selected.predictionModel else { throw Statistics.rangeError }
            beta = selected.coefficients.map(\.value)
            variances = selected.variances.map(\.variance)
            fixed = try model.fixedCovarianceColumns(names: ["Intercept","Time"]).map { $0.values.compactMap(\.number) }
            let columns = model.componentCovarianceColumns(names: selected.variances.map(\.name))
            guard columns.count == variances.count else { throw Statistics.rangeError }
            uncertainty = try columns.enumerated().map { i, col in
                try col.values.enumerated().map { j, cell in
                    if let value = cell.number { return value }
                    if variances[i] == 0 || variances[j] == 0 { return 0 }
                    throw Statistics.rangeError
                }
            }
        } else {
            beta = [my-pooledSlope*mx,pooledSlope]
            variances = [mse]
            fixed = [[mse*(1/n+mx*mx/xx), -mse*mx/xx],[-mse*mx/xx,mse/xx]]
            uncertainty = [[2*mse*mse/(n-2)]]
        }
        guard beta.count == 2, fixed.count == 2, fixed.allSatisfy({ $0.count == 2 }),
              uncertainty.allSatisfy({ $0.count == variances.count }) else { throw Statistics.rangeError }
        let both = lower != nil && upper != nil && !oneSpec
        let z = Statistics.normalQuantile(confidence/100 + (both ? (1-confidence/100)/2 : 0))
        let zp = Statistics.normalQuantile(percent/100)
        func bound(_ x: Double, direction: Double) throws -> Double {
            // Batch intercept and slope are independent. The error component always has weight one.
            let weights = variances.count == 3 ? [1,x*x,1] : Array(repeating: 1, count: variances.count)
            let v = zip(weights,variances).reduce(0) { $0 + $1.0*$1.1 }
            guard v > 0, v.isFinite else { throw Statistics.rangeError }
            var varV = 0.0
            for i in weights.indices {
                for j in weights.indices { varV += weights[i]*uncertainty[i][j]*weights[j] }
            }
            let varMean = fixed[0][0]+2*x*fixed[0][1]+x*x*fixed[1][1]
            let se = sqrt(max(0,varMean + zp*zp*varV/(4*v)))
            let value = beta[0]+beta[1]*x + direction*(zp*sqrt(v)+z*se)
            guard value.isFinite else { throw Statistics.rangeError }
            return value
        }
        var life = Cell.missing
        let upperBound = beta[1] > 0, sign = upperBound ? 1.0 : -1.0
        let last = xs.max() ?? 0
        if let limit = upperBound ? upper : lower, beta[1] != 0,
           lower.map({ beta[0] > $0 }) ?? true, upper.map({ beta[0] < $0 }) ?? true, last > 0 {
            // Find the exit crossing. A wide initial interval may enter the specification
            // before leaving it, even when the fitted intercept is within specification.
            func excess(_ x: Double) throws -> Double { try sign*(bound(x,direction: sign)-limit) }
            var lo = 0.0
            let hiLimit: Double
            if variances.count == 3 { hiLimit = 10*last }
            else {
                // Without a random slope the population SD is constant. The fitted
                // percentile reaches the limit no earlier than its outer confidence bound.
                hiLimit = (limit - beta[0] - sign*zp*sqrt(variances.reduce(0,+)))/beta[1]
            }
            if hiLimit > 0, hiLimit.isFinite, try excess(hiLimit) >= 0 {
                var hi = hiLimit
                if try excess(0) >= 0 {
                    var a = 0.0, b = hi
                    for _ in 0..<70 {
                        let left = a+(b-a)/3, right = b-(b-a)/3
                        if try excess(left) <= excess(right) { b = right } else { a = left }
                    }
                    lo = a+(b-a)/2
                }
                if try excess(lo) < 0 {
                    for _ in 0..<80 {
                        let mid = lo+(hi-lo)/2
                        if try excess(mid) < 0 { lo = mid } else { hi = mid }
                    }
                    life = .number(hi)
                }
            }
        }
        var shown = results
        if !results.contains("NODEFAULT") {
            shown.formUnion(["TFACTOR","TMSELECTION","TVARIANCE","TSUMMARY","TCOEFFICIENTS","TRANDOM","TEQUATION","TSHELFLIFE"])
        }
        var tables = [MinitabProjectTable]()
        if let selected {
            let mixedReport = selected.report(in: sheet,response: response.name,fixed: [time.name],
                                              shown: shown.union(["NODEFAULT"]).union(diagnostics.keys),diagnostics: diagnostics)
            tables = mixedReport.minitabTables ?? []
            if let index = tables.firstIndex(where: { $0.title == "Оценки случайных эффектов" }),
               let levels = selected.predictionModel?.variables.first(where: { $0.id == batch.id })?.levels {
                let table = tables[index]
                let termOrder = selected.variances.map(\.name)
                var levelOrder = [String:Int]()
                for (i,level) in levels.enumerated() where levelOrder[level.text] == nil { levelOrder[level.text] = i }
                let rows = table.rows.sorted { left,right in
                    let a = termOrder.firstIndex(of: left[0].text) ?? Int.max
                    let b = termOrder.firstIndex(of: right[0].text) ?? Int.max
                    if a != b { return a < b }
                    return levelOrder[left[1].text, default: Int.max] < levelOrder[right[1].text, default: Int.max]
                }
                tables[index] = .init(section: table.section,title: table.title,headers: table.headers,rows: rows)
            }
        } else {
            if shown.contains("TMETHOD") {
                tables.append(.init(section: nil,title: "Метод",headers: ["Модель","Доверие, %"],rows: [[.text("Только срок"),.number(confidence)]]))
            }
            if shown.contains("TFACTOR") {
                let labels = Set(full.observations.map { batch.values[$0.row-1].text }).sorted()
                tables.append(.init(section: nil,title: "Факторы",headers: ["Фактор","Тип","Число уровней","Уровни"],
                                    rows: [[.text(batch.name),.text("Случайный"),.number(Double(labels.count)),.text(labels.joined(separator: ", "))]]))
            }
            if shown.contains("TSUMMARY") {
                tables.append(.init(section: nil,title: "Сводка модели",headers: ["S","DF"],rows: [[.number(sqrt(mse)),.number(n-2)]]))
            }
            if shown.contains("TCOEFFICIENTS") {
                tables.append(.init(section: nil,title: "Коэффициенты",headers: ["Член","Оценка","SE"],
                                    rows: [[.text("Константа"),.number(beta[0]),.number(sqrt(fixed[0][0]))],
                                           [.text(time.name),.number(beta[1]),.number(sqrt(fixed[1][1]))]]))
            }
            if let mode = diagnostics["TDIAGNOSTICS"] {
                let rows: [[Cell]] = full.observations.enumerated().compactMap { i,obs in
                    let sd = sqrt(max(0,mse*(1-1/n-dx[i]*dx[i]/xx)))
                    let standard = sd > 0 ? residuals[i]/sd : nil
                    guard mode == 1 || abs(standard ?? 0) > 2 else { return nil }
                    return [.number(Double(obs.row)),.number(obs.observed),.number(obs.observed-residuals[i]),.number(residuals[i]),standard.map(Cell.number) ?? .missing]
                }
                tables.append(.init(section: nil,title: "Маргинальная диагностика",headers: ["Строка","Отклик","Расчёт","Остаток","Станд. остаток"],rows: rows))
            }
        }
        if !shown.contains("TEXPAND") {
            tables = tables.map { table in
                let width: Int
                switch table.title {
                case "Сводка смешанной модели": width = 3
                case "Коэффициенты смешанной модели": width = 6
                case "Оценки случайных эффектов": width = 7
                default: return table
                }
                return .init(section: table.section,title: table.title,headers: Array(table.headers.prefix(width)),
                             rows: table.rows.map { Array($0.prefix(width)) })
            }
        }
        if shown.contains("TMSELECTION") {
            tables.insert(.init(section: nil,title: "Выбор модели",headers: ["Модель","−2 log L","Разность","p"],rows: selection),at: 0)
        }
        if shown.contains("TEQUATION") {
            tables.append(.init(section: nil,title: "Уравнение регрессии",headers: ["Свободный член","Наклон"],rows: [beta.map(Cell.number)]))
        }
        if shown.contains("TSHELFLIFE") {
            tables.append(.init(section: nil,title: "Срок годности",headers: ["Охват, %","Доверие, %","Нижний предел","Верхний предел","Срок"],
                                rows: [[.number(percent),.number(confidence),lower.map(Cell.number) ?? .missing,upper.map(Cell.number) ?? .missing,life]]))
        }
        if graph {
            let label = Cell.text("Все партии")
            var rows: [[Cell]] = points.map { [label,.number($0.0),.number($0.1),.missing,.missing,.missing,.missing,.missing,.missing] }
            let start = min(0,xs.min() ?? 0), end = max(last,life.number ?? 0)
            var grid = (0...64).map { start + (end-start)*Double($0)/64 }
            if let x = life.number, !grid.contains(x) { grid.append(x); grid.sort() }
            for x in grid {
                rows.append([label,.number(x),.missing,.number(beta[0]+beta[1]*x),
                             try lower.map { _ in .number(try bound(x,direction: -1)) } ?? .missing,
                             try upper.map { _ in .number(try bound(x,direction: 1)) } ?? .missing,
                             lower.map(Cell.number) ?? .missing, upper.map(Cell.number) ?? .missing, life])
            }
            tables.append(.init(section: plotSection,title: "Срок годности",headers: ["Партия",time.name,response.name,"Модель","Нижняя ДГ","Верхняя ДГ","LSL","USL","Срок"],rows: rows))
        }
        var metrics = shown.contains("TSUMMARY") ? [AnalysisMetric("Полные наблюдения", n)] : []
        if shown.contains("TSHELFLIFE"), let value = life.number { metrics.append(AnalysisMetric("Срок годности",value)) }
        var run = AnalysisRun(title: "Исследование стабильности", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: [response.name,time.name,batch.name],
                              parameters: ["Случайные партии","Уровень объединения партий: \(alpha)"], metrics: metrics)
        if let selected {
            run.randomBatchStabilityModel = selected.predictionModel
        } else {
            let terms = [RegressionTerm([time.id])]
            let predictor = RegressionPredictor(id: time.id, name: time.name, levels: [], coding: nil, nested: nil)
            var model = try LinearRegressionModel.restoredLeastSquares(response: response.name, predictors: [predictor],
                terms: terms, coefficients: beta, inverseCrossProduct: fixed.map { $0.map { $0 / mse } },
                confidence: confidence / 100, errorDF: Int(n) - 2, meanSquareError: mse, coding: nil, responsePower: nil)
            model.responseColumnID = response.id
            run.storedLinearRegression = model
            run.fixedBatchStabilityModel = true
        }
        run.minitabTables = tables
        if !plots.isEmpty || !variables.isEmpty {
            var fits = Array<Double?>(repeating: nil, count: sheet.rowCount), errors = fits
            for (i,obs) in (selected ?? full).observations.enumerated() {
                let row = obs.row-1
                if selected != nil {
                    let fit = marginal ? obs.marginalFit : obs.conditionalFit
                    fits[row] = fit
                    errors[row] = standardized ? (marginal ? obs.marginalStandardized : obs.conditionalStandardized) : obs.observed-fit
                } else {
                    fits[row] = beta[0]+beta[1]*xs[i]
                    let scale = sqrt(max(0,mse*(1-1/n-dx[i]*dx[i]/xx)))
                    errors[row] = standardized ? (scale > 0 ? residuals[i]/scale : nil) : residuals[i]
                }
            }
            try BalancedANOVA.addResiduals(fits: fits, residuals: errors, to: &run, plots: plots, variables: variables)
        }
        run.minitabSourceColumns = [response.id,time.id,batch.id] + variables.map(\.id).filter { ![response.id,time.id,batch.id].contains($0) }
        return run
    }
}
