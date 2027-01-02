import Foundation

enum NormalCapabilityDispersion {
    struct Layout {
        let data: [Double?]
        let groups: [[Double]]
        let individuals: Bool
        let labels: [String?]

        // One slot per subgroup for I–MR. A missing cell in an otherwise
        // populated lot is not a gap, but an empty lot interrupts the series.
        var individualReadings: [Double?] {
            groups.count == data.count ? data : groups.map(\.first)
        }
    }

    static func layout(_ columns: [Column], grouping: NormalCapability.Grouping) throws -> Layout {
        guard let first = columns.first, columns.allSatisfy({ $0.kind == .numeric }),
              columns.reduce(0, { $0 + $1.dataRowCount }) <= WorkbookReading.maxCells else {
            throw SigmaError.invalid("Выберите числовые столбцы измерений.")
        }
        let data = first.sampleNumbers
        switch grouping {
        case .size(1):
            return Layout(data: data, groups: data.map { $0.map { [$0] } ?? [] }, individuals: true,
                          labels: Array(repeating: nil, count: data.count))
        case .size(let size):
            let groups = try ControlCharts.groups(data, by: .size(size))
            return Layout(data: data, groups: groups.map(\.values), individuals: false, labels: groups.map(\.label))
        case .identifiers(let column):
            guard column.kind == .numeric || column.kind == .text || column.kind == .dateSerial else {
                throw SigmaError.invalid("Столбец подгрупп должен содержать числа, текст или даты.")
            }
            let rows = data.indices.map { $0 < column.values.count ? column.values[$0] : .missing }
            let groups = try ControlCharts.groups(data, by: .identifiers(rows))
            return Layout(data: data, groups: groups.map(\.values), individuals: groups.allSatisfy { $0.values.count <= 1 },
                          labels: groups.map(\.label))
        case .acrossRows:
            let lengths = Set(columns.map(\.dataRowCount))
            guard lengths.count == 1 else { throw SigmaError.invalid("Столбцы подгрупп должны быть одинаковой длины.") }
            let rows = data.indices.map { index in columns.map { $0.values[index].number } }
            return Layout(data: rows.flatMap { $0 }, groups: rows.map { $0.compactMap { $0 } }, individuals: columns.count == 1,
                          labels: Array(repeating: nil, count: rows.count))
        }
    }

    // RBAR and SBAR must not depend on the order of the subgroups.
    // Preserve both sums and divide once, even when the numerator overflows Double.
    struct WeightedSpread {
        private var numerator = Statistics.MeanResidual()
        private var weights = Statistics.MeanResidual()

        mutating func add(_ estimate: Double, weight: Double) {
            numerator.add(estimate, times: weight)
            weights.add(weight)
        }

        func value() throws -> Double {
            try NormalCapability.index(numerator.distance, sigma: weights.total, divisor: 1)
        }
    }

    static func estimate(
        _ layout: Layout, transform: (Double) -> Double, method: NormalCapability.Estimator,
        options: NormalCapability.Options, difference: ((Double, Double) -> Double)? = nil,
        cancellation: () throws -> Void
    ) throws -> (sigma: Double, df: Double) {
        try cancellation()
        let error = SigmaError.invalid("Проверьте метод оценки σ, подгруппы и соседние наблюдения.")
        if layout.individuals {
            let series = layout.individualReadings
            let readings = difference == nil ? series.map { $0.map(transform) } : series
            return try movingEstimate(readings, method: method, span: options.span, correction: options.withinCorrection,
                                      difference: difference ?? (-), cancellation: cancellation)
        }
        guard [.pooled, .ranges, .deviations].contains(method) else { throw error }
        let groups = layout.groups.filter { $0.count >= 2 }
        let df = Double(groups.reduce(0) { $0 + $1.count - 1 })
        guard df > 0 else { throw Statistics.subgroupError }
        var average = WeightedSpread()
        var effectiveDF = 0.0
        var pooled = Statistics.PooledDeviation()
        for (index, original) in groups.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            // A distant subgroup must not erase the local variation.
            let data = difference.map { delta in original.map { delta($0, original[0]) } } ?? original.map(transform)
            let n = data.count, groupDF = Double(n - 1)
            if method == .ranges {
                guard n <= 100, let a = data.min(), let b = data.max() else { throw error }
                let (d2, d3) = rangeConstants(n)
                let weight = pow(d2 / d3, 2)
                average.add((b - a) / d2, weight: weight)
                continue
            }
            let (mean, residual) = try Statistics.sampleCenter(data)
            let sd = try Statistics.sampleDeviation(data, center: mean, residual: residual)
            if method == .pooled {
                pooled.add(sd, df: groupDF)
            } else {
                let c4 = Statistics.c4(degreesOfFreedom: groupDF)
                let weight = options.withinCorrection ? pow(c4 / Statistics.sDeviationFactor(n - 1), 2) : 1
                average.add(options.withinCorrection ? sd / c4 : sd, weight: weight)
                effectiveDF += groupDF * sbarFactor(n)
            }
        }
        switch method {
        case .pooled:
            return (pooled.deviation / (options.withinCorrection ? Statistics.c4(degreesOfFreedom: df) : 1), df)
        case .ranges: return (try average.value(), 0.9 * df)
        default: return (try average.value(), effectiveDF)
        }
    }

    // Reconstruct the unrounded RBAR or SBAR estimate in units of sigma.binade
    // only when the rounded estimate could change a capability decision.
    static func refinedSpread(_ groups: some Sequence<[Double]>, scale: Double, method: NormalCapability.Estimator,
                              corrected: Bool, cancellation: () throws -> Void) throws -> Decimal {
        var numerator = Decimal(0), denominator = Decimal(0)
        for group in groups where group.count > 1 {
            try cancellation()
            let n = group.count
            let estimate: Decimal, weight: Decimal
            if method == .ranges {
                guard n <= 100, let low = group.min(), let high = group.max() else { throw Statistics.subgroupError }
                let span = NormalCapability.distance(high, low)
                let width = EqualVariances.decimal(span.high / scale) + EqualVariances.decimal(span.low / scale)
                // The table and polynomial coefficients have at most eight
                // decimal places and the argument is an integer from 2 to 100.
                let constants = rangeConstants(n)
                let d2 = Decimal(Int((constants.d2 * 1e8).rounded())) / 100000000
                let d3 = Decimal(Int((constants.d3 * 1e8).rounded())) / 100000000
                weight = d2 * d2 / (d3 * d3)
                estimate = EqualVariances.scaled(width, by: abs(span.shift)) / d2
            } else {
                let ss = try EqualVariances.sumOfSquares(group, scale: scale, cancellation: cancellation)
                let c2 = corrected ? Statistics.c4Squared(n - 1) : 1
                weight = corrected ? c2 / (1 - c2) : 1
                estimate = Statistics.decimalRoot(ss / Decimal(n - 1) / c2)
            }
            numerator += weight * estimate
            denominator += weight
        }
        guard denominator > 0 else { throw Statistics.subgroupError }
        return numerator / denominator
    }

    static func rootMeanSquare(_ values: [Double], around center: Double = 0) -> Double {
        var sum = Statistics.PooledDeviation()
        for value in values { sum.add(abs(value - center), df: 1) }
        return sum.deviation
    }

    static func movingEstimate(_ values: [Double?], method: NormalCapability.Estimator, span requestedSpan: Int,
                               correction: Bool, difference: (Double, Double) -> Double = (-),
                               cancellation: () throws -> Void) throws -> (sigma: Double, df: Double) {
        let span = method == .successive ? 2 : requestedSpan
        let error = SigmaError.invalid("Проверьте метод, длину окна и число соседних наблюдений для оценки σ.")
        guard method == .successive || method.usesMovingRange, (2...100).contains(span), values.count >= span else { throw error }
        let ranges = try movingRanges(values, span: span, difference: difference, cancellation: cancellation).compactMap { $0 }
        return try movingEstimate(ranges: ranges, method: method, span: span, correction: correction)
    }

    static func movingEstimate(ranges: [Double], method: NormalCapability.Estimator, span: Int,
                               correction: Bool) throws -> (sigma: Double, df: Double) {
        guard !ranges.isEmpty else { throw SigmaError.invalid("Нет соседних наблюдений для оценки σ.") }
        let df = Double(ranges.count)
        if method == .successive {
            let rms = rootMeanSquare(ranges) / sqrt(2)
            return (correction ? rms / successiveCorrection(ranges.count + 1) : rms, df)
        }
        if method == .medianMovingRange {
            let sorted = ranges.sorted()
            let median = sorted[(sorted.count - 1) / 2] / 2 + sorted[sorted.count / 2] / 2
            return (median / medianConstant(span), df)
        }
        return (try Statistics.center(ranges) / rangeConstants(span).0, df)
    }

    static func movingRanges<T>(_ values: [Double?], span: Int, difference: (Double, Double) -> T = (-),
                                cancellation: () throws -> Void) throws -> [T?] {
        try values.indices.map { end in
            if end.isMultiple(of: 1024) { try cancellation() }
            guard end + 1 >= span else { return nil }
            let window = values[(end + 1 - span)...end].compactMap { $0 }
            guard window.count == span, let low = window.min(), let high = window.max() else { return nil }
            return difference(high, low)
        }
    }

    // For narrow symmetric ranges the leading term of the optimal power
    // can itself be a rounding boundary. Expand the derivative through z⁴,
    // where z = (high - low)/(high + low), before deciding which side.
    private static func symmetricPower(_ x: [Double], low: Double, high: Double) -> Double? {
        let width = high - low
        guard width/low < 1e-5 else { return nil }
        let r = width.significand, n = Double(x.count)
        var second = Statistics.Expansion(), fourth = 0.0
        for (a, b) in zip(x, x.reversed()) {
            guard a - low == high - b else { return nil }
            let d = abs((a-low) - (high-a))
            let u = Double(sign: .plus, exponent: -width.exponent, significand: d)
            second.addProduct(r, r)
            second.addProduct(-u, u)
            let t = u/r
            fourth += (1-t*t)*(1+t*t)
        }
        let p = 1.5 * second.parts.reduce(0, +) / (n*r*r)
        let z = (width/low)/(2 + width/low)
        let correction = z*z * (p*p*p/15 - 2*p/3 + 0.75*fourth/n)
        let estimate = p + correction
        let cut = (4*estimate).rounded()/4
        guard abs(estimate-cut) <= 8*cut.ulp, (cut*4).truncatingRemainder(dividingBy: 2) == 1 else {
            return estimate
        }
        var residual = Statistics.Expansion()
        for part in second.parts { residual.addProduct(1.5, part) }
        residual.addProduct(-cut*n, r*r)
        residual.addProduct(-cut*n, (-(r*r)).addingProduct(r, r))
        residual.add(correction*n*r*r)
        return residual.leading < 0 ? min(estimate, cut.nextDown) : max(estimate, cut)
    }

    static func boxCox(_ layout: Layout, method: NormalCapability.Estimator, options: NormalCapability.Options,
                       cancellation: () throws -> Void) throws -> Double {
        let observations = try Statistics.observations(layout.data)
        guard let origin = observations.first, observations.allSatisfy({ $0 > 0 }) else { throw Statistics.rangeError }
        func relativeLog(_ x: Double) -> Double {
            TwoSampleEquivalence.Sample.logRatio(x, origin)
        }
        let logs = observations.map(relativeLog)
        let logCenter = try Statistics.center(logs)
        let withinOnly = options.scope != .overall && options.betweenWithin == nil
        var minimum = (logs.min() ?? logCenter) - logCenter
        var maximum = (logs.max() ?? logCenter) - logCenter
        if withinOnly {
            // Constant groups still affect the geometric mean, but must not
            // set the scale of the nonzero differences being optimized.
            var low = Double.infinity, high = 0.0
            var ranges = [(mid: Double, half: Double)]()
            if layout.individuals {
                let span = method == .successive ? 2 : options.span
                guard (2...100).contains(span) else { throw Statistics.rangeError }
                let pairs = zip(observations, observations.dropFirst())
                let series = layout.individualReadings
                if method == .averageMovingRange, span == 2, series.count == observations.count,
                   let last = observations.last, origin != last,
                   pairs.allSatisfy({ origin < last ? $0 <= $1 : $0 >= $1 }) {
                    // Consecutive monotone ranges telescope. Pair opposite
                    // observations before taking logs to keep exact symmetries.
                    low = min(origin, last)
                    high = max(origin, last)
                    if let power = symmetricPower(observations, low: low, high: high) { return power }
                    let offsets = zip(observations, observations.reversed()).map { x, y in
                        TwoSampleEquivalence.Sample.logRatio(x, low, divisor: high, factor: y)
                    }
                    let mid = try -Statistics.center(offsets)/2
                    ranges.append((mid, TwoSampleEquivalence.Sample.logRatio(high, low)/2))
                } else {
                    _ = try movingRanges(series, span: span, difference: { b, a in
                        if a < b {
                            low = min(low, a)
                            high = max(high, b)
                            if method == .averageMovingRange {
                                let mid = (relativeLog(a) + relativeLog(b))/2 - logCenter
                                ranges.append((mid, TwoSampleEquivalence.Sample.logRatio(b, a)/2))
                            }
                        }
                        return 0
                    }, cancellation: cancellation)
                }
            } else {
                for group in layout.groups {
                    if let a = group.min(), let b = group.max(), a < b {
                        low = min(low, a)
                        high = max(high, b)
                    }
                }
            }
            if low < high {
                minimum = relativeLog(low) - logCenter
                maximum = relativeLog(high) - logCenter
            }
            if !ranges.isEmpty {
                // A moving range is the integral of exp(lambda*t) over its
                // centered log interval. Its derivative remains informative
                // when nearby values of the loss round to the same Double.
                func derivative(_ p: Double) throws -> Double {
                    try cancellation()
                    let scale = p * (p > 0 ? maximum : minimum)
                    let terms = ranges.map { mid, h in
                        let q = p*h
                        let slope = abs(q) < 0.001 ? h*q*(1/3.0 - q*q/45) : h/tanh(q) - 1/p
                        let width = p == 0 ? 2*h : -expm1(-2*abs(q))/abs(p)
                        return width * exp(p*mid + abs(q) - scale) * (mid + slope)
                    }
                    return try Statistics.center(terms)
                }
                if try derivative(-5) >= 0 { return -5 }
                if try derivative(5) <= 0 { return 5 }
                var a = -5.0, b = 5.0
                for _ in 0..<60 {
                    let p = (a+b)/2
                    if p == a || p == b { break }
                    let d = try derivative(p)
                    if d == 0 { return p }
                    if d < 0 { a = p } else { b = p }
                }
                return (a+b)/2
            }
        }
        func loss(_ lambda: Double) throws -> Double {
            try cancellation()
            // Keep every trial finite, including powers that will never be
            // selected. Scaling the deviations adds a constant to log(sigma).
            let endpoint = lambda * (lambda > 0 ? maximum : minimum)
            let shift = endpoint - min(300, max(-300, endpoint))
            func transform(_ x: Double) -> Double {
                let t = relativeLog(x) - logCenter
                if lambda == 0 { return t }
                if shift > 0 { return exp(lambda * t - shift) / lambda }
                return expm1(lambda * t) / lambda
            }
            func difference(_ x: Double, _ y: Double) -> Double {
                let d = TwoSampleEquivalence.Sample.logRatio(x, y)
                if lambda == 0 || d == 0 { return d }
                let end = lambda > 0 ? max(x, y) : min(x, y)
                let height = exp(lambda * (relativeLog(end) - logCenter) - shift)
                let width = height * (-expm1(-abs(lambda*d)) / abs(lambda))
                return x < y ? -width : width
            }
            let sigma: Double
            if options.scope == .overall {
                let values = observations.map(transform)
                let (mean, residual) = try Statistics.sampleCenter(values)
                sigma = try Statistics.sampleDeviation(values, center: mean, residual: residual)
            } else if options.betweenWithin != nil {
                sigma = try BetweenWithinCapability.estimate(layout, transform: transform, withinMethod: method,
                                                              options: options, difference: difference,
                                                              cancellation: cancellation).combined
            } else {
                sigma = try estimate(layout, transform: transform, method: method, options: options,
                                     difference: difference, cancellation: cancellation).sigma
            }
            return sigma > 0 ? log(sigma) + shift : .infinity
        }
        let grid = (0...40).map { -5 + Double($0) / 4 }
        let scores = try grid.map(loss)
        guard let best = scores.indices.min(by: { scores[$0] < scores[$1] }), scores[best].isFinite else { throw Statistics.rangeError }
        var lower = grid[max(0, best - 1)], upper = grid[min(grid.count - 1, best + 1)]
        for _ in 0..<36 {
            let a = lower + (upper - lower) / 3, b = upper - (upper - lower) / 3
            if try loss(a) <= loss(b) { upper = b } else { lower = a }
        }
        let result = lower + (upper - lower) / 2
        // A numerically tied minimum must not turn a logarithm into a
        // near-zero power. Those transformations have different report units.
        let refined = try loss(result)
        let minimumScore = min(refined, scores[best])
        let zero = scores[grid.count / 2]
        if zero - minimumScore <= 8 * Double.ulpOfOne * max(1, abs(minimumScore)) { return 0 }
        return refined <= scores[best] ? result : grid[best]
    }

    static func rangeConstants(_ n: Int) -> (d2: Double, d3: Double) {
        if n <= 25 { return ControlCharts.rangeConstants[n - 2] }
        let x = Double(n)
        let d2 = n <= 50 ? extendedRanges[n - 26] : 3.4873 + x * (0.0250141 - 0.00009823 * x)
        let d3 = 0.80818 + x * (-0.0051871 + x * (0.00005098 - 0.00000019 * x))
        return (d2, d3)
    }

    static func medianConstant(_ n: Int) -> Double {
        if n <= 25 { return medianRanges[n - 2] }
        let x = Double(n)
        return 2.88606 + x * (0.051313 + x * (-0.00049243 + 0.00000188 * x))
    }

    private static func sbarFactor(_ n: Int) -> Double {
        switch n {
        case 2: 0.88
        case 3: 0.92
        case 4: 0.94
        case 5: 0.95
        case 6...7: 0.96
        case 8...9: 0.97
        case 10...17: 0.98
        case 18...64: 0.99
        default: 1
        }
    }

    private static func successiveCorrection(_ n: Int) -> Double {
        if n <= CapabilityRangeConstants.successive.count + 1 { return CapabilityRangeConstants.successive[n - 2] }
        return 1 - 0.438 / Double(n)
    }

    private static let extendedRanges = [
        3.964, 3.997, 4.027, 4.057, 4.086, 4.113, 4.139, 4.165, 4.189, 4.213,
        4.236, 4.259, 4.280, 4.301, 4.322, 4.341, 4.361, 4.379, 4.398, 4.415,
        4.433, 4.450, 4.466, 4.482, 4.498
    ]
    private static let medianRanges = [
        0.954, 1.588, 1.978, 2.257, 2.472, 2.645, 2.791, 2.915, 3.024, 3.121,
        3.207, 3.285, 3.356, 3.422, 3.482, 3.538, 3.591, 3.640, 3.686, 3.730,
        3.771, 3.811, 3.847, 3.883
    ]
}
