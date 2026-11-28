import Foundation

struct AttributeAgreementStatistics {
    typealias Comparison = AttributeAgreement.Comparison
    typealias Kappa = AttributeAgreement.Kappa
    typealias Rank = AttributeAgreement.Rank

    let levels: [Cell]
    let options: AttributeAgreement.Options

    private struct Estimate {
        let value: Double
        let variance: Double
    }

    func compare(_ trials: [[Int]], standard: [Int]? = nil, cancellation: () throws -> Void) throws -> Comparison {
        let n = trials[0].count
        let targets = standard ?? trials[0]
        let matched = targets.indices.count { row in trials.allSatisfy { $0[row] == targets[row] } }
        let agreement = try interval(matched: matched, sampleCount: n)
        guard options.brief == 2, levels.count > 1 else {
            return Comparison(agreement: agreement, fleiss: [], cohen: [], rank: nil)
        }
        let fleissRows: [Estimate?]
        var cohenRows: [Estimate?] = []
        var rank: Rank?
        if let standard {
            var byTrial: [[Estimate?]] = [], cohenByTrial: [[Estimate?]] = []
            var tau: [Double] = []
            for trial in trials {
                try cancellation()
                byTrial.append(try fleiss([trial, standard], cancellation: cancellation))
                if options.cohen { cohenByTrial.append(cohen(trial, standard)) }
                if options.ordinal && levels.count > 2,
                   let value = try kendall(trial, standard, cancellation: cancellation) { tau.append(value) }
            }
            fleissRows = pooled(byTrial)
            if options.cohen { cohenRows = pooled(cohenByTrial) }
            if tau.count == trials.count, n > 1 {
                let estimate = tau.reduce(0, +) / Double(trials.count)
                let size = Double(trials.count) * Double(n) * Double(n - 1)
                let se = sqrt(2 * (2 * Double(n) + 5)) / (3 * sqrt(size))
                let shift = estimate > 0 ? 2 / size : -2 / size
                let z = (estimate - shift) / se
                rank = Rank(estimate: estimate, statistic: z, degreesOfFreedom: nil,
                            standardError: se, p: erfc(abs(z) / sqrt(2)))
            }
        } else {
            fleissRows = try fleiss(trials, cancellation: cancellation)
            if options.cohen && trials.count == 2 { cohenRows = cohen(trials[0], trials[1]) }
            if options.ordinal && levels.count > 2 { rank = try concordance(trials, cancellation: cancellation) }
        }
        return Comparison(agreement: agreement, fleiss: kappaRows(fleissRows), cohen: kappaRows(cohenRows), rank: rank)
    }

    func disagreement(_ trials: [[Int]], standard: [Int]) -> AttributeAgreement.Disagreement {
        var first = 0, second = 0, mixed = 0, firstStandard = 0
        for row in standard.indices {
            if standard[row] == 0 { firstStandard += 1 }
            let rating = trials[0][row]
            if !trials.allSatisfy({ $0[row] == rating }) { mixed += 1 }
            else if rating != standard[row] {
                if rating == 0 { first += 1 } else { second += 1 }
            }
        }
        return .init(firstAsSecond: first, secondAsFirst: second, mixed: mixed,
                     firstStandard: firstStandard, secondStandard: standard.count - firstStandard)
    }

    private func interval(matched m: Int, sampleCount n: Int) throws -> AttributeAgreement.Agreement {
        let alpha = 1 - options.confidence
        func quantile(_ probability: Double, _ a: Int, _ b: Int) throws -> Double {
            var low = 0.0, high = 1.0
            for _ in 0..<60 {
                let midpoint = low + (high - low) / 2
                if try StudentT.regularizedBeta(midpoint, a: Double(a), b: Double(b)) < probability { low = midpoint }
                else { high = midpoint }
            }
            return (low + high) / 2
        }
        let lower = m == 0 ? 0 : try quantile(m == n ? alpha : alpha / 2, m, n - m + 1)
        let upper = m == n ? 1 : try quantile(m == 0 ? 1 - alpha : 1 - alpha / 2, m + 1, n - m)
        return .init(matched: m, inspected: n, lower: lower, upper: upper)
    }

    private func fleiss(_ trials: [[Int]], cancellation: () throws -> Void) throws -> [Estimate?] {
        let m = trials.count, n = trials[0].count
        var totals = Array(repeating: 0, count: levels.count)
        var discordant = Array(repeating: 0.0, count: levels.count)
        var sample = totals
        var occupied: [Int] = []
        for row in 0..<n {
            if row.isMultiple(of: 4096) { try cancellation() }
            for trial in trials {
                let category = trial[row]
                if sample[category] == 0 { occupied.append(category) }
                sample[category] += 1
            }
            for category in occupied {
                totals[category] += sample[category]
                discordant[category] += Double(sample[category]) * Double(m - sample[category])
                sample[category] = 0
            }
            occupied.removeAll(keepingCapacity: true)
        }
        let p = totals.map { Double($0) / (Double(m) * Double(n)) }
        let product = p.map { $0 * (1 - $0) }
        let pairCount = Double(m) * Double(m - 1) * Double(n)
        let factor = 2 / pairCount
        let sum = product.reduce(0, +)
        let correction = zip(p, product).reduce(0.0) { $0 + $1.1 * (1 - 2 * $1.0) }
        let rows: [Estimate?] = zip(product, discordant).map { expected, observed in
            expected > 0 ? Estimate(value: 1 - observed / (pairCount * expected), variance: factor) : nil
        }
        let overall = sum > 0
            ? Estimate(value: 1 - discordant.reduce(0, +) / (pairCount * sum),
                       variance: max(0, factor * (sum * sum - correction) / (sum * sum))) : nil
        return rows + [overall]
    }

    private func cohen(_ first: [Int], _ second: [Int]) -> [Estimate?] {
        let n = Double(first.count)
        var left = Array(repeating: 0.0, count: levels.count)
        var right = left, diagonal = left
        for (a, b) in zip(first, second) {
            left[a] += 1
            right[b] += 1
            if a == b { diagonal[a] += 1 }
        }
        let p = left.map { $0 / n }, q = right.map { $0 / n }
        func estimate(observed: Double, expected: Double, correction: Double) -> Estimate? {
            guard expected < 1 else { return nil }
            return Estimate(value: (observed - expected) / (1 - expected),
                            variance: max(0, (expected + expected * expected - correction) / (n * pow(1 - expected, 2))))
        }
        var category: [Estimate?] = []
        var expected = 0.0, correction = 0.0
        for index in p.indices {
            let a = p[index], b = q[index]
            let present = a * b, absent = (1 - a) * (1 - b)
            expected += present
            correction += present * (a + b)
            let observed = 1 - a - b + 2 * diagonal[index] / n
            category.append(estimate(observed: observed, expected: present + absent,
                                     correction: present * (a + b) + absent * (2 - a - b)))
        }
        return category + [estimate(observed: diagonal.reduce(0, +) / n, expected: expected, correction: correction)]
    }

    private func pooled(_ trials: [[Estimate?]]) -> [Estimate?] {
        let n = Double(trials.count)
        return trials[0].indices.map { index in
            let values = trials.compactMap { $0[index] }
            guard values.count == trials.count else { return nil }
            return Estimate(value: values.reduce(0) { $0 + $1.value } / n,
                            variance: values.reduce(0) { $0 + $1.variance } / (n * n))
        }
    }

    private func kappaRows(_ estimates: [Estimate?]) -> [Kappa] {
        estimates.enumerated().map { index, estimate in
            let se = estimate.map { sqrt($0.variance) }
            let z = estimate.flatMap { value in se.flatMap { $0 > 0 ? value.value / $0 : nil } }
            return Kappa(category: levels.indices.contains(index) ? levels[index] : nil,
                         estimate: estimate.map { min(1, max(-1, $0.value)) }, standardError: se,
                         z: z, p: z.map { erfc($0 / sqrt(2)) / 2 })
        }
    }

    private func concordance(_ trials: [[Int]], cancellation: () throws -> Void) throws -> Rank? {
        let n = trials[0].count
        let center = (Double(n) + 1) / 2
        var sums = Array(repeating: 0.0, count: n)
        var squares = 0.0
        for trial in trials {
            try cancellation()
            var counts = Array(repeating: 0, count: levels.count)
            for category in trial { counts[category] += 1 }
            var next = 1.0
            let ranks = counts.map { count in
                let rank = next + (Double(count) - 1) / 2 - center
                next += Double(count)
                squares += rank * rank * Double(count)
                return rank
            }
            for index in trial.indices { sums[index] += ranks[trial[index]] }
        }
        guard squares > 0 else { return nil }
        let value = min(1, sums.reduce(0) { $0 + $1 * $1 } / (Double(trials.count) * squares))
        let chiSquare = Double(trials.count) * Double(n - 1) * value
        return Rank(estimate: value, statistic: chiSquare, degreesOfFreedom: n - 1, standardError: nil,
                    p: try ChiSquare.survival(chiSquare, df: n - 1))
    }

    private func kendall(_ first: [Int], _ second: [Int], cancellation: () throws -> Void) throws -> Double? {
        let order = first.indices.sorted { first[$0] < first[$1] }
        var tree = Array(repeating: 0, count: levels.count + 1)
        var right = Array(repeating: 0, count: levels.count)
        func atOrBelow(_ value: Int) -> Int {
            var index = value + 1, count = 0
            while index > 0 {
                count += tree[index]
                index -= index & -index
            }
            return count
        }
        var start = 0, numerator = 0.0, leftTies = 0.0
        while start < order.count {
            if start.isMultiple(of: 4096) { try cancellation() }
            var end = start + 1
            while end < order.count && first[order[end]] == first[order[start]] { end += 1 }
            let count = Double(end - start)
            leftTies += count * (count - 1) / 2
            // Insert a block only after counting its pairs, so ties on the first rating contribute zero.
            for row in order[start..<end] {
                let y = second[row]
                numerator += Double(atOrBelow(y - 1) + atOrBelow(y) - start)
                right[y] += 1
            }
            for row in order[start..<end] {
                var index = second[row] + 1
                while index < tree.count {
                    tree[index] += 1
                    index += index & -index
                }
            }
            start = end
        }
        let n = Double(first.count)
        let rightTies = right.reduce(0.0) { $0 + Double($1) * Double($1 - 1) / 2 }
        let pairs = n * (n - 1) / 2
        let denominator = sqrt((pairs - leftTies) * (pairs - rightTies))
        return denominator > 0 ? min(1, max(-1, numerator / denominator)) : nil
    }
}
