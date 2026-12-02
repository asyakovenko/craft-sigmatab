import Foundation

public enum OrthogonalRegression {
    public static let title = "Ортогональная регрессия"
    public static let plotSection = "OREG · Линии регрессии"
    static let resultOptions: Set<String> = ["REVARRATIO", "REQUATION", "RCOEFFICIENT", "RVARCOMP", "RFITRESID"]
    static let storageOptions = ["SRESIDUALS", "SSRESIDUALS", "SCOEFFICIENT", "SVARIANCE", "SXFIT", "SYFIT", "SPREDICT", "SSTDEV"]

    static func fit(response: Column, predictor: Column, ratio: Double, confidence: Double, predictions: [Cell],
                    options: Set<String>, plots: Set<MovingAverage.ResidualPlot>, variables: [Column], standardized: Bool,
                    sheet: Worksheet, cancellation: () throws -> Void) throws -> (run: AnalysisRun, storage: [String: [Cell]]) {
        guard response.kind == .numeric, predictor.kind == .numeric, response.id != predictor.id,
              ratio.isFinite, ratio > 0, confidence > 0, confidence < 100 else {
            throw SigmaError.invalid("Для OREG укажите два разных числовых столбца, положительное отношение дисперсий и доверительный уровень от 0 до 100%.")
        }
        var rows = [Int](), x = [Double](), y = [Double]()
        for i in 0..<min(response.values.count, predictor.values.count) {
            if i.isMultiple(of: 256) { try cancellation() }
            if let a = predictor.values[i].number, let b = response.values[i].number {
                guard a.isFinite, b.isFinite else { throw Statistics.rangeError }
                rows.append(i); x.append(a); y.append(b)
            }
        }
        let n = Double(rows.count)
        guard n >= 3 else { throw SigmaError.invalid("Нужно не менее трёх пар измерений.") }
        let mx = try Statistics.center(x), my = try Statistics.center(y)
        let dx = x.map { $0 - mx }, dy = y.map { $0 - my }
        let xx = LinearRegression.dot(dx,dx)/(n-1), yy = LinearRegression.dot(dy,dy)/(n-1)
        let xy = LinearRegression.dot(dx,dy)/(n-1)
        let gap = yy - ratio*xx
        guard xx > 0, xy != 0 || gap < 0 else { throw SigmaError.invalid("Для этих данных наклон ортогональной прямой не определён.") }
        let root = hypot(gap, 2*sqrt(ratio)*xy)
        let slope = xy == 0 ? 0 : (gap >= 0 ? (gap+root)/(2*xy) : (2*ratio*xy)/(root-gap))
        let intercept = my - slope*mx
        let errors = zip(dx,dy).map { $1 - slope*$0 }
        let varianceResidual = LinearRegression.dot(errors,errors)/(n-1)
        let u = varianceResidual/(ratio+slope*slope), e = ratio*u
        let trueVariance = xy == 0 ? xx-u : xy/slope
        guard trueVariance > 0 else { throw Statistics.rangeError }
        let ww = (n-1)/(n-2)*varianceResidual
        let varB = (xx*ww - slope*slope*u*u)/((n-1)*trueVariance*trueVariance)
        let seB = sqrt(varB), seA = sqrt(ww/n+mx*mx*varB)
        let critical = -Statistics.normalQuantile((100-confidence)/200)
        let lsSlope = xy/xx, lsIntercept = my-lsSlope*mx
        let predictionSD = sqrt(max(0, yy-lsSlope*xy))
        guard [intercept,slope,u,e,seA,seB,critical,lsSlope,lsIntercept,predictionSD].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let selected = options.intersection(resultOptions)
        let display = selected.isEmpty ? resultOptions.subtracting(["RFITRESID"]) : selected
        var tables = [MinitabProjectTable]()
        func add(_ title: String, _ headers: [String], _ rows: [[Cell]]) {
            tables.append(.init(section: nil,title: title,headers: headers,rows: rows))
        }
        if display.contains("REVARRATIO") {
            add("Метод", ["Параметр", "Значение"], [[.text("Отношение дисперсий ошибок (Y/X)"), .number(ratio)]])
        }
        if display.contains("REQUATION") {
            let equation = response.name + " = " + Cell.number(intercept).text + (slope < 0 ? " − " : " + ") + Cell.number(abs(slope)).text + " × " + predictor.name
            add("Уравнение регрессии", ["Модель"], [[.text(equation)]])
        }
        if display.contains("RCOEFFICIENT") {
            let values = try [("Константа",intercept,seA), (predictor.name,slope,seB)].map { name, b, se -> [Cell] in
                guard (b-critical*se).isFinite, (b+critical*se).isFinite else { throw Statistics.rangeError }
                let z = b/se
                let p: Cell = z.isNaN ? .missing : .number(erfc(abs(z)/sqrt(2)))
                return [.text(name), .number(b), .number(se), .number(b-critical*se), .number(b+critical*se),
                        z.isFinite ? .number(z) : .missing, p]
            }
            add("Коэффициенты", ["Член модели","Оценка","SE","Нижняя граница, \(Cell.number(confidence).text)%","Верхняя граница, \(Cell.number(confidence).text)%","Z","P"], values)
        }
        if display.contains("RVARCOMP") { add("Дисперсии ошибок", ["Переменная","Дисперсия"], [[.text(response.name),.number(e)],[.text(predictor.name),.number(u)]]) }
        var storage = ["SCOEFFICIENT": [Cell.number(intercept),.number(slope)], "SVARIANCE": [.number(u),.number(e)]]
        let wantsGraphs = !plots.isEmpty || !variables.isEmpty
        let residualKeys = ["SXFIT","SYFIT","SRESIDUALS","SSRESIDUALS"]
        var residualColumns = Dictionary(uniqueKeysWithValues: residualKeys.filter { options.contains($0) || wantsGraphs }.map {
            ($0, Array(repeating: Cell.missing, count: sheet.rowCount))
        })
        var detail = [[Cell]](), points = [[Cell]]()
        let sd = sqrt(varianceResidual)
        for (i,r) in rows.enumerated() {
            if i.isMultiple(of: 256) { try cancellation() }
            let xf = x[i] + slope/(slope*slope+ratio)*errors[i]
            let yf = my + slope*(xf-mx)
            let standard = sd > 0 ? Cell.number(errors[i]/sd) : .missing
            guard xf.isFinite, yf.isFinite else { throw Statistics.rangeError }
            residualColumns["SXFIT"]?[r] = .number(xf)
            residualColumns["SYFIT"]?[r] = .number(yf)
            residualColumns["SRESIDUALS"]?[r] = .number(errors[i])
            residualColumns["SSRESIDUALS"]?[r] = standard
            if display.contains("RFITRESID") {
                detail.append([.number(Double(r+1)),.number(xf),.number(yf),.number(errors[i]),standard])
            }
            if options.contains("GFLINE") || options.contains("LSFIT") {
                var point = [Cell.number(x[i]),.number(y[i]),.number(my+slope*dx[i])]
                if options.contains("LSFIT") { point.append(.number(my+lsSlope*dx[i])) }
                points.append(point)
            }
        }
        storage.merge(residualColumns) { _,new in new }
        if !detail.isEmpty { add("Подогнанные значения и остатки", ["Строка","X расч.","Y расч.","Остаток","Станд. остаток"], detail) }
        if !points.isEmpty {
            let labels = [predictor.name,response.name,"Ортогональная регрессия"] + (options.contains("LSFIT") ? ["Метод наименьших квадратов"] : [])
            tables.append(.init(section: plotSection,title:"Линия регрессии",headers:labels,rows:points))
        }
        if !predictions.isEmpty {
            let values = try predictions.map { cell -> [Cell] in
                guard let value = cell.number else { return [.missing,.missing,.missing] }
                let prediction = my + lsSlope*(value-mx)
                guard prediction.isFinite else { throw Statistics.rangeError }
                return [cell,.number(prediction),.number(predictionSD)]
            }
            add("Прогноз", [predictor.name,response.name,"Станд. отклонение ошибки прогноза"], values)
            storage["SPREDICT"] = values.map { $0[1] }; storage["SSTDEV"] = values.map { $0[2] }
        }
        var run = AnalysisRun(title:title,worksheet:sheet.name,worksheetID:sheet.id,worksheetRevision:sheet.dataRevision,
                              inputs:[response.name,predictor.name],metrics:[])
        run.minitabTables = tables
        run.minitabSourceColumns = [response.id,predictor.id]
        if wantsGraphs, let fits = residualColumns["SXFIT"], let residuals = residualColumns[standardized ? "SSRESIDUALS" : "SRESIDUALS"] {
            try BalancedANOVA.addResiduals(fits: fits.map(\.number), residuals: residuals.map(\.number), to: &run, plots: plots, variables: variables)
        }
        return (run,storage)
    }
}
