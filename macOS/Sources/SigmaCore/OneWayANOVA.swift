import Foundation

public enum OneWayANOVA {
    public enum Input: Sendable {
        case stacked(response: Column, factor: Column)
        case separate([Column])
    }

    public enum Method: String, Codable, Sendable, CaseIterable, Identifiable {
        case pooled, welch
        public var id: Self { self }
    }

    public enum Comparison: String, Codable, Sendable, CaseIterable, Identifiable {
        case none, tukey, fisher, gamesHowell
        public var id: Self { self }
    }

    public struct Group: Codable, Equatable, Sendable, Identifiable {
        public let id: Int
        public let name: String
        public let count: Int
        public let mean: Double
        public let sd: Double?
        public let lower: Double
        public let upper: Double
        public internal(set) var letters: [String] = []
    }

    public struct Pair: Codable, Equatable, Sendable, Identifiable {
        public let first: Int
        public let second: Int
        public let difference: Double
        public let standardError: Double
        public let df: Double
        public let lower: Double
        public let upper: Double
        public let p: Double
        public var id: String { "\(first):\(second)" }
        public var significant: Bool { lower > 0 || upper < 0 }
    }

    public struct SumsOfSquares: Codable, Equatable, Sendable {
        public let factor: Double
        public let error: Double
        public var total: Double { factor + error }
        public let pooledSD: Double
        public let rSquared: Double
        public let adjustedRSquared: Double
        public let predictedRSquared: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let method: Method
        public let comparison: Comparison
        public let confidence: Double
        public let groups: [Group]
        public let pairs: [Pair]
        public let missing: Int
        public let dfBetween: Int
        public let dfWithin: Double
        public let f: Double
        public let p: Double
        public let sumsOfSquares: SumsOfSquares?
        public var observations: Int { groups.reduce(0) { $0 + $1.count } }
    }

    private struct GroupSummary {
        let name: String
        let count: Int
        let mean: Double
        let variance: Double?
        var meanVariance: Double { (variance ?? 0) / Double(count) }
    }

    private struct Analysis {
        let f: Double
        let df: Double
        let pooledVariance: Double?
        let sums: SumsOfSquares?
    }

    public static func fit(_ input: Input, method: Method, comparison: Comparison = .none,
                           confidence: Double = 0.95, cancellation: () throws -> Void = {}) throws -> Result {
        guard confidence.isFinite, confidence > 0, confidence < 1 else {
            throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.")
        }
        guard comparison == .none || (method == .welch ? comparison == .gamesHowell : comparison != .gamesHowell) else {
            throw SigmaError.invalid("Выберите метод сравнений для указанной модели дисперсий.")
        }
        let (samples, missing) = try collect(input)
        guard samples.count >= 2, let anchor = samples.first?.values.first else {
            throw SigmaError.invalid("Нужны данные хотя бы для двух групп.")
        }
        let summaries = try samples.map { sample in
            let values = sample.values.map { $0 - anchor }
            let mean = try Statistics.center(values)
            let variance = try values.count > 1 ? Statistics.sampleVariance(values, center: mean) : nil
            return GroupSummary(name: sample.name, count: values.count, mean: mean, variance: variance)
        }
        let analysis = try method == .pooled ? pooled(summaries) : welch(summaries)
        let dfBetween = summaries.count - 1
        let p = try Statistics.fSurvival(analysis.f, numeratorDF: Double(dfBetween), denominatorDF: analysis.df)
        let tail = 1 - confidence
        let sharedT = try analysis.pooledVariance.map { _ in try StudentT.inverseSurvival(tail / 2, df: analysis.df) }
        var groups = try summaries.enumerated().map { id, item in
            let t = try sharedT ?? StudentT.inverseSurvival(tail / 2, df: Double(item.count - 1))
            let variance = analysis.pooledVariance ?? (item.variance ?? 0)
            let margin = t * sqrt(variance / Double(item.count))
            let mean = anchor + item.mean
            let lower = mean - margin, upper = mean + margin
            guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
            return Group(id: id, name: item.name, count: item.count, mean: mean, sd: item.variance.map(sqrt), lower: lower, upper: upper)
        }
        let comparisons = try pairs(summaries, analysis: analysis, comparison: comparison,
                                    sharedT: sharedT, tail: tail, cancellation: cancellation)
        if !comparisons.isEmpty {
            let labels = try letters(groups, pairs: comparisons, cancellation: cancellation)
            for index in groups.indices { groups[index].letters = labels[groups[index].id] ?? [] }
        }
        return Result(method: method, comparison: comparison, confidence: confidence, groups: groups, pairs: comparisons,
                      missing: missing, dfBetween: dfBetween, dfWithin: analysis.df, f: analysis.f, p: p,
                      sumsOfSquares: analysis.sums)
    }

    static func collect(_ input: Input) throws -> ([(name: String, values: [Double])], Int) {
        switch input {
        case .stacked(let response, let factor):
            let (samples, missing) = try factorSamples(response, factor: factor)
            return (samples.map { ($0.level.text, $0.values) }, missing)
        case .separate(let columns):
            guard columns.allSatisfy({ $0.kind == .numeric }), Set(columns.map(\.id)).count == columns.count else {
                throw SigmaError.invalid("Выберите разные числовые столбцы для групп.")
            }
            var missing = 0
            let samples = try columns.map { column in
                let values = try Statistics.observations(column.numbers)
                guard !values.isEmpty else { throw SigmaError.invalid("В группе «\(column.name)» нет наблюдений.") }
                missing += column.values.count - values.count
                return (column.name, values)
            }
            return (samples, missing)
        }
    }

    static func factorSamples(_ response: Column, factor: Column) throws -> ([(level: Cell, values: [Double])], Int) {
        guard response.kind == .numeric, response.id != factor.id, response.values.count == factor.values.count else {
            throw SigmaError.invalid("Выберите числовой отклик и отдельный столбец групп такой же длины.")
        }
        var groups: [Cell: [Double]] = [:]
        var missing = 0
        for (value, level) in zip(response.values, factor.values) {
            if value == .missing || level == .missing { missing += 1; continue }
            guard let number = value.number, number.isFinite, level.number?.isFinite ?? true else { throw Statistics.rangeError }
            groups[level, default: []].append(number)
        }
        return (groups.sorted { Cell.levelPrecedes($0.key, $1.key) }.map { ($0.key, $0.value) }, missing)
    }

    private static func pooled(_ groups: [GroupSummary]) throws -> Analysis {
        let count = groups.reduce(0) { $0 + $1.count }
        let df = count - groups.count
        guard df > 0 else { throw SigmaError.invalid("Нужна хотя бы одна степень свободы ошибки.") }
        let center = groups.reduce(0.0) { $0 + (Double($1.count) / Double(count)) * $1.mean }
        let error = groups.reduce(0.0) { $0 + Double($1.count - 1) * ($1.variance ?? 0) }
        let between = groups.reduce(0.0) { $0 + Double($1.count) * pow($1.mean - center, 2) }
        let total = between + error
        let mse = error / Double(df)
        guard total.isFinite else { throw Statistics.rangeError }
        guard mse > 0 else { throw SigmaError.invalid("Для обычной ANOVA нужна ненулевая вариация внутри групп.") }
        let f = (between / Double(groups.count - 1)) / mse
        guard f.isFinite else { throw Statistics.rangeError }
        let press: Double? = groups.allSatisfy { $0.count > 1 } ? groups.reduce(0.0) { sum, item in
            let adjustment = 1 - 1 / Double(item.count)
            return sum + Double(item.count - 1) * (item.variance ?? 0) / (adjustment * adjustment)
        } : nil
        let sums = SumsOfSquares(factor: between, error: error, pooledSD: sqrt(mse), rSquared: between / total,
                                 adjustedRSquared: max(0, 1 - mse / (total / Double(count - 1))),
                                 predictedRSquared: press.flatMap { $0.isFinite ? max(0, 1 - $0 / total) : nil })
        return Analysis(f: f, df: Double(df), pooledVariance: mse, sums: sums)
    }

    private static func welch(_ groups: [GroupSummary]) throws -> Analysis {
        let variances = groups.map(\.meanVariance)
        guard let least = variances.min(), least > 0 else {
            throw SigmaError.invalid("Для ANOVA Уэлча нужны минимум два значения и ненулевой разброс в каждой группе.")
        }
        let weights = variances.map { least / $0 }
        let totalWeight = weights.reduce(0, +)
        let average = zip(weights, groups).reduce(0.0) { $0 + ($1.0 / totalWeight) * $1.1.mean }
        let correction = zip(weights, groups).reduce(0.0) { $0 + pow(1 - $1.0 / totalWeight, 2) / Double($1.1.count - 1) }
        let count = Double(groups.count)
        let df = (count * count - 1) / (3 * correction)
        let numerator = zip(weights, groups).reduce(0.0) { sum, pair in
            let delta = (pair.1.mean - average) / sqrt(least)
            return sum + pow(sqrt(pair.0) * delta, 2)
        } / (count - 1)
        let f = numerator / (1 + 2 * (count - 2) * correction / (count * count - 1))
        guard f.isFinite, df.isFinite else { throw Statistics.rangeError }
        return Analysis(f: f, df: df, pooledVariance: nil, sums: nil)
    }

    private static func pairs(_ groups: [GroupSummary], analysis: Analysis, comparison: Comparison, sharedT: Double?,
                              tail: Double, cancellation: () throws -> Void) throws -> [Pair] {
        guard comparison != .none else { return [] }
        guard groups.count * (groups.count - 1) / 2 <= WorkbookReading.maxCells / 12 else {
            throw SigmaError.invalid("Число попарных сравнений превышает лимит размера отчёта.")
        }
        let range = StudentizedRange(count: groups.count)
        let sharedQ = try comparison == .tukey ? range.upperQuantile(tail, df: analysis.df, cancellation: cancellation) : nil
        var result: [Pair] = []
        for first in groups.indices {
            for second in 0..<first {
                try cancellation()
                let a = groups[first], b = groups[second]
                let difference = a.mean - b.mean
                let variance: Double
                let df: Double
                if let pooled = analysis.pooledVariance {
                    variance = pooled * (1 / Double(a.count) + 1 / Double(b.count))
                    df = analysis.df
                } else {
                    variance = a.meanVariance + b.meanVariance
                    let divisor = pow(a.meanVariance / variance, 2) / Double(a.count - 1)
                        + pow(b.meanVariance / variance, 2) / Double(b.count - 1)
                    df = 1 / divisor
                }
                let se = sqrt(variance)
                let margin: Double
                let p: Double
                if let sharedT, comparison == .fisher {
                    margin = sharedT * se
                    p = try 2 * StudentT.survival(abs(difference) / se, df: df)
                } else {
                    let critical = try sharedQ ?? range.upperQuantile(tail, df: df, cancellation: cancellation)
                    let rangeSE = se / sqrt(2)
                    margin = critical * rangeSE
                    p = try range.survival(abs(difference) / rangeSE, df: df)
                }
                let lower = difference - margin, upper = difference + margin
                guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
                result.append(Pair(first: first, second: second, difference: difference, standardError: se,
                                   df: df, lower: lower, upper: upper, p: p))
            }
        }
        return result
    }

    private static func letters(_ groups: [Group], pairs: [Pair], cancellation: () throws -> Void) throws -> [Int: [String]] {
        let ranked = groups.sorted { $0.mean == $1.mean ? $0.id < $1.id : $0.mean > $1.mean }.map(\.id)
        return try comparisonLetters(ranked: ranked, different: pairs.filter(\.significant).map { ($0.first, $0.second) },
                                     cancellation: cancellation)
    }

    static func comparisonLetters(ranked: [Int], different: [(Int, Int)], cancellation: () throws -> Void) throws -> [Int: [String]] {
        guard !ranked.isEmpty else { return [:] }
        var subsets = [Set(ranked)]
        for (first, second) in different {
            try cancellation()
            let split = subsets.flatMap { group -> [Set<Int>] in
                if group.contains(first) && group.contains(second) {
                    return [group.subtracting([first]), group.subtracting([second])]
                }
                return [group]
            }
            subsets = []
            for candidate in Set(split).sorted(by: { $0.count > $1.count }) {
                if !subsets.contains(where: { candidate.isSubset(of: $0) }) { subsets.append(candidate) }
            }
            // A compact letter display can grow combinatorially; keep the full pair table if it cannot fit.
            if subsets.count > WorkbookReading.maxCells / ranked.count { return [:] }
        }
        let columns = subsets.map { subset in ranked.indices.filter { subset.contains(ranked[$0]) } }
            .sorted { $0.lexicographicallyPrecedes($1) }
        var result: [Int: [String]] = [:]
        for (index, column) in columns.enumerated() {
            let prefix = String(repeating: "A", count: index / 26)
            let suffix = String(UnicodeScalar(65 + index % 26)!)
            for rank in column { result[ranked[rank], default: []].append(prefix + suffix) }
        }
        return result
    }
}
