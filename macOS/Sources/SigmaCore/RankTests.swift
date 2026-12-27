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
        a.sign == b.sign ? a + (b - a) / 2 : (a + b) / 2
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

    private static func locationShift(_ a: [Double], _ b: [Double], confidence: Double,
                                      alternative: Alternative, sd: Double,
                                      cancellation: () throws -> Void) throws -> Shift {
        let (count, overflow) = a.count.multipliedReportingOverflow(by: b.count)
        let minimum = a[0] - b[b.count - 1], maximum = a[a.count - 1] - b[0]
        guard !overflow, minimum.isFinite, maximum.isFinite else { throw Statistics.rangeError }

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
        let middle = Double(count) / 2
        let middleRank = count / 2 + count % 2
        let central = try orderStatistic(middleRank)
        let estimate = try count.isMultiple(of: 2) ? midpoint(central, orderStatistic(middleRank + 1)) : central
        let tails = alternative == .twoSided ? 2.0 : 1.0
        let quantile = Statistics.normalQuantile(1 - (1 - confidence) / tails)
        let cutoff = max(1, Int(floor(middle + 0.5 - quantile * sd)))
        let achieved = 1 - tails * normalTail((middle - Double(cutoff) + 0.5) / sd)
        let lower = try alternative == .less ? nil : orderStatistic(cutoff)
        let upper = try alternative == .greater ? nil : orderStatistic(count - cutoff + 1)
        return Shift(estimate: estimate, lower: lower, upper: upper, achievedConfidence: achieved)
    }
}
