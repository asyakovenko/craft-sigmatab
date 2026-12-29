import Foundation

public enum OneSampleNonparametrics {
    public enum MedianMethod: String, Codable, Sendable {
        case sign, wilcoxon
    }

    public enum MedianMode: Sendable {
        case hypothesis(null: Double, alternative: Alternative)
        case confidence(Double)
    }

    public struct SignResult: Codable, Equatable, Sendable {
        public let below: Int
        public let equal: Int
        public let above: Int
        public let p: Double
        public var exact: Bool { below + equal + above <= 50 }
    }

    public struct SignedRankResult: Codable, Equatable, Sendable {
        public let count: Int
        public let statistic: Double
        public let p: Double?
    }

    public struct Interval: Codable, Equatable, Sendable {
        public let bounds: MedianInterval
        public let lowerRank: Int?
        public let upperRank: Int?
    }

    public enum MedianOutcome: Codable, Equatable, Sendable {
        case sign(SignResult)
        case signedRanks(SignedRankResult)
        case intervals([Interval])
    }

    public struct MedianResult: Codable, Equatable, Sendable {
        public let method: MedianMethod
        public let count: Int
        public let missing: Int
        public let estimate: Double
        public let outcome: MedianOutcome
    }

    public struct RunsResult: Codable, Equatable, Sendable {
        public let cutoff: Double
        public let usesMean: Bool
        public let above: Int
        public let atOrBelow: Int
        public let observed: Int
        public let expected: Double
        public let p: Double?
        public var smallGroups: Bool { min(above, atOrBelow) < 11 }
    }

    public enum Report: Codable, Equatable, Sendable {
        case median(MedianResult)
        case runs(RunsResult)

        func validate() throws {
            let error = WorkbookReading.archiveError
            let limit = WorkbookReading.maxCells
            let probability = 0.0...1.0
            switch self {
            case .runs(let r):
                guard (0...limit).contains(r.above), (0...limit).contains(r.atOrBelow),
                      (1...limit).contains(r.above + r.atOrBelow), r.cutoff.isFinite,
                      (1...(r.above + r.atOrBelow)).contains(r.observed),
                      (1...Double(r.above + r.atOrBelow)).contains(r.expected),
                      r.p.map(probability.contains) != false else { throw error }
            case .median(let r):
                guard (1...limit).contains(r.count), (0...(limit - r.count)).contains(r.missing),
                      r.estimate.isFinite else { throw error }
                switch r.outcome {
                case .sign(let test):
                    guard r.method == .sign, [test.above, test.below, test.equal].allSatisfy((0...r.count).contains),
                          test.above + test.below + test.equal == r.count, probability.contains(test.p) else { throw error }
                case .signedRanks(let test):
                    guard r.method == .wilcoxon, (0...r.count).contains(test.count),
                          (0...Double(test.count * (test.count + 1) / 2)).contains(test.statistic),
                          (test.p == nil) == (test.count == 0), test.p.map(probability.contains) != false else { throw error }
                case .intervals(let rows):
                    guard (1...(r.method == .sign ? 3 : 1)).contains(rows.count) else { throw error }
                    for row in rows {
                        let b = row.bounds
                        guard b.lower.isFinite, b.upper.isFinite, b.lower <= b.upper,
                              probability.contains(b.confidence) else { throw error }
                        if row.lowerRank != nil || row.upperRank != nil {
                            guard r.method == .sign, let low = row.lowerRank, let high = row.upperRank,
                                  low > 0, low <= high, high <= r.count else { throw error }
                        }
                    }
                }
            }
        }

        package var cautions: [String] {
            var notes: [String] = []
            switch self {
            case .runs(let r):
                if r.smallGroups {
                    notes.append("Для нормального приближения нужно не менее 11 наблюдений с каждой стороны порога.")
                }
                if r.p == nil { notes.append("Разброс числа серий равен нулю.") }
            case .median(let r):
                if case .signedRanks(let test) = r.outcome, test.p == nil {
                    notes.append("Все наблюдения равны проверяемой медиане.")
                }
            }
            return notes
        }

        var exportTables: [MinitabProjectTable] {
            let notes = cautions
            guard !notes.isEmpty else { return dataTables }
            return dataTables + [.init(section: nil, title: nil, headers: ["Примечание"], rows: notes.map { [.text($0)] })]
        }

        private var dataTables: [MinitabProjectTable] {
            func count(_ n: Int) -> Cell { .number(Double(n)) }
            func probability(_ p: Double?) -> Cell { p.map(Cell.number) ?? .missing }
            switch self {
            case .runs(let r):
                return [.init(section: "Критерий серий", title: r.usesMean ? "Порог по среднему" : "Заданный порог",
                              headers: ["Порог K", "N ≤ K", "N > K", "Наблюдаемые серии", "Ожидаемые серии", "p-value"],
                              rows: [[.number(r.cutoff), count(r.atOrBelow), count(r.above), count(r.observed),
                                      .number(r.expected), probability(r.p)]])]
            case .median(let r):
                let section = r.method == .sign ? "Критерий знаков" : "Критерий знаковых рангов Уилкоксона"
                let sample = MinitabProjectTable(section: section, title: "Выборка",
                    headers: ["N", "Пропущено", r.method == .sign ? "Медиана" : "Оценка медианы Уолша"],
                    rows: [[count(r.count), count(r.missing), .number(r.estimate)]])
                let result: MinitabProjectTable
                switch r.outcome {
                case .sign(let test):
                    result = .init(section: section, title: test.exact ? "Точный биномиальный тест" : "Нормальное приближение с поправкой на непрерывность",
                                   headers: ["Ниже H₀", "Равно H₀", "Выше H₀", "p-value"],
                                   rows: [[count(test.below), count(test.equal), count(test.above), .number(test.p)]])
                case .signedRanks(let test):
                    result = .init(section: section, title: "Проверка гипотезы", headers: ["N для теста", "W", "p-value"],
                                   rows: [[count(test.count), .number(test.statistic), probability(test.p)]])
                case .intervals(let rows):
                    result = .init(section: section, title: "Доверительные интервалы",
                                   headers: ["Нижняя граница", "Верхняя граница", "Доверие", "Нижний ранг", "Верхний ранг"],
                                   rows: rows.map { [.number($0.bounds.lower), .number($0.bounds.upper), .number($0.bounds.confidence),
                                                     $0.lowerRank.map(count) ?? .missing, $0.upperRank.map(count) ?? .missing] })
                }
                return [sample, result]
            }
        }
    }

    public static func median(_ data: [Double?], method: MedianMethod, mode: MedianMode,
                              cancellation: () throws -> Void = {}) throws -> MedianResult {
        let sorted = try Statistics.observations(data).sorted()
        guard !sorted.isEmpty else { throw SigmaError.invalid("Нет числовых наблюдений.") }
        let estimate: Double
        switch method {
        case .sign:
            estimate = RankTests.median(sorted)
        case .wilcoxon:
            estimate = try WalshPairs(values: sorted).median(cancellation: cancellation)
        }
        let outcome: MedianOutcome
        switch mode {
        case .hypothesis(let null, let alternative):
            guard null.isFinite else { throw Statistics.rangeError }
            if method == .sign {
                outcome = .sign(try signResult(sorted, null: null, alternative: alternative))
            } else {
                let effective = sorted.filter { $0 != null }
                let pairs = WalshPairs(values: effective)
                let atMost = pairs.countRelative(to: null, includingTies: true)
                let below = pairs.countRelative(to: null, includingTies: false)
                let statistic = Double(pairs.count - atMost) + Double(atMost - below) / 2
                let p = effective.isEmpty ? nil : normalP(
                    statistic, mean: Double(pairs.count) / 2, sd: signedRankSD(effective.count),
                    alternative: alternative)
                outcome = .signedRanks(SignedRankResult(count: effective.count, statistic: statistic, p: p))
            }
        case .confidence(let confidence):
            guard confidence > 0, confidence < 1 else {
                throw SigmaError.invalid("Уровень доверия должен быть больше 0% и меньше 100%.")
            }
            if method == .sign {
                let intervals = try MedianInterval.signIntervals(sorted, confidence: confidence)
                let rank = intervals.outerRank, n = sorted.count
                var rows: [Interval] = []
                if let narrower = intervals.narrower {
                    rows.append(Interval(bounds: narrower, lowerRank: rank + 1, upperRank: n - rank))
                }
                rows.append(Interval(bounds: intervals.interpolated,
                                     lowerRank: intervals.wider == nil ? 1 : nil,
                                     upperRank: intervals.wider == nil ? n : nil))
                if let wider = intervals.wider {
                    rows.append(Interval(bounds: wider, lowerRank: rank, upperRank: n - rank + 1))
                }
                outcome = .intervals(rows)
            } else {
                let pairs = WalshPairs(values: sorted)
                let mean = Double(pairs.count) / 2
                let sd = signedRankSD(sorted.count)
                let quantile = Statistics.normalQuantile((1 - confidence) / 2)
                let position = mean + quantile * sd
                let maximum = (pairs.count - 1) / 2
                var cutoff = max(0, min(maximum, Int(floor(position))))
                let nearest = position.rounded()
                if nearest >= 1, nearest <= Double(maximum), abs(position - nearest) <= 16 * mean.ulp {
                    // Walsh ranks use the signed-rank variance and zero-based cutoff.
                    let rank = Int(nearest)
                    let n = Decimal(sorted.count)
                    let gap = Decimal(pairs.count - 2 * rank)
                    let square = 6 * gap * gap / (n * (n + 1) * (2 * n + 1))
                    let covered = try RankTests.coversNormalRank(square: square, confidence: confidence, alternative: .twoSided)
                    cutoff = covered ? rank : rank - 1
                }
                let lower = try pairs.orderStatistic(cutoff + 1, cancellation: cancellation)
                let upper = try pairs.orderStatistic(pairs.count - cutoff, cancellation: cancellation)
                let attained = max(0, erf((mean - Double(cutoff) - 0.5) / sd / sqrt(2)))
                let bounds = MedianInterval(lower: lower, upper: upper, confidence: attained)
                outcome = .intervals([Interval(bounds: bounds, lowerRank: nil, upperRank: nil)])
            }
        }
        return MedianResult(method: method, count: sorted.count, missing: data.count - sorted.count,
                            estimate: estimate, outcome: outcome)
    }

    public static func runs(_ data: [Double?], cutoff: Double? = nil,
                            cancellation: () throws -> Void = {}) throws -> RunsResult {
        guard let first = data.firstIndex(where: { $0 != nil }),
              let last = data.lastIndex(where: { $0 != nil }) else {
            throw SigmaError.invalid("Нет числовых наблюдений.")
        }
        let values = try Statistics.observations(Array(data[first...last]))
        guard values.count == last - first + 1 else {
            throw SigmaError.invalid("Между первым и последним наблюдениями есть пропуски.")
        }
        let (threshold, residual) = try cutoff.map { ($0, 0.0) } ?? Statistics.sampleCenter(values)
        guard threshold.isFinite else { throw Statistics.rangeError }
        // A rounded mean can coincide with a reading even when the residual
        // divided by n underflows. Compare the undivided sum once per sample.
        let tieAbove = cutoff == nil && values.contains(threshold)
            && Statistics.MeanResidual(values, mean: threshold).leading < 0
        var above = 0, observed = 0
        var previous: Bool?
        for (index, value) in values.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let exceeds = value == threshold ? tieAbove : value - threshold > residual
            if exceeds { above += 1 }
            if previous != exceeds { observed += 1 }
            previous = exceeds
        }
        let atOrBelow = values.count - above
        let n = Double(values.count), product = 2 * Double(above) * Double(atOrBelow)
        let expected = 1 + product / n
        let variance = n > 1 ? product * (product - n) / (n * n * (n - 1)) : 0
        let p = variance > 0 ? erfc(abs(Double(observed) - expected) / sqrt(2 * variance)) : nil
        return RunsResult(cutoff: threshold, usesMean: cutoff == nil, above: above, atOrBelow: atOrBelow,
                          observed: observed, expected: expected, p: p)
    }

    private static func signResult(_ sorted: [Double], null: Double, alternative: Alternative) throws -> SignResult {
        let below = sorted.prefix { $0 < null }.count
        let throughEqual = below + sorted.dropFirst(below).prefix { $0 == null }.count
        let above = sorted.count - throughEqual
        let n = above + below
        let p: Double
        if n == 0 {
            p = 1
        } else if sorted.count <= 50 {
            func lowerTail(_ k: Int) throws -> Double {
                k >= n ? 1 : try StudentT.regularizedBeta(0.5, a: Double(n - k), b: Double(k + 1))
            }
            switch alternative {
            case .twoSided: p = min(1, 2 * (try lowerTail(min(above, below))))
            case .less: p = try lowerTail(above)
            case .greater: p = try lowerTail(below)
            }
        } else {
            p = normalP(Double(above), mean: Double(n) / 2, sd: sqrt(Double(n)) / 2,
                        alternative: alternative)
        }
        return SignResult(below: below, equal: throughEqual - below, above: above, p: p)
    }

    private static func normalP(_ statistic: Double, mean: Double, sd: Double, alternative: Alternative) -> Double {
        let delta = statistic - mean
        let scale = sqrt(2) * sd
        switch alternative {
        case .twoSided: return erfc(max(0, abs(delta) - 0.5) / scale)
        case .less: return erfc(-(delta + 0.5) / scale) / 2
        case .greater: return erfc((delta - 0.5) / scale) / 2
        }
    }

    private static func signedRankSD(_ count: Int) -> Double {
        let n = Double(count)
        return sqrt(n * (n + 1) * (2 * n + 1) / 24)
    }
}

private struct WalshPairs {
    let values: [Double]
    var count: Int { values.count * (values.count + 1) / 2 }

    // A rounded Walsh average can equal the null even for unequal distances.
    // Compare x - null with null - y, retaining the low parts for apparent ties.
    func countRelative(to null: Double, includingTies: Bool) -> Int {
        countPairs { x, y in
            let lhs = x - null, rhs = null - y
            if lhs != rhs { return lhs < rhs }
            let low = Statistics.sumParts([x, -null]).1
            let other = Statistics.sumParts([null, -y]).1
            return includingTies ? low <= other : low < other
        }
    }

    // Monotone rows in the upper half of the pairwise-average matrix.
    private func countPairs(where included: (Double, Double) throws -> Bool) rethrows -> Int {
        var right = values.count - 1
        var total = 0
        for left in values.indices {
            while right >= left, try !included(values[left], values[right]) { right -= 1 }
            if right < left { break }
            total += right - left + 1
        }
        return total
    }

    func median(cancellation: () throws -> Void) throws -> Double {
        let rank = (count + 1) / 2
        let lower = try orderStatistic(rank, cancellation: cancellation)
        guard count.isMultiple(of: 2) else { return lower }
        let upper = try orderStatistic(rank + 1, cancellation: cancellation)
        guard lower != upper else { return lower }

        // The middle two averages can round in opposite directions. Recover their
        // original pairs along the same monotone boundary, without storing the matrix.
        var left = (values[0], values[0])
        var right = (values[values.count - 1], values[values.count - 1])
        func sum(_ pair: (Double, Double)) -> NormalCapability.Distance {
            NormalCapability.distance(pair.0, -pair.1)
        }
        var visited = 0
        _ = try countPairs { x, y in
            if visited.isMultiple(of: 256) { try cancellation() }
            visited += 1
            let value = RankTests.midpoint(x, y)
            if value == lower, sum((x, y)) > sum(left) { left = (x, y) }
            if value == upper, sum((x, y)) < sum(right) { right = (x, y) }
            return value <= lower
        }
        let terms = [left.0, left.1, right.0, right.1]
        let mean = try Statistics.center(terms)

        // Retain every low part when comparing with the rounding boundary.
        // Four times the half-step is representable even for subnormals.
        var expansion = Statistics.Expansion()
        // Cancel opposite signs first so that four large terms cannot overflow.
        var pending = (terms + Array(repeating: -mean, count: 4)).sorted()
        while !pending.isEmpty {
            expansion.add(expansion.leading > 0 ? pending.removeFirst() : pending.removeLast())
        }
        guard let residual = expansion.parts.last else { return mean }
        let neighbor = residual > 0 ? mean.nextUp : mean.nextDown
        guard neighbor.isFinite else { return mean }
        expansion.add(2 * (mean - neighbor))
        guard let distance = expansion.parts.last else { return mean.bitPattern.isMultiple(of: 2) ? mean : neighbor }
        return distance.sign == residual.sign ? neighbor : mean
    }

    func orderStatistic(_ rank: Int, cancellation: () throws -> Void) throws -> Double {
        try RankTests.selectPair(rank: rank, minimum: values[0], maximum: values[values.count - 1],
                                 cancellation: cancellation) { bound in
            countPairs { RankTests.midpoint($0, $1) <= bound }
        }
    }
}
