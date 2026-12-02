import Foundation

public enum GeneralMANOVA {
    static let storedSeries = ["FITS", "RESIDUALS", "SRESIDUALS", "TRESIDUALS", "HI", "COOKD", "DFITS", "COEFFICIENTS"]
    public static let title = "Общий многомерный дисперсионный анализ"

    static func analyze(_ responses: [Column], factors: [Column], model: ExpandedGage.Model, covariates: Set<String>,
                        weights: Column?, selected: [Int], denominator: Int?, options: Set<String>,
                        balancedDenominators: [Int: Int]? = nil, sheet: Worksheet, cancellation: () throws -> Void) throws -> (run: AnalysisRun, stored: [String: [Column]]) {
        let ids = Set(factors.map(\.id))
        guard responses.allSatisfy({ $0.kind == .numeric && !ids.contains($0.id) }),
              covariates.isSubset(of: ids), factors.allSatisfy({ !covariates.contains($0.id) || $0.kind == .numeric }),
              weights == nil || weights?.kind == .numeric else { throw SigmaError.invalid("Проверьте отклики, ковариаты и столбец весов MANOVA.") }
        let columns = responses + factors + [weights].compactMap { $0 }
        let rowCount = columns.map { $0.values.count }.min() ?? 0
        var rows = [Int](), roots = [Double]()
        for row in 0..<rowCount {
            if row.isMultiple(of: 512) { try cancellation() }
            guard columns.allSatisfy({ $0.values[row] != .missing }) else { continue }
            let w = weights?.values[row].number ?? 1
            guard w.isFinite && w >= 0 else { throw SigmaError.invalid("Веса должны быть конечными и неотрицательными.") }
            if w > 0 { rows.append(row); roots.append(sqrt(w)) }
        }
        guard rows.count > 1 else { throw SigmaError.invalid("Недостаточно совместных наблюдений для MANOVA.") }
        let predictors = try LinearRegression.modelPredictors(factors, rows: rows, factors: factors.map { !covariates.contains($0.id) },
            nesting: model.nesting, factorCoding: .effects, cancellation: cancellation)
        let design = try RegressionDesign(predictors: predictors, terms: [], limit: min(rows.count-1, WorkbookReading.maxCells / rows.count),
            limitError: .invalid("Слишком много коэффициентов для числа наблюдений."), explicitTerms: model.terms)
        var x = design.names.map { _ in [Double]() }
        for (i,row) in rows.enumerated() {
            if i.isMultiple(of: 512) { try cancellation() }
            let values = try design.row(design.encode(factors.map { $0.values[row] }))
            for j in values.indices { x[j].append(roots[i] * values[j]) }
        }
        let y = try responses.map { column in
            let raw = try rows.map { row -> Double in
                guard let v = column.values[row].number, v.isFinite else { throw Statistics.rangeError }
                return v
            }
            let center = try Statistics.center(raw)
            return zip(raw,roots).map { ($0.0 - center) * $0.1 }
        }
        func extend(_ basis: inout [[Double]], _ indices: [Int]) throws -> ArraySlice<[Double]> {
            try ExpandedGageANOVA.extend(&basis, with: indices, matrix: x, cancellation: cancellation)
        }
        func cross(_ vectors: [[Double]]) -> MixedMatrix {
            var matrix = MixedMatrix(rows: vectors.count, columns: vectors.count)
            for i in vectors.indices {
                for j in 0...i {
                    matrix[i,j] = LinearRegression.dot(vectors[i],vectors[j])
                    matrix[j,i] = matrix[i,j]
                }
            }
            return matrix
        }
        func hypothesis(_ directions: ArraySlice<[Double]>) -> MixedMatrix {
            cross(y.map { response in directions.map { LinearRegression.dot($0,response) } })
        }
        var full = [[Double]](), seq = [MixedMatrix](), dfs = [Int]()
        _ = try extend(&full, [0])
        for group in design.groups {
            let directions = try extend(&full, Array(group.range))
            guard directions.count == group.range.count else { throw SigmaError.invalid("Члены модели MANOVA линейно зависимы.") }
            if denominator != nil || balancedDenominators != nil { seq.append(hypothesis(directions)) }
            dfs.append(directions.count)
        }
        let errorDF = rows.count - full.count
        let residuals = try y.map { response in
            var r = response
            for direction in full {
                try cancellation()
                let c = LinearRegression.dot(direction,response)
                for i in r.indices { r[i] -= c * direction[i] }
            }
            return r
        }
        let residualError = cross(residuals)
        let p = responses.count
        func whiten(_ error: MixedMatrix, df: Int) throws -> MixedMatrix {
            let scales = (0..<p).map { sqrt(error[$0,$0]) }
            guard scales.allSatisfy({ $0.isFinite && $0 > 0 }) else { throw SigmaError.invalid("Нулевая остаточная дисперсия отклика.") }
            var correlation = error
            for i in 0..<p {
                for j in 0..<p { correlation[i,j] = error[i,j] / scales[i] / scales[j] }
            }
            guard df >= p, let spectral = correlation.spectralDecomposition(), let maximum = spectral.values.last,
                  spectral.values.allSatisfy({ $0 > maximum * Double(p) * Double.ulpOfOne }) else {
                throw SigmaError.invalid("Матрица ошибок вырождена. Проверьте независимость откликов и степени свободы.")
            }
            var whitener = spectral.vectors
            for j in 0..<p {
                for i in 0..<p { whitener[i,j] /= sqrt(spectral.values[j]) * scales[i] }
            }
            return whitener
        }
        var whiteners = [Int: MixedMatrix]()
        let names = responses.map(\.name)
        var tables = [MinitabProjectTable]()
        func matrixTable(_ title: String, _ matrix: MixedMatrix) {
            tables.append(.init(section: nil, title: title, headers: ["Отклик"] + names,
                rows: names.indices.map { i in [.text(names[i])] + names.indices.map { .number(matrix[i,$0]) } }))
        }
        let targets = selected.isEmpty ? Array(design.groups.indices) : selected
        var univariate = names.map { _ in [[Cell]]() }
        let showUnivariate = !options.contains("NOUNIVARIATE")
        for term in design.groups.indices where showUnivariate || targets.contains(term) {
            try cancellation()
            let group = design.groups[term]
            var adjusted: MixedMatrix?
            if showUnivariate || (denominator == nil && balancedDenominators == nil) {
                var reduced = [[Double]]()
                _ = try extend(&reduced, x.indices.filter { !group.range.contains($0) })
                adjusted = hypothesis(try extend(&reduced, Array(group.range)))
            }
            if showUnivariate, let adjusted {
                for i in names.indices {
                    let ms = adjusted[i,i] / Double(dfs[term])
                    let mse = residualError[i,i] / Double(errorDF)
                    let ratio = ms / mse
                    let prob: Cell = ratio.isFinite ? .number(try Statistics.fSurvival(ratio, numeratorDF: Double(dfs[term]), denominatorDF: Double(errorDF))) : .missing
                    univariate[i].append([.text(group.name), .number(Double(dfs[term])), .number(adjusted[i,i]), .number(ms),
                                          ratio.isFinite ? .number(ratio) : .missing, prob])
                }
            }
            guard targets.contains(term) else { continue }
            let errorIndex: Int
            if let denominator { errorIndex = denominator }
            else if let balancedDenominators {
                guard let exact = balancedDenominators[term] else {
                    tables.append(.init(section: nil, title: "Критерии MANOVA для " + group.name, headers: ["Результат"],
                                        rows: [[.text("Нет точного знаменателя. Задайте член ошибки в подкоманде MANOVA.")]]))
                    continue
                }
                errorIndex = exact
            } else { errorIndex = design.groups.count }
            let usesResidual = errorIndex == design.groups.count
            let error = usesResidual ? residualError : seq[errorIndex]
            let eDF = usesResidual ? errorDF : dfs[errorIndex]
            let firstUse = whiteners[errorIndex] == nil
            let whitener = try whiteners[errorIndex] ?? whiten(error, df: eDF)
            whiteners[errorIndex] = whitener
            let h: MixedMatrix
            if denominator != nil || balancedDenominators != nil { h = seq[term] }
            else if let adjusted { h = adjusted }
            else { throw Statistics.rangeError }
            let symmetric = whitener.multiply(h, transpose: true).multiply(whitener)
            guard let spectrum = symmetric.spectralDecomposition(), spectrum.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            let eigen = spectrum.values.reversed().map { max(0,$0) }
            let q = Double(dfs[term]), v = Double(eDF), k = Double(p), s = min(k,q)
            let m = (abs(k-q)-1)/2, n = (v-k-1)/2
            let logLambda = -eigen.reduce(0) { $0 + log1p($1) }
            let lawley = eigen.reduce(0,+), pillai = eigen.reduce(0) { $0+$1/(1+$1) }
            let scale = k*k+q*q > 5 ? sqrt((pow(k*q,2)-4)/(k*k+q*q-5)) : 1
            let num = s*(2*m+s+1), dw = scale*(v-(k-q+1)/2)-(k*q-2)/2
            let dl = 2*(s*n+1), dp = s*(2*n+s+1)
            func row(_ name: String, _ value: Double, _ statistic: Double, _ d1: Double, _ d2: Double) throws -> [Cell] {
                guard value.isFinite else { throw Statistics.rangeError }
                guard d1 > 0, d2 > 0, statistic >= 0 else { return [.text(name),.number(value),.missing,.missing,.missing,.missing] }
                let prob = statistic.isFinite ? try Statistics.fSurvival(statistic,numeratorDF:d1,denominatorDF:d2) : 0
                return [.text(name),.number(value),statistic.isFinite ? .number(statistic) : .missing,.number(d1),.number(d2),.number(prob)]
            }
            let tests = try [row("Уилкс", exp(logLambda), expm1(-logLambda/scale)*dw/(k*q), k*q,dw),
                             row("Лоули — Хотеллинг", lawley, lawley*dl/(s*num), num,dl),
                             row("Пиллай", pillai, pillai/(s-pillai)*dp/num, num,dp),
                             [.text("Рой"),.number(eigen[0]),.missing,.missing,.missing,.missing]]
            tables.append(.init(section:nil,title:"Критерии MANOVA для " + group.name,headers:["Критерий","Статистика","F","DF числителя","DF знаменателя","P"],rows:tests))
            if options.contains("SSCP") { matrixTable("Матрица H для " + group.name,h) }
            if options.contains("EIGEN") {
                let vectors = whitener.multiply(spectrum.vectors)
                let eigenRows = (0..<p).reversed().map { j -> [Cell] in
                    [.number(max(0,spectrum.values[j]))] + (0..<p).map { .number(vectors[$0,j]) }
                }
                tables.append(.init(section:nil,title:"Собственные значения и векторы для " + group.name,headers:["Собственное значение"]+names,rows:eigenRows))
            }
            if firstUse && options.contains("SSCP") {
                let label = usesResidual ? "Матрица ошибок E" : "Матрица ошибок E для " + design.groups[errorIndex].name
                matrixTable(label, error)
            }
        }
        if options.contains("PARTIAL") {
            var partial = residualError
            for i in 0..<p { for j in 0..<p {
                guard residualError[i,i] > 0 && residualError[j,j] > 0 else { throw SigmaError.invalid("Нулевая остаточная дисперсия отклика.") }
                partial[i,j] = residualError[i,j] / sqrt(residualError[i,i]) / sqrt(residualError[j,j])
            }}
            matrixTable("Частные корреляции",partial)
        }
        if showUnivariate {
            for i in names.indices {
                univariate[i].append([.text("Ошибка"), .number(Double(errorDF)), .number(residualError[i,i]),
                                      .number(residualError[i,i] / Double(errorDF)), .missing, .missing])
                tables.append(.init(section: nil, title: "Дисперсионный анализ для " + names[i],
                                    headers: ["Источник", "DF", "SS", "MS", "F", "P"], rows: univariate[i]))
            }
        }
        var run = AnalysisRun(title:balancedDenominators == nil ? title : "Сбалансированный многомерный дисперсионный анализ",worksheet:sheet.name,worksheetID:sheet.id,worksheetRevision:sheet.dataRevision,inputs:columns.map(\.name),metrics:[])
        run.minitabTables = tables
        run.minitabSourceColumns = columns.map(\.id)
        var stored = [String: [Column]]()
        if options.contains("XMATRIX") {
            stored["XMATRIX"] = x.enumerated().map { j, column in
                Column(id: "C\(j+1)", name: design.names[j], kind: .numeric, values: zip(column, roots).map { .number($0 / $1) })
            }
        }
        let requested = options.intersection(storedSeries)
        if !requested.isEmpty {
            let count = requested.subtracting(["HI"]).count * p + (requested.contains("HI") ? 1 : 0)
            guard count <= 2048, sheet.rowCount <= WorkbookReading.maxCells / count else { throw Statistics.rangeError }
            let leverage = rows.indices.map { i in min(1, full.reduce(0.0) { $0 + $1[i]*$1[i] }) }
            for key in storedSeries where requested.contains(key) {
                let indices = key == "HI" ? 0..<1 : 0..<p
                stored[key] = try indices.map { j in
                    let response = responses[j]
                    if key == "COEFFICIENTS" {
                        let raw = rows.map { response.values[$0].number! }
                        var coefficients = try LinearRegression.qr(x, rhs: y[j], cancellation: cancellation).coefficients
                        coefficients[0] += try Statistics.center(raw)
                        return Column(id: key, name: key + " " + response.name, kind: .numeric, values: coefficients.map(Cell.number))
                    }
                    var values = [Cell](repeating: .missing, count: sheet.rowCount)
                    let sd = sqrt(residualError[j,j] / Double(errorDF))
                    for (i,row) in rows.enumerated() {
                        if i.isMultiple(of: 512) { try cancellation() }
                        let h = leverage[i], remainder = 1-h
                        let residual = residuals[j][i] / roots[i]
                        let value: Double
                        switch key {
                        case "FITS": value = response.values[row].number! - residual
                        case "RESIDUALS": value = residual
                        case "HI": value = h
                        default:
                            guard remainder > 1e-12, sd > 0 else { continue }
                            let standardized = residuals[j][i] / (sd * sqrt(remainder))
                            if key == "SRESIDUALS" { value = standardized }
                            else if key == "COOKD" { value = standardized * standardized * h / (Double(full.count) * remainder) }
                            else {
                                let remaining = Double(errorDF) - standardized * standardized
                                guard remaining > 0, errorDF > 1 else { continue }
                                let deleted = standardized * sqrt(Double(errorDF - 1) / remaining)
                                value = key == "DFITS" ? deleted * sqrt(h / remainder) : deleted
                            }
                        }
                        if value.isFinite { values[row] = .number(value) }
                    }
                    return Column(id: key, name: key == "HI" ? key : key + " " + response.name, kind: .numeric, values: values)
                }
            }
        }
        return (run, stored)
    }
}
