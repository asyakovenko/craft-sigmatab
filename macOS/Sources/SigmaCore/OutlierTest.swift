import Foundation

public enum OutlierTest {
    public static let title = "Проверка на выбросы"
    static let graphSection = "OUTLIER · Наблюдения"
    static let graphHeaders = ["Строка", "Значение", "Выброс"]

    struct Observation {
        let index: Int
        let value: Double
    }

    struct Result {
        let count: Int
        let mean: Double
        let deviation: Double
        let minimum: Double
        let maximum: Double
        let statistic: Double
        let p: Double
        let candidate: Observation

        func outlier(alpha: Double) -> Observation? { p < alpha ? candidate : nil }
    }

    static func grubbs(_ observations: [Observation], alternative: Alternative,
                       cancellation: () throws -> Void) throws -> Result {
        let count = observations.count
        guard count >= 3 else { throw SigmaError.invalid("Для критерия Граббса нужно не менее трёх наблюдений.") }
        let first = observations[0]
        var minimum = first, maximum = first
        for (index, observation) in observations.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            guard observation.value.isFinite else { throw Statistics.rangeError }
            if observation.value < minimum.value { minimum = observation }
            if observation.value > maximum.value { maximum = observation }
        }
        guard maximum.value > minimum.value else { throw SigmaError.invalid("Для расчёта требуется ненулевая выборочная вариация.") }
        let scale = max(abs(minimum.value), abs(maximum.value))
        let values = observations.map { $0.value / scale }
        let mean = try Statistics.center(values)
        let sd = sqrt(try Statistics.sampleVariance(values, center: mean))
        guard sd > 0 else { throw SigmaError.invalid("Для расчёта требуется ненулевая выборочная вариация.") }
        let lower = mean - minimum.value / scale, upper = maximum.value / scale - mean
        let candidate: Observation
        switch alternative {
        case .less: candidate = minimum
        case .greater: candidate = maximum
        case .twoSided: candidate = lower >= upper ? minimum : maximum
        }
        let g = abs(candidate.value / scale - mean) / sd
        let n = Double(count)
        let fraction = (g * sqrt(n)) / (n - 1)
        let remainder = (1 - fraction) * (1 + fraction)
        let tail = remainder > 0
            ? try StudentT.survival(fraction * sqrt((n - 2) / remainder), df: n - 2) : 0
        let factor = alternative == .twoSided ? 2.0 : 1.0
        let restoredMean = mean * scale, deviation = sd * scale
        guard restoredMean.isFinite, deviation.isFinite else { throw Statistics.rangeError }
        return .init(count: count, mean: restoredMean, deviation: deviation, minimum: minimum.value,
                     maximum: maximum.value, statistic: g, p: min(1, n * tail * factor), candidate: candidate)
    }

    public struct Plot {
        public struct Point {
            public let row: Int
            public let value: Double
            public let outlier: Bool
        }

        public let label: String
        public let points: [Point]

        public init?(table: MinitabProjectTable) {
            guard table.section == graphSection, table.headers == graphHeaders, let label = table.title,
                  (3...WorkbookReading.maxCells / 3).contains(table.rows.count) else { return nil }
            let points = table.rows.compactMap { row -> Point? in
                guard row.count == 3, let number = row[0].number, let index = Int(exactly: number),
                      index > 0, let value = row[1].number, value.isFinite,
                      let flagged = row[2].number, flagged == 0 || flagged == 1 else { return nil }
                return .init(row: index, value: value, outlier: flagged == 1)
            }
            guard points.count == table.rows.count, points.filter(\.outlier).count <= 1 else { return nil }
            self.label = label
            self.points = points
        }
    }
}
