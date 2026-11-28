import Foundation

extension ReliabilityDistributionID {
    private struct Observed {
        let y: Double
        let count: Double
        let failure: Bool
    }

    private struct Fit {
        let location: Double
        let scale: Double
        let threshold: Double
        let covariance: MixedMatrix?
        let loss: Double
        let correlation: Double?

        func quantile(_ z: Double, logarithmic: Bool) -> Double {
            let y = location + scale * z
            return logarithmic ? threshold + exp(y) : y
        }
    }

    struct Likelihood {
        var loss = 0.0
        var mu = 0.0
        var sigma = 0.0
        var mm = 0.0
        var ms = 0.0
        var ss = 0.0

        var valid: Bool { [loss, mu, sigma, mm, ms, ss].allSatisfy(\.isFinite) }

        func inverse() -> MixedMatrix? {
            var matrix = MixedMatrix(rows: 2, columns: 2)
            matrix[0, 0] = mm
            matrix[1, 0] = ms
            matrix[1, 1] = ss
            return matrix.inversePositiveDefinite(relativePivotTolerance: 1e-7)?.matrix
        }
    }

    static func candidate(_ model: Model, data: [Record], points: [Point], options: Options, times: [Double]?,
                          cancellation: () throws -> Void) throws -> Candidate {
        let family = family(model), logarithmic = usesLogTime(model)
        let exponential = model == .exponential || model == .shiftedExponential
        let threshold = model.nested != nil
        guard let firstFailure = data.first(where: \.failure)?.time else { throw Statistics.rangeError }
        func fit(at offset: Double) throws -> Fit {
            try cancellation()
            if options.method == .leastSquares {
                return try leastSquaresFit(points, family: family, logarithmic: logarithmic,
                                           exponential: exponential, offset: offset, cancellation: cancellation)
            }
            if exponential {
                guard threshold || firstFailure >= 0 else { throw Statistics.rangeError }
                let failures = data.reduce(0.0) { $0 + ($1.failure ? Double($1.weight) : 0) }
                let exposure = data.reduce(0.0) { $0 + Double($1.weight) * max(0, $1.time - offset) }
                let mean = exposure / failures
                guard mean > 0, mean.isFinite else { throw Statistics.rangeError }
                var covariance = MixedMatrix(rows: 1, columns: 1)
                covariance[0, 0] = 1 / failures
                return Fit(location: log(mean), scale: 1, threshold: offset, covariance: covariance,
                           loss: failures * (log(mean) + 1), correlation: nil)
            }
            return try likelihoodFit(data, family: family, logarithmic: logarithmic, offset: offset, cancellation: cancellation)
        }
        let fitted: Fit
        if threshold, !exponential || options.method == .leastSquares {
            let last = data.last?.time ?? firstFailure
            let width = last - firstFailure
            guard width > 0, width.isFinite else { throw Statistics.rangeError }
            let grid = (0...30).map { -13 + Double($0) * 0.5 }
            func loss(_ value: Double) throws -> Double {
                let offset = firstFailure - width * exp(value)
                do { return try fit(at: offset).loss }
                catch is SigmaError { return .infinity }
            }
            let losses = try grid.map(loss)
            let minima = (1..<grid.count - 1).filter { losses[$0] < losses[$0 - 1] && losses[$0] <= losses[$0 + 1] }
            guard let best = minima.min(by: { losses[$0] < losses[$1] }) else {
                throw SigmaError.invalid("Не удалось оценить конечный порог распределения.")
            }
            let location = try CapabilityDistribution.minimize(grid[best - 1], grid[best + 1], loss)
            let initial = try fit(at: firstFailure - width * exp(location))
            if options.method == .likelihood {
                let covariance = try thresholdCovariance(initial, data: data, family: family, width: width,
                                                         firstFailure: firstFailure, cancellation: cancellation)
                fitted = Fit(location: initial.location, scale: initial.scale, threshold: initial.threshold,
                             covariance: covariance ?? initial.covariance, loss: initial.loss, correlation: nil)
            } else { fitted = initial }
        } else {
            fitted = try fit(at: threshold ? firstFailure : 0)
        }
        return try summarize(model, fit: fitted, points: points, options: options, times: times, cancellation: cancellation)
    }

    private static func summarize(_ model: Model, fit fitted: Fit, points: [Point], options: Options, times: [Double]?,
                                  cancellation: () throws -> Void) throws -> Candidate {
        let family = family(model), logarithmic = usesLogTime(model), threshold = model.nested != nil
        let parameters: [Double]
        switch model {
        case .weibull, .shiftedWeibull: parameters = [1 / fitted.scale, exp(fitted.location)]
        case .exponential, .shiftedExponential: parameters = [exp(fitted.location)]
        default: parameters = [fitted.location, fitted.scale]
        }
        guard parameters.allSatisfy(\.isFinite), fitted.scale > 0 else { throw Statistics.rangeError }
        let parameterValues = threshold ? parameters + [fitted.threshold] : parameters
        let inference = try times.map {
            try Self.inference(model, fitted: fitted, values: parameterValues, times: $0, options: options, cancellation: cancellation)
        }
        let percentiles = options.percentiles.map { p -> Estimate? in
            let z = family.quantile(p / 100)
            let q = fitted.quantile(z, logarithmic: logarithmic)
            return estimate(q, fitted: fitted, gradient: (1, z * fitted.scale), logarithmic: logarithmic, options: options)
        }
        let time = mean(model, fitted: fitted, options: options)
        let line = [0.0001, 0.9999].compactMap { p -> Point? in
            let q = fitted.quantile(family.quantile(p), logarithmic: logarithmic)
            return q.isFinite ? Point(time: q, probability: p) : nil
        }
        let statistic = adjustedAndersonDarling(points, fitted: fitted, family: family, logarithmic: logarithmic)
        return Candidate(model: model, parameters: parameterValues,
                         statistic: statistic, correlation: fitted.correlation, percentiles: percentiles,
                         meanTime: time, line: line, issue: nil, inference: inference)
    }

    private static func inference(_ model: Model, fitted: Fit, values: [Double], times: [Double], options: Options,
                                  cancellation: () throws -> Void) throws -> Inference {
        let family = family(model), logarithmic = usesLogTime(model)
        let exponential = model == .exponential || model == .shiftedExponential
        let weibull = model == .weibull || model == .shiftedWeibull
        let covariance = options.method == .likelihood ? fitted.covariance : nil
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1))
        let parameters = values.enumerated().map { index, value -> Estimate in
            let threshold = model.nested != nil && index == values.count - 1
            let axis = threshold ? (exponential ? nil : 2) : (weibull ? 1 - index : index)
            let positive = !threshold && (weibull || exponential || index == 1)
            let variance = axis.flatMap { axis in
                covariance.flatMap { axis < $0.rows && $0[axis, axis] >= 0 ? $0[axis, axis] : nil }
            }
            guard let variance else { return Estimate(value: value, standardError: nil, lower: nil, upper: nil) }
            let error = sqrt(variance), delta = critical * error
            let se = positive ? error * value : error
            let lower = positive ? value * exp(-delta) : value - delta
            let upper = positive ? value * exp(delta) : value + delta
            return Estimate(value: value, standardError: se.isFinite ? se : nil,
                            lower: options.confidenceSide != .upper && lower.isFinite ? lower : nil,
                            upper: options.confidenceSide != .lower && upper.isFinite ? upper : nil)
        }
        let probabilities = try times.map { time -> Estimate? in
            try cancellation()
            let elapsed = time - fitted.threshold
            if logarithmic && elapsed <= 0 { return Estimate(value: 1, standardError: nil, lower: nil, upper: nil) }
            let z = ((logarithmic ? log(elapsed) : elapsed) - fitted.location) / fitted.scale
            let survival = family.tails(z).survival
            guard (0...1).contains(survival) else { return nil }
            guard let covariance, z.isFinite else {
                return Estimate(value: survival, standardError: nil, lower: nil, upper: nil)
            }
            var gradient = [-1 / fitted.scale, -z, -1 / (fitted.scale * elapsed)]
            gradient.removeLast(3 - covariance.rows)
            let variance = covariance.quadratic(gradient)
            guard variance >= 0, variance.isFinite else {
                return Estimate(value: survival, standardError: nil, lower: nil, upper: nil)
            }
            let error = sqrt(variance), delta = critical * error
            let se = exp(-terms(z, failure: true, family: family).0) * error
            return Estimate(value: survival, standardError: se.isFinite ? se : nil,
                            lower: options.confidenceSide == .upper ? nil : family.tails(z + delta).survival,
                            upper: options.confidenceSide == .lower ? nil : family.tails(z - delta).survival)
        }
        let matrix = covariance.map { value in
            (0..<value.rows).map { row in (0..<value.columns).map { col in value[row, col] } }
        }
        return Inference(parameters: parameters, probabilities: probabilities,
                         logLikelihood: options.method == .likelihood ? -fitted.loss : nil, covariance: matrix)
    }

    static func intervalCandidate(_ model: Model, data: [IntervalReliability.Observation], points: [Point],
                                  options: Options, times: [Double]?, cancellation: () throws -> Void) throws -> Candidate {
        let family = family(model), logarithmic = usesLogTime(model)
        let exponential = model == .exponential || model == .shiftedExponential
        if options.method == .likelihood, data.allSatisfy({ $0.exact || $0.upper == .infinity }) {
            let records = data.map { Record(time: $0.lower, weight: $0.frequency, failure: $0.exact) }.sorted { $0.time < $1.time }
            return try candidate(model, data: records, points: points, options: options, times: times, cancellation: cancellation)
        }
        guard let firstEnd = data.first(where: { $0.upper.isFinite })?.upper else { throw Statistics.rangeError }
        let finite = data.flatMap { [$0.lower, $0.upper] }.filter(\.isFinite)
        let width = (finite.max() ?? firstEnd) - (finite.min() ?? firstEnd)
        func fit(_ offset: Double) throws -> Fit {
            try cancellation()
            if options.method == .leastSquares {
                return try leastSquaresFit(points, family: family, logarithmic: logarithmic, exponential: exponential,
                                           offset: offset, cancellation: cancellation)
            }
            return try intervalLikelihood(data, family: family, logarithmic: logarithmic, exponential: exponential,
                                          offset: offset, cancellation: cancellation)
        }
        let fitted: Fit
        if model.nested == nil {
            fitted = try fit(0)
        } else {
            guard width > 0, width.isFinite else { throw Statistics.rangeError }
            let grid = (0...37).map { -15 + Double($0) * 0.55 }
            func objective(_ value: Double) throws -> Double {
                do { return try fit(firstEnd - width * exp(value)).loss }
                catch is SigmaError { return .infinity }
            }
            let losses = try grid.map(objective)
            let minima = (1..<grid.count - 1).filter { losses[$0] < losses[$0 - 1] && losses[$0] <= losses[$0 + 1] }
            guard let best = minima.min(by: { losses[$0] < losses[$1] }) else {
                throw SigmaError.invalid("Не удалось оценить конечный порог распределения.")
            }
            let threshold = try CapabilityDistribution.minimize(grid[best - 1], grid[best + 1], objective)
            let estimate = try fit(firstEnd - width * exp(threshold))
            // Conditional covariance does not describe an estimated threshold.
            fitted = Fit(location: estimate.location, scale: estimate.scale, threshold: estimate.threshold,
                         covariance: nil, loss: estimate.loss, correlation: estimate.correlation)
        }
        return try summarize(model, fit: fitted, points: points, options: options, times: times, cancellation: cancellation)
    }

    private struct IntervalObservation {
        let lower: Double
        let upper: Double
        let exact: Bool
        let weight: Double

        func normalized(origin: Double, width: Double) -> Self {
            Self(lower: (lower - origin) / width, upper: (upper - origin) / width, exact: exact, weight: weight)
        }
    }

    private static func intervalLikelihood(_ data: [IntervalReliability.Observation], family: EstimationTestPlan.Family,
                                           logarithmic: Bool, exponential: Bool, offset: Double,
                                           cancellation: () throws -> Void) throws -> Fit {
        var rows: [IntervalObservation] = [], jacobian = 0.0, events = 0.0
        var minimum = Double.infinity, maximum = -Double.infinity
        for row in data {
            try cancellation()
            let lo = row.lower - offset, hi = row.upper - offset, weight = Double(row.frequency)
            if logarithmic, hi <= 0 { throw Statistics.rangeError }
            let lower = logarithmic ? (lo > 0 ? log(lo) : -.infinity) : lo
            let upper = logarithmic ? log(hi) : hi
            if lower == -.infinity && upper == .infinity { continue }
            if lower.isFinite { minimum = min(minimum, lower); maximum = max(maximum, lower) }
            if upper.isFinite { minimum = min(minimum, upper); maximum = max(maximum, upper) }
            rows.append(IntervalObservation(lower: lower, upper: upper, exact: row.exact, weight: weight))
            if row.exact {
                events += weight
                if logarithmic { jacobian += weight * upper }
            }
        }
        let width = maximum - minimum
        guard width > 0, width.isFinite, !rows.isEmpty else { throw Statistics.rangeError }
        if exponential {
            func evaluate(_ center: Double) -> Likelihood {
                evaluateIntervals(rows, mu: center, logSigma: 0, family: family)
            }
            let lower = minimum - 24, upper = maximum + 24
            let center = try CapabilityDistribution.minimize(lower, upper) {
                try cancellation()
                let value = evaluate($0).loss
                return value.isFinite ? value : .infinity
            }
            let result = evaluate(center)
            let count = rows.reduce(0) { $0 + $1.weight }
            guard result.loss.isFinite, result.mm > 0, abs(result.mu) < 1e-4 * count else { throw Statistics.rangeError }
            var covariance = MixedMatrix(rows: 1, columns: 1)
            covariance[0, 0] = 1 / result.mm
            return Fit(location: center, scale: 1, threshold: offset, covariance: covariance,
                       loss: result.loss + jacobian, correlation: nil)
        }
        let normalized = rows.map { $0.normalized(origin: minimum, width: width) }
        let approximations = normalized.filter { $0.upper.isFinite }
        let n = approximations.reduce(0) { $0 + $1.weight }
        func center(_ row: IntervalObservation) -> Double {
            row.lower.isFinite ? row.lower + (row.upper - row.lower) / 2 : row.upper
        }
        let initial = approximations.reduce(0) { $0 + $1.weight * center($1) } / n
        let spread = sqrt(approximations.reduce(0) { $0 + $1.weight * pow(center($1) - initial, 2) } / n)
        return try optimize(initial: initial, spread: max(0.12, spread), origin: minimum, width: width, offset: offset,
                            count: rows.reduce(0) { $0 + $1.weight }, jacobian: jacobian + events * log(width),
                            cancellation: cancellation) { center, scale in
            evaluateIntervals(normalized, mu: center, logSigma: scale, family: family)
        }
    }

    private static func evaluateIntervals(_ rows: [IntervalObservation], mu: Double, logSigma: Double,
                                          family: EstimationTestPlan.Family) -> Likelihood {
        var result = Likelihood()
        for row in rows {
            let contribution = intervalContribution(lower: row.lower, upper: row.upper, exact: row.exact,
                                                    weight: row.weight, mu: mu, logSigma: logSigma, family: family)
            result.loss += contribution.loss
            result.mu += contribution.mu
            result.sigma += contribution.sigma
            result.mm += contribution.mm
            result.ms += contribution.ms
            result.ss += contribution.ss
        }
        return result
    }

    static func intervalContribution(lower: Double, upper: Double, exact: Bool, weight: Double,
                                     mu: Double, logSigma: Double, family: EstimationTestPlan.Family) -> Likelihood {
        let inverse = exp(-logSigma)
        var result = Likelihood()
        let left = (lower - mu) * inverse
        let right = (upper - mu) * inverse
        let w = weight
        let narrow = !exact && left.isFinite && right.isFinite && right - left < 1e-7
        if exact || narrow {
            let z = narrow ? left + (right - left) / 2 : right
            let (loss, score, derivative) = terms(z, failure: true, family: family)
            let adjustment = narrow ? -log(upper - lower) : 0
            result.loss += w * (loss + logSigma + adjustment)
            result.mu -= w * score * inverse
            result.sigma += w * (1 - z * score)
            result.mm += w * derivative * inverse * inverse
            result.ms += w * (score + z * derivative) * inverse
            result.ss += w * (z * score + z * z * derivative)
            return result
        }
        if upper == .infinity {
            let (loss, score, derivative) = terms(left, failure: false, family: family)
            result.loss += w * loss
            result.mu -= w * score * inverse
            result.sigma -= w * left * score
            result.mm += w * derivative * inverse * inverse
            result.ms += w * (score + left * derivative) * inverse
            result.ss += w * (left * score + left * left * derivative)
            return result
        }
        func logFailure(_ z: Double) -> Double {
            if z == -.infinity { return -.infinity }
            if family == .extreme { return z < -36 ? z : log(-expm1(-exp(z))) }
            return -terms(-z, failure: false, family: family).0
        }
        let logHigh = logFailure(right)
        let logMass: Double
        if lower == -.infinity { logMass = logHigh }
        else if logHigh < -0.3 {
            logMass = logHigh + log(-expm1(logFailure(left) - logHigh))
        } else {
            let logTail = -terms(left, failure: false, family: family).0
            let nextTail = -terms(right, failure: false, family: family).0
            logMass = logTail + log(-expm1(nextTail - logTail))
        }
        guard logMass.isFinite else { result.loss = .infinity; return result }
        func endpoint(_ z: Double) -> (f: Double, zf: Double, prime: Double, mixed: Double, logScale: Double) {
            guard z.isFinite else { return (0, 0, 0, 0, 0) }
            let (loss, score, _) = terms(z, failure: true, family: family)
            let f = exp(-loss - logMass)
            if f == 0 { return (0, 0, 0, 0, 0) }
            let prime = -score * f
            return (f, z * f, prime, f + z * prime, z * (f + z * prime))
        }
        let lo = endpoint(left), hi = endpoint(right)
        let dm = (lo.f - hi.f) * inverse, ds = lo.zf - hi.zf
        result.loss -= w * logMass
        result.mu -= w * dm
        result.sigma -= w * ds
        result.mm += w * (dm * dm - (hi.prime - lo.prime) * inverse * inverse)
        result.ms += w * (dm * ds - (hi.mixed - lo.mixed) * inverse)
        result.ss += w * (ds * ds - (hi.logScale - lo.logScale))
        return result
    }

    private static func likelihoodFit(_ data: [Record], family: EstimationTestPlan.Family, logarithmic: Bool,
                                      offset: Double, cancellation: () throws -> Void) throws -> Fit {
        var transformed: [Observed] = []
        var logJacobian = 0.0
        for row in data {
            let actual = row.time - offset
            if logarithmic, actual <= 0 {
                if row.failure { throw Statistics.rangeError }
                continue
            }
            let value = logarithmic ? log(actual) : actual
            guard value.isFinite else { throw Statistics.rangeError }
            let weight = Double(row.weight)
            transformed.append(Observed(y: value, count: weight, failure: row.failure))
            if logarithmic, row.failure { logJacobian += weight * value }
        }
        guard let first = transformed.first?.y, let last = transformed.last?.y else { throw Statistics.rangeError }
        let width = last - first
        guard width > 0, width.isFinite else { throw Statistics.rangeError }
        let normalized = transformed.map { Observed(y: ($0.y - first) / width, count: $0.count, failure: $0.failure) }
        let events = normalized.reduce(0.0) { $0 + ($1.failure ? $1.count : 0) }
        let initial = normalized.reduce(0.0) { $0 + ($1.failure ? $1.y * $1.count : 0) } / events
        let spread = sqrt(normalized.reduce(0.0) { $0 + ($1.failure ? $1.count * pow($1.y - initial, 2) : 0) } / events)
        return try optimize(initial: initial, spread: spread, origin: first, width: width, offset: offset,
                            count: normalized.reduce(0) { $0 + $1.count }, jacobian: events * log(width) + logJacobian,
                            cancellation: cancellation) { center, logScale in
            evaluate(normalized, mu: center, logSigma: logScale, family: family)
        }
    }

    private static func optimize(initial: Double, spread: Double, origin first: Double, width: Double,
                                 offset: Double, count: Double, jacobian: Double, cancellation: () throws -> Void,
                                 evaluate: (Double, Double) -> Likelihood) throws -> Fit {
        var location = initial, logScale = log(max(0.04, spread))
        var current = evaluate(location, logScale)
        let tolerance = 5e-9 * count
        for _ in 0..<90 {
            try cancellation()
            guard current.valid else { throw Statistics.rangeError }
            let gradient = max(abs(current.mu), abs(current.sigma))
            if gradient < tolerance { break }
            let determinant = current.mm * current.ss - current.ms * current.ms
            let dc: Double, ds: Double
            if current.mm > 0, determinant > 1e-14 {
                dc = (-current.ss * current.mu + current.ms * current.sigma) / determinant
                ds = (current.ms * current.mu - current.mm * current.sigma) / determinant
            } else {
                dc = -current.mu / max(1, abs(current.mm))
                ds = -current.sigma / max(1, abs(current.ss))
            }
            let slope = dc * current.mu + ds * current.sigma
            var step = 1 / max(1, abs(dc), abs(ds))
            var moved = false
            while step > 1e-12 {
                let c = location + step * dc, s = logScale + step * ds
                let trial = evaluate(c, s)
                if trial.valid && trial.loss <= current.loss + 1e-4 * step * slope {
                    location = c
                    logScale = s
                    current = trial
                    moved = true
                    break
                }
                step /= 2
            }
            if !moved { break }
        }
        let scale = width * exp(logScale)
        let center = first + width * location
        guard scale > 0, scale.isFinite, center.isFinite, current.valid,
              max(abs(current.mu), abs(current.sigma)) < 100 * tolerance else {
            throw SigmaError.invalid("Не удалось оценить параметры методом максимального правдоподобия.")
        }
        var covariance = current.inverse()
        if covariance != nil {
            covariance![0, 0] *= width * width
            covariance![0, 1] *= width
            covariance![1, 0] *= width
        }
        return Fit(location: center, scale: scale, threshold: offset, covariance: covariance,
                   loss: current.loss + jacobian, correlation: nil)
    }

    private static func thresholdCovariance(_ fit: Fit, data: [Record], family: EstimationTestPlan.Family,
                                            width: Double, firstFailure: Double,
                                            cancellation: () throws -> Void) throws -> MixedMatrix? {
        let gap = firstFailure - fit.threshold
        let steps = [0.00012 * fit.scale, 0.00012, min(0.00012 * width, 0.005 * gap)]
        guard steps.allSatisfy({ $0 > 0 && $0.isFinite }) else { return nil }
        func loss(_ shifts: [Double]) throws -> Double {
            try cancellation()
            let location = fit.location + shifts[0] * steps[0]
            let scale = fit.scale * exp(shifts[1] * steps[1])
            let threshold = fit.threshold + shifts[2] * steps[2]
            return data.reduce(0.0) { sum, row in
                let d = row.time - threshold
                guard d > 0 else { return row.failure ? .infinity : sum }
                let y = log(d), z = (y - location) / scale
                let contribution = terms(z, failure: row.failure, family: family).0
                return sum + Double(row.weight) * (contribution + (row.failure ? log(scale) + y : 0))
            }
        }
        let center = try loss([0, 0, 0])
        var matrix = MixedMatrix(rows: 3, columns: 3)
        for i in 0..<3 {
            var shifts = [0.0, 0, 0]
            shifts[i] = 1
            let right = try loss(shifts)
            shifts[i] = -1
            matrix[i, i] = try right + loss(shifts) - 2 * center
            for j in 0..<i {
                let sums = try [1.0, -1.0].map { sign -> Double in
                    shifts[i] = sign
                    shifts[j] = 1
                    let plus = try loss(shifts)
                    shifts[j] = -1
                    return try plus - loss(shifts)
                }
                matrix[i, j] = (sums[0] - sums[1]) / 4
                shifts[j] = 0
            }
        }
        guard matrix.values.allSatisfy(\.isFinite),
              var covariance = matrix.inversePositiveDefinite(relativePivotTolerance: 1e-7)?.matrix else { return nil }
        for i in 0..<3 {
            for j in 0..<3 { covariance[i, j] *= steps[i] * steps[j] }
        }
        return covariance
    }

    private static func evaluate(_ data: [Observed], mu: Double, logSigma: Double,
                                 family: EstimationTestPlan.Family) -> Likelihood {
        let inverse = exp(-logSigma)
        var result = Likelihood()
        for row in data {
            let z = (row.y - mu) * inverse
            let (loss, score, derivative) = terms(z, failure: row.failure, family: family)
            let event = row.failure ? 1.0 : 0.0
            let weight = row.count
            result.loss += weight * (loss + event * logSigma)
            result.mu -= weight * score * inverse
            result.sigma += weight * (event - z * score)
            result.mm += weight * derivative * inverse * inverse
            result.ms += weight * (score + z * derivative) * inverse
            result.ss += weight * (z * score + z * z * derivative)
        }
        return result
    }

    static func terms(_ z: Double, failure: Bool,
                              family: EstimationTestPlan.Family) -> (Double, Double, Double) {
        switch family {
        case .extreme:
            let hazard = exp(z)
            return failure ? (hazard - z, hazard - 1, hazard) : (hazard, hazard, hazard)
        case .logistic:
            let (cdf, survival) = family.tails(z)
            let derivative = cdf * survival
            let tail = max(z, 0) + log1p(exp(-abs(z)))
            return failure ? (abs(z) + 2 * log1p(exp(-abs(z))), cdf - survival, 2 * derivative) : (tail, cdf, derivative)
        case .normal:
            let normalLoss = (z * z + log(2 * Double.pi)) / 2
            if failure { return (normalLoss, z, 1) }
            if z > 26 {
                let square = 1 / (z * z)
                let mills = 1 - square * (1 - square * (3 - square * (15 - 105 * square)))
                let hazard = z / mills
                return (normalLoss + log(z) - log(mills), hazard, hazard * (hazard - z))
            }
            let tail = log(family.tails(z).survival)
            let hazard = exp(-normalLoss - tail)
            return (-tail, hazard, hazard * (hazard - z))
        }
    }

    private static func leastSquaresFit(_ points: [Point], family: EstimationTestPlan.Family, logarithmic: Bool,
                                       exponential: Bool, offset: Double, cancellation: () throws -> Void) throws -> Fit {
        guard points.count >= 2 else { throw Statistics.rangeError }
        let z = points.map { family.quantile($0.probability) }
        let y = points.map { logarithmic ? log($0.time - offset) : $0.time }
        guard y.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let zBar = try Statistics.center(z), yBar = try Statistics.center(y)
        let zResiduals = z.map { $0 - zBar }, yResiduals = y.map { $0 - yBar }
        let zz = LinearRegression.dot(zResiduals, zResiduals)
        let yy = LinearRegression.dot(yResiduals, yResiduals)
        let zy = LinearRegression.dot(zResiduals, yResiduals)
        let scale = exponential ? 1 : zy / zz
        guard scale > 0, scale.isFinite, zz > 0, yy > 0 else { throw Statistics.rangeError }
        try cancellation()
        let count = Double(y.count), size = exponential ? 1 : 2
        let correlation = min(1, max(0, zy / sqrt(yy) / sqrt(zz)))
        let residual = zip(yResiduals, zResiduals).reduce(0) { $0 + pow($1.0 - scale * $1.1, 2) }
        var covariance: MixedMatrix?
        if count > Double(size) {
            let variance = residual / (count - Double(size))
            var terms = MixedMatrix(rows: size, columns: size)
            terms[0, 0] = variance / count
            if size == 2 {
                terms[0, 0] += zBar * zBar * variance / zz
                terms[0, 1] = -zBar * variance / zz / scale
                terms[1, 0] = terms[0, 1]
                terms[1, 1] = variance / zz / (scale * scale)
            }
            covariance = terms
        }
        return Fit(location: yBar - scale * zBar, scale: scale, threshold: offset,
                   covariance: covariance, loss: 1 - correlation, correlation: correlation)
    }

    private static func estimate(_ value: Double, fitted: Fit, gradient: (Double, Double), logarithmic: Bool,
                                 options: Options) -> Estimate? {
        guard value.isFinite else { return nil }
        let base = logarithmic ? value - fitted.threshold : value
        let variance = fitted.covariance.map { matrix -> Double in
            var vector = [gradient.0]
            if matrix.rows >= 2 { vector.append(gradient.1) }
            if matrix.rows == 3 { vector.append(1 / base) }
            return matrix.quadratic(vector)
        }
        guard let variance, variance >= 0, variance.isFinite else {
            return Estimate(value: value, standardError: nil, lower: nil, upper: nil)
        }
        let error = sqrt(variance)
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1))
        let delta = critical * error
        let lower = logarithmic ? fitted.threshold + base * exp(-delta) : base - delta
        let upper = logarithmic ? fitted.threshold + base * exp(delta) : base + delta
        let se = logarithmic ? base * error : error
        return Estimate(value: value, standardError: se.isFinite ? se : nil,
                        lower: options.confidenceSide != .upper && lower.isFinite ? lower : nil,
                        upper: options.confidenceSide != .lower && upper.isFinite ? upper : nil)
    }

    private static func mean(_ model: Model, fitted: Fit, options: Options) -> Estimate? {
        let scale = fitted.scale
        let correction: Double, derivative: Double
        switch model {
        case .normal, .logistic: correction = 0; derivative = 0
        case .smallestExtreme:
            correction = -0.5772156649015329 * scale
            derivative = correction
        case .lognormal, .shiftedLognormal:
            correction = scale * scale / 2
            derivative = 2 * correction
        case .loglogistic, .shiftedLoglogistic:
            guard scale < 1 else { return nil }
            let angle = Double.pi * scale
            correction = log(angle / sin(angle))
            derivative = 1 - angle / tan(angle)
        case .weibull, .shiftedWeibull:
            correction = lgamma(1 + scale)
            let h = 1e-5
            derivative = (lgamma(1 + scale * exp(h)) - lgamma(1 + scale * exp(-h))) / (2 * h)
        default: correction = 0; derivative = 0
        }
        let center = fitted.location + correction
        let logarithmic = usesLogTime(model)
        let value = logarithmic ? fitted.threshold + exp(center) : center
        return estimate(value, fitted: fitted, gradient: (1, derivative), logarithmic: logarithmic, options: options)
    }

    private static func adjustedAndersonDarling(_ points: [Point], fitted: Fit,
                                               family: EstimationTestPlan.Family, logarithmic: Bool) -> Double? {
        let probabilities = points.map { point in
            let time = point.time - fitted.threshold
            let x = logarithmic ? log(time) : time
            let z = (x - fitted.location) / fitted.scale
            return (model: family.tails(z).failure, empirical: point.probability)
        }
        return adjustedAndersonDarling(probabilities)
    }

    static func adjustedAndersonDarling(_ points: [(model: Double, empirical: Double)]) -> Double? {
        guard !points.isEmpty else { return nil }
        let cutoff = 1e-12, maximum = 1 - cutoff
        var previous = 0.0, logSurvival = 0.0, logOdds = 0.0, empirical = 0.0, sum = 0.0
        func integrate(_ raw: Double, next: Double) {
            let cdf = min(maximum, max(cutoff, raw))
            if cdf > previous {
                let tail = cdf == maximum ? log(cutoff) : log1p(-cdf)
                let odds = log(cdf) - tail
                sum += previous - cdf + (2 * empirical - 1) * (tail - logSurvival)
                    + empirical * empirical * (odds - logOdds)
                previous = cdf
                logSurvival = tail
                logOdds = odds
            }
            empirical = next
        }
        for point in points { integrate(point.model, next: point.empirical) }
        integrate(maximum, next: 1)
        let result = Double(points.count) * sum
        return result.isFinite ? max(0, result) : nil
    }
}
