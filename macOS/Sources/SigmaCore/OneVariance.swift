import Foundation

enum OneVariance {
    static let title = "Оценка и проверка одной дисперсии"
    private static let settingsSection = "Craft SigmaTab · ONEV"

    static func exportSettings(_ report: AnalysisRun) -> MinitabProjectTable? {
        guard report.title == title, !report.parameters.isEmpty else { return nil }
        return .init(section: settingsSection, title: "Параметры теста", headers: ["Параметр"],
                     rows: report.parameters.map { [.text($0)] })
    }

    static func savedDetails(in tables: [MinitabProjectTable]) -> (inputs: [String], parameters: [String], settings: MinitabProjectTable?)? {
        let matches = tables.filter { $0.section == title && $0.title == "Описательная статистика"
            && $0.headers == ["Выборка", "N", "Стандартное отклонение", "Дисперсия"] }
        guard matches.count == 1, let samples = matches.first, (try? samples.validate()) != nil,
              !samples.rows.isEmpty else { return nil }
        let inputs = samples.rows.compactMap { row -> String? in
            if case .text(let label) = row[0] { return label }; return nil
        }
        guard inputs.count == samples.rows.count else { return nil }
        let candidates = tables.filter { $0.section == settingsSection && $0.title == "Параметры теста" && $0.headers == ["Параметр"] }
        guard candidates.count <= 1 else { return nil }
        let settings = candidates.first
        guard settings.map({ (try? $0.validate()) != nil && !$0.rows.isEmpty && $0.rows.allSatisfy {
            if case .text = $0[0] { return true }; return false
        } }) ?? true else { return nil }
        let parameters = settings?.rows.compactMap { row -> String? in
            if case .text(let value) = row[0] { return value }; return nil
        } ?? []
        return (inputs, parameters, settings)
    }

    struct Hypothesis {
        let value: Double
        let usesStandardDeviation: Bool

        var symbol: String { usesStandardDeviation ? "σ" : "σ²" }
        var logVariance: Double { log(value) * (usesStandardDeviation ? 2 : 1) }
    }

    struct Options {
        var hypothesis: Hypothesis?
        var usesStandardDeviation = false
        var confidence = 0.95
        var alternative = Alternative.twoSided
    }

    struct Sample {
        let label: String
        let count: Int
        let variance: Double
        let observations: [Double]?

        init(label: String, count: Int, variance: Double, observations: [Double]? = nil) {
            self.label = label
            self.count = count
            self.variance = variance
            self.observations = observations
        }

        init(_ column: Column) throws {
            guard column.kind == .numeric else { throw SigmaError.invalid("Укажите числовые столбцы для ONEV.") }
            let values = try Statistics.observations(column.numbers)
            let variance = try Statistics.sampleVariance(values, center: Statistics.center(values))
            self.init(label: column.name, count: values.count, variance: variance, observations: values)
        }
    }

    struct Inference {
        let method: String
        let lower: Double?
        let upper: Double?
        let statistic: Double?
        let degreesOfFreedom: Int?
        let p: Double?
    }

    static func report(_ samples: [Sample], options: Options, sheet: Worksheet, columns: [String],
                       command: [String], cancellation: () throws -> Void) throws -> AnalysisRun {
        guard options.confidence > 0, options.confidence < 1 else {
            throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.")
        }
        if let hypothesis = options.hypothesis, !(hypothesis.value.isFinite && hypothesis.value > 0) {
            throw SigmaError.invalid("При H₀ задайте положительную дисперсию или стандартное отклонение.")
        }

        let statisticRows = samples.map {
            [Cell.text($0.label), .number(Double($0.count)), .number(sqrt($0.variance)), .number($0.variance)]
        }
        var intervals: [[Cell]] = []
        var tests: [[Cell]] = []
        func numeric(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        for sample in samples {
            let methods = try estimate(sample, options: options, cancellation: cancellation)
            for method in methods {
                intervals.append([.text(sample.label), .text(method.method), numeric(method.lower), numeric(method.upper)])
                if options.hypothesis != nil {
                    tests.append([.text(sample.label), .text(method.method), numeric(method.statistic),
                                  numeric(method.degreesOfFreedom.map(Double.init)), numeric(method.p)])
                }
            }
        }
        let symbol = options.usesStandardDeviation ? "σ" : "σ²"
        let confidence = options.confidence.formatted(.percent)
        var tables = [
            MinitabProjectTable(section: title, title: "Описательная статистика",
                                headers: ["Выборка", "N", "Стандартное отклонение", "Дисперсия"], rows: statisticRows),
            MinitabProjectTable(section: title, title: "\(confidence) ДИ для \(symbol)",
                                headers: ["Выборка", "Метод", "Нижняя граница", "Верхняя граница"], rows: intervals)
        ]
        var parameters = ["Доверие \(confidence)", "Интервал для \(symbol)",
                          "χ² предполагает нормальное распределение"]
        if let hypothesis = options.hypothesis {
            parameters += ["H₀ \(hypothesis.symbol) = \(hypothesis.value)",
                           "H₁ \(hypothesis.symbol) \(options.alternative.symbol) \(hypothesis.value)"]
            tables.append(MinitabProjectTable(section: title, title: "Проверка гипотезы",
                                              headers: ["Выборка", "Метод", "Статистика", "DF", "p-value"], rows: tests))
        }
        var result = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: samples.map(\.label),
                                 parameters: parameters, metrics: [])
        result.minitabTables = tables
        result.minitabSourceColumns = columns
        result.minitabCommandLines = command
        return result
    }

    private static func estimate(_ sample: Sample, options: Options,
                                 cancellation: () throws -> Void) throws -> [Inference] {
        guard sample.count >= 2, sample.count <= Int(Int32.max), sample.variance >= 0, sample.variance.isFinite else {
            throw SigmaError.invalid("Укажите не менее двух наблюдений и конечную неотрицательную дисперсию.")
        }
        try cancellation()
        let n = Double(sample.count)
        let df = n - 1
        let logVariance = log(sample.variance)
        let logSumOfSquares = logVariance + log(df)
        let tail = (1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1)
        let hasLower = options.alternative != .less
        let hasUpper = options.alternative != .greater
        let scale = options.usesStandardDeviation ? 0.5 : 1.0

        func bound(_ logValue: Double) -> Double? {
            let value = exp(scale * logValue)
            return value.isFinite ? value : nil
        }
        var statistic: Double?
        var p: Double?
        if let hypothesized = options.hypothesis {
            let value = exp(logSumOfSquares - hypothesized.logVariance)
            if value.isFinite { statistic = value }
            let tails = try ChiSquare.gammaTails(value / 2, shape: df / 2)
            p = probability(lower: tails.lower, upper: tails.upper, alternative: options.alternative)
        }
        let chi = Inference(method: "χ²",
                            lower: hasLower ? try bound(logSumOfSquares - log(ChiSquare.quantile(tail, df: df, upperTail: true))) : nil,
                            upper: hasUpper ? try bound(logSumOfSquares - log(ChiSquare.quantile(tail, df: df))) : nil,
                            statistic: statistic, degreesOfFreedom: sample.count - 1, p: p)
        guard let values = sample.observations else { return [chi] }
        guard sample.variance > 0 else {
            return [Inference(method: "Бонетт", lower: nil, upper: nil, statistic: nil, degreesOfFreedom: nil, p: nil), chi]
        }

        let trim = sample.count > 5 ? Int(n / (2 * sqrt(n - 4))) : 0
        let center = try Statistics.center(trim > 0 ? Array(values.sorted().dropFirst(trim).dropLast(trim)) : values)
        let deviation = sqrt(sample.variance)
        let kurtosis = n / (df * df) * values.reduce(0.0) { $0 + pow(($1 - center) / deviation, 4) }
        let se = sqrt((kurtosis - (n - 3) / n) / df)
        guard se.isFinite, se > 0 else { throw Statistics.rangeError }
        let critical = -Statistics.normalQuantile(tail)

        func logFactor(_ score: Double, upper: Bool) -> Double {
            let denominator = 1 - score / n
            return -log(denominator) + (upper ? 1 : -1) * score * se / denominator
        }
        func bonettTail(_ ratio: Double, upper: Bool) -> Double {
            var low = upper ? -39.0 : max(-39, n * (1 - n * se))
            var high = min(39, n.nextDown)
            // The lower bound can have a maximum. The larger root gives the smaller tail area.
            if !upper, ratio >= logFactor(low, upper: false) { return 1 }
            for _ in 0..<64 {
                let mid = low + (high - low) / 2
                let value = logFactor(mid, upper: upper)
                if upper ? value < ratio : value > ratio { low = mid } else { high = mid }
            }
            return erfc((low + high) / (2 * sqrt(2))) / 2
        }
        let bonettP = options.hypothesis.map { hypothesized in
            let ratio = hypothesized.logVariance - logVariance
            return probability(lower: bonettTail(ratio, upper: true), upper: bonettTail(ratio, upper: false),
                               alternative: options.alternative)
        }
        let bonett = Inference(method: "Бонетт",
                               lower: hasLower && critical < n ? bound(logVariance + logFactor(critical, upper: false)) : nil,
                               upper: hasUpper && critical < n ? bound(logVariance + logFactor(critical, upper: true)) : nil,
                               statistic: nil, degreesOfFreedom: nil, p: bonettP)
        return [bonett, chi]
    }

    private static func probability(lower: Double, upper: Double, alternative: Alternative) -> Double {
        switch alternative {
        case .twoSided: min(1, 2 * min(lower, upper))
        case .less: lower
        case .greater: upper
        }
    }
}
