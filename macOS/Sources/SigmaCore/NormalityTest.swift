import Foundation

public struct NormalityTest: Equatable, Sendable {
    static let title = "Проверка нормальности"
    private static let summaryTitle = "Сводка проверки нормальности"
    private static let summaryHeaders = ["Переменная", "Метод", "N", "Среднее", "Стандартное отклонение",
                                         "Статистика", "p-value", "Шкала Y", "Подписи процентилей"]
    public static let pointsTitle = "Точки нормального вероятностного графика"
    public static let referenceTitle = "Процентили нормального вероятностного графика"

    public enum Method: String, CaseIterable, Sendable {
        case andersonDarling = "AD", ryanJoiner = "RJ", kolmogorovSmirnov = "KS"

        public var label: String {
            switch self {
            case .andersonDarling: "Андерсон — Дарлинг"
            case .ryanJoiner: "Райан — Джойнер"
            case .kolmogorovSmirnov: "Колмогоров — Смирнов"
            }
        }
    }

    public enum Scale: String, CaseIterable, Codable, Sendable {
        case percent = "PERCENT", probability = "PROBABILITY", scores = "SCORES"

        public var label: String {
            switch self {
            case .percent: "Процент"
            case .probability: "Вероятность"
            case .scores: "Нормальный квантиль"
            }
        }
    }

    public struct Reference: Equatable, Sendable {
        public let probability: Double
        public let value: Double
    }

    public let column: String
    public let graphTitle: String
    public let method: Method
    public let count: Int
    public let scale: Scale
    public let plot: NormalProbabilityPlot
    public let pBound: NonnormalProbabilityPlot.Bound?
    public let references: [Reference]
    public let labelsReferenceValues: Bool

    static func fit(_ column: Column, method: Method, scale: Scale, graphTitle: String?,
                    probabilities: [Double], labelsReferenceValues: Bool,
                    cancellation: () throws -> Void) throws -> Self {
        let data = column.sampleNumbers.compactMap { $0 }.sorted()
        guard column.kind == .numeric, data.count >= 3, data.first != data.last else {
            throw SigmaError.invalid("Для NORMTEST нужны как минимум три числовых наблюдения с ненулевым разбросом.")
        }
        guard probabilities.count <= 100, probabilities.allSatisfy({ $0 > 0 && $0 < 1 }) else {
            throw SigmaError.invalid("Укажите до 100 процентов строго между границами шкалы.")
        }
        let test: NormalProbabilityPlot.Test
        let bound: NonnormalProbabilityPlot.Bound?
        switch method {
        case .andersonDarling:
            test = try NormalProbabilityPlot.evaluate(sorted: data, cancellation: cancellation)
            bound = test.pValue < 0.005 ? .upper : nil
        case .ryanJoiner, .kolmogorovSmirnov:
            let (sample, residual) = try Statistics.sampleMoments(data)
            let sigma = sqrt(sample.variance)
            guard sigma.isFinite, sigma > 0 else { throw Statistics.rangeError }
            let values = data.map { (($0 - sample.mean) - residual) / sigma }
            (test, bound) = try method == .ryanJoiner
                ? ryanJoiner(values, cancellation: cancellation) : kolmogorovSmirnov(values, cancellation: cancellation)
        }
        let plot = try NormalProbabilityPlot.fit(sorted: data, test: test, adjustedScale: true, medianRank: true,
                                                 cancellation: cancellation)
        let references = Array(Set(probabilities)).sorted().map { p in
            Reference(probability: p, value: plot.mean + Statistics.normalQuantile(p) * plot.sigma)
        }
        guard graphIsFinite(plot, references: references) else { throw Statistics.rangeError }
        return .init(column: column.name, graphTitle: graphTitle ?? "Нормальный вероятностный график · " + column.name,
                     method: method, count: data.count, scale: scale, plot: plot, pBound: bound,
                     references: references, labelsReferenceValues: labelsReferenceValues)
    }

    private static func ryanJoiner(_ values: [Double], cancellation: () throws -> Void)
        throws -> (NormalProbabilityPlot.Test, NonnormalProbabilityPlot.Bound?) {
        let n = Double(values.count)
        var covariance = 0.0, scoreSquares = 0.0
        var start = 0
        while start < values.count {
            try cancellation()
            var end = start + 1
            while end < values.count, values[end] == values[start] { end += 1 }
            let rank = (Double(start) + Double(end) + 1) / 2
            let score = Statistics.normalQuantile((rank - 0.375) / (n + 0.25))
            let count = Double(end - start)
            covariance += count * values[start] * score
            scoreSquares += count * score * score
            start = end
        }
        guard scoreSquares > 0 else { throw Statistics.rangeError }
        let r = min(1, max(0, covariance / sqrt((n - 1) * scoreSquares)))
        let root = sqrt(n)
        let critical: [Double]
        if n >= 50 {
            critical = [0.9963 - 0.0211 / root - 1.4106 / n + 3.1791 / (n * n),
                        1.0063 - 0.1288 / root - 0.6118 / n + 1.3505 / (n * n),
                        1.0071 - 0.1371 / root - 0.3682 / n + 0.7780 / (n * n)]
        } else {
            critical = [0.999040 + 0.0362180 / root - 2.52631 / n + 4.36612 / (n * root),
                        0.999494 + 0.0177805 / root - 1.77265 / n + 3.55823 / (n * root),
                        0.999878 - 0.0009991 / root - 1.26149 / n + 2.22173 / (n * root)]
        }
        let (p, bound) = probability(at: r, critical: critical, levels: [0.01, 0.05, 0.10])
        return (.init(statistic: r, pValue: p), bound)
    }

    private static func kolmogorovSmirnov(_ values: [Double], cancellation: () throws -> Void)
        throws -> (NormalProbabilityPlot.Test, NonnormalProbabilityPlot.Bound?) {
        let n = Double(values.count)
        var d = 0.0
        for (index, value) in values.enumerated() {
            if index.isMultiple(of: 8192) { try cancellation() }
            let cdf = erfc(-value / sqrt(2)) / 2
            d = max(d, (Double(index) + 1) / n - cdf, cdf - Double(index) / n)
        }
        let root = sqrt(n)
        let (p, bound) = probability(at: d * (root - 0.01 + 0.85 / root),
                                     critical: [0.775, 0.819, 0.895, 0.995, 1.035], levels: [0.15, 0.10, 0.05, 0.025, 0.01])
        return (.init(statistic: d, pValue: p), bound)
    }

    private static func probability(at value: Double, critical: [Double], levels: [Double])
        -> (Double, NonnormalProbabilityPlot.Bound?) {
        let last = critical.count - 1
        if value < critical[0] { return (levels[0], levels[0] < levels[last] ? .upper : .lower) }
        if value > critical[last] { return (levels[last], levels[last] < levels[0] ? .upper : .lower) }
        for i in 1...last where value <= critical[i] {
            let fraction = (value - critical[i - 1]) / (critical[i] - critical[i - 1])
            return (levels[i - 1] + fraction * (levels[i] - levels[i - 1]), nil)
        }
        return (levels[last], nil)
    }

    public var displayPValue: String {
        let value = pBound == .upper && method == .andersonDarling ? 0.005 : plot.test.pValue
        return (pBound?.rawValue ?? "") + value.formatted(.number.precision(.fractionLength(3)))
    }

    var tables: [MinitabProjectTable] {
        let p = plot.test.pValue
        let probability: Cell = if let pBound, method != .andersonDarling { .text(pBound.rawValue + String(p)) } else { .number(p) }
        var result: [MinitabProjectTable] = [
            .init(section: Self.title, title: Self.summaryTitle, headers: Self.summaryHeaders,
                rows: [[.text(column), .text(method.rawValue), .number(Double(count)), .number(plot.mean),
                        .number(plot.sigma), .number(plot.test.statistic), probability, .text(scale.rawValue),
                        .number(labelsReferenceValues ? 1 : 0)]]),
            .init(section: graphTitle, title: Self.pointsTitle, headers: ["Нормальный квантиль", "Измерение"],
                  rows: plot.points.map { [.number($0.quantile), .number($0.value)] })
        ]
        if !references.isEmpty {
            result.append(.init(section: graphTitle, title: Self.referenceTitle, headers: ["Вероятность", "Оценка"],
                                rows: references.map { [.number($0.probability), .number($0.value)] }))
        }
        return result
    }

    static func savedInput(in tables: [MinitabProjectTable]) -> String? {
        guard let summary = tables.first(where: { $0.section == title && $0.title == summaryTitle && $0.headers == summaryHeaders }),
              summary.rows.count == 1, let row = summary.rows.first, row.count == summaryHeaders.count,
              case .text(let name) = row[0], !name.isEmpty, Method(rawValue: row[1].text) != nil else { return nil }
        return name
    }

    public static func read(_ tables: [MinitabProjectTable]) -> Self? {
        guard let row = tables.first(where: { $0.title == summaryTitle })?.rows.first, row.count == 9,
              let points = tables.first(where: { $0.title == pointsTitle }), let title = points.section,
              let method = Method(rawValue: row[1].text), let count = row[2].number.flatMap({ Int(exactly: $0) }),
              count >= 3, points.rows.count == min(600, count), let mean = row[3].number,
              let sigma = row[4].number, let statistic = row[5].number, let scale = Scale(rawValue: row[7].text) else { return nil }
        let text = row[6].text
        let bound = text.first.flatMap { NonnormalProbabilityPlot.Bound(rawValue: String($0)) }
        guard let p = row[6].number ?? (bound == nil ? nil : Double(text.dropFirst())) else { return nil }
        let coordinates = points.rows.enumerated().compactMap { index, row -> NormalProbabilityPlot.Point? in
            guard row.count == 2, let quantile = row[0].number, let value = row[1].number else { return nil }
            return .init(id: index, quantile: quantile, value: value)
        }
        let plot = NormalProbabilityPlot(test: .init(statistic: statistic, pValue: p), mean: mean, sigma: sigma, points: coordinates)
        guard coordinates.count == points.rows.count, plot.valid,
              zip(coordinates, coordinates.dropFirst()).allSatisfy({ $0.quantile < $1.quantile && $0.value <= $1.value }) else { return nil }
        let refs = tables.first(where: { $0.title == referenceTitle })?.rows ?? []
        guard refs.count <= 100 else { return nil }
        let references = refs.compactMap { row -> Reference? in
            guard row.count == 2, let probability = row[0].number, probability > 0, probability < 1,
                  let value = row[1].number, value.isFinite else { return nil }
            return .init(probability: probability, value: value)
        }
        guard references.count == refs.count, graphIsFinite(plot, references: references) else { return nil }
        return .init(column: row[0].text, graphTitle: title, method: method, count: count, scale: scale, plot: plot,
                     pBound: method == .andersonDarling && p < 0.005 ? .upper : bound,
                     references: references, labelsReferenceValues: row[8].number == 1)
    }

    private static func graphIsFinite(_ plot: NormalProbabilityPlot, references: [Reference]) -> Bool {
        let estimates = references.map(\.value)
        guard let first = plot.points.first, let last = plot.points.last,
              estimates.allSatisfy(\.isFinite) else { return false }
        let scores = references.map { Statistics.normalQuantile($0.probability) }
        let minScore = min(-2.33, first.quantile, scores.min() ?? 0)
        let maxScore = max(2.33, last.quantile, scores.max() ?? 0)
        let low = min(first.value, plot.mean + minScore * plot.sigma, estimates.min() ?? plot.mean)
        let high = max(last.value, plot.mean + maxScore * plot.sigma, estimates.max() ?? plot.mean)
        return (high - low).isFinite && (low - 0.06 * (high - low)).isFinite && (high + 0.06 * (high - low)).isFinite
    }
}
