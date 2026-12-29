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
        let deviation: Double
        let variance: Double?
        let observations: [Double]?
        // The SD shown in worksheet units may have only a few significant bits.
        // Retain its unrounded value in units of the smallest normal number.
        private var smallDeviation: Double?
        private(set) var suppliedDeviation = false

        var momentData: (values: [Double], deviation: Double)? {
            guard let observations else { return nil }
            if let smallDeviation {
                return (observations.map { $0 / Double.leastNormalMagnitude }, smallDeviation)
            }
            return (observations, deviation)
        }

        var logVariance: Double {
            if let variance, variance.isNormal { return log(variance) }
            if let smallDeviation { return 2 * (log(smallDeviation) + log(Double.leastNormalMagnitude)) }
            return 2 * log(deviation)
        }

        func deviationRatio(to other: Sample) -> Double {
            let ratio = (smallDeviation ?? deviation) / (other.smallDeviation ?? other.deviation)
            if (smallDeviation == nil) == (other.smallDeviation == nil) { return ratio }
            return smallDeviation == nil ? ratio / Double.leastNormalMagnitude : ratio * Double.leastNormalMagnitude
        }

        func varianceRatio(to other: Sample) -> Double {
            if let a = variance, let b = other.variance, a.isNormal, b.isNormal { return a / b }
            let ratio = deviationRatio(to: other)
            return ratio * ratio
        }

        var varianceCell: Cell { variance.map(Cell.number) ?? .missing }

        static func warnings(_ samples: [Sample]) -> [String] {
            samples.filter { $0.variance == nil }.map {
                "Выборка «\($0.label)». Дисперсия выходит за числовой диапазон. Расчёт выполнен по стандартному отклонению."
            }
        }

        init(label: String, count: Int, spread: Double, isDeviation: Bool) {
            self.label = label
            self.count = count
            observations = nil
            suppliedDeviation = isDeviation
            deviation = isDeviation ? spread : sqrt(spread)
            let square = isDeviation ? spread * spread : spread
            variance = square.isFinite && (square > 0 || spread == 0) ? square : nil
        }

        init(_ column: Column) throws {
            guard column.kind == .numeric else { throw SigmaError.invalid("Укажите числовые столбцы для ONEV.") }
            let values = try Statistics.observations(column.numbers)
            try self.init(label: column.name, values: values)
        }

        init(label: String, values: [Double]) throws {
            self.label = label
            count = values.count
            observations = values
            variance = try? Statistics.reportedVariance(values)
            if let variance, variance.isNormal {
                deviation = sqrt(variance)
            } else {
                let (mean, residual) = try Statistics.sampleCenter(values)
                deviation = try Statistics.sampleDeviation(values, center: mean, residual: residual)
                if deviation.isSubnormal {
                    let scaled = values.map { $0 / Double.leastNormalMagnitude }
                    smallDeviation = try sqrt(Statistics.sampleMoments(scaled).summary.variance)
                }
            }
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
            [Cell.text($0.label), .number(Double($0.count)), .number($0.deviation), $0.varianceCell]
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
                                 parameters: parameters + Sample.warnings(samples), metrics: [])
        result.minitabTables = tables
        result.minitabSourceColumns = columns
        result.minitabCommandLines = command
        return result
    }

    private static func estimate(_ sample: Sample, options: Options,
                                 cancellation: () throws -> Void) throws -> [Inference] {
        guard sample.count >= 2, sample.count <= Int(Int32.max), sample.deviation >= 0, sample.deviation.isFinite else {
            throw SigmaError.invalid("Укажите не менее двух наблюдений и конечную неотрицательную дисперсию.")
        }
        try cancellation()
        let n = Double(sample.count)
        let df = n - 1
        let logVariance = sample.logVariance
        // Keep the exponent separate so both the test and its interval
        // use the same sum even when a variance underflows or overflows.
        let exponent = sample.deviation == 0 ? 0 : sample.deviation.exponent
        let squares = sample.deviation == 0 ? Decimal(0)
            : try EqualVariances.sumOfSquares(sample, cancellation: cancellation)
        guard let ss = Double(squares.description), ss.isFinite else { throw Statistics.rangeError }
        let tail = (1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1)
        let hasLower = options.alternative != .less
        let hasUpper = options.alternative != .greater
        let scale = options.usesStandardDeviation ? 0.5 : 1.0

        func bound(_ logValue: Double) -> Double? {
            let value = exp(scale * logValue)
            return value.isFinite && (value > 0 || sample.deviation == 0) ? value : nil
        }
        var statistic: Double?
        var p: Double?
        if let hypothesized = options.hypothesis {
            let h = hypothesized.value
            let shift = 2 * exponent - (hypothesized.usesStandardDeviation ? 2 : 1) * h.exponent
            let base = EqualVariances.decimal(h.significand)
            let ratio = squares / (hypothesized.usesStandardDeviation ? base * base : base)
            guard let rounded = Double(ratio.description), rounded.isFinite else { throw Statistics.rangeError }
            let value = Double(sign: .plus, exponent: shift, significand: rounded)
            if value.isFinite, value > 0 || ss == 0 { statistic = value }
            if df <= 2, value < 2 * Double.leastNormalMagnitude {
                // For df=1, F(x) ~ sqrt(2x/π); for df=2, F(x) ~ x/2.
                // The next terms are below the Double range. Apply the
                // two-sided factor before rounding, even if x rounds to zero.
                let extra = options.alternative == .twoSided ? 1 : 0
                let half = shift >> 1
                let lower = df == 1
                    ? Double(sign: .plus, exponent: half + extra,
                             significand: sqrt(rounded * (shift.isMultiple(of: 2) ? 2 : 4) / .pi))
                    : Double(sign: .plus, exponent: shift - 1 + extra, significand: rounded)
                p = options.alternative == .greater ? 1 : lower
            } else {
                // Only comparable scales can straddle a 5% decision boundary.
                let exact = abs(shift) <= 32 ? EqualVariances.scaled(ratio, by: shift) : nil
                let tails = try ChiSquare.gammaTails(value / 2, shape: df / 2, statistic: exact)
                p = probability(lower: tails.lower, upper: tails.upper, alternative: options.alternative)
            }
        }
        func chiBound(upperTail: Bool) throws -> Double? {
            let variance = try ss / ChiSquare.quantile(tail, df: df, upperTail: upperTail)
            let value = options.usesStandardDeviation
                ? Double(sign: .plus, exponent: exponent, significand: sqrt(variance))
                : Double(sign: .plus, exponent: 2 * exponent, significand: variance)
            return value.isFinite && (value > 0 || sample.deviation == 0) ? value : nil
        }
        let chi = Inference(method: "χ²",
                            lower: hasLower ? try chiBound(upperTail: true) : nil,
                            upper: hasUpper ? try chiBound(upperTail: false) : nil,
                            statistic: statistic, degreesOfFreedom: sample.count - 1, p: p)
        guard let (values, deviation) = sample.momentData else { return [chi] }
        guard sample.deviation > 0 else {
            return [Inference(method: "Бонетт", lower: nil, upper: nil, statistic: nil, degreesOfFreedom: nil, p: nil), chi]
        }

        let trim = sample.count > 5 ? Int(n / (2 * sqrt(n - 4))) : 0
        let kept = trim > 0 ? Array(values.sorted().dropFirst(trim).dropLast(trim)) : values
        let (center, residual) = try Statistics.sampleCenter(kept)
        let kurtosis = n / (df * df) * values.reduce(0.0) { $0 + pow((($1 - center) - residual) / deviation, 4) }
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
