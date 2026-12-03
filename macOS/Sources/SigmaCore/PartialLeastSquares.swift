import Foundation

public enum PartialLeastSquares {
    public static let title = "Регрессия частичных наименьших квадратов"
    public static let selectionPlot = "PLS · Выбор модели"
    typealias Rows = [[Double]]

    struct Step {
        let explainedX: Double
        let sse: [Double]
        let predictions: Rows
        let leverage: [Double]
        let coefficients: Rows
        let standardized: Rows
    }

    private static func standardize(_ rows: Rows) throws -> (MixedMatrix, [Double], [Double]) {
        let width = rows[0].count
        var matrix = MixedMatrix(rows: rows.count, columns: width)
        var means = [Double](), scales = [Double]()
        for j in 0..<width {
            let values = rows.map { $0[j] }
            let mean = try Statistics.center(values)
            let centered = values.map { $0 - mean }
            let s = sqrt(LinearRegression.dot(centered, centered) / Double(rows.count - 1))
            guard s.isFinite, s > 0 else { throw SigmaError.invalid("Для PLS каждому члену модели и отклику нужна ненулевая дисперсия в обучающей выборке.") }
            means.append(mean)
            scales.append(s)
            for i in rows.indices { matrix[i,j] = centered[i] / s }
        }
        return (matrix, means, scales)
    }

    // The principal singular direction of X'Y is the converged PLS2 weight.
    static func fit(x: Rows, y: Rows, evaluate: Rows, count: Int, coefficients: Bool,
                    cancellation: () throws -> Void, visit: (Int, Step) throws -> Void) throws -> Int {
        guard let p = x.first?.count, let m = y.first?.count else { throw Statistics.rangeError }
        let n = x.count
        guard n > 1, y.count == n, count > 0, p > 0, m > 0,
              p <= WorkbookReading.maxCells / m, m <= WorkbookReading.maxCells / m else { throw Statistics.rangeError }
        var (a, xm, xs) = try standardize(x)
        var (b, ym, ys) = try standardize(y)
        var test = MixedMatrix(rows: evaluate.count, columns: p)
        for i in evaluate.indices { for j in 0..<p { test[i,j] = (evaluate[i][j] - xm[j]) / xs[j] } }
        let total = Double(n-1) * Double(p)
        var fitted = Array(repeating: ym, count: evaluate.count)
        var leverage = Array(repeating: 1 / Double(n), count: evaluate.count)
        var rotations = [[Double]](), loadings = [[Double]]()
        var scaled = coefficients ? Array(repeating: Array(repeating: 0.0, count: m), count: p) : []
        var extracted = 0
        for component in 1...min(count, n-1, p) {
            try cancellation()
            let cross = a.multiply(b, transpose: true)
            var w = (0..<p).map { cross[$0,0] }
            if m > 1 {
                let gram = cross.multiply(cross, transpose: true)
                guard let decomposition = gram.spectralDecomposition() else { throw Statistics.rangeError }
                w = cross.multiply(.init(column: (0..<m).map { decomposition.vectors[$0,m-1] })).values
            }
            let norm = sqrt(LinearRegression.dot(w,w))
            guard norm.isFinite else { throw Statistics.rangeError }
            if norm <= Double.ulpOfOne * total { break }
            w = w.map { $0 / norm }
            let t = a.multiply(.init(column: w))
            let tt = LinearRegression.dot(t.values, t.values)
            if tt <= Double.ulpOfOne * total { break }
            let l = a.multiply(t, transpose: true).values.map { $0 / tt }
            let q = b.multiply(t, transpose: true).values.map { $0 / tt }
            var natural = Rows()
            if coefficients {
                var rotation = w
                for (prior, loading) in zip(rotations, loadings) {
                    let multiple = LinearRegression.dot(loading,w)
                    for j in 0..<p { rotation[j] -= multiple * prior[j] }
                }
                rotations.append(rotation)
                loadings.append(l)
                natural = [ym] + scaled
                for j in 0..<p { for r in 0..<m {
                    scaled[j][r] += rotation[j] * q[r]
                    natural[j+1][r] = scaled[j][r] * ys[r] / xs[j]
                    natural[0][r] -= xm[j] * natural[j+1][r]
                } }
            }
            for i in evaluate.indices {
                var score = 0.0
                for j in 0..<p { score += test[i,j] * w[j] }
                leverage[i] += score * score / tt
                for j in 0..<p { test[i,j] -= score * l[j] }
                for r in 0..<m { fitted[i][r] += score * q[r] * ys[r] }
            }
            var xss = 0.0, errors = Array(repeating: 0.0, count: m)
            for i in 0..<n {
                if i.isMultiple(of: 256) { try cancellation() }
                for j in 0..<p {
                    a[i,j] -= t[i,0] * l[j]
                    xss += a[i,j] * a[i,j]
                }
                for r in 0..<m {
                    b[i,r] -= t[i,0] * q[r]
                    errors[r] += pow(b[i,r] * ys[r], 2)
                }
            }
            guard xss.isFinite, errors.allSatisfy(\.isFinite), leverage.allSatisfy(\.isFinite),
                  fitted.allSatisfy({ $0.allSatisfy(\.isFinite) }) else { throw Statistics.rangeError }
            extracted = component
            try visit(component, Step(explainedX: 1-xss/total, sse: errors, predictions: fitted, leverage: leverage,
                                      coefficients: natural, standardized: scaled))
        }
        guard extracted > 0 else { throw SigmaError.invalid("Не удалось извлечь компоненту PLS с ненулевой ковариацией.") }
        return extracted
    }

    struct Output {
        var tables: [MinitabProjectTable] = []
        var storage: [String: [[Cell]]] = [:]
        var selected = 0
    }

    static func analyze(x: Rows, y: Rows, names: [String], terms: [String], requested: Int?, folds: [Int]?,
                        test: Rows, actual: [Column], confidence: Double, options: Set<String>,
                        cancellation: () throws -> Void) throws -> Output {
        let n = x.count, m = names.count
        guard n >= 2, let p = x.first?.count, p > 0, m > 0, confidence > 0, confidence < 1 else { throw Statistics.rangeError }
        let limit = min(n-1,p), maximum = requested ?? min(10,limit)
        guard maximum > 0, maximum <= limit, maximum <= WorkbookReading.maxCells / m,
              n + test.count <= WorkbookReading.maxCells / max(p,m) else { throw SigmaError.invalid("Проверьте размер модели и число компонент PLS.") }
        let totals = try (0..<m).map { r in
            let values = y.map { $0[r] }, mean = try Statistics.center(values)
            let centered = values.map { $0-mean }
            return LinearRegression.dot(centered,centered)
        }
        var press = Array(repeating: Array(repeating: 0.0, count: m), count: maximum)
        var usable = maximum
        if let folds {
            let groups = Dictionary(grouping: x.indices, by: { folds[$0] })
            guard groups.count > 1 else { throw SigmaError.invalid("Для перекрёстной проверки нужны как минимум две группы.") }
            for key in groups.keys.sorted() {
                let omit = groups[key]!, keep = x.indices.filter { folds[$0] != key }
                guard keep.count > 1 else { throw SigmaError.invalid("Недостаточно строк для обучения при перекрёстной проверке.") }
                usable = min(usable, try fit(x: keep.map { x[$0] }, y: keep.map { y[$0] }, evaluate: omit.map { x[$0] },
                    count: usable, coefficients: false, cancellation: cancellation) { component, step in
                    for (i,row) in omit.enumerated() { for r in 0..<m {
                        press[component-1][r] += pow(step.predictions[i][r] - y[row][r],2)
                    } }
                })
            }
        }
        func score(_ i: Int) -> Double { (0..<m).reduce(0) { $0 + press[i][ $1 ] / totals[$1] } }
        let chosen = folds == nil ? maximum : (0..<usable).min { score($0) < score($1) }! + 1
        var selected: Step?, summaries = [(x: Double, sse: [Double])]()
        let needCoefficients = !options.isDisjoint(with: ["TCOEFFICIENTS","COEFFICIENTS","SCOEFFICIENTS"])
        let evaluated = try fit(x: x, y: y, evaluate: x + test, count: maximum, coefficients: needCoefficients,
                                cancellation: cancellation) { component, step in
            summaries.append((step.explainedX, step.sse))
            if component <= chosen { selected = step }
        }
        guard let step = selected else { throw Statistics.rangeError }
        let count = min(chosen,evaluated), df = n-count-1
        var output = Output(selected: count)
        let defaults = !options.contains("NODEFAULT")
        if defaults || options.contains("TMETHOD") {
            output.tables.append(.init(section: nil, title: "Метод", headers: ["Перекрёстная проверка","Рассчитано компонент","Выбрано компонент"],
                rows: [[.text(folds == nil ? "Нет" : "По группам"), .number(Double(evaluated)), .number(Double(count))]]))
        }
        for r in 0..<m {
            let mse = df > 0 ? step.sse[r] / Double(df) : 0
            let critical = df > 0 ? try StudentT.inverseSurvival((1-confidence)/2, df: Double(df)) : 0
            let ss = max(0,totals[r]-step.sse[r]), ms = ss/Double(count)
            let f = ms/mse
            func value(_ number: Double) -> Cell { number.isFinite ? .number(number) : .missing }
            if defaults || options.contains("TANOVA") {
                let prob: Cell = df > 0 && f.isFinite ? .number(try Statistics.fSurvival(f,numeratorDF: Double(count),denominatorDF: Double(df))) : .missing
                output.tables.append(.init(section: names[r],title: "Дисперсионный анализ", headers: ["Источник","DF","SS","MS","F","p"],
                    rows: [[.text("Регрессия"),.number(Double(count)),.number(ss),.number(ms),value(f),prob],
                           [.text("Ошибка"),.number(Double(df)),.number(step.sse[r]),df > 0 ? value(mse) : .missing,.missing,.missing],
                           [.text("Итого"),.number(Double(n-1)),.number(totals[r]),.missing,.missing,.missing]]))
            }
            if defaults || options.contains("TSELECTION") || options.contains("GSELECTIONPLOT") {
                let headers = ["Компонента","Доля дисперсии X","SS ошибки","R²"] + (folds == nil ? [] : ["PRESS","R² прогноза"])
                let rows = summaries.enumerated().map { i,s -> [Cell] in
                    var row = [Cell.number(Double(i+1)), i < count ? .number(s.x) : .missing, .number(s.sse[r]), value(1-s.sse[r]/totals[r])]
                    if folds != nil { row += i < usable ? [value(press[i][r]),value(max(0,1-press[i][r]/totals[r]))] : [.missing,.missing] }
                    return row
                }
                if defaults || options.contains("TSELECTION") { output.tables.append(.init(section: names[r], title: "Выбор модели", headers: headers, rows: rows)) }
                if options.contains("GSELECTIONPLOT") { output.tables.append(.init(section: selectionPlot,title: names[r],headers: headers,rows: rows)) }
            }
            func store(_ key: String, _ cells: [Cell]) { if options.contains(key) { output.storage[key,default: []].append(cells) } }
            let fits = (0..<n).map { step.predictions[$0][r] }
            store("FITS",fits.map(value)); store("RESIDUALS",(0..<n).map { value(y[$0][r]-fits[$0]) })
            if r == 0 { store("HI",step.leverage.prefix(n).map(value)) }
            if needCoefficients {
                let natural = step.coefficients.map { value($0[r]) }, scaled = step.standardized.map { value($0[r]) }
                store("COEFFICIENTS",natural); store("SCOEFFICIENTS",scaled)
                if options.contains("TCOEFFICIENTS") {
                    output.tables.append(.init(section: names[r],title: "Коэффициенты",headers: ["Член","Коэффициент","Стандартизованный"],
                        rows: (["Константа"] + terms).enumerated().map { i,name in [.text(name),natural[i],i == 0 ? .missing : scaled[i-1]] }))
                }
            }
            if !test.isEmpty {
                let rows = test.indices.map { i -> [Cell] in
                    let fit = step.predictions[n+i][r], h = step.leverage[n+i]
                    let se = sqrt(mse*h), dg = critical*se, pg = critical*sqrt(mse*(1+h))
                    return [.number(Double(i+1)),value(fit)] + (df > 0 ? [value(se),value(fit-dg),value(fit+dg),value(fit-pg),value(fit+pg)] : Array(repeating: .missing,count: 5))
                }
                if defaults || options.contains("TPREDICTION") {
                    output.tables.append(.init(section: names[r],title: "Прогноз",headers: ["Строка","Прогноз","SE","Нижняя ДГ","Верхняя ДГ","Нижняя ПГ","Верхняя ПГ"],rows: rows))
                }
                for (key,offsets) in [("PFITS",[1]),("PSEFITS",[2]),("CLIMITS",[3,4]),("PLIMITS",[5,6])] {
                    for j in offsets { store(key,rows.map { $0[j] }) }
                }
                if !actual.isEmpty {
                    let sample = actual[r].values.prefix(test.count).compactMap(\.number)
                    guard sample.count == test.count else { throw SigmaError.invalid("Нужны измеренные отклики для каждой строки прогноза.") }
                    let mean = try Statistics.center(sample)
                    let total = sample.reduce(0) { $0 + pow($1-mean,2) }
                    let sse = sample.indices.reduce(0) { $0 + pow(sample[$1]-step.predictions[n+$1][r],2) }
                    if defaults || options.contains("TPREDICTION") {
                        output.tables.append(.init(section: names[r],title: "Проверочная выборка",headers: ["R² теста"],rows: [[total > 0 ? value(1-sse/total) : .missing]]))
                    }
                }
            }
        }
        return output
    }
}
