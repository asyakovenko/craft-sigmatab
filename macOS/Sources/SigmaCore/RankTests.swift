import Foundation

public enum RankTests {
    public struct Group: Codable, Equatable, Sendable {
        public let name: String
        public let count: Int
        public let median: Double
        public let averageRank: Double
        public let z: Double?
    }

    public struct Test: Codable, Equatable, Sendable {
        public let statistic: Double
        public let p: Double

        var isValid: Bool { statistic.isFinite && statistic >= 0 && (0...1).contains(p) }

        func table(statisticLabel: String, df: Int?, adjusted: Test?) -> MinitabProjectTable {
            func row(_ name: String, _ test: Test) -> [Cell] {
                var cells: [Cell] = [.text(name)]
                if let df { cells.append(.number(Double(df))) }
                return cells + [.number(test.statistic), .number(test.p)]
            }
            var rows = [row("Без поправки на совпадения", self)]
            if let adjusted { rows.append(row("С поправкой на совпадения", adjusted)) }
            return MinitabProjectTable(section: nil, title: "Проверка гипотезы",
                                       headers: ["Метод"] + (df == nil ? [] : ["DF"]) + [statisticLabel, "p-value"], rows: rows)
        }
    }

    public struct Shift: Codable, Equatable, Sendable {
        public let estimate: Double
        public let lower: Double?
        public let upper: Double?
        public let achievedConfidence: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public let groups: [Group]
        public let missing: Int
        public let test: Test
        public let adjusted: Test?
        public let df: Int?
        public let shift: Shift?

        func validate() throws {
            let invalid = SigmaError.invalid("Повреждён сохранённый результат рангового критерия.")
            let limit = WorkbookReading.maxCells
            guard (2...limit).contains(groups.count), (0...limit).contains(missing),
                  test.isValid, adjusted?.isValid ?? true else { throw invalid }
            var count = 0
            for group in groups {
                guard group.count > 0, group.count <= limit - count, group.median.isFinite,
                      group.averageRank.isFinite, group.averageRank >= 1 else { throw invalid }
                count += group.count
            }
            guard groups.allSatisfy({ $0.averageRank <= Double(count) }) else { throw invalid }
            if let shift {
                guard df == nil, groups.count == 2, groups.allSatisfy({ $0.count >= 2 && $0.z == nil }),
                      shift.estimate.isFinite, (0...1).contains(shift.achievedConfidence),
                      shift.lower != nil || shift.upper != nil,
                      shift.lower.map({ $0.isFinite && $0 <= shift.estimate }) ?? true,
                      shift.upper.map({ $0.isFinite && $0 >= shift.estimate }) ?? true else { throw invalid }
            } else {
                guard df == groups.count - 1, groups.allSatisfy({ $0.z?.isFinite == true }) else { throw invalid }
            }
        }

        var exportTables: [MinitabProjectTable] {
            var rows = groups.map { group -> [Cell] in
                var row: [Cell] = [.text(group.name), .number(Double(group.count)), .number(group.median)]
                if let z = group.z { row += [.number(group.averageRank), .number(z)] }
                return row
            }
            if df != nil {
                let count = groups.reduce(0.0) { $0 + Double($1.count) }
                rows.append([.text("Всего"), .number(count), .missing, .number((count + 1) / 2), .missing])
            }
            var tables = [MinitabProjectTable(section: nil, title: "Выборки",
                                              headers: ["Группа", "N", "Медиана"] + (df == nil ? [] : ["Средний ранг", "Z"]),
                                              rows: rows)]
            if let shift {
                tables.append(MinitabProjectTable(section: nil, title: "Оценка сдвига",
                    headers: ["Оценка Ходжеса–Лемана", "Нижняя граница", "Верхняя граница", "Достигнутое доверие"],
                    rows: [[.number(shift.estimate), shift.lower.map(Cell.number) ?? .missing,
                            shift.upper.map(Cell.number) ?? .missing, .number(shift.achievedConfidence)]]))
            }
            tables.append(test.table(statisticLabel: df == nil ? "W" : "H", df: df, adjusted: adjusted))
            var notes: [[Cell]] = []
            if missing > 0 { notes.append([.text("Пропущено наблюдений \(missing)")]) }
            if df != nil, groups.contains(where: { $0.count < 5 }) {
                notes.append([.text("При размере группы меньше 5 приближение χ² может быть неточным.")])
            }
            if !notes.isEmpty {
                tables.append(MinitabProjectTable(section: nil, title: nil, headers: ["Примечание"], rows: notes))
            }
            return tables
        }
    }

    public static func mannWhitney(_ first: Column, _ second: Column, confidence: Double = 0.95,
                                  alternative: Alternative = .twoSided,
                                  cancellation: () throws -> Void = {}) throws -> Result {
        guard confidence >= 0.5, confidence < 1 else {
            throw SigmaError.invalid("Уровень доверия должен быть от 50% до значения меньше 100%.")
        }
        let (samples, missing) = try OneWayANOVA.collect(.separate([first, second]))
        let a = samples[0].values.sorted()
        let b = samples[1].values.sorted()
        guard a.first != a.last, b.first != b.last else {
            throw SigmaError.invalid("В каждой выборке нужны хотя бы два различных наблюдения.")
        }
        let ranks = try rank([a, b], cancellation: cancellation)
        let n = Double(a.count), m = Double(b.count)
        let w = ranks.sums[0]
        let deviation = w - n * (n + m + 1) / 2
        let sd = sqrt(n * m * (n + m + 1) / 12)
        func probability(_ scale: Double) -> Double {
            switch alternative {
            case .twoSided: min(1, erfc((abs(deviation) - 0.5) / (scale * sqrt(2))))
            case .greater: normalTail((deviation - 0.5) / scale)
            case .less: normalTail((-deviation - 0.5) / scale)
            }
        }
        let test = Test(statistic: w, p: probability(sd))
        let adjusted = ranks.tieFactor < 1 ? Test(statistic: w, p: probability(sd * sqrt(ranks.tieFactor))) : nil
        let shift = try locationShift(a, b, confidence: confidence, alternative: alternative, sd: sd, cancellation: cancellation)
        let groups = [a, b].enumerated().map { i, sample in
            Group(name: samples[i].name, count: sample.count, median: median(sample),
                  averageRank: ranks.sums[i] / Double(sample.count), z: nil)
        }
        return Result(groups: groups, missing: missing, test: test, adjusted: adjusted, df: nil, shift: shift)
    }

    public static func kruskalWallis(_ response: Column, factor: Column,
                                     cancellation: () throws -> Void = {}) throws -> Result {
        guard factor.kind != .dateSerial else {
            throw SigmaError.invalid("Выберите числовой или текстовый столбец групп.")
        }
        let (samples, missing) = try OneWayANOVA.collect(.stacked(response: response, factor: factor))
        guard samples.count > 1 else { throw SigmaError.invalid("Нужны наблюдения хотя бы для двух групп.") }
        let ranks = try rank(samples.map(\.values), cancellation: cancellation)
        guard ranks.tieFactor > 0 else { throw SigmaError.invalid("В отклике нужны различные наблюдения.") }
        let size = Double(ranks.count)
        let center = (size + 1) / 2
        var squares = 0.0
        let groups = try samples.enumerated().map { index, sample in
            try cancellation()
            let n = Double(sample.values.count)
            let average = ranks.sums[index] / n
            let deviation = average - center
            squares += n * deviation * deviation
            let z = deviation / sqrt((size + 1) * (size - n) / (12 * n))
            return Group(name: sample.name, count: sample.values.count, median: median(sample.values.sorted()),
                         averageRank: average, z: z)
        }
        let df = groups.count - 1
        let h = 12 * squares / (size * (size + 1))
        let test = Test(statistic: h, p: try ChiSquare.survival(h, df: df))
        let corrected = h / ranks.tieFactor
        let adjusted = ranks.tieFactor < 1 ? Test(statistic: corrected, p: try ChiSquare.survival(corrected, df: df)) : nil
        return Result(groups: groups, missing: missing, test: test, adjusted: adjusted, df: df, shift: nil)
    }

    static func worksheetRanks(_ cells: ArraySlice<Cell>, cancellation: () throws -> Void) throws -> [Cell] {
        let observations = cells.enumerated().compactMap { index, cell in
            cell.number.map { (value: $0, group: index) }
        }
        let ranks = try rank(observations, groupCount: cells.count, cancellation: cancellation)
        return ranks.sums.map { $0 == 0 ? .missing : .number($0) }
    }

    private static func rank(_ samples: [[Double]], cancellation: () throws -> Void)
    throws -> (sums: [Double], count: Int, tieFactor: Double) {
        try rank(samples.enumerated().flatMap { group, values in values.map { (value: $0, group: group) } },
                 groupCount: samples.count, cancellation: cancellation)
    }

    static func rank(_ observations: [(value: Double, group: Int)], groupCount: Int,
                     cancellation: () throws -> Void) throws -> (sums: [Double], count: Int, tieFactor: Double) {
        let pooled = observations.sorted { $0.value < $1.value }
        var sums = Array(repeating: 0.0, count: groupCount)
        var tieSum = 0.0
        var start = 0
        while start < pooled.count {
            if start.isMultiple(of: 256) { try cancellation() }
            var end = start + 1
            while end < pooled.count, pooled[end].value == pooled[start].value { end += 1 }
            let rank = Double(start + end + 1) / 2
            for index in start..<end { sums[pooled[index].group] += rank }
            let ties = Double(end - start)
            tieSum += ties * (ties * ties - 1)
            start = end
        }
        let n = Double(pooled.count)
        return (sums, pooled.count, 1 - tieSum / (n * (n * n - 1)))
    }

    private static func normalTail(_ z: Double) -> Double { erfc(z / sqrt(2)) / 2 }

    static func median(_ sorted: [Double]) -> Double {
        midpoint(sorted[(sorted.count - 1) / 2], sorted[sorted.count / 2])
    }

    static func midpoint(_ a: Double, _ b: Double) -> Double {
        let sum = a + b
        return sum.isFinite ? sum / 2 : a / 2 + b / 2
    }

    // Search representable values and return the first with enough pairs below it.
    static func selectPair(rank: Int, minimum: Double, maximum: Double,
                           cancellation: () throws -> Void, count: (Double) -> Int) throws -> Double {
        let sign: UInt64 = 1 << 63
        func index(_ value: Double) -> UInt64 {
            value.sign == .minus ? ~value.bitPattern : value.bitPattern | sign
        }
        func value(_ index: UInt64) -> Double {
            Double(bitPattern: index & sign == 0 ? ~index : index & ~sign)
        }
        var low = index(minimum), high = index(maximum)
        while low < high {
            try cancellation()
            let probe = low + (high - low) / 2
            if count(value(probe)) < rank { low = probe + 1 } else { high = probe }
        }
        let selected = value(low)
        return selected == 0 ? 0 : selected
    }

    // Resolve a near-integer cutoff without rounding the normal quantile.
    static func coversNormalRank(square: Decimal, confidence: Double, alternative: Alternative) throws -> Bool {
        // (2Φ(z) - 1)² = 2/π · z² · exp(-z²) · (1 + z²/3 + z⁴/15 + …)².
        // z < 8.3 even for the largest binary64 confidence below 1.
        var sum = Decimal(1), term = sum
        for i in 1...180 {
            term *= square / Decimal(2 * i + 1)
            let next = sum + term
            if next == sum { break }
            sum = next
        }
        let area = 2 * square * EqualVariances.exponential(-square) * sum * sum / EqualVariances.pi
        let level = EqualVariances.decimal(confidence)
        let target = alternative == .twoSided ? level : 2 * level - 1
        guard !area.isNaN else { throw Statistics.rangeError }
        return area >= target * target
    }

    private static func locationShift(_ a: [Double], _ b: [Double], confidence: Double,
                                      alternative: Alternative, sd: Double,
                                      cancellation: () throws -> Void) throws -> Shift {
        let (count, overflow) = a.count.multipliedReportingOverflow(by: b.count)
        let minimum = a[0] - b[b.count - 1], maximum = a[a.count - 1] - b[0]
        guard !overflow else { throw Statistics.rangeError }

        // Binary search the ordered floating-point values. Each count scans the
        // sorted samples once, without allocating the Cartesian product.
        func orderStatistic(_ rank: Int) throws -> Double {
            try selectPair(rank: rank, minimum: minimum, maximum: maximum, cancellation: cancellation) { value in
                var right = 0
                var below = 0
                for left in a {
                    while right < b.count, left - b[right] > value { right += 1 }
                    below += b.count - right
                    if below >= rank { break }
                }
                return below
            }
        }
        // Recover the exact neighbors when the two middle differences round to
        // distinct values. Only the boundary between the two ranks is needed.
        func centralMean(_ lower: Double, _ upper: Double) throws -> Double {
            guard lower != upper else { return lower }
            var left = (a[0], b[b.count - 1]), right = (a[a.count - 1], b[0])
            var j = 0
            for (i, x) in a.enumerated() {
                if i.isMultiple(of: 256) { try cancellation() }
                while j < b.count, x - b[j] > lower {
                    if j.isMultiple(of: 1024) { try cancellation() }
                    j += 1
                }
                if j > 0, x - b[j - 1] == upper,
                   NormalCapability.distance(x, b[j - 1]) < NormalCapability.distance(right.0, right.1) {
                    right = (x, b[j - 1])
                }
                if j < b.count, x - b[j] == lower,
                   NormalCapability.distance(x, b[j]) > NormalCapability.distance(left.0, left.1) {
                    left = (x, b[j])
                }
            }
            if lower.isFinite && upper.isFinite,
               NormalCapability.distance(left.0, left.1).low == 0,
               NormalCapability.distance(right.0, right.1).low == 0 {
                return midpoint(lower, upper)
            }

            // Compare the unrounded sum with two trial values. Cancel opposite
            // signs first. If the remainder overflows, all terms left have its sign.
            func residual(_ x: Double, _ y: Double, _ extra: Double = 0) -> Double {
                var parts = [left.0, -left.1, right.0, -right.1, -x, -y, -extra].sorted()
                var sum = Statistics.Expansion()
                while !parts.isEmpty {
                    let part = sum.leading > 0 ? parts.removeFirst() : parts.removeLast()
                    if !(sum.leading + part).isFinite { return part }
                    sum.add(part)
                }
                return sum.leading
            }
            let limit = Double.greatestFiniteMagnitude
            let ceil = try selectPair(rank: 1, minimum: max(-limit, lower), maximum: min(limit, upper),
                                      cancellation: cancellation) { residual($0, $0) <= 0 ? 1 : 0 }
            // Half an ulp beyond the last finite value rounds to infinity.
            if ceil == limit && residual(ceil, ceil, limit.ulp) >= 0 ||
               ceil == -limit && residual(ceil, ceil, -limit.ulp) <= 0 {
                throw Statistics.rangeError
            }
            let floor = ceil.nextDown
            guard floor.isFinite else { return ceil }
            let gap = residual(ceil, floor)
            if gap == 0 { return ceil.bitPattern.isMultiple(of: 2) ? ceil : floor }
            return gap > 0 ? ceil : floor
        }
        let middle = Double(count) / 2
        let middleRank = count / 2 + count % 2
        let central = try orderStatistic(middleRank)
        let estimate = try count.isMultiple(of: 2) ? centralMean(central, orderStatistic(middleRank + 1)) : central
        let tails = alternative == .twoSided ? 2.0 : 1.0
        let quantile = -Statistics.normalQuantile((1 - confidence) / tails)
        let position = middle + 0.5 - quantile * sd
        var cutoff = max(1, Int(floor(position)))
        // Rounding just below an integer can select the next, narrower interval.
        // Test coverage at that rank directly, retaining the exact input level.
        let nearest = position.rounded()
        if nearest >= 2, abs(position - nearest) <= 16 * middle.ulp {
            let rank = Int(nearest)
            let gap = Decimal(count + 1 - 2 * rank)
            let square = 3 * gap * gap / (Decimal(count) * Decimal(a.count + b.count + 1))
            let covered = try coversNormalRank(square: square, confidence: confidence, alternative: alternative)
            cutoff = covered ? rank : rank - 1
        }
        let achieved = 1 - tails * normalTail((middle - Double(cutoff) + 0.5) / sd)
        let lower = try alternative == .less ? nil : orderStatistic(cutoff)
        let upper = try alternative == .greater ? nil : orderStatistic(count - cutoff + 1)
        guard estimate.isFinite, lower?.isFinite != false, upper?.isFinite != false else { throw Statistics.rangeError }
        return Shift(estimate: estimate, lower: lower, upper: upper, achievedConfidence: achieved)
    }
}
