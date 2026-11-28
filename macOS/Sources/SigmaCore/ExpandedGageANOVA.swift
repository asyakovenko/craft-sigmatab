import Accelerate
import Foundation

// Type III quadratic forms determine both the adjusted sums of squares and their expected mean squares.
enum ExpandedGageANOVA {
    struct Fit {
        let rows: [ExpandedGage.ANOVARow]
        let reducedTerms: [RegressionTerm]
        let effects: [Double]
        let repeatability: Double
    }

    static func fit(response: [Double], data: [[Cell]], predictors: [RegressionPredictor], terms: [RegressionTerm],
                    fixed: Set<String>, alpha: Double, cancellation: () throws -> Void) throws -> (full: Fit, final: Fit) {
        let n = response.count
        let center = try Statistics.center(response)
        let y = response.map { $0 - center }
        let total = dot(y, y)
        guard total.isFinite else { throw Statistics.rangeError }
        let all = try RegressionDesign(predictors: predictors, terms: [], limit: min(n, WorkbookReading.maxCells / n),
                                       limitError: .invalid("В модели слишком много коэффициентов для числа наблюдений."),
                                       explicitTerms: terms)
        var matrix = all.names.map { _ in [Double]() }
        for column in matrix.indices { matrix[column].reserveCapacity(n) }
        for (index, observation) in data.enumerated() {
            if index.isMultiple(of: 128) { try cancellation() }
            let row = try all.row(all.encode(observation))
            for column in row.indices { matrix[column].append(row[column]) }
        }
        var active = Array(terms.indices)
        let termFactors = terms.map { Set($0.predictorIDs) }
        let fixedTerms = all.groups.map { group in
            group.predictors.allSatisfy { fixed.contains(predictors[$0].id) && all.ancestors[$0].isEmpty }
        }
        let incidence = all.groups.map { group -> Incidence in
            var columns = Set(group.predictors)
            for factor in group.predictors { columns.formUnion(all.ancestors[factor]) }
            let keys = columns.sorted()
            var codes: [[Cell]: Int] = [:]
            let levels = data.map { observation -> Int in
                let key = keys.map { observation[$0] }
                if let code = codes[key] { return code }
                let code = codes.count
                codes[key] = code
                return code
            }
            return Incidence(levels: levels, count: codes.count)
        }
        func assess(_ active: [Int]) throws -> Fit {
            var basis = [[Double]]()
            _ = try extend(&basis, with: [0], matrix: matrix, cancellation: cancellation)
            var sequential: [Double] = []
            for index in active {
                let new = try extend(&basis, with: all.groups[index].range, matrix: matrix, cancellation: cancellation)
                sequential.append(sumSquares(new, y: y))
            }
            let errorDF = n - basis.count
            guard errorDF > 0 else { throw SigmaError.invalid("Модель должна оставлять степени свободы для повторяемости.") }
            var residual = y
            for vector in basis { subtract(dot(vector, y), times: vector, from: &residual) }
            let residualSS = dot(residual, residual)
            let mse = residualSS / Double(errorDF)
            guard mse.isFinite else { throw Statistics.rangeError }

            let random = active.filter { !fixedTerms[$0] }
            var levels: [Test] = []
            for (position, index) in active.enumerated() {
                try cancellation()
                var others = [[Double]]()
                _ = try extend(&others, with: [0], matrix: matrix, cancellation: cancellation)
                for other in active where other != index {
                    _ = try extend(&others, with: all.groups[other].range, matrix: matrix, cancellation: cancellation)
                }
                let difference = try extend(&others, with: all.groups[index].range, matrix: matrix, cancellation: cancellation)
                let df = difference.count
                let adjusted = sumSquares(difference, y: y)
                let weights = random.map { term -> Double in
                    guard df > 0 else { return 0 }
                    return incidence[term].trace(in: difference) / Double(df)
                }
                levels.append(Test(index: index, df: df, sequential: sequential[position], adjusted: adjusted, weights: weights))
            }
            let randomTests = levels.filter { !fixedTerms[$0.index] }
            let momentMatrix = randomTests.map(\.weights)
            let mom = try solve(momentMatrix, rhs: randomTests.map { ($0.meanSquare ?? mse) - mse }, cancellation: cancellation)
            guard let mom else {
                throw SigmaError.invalid("Компоненты дисперсии неразличимы в этой модели. Проверьте план и зависимые члены.")
            }
            let indices = active.flatMap { all.groups[$0].range }
            let coefficients: [Int: Double]
            if active.contains(where: { fixedTerms[$0] }), basis.count == indices.count + 1 {
                let order = [0] + indices
                let fit = try LinearRegression.qr(order.map { matrix[$0] }, rhs: y, cancellation: cancellation)
                coefficients = Dictionary(uniqueKeysWithValues: zip(order, fit.coefficients))
            } else { coefficients = [:] }

            var effects: [Double] = []
            var rows: [ExpandedGage.ANOVARow] = []
            for test in levels {
                let index = test.index
                let isFixed = fixedTerms[index]
                let component: Double
                if let position = random.firstIndex(of: index) { component = max(0, mom[position]) }
                else {
                    guard test.df == all.groups[index].range.count, !coefficients.isEmpty else {
                        throw SigmaError.invalid("Фиксированный эффект «\(all.groups[index].name)» неразличим в этой модели.")
                    }
                    component = try fixedVariance(all.groups[index], design: all, coefficients: coefficients, cancellation: cancellation)
                }
                effects.append(component)
                let inference = try fTest(test, random: randomTests, residual: (mse, errorDF), cancellation: cancellation)
                rows.append(ExpandedGage.ANOVARow(source: all.groups[index].name, df: test.df,
                                                  sequentialSS: test.sequential, adjustedSS: test.adjusted,
                                                  f: inference?.f, p: inference?.p, denominatorDF: inference?.df,
                                                  approximate: inference?.approximate ?? false, fixed: isFixed))
            }
            rows += [
                ExpandedGage.ANOVARow(source: "Повторяемость", df: errorDF, sequentialSS: residualSS, adjustedSS: residualSS,
                                     f: nil, p: nil, denominatorDF: nil, approximate: false, fixed: false),
                ExpandedGage.ANOVARow(source: "Всего", df: n - 1, sequentialSS: total, adjustedSS: nil,
                                     f: nil, p: nil, denominatorDF: nil, approximate: false, fixed: false)
            ]
            return Fit(rows: rows, reducedTerms: active.map { terms[$0] }, effects: effects, repeatability: mse)
        }

        let full = try assess(active)
        var selected = full
        while true {
            let removable = active.enumerated().compactMap { position, index -> Int? in
                guard termFactors[index].count > 1, let p = selected.rows[position].p, p >= alpha,
                      !active.contains(where: { termFactors[index].isStrictSubset(of: termFactors[$0]) }) else { return nil }
                return index
            }
            if removable.isEmpty { return (full, selected) }
            let removing = Set(removable)
            active.removeAll { removing.contains($0) }
            selected = try assess(active)
        }
    }

    private struct Incidence {
        let levels: [Int]
        let count: Int

        func trace(in basis: ArraySlice<[Double]>) -> Double {
            var total = 0.0
            for vector in basis {
                var sums = Array(repeating: 0.0, count: count)
                for row in levels.indices { sums[levels[row]] += vector[row] }
                total += ExpandedGageANOVA.dot(sums, sums)
            }
            return total
        }
    }

    private struct Test {
        let index: Int
        let df: Int
        let sequential: Double
        let adjusted: Double
        let weights: [Double]
        var meanSquare: Double? { df > 0 ? adjusted / Double(df) : nil }
    }

    private static func fTest(_ test: Test, random: [Test], residual: (ms: Double, df: Int), cancellation: () throws -> Void)
        throws -> (f: Double?, p: Double, df: Double, approximate: Bool)? {
        guard let ms = test.meanSquare else { return nil }
        let keep = random.indices.filter { random[$0].index != test.index }
        let matrix = keep.map { column in keep.map { row in random[row].weights[column] } }
        let right = keep.map { test.weights[$0] }
        guard let combination = try solve(matrix, rhs: right, cancellation: cancellation) else { return nil }
        let weights = combination + [1 - combination.reduce(0, +)]
        let means = keep.map { random[$0].meanSquare ?? 0 } + [residual.ms]
        let dfs = keep.map { Double(random[$0].df) } + [Double(residual.df)]
        let denominator = dot(weights, means)
        let effective = weights.indices.filter { abs(weights[$0]) > 1e-9 }
        let approximate = effective.count != 1
        let df: Double
        if !approximate, let index = effective.first { df = dfs[index] }
        else {
            guard denominator > 0 else { return nil }
            let satterthwaite = effective.reduce(0.0) { $0 + pow(weights[$1] * (means[$1] / denominator), 2) / dfs[$1] }
            df = 1 / satterthwaite
        }
        guard df.isFinite, df > 0 else { return nil }
        if denominator == 0, ms > 0 { return (nil, 0, df, approximate) }
        guard denominator > 0 else { return nil }
        let f = ms / denominator
        if !f.isFinite { return (nil, 0, df, approximate) }
        return (f, try Statistics.fSurvival(f, numeratorDF: Double(test.df), denominatorDF: df), df, approximate)
    }

    private static func fixedVariance(_ group: RegressionDesign.Group, design: RegressionDesign, coefficients: [Int: Double],
                                      cancellation: () throws -> Void) throws -> Double {
        let beta = group.range.map { coefficients[$0] ?? 0 }
        let factors = group.predictors.map { design.predictors[$0] }
        let levels = try factors.map { factor in try factor.levels.map { try factor.encode($0) } }
        var count = 0, total = 0.0
        func variance(at level: Int, values: [[Double]]) throws {
            if level == levels.count {
                if count.isMultiple(of: 256) { try cancellation() }
                let effect = zip(beta, group.offsets).reduce(0.0) { sum, coefficient in
                    sum + coefficient.0 * coefficient.1.indices.reduce(1.0) { $0 * values[$1][coefficient.1[$1]] }
                }
                count += 1
                total += effect * effect
                return
            }
            for contrasts in levels[level] { try variance(at: level + 1, values: values + [contrasts]) }
        }
        try variance(at: 0, values: [])
        return total / Double(count)
    }

    private static func extend(_ basis: inout [[Double]], with columns: some Collection<Int>, matrix: [[Double]],
                               cancellation: () throws -> Void) throws -> ArraySlice<[Double]> {
        let start = basis.count
        for column in columns {
            try cancellation()
            var vector = matrix[column]
            let scale = sqrt(dot(vector, vector))
            if scale == 0 { continue }
            for _ in 0..<2 {
                for direction in basis { subtract(dot(direction, vector), times: direction, from: &vector) }
            }
            let norm = sqrt(dot(vector, vector))
            guard norm > 1e-10 * scale else { continue }
            basis.append(vector.map { $0 / norm })
        }
        return basis[start...]
    }

    private static func sumSquares(_ basis: ArraySlice<[Double]>, y: [Double]) -> Double {
        basis.reduce(0.0) { sum, vector in
            let contrast = dot(vector, y)
            return sum + contrast * contrast
        }
    }

    private static func solve(_ matrix: [[Double]], rhs: [Double], cancellation: () throws -> Void) throws -> [Double]? {
        if matrix.isEmpty { return [] }
        let columns = matrix.indices.map { column in matrix.map { $0[column] } }
        let result = try LinearRegression.qrFactor(columns, rhs: rhs, cancellation: cancellation)
        guard result.rank == rhs.count else { return nil }
        var values = result.rhs
        for row in values.indices.reversed() {
            for column in (row + 1)..<values.count { values[row] -= result.columns[column][row] * values[column] }
            values[row] /= result.columns[row][row]
        }
        return values.allSatisfy(\.isFinite) ? values : nil
    }

    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        cblas_ddot(Int32(a.count), a, 1, b, 1)
    }

    private static func subtract(_ value: Double, times source: [Double], from target: inout [Double]) {
        cblas_daxpy(Int32(source.count), -value, source, 1, &target, 1)
    }
}
