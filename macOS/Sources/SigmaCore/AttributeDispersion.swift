import Foundation

public struct AttributeDispersion: Codable, Equatable, Sendable {
    public enum Model: String, Codable, Sendable { case binomial, poisson }
    public enum Classification: Sendable { case underdispersed, withinLimits, overdispersed }

    public struct Point: Codable, Equatable, Identifiable, Sendable {
        public let subgroup: Int
        public let transformed: Double
        public let normalQuantile: Double
        public let inFit: Bool
        public var id: Int { subgroup }
    }

    public let model: Model
    public let points: [Point]
    public let missing: Int
    public let rate: Double
    public let expected: Double
    public let observed: Double
    public let upper: Double
    public let intercept: Double
    public let slope: Double

    public var metrics: [AnalysisMetric] {
        [AnalysisMetric("Выборок", Double(subgroups)),
         AnalysisMetric("Пропущено выборок", Double(missing)),
         AnalysisMetric("Точек в регрессии", Double(fitCount)),
         AnalysisMetric(model == .binomial ? "Доля дефектных изделий" : "Дефекты на единицу", rate),
         AnalysisMetric("Наблюдаемый разброс", observed),
         AnalysisMetric("Ожидаемый разброс", expected)]
    }

    public var lower: Double { 0.6 }
    public var ratio: Double { observed / expected }
    public var subgroups: Int { points.count }
    public var fitCount: Int { points.count(where: \.inFit) }
    public var classification: Classification {
        if ratio < lower { return .underdispersed }
        if ratio > upper { return .overdispersed }
        return .withinLimits
    }
    public var recommendedChart: ControlChartKind {
        switch (model, classification) {
        case (.binomial, .withinLimits): .p
        case (.poisson, .withinLimits): .u
        case (.binomial, _): .laneyP
        case (.poisson, _): .laneyU
        }
    }
}

extension ControlCharts {
    public static func diagnoseDispersion(_ model: AttributeDispersion.Model, counts: [Double?],
                                          sizes: [Double?]) throws -> AttributeDispersion {
        try diagnoseDispersion(model, counts: counts, sizes: sizes, estimation: nil)
    }

    static func diagnoseDispersion(_ model: AttributeDispersion.Model, counts: [Double?],
                                   sizes: [Double?], estimation: EstimationSelection?) throws -> AttributeDispersion {
        let binomial = model == .binomial
        var rows = try attributeRows(counts: counts, sizes: sizes, binomial: binomial)
        var excluded = 0
        if let estimation {
            // Keep original subgroup numbers on the plot and count only missing selected pairs.
            for index in rows.indices where !estimation.uses(index + 1) {
                rows[index] = nil
                excluded += 1
            }
        }
        let valid = rows.compactMap { $0 }
        let n = Double(valid.count)
        guard n >= 3 else { throw SigmaError.invalid("Для диагностики нужны хотя бы три заполненные выборки.") }
        let meanSize = try Statistics.center(valid.map(\.exposure))
        let meanCount = try Statistics.center(valid.map(\.count))
        guard meanCount > 0 else { throw SigmaError.invalid("Диагностика требует хотя бы одного зарегистрированного дефекта.") }
        let transformed = rows.enumerated().compactMap { index, row -> (index: Int, value: Double)? in
            guard let row else { return nil }
            let adjusted = row.rate * meanSize
            let value = binomial ? asin(sqrt((adjusted + 0.375) / (meanSize + 0.75)))
                : sqrt(adjusted) + sqrt(adjusted + 1)
            return (index: index + 1, value: value)
        }
        guard transformed.allSatisfy({ $0.value.isFinite }) else { throw Statistics.rangeError }
        let ordered = transformed.sorted { $0.value < $1.value }
        let q1 = quartile(0.25, in: ordered), q3 = quartile(0.75, in: ordered)
        guard q1 < q3 else { throw noVariation }
        var points: [AttributeDispersion.Point] = []
        var central: [(x: Double, y: Double)] = []
        var start = 0
        while start < ordered.count {
            let value = ordered[start].value
            var end = start + 1
            while end < ordered.count, ordered[end].value == value { end += 1 }
            let inFit = (q1...q3).contains(value)
            if inFit {
                let rank = (Double(start + 1) + Double(end)) / 2
                let score = Statistics.normalQuantile((rank - 0.375) / (n + 0.25))
                central.append(contentsOf: repeatElement((x: value, y: score), count: end - start))
            }
            for index in start..<end {
                let probability = (Double(index + 1) - 0.3) / (n + 0.4)
                points.append(AttributeDispersion.Point(subgroup: ordered[index].index, transformed: value,
                                                        normalQuantile: Statistics.normalQuantile(probability), inFit: inFit))
            }
            start = end
        }
        let fit = try fitCentralPoints(central)
        let expected = binomial ? 0.5 / sqrt(meanSize) : 1
        let observed = 1 / fit.slope
        let upper = binomial ? exp(0.185 + 5.62 / n + 0.274 / meanCount)
            : exp(0.182 + 5.75 / n + 0.195 / meanCount)
        let rate = meanCount / meanSize
        guard [observed, observed / expected, rate, upper].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return AttributeDispersion(model: model, points: points, missing: counts.count - excluded - valid.count,
                                   rate: rate, expected: expected, observed: observed, upper: upper,
                                   intercept: fit.intercept, slope: fit.slope)
    }

    private static func quartile(_ p: Double, in ordered: [(index: Int, value: Double)]) -> Double {
        let position = p * Double(ordered.count + 1) - 1
        let lower = Int(position.rounded(.down))
        let fraction = position - Double(lower)
        let a = ordered[lower].value, b = ordered[min(lower + 1, ordered.count - 1)].value
        return a + fraction * (b - a)
    }

    private static func fitCentralPoints(_ values: [(x: Double, y: Double)]) throws -> (intercept: Double, slope: Double) {
        guard let first = values.first, let last = values.last, first.x < last.x else { throw noVariation }
        let spread = last.x - first.x
        let x = try Statistics.center(values.map(\.x)), y = try Statistics.center(values.map(\.y))
        var sumXY = 0.0, sumXX = 0.0
        for value in values {
            let delta = (value.x - x) / spread
            sumXY += delta * (value.y - y)
            sumXX += delta * delta
        }
        let slope = (sumXY / sumXX) / spread
        let intercept = y - slope * x
        guard slope > 0, slope.isFinite, intercept.isFinite else { throw noVariation }
        return (intercept, slope)
    }

    private static let noVariation = SigmaError.invalid("В центральной половине выборок нужны хотя бы два разных значения.")
}
