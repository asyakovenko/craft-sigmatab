import Foundation

extension ARIMA {
    struct Polynomial {
        let coefficients: [Double]
        let lags: [(index: Int, coefficient: Double)]

        init(_ coefficients: [Double]) {
            self.coefficients = coefficients
            lags = coefficients.enumerated().dropFirst().compactMap { index, value in
                value == 0 ? nil : (index, value)
            }
        }

        static func factor(_ parameters: ArraySlice<Double>, step: Int) -> Self {
            var result = [1.0] + Array(repeating: 0.0, count: parameters.count * step)
            for (index, value) in parameters.enumerated() { result[(index + 1) * step] = -value }
            return Self(result)
        }

        func multiplied(by other: Self) -> Self {
            var result = Array(repeating: 0.0, count: coefficients.count + other.coefficients.count - 1)
            for (i, a) in coefficients.enumerated() where a != 0 {
                for (j, b) in other.coefficients.enumerated() where b != 0 { result[i + j] += a * b }
            }
            return Self(result)
        }
    }

    struct Dynamics {
        let ar: Polynomial
        let ma: Polynomial

        init(_ values: [Double], orders: Orders) {
            let arEnd = orders.ar, seasonalAREnd = arEnd + orders.seasonalAR
            let maEnd = seasonalAREnd + orders.ma, seasonalMAEnd = maEnd + orders.seasonalMA
            let season = max(1, orders.period)
            ar = Polynomial.factor(values[..<arEnd], step: 1)
                .multiplied(by: Polynomial.factor(values[arEnd..<seasonalAREnd], step: season))
            ma = Polynomial.factor(values[seasonalAREnd..<maEnd], step: 1)
                .multiplied(by: Polynomial.factor(values[maEnd..<seasonalMAEnd], step: season))
        }

        var meanMultiplier: Double { ar.coefficients.reduce(0, +) }
        var padding: Int { max(ar.coefficients.count, ma.coefficients.count) - 1 }

        func prediction(data: [Double], errors: [Double], index: Int) -> Double {
            var total = 0.0
            for lag in ar.lags where lag.index <= index { total -= lag.coefficient * data[index - lag.index] }
            for lag in ma.lags where lag.index <= index { total += lag.coefficient * errors[index - lag.index] }
            return total
        }
    }

    struct Fitted {
        let dynamics: Dynamics
        let parameters: [Double]
        let mean: Double
        let scale: Double
        let residuals: [Double]
        let backcast: [Double]
        let backcastResiduals: [Double]
        let iterations: [Iteration]
        let informationInverse: MixedMatrix?
        let converged: Bool
    }

    private struct ErrorRun {
        let data: [Double]
        let residuals: [Double]
        let sumSquares: Double
        let backcastCount: Int
    }

    static func differencePolynomial(_ order: Orders) -> Polynomial {
        let factor = Polynomial([1, -1])
        let seasonal = Polynomial.factor([1.0][...], step: max(1, order.period))
        var result = Polynomial([1])
        for _ in 0..<order.difference { result = result.multiplied(by: factor) }
        for _ in 0..<order.seasonalDifference { result = result.multiplied(by: seasonal) }
        return result
    }

    static func difference(_ values: [Double], polynomial: Polynomial, cancellation: () throws -> Void) throws -> [Double] {
        let order = polynomial.coefficients.count - 1
        return try (order..<values.count).map { index in
            if index.isMultiple(of: 4_096) { try cancellation() }
            let value = polynomial.lags.reduce(values[index]) { sum, lag in
                sum.addingProduct(lag.coefficient, values[index - lag.index])
            }
            guard value.isFinite else { throw Statistics.rangeError }
            return value
        }
    }

    static func estimate(_ series: ArraySlice<Double>, options: Options, inference: Bool = true,
                         backcastTolerance: Double = 0.001, acceptsParameters: (([Double]) -> Bool)? = nil,
                         cancellation: () throws -> Void) throws -> Fitted {
        let order = options.orders, constant = options.withConstant
        let classicSearch = options.automatic == true
        let dampedMA2 = order == Orders(ar: 0, difference: 2, ma: 2) && !constant
        if order.isRandomWalk {
            let mean = constant ? try Statistics.center(Array(series)) : 0
            let residuals = series.map { $0 - mean }
            let parameter = constant ? [mean] : []
            var information = MixedMatrix(rows: 1, columns: 1)
            information[0, 0] = 1 / Double(series.count)
            return Fitted(dynamics: Dynamics(parameter, orders: order), parameters: parameter, mean: mean, scale: 1,
                          residuals: residuals, backcast: [], backcastResiduals: [],
                          iterations: [Iteration(sse: LinearRegression.dot(residuals, residuals), parameters: parameter)],
                          informationInverse: constant ? information : nil, converged: true)
        }
        let offset = constant ? try Statistics.center(Array(series)) : 0
        guard let scale = series.lazy.map({ abs($0 - offset) }).max(), scale > 0, scale.isFinite else {
            throw SigmaError.invalid("Для подгонки ARIMA нужна ненулевая вариация ряда после разностей.")
        }
        let data = series.map { ($0 - offset) / scale }
        let parameterCount = order.count + (constant ? 1 : 0)
        var parameters = options.starting.map { Array($0.prefix(order.count)) }
            ?? Array(repeating: 0.1, count: order.count)
        if let starting = options.starting {
            guard (starting.count == order.count || starting.count == parameterCount), starting.allSatisfy(\.isFinite) else {
                throw SigmaError.invalid("Укажите начальные значения для всех коэффициентов AR, SAR, MA и SMA. Константа необязательна.")
            }
        }
        if dampedMA2 {
            parameters = parameters.map { abs($0) < 0.005 ? 0.1 : $0 }
        }
        guard admissible(parameters, order: order) else {
            throw SigmaError.invalid("Начальные коэффициенты ARIMA должны задавать стационарную и обратимую модель.")
        }
        if constant {
            let multiplier = Dynamics(parameters, orders: order).meanMultiplier
            let center = options.starting.flatMap { $0.count == parameterCount ? $0.last : nil }.map { $0 / multiplier } ?? offset
            parameters.append((center - offset) / scale)
        }

        func evaluate(_ values: [Double]) throws -> ErrorRun? {
            guard values.allSatisfy(\.isFinite), admissible(values, order: order),
                  acceptsParameters?(values) ?? true else { return nil }
            let dynamics = Dynamics(values, orders: order)
            let center = constant ? values[order.count] : 0
            return try errors(data, mean: center, dynamics: dynamics, cutoff: backcastTolerance / scale,
                              warmup: classicSearch || dampedMA2 ? dynamics.padding : 0, cancellation: cancellation)
        }
        func displayed(_ values: [Double]) -> [Double] {
            guard constant else { return values }
            var result = values
            result[order.count] = (offset + values[order.count] * scale) * Dynamics(values, orders: order).meanMultiplier
            return result
        }
        guard var best = try evaluate(parameters) else { throw Statistics.rangeError }
        var log = [Iteration(sse: best.sumSquares * scale * scale, parameters: displayed(parameters))]
        var converged = false
        var maDamping = 0.01
        for _ in 1...25 {
            try cancellation()
            let jacobian = try sensitivities(at: parameters, residuals: best.residuals,
                                             relative: classicSearch || dampedMA2 ? 0.02 : nil) { trial in
                try evaluate(trial)?.residuals
            }
            let system = normalEquations(jacobian, residuals: best.residuals)
            if dampedMA2 {
                guard let accepted = try dampedMAStep(parameters, system: system, sse: best.sumSquares,
                                                       damping: &maDamping, evaluate: evaluate) else { break }
                let smallStep = zip(parameters, accepted.values).allSatisfy { abs($0 - $1) < 0.001 * abs($1) + 1e-5 }
                parameters = accepted.values
                best = accepted.errors
                log.append(Iteration(sse: best.sumSquares * scale * scale, parameters: parameters))
                if smallStep { converged = true; break }
                continue
            }
            let gradient = system.gradient
            if gradient.allSatisfy({ abs($0) <= 1e-9 * max(1, best.sumSquares) }) {
                converged = true
                break
            }
            var accepted: (values: [Double], errors: ErrorRun)?
            // Damping falls back to a diagonal-regularized step for nearly redundant orders.
            for damping in [0.0, 1e-5, 1e-3, 0.1, 1.0] {
                var matrix = system.information
                for i in parameters.indices { matrix[i, i] += damping * max(1e-8, matrix[i, i]) }
                guard let inverse = matrix.inversePositiveDefinite(relativePivotTolerance: 1e-10)?.matrix else { continue }
                let step = inverse.multiply(MixedMatrix(column: gradient)).values.map { -$0 }
                let largest = step.prefix(order.count).map { abs($0) }.max() ?? 0
                var fraction = largest > 0.15 ? 0.15 / largest : 1.0
                for _ in 0..<18 {
                    let trial = zip(parameters, step).map { $0.addingProduct(fraction, $1) }
                    if let run = try evaluate(trial), run.sumSquares < best.sumSquares {
                        accepted = (trial, run)
                        break
                    }
                    fraction *= 0.5
                }
                if accepted != nil { break }
            }
            guard let accepted else { break }
            let movement = zip(parameters, accepted.values).map { abs($0 - $1) / max(1, abs($0)) }.max() ?? 0
            let smallStep = zip(parameters, accepted.values).allSatisfy { abs($0 - $1) < 0.001 * abs($1) + 1e-5 }
            parameters = accepted.values
            best = accepted.errors
            log.append(Iteration(sse: best.sumSquares * scale * scale, parameters: displayed(parameters)))
            if classicSearch ? smallStep : movement < 1e-7 { converged = true; break }
        }

        let dynamics = Dynamics(parameters, orders: order)
        let mean = constant ? offset + parameters[order.count] * scale : 0
        let fittedErrors = Array(best.residuals.suffix(series.count))
        var coefficients = Array(parameters.prefix(order.count))
        if constant { coefficients.append(0) }
        let inverse: MixedMatrix?
        if inference {
            let derivative = try sensitivities(at: coefficients, residuals: fittedErrors) { trial in
                let changed = Dynamics(trial, orders: order)
                let errors = try forward(best.data, dynamics: changed, shift: constant ? trial[order.count] : 0,
                                         cancellation: cancellation)
                return Array(errors.suffix(series.count))
            }
            inverse = normalEquations(derivative, residuals: fittedErrors).information
                .inversePositiveDefinite(relativePivotTolerance: 1e-8)?.matrix
        } else {
            inverse = nil
        }
        guard mean.isFinite, log.allSatisfy({ $0.sse.isFinite && $0.parameters.allSatisfy(\.isFinite) }) else {
            throw Statistics.rangeError
        }
        return Fitted(dynamics: dynamics, parameters: displayed(parameters), mean: mean, scale: scale,
                      residuals: fittedErrors.map { $0 * scale },
                      backcast: best.data.dropLast(series.count).suffix(best.backcastCount).map { mean.addingProduct($0, scale) },
                      backcastResiduals: best.residuals.dropLast(series.count).suffix(best.backcastCount).map { $0 * scale },
                      iterations: log, informationInverse: inverse, converged: converged)
    }

    private static func dampedMAStep(_ parameters: [Double], system: (information: MixedMatrix, gradient: [Double]),
                                     sse: Double, damping: inout Double, evaluate: ([Double]) throws -> ErrorRun?)
        throws -> (values: [Double], errors: ErrorRun)? {
        // Match the damped normal-equation iteration for ARIMA(0,2,2) without a constant.
        let scales = parameters.indices.map { sqrt(system.information[$0, $0]) }
        guard scales.allSatisfy({ $0 > 0 && $0.isFinite }) else { return nil }
        let gradient = zip(system.gradient, scales).map { -$0 / $1 }
        var normalized = system.information
        for row in parameters.indices {
            for column in parameters.indices { normalized[row, column] /= scales[row] * scales[column] }
        }
        var fraction = 0.95
        func trial(_ damping: Double) throws -> (values: [Double], errors: ErrorRun?, step: [Double])? {
            var matrix = normalized
            for index in parameters.indices { matrix[index, index] = 1 + damping }
            guard let inverse = matrix.inversePositiveDefinite()?.matrix else { return nil }
            let step = inverse.multiply(MixedMatrix(column: gradient)).values
            let raw = zip(step, scales).map { $0 / $1 }
            let maximum = raw.lazy.map(abs).max() ?? 0
            if maximum * fraction > 0.15 { fraction = 0.15 / maximum }
            let values = zip(parameters, raw).map { $0 + fraction * $1 }
            return (values, try evaluate(values), step)
        }
        if damping >= 1e-5, let candidate = try trial(damping / 10),
           let errors = candidate.errors, errors.sumSquares <= sse {
            damping /= 10
            return (candidate.values, errors)
        }
        for _ in 0..<16 {
            guard let candidate = try trial(damping) else { return nil }
            if let errors = candidate.errors, errors.sumSquares <= sse { return (candidate.values, errors) }
            let norm = sqrt(LinearRegression.dot(gradient, gradient)) * sqrt(LinearRegression.dot(candidate.step, candidate.step))
            let cosine = norm > 0 ? LinearRegression.dot(gradient, candidate.step) / norm : 0
            let magnitude = min(1, abs(cosine))
            // The original uses this approximation to decide between increasing damping and halving the step.
            let angle = sqrt(1 - magnitude) * (((-0.0187293 * magnitude + 0.074261) * magnitude - 0.2121144) * magnitude + 1.5707288)
            if (cosine < 0 ? 3.141596 - angle : angle) * 57.2958 >= 30 {
                damping *= 10
                fraction = 0.95
            } else {
                fraction *= 0.5
            }
        }
        return nil
    }

    private static func admissible(_ parameters: [Double], order: Orders) -> Bool {
        var start = 0
        for count in [order.ar, order.seasonalAR, order.ma, order.seasonalMA] {
            var reflection = Array(parameters[start..<(start + count)])
            start += count
            while let last = reflection.popLast() {
                guard abs(last) < 1 - 1e-8 else { return false }
                let reversed = reflection.reversed()
                reflection = zip(reflection, reversed).map { ($0 + last * $1) / (1 - last * last) }
            }
        }
        return true
    }

    private static func errors(_ original: [Double], mean: Double, dynamics: Dynamics, cutoff: Double, warmup: Int,
                               cancellation: () throws -> Void) throws -> ErrorRun? {
        let backCount = 100
        let observed = original.map { $0 - mean }
        var reverse = Array(observed.reversed())
        var errors = try forward(reverse, dynamics: dynamics, warmup: warmup, cancellation: cancellation)
        var count = 0
        for _ in 0..<backCount {
            let prediction = dynamics.prediction(data: reverse, errors: errors, index: reverse.count)
            reverse.append(prediction)
            errors.append(0)
            count += 1
            if abs(prediction) < cutoff { break }
        }
        let expanded = Array(repeating: 0.0, count: backCount - count) + reverse.suffix(count).reversed() + observed
        let residuals = try forward(expanded, dynamics: dynamics, cancellation: cancellation)
        let sum = LinearRegression.dot(residuals, residuals)
        guard sum.isFinite else { return nil }
        return ErrorRun(data: expanded, residuals: residuals, sumSquares: sum, backcastCount: count)
    }

    private static func forward(_ data: [Double], dynamics: Dynamics, shift: Double = 0, warmup: Int = 0,
                                cancellation: () throws -> Void) throws -> [Double] {
        let start = min(warmup, data.count)
        var errors = Array(repeating: 0.0, count: start)
        errors.reserveCapacity(data.count)
        for index in start..<data.count {
            if index.isMultiple(of: 4_096) { try cancellation() }
            let prediction = dynamics.prediction(data: data, errors: errors, index: index) + shift
            errors.append(data[index] - prediction)
        }
        return errors
    }

    private static func sensitivities(at parameters: [Double], residuals: [Double], relative: Double? = nil,
                                      evaluate: ([Double]) throws -> [Double]?) throws -> [[Double]] {
        try parameters.indices.map { index in
            let delta = relative.map { max(1e-6, $0 * abs(parameters[index])) } ?? (1e-5 * max(1, abs(parameters[index])))
            var probe = parameters
            probe[index] += delta
            let plus = try evaluate(probe)
            probe[index] -= 2 * delta
            let minus = try evaluate(probe)
            if let plus, let minus { return zip(plus, minus).map { ($0 - $1) / (2 * delta) } }
            if let plus { return zip(plus, residuals).map { ($0 - $1) / delta } }
            if let minus { return zip(residuals, minus).map { ($0 - $1) / delta } }
            return Array(repeating: 0, count: residuals.count)
        }
    }

    private static func normalEquations(_ columns: [[Double]], residuals: [Double]) -> (information: MixedMatrix, gradient: [Double]) {
        var information = MixedMatrix(rows: columns.count, columns: columns.count)
        for i in columns.indices {
            for j in 0...i {
                let value = LinearRegression.dot(columns[i], columns[j])
                information[i, j] = value
                information[j, i] = value
            }
        }
        return (information, columns.map { LinearRegression.dot($0, residuals) })
    }

    static func coefficients(_ model: Fitted, order: Orders, constant: Bool, ms: Double, df: Int) throws
        -> (coefficients: [Coefficient], mean: Coefficient?, correlations: [[Double]]?) {
        let names = (0..<order.ar).map { "AR \($0 + 1)" }
            + (0..<order.seasonalAR).map { "SAR \(($0 + 1) * order.period)" }
            + (0..<order.ma).map { "MA \($0 + 1)" }
            + (0..<order.seasonalMA).map { "SMA \(($0 + 1) * order.period)" }
            + (constant ? ["Константа"] : [])
        let inverse = model.informationInverse
        let size = names.count
        // Differentiation holds the initialized series fixed. The constant is in the scale of the equation.
        var estimates: [Coefficient] = []
        for (index, name) in names.enumerated() {
            let error = inverse.map { matrix in
                sqrt(matrix[index, index]) * sqrt(ms) / (index < order.count ? model.scale : 1)
            }
            let value = model.parameters[index]
            let statistic = error.flatMap { $0 > 0 && (value / $0).isFinite ? value / $0 : nil }
            let probability = try statistic.map { 2 * (try StudentT.survival(abs($0), df: Double(df))) }
            estimates.append(Coefficient(name: name, value: value, standardError: error, t: statistic, p: probability))
        }
        let mean = constant && order.dropped == 0 ? Coefficient(name: "Среднее", value: model.mean,
                                                                standardError: estimates.last?.standardError.map { $0 / abs(model.dynamics.meanMultiplier) },
                                                                t: nil, p: nil) : nil
        let correlations = inverse.map { matrix in
            (0..<size).map { i in
                (0..<size).map { j in
                    min(1, max(-1, matrix[i, j] / sqrt(matrix[i, i] * matrix[j, j])))
                }
            }
        }
        return (estimates, mean, correlations)
    }

    static func forecast(_ history: ArraySlice<Double>, stationary: ArraySlice<Double>, fit: Fitted,
                         differences: Polynomial, count: Int, origin: Int, parameters: Int,
                         confidence: Double) throws -> (points: [MovingAverage.Forecast], standardErrors: [Double]) {
        let dynamics = fit.dynamics
        var data = stationary.map { $0 - fit.mean }, errors = fit.residuals
        var original = Array(history)
        let ar = dynamics.ar.multiplied(by: differences)
        var impulse: [Double] = [], weight = 0.0
        let variance = LinearRegression.dot(fit.residuals, fit.residuals) / Double(stationary.count - parameters)
        let critical = Statistics.normalQuantile((1 + confidence) / 2)
        var standardErrors: [Double] = []
        let points = try (1...count).map { lead in
            let next = dynamics.prediction(data: data, errors: errors, index: data.count)
            data.append(next)
            errors.append(0)
            let reconstructed = differences.lags.reduce(next + fit.mean) { value, lag in
                value - lag.coefficient * original[original.count - lag.index]
            }
            original.append(reconstructed)
            let j = lead - 1
            let theta = j < dynamics.ma.coefficients.count ? dynamics.ma.coefficients[j] : 0
            let response = ar.lags.filter { $0.index <= j }.reduce(theta) { $0 - $1.coefficient * impulse[j - $1.index] }
            impulse.append(response)
            weight += response * response
            let standardError = sqrt(variance * weight)
            standardErrors.append(standardError)
            let width = critical * standardError
            let low = reconstructed - width, high = reconstructed + width
            guard [reconstructed, low, high].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            return MovingAverage.Forecast(period: origin + lead, value: reconstructed, lower: low, upper: high)
        }
        return (points, standardErrors)
    }
}
