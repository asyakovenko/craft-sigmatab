import Foundation

public enum MoodMedianTest {
    public struct Group: Codable, Equatable, Sendable {
        public let name: String
        public let count: Int
        public let median: Double
        public let below: Int
        public let above: Int
        public let iqr: Double
        public let interval: MedianInterval
        public var included: Bool { count >= 2 }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let groups: [Group]
        public let overallMedian: Double
        public let tiesAbove: Bool
        public let df: Int
        public let test: RankTests.Test
        public let difference: MedianInterval?
        public let missing: Int
        public let diagnostics: NonparametricFits
    }

    public static func fit(response: Column, factor: Column,
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard factor.kind != .dateSerial else {
            throw SigmaError.invalid("Выберите числовой или текстовый столбец групп.")
        }
        let (samples, missing) = try OneWayANOVA.factorSamples(response, factor: factor)
        let eligible = samples.filter { $0.values.count >= 2 }.count
        guard eligible >= 2 else { throw SigmaError.invalid("Нужны хотя бы две группы с двумя или более наблюдениями.") }
        let observations = samples.flatMap(\.values).sorted()
        let overall = RankTests.median(observations)
        let spread = max(abs(observations[0]), abs(observations[observations.count - 1]))
        let tolerance = (4 * Double.ulpOfOne) * spread + (4 * Double.ulpOfOne) * abs(overall)
        let lower = overall - tolerance, upper = overall + tolerance
        let below = observations.prefix { $0 < lower }.count
        let above = observations.count - observations.prefix { $0 <= upper }.count
        let groupCount = samples.count
        let tiesAbove = above < below &&
            (above < observations.count / 3 || (above < groupCount && below >= groupCount))
        guard (tiesAbove ? below : above) >= groupCount else {
            throw SigmaError.invalid("Слишком мало наблюдений по одну сторону от общей медианы.")
        }
        var fittedByLevel: [Cell: Double] = [:]
        var sortedGroups: [[Double]] = []
        let groups = try samples.map { sample in
            try cancellation()
            let sorted = sample.values.sorted()
            let median = RankTests.median(sorted)
            fittedByLevel[sample.level] = median
            sortedGroups.append(sorted)
            let lowCount = tiesAbove ? sorted.prefix { $0 < lower }.count : sorted.prefix { $0 <= upper }.count
            let iqr = quartile(sorted, fraction: 0.75) - quartile(sorted, fraction: 0.25)
            guard iqr.isFinite else { throw Statistics.rangeError }
            return Group(name: sample.level.text, count: sorted.count, median: median,
                         below: lowCount, above: sorted.count - lowCount, iqr: iqr,
                         interval: try MedianInterval.interpolated(sorted, confidence: 0.95))
        }
        let included = groups.filter(\.included)
        let lowTotal = included.reduce(0) { $0 + $1.below }
        let highTotal = included.reduce(0) { $0 + $1.above }
        guard lowTotal > 0, highTotal > 0 else {
            throw SigmaError.invalid("В группах, участвующих в проверке, наблюдения должны быть по обе стороны от медианы.")
        }
        let lowShare = Double(lowTotal) / Double(lowTotal + highTotal)
        let highShare = Double(highTotal) / Double(lowTotal + highTotal)
        let statistic = included.reduce(0.0) { accumulator, group in
            let expectedLow = Double(group.count) * lowShare
            let expectedHigh = Double(group.count) * highShare
            let deviation = Double(group.below) - expectedLow
            return accumulator + deviation * deviation * (1 / expectedLow + 1 / expectedHigh)
        }
        let df = eligible - 1
        let difference = try sortedGroups.count == 2 ? MedianInterval.difference(sortedGroups[0], sortedGroups[1]) : nil
        let fitted = zip(response.values, factor.values).map { observation, level in
            observation == .missing ? nil : fittedByLevel[level]
        }
        return Result(groups: groups, overallMedian: overall, tiesAbove: tiesAbove, df: df,
                      test: RankTests.Test(statistic: statistic, p: try ChiSquare.survival(statistic, df: df)),
                      difference: difference, missing: missing,
                      diagnostics: try NonparametricFits(response: response.numbers, fitted: fitted))
    }

    private static func quartile(_ sorted: [Double], fraction: Double) -> Double {
        let position = max(0, min(Double(sorted.count - 1), fraction * Double(sorted.count + 1) - 1))
        let index = Int(position)
        let weight = position - Double(index)
        let next = min(index + 1, sorted.count - 1)
        return (1 - weight) * sorted[index] + weight * sorted[next]
    }
}
