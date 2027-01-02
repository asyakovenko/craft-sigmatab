import Foundation

public enum ToleranceIntervals {
    public enum Side: Int, CaseIterable, Codable, Identifiable, Sendable {
        case lower = -1, both = 0, upper = 1
        public var id: Self { self }
        public var title: String {
            switch self {
            case .lower: "Нижняя граница"
            case .both: "Две границы"
            case .upper: "Верхняя граница"
            }
        }
    }

    public enum Section: String, CaseIterable, Codable, Sendable {
        case method = "TMETHOD", statistics = "TSTATISTICS", estimates = "TESTIMATE", interval = "TTOLINTERVAL"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var side = Side.both
        public var coverage = 0.95
        public var confidence = 0.95
        public var distribution: CapabilityDistribution?
        public var distributionFreeOnly = false
        public var sections = Set(Section.allCases)
        public var plot = true
        public init() {}

        public var modelName: String {
            distributionFreeOnly ? "Непараметрический" : distribution?.title ?? "Нормальный"
        }

        var valid: Bool {
            coverage > 0 && coverage < 1 && confidence > 0 && confidence < 1
                && (distribution.map { ToleranceIntervals.distributions.contains($0) } ?? true)
                && (!distributionFreeOnly || distribution == nil)
        }
    }

    public static let distributions: [CapabilityDistribution] = [
        .weibull, .lognormal, .exponential, .gamma, .smallestExtreme, .largestExtreme, .logistic, .loglogistic
    ]
    public static let title = "Толерантные интервалы"

    public struct Limits: Codable, Equatable, Sendable {
        public let lower: Double?
        public let upper: Double?
        public let achievedConfidence: Double?

        func valid(_ side: Side) -> Bool {
            (side == .upper ? lower == nil : lower?.isFinite == true)
                && (side == .lower ? upper == nil : upper?.isFinite == true)
                && (lower ?? -.infinity) <= (upper ?? .infinity)
                && (achievedConfidence.map { (0...1).contains($0) } ?? true)
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let label: String
        public let input: String?
        public let options: Options
        public let count: Int
        public let missing: Int
        public let mean: Double
        public let sigma: Double
        public let parametric: Limits?
        public let nonparametric: Limits?
        public let lowerFactor: Double?
        public let upperFactor: Double?
        public let distribution: CapabilityDistribution.Fit?
        public let histogram: [HistogramBin]
        public let normalPlot: NormalProbabilityPlot?
        public let nonnormalPlot: NonnormalProbabilityPlot?

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: "\(ToleranceIntervals.title) · \(label)", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: input.map { [$0] } ?? [],
                        metrics: [], toleranceIntervals: self)
        }

        func validate() throws {
            guard options.valid, count >= 2, missing >= 0, mean.isFinite, sigma.isFinite, sigma >= 0,
                  !label.isEmpty, (parametric == nil) == options.distributionFreeOnly,
                  (nonparametric == nil) == (input == nil), distribution?.distribution == options.distribution,
                  parametric?.valid(options.side) ?? options.distributionFreeOnly,
                  nonparametric?.valid(options.side) ?? (input == nil),
                  nonparametric == nil || nonparametric?.achievedConfidence != nil,
                  lowerFactor?.isFinite ?? true, upperFactor?.isFinite ?? true,
                  distribution?.valid ?? (options.distribution == nil),
                  histogram.count <= 30,
                  histogram.allSatisfy({ $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper && $0.count >= 0 }),
                  normalPlot?.valid ?? true, nonnormalPlot?.valid(count: count) ?? true else {
                throw SigmaError.invalid("Повреждён отчёт толерантных интервалов.")
            }
        }
    }

    public static func fit(_ column: Column, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let data = column.sampleNumbers
        let values = try Statistics.observations(data).sorted()
        guard values.count >= 2 else { throw SigmaError.invalid("Нужны хотя бы два числовых наблюдения.") }
        let (mean, residual) = try Statistics.sampleCenter(values)
        let sd = try Statistics.sampleDeviation(values, center: mean, residual: residual)
        return try calculate(count: values.count, mean: mean, residual: residual, sigma: sd, values: values,
                             missing: data.count - values.count, label: column.name, input: column.id,
                             options: options, cancellation: cancellation)
    }

    public static func fit(count: Int, mean: Double, sigma: Double, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.distribution == nil, !options.distributionFreeOnly else {
            throw SigmaError.invalid("Для сводных данных доступен нормальный метод.")
        }
        return try calculate(count: count, mean: mean, residual: 0, sigma: sigma, values: [], missing: 0,
                             label: "Сводные данные", input: nil, options: options, cancellation: cancellation)
    }

    private static func calculate(count: Int, mean: Double, residual: Double, sigma: Double,
                                  values: [Double], missing: Int,
                                  label: String, input: String?, options: Options,
                                  cancellation: () throws -> Void) throws -> Result {
        try cancellation()
        guard (2...WorkbookReading.maxCells).contains(count), mean.isFinite, sigma.isFinite, sigma >= 0, options.valid else {
            throw SigmaError.invalid("Проверьте размер выборки, стандартное отклонение, покрытие и уровень доверия.")
        }
        if !options.distributionFreeOnly, sigma == 0 {
            throw SigmaError.invalid("Для параметрического интервала нужны различающиеся значения.")
        }
        let model = try options.distribution?.fit(values, fixed: nil, threshold: nil, historical: nil, cancellation: cancellation)
        let interval: Limits?
        let factors: (Double?, Double?)
        if options.distributionFreeOnly {
            (interval, factors) = (nil, (nil, nil))
        } else if let model {
            (interval, factors) = try nonnormal(values, model: model, mean: mean, options: options, cancellation: cancellation)
        } else {
            (interval, factors) = try normal(count: count, mean: mean, residual: residual, sigma: sigma, options: options)
        }
        let ranked = try values.isEmpty ? nil : orderStatistics(values, options: options)
        let showData = options.plot && !values.isEmpty
        let histogram = try showData ? Statistics.histogram(values.map(Optional.some)) : []
        let normalPlot = try showData && model == nil && !options.distributionFreeOnly
            ? NormalProbabilityPlot.fit(sorted: values, adjustedScale: true, medianRank: true, cancellation: cancellation) : nil
        let nonnormalPlot = try showData ? model.map {
            try NonnormalProbabilityPlot.fit(values, model: $0, options: .init(), plotIntervals: false, cancellation: cancellation)
        } : nil
        let result = Result(label: label, input: input, options: options, count: count, missing: missing,
                            mean: mean, sigma: sigma, parametric: interval, nonparametric: ranked,
                            lowerFactor: factors.0, upperFactor: factors.1, distribution: model,
                            histogram: histogram, normalPlot: normalPlot, nonnormalPlot: nonnormalPlot)
        try result.validate()
        return result
    }

    private static func normal(count: Int, mean: Double, residual: Double, sigma: Double, options: Options)
        throws -> (Limits, (Double?, Double?)) {
        let factor = try ToleranceFactors.normal(count: count, coverage: options.coverage, confidence: options.confidence,
                                                both: options.side == .both)
        let lower = options.side == .upper ? nil : factor
        let upper = options.side == .lower ? nil : factor
        return (Limits(lower: lower.map { mean + residual.addingProduct(-$0, sigma) },
                       upper: upper.map { mean + residual.addingProduct($0, sigma) },
                       achievedConfidence: nil), (lower, upper))
    }

    private static func nonnormal(_ values: [Double], model: CapabilityDistribution.Fit, mean: Double, options: Options,
                                  cancellation: () throws -> Void) throws -> (Limits, (Double?, Double?)) {
        let n = values.count
        let side = options.side, p = options.coverage, c = options.confidence
        if model.distribution == .lognormal || model.distribution == .gamma {
            let logarithmic = model.distribution == .lognormal
            let transformed = values.map { logarithmic ? log($0) : cbrt($0) }
            let (center, residual) = try Statistics.sampleCenter(transformed)
            let sd = try sqrt(Statistics.sampleVariance(transformed, center: center, residual: residual))
            let (limits, factors) = try normal(count: n, mean: center, residual: residual, sigma: sd, options: options)
            func inverse(_ x: Double) -> Double { logarithmic ? exp(x) : max(0, x * x * x) }
            return (Limits(lower: limits.lower.map(inverse), upper: limits.upper.map(inverse), achievedConfidence: nil),
                    factors)
        }
        if model.distribution == .exponential {
            let (low, high) = try ToleranceFactors.exponential(count: n, coverage: p, confidence: c, side: side)
            return (Limits(lower: low.map { $0 * mean }, upper: high.map { $0 * mean }, achievedConfidence: nil),
                    (low, high))
        }
        guard let fittedScale = model[.scale] else { throw Statistics.rangeError }
        let weibull = model.distribution == .weibull
        let flip = model.distribution == .largestExtreme
        let logged = model.distribution == .loglogistic
        let center = (model[.location] ?? 0) * (flip ? -1 : 1)
        let scale = weibull ? 1 / (model[.shape] ?? 1) : fittedScale
        let standardized = values.map {
            if weibull { return model.weibullLogRatio($0, scale: fittedScale) / scale }
            return ((logged ? log($0) : flip ? -$0 : $0) - center) / scale
        }
        let mappedSide = flip ? (Side(rawValue: -side.rawValue) ?? .both) : side
        let factors: (Double?, Double?)
        if model.distribution == .logistic || model.distribution == .loglogistic {
            factors = try ToleranceFactors.logistic(standardized: standardized, coverage: p, confidence: c,
                                                   side: mappedSide, cancellation: cancellation)
        } else {
            factors = try ToleranceFactors.extreme(standardized: standardized, coverage: p, confidence: c,
                                                  side: mappedSide, cancellation: cancellation)
        }
        func inverse(_ factor: Double) -> Double {
            if weibull { return model.weibullValue(scale * factor, scale: fittedScale) }
            let bound = center + scale * factor
            return logged ? exp(bound) : flip ? -bound : bound
        }
        let bounds = flip ? (factors.1.map(inverse), factors.0.map(inverse)) : (factors.0.map(inverse), factors.1.map(inverse))
        return (Limits(lower: bounds.0, upper: bounds.1, achievedConfidence: nil),
                flip ? (factors.1, factors.0.map { -$0 }) : (factors.0.map { -$0 }, factors.1))
    }

    private static func orderStatistics(_ x: [Double], options: Options) throws -> Limits {
        let n = x.count, target = options.confidence, tail = 1 - options.coverage
        let both = options.side == .both
        func confidence(_ trim: Int) throws -> Double {
            let span = both ? n - 1 - 2 * trim : n - trim
            return try StudentT.regularizedBeta(tail, a: Double(n + 1 - span), b: Double(span))
        }
        var lo = 0, hi = both ? (n - 2) / 2 : n - 1
        while lo < hi {
            let mid = lo + (hi - lo + 1) / 2
            if try confidence(mid) >= target { lo = mid } else { hi = mid - 1 }
        }
        return Limits(lower: options.side == .upper ? nil : x[lo], upper: options.side == .lower ? nil : x[n - lo - 1],
                      achievedConfidence: try confidence(lo))
    }
}

extension ToleranceIntervals.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        var tables: [MinitabProjectTable] = []
        if options.sections.contains(.method) {
            tables.append(.init(section: nil, title: "Метод",
                                headers: ["Распределение", "Покрытие, %", "Доверие, %", "Тип интервала"],
                                rows: [[.text(options.modelName), .number(100 * options.coverage),
                                        .number(100 * options.confidence), .text(options.side.title)]]))
        }
        if options.sections.contains(.statistics) {
            tables.append(.init(section: nil, title: "Статистика",
                                headers: ["N", "Пропусков", "Среднее", "Станд. отклонение"],
                                rows: [[.number(Double(count)), .number(Double(missing)), .number(mean), .number(sigma)]]))
        }
        if options.sections.contains(.estimates), let distribution {
            tables.append(.init(section: nil, title: "Оценки параметров · \(options.modelName)",
                                headers: distribution.distribution.parameters.map(\.rawValue),
                                rows: [distribution.distribution.parameters.map { distribution[$0].map(Cell.number) ?? .missing }]))
        }
        if options.sections.contains(.interval) {
            var headers = ["Метод"]
            if options.side != .upper { headers.append("Нижняя граница") }
            if options.side != .lower { headers.append("Верхняя граница") }
            if nonparametric != nil { headers.append("Достигнутое доверие, %") }
            func row(_ name: String, _ limits: ToleranceIntervals.Limits) -> [Cell] {
                var cells: [Cell] = [.text(name)]
                if let lower = limits.lower { cells.append(.number(lower)) }
                if let upper = limits.upper { cells.append(.number(upper)) }
                if nonparametric != nil {
                    cells.append(limits.achievedConfidence.map { .number(100 * $0) } ?? .missing)
                }
                return cells
            }
            var rows: [[Cell]] = []
            if let parametric { rows.append(row(options.modelName, parametric)) }
            if let nonparametric { rows.append(row("Непараметрический", nonparametric)) }
            tables.append(.init(section: nil, title: "Границы толерантного интервала", headers: headers, rows: rows))
        }
        return tables
    }
}
