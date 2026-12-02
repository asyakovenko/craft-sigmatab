import Foundation

public enum OutlierTest {
    public static let title = "Проверка на выбросы"
    static let graphSection = "OUTLIER · Наблюдения"
    static let graphHeaders = ["Строка", "Значение", "Выброс"]

    public enum Method: String, CaseIterable {
        case grubbs = "G"
        case r10, r11, r12, r20, r21, r22

        public var label: String {
            switch self {
            case .grubbs: "Критерий Граббса"
            case .r10: "Критерий Диксона (Q / r10)"
            default: "Критерий Диксона (\(rawValue))"
            }
        }

        var dixonParameters: (same: Int, opposite: Int)? {
            switch self {
            case .grubbs: nil
            case .r10: (1, 0)
            case .r11: (1, 1)
            case .r12: (1, 2)
            case .r20: (2, 0)
            case .r21: (2, 1)
            case .r22: (2, 2)
            }
        }

        public var sessionClause: String {
            guard let sides = dixonParameters else { return "GRUBBS" }
            return "DIXON \(sides.same) \(sides.opposite)"
        }
    }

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

    static func evaluate(_ observations: [Observation], method: Method, alternative: Alternative,
                         cancellation: () throws -> Void) throws -> Result {
        let count = observations.count
        let dixon = method.dixonParameters
        let minimumCount = dixon.map { $0.same + $0.opposite + 2 } ?? 3
        guard count >= minimumCount else {
            throw SigmaError.invalid("\(method.label) требует как минимум \(minimumCount) наблюдений.")
        }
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
        let lower: Double, upper: Double
        if let dixon {
            let sorted = observations.map(\.value).sorted()
            try cancellation()
            let last = count - 1
            func ratio(_ edge: Double, from endpoint: Double, to reference: Double) -> Double {
                let width = abs(reference - endpoint)
                guard width > 0 else { return -.infinity }
                if width.isFinite { return abs(edge - endpoint) / width }
                return abs(edge / scale - endpoint / scale) / abs(reference / scale - endpoint / scale)
            }
            lower = ratio(sorted[dixon.same], from: minimum.value, to: sorted[last - dixon.opposite])
            upper = ratio(sorted[last - dixon.same], from: maximum.value, to: sorted[dixon.opposite])
        } else {
            lower = (mean - minimum.value / scale) / sd
            upper = (maximum.value / scale - mean) / sd
        }
        let testLower = alternative == .less || (alternative == .twoSided && lower >= upper)
        let statistic = testLower ? lower : upper
        guard statistic.isFinite else { throw SigmaError.invalid("У выбранного отношения Диксона нулевой размах.") }
        let tail: Double
        if let dixon {
            tail = try dixonTail(statistic, count: count, same: dixon.same, opposite: dixon.opposite,
                                 cancellation: cancellation)
        } else {
            let n = Double(count)
            let fraction = (statistic * sqrt(n)) / (n - 1)
            let remainder = (1 - fraction) * (1 + fraction)
            tail = remainder > 0 ? n * (try StudentT.survival(fraction * sqrt((n - 2) / remainder), df: n - 2)) : 0
        }
        let factor = alternative == .twoSided ? 2.0 : 1.0
        let restoredMean = mean * scale, deviation = sd * scale
        guard restoredMean.isFinite, deviation.isFinite else { throw Statistics.rangeError }
        return .init(count: count, mean: restoredMean, deviation: deviation, minimum: minimum.value,
                     maximum: maximum.value, statistic: statistic, p: min(1, tail * factor),
                     candidate: testLower ? minimum : maximum)
    }

    private static func dixonTail(_ r: Double, count: Int, same: Int, opposite: Int,
                                  cancellation: () throws -> Void) throws -> Double {
        if r <= 0 { return 1 }
        if r >= 1 { return 0 }
        let rootTwo = sqrt(2.0)
        func cdf(_ x: Double) -> Double { erfc(-x / rootTwo) / 2 }
        func mass(_ a: Double, _ b: Double) -> Double {
            a >= 0 ? cdf(-a) - cdf(-b) : cdf(b) - cdf(a)
        }
        let insideCount = Double(count - opposite - 2)
        let multiplicity = ((count - opposite - 1)...count).reduce(1.0) { $0 * Double($1) }
            / (opposite == 2 ? 2 : 1)
        // Split at the likely extrema of large normal samples to resolve their narrower densities.
        let limits: [Double] = count <= 100 ? [-12, -4, 0, 4, 12] : [-12, -7, -5, -4, -3, -2, 0, 2, 3, 4, 5, 7, 12]
        let intervals = zip(limits, limits.dropFirst()).map { ToleranceFactors.nodes($0, $1) }
        var result = 0.0
        // Given the two endpoints, at most same - 1 intervening observations can exceed the cutoff.
        for (index, interval) in intervals.enumerated() {
            for (a, weightA) in interval {
                try cancellation()
                let lowerWeight = weightA * exp(-a * a / 2) * pow(cdf(a), Double(opposite))
                func integrate(_ nodes: [(Double, Double)]) -> Double {
                    nodes.reduce(0) { sum, point in
                        let (b, weightB) = point
                        let cutoff = a + (1 - r) * (b - a)
                        let below = mass(a, cutoff)
                        let probability = same == 1 ? pow(below, insideCount)
                            : pow(below, insideCount - 1) * (below + insideCount * mass(cutoff, b))
                        return sum + weightB * exp(-b * b / 2) * probability
                    }
                }
                var conditional = integrate(ToleranceFactors.nodes(a, limits[index + 1]))
                for upper in intervals.dropFirst(index + 1) { conditional += integrate(upper) }
                result += lowerWeight * conditional
            }
        }
        return result * multiplicity / (2 * .pi)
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
