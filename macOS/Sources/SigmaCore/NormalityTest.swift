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
    private static let craftRJ = "RJ · пороги Craft 1"
    public let usesCraftThresholds: Bool
    public var methodLabel: String { usesCraftThresholds ? Self.craftRJ : method.rawValue }

    private static func savedMethod(_ label: String) -> Method? {
        label == craftRJ ? .ryanJoiner : Method(rawValue: label)
    }
    public let count: Int
    public let scale: Scale
    public let plot: NormalProbabilityPlot
    public let pBound: NonnormalProbabilityPlot.Bound?
    // A reduced plot can omit every pair of equal measurements.
    private let hiddenDistinctCount: Int?
    public var hasRepeatedValues: Bool { hiddenDistinctCount != nil || Self.hasVisibleTies(plot) }

    private static func hasVisibleTies(_ plot: NormalProbabilityPlot) -> Bool {
        zip(plot.points, plot.points.dropFirst()).contains { $0.value == $1.value }
    }

    private static let repetitionsTitle = "Повторяющиеся измерения"
    private static let repetitionsHeaders = ["Различных значений"]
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
            let (mean, residual) = try Statistics.sampleCenter(data)
            let sigma = try Statistics.sampleDeviation(data, center: mean, residual: residual)
            guard sigma.isFinite, sigma > 0 else { throw Statistics.rangeError }
            let values = data.map { (($0 - mean) - residual) / sigma }
            (test, bound) = try method == .ryanJoiner
                ? ryanJoiner(values, sorted: data, cancellation: cancellation) : kolmogorovSmirnov(values, cancellation: cancellation)
        }
        let plot = try NormalProbabilityPlot.fit(sorted: data, test: test, adjustedScale: true, medianRank: true,
                                                 cancellation: cancellation)
        let references = Array(Set(probabilities)).sorted().map { p in
            Reference(probability: p, value: plot.mean + Statistics.normalQuantile(p) * plot.sigma)
        }
        guard graphIsFinite(plot, references: references) else { throw Statistics.rangeError }
        var hiddenDistinctCount: Int?
        if data.count > plot.points.count && !hasVisibleTies(plot) {
            var distinct = 1
            for i in data.indices.dropFirst() {
                if i.isMultiple(of: 8192) { try cancellation() }
                if data[i] != data[i - 1] { distinct += 1 }
            }
            if distinct < data.count { hiddenDistinctCount = distinct }
        }
        return .init(column: column.name, graphTitle: graphTitle ?? "Нормальный вероятностный график · " + column.name,
                     method: method, usesCraftThresholds: method == .ryanJoiner && data.count > 1000,
                     count: data.count, scale: scale, plot: plot, pBound: bound,
                     hiddenDistinctCount: hiddenDistinctCount, references: references,
                     labelsReferenceValues: labelsReferenceValues)
    }

    // Quantiles of n*(1-R) at 1%, 5% and 10% under continuous normal sampling.
    // Reproduction and independent validation: Tests/Verification/verify.py.
    private static let craftCutoffs: [(n: Int, distances: [Double])] = [
        (1001, [2.0977829988494867, 1.5477365092351174, 1.3167670010993344]),
        (2000, [2.131944894869808, 1.6055589774509382, 1.3767746725427803]),
        (5000, [2.211962448856718, 1.6760261115738302, 1.4430010888016322]),
        (10000, [2.2373103013112234, 1.7095367282977665, 1.4841699122042364]),
        (20000, [2.277742751517352, 1.7570125886701147, 1.5252097254043755]),
        (50000, [2.3443577255327086, 1.8020270287341649, 1.5702356924951477]),
        (100000, [2.3564881210637045, 1.8494198901658485, 1.619987016157065]),
        (250000, [2.4093910743999665, 1.8800297410401232, 1.6521769082594735]),
        (500000, [2.462179353299172, 1.9227469856386568, 1.6927876017258656]),
        (1000000, [2.435559312289337, 1.9559116087197728, 1.720188912268662])
    ]

    static func craftDistances(_ n: Int) throws -> [Double] {
        guard n >= 1001, let i = craftCutoffs.firstIndex(where: { $0.n >= n }) else {
            throw SigmaError.invalid("Пороги Craft для RJ проверены для выборок от 1 001 до 1 000 000 наблюдений.")
        }
        let high = craftCutoffs[i]
        if high.n == n { return high.distances }
        let low = craftCutoffs[i - 1]
        let t = log(Double(n) / Double(low.n)) / log(Double(high.n) / Double(low.n))
        return zip(low.distances, high.distances).map { $0 + t * ($1 - $0) }
    }

    private static func ryanJoiner(_ values: [Double], sorted: [Double], cancellation: () throws -> Void)
        throws -> (NormalProbabilityPlot.Test, NonnormalProbabilityPlot.Bound?) {
        let n = Double(values.count)
        let craft = values.count > 1000
        var scores = [Double]()
        if craft { scores.reserveCapacity(values.count) }
        var covariance = 0.0, scoreSquares = 0.0
        var start = 0
        while start < values.count {
            try cancellation()
            var end = start + 1
            // Standardizing can round distinct measurements to the same z score.
            while end < values.count, sorted[end] == sorted[start] { end += 1 }
            let rank = (Double(start) + Double(end) + 1) / 2
            let score = Statistics.normalQuantile((rank - 0.375) / (n + 0.25))
            let count = Double(end - start)
            if craft {
                for _ in start..<end { scores.append(score) }
            } else {
                covariance += count * values[start] * score
            }
            scoreSquares += count * score * score
            start = end
        }
        guard scoreSquares > 0 else { throw Statistics.rangeError }
        if craft {
            // Half the squared distance between unit vectors equals 1-R.
            // Avoid losing the tail by subtracting a rounded correlation from 1.
            let norm = sqrt(n - 1), scoreNorm = sqrt(scoreSquares)
            var distance = 0.0
            for i in values.indices {
                if i.isMultiple(of: 8192) { try cancellation() }
                let delta = values[i] / norm - scores[i] / scoreNorm
                distance += delta * delta
            }
            distance *= n / 2
            let critical = try craftDistances(values.count).map { -$0 }
            let (p, bound) = probability(at: -distance, critical: critical, levels: [0.01, 0.05, 0.10])
            return (.init(statistic: max(0, 1 - distance / n), pValue: p), bound)
        }
        let r = min(1, max(0, covariance / sqrt((n - 1) * scoreSquares)))
        let root = sqrt(n)
        let critical: [Double]
        // MtbCore uses the original Ryan–Joiner fit through 50, including 50.
        // The two sample-size conditions in the online help are reversed.
        if n <= 50 {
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

    static func probability(at value: Double, critical: [Double], levels: [Double])
        -> (Double, NonnormalProbabilityPlot.Bound?) {
        let last = critical.count - 1
        // Both tests report p < .01 at the extreme cutoff itself.
        if value < critical[0] { return (levels[0], levels[0] < levels[last] ? .upper : .lower) }
        if value > critical[last] { return (levels[last], levels[last] < levels[0] ? .upper : .lower) }
        if let i = critical.firstIndex(of: value) {
            return (levels[i], levels[i] == 0.01 ? .upper : nil)
        }
        for i in 1...last where value < critical[i] {
            let fraction = (value - critical[i - 1]) / (critical[i] - critical[i - 1])
            return (levels[i - 1] + fraction * (levels[i] - levels[i - 1]), nil)
        }
        return (levels[last], nil)
    }

    public static func probabilityLabel(_ value: Double?, bound: NonnormalProbabilityPlot.Bound? = nil) -> String {
        guard let value else { return "—" }
        if let bound {
            return bound.rawValue + " " + value.formatted(.number.precision(.fractionLength(3...4)))
        }
        if value == 0 { return "< " + 0.001.formatted() }
        if value < 0.001 {
            return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...4)))
        }
        return reportedPValue(value) { $0?.formatted(.number.precision(.fractionLength(3))) ?? "—" }
    }

    public var displayPValue: String {
        let value = pBound == .upper && method == .andersonDarling ? 0.005 : plot.test.pValue
        return Self.probabilityLabel(value, bound: pBound)
    }

    var tables: [MinitabProjectTable] {
        let p = plot.test.pValue
        let probability: Cell = if let pBound, method != .andersonDarling { .text(pBound.rawValue + String(p)) } else { .number(p) }
        var result: [MinitabProjectTable] = [
            .init(section: Self.title, title: Self.summaryTitle, headers: Self.summaryHeaders,
                rows: [[.text(column), .text(methodLabel), .number(Double(count)), .number(plot.mean),
                        .number(plot.sigma), .number(plot.test.statistic), probability, .text(scale.rawValue),
                        .number(labelsReferenceValues ? 1 : 0)]]),
            .init(section: graphTitle, title: Self.pointsTitle, headers: ["Нормальный квантиль", "Измерение"],
                  rows: plot.points.map { [.number($0.quantile), .number($0.value)] })
        ]
        if !references.isEmpty {
            result.append(.init(section: graphTitle, title: Self.referenceTitle, headers: ["Вероятность", "Оценка"],
                                rows: references.map { [.number($0.probability), .number($0.value)] }))
        }
        if let hiddenDistinctCount {
            result.append(.init(section: Self.title, title: Self.repetitionsTitle, headers: Self.repetitionsHeaders,
                                rows: [[.number(Double(hiddenDistinctCount))]]))
        }
        return result
    }

    static func savedInput(in tables: [MinitabProjectTable]) -> String? {
        guard let summary = tables.first(where: { $0.section == title && $0.title == summaryTitle && $0.headers == summaryHeaders }),
              summary.rows.count == 1, let row = summary.rows.first, row.count == summaryHeaders.count,
              case .text(let name) = row[0], !name.isEmpty, savedMethod(row[1].text) != nil else { return nil }
        return name
    }

    public static func read(_ tables: [MinitabProjectTable]) -> Self? {
        guard let row = tables.first(where: { $0.title == summaryTitle })?.rows.first, row.count == 9,
              let points = tables.first(where: { $0.title == pointsTitle }), let title = points.section,
              let method = savedMethod(row[1].text), let count = row[2].number.flatMap({ Int(exactly: $0) }),
              count >= 3, row[1].text != craftRJ || (1001...1_000_000).contains(count),
              points.rows.count == min(600, count), let mean = row[3].number,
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
        let repetitions = tables.filter { $0.title == repetitionsTitle }
        var hiddenDistinctCount: Int?
        if let table = repetitions.first {
            guard repetitions.count == 1, table.section == Self.title, table.headers == repetitionsHeaders,
                  table.rows.count == 1, table.rows[0].count == 1, case .number(let value) = table.rows[0][0],
                  let distinct = Int(exactly: value), coordinates.count <= distinct, distinct < count,
                  !hasVisibleTies(plot) else { return nil }
            hiddenDistinctCount = distinct
        }
        let refs = tables.first(where: { $0.title == referenceTitle })?.rows ?? []
        guard refs.count <= 100 else { return nil }
        let references = refs.compactMap { row -> Reference? in
            guard row.count == 2, let probability = row[0].number, probability > 0, probability < 1,
                  let value = row[1].number, value.isFinite else { return nil }
            return .init(probability: probability, value: value)
        }
        guard references.count == refs.count, graphIsFinite(plot, references: references) else { return nil }
        return .init(column: row[0].text, graphTitle: title, method: method, usesCraftThresholds: row[1].text == craftRJ,
                     count: count, scale: scale, plot: plot,
                     pBound: method == .andersonDarling && p < 0.005 ? .upper : bound,
                     hiddenDistinctCount: hiddenDistinctCount, references: references,
                     labelsReferenceValues: row[8].number == 1)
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
