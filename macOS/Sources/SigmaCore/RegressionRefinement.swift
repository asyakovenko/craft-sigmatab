import Foundation

// The large fitted terms may cancel to a small prediction. Keep the low
// parts of the coefficients and R⁻¹ through a save.
struct RegressionCorrection: Codable, Equatable, Sendable {
    let coefficients: [Double]
    let direction: [Double]

    func projection(_ row: [Double], _ tail: [Double], _ high: [Double], _ low: [Double]) -> (Double, Double) {
        guard row.count == tail.count, row.count == high.count, row.count == low.count else { return (.nan, .nan) }
        var sum = Statistics.Expansion()
        for i in row.indices {
            sum.addProduct(row[i], high[i])
            sum.addProduct(row[i], low[i])
            if tail[i] != 0 {
                sum.addProduct(tail[i], high[i])
                sum.addProduct(tail[i], low[i])
            }
        }
        return Statistics.sumParts(sum.parts)
    }

    func leverage(_ row: [Double], _ tail: [Double], inverse: [[Double]]) -> Double {
        let p = row.count
        // Early models stored only the low part of the last direction.
        let legacy = p == 3 && direction.count == p
        guard p > 0, tail.count == p, inverse.count == p, inverse.allSatisfy({ $0.count == p }),
              legacy || direction.count / p == p && direction.count % p == 0 else { return .nan }
        var result = 0.0
        for j in 0..<p {
            let low = row.indices.map { i in
                legacy ? (j == p-1 ? direction[i] : 0) : direction[i*p+j]
            }
            let component = projection(row, tail, inverse.map { $0[j] }, low).0
            result = result.addingProduct(component, component)
        }
        return result
    }
}

// Near the rank boundary do not form XᵀX, whose condition number is squared.
// Remove the weighted projection on previous terms in power-of-two units.
struct RegressionRefinement {
    let centers: [Double]
    let scales: [Double]
    let coefficients: [Double]
    let inverse: [[Double]]
    let correction: RegressionCorrection
    let sse: Double
    let projected: [Double]
    let projectionSS: [Decimal]
    let errorSS: Decimal
    let residuals: [Double]
    let leverage: [Double]
    let estimates: [Decimal]
    let errors: [Decimal]
    let vifs: [Double]
    let unit: Double

    static let unreliable = SigmaError.invalid(
        "Не удалось надёжно оценить модель даже с повышенной точностью. Проверьте почти линейно зависимые предикторы.")

    static func needed(_ x: [Double], _ z: [Double], intercept: [Double]) -> Bool {
        // Unit norms do not imply zero mean when the center falls between
        // adjacent Doubles. Remove any remaining intercept before testing rank.
        let a = LinearRegression.dot(x, intercept), b = LinearRegression.dot(z, intercept)
        let norm = sqrt(max(0, 1 - a*a) * max(0, 1 - b*b))
        return abs(LinearRegression.dot(x, z) - a*b) > (1 - 0x1p-16) * norm
    }

    func parameter(_ i: Int) throws -> (estimate: Double, error: Double) {
        (try Self.number(estimates[i])*unit/scales[i], try Self.number(errors[i])*unit/scales[i])
    }

    private static func number(_ x: Decimal) throws -> Double {
        guard !x.isNaN, let value = Double(x.description), value.isFinite else { throw unreliable }
        return value
    }

    // Foundation can round a tiny nonzero quotient to zero or NaN before
    // using the available digits. Give the numerator 40 decimal places of
    // headroom. Multiplication by powers of ten only shifts the exponent.
    private static func ratio(_ a: Decimal, _ b: Decimal) -> Decimal {
        let value = a / b
        if a == 0 || (!value.isNaN && value != 0) { return value }
        let scale = Decimal(sign: .plus, exponent: 40, significand: 1)
        let inverse = Decimal(sign: .plus, exponent: -40, significand: 1)
        return (a * scale / b) * inverse
    }

    // Foundation can wrap or trap when the raw exponent sum is below
    // -128, even if the product fits. Round in units of 10^-128 first.
    private static func product(_ a: Decimal, _ b: Decimal) -> Decimal {
        guard a.exponent + b.exponent < -128 else { return a * b }
        let scale = Decimal(sign: .plus, exponent: 64, significand: 1)
        var units = (a * scale) * (b * scale)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &units, 0, .bankers)
        return rounded * Decimal(sign: .plus, exponent: -128, significand: 1)
    }

    private static func root(_ x: Decimal) throws -> Decimal {
        guard x > 0 else { throw unreliable }
        let start = EqualVariances.decimal(sqrt(try number(x)))
        guard start > 0 else { throw unreliable }
        return (start + x / start) / 2
    }

    // Each binary64 column can be made integral by removing its common
    // power of two. A nonzero full-size minor modulo any prime proves full
    // rank. Conversely, if all minors vanish modulo distinct primes whose
    // product exceeds Hadamard's bound, they are exactly zero over the reals.
    private static func provenDependent(_ raw: [[Double]], count: Int, includeConstant: Bool,
                                        cancellation: () throws -> Void) throws -> Bool {
        let offset = includeConstant ? 1 : 0
        let width = count + offset
        // A column norm is bounded by sqrt(width) times its largest entry.
        var bits = (width * (Int.bitWidth - width.leadingZeroBitCount) + 1) / 2
        var origins = [Int](), maxShift = 0
        for column in raw.prefix(count) {
            var low = Int.max, high = Int.min
            for i in column.indices {
                if i.isMultiple(of: 256) { try cancellation() }
                let x = column[i]
                if x == 0 { continue }
                let significand = Int(abs(x).significand * 0x1p52)
                low = min(low, x.exponent - 52 + significand.trailingZeroBitCount)
                high = max(high, x.exponent)
            }
            if low == Int.max { return true }
            origins.append(low)
            bits += high - low + 1
            maxShift = max(maxShift, high - 52 - low)
        }

        // Every prime contributes at least 16 bits. Even the difference
        // of two residue products fits in a signed 64-bit Int.
        for prime in stride(from: 65537, to: 1 << 30, by: 2) {
            var d = 3
            while d*d <= prime && prime % d != 0 { d += 2 }
            if d*d <= prime { continue }
            var two = [1]
            for i in 0..<maxShift { two.append(2 * two[i] % prime) }
            var pivots = Array<[Int]?>(repeating: nil, count: width)
            var rank = 0
            for i in raw[0].indices {
                if i.isMultiple(of: 256) { try cancellation() }
                var row = Array(repeating: 0, count: width)
                if includeConstant { row[0] = 1 }
                for j in 0..<count {
                    let x = raw[j][i]
                    if x == 0 { continue }
                    let significand = Int(abs(x).significand * 0x1p52)
                    let shift = x.exponent - 52 - origins[j]
                    let value = shift < 0 ? (significand >> -shift) % prime
                        : (significand % prime) * two[shift] % prime
                    row[j+offset] = x < 0 ? -value : value
                }
                for j in 0..<width where row[j] != 0 {
                    guard let pivot = pivots[j] else {
                        rank += 1
                        if rank == width { return false }
                        pivots[j] = row
                        break
                    }
                    for k in (j+1)..<width {
                        row[k] = (row[k] * pivot[j] - pivot[k] * row[j]) % prime
                    }
                }
            }
            bits -= 16
            if bits <= 0 { return true }
        }
        throw unreliable
    }

    static func fit(_ raw: [[Double]], includeConstant: Bool, weights: [Double]?, responseScale: Double,
                    cancellation: () throws -> Void) throws -> Self? {
        let n = raw[0].count, count = raw.count - 1
        // A common origin within a factor of two subtracts exactly. Otherwise
        // a large offset times an ill-conditioned slope can exhaust two Doubles.
        var raw = raw
        var centers = Array(repeating: 0.0, count: count + (includeConstant ? 1 : 0))
        for j in 0..<count where includeConstant {
            let origin = Statistics.origin(minimum: raw[j].min() ?? 0, maximum: raw[j].max() ?? 0)
            if origin != 0 {
                centers[j+1] = origin
                raw[j] = raw[j].map { $0 - origin }
            }
        }
        // Express all columns in units of their largest binary64 step.
        // This keeps nearby dyadic values exact through centering and avoids
        // dividing by a tiny root for the confidence interval.
        let units = raw.map { values -> Double in
            let peak = values.lazy.map(abs).max() ?? 0
            return peak > 0 ? peak.ulp : 0
        }
        let weightUnit = weights.map { pow(2.0, Double(($0.max() ?? 1).exponent & ~1)) } ?? 1
        if units.prefix(count).contains(0) { return nil }
        guard units.allSatisfy({ $0 > 0 }), weightUnit > 0 else { throw unreliable }
        func decimals(_ values: [Double], _ scale: Double) throws -> [Decimal] {
            try values.enumerated().map { i, value in
                if i.isMultiple(of: 256) { try cancellation() }
                let v = value / scale
                guard value == 0 || v.exponent >= -160 else { throw unreliable }
                return EqualVariances.decimal(v)
            }
        }
        let w = try weights.map { try decimals($0, weightUnit) } ?? Array(repeating: Decimal(1), count: n)
        let mass = w.reduce(0, +)
        guard mass > 0 else { throw unreliable }
        func center(_ values: [Decimal]) -> Decimal {
            zip(values, w).reduce(0) { $0 + $1.0 * $1.1 } / mass
        }
        func dot(_ a: [Decimal], _ b: [Decimal]) throws -> Decimal {
            var sum = Decimal(0)
            for i in 0..<n {
                if i.isMultiple(of: 256) { try cancellation() }
                sum += product(product(w[i], a[i]), b[i])
            }
            return sum
        }
        let data = try raw.indices.map { try decimals(raw[$0], units[$0]) }
        // A later candidate may be redundant even if Decimal loses precision
        // in an earlier column. Only a proof can silently exclude a candidate.
        if try provenDependent(raw, count: count, includeConstant: includeConstant, cancellation: cancellation) { return nil }
        let means = data.map { includeConstant ? center($0) : 0 }
        let offset = includeConstant ? 1 : 0
        let p = count + offset
        let zero = Array(repeating: Decimal(0), count: p)
        var upper = Array(repeating: zero, count: p)
        var estimates = zero, projected = zero, spreads = zero
        var residual = data[count].map { $0 - means[count] }
        var diagonal = Array(repeating: Decimal(0), count: n)
        if includeConstant {
            upper[0][0] = 1 / (try root(mass))
            estimates[0] = means[count]
            diagonal = Array(repeating: 1/mass, count: n)
        }

        // Orthogonalize the unnormalized columns twice. Carry the corresponding
        // changes of coordinates, including the intercept, alongside each
        // direction so neither prediction nor a submodel needs XᵀX.
        var basis = [[Decimal]](), coordinates = [[Decimal]](), lengths = [Decimal]()
        for j in 0..<count {
            let k = j + offset
            var r = data[j].map { $0 - means[j] }
            var direction = zero
            direction[k] = 1
            if includeConstant { direction[0] = -means[j] }
            let spread = try dot(r,r)
            guard !spread.isNaN, spread > 0 else { throw unreliable }
            spreads[k] = spread
            for h in basis.indices {
                for _ in 0..<2 {
                    let projection = try ratio(dot(basis[h],r), lengths[h])
                    if projection == 0 { continue }
                    for i in r.indices {
                        if i.isMultiple(of: 256) { try cancellation() }
                        r[i] -= product(projection, basis[h][i])
                    }
                    for i in 0..<k { direction[i] -= product(projection, coordinates[h][i]) }
                }
            }
            let rr = try dot(r,r)
            guard !rr.isNaN, rr > spread * Decimal(sign: .plus, exponent: -34, significand: 1) else {
                throw unreliable
            }
            // Project the response with the same two passes. Otherwise a
            // column equal to y except for tiny noise gains spurious residuals.
            let length = try root(rr)
            for _ in 0..<2 {
                let b = try ratio(dot(r,residual), rr)
                projected[k] += b * length
                for i in 0...k { estimates[i] += product(direction[i], b) }
                for i in 0..<n {
                    if i.isMultiple(of: 256) { try cancellation() }
                    residual[i] -= product(b, r[i])
                }
            }
            // Decimal division may round each quotient at a different scale.
            // A common reciprocal preserves cancellation after translation.
            let reciprocal = 1 / length
            for i in 0...k { upper[i][k] = direction[i] * reciprocal }
            for i in 0..<n {
                if i.isMultiple(of: 256) { try cancellation() }
                diagonal[i] += product(r[i], r[i]) / rr
            }
            basis.append(r)
            coordinates.append(direction)
            lengths.append(rr)
        }
        let error = try dot(residual,residual)
        guard error > 0 else { throw unreliable }
        let s = try root(error / Decimal(n-p))
        var original = estimates, originalUpper = upper
        if includeConstant {
            for i in 1..<p where centers[i] != 0 {
                let shift = EqualVariances.decimal(centers[i] / units[i-1])
                original[0] -= shift * estimates[i]
                for j in i..<p { originalUpper[0][j] -= shift * upper[i][j] }
            }
        }
        let errors = try originalUpper.map { row in try root(row.reduce(Decimal(0)) { $0 + product($1, $1) }) * s }
        let vifs = try upper.indices.map { i in
            // VIF only needs the length. Squaring a tiny component in
            // Decimal can underflow even if the whole row has unit scale.
            let length = try upper[i].reduce(0.0) { try hypot($0, number($1)) }
            let factor = try sqrt(number(spreads[i])) * length
            let vif = factor * factor
            guard vif.isFinite else { throw unreliable }
            return vif
        }
        let unit = units[count], weightRoot = sqrt(weightUnit)
        let yScale = unit * responseScale
        func low(_ x: Decimal) throws -> Double { try number(x - EqualVariances.decimal(number(x))) }
        let correction = try RegressionCorrection(coefficients: estimates.map { try low($0)*unit },
                                                  direction: upper.flatMap { row in try row.map { try low($0)/weightRoot } })
        let inverse = try upper.map { row in try row.map { try number($0)/weightRoot } }
        let coefficients = try estimates.map { try number($0)*yScale }
        let scores = try projected.map { try number($0)*yScale*weightRoot }
        let norm = try number(root(error))*yScale*weightRoot
        let sse = norm*norm
        guard sse > 0, sse.isFinite, coefficients.allSatisfy(\.isFinite),
              inverse.joined().allSatisfy(\.isFinite), scores.allSatisfy(\.isFinite)
        else { throw unreliable }
        let leverage = try (0..<n).map { i -> Double in
            if i.isMultiple(of: 256) { try cancellation() }
            return try number(w[i]*diagonal[i])
        }
        let scales = (includeConstant ? [1.0] : []) + units.dropLast()
        return try Self(centers: centers, scales: Array(scales), coefficients: coefficients, inverse: inverse,
                        correction: correction, sse: sse, projected: scores,
                        projectionSS: projected.map { $0 * $0 }, errorSS: error,
                        residuals: residual.map { try number($0)*unit }, leverage: leverage,
                        estimates: original, errors: errors, vifs: vifs, unit: unit)
    }

    // Subtract the margin before rounding a large slope. One Newton correction
    // of the ordinary t quantile uses the existing high-precision F tail.
    func limits(critical: Double, df: Int, alpha: Decimal, cancellation: () throws -> Void)
        throws -> [(Double,Double)] {
        let q = EqualVariances.decimal(critical)
        let test = try EqualVariances.fBoundary(between: q*q, within: Decimal(df), m: 1, n: df,
                                               alpha: alpha, cancellation: cancellation)
        guard let area = test.area else { throw Self.unreliable }
        let density = try ContinuousDistribution.student.calculate("PDF", x: critical, first: Double(df),
                                                                   second: 0, third: 0)
        let derivative = EqualVariances.decimal(2*density)
        guard derivative > 0 else { throw Self.unreliable }
        let t = q + (area-alpha)/derivative
        return try estimates.indices.map { i in
            let margin = errors[i]*t
            return (try Self.number(estimates[i]-margin)*unit/scales[i],
                    try Self.number(estimates[i]+margin)*unit/scales[i])
        }
    }
}
