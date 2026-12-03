import Foundation

public enum NonlinearRegression {
    public static let title = "Нелинейная регрессия"
    public static let curveSection = "NLINEAR · Подобранная кривая"

    struct Solution {
        var parameters: [Double]
        var initial: [Double]
        var fitted: [Double]
        var covariance: MixedMatrix
        var iterations: [[Double]]
        var sse: Double
        var df: Int
    }

    static func profileInterval(_ solution: Solution, parameter: Int, standardError: Double, critical: Double,
                                y: [Double], weights: [Double], locked: Set<Int>, maximum: Int, tolerance: Double,
                                marquardt: Bool, cancellation: () throws -> Void,
                                model: @escaping ([Double], () throws -> Void) throws -> [Double]?) throws -> [Cell] {
        let center = solution.parameters[parameter]
        let target = solution.sse * (1 + critical*critical / Double(solution.df))
        if standardError == 0 { return [.number(center),.number(center)] }
        let fixed = locked.union([parameter])
        func profile(_ value: Double) throws -> Double? {
            try cancellation()
            var b = solution.parameters
            b[parameter] = value
            if fixed.count == b.count {
                guard let fitted = try model(b,cancellation) else { return nil }
                return y.indices.reduce(0) { $0 + weights[$1]*pow(y[$1]-fitted[$1],2) }
            }
            do {
                return try fit(y:y,weights:weights,starts:b.map { [$0] },locked:fixed,maximum:maximum,tolerance:tolerance,
                               marquardt:marquardt,cancellation:cancellation,model:model).sse
            } catch is SigmaError { return nil }
        }
        return try [-1.0,1.0].map { side in
            var inside = center, outside = center + side * critical * standardError
            for _ in 0..<32 {
                guard outside.isFinite, let sse = try profile(outside) else { return .missing }
                if sse >= target {
                    for _ in 0..<32 {
                        let middle = (inside+outside)/2
                        guard let ss = try profile(middle) else { return .missing }
                        if ss < target { inside = middle } else { outside = middle }
                    }
                    return .number((inside+outside)/2)
                }
                inside = outside
                outside = center + 2*(outside-center)
            }
            return .missing
        }
    }

    static func fit(y: [Double], weights: [Double], starts: [[Double]], locked: Set<Int>, maximum: Int,
                    tolerance: Double, marquardt: Bool, cancellation: () throws -> Void,
                    model: @escaping ([Double], () throws -> Void) throws -> [Double]?) throws -> Solution {
        let free = starts.indices.filter { !locked.contains($0) }, n = y.count
        guard !free.isEmpty, n > free.count, n <= WorkbookReading.maxCells / free.count,
              weights.count == n, maximum > 0, tolerance.isFinite, tolerance > 0 else {
            throw SigmaError.invalid("Проверьте число наблюдений, свободных параметров и настройки сходимости.")
        }
        let roots = weights.map { sqrt($0) }
        let numericalFloor = y.indices.reduce(0.0) { hypot($0, y[$1]*roots[$1]) } * (8 * Double.ulpOfOne)
        func residual(_ fitted: [Double]) -> [Double] { y.indices.map { (y[$0]-fitted[$0])*roots[$0] } }
        var combinations = 1
        for (j,values) in starts.enumerated() {
            let count = locked.contains(j) ? 1 : values.count
            guard count > 0, combinations <= WorkbookReading.maxCells / count else { throw Statistics.rangeError }
            combinations *= count
        }
        var sse = Double.infinity, b = [Double](), fitted = [Double]()
        for i in 0..<combinations {
            try cancellation()
            var offset = i
            let candidate = starts.enumerated().map { j,values in
                let width = locked.contains(j) ? 1 : values.count
                let index = offset % width
                offset /= width
                return values[index]
            }
            if let f = try model(candidate,cancellation) {
                let e = residual(f), ss = LinearRegression.dot(e,e)
                if ss < sse { sse = ss; b = candidate; fitted = f }
            }
        }
        guard !b.isEmpty else { throw SigmaError.invalid("Функция не определена при заданных начальных значениях.") }
        let initial = b, df = n-free.count
        var history = [[sse] + b], damping = 0.001
        var finalIncrementApplied = false
        let singular = SigmaError.invalid("Параметры нелинейной модели не определяются независимо. Проверьте функцию и начальные значения.")
        for iteration in 0...maximum {
            try cancellation()
            var jac = MixedMatrix(rows:n,columns:free.count), scales = [Double]()
            for (col,j) in free.enumerated() {
                let magnitude = max(abs(b[j]),abs(initial[j]))
                let h = (magnitude == 0 ? 1 : magnitude) * 1e-6
                var plus = b, minus = b
                plus[j] += h; minus[j] -= h
                let upper = try model(plus,cancellation), lower = try model(minus,cancellation)
                guard upper != nil || lower != nil else { throw singular }
                var norm = 0.0
                for i in y.indices {
                    let d = ((upper ?? fitted)[i] - (lower ?? fitted)[i]) / (upper != nil && lower != nil ? 2*h : h) * roots[i]
                    jac[i,col] = d
                    norm = hypot(norm,d)
                }
                guard norm.isFinite, norm > 0 else { throw singular }
                scales.append(norm)
                for i in y.indices { jac[i,col] /= norm }
            }
            let gram = jac.multiply(jac,transpose:true)
            let rhs = jac.multiply(.init(column:residual(fitted)),transpose:true).values
            if let step = gram.solve(rhs) {
                let projection = max(0,LinearRegression.dot(rhs,step))
                let converged = sqrt(projection) <= tolerance * sqrt(max(0,sse-projection))
                if finalIncrementApplied || sqrt(sse) <= numericalFloor || converged {
                    // Apply a decreasing terminal Gauss increment before reporting the estimates.
                    // Recompute the Jacobian at that point for the standard errors and intervals.
                    if converged && !finalIncrementApplied && !marquardt && iteration < maximum && sqrt(sse) > numericalFloor {
                        var candidate = b
                        for (k,j) in free.enumerated() { candidate[j] += step[k] / scales[k] }
                        if let f = try model(candidate,cancellation) {
                            let e = residual(f), ss = LinearRegression.dot(e,e)
                            if ss < sse {
                                b = candidate; fitted = f; sse = ss
                                history.append([ss] + b)
                                finalIncrementApplied = true
                                continue
                            }
                        }
                    }
                    guard var covariance = gram.inversePositiveDefinite(relativePivotTolerance:1e-10)?.matrix else { throw singular }
                    for j in free.indices { for k in free.indices {
                        covariance[j,k] *= sse / Double(df) / scales[j] / scales[k]
                    } }
                    return Solution(parameters:b,initial:initial,fitted:fitted,covariance:covariance,iterations:history,sse:sse,df:df)
                }
            }
            guard iteration < maximum else { break }
            var accepted = false, fraction = 1.0
            for _ in 0..<45 {
                try cancellation()
                var normal = gram
                if marquardt { for j in free.indices { normal[j,j] += damping } }
                guard let step = normal.solve(rhs) else { throw singular }
                var candidate = b
                for (k,j) in free.enumerated() { candidate[j] += fraction * step[k] / scales[k] }
                if let f = try model(candidate,cancellation) {
                    let e = residual(f), ss = LinearRegression.dot(e,e)
                    if ss < sse {
                        b = candidate; fitted = f; sse = ss
                        guard history.count < WorkbookReading.maxCells / (b.count+1) else { throw Statistics.rangeError }
                        history.append([ss] + b)
                        if marquardt { damping = max(1e-15,damping/3) }
                        accepted = true
                        break
                    }
                }
                if marquardt { damping *= 10 } else { fraction *= 0.5 }
            }
            if !accepted { break }
        }
        throw SigmaError.invalid("Нелинейная регрессия не сошлась. Проверьте начальные значения, метод и предел итераций.")
    }
}
