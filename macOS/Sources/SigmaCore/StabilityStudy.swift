import Foundation

public enum StabilityStudy {
    public static let plotSection = "График срока годности"
    private struct Sample {
        let n: Double, x: Double, y: Double, xx: Double, xy: Double
        let points: [(Double, Double)]

        init(_ points: [(Double, Double)]) throws {
            self.points = points
            n = Double(points.count)
            let x = try Statistics.center(points.map(\.0))
            let y = try Statistics.center(points.map(\.1))
            self.x = x
            self.y = y
            let dx = points.map { $0.0 - x }, dy = points.map { $0.1 - y }
            xx = LinearRegression.dot(dx, dx)
            xy = LinearRegression.dot(dx, dy)
            guard xx > 0, xx.isFinite, xy.isFinite else {
                throw SigmaError.invalid("Для каждой партии нужны измерения на разных сроках.")
            }
        }

        func residualSS(_ slope: Double) -> Double {
            points.reduce(0) { sum, pair in
                let residual = (pair.1 - y) - slope * (pair.0 - x)
                return sum + residual * residual
            }
        }
    }

    static func analyze(time: Column, response: Column, batch: Column?, lower: Double?, upper: Double?,
                        confidence: Double, alpha: Double, oneSpec: Bool, graph: Bool, sheet: Worksheet,
                        cancellation: () throws -> Void) throws -> AnalysisRun {
        guard time.kind == .numeric, response.kind == .numeric, time.id != response.id,
              batch?.id != time.id, batch?.id != response.id, lower != nil || upper != nil,
              lower == nil || upper == nil || lower! < upper!, confidence > 50, confidence < 100,
              alpha > 0, alpha < 1 else { throw SigmaError.invalid("Проверьте числовые столбцы, границы спецификации и уровни вероятности.") }

        var data = [String: [(Double, Double)]](), pooled = [(Double, Double)]()
        var usedRows = [Int]()
        for i in 0..<min(time.values.count, response.values.count) {
            if i.isMultiple(of: 512) { try cancellation() }
            guard let x = time.values[i].number, let y = response.values[i].number else { continue }
            var label = "Все"
            if let batch {
                guard batch.values.indices.contains(i), batch.values[i] != .missing else { continue }
                label = GageWorksheet.identifier(batch.values[i])
            }
            guard x.isFinite, y.isFinite else { throw Statistics.rangeError }
            data[label, default: []].append((x,y))
            pooled.append((x,y))
            usedRows.append(i)
        }
        guard !pooled.isEmpty else { throw SigmaError.invalid("Нет полных строк для исследования стабильности.") }
        let all = try Sample(pooled)
        let labels = data.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let groups = try labels.map { try Sample(data[$0]!) }
        let k = groups.count, n = pooled.count
        guard n > 2*k else { throw SigmaError.invalid("Недостаточно наблюдений для оценки остаточной дисперсии.") }
        let pooledSlope = all.xy / all.xx
        let totalXX = groups.reduce(0) { $0 + $1.xx }
        let commonSlope = groups.reduce(0) { $0 + $1.xy } / totalXX
        let fullSS = groups.reduce(0) { $0 + $1.residualSS($1.xy / $1.xx) }
        let parallelSS = groups.reduce(0) { $0 + $1.residualSS(commonSlope) }
        let pooledSS = all.residualSS(pooledSlope)
        guard [fullSS, parallelSS, pooledSS].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        enum Model { case separate, parallel, pooled }
        var model = Model.pooled
        var selection = [[Cell]]()
        func test(_ term: String, small: Double, large: Double, df: Int) throws -> Double {
            let delta = max(0, small - large)
            let f = large > 0 ? delta / Double(k-1) / (large / Double(df)) : delta > 0 ? Double.infinity : 0
            let p = f.isInfinite ? 0 : try Statistics.fSurvival(f, numeratorDF: Double(k-1), denominatorDF: Double(df))
            selection.append([.text(term), .number(Double(k-1)), .number(delta), f.isFinite ? .number(f) : .missing, .number(p)])
            return p
        }
        if let batch, k > 1 {
            if try test(time.name + " × " + batch.name, small: parallelSS, large: fullSS, df: n-2*k) < alpha {
                model = .separate
            } else if try test(batch.name, small: pooledSS, large: parallelSS, df: n-k-1) < alpha {
                model = .parallel
            }
        }
        let df = model == .pooled ? n-2 : model == .parallel ? n-k-1 : n-2*k
        let s = sqrt((model == .pooled ? pooledSS : model == .parallel ? parallelSS : fullSS) / Double(df))
        let tail = (1-confidence/100) / (lower != nil && upper != nil && !oneSpec ? 2 : 1)
        let t = try StudentT.inverseSurvival(tail, df: Double(df))
        var coefficients = [[Cell]](), lifetimes = [[Cell]](), estimates = [Double]()
        var graphRows = [[Cell]]()
        for (label, group) in model == .pooled ? [("Все", all)] : Array(zip(labels, groups)) {
            try cancellation()
            let slope = model == .parallel ? commonSlope : group.xy / group.xx
            let intercept = group.y - slope*group.x
            let xx = model == .parallel ? totalXX : group.xx
            func margin(_ x: Double) -> Double { t*s*hypot(1/sqrt(group.n), (x-group.x)/sqrt(xx)) }
            let direction = slope < 0 ? 1.0 : -1.0
            var life: Cell = .missing
            if let limit = slope < 0 ? lower : upper,
               abs(slope) > t*s/sqrt(xx),
               lower.map({ intercept - margin(0) > $0 }) ?? true,
               upper.map({ intercept + margin(0) < $0 }) ?? true {
                // The fitted mean reaches the limit at hi. The confidence bound reaches it earlier.
                var lo = 0.0, hi = (limit-intercept)/slope
                guard hi.isFinite, hi > 0 else { throw Statistics.rangeError }
                for _ in 0..<80 {
                    let x = lo + (hi-lo)/2
                    if direction * (group.y + slope*(x-group.x) - limit) > margin(x) { lo = x } else { hi = x }
                }
                life = .number(hi)
                estimates.append(hi)
            }
            guard slope.isFinite, intercept.isFinite else { throw Statistics.rangeError }
            if graph {
                let start = min(0, group.points.map(\.0).min()!)
                let end = max(life.number ?? 0, group.points.map(\.0).max()!)
                guard graphRows.count + group.points.count + 65 <= WorkbookReading.maxCells / 9 else { throw Statistics.rangeError }
                for (x,y) in group.points { graphRows.append([.text(label),.number(x),.number(y),.missing,.missing,.missing,.missing,.missing,.missing]) }
                for i in 0...64 {
                    let x = start + (end-start) * (Double(i)/64)
                    let fit = group.y + slope*(x-group.x)
                    guard x.isFinite, fit.isFinite, (fit-margin(x)).isFinite, (fit+margin(x)).isFinite else { throw Statistics.rangeError }
                    graphRows.append([.text(label),.number(x),.missing,.number(fit), lower.map { _ in .number(fit-margin(x)) } ?? .missing,
                                      upper.map { _ in .number(fit+margin(x)) } ?? .missing, lower.map(Cell.number) ?? .missing,
                                      upper.map(Cell.number) ?? .missing, life])
                }
            }
            coefficients.append([.text(label), .number(intercept), .number(slope)])
            lifetimes.append([.text(label), life])
        }
        var metrics = [AnalysisMetric("Полные наблюдения", all.n), AnalysisMetric("Остаточные степени свободы", Double(df)),
                       AnalysisMetric("Остаточное стандартное отклонение", s)]
        if estimates.count == lifetimes.count, let minimum = estimates.min() { metrics.append(AnalysisMetric("Срок годности", minimum)) }
        let inputs = [response, time] + (batch.map { [$0] } ?? [])
        let parameters = ["Доверительный уровень, %: \(confidence)", "Уровень объединения партий: \(alpha)"]
            + (lower.map { ["Нижняя граница: \($0)"] } ?? []) + (upper.map { ["Верхняя граница: \($0)"] } ?? [])
        var run = AnalysisRun(title: "Исследование стабильности", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: inputs.map(\.name), parameters: parameters, metrics: metrics)
        // Pooling can remove the batch term, but rows missing a batch remain excluded from the fit.
        func included(_ column: Column) -> Column {
            var used = column
            used.values = usedRows.map { column.values[$0] }
            return used
        }
        var predictors = [included(time)]
        var categorical = Set<String>(), interactions = [RegressionTerm]()
        if model != .pooled, let batch {
            predictors.append(included(batch))
            categorical.insert(batch.id)
            if model == .separate { interactions.append(.init([time.id, batch.id])) }
        }
        do {
            let fit = try LinearRegression.fit(response: included(response), predictors: predictors,
                                               categorical: categorical, factorCoding: .effects,
                                               additionalTerms: interactions, confidence: confidence / 100,
                                               cancellation: cancellation)
            run.storedLinearRegression = fit.model
            run.fixedBatchStabilityModel = true
        } catch let error as SigmaError {
            try cancellation()
            run.minitabOutputText = ["Прогноз недоступен. " + error.localizedDescription]
        }
        var tables = [MinitabProjectTable]()
        if !selection.isEmpty { tables.append(.init(section: nil, title: "Выбор модели", headers: ["Член", "DF", "SS", "F", "p"], rows: selection)) }
        tables.append(.init(section: nil, title: "Уравнения регрессии", headers: ["Партия","Свободный член","Наклон"], rows: coefficients))
        tables.append(.init(section: nil, title: "Срок годности", headers: ["Партия","Срок"], rows: lifetimes))
        tables.append(.init(section: nil, title: "Сводка модели", headers: metrics.map(\.name), rows: [metrics.map { .number($0.value) }]))
        if graph {
            tables.append(.init(section: plotSection, title: "Срок годности", headers: ["Партия",time.name,response.name,"Модель","Нижняя ДГ","Верхняя ДГ","LSL","USL","Срок"], rows: graphRows))
        }
        run.minitabTables = tables
        run.minitabSourceColumns = inputs.map(\.id)
        return run
    }
}
