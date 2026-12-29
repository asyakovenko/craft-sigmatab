import Foundation

enum CorrelationAnalysis {
    struct Pair {
        let count: Int
        var coefficient: Double?
        var lower: Double?
        var upper: Double?
        var probability: Double?
    }

    private static func pairs(_ first: Column, _ second: Column, rows: [Int]? = nil,
                              cancellation: () throws -> Void) throws -> ([Double], [Double]) {
        var x: [Double] = []
        var y: [Double] = []
        let limit = min(first.dataRowCount, second.dataRowCount, first.values.count, second.values.count)
        for offset in 0..<(rows?.count ?? limit) {
            if offset.isMultiple(of: 1024) { try cancellation() }
            let index = rows?[offset] ?? offset
            guard index < limit else { continue }
            if let a = first.values[index].number, let b = second.values[index].number {
                x.append(a)
                y.append(b)
            }
        }
        return (x, y)
    }

    // Most input sums fit in three components. Accumulate these in
    // registers, spilling every remaining bit to the general expansion.
    private struct Accumulator {
        private var high = 0.0, middle = 0.0, low = 0.0
        private var remainder = Statistics.Expansion()

        @inline(__always)
        private static func carry(_ term: Double, into partial: inout Double) -> Double {
            let prior = partial
            partial += term
            return abs(prior) >= abs(term) ? (prior - partial) + term : (term - partial) + prior
        }

        mutating func add(_ term: Double) {
            let a = Self.carry(term, into: &high)
            if a == 0 { return }
            let b = Self.carry(a, into: &middle)
            if b == 0 { return }
            let c = Self.carry(b, into: &low)
            if c != 0 { remainder.add(c) }
        }

        var parts: [Double] {
            var total = remainder
            total.add(low)
            total.add(middle)
            total.add(high)
            return total.parts
        }
    }

    // Work in exact powers of two. Keep n*sum(xy) - sum(x)*sum(y)
    // as a short expansion until the common offset has cancelled.
    private struct Axis {
        let scale: Double
        let sum: [Double]
        let values: [Double]

        init(_ data: [Double], cancellation: () throws -> Void) throws {
            let maximum = data.lazy.map(abs).max() ?? 0
            // Leave room below the largest reading for tiny residuals
            // and their products. Even fourth powers fit with this shift.
            let unit = maximum > 0 ? max(maximum.binade * 0x1p-128, Double.leastNonzeroMagnitude) : 1
            scale = unit
            values = data.map { $0 / unit }
            var total = Accumulator()
            for i in values.indices {
                if i.isMultiple(of: 1024) { try cancellation() }
                total.add(values[i])
            }
            sum = total.parts
        }

        func cross(_ other: Axis, cancellation: () throws -> Void) throws -> Statistics.Expansion {
            var dot = Accumulator(), centered = Statistics.Expansion()
            for i in values.indices {
                if i.isMultiple(of: 1024) { try cancellation() }
                let a = values[i], b = other.values[i], product = a * b
                dot.add(product)
                dot.add((-product).addingProduct(a, b))
            }
            for a in dot.parts { centered.addProduct(Double(values.count), a) }
            for a in sum {
                for b in other.sum { centered.addProduct(-a, b) }
            }
            return centered
        }
    }

    static func covariance(_ first: Column, _ second: Column, cancellation: () throws -> Void) throws -> Double? {
        let (x, y) = try pairs(first, second, cancellation: cancellation)
        guard x.count > 1 else { return nil }
        // Split only when scaling both axes could underflow a product.
        // Covariance is bilinear, so contributions from separate exponent
        // bands can be combined after cancelling their large common terms.
        func bands(_ values: [Double]) throws -> [Axis] {
            var rest = values, axes: [Axis] = []
            while true {
                let maximum = rest.lazy.map(abs).max() ?? 0
                let cutoff = maximum.binade * 0x1p-400
                if !rest.contains(where: { $0 != 0 && abs($0) < cutoff }) {
                    axes.append(try Axis(rest, cancellation: cancellation))
                    return axes
                }
                axes.append(try Axis(rest.map { abs($0) >= cutoff ? $0 : 0 }, cancellation: cancellation))
                rest = rest.map { abs($0) < cutoff ? $0 : 0 }
            }
        }
        let left = try bands(x), right = try bands(y)
        var terms: [(exponent: Int, part: Double)] = []
        for a in left {
            for b in right {
                let shift = a.scale.exponent + b.scale.exponent
                for part in try a.cross(b, cancellation: cancellation).parts {
                    terms.append((shift + part.exponent, copysign(part.significand, part)))
                }
            }
        }
        var sum = Statistics.Expansion(), scale = 0
        for term in terms.sorted(by: { $0.exponent > $1.exponent }) {
            if sum.leading == 0 { scale = term.exponent }
            if term.exponent < scale - 512 {
                // All remaining terms are smaller. Rebase after cancellation.
                if term.exponent < scale + sum.leading.exponent - 128 { break }
                let shift = sum.leading.exponent
                var next = Statistics.Expansion()
                for part in sum.parts { next.add(Double(sign: .plus, exponent: -shift, significand: part)) }
                sum = next
                scale += shift
            }
            sum.add(Double(sign: .plus, exponent: term.exponent - scale, significand: term.part))
        }
        let n = Double(x.count)
        let value = Double(sign: .plus, exponent: scale, significand: Statistics.compensatedSum(sum.parts) / (n * (n - 1)))
        guard value.isFinite else { throw Statistics.rangeError }
        return value
    }

    static func calculate(_ first: Column, _ second: Column, spearman: Bool, quantile: Double?, rows: [Int]? = nil,
                          cancellation: () throws -> Void) throws -> Pair {
        var (x, y) = try pairs(first, second, rows: rows, cancellation: cancellation)
        var result = Pair(count: x.count)
        guard x.count >= 2 else { return result }
        if spearman {
            x = try ranks(x, cancellation: cancellation)
            y = try ranks(y, cancellation: cancellation)
        }
        let a = try Axis(x, cancellation: cancellation), b = try Axis(y, cancellation: cancellation)
        let xx = try a.cross(a, cancellation: cancellation), yy = try b.cross(b, cancellation: cancellation)
        guard xx.leading > 0, yy.leading > 0 else { return result }
        let xy = try a.cross(b, cancellation: cancellation)
        // r may round to ±1 for a nonzero residual. Use the Gram
        // determinant for both the t statistic and Fisher transform.
        var square = Statistics.Expansion(), determinant = Statistics.Expansion()
        for u in xy.parts {
            for v in xy.parts { square.addProduct(u, v) }
        }
        for u in xx.parts {
            for v in yy.parts { determinant.addProduct(u, v) }
        }
        for part in square.parts { determinant.add(-part) }
        let dot = Statistics.compensatedSum(xy.parts)
        let gram = Statistics.compensatedSum(determinant.parts)
        guard gram >= -0x1p-950 else { throw Statistics.rangeError }
        var root = sqrt(max(0, gram))
        if x.count == 3 || x.count == 4, gram < 0x1p-940 {
            // det = n times the sum of squared doubled triangle areas.
            // Avoid squaring a residual whose square cannot be stored.
            var length = 0.0
            for i in 0..<(x.count - 2) {
                for j in (i+1)..<(x.count - 1) {
                    for k in (j+1)..<x.count {
                        var area = Statistics.Expansion()
                        for (u, v) in [(i, j), (j, k), (k, i)] {
                            area.addProduct(a.values[u], b.values[v])
                            area.addProduct(-a.values[v], b.values[u])
                        }
                        length = hypot(length, Statistics.compensatedSum(area.parts))
                    }
                }
            }
            root = sqrt(Double(x.count)) * length
        }
        let perfect = root == 0
        let r = perfect ? copysign(1, dot) : dot / hypot(dot, root)
        result.coefficient = r
        guard let quantile else { return result }
        let ratio = perfect ? 0 : dot / root
        if x.count > 2 {
            let df = x.count - 2
            let p: Double
            if perfect {
                p = 0
            } else if df == 1 {
                p = 2 * atan2(root, abs(dot)) / .pi
            } else if df == 2 {
                let sine = root / hypot(dot, root)
                p = sine * (sine / (1 + abs(r)))
            } else {
                p = min(1, 2 * (try StudentT.survival(abs(ratio) * sqrt(Double(df)), df: Double(df))))
            }
            if abs(p - 0.05) <= 5e-10 {
                let unit = max(square.leading, determinant.leading).binade
                func normalized(_ total: Statistics.Expansion) -> Decimal {
                    total.parts.reversed().reduce(Decimal(0)) { $0 + EqualVariances.decimal($1 / unit) }
                }
                result.probability = try EqualVariances.fBoundary(between: normalized(square), within: normalized(determinant),
                                                                 m: 1, n: df, alpha: Decimal(5) / 100,
                                                                 cancellation: cancellation).p
            } else {
                result.probability = p
            }
        }
        if x.count > 3 {
            if perfect {
                result.lower = r
                result.upper = r
            } else {
                let adjustment = spearman ? 1 + r * r / 2 : 1
                let margin = quantile * sqrt(adjustment / Double(x.count - 3))
                result.lower = tanh(asinh(ratio) - margin)
                result.upper = tanh(asinh(ratio) + margin)
            }
        }
        return result
    }

    private static func ranks(_ values: [Double], cancellation: () throws -> Void) throws -> [Double] {
        try RankTests.rank(values.enumerated().map { (value: $0.element, group: $0.offset) },
                           groupCount: values.count, cancellation: cancellation).sums
    }

    // Subtract a sample value before scaling. The raw mean can round to a
    // data point even when the small differences between points are exact.
    static func centered(_ values: [Double]) throws -> [Double] {
        let anchor = values[0]
        var differences = values.map { $0 - anchor }
        if differences.contains(where: { !$0.isFinite }) {
            differences = values.map { $0 / 2 - anchor / 2 }
        }
        let scale = differences.lazy.map(abs).max() ?? 0
        guard scale > 0 else { return differences }
        let normalized = differences.map { $0 / scale }
        let mean = try Statistics.center(normalized)
        return normalized.map { $0 - mean }
    }
}
