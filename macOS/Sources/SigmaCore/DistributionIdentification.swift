import Foundation

public enum DistributionIdentification {
    public static let title = "Подбор распределения"
    public static let defaultPercentiles = [0.135, 0.5, 1, 2, 5, 10, 25, 50, 75, 90, 95, 98, 99, 99.5, 99.865]

    public enum Model: String, CaseIterable, Codable, Identifiable, Sendable {
        case normal = "NORMAL", boxCox = "BOXCOX"
        case lognormal = "LNORMAL", shiftedLognormal = "TLNORMAL", exponential = "EXPONENTIAL", shiftedExponential = "TEXPONENTIAL"
        case weibull = "WEIBULL", shiftedWeibull = "TWEIBULL", smallestExtreme = "SEXTREMEVALUE", largestExtreme = "LEXTREMEVALUE"
        case gamma = "GAMMA", shiftedGamma = "TGAMMA", logistic = "LOGISTIC", loglogistic = "LLOGISTIC", shiftedLoglogistic = "TLLOGISTIC"
        case johnson = "JOHNSON"

        public var id: Self { self }
        public var isTransformation: Bool { self == .boxCox || self == .johnson }
        var distribution: CapabilityDistribution? { CapabilityDistribution(rawValue: rawValue) }
        public var name: String {
            if let distribution { return distribution.title }
            if self == .boxCox { return "Бокс — Кокс" }
            return self == .johnson ? "Джонсон" : "Нормальное"
        }

        var nested: CapabilityDistribution? {
            switch self {
            case .shiftedLognormal: .lognormal
            case .shiftedExponential: .exponential
            case .shiftedWeibull: .weibull
            case .shiftedGamma: .gamma
            case .shiftedLoglogistic: .loglogistic
            default: nil
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var models = Model.allCases
        public var lambda: Double?
        public var johnsonCriterion = 0.01
        public var confidence = 0.95
        public var showIntervals = true
        public var separate = false
        public var descriptive = true
        public var fitTests = true
        public var estimates = true
        public var percentiles: [Double] = []

        public init() {}

        var valid: Bool {
            !models.isEmpty && Set(models).count == models.count
                && (lambda.map { (-5...5).contains($0) } ?? true)
                && johnsonCriterion > 0 && johnsonCriterion < 1
                && confidence > 0 && (1 + confidence) / 2 < 1
                && percentiles.count <= 100 && Set(percentiles).count == percentiles.count
                && percentiles.allSatisfy { $0 > 0 && $0 <= 100 }
        }
    }

    public struct Percentile: Codable, Equatable, Identifiable, Sendable {
        public let percent: Double
        public let value: Double?
        public var standardError: Double? = nil
        public var lower: Double? = nil
        public var upper: Double? = nil
        public var id: Double { percent }

        var valid: Bool {
            percent > 0 && percent <= 100 && [value, lower, upper].allSatisfy { $0?.isFinite ?? true }
                && (standardError.map { $0.isFinite && $0 >= 0 } ?? true)
                && (lower == nil) == (upper == nil) && (lower ?? -.infinity) <= (upper ?? .infinity)
        }
    }

    public struct Sample: Codable, Equatable, Sendable {
        public let count: Int
        public let missing: Int
        public let mean: Double
        public let sigma: Double
        public let median: Double
        public let minimum: Double
        public let maximum: Double
        public let skewness: Double?
        public let kurtosis: Double?

        var valid: Bool {
            (2...WorkbookReading.maxCells).contains(count) && (0...(WorkbookReading.maxCells - count)).contains(missing)
                && [mean, sigma, median, minimum, maximum].allSatisfy(\.isFinite) && sigma >= 0
                && minimum <= median && median <= maximum && [skewness, kurtosis].allSatisfy { $0?.isFinite ?? true }
        }
    }

    public enum Fit: Codable, Equatable, Sendable {
        case normal(NormalProbabilityPlot)
        case flexible(CapabilityDistribution.Fit, NonnormalProbabilityPlot)
        case unavailable(String)
    }

    public struct Candidate: Codable, Equatable, Identifiable, Sendable {
        public let model: Model
        public let fit: Fit
        public let likelihoodRatioP: Double?
        public let percentiles: [Percentile]
        public var id: Model { model }

        public var statistic: Double? {
            switch fit {
            case .normal(let plot): plot.test.statistic
            case .flexible(_, let plot): plot.statistic
            case .unavailable: nil
            }
        }
        public var pValue: Double? {
            switch fit {
            case .normal(let plot): plot.test.pValue
            case .flexible(_, let plot): plot.pValue
            case .unavailable: nil
            }
        }
        public var pBound: NonnormalProbabilityPlot.Bound? {
            if case .flexible(_, let plot) = fit { return plot.pBound }
            return nil
        }

        fileprivate func valid(with options: Options, count: Int) -> Bool {
            if let likelihoodRatioP, model.nested == nil || !(0...1).contains(likelihoodRatioP) { return false }
            switch fit {
            case .unavailable(let reason): return !reason.isEmpty && percentiles.isEmpty && likelihoodRatioP == nil
            case .normal(let plot):
                guard model.distribution == nil, plot.valid, plot.points.allSatisfy({ $0.id < count }) else { return false }
            case .flexible(let distribution, let plot):
                guard distribution.valid, distribution.distribution == model.distribution, plot.valid(count: count),
                      (plot.percentiles ?? []) == percentiles else { return false }
            }
            return percentiles.map(\.percent) == options.percentiles && percentiles.allSatisfy(\.valid)
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let inputs: [String]
        private let inputIDs: [String]
        public let options: Options
        public let sample: Sample
        public let candidates: [Candidate]
        public let lambda: Double?
        public let johnson: JohnsonTransformation.Selection?

        fileprivate init(columns: [Column], options: Options, sample: Sample, candidates: [Candidate],
                         lambda: Double?, johnson: JohnsonTransformation.Selection?) {
            inputs = columns.map(\.name)
            inputIDs = columns.map(\.id)
            self.options = options
            self.sample = sample
            self.candidates = candidates
            self.lambda = lambda
            self.johnson = johnson
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: DistributionIdentification.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], distributionIdentification: self)
        }

        public func transformed(_ model: Model, from columns: [Column]) throws -> [Column] {
            guard columns.map(\.id) == inputIDs else { return [] }
            let transform: (Double) -> Double
            if model == .boxCox, let lambda { transform = { DistributionIdentification.power($0, lambda: lambda) } }
            else if model == .johnson, let johnson { transform = johnson.parameters.transformed }
            else { return [] }
            return try columns.map { column in
                let values = try column.sampleNumbers.map { value -> Cell in
                    guard let value else { return .missing }
                    let transformed = transform(value)
                    guard transformed.isFinite else { throw Statistics.rangeError }
                    return .number(transformed)
                }
                return Column(id: "", name: "\(column.name) · \(model.name)", kind: .numeric, values: values)
            }
        }

        public func transformed(_ model: Model, from sheet: Worksheet) throws -> [Column] {
            try transformed(model, from: inputIDs.compactMap { id in sheet.columns.first { $0.id == id } })
        }

        public var significanceColumns: [Column] {
            let names = Column(id: "", name: "Распределение", kind: .text, values: candidates.map { .text($0.model.name) })
            let probabilities = Column(id: "", name: "P-значение", kind: .numeric, values: candidates.map { $0.pValue.map(Cell.number) ?? .missing })
            let likelihood = Column(id: "", name: "P отношения правдоподобий", kind: .numeric,
                                    values: candidates.map { $0.likelihoodRatioP.map(Cell.number) ?? .missing })
            return [names, probabilities, likelihood]
        }

        func validate() throws {
            guard !inputs.isEmpty, inputIDs.count == inputs.count, sample.valid, options.valid,
                  candidates.map(\.model) == options.models, candidates.allSatisfy({ $0.valid(with: options, count: sample.count) }),
                  lambda.map({ (-5...5).contains($0) && options.models.contains(.boxCox) }) ?? true,
                  johnson.map({ $0.valid && options.models.contains(.johnson) }) ?? true else {
                throw SigmaError.invalid("Повреждён отчёт подбора распределений.")
            }
        }
    }

    public static func fit(_ columns: [Column], grouping: NormalCapability.Grouping, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid else { throw SigmaError.invalid("Проверьте модели, параметры преобразований и процентили.") }
        let layout = try NormalCapabilityDispersion.layout(columns, grouping: grouping)
        let data = try Statistics.observations(layout.data)
        let sorted = data.sorted(), sample = try describe(sorted, missing: layout.data.count - sorted.count)
        guard sample.sigma > 0 else { throw SigmaError.invalid("Для подбора нужны различающиеся значения.") }
        var lambda: Double?, johnson: JohnsonTransformation.Selection?
        var fits: [CapabilityDistribution: CapabilityDistribution.Fit] = [:]
        func distributionFit(_ distribution: CapabilityDistribution) throws -> CapabilityDistribution.Fit {
            if let model = fits[distribution] { return model }
            let model = try distribution.fit(data, fixed: nil, threshold: nil, historical: nil, cancellation: cancellation)
            fits[distribution] = model
            return model
        }
        var candidates: [Candidate] = []
        for model in options.models {
            try cancellation()
            do {
                if let distribution = model.distribution {
                    if distribution == .exponential && sample.minimum <= 0 {
                        throw SigmaError.invalid("Для однопараметрического экспоненциального распределения нужны положительные измерения.")
                    }
                    let raw = try distributionFit(distribution)
                    let fitted: CapabilityDistribution.Fit
                    if distribution == .lognormal, let loc = raw[.location], let scale = raw[.scale] {
                        let adjusted = scale * sqrt(Double(data.count) / Double(data.count - 1))
                        fitted = CapabilityDistribution.Fit(distribution, [loc, adjusted], logCenter: raw.logCenter)
                    } else { fitted = raw }
                    let plot = try NonnormalProbabilityPlot.fit(data, model: fitted, options: .init(),
                        confidence: options.confidence, plotIntervals: options.showIntervals,
                        requestedPercentiles: options.percentiles, cancellation: cancellation)
                    var ratio: Double?
                    if let smaller = model.nested {
                        do {
                            let baseline = try distributionFit(smaller)
                            let improvement = data.reduce(0) { $0 + (raw.logDensity($1) - baseline.logDensity($1)) }
                            if improvement.isFinite { ratio = try ChiSquare.survival(max(0, 2 * improvement), df: 1) }
                        } catch is SigmaError {
                            // The smaller model may exclude observations below its support.
                        }
                    }
                    candidates.append(Candidate(model: model, fit: .flexible(fitted, plot), likelihoodRatioP: ratio,
                                                percentiles: plot.percentiles ?? []))
                    continue
                }
                let transformed: (values: [Double], origin: Double), test: NormalProbabilityPlot.Test?
                var powerEstimate: Double?, johnsonEstimate: JohnsonTransformation.Selection?
                switch model {
                case .boxCox:
                    guard sample.minimum > 0 else { throw SigmaError.invalid("Для Бокса — Кокса нужны положительные измерения.") }
                    let chosen = try options.lambda ?? estimatedPower(layout, cancellation: cancellation)
                    transformed = try NormalCapability.probabilitySample(sorted, lambda: chosen)
                    test = nil
                    powerEstimate = chosen
                case .johnson:
                    let search = try JohnsonTransformation.search(sorted, criterion: options.johnsonCriterion,
                        compareTransformation: true, cancellation: cancellation)
                    guard let selected = search.best else { throw SigmaError.invalid("Подходящее преобразование Джонсона не найдено.") }
                    transformed = try NormalCapability.probabilitySample(sorted, johnson: selected.parameters)
                    test = selected.test
                    johnsonEstimate = selected
                default:
                    transformed = (sorted, 0)
                    test = nil
                }
                let plot = try NormalProbabilityPlot.fit(sorted: transformed.values, test: test, adjustedScale: true,
                                                         medianRank: true, displayOrigin: transformed.origin, cancellation: cancellation)
                if let powerEstimate { lambda = powerEstimate }
                if let johnsonEstimate { johnson = johnsonEstimate }
                candidates.append(normalCandidate(model, plot: plot, options: options, count: data.count))
            } catch let error as SigmaError {
                candidates.append(Candidate(model: model, fit: .unavailable(error.localizedDescription),
                                            likelihoodRatioP: nil, percentiles: []))
            }
        }
        let result = Result(columns: columns, options: options, sample: sample, candidates: candidates, lambda: lambda, johnson: johnson)
        try result.validate()
        return result
    }

    private static func normalCandidate(_ model: Model, plot: NormalProbabilityPlot, options: Options, count: Int) -> Candidate {
        let multiplier = Statistics.normalQuantile((1 + options.confidence) / 2)
        let percentiles = options.percentiles.map { percent in
            guard percent < 100 else { return Percentile(percent: percent, value: nil) }
            let score = Statistics.normalQuantile(percent / 100)
            let value = plot.mean + plot.sigma * score
            let error = plot.sigma * sqrt((1 + score * score / 2) / Double(count))
            let margin = multiplier * error
            guard [value, error, value - margin, value + margin].allSatisfy(\.isFinite) else {
                return Percentile(percent: percent, value: nil)
            }
            return Percentile(percent: percent, value: value, standardError: error, lower: value - margin, upper: value + margin)
        }
        return Candidate(model: model, fit: .normal(plot), likelihoodRatioP: nil, percentiles: percentiles)
    }

    private static func power(_ value: Double, lambda: Double) -> Double {
        lambda == 0 ? log(value) : pow(value, lambda)
    }

    private static func estimatedPower(_ layout: NormalCapabilityDispersion.Layout, cancellation: () throws -> Void) throws -> Double {
        let method: NormalCapability.Estimator = layout.individuals ? .averageMovingRange : .pooled
        let optimal = try NormalCapabilityDispersion.boxCox(layout, method: method, options: .init(), cancellation: cancellation)
        return (2 * optimal).rounded() / 2
    }

    static func describe(_ sorted: [Double], missing: Int) throws -> Sample {
        guard sorted.count >= 2, let min = sorted.first, let max = sorted.last else {
            throw SigmaError.invalid("Для подбора распределения нужны как минимум два измерения.")
        }
        let n = Double(sorted.count)
        let (center, residual) = try Statistics.sampleCenter(sorted)
        let sigma = try Statistics.sampleDeviation(sorted, center: center, residual: residual)
        let median = sorted[(sorted.count - 1) / 2] / 2 + sorted[sorted.count / 2] / 2
        if sigma == 0 {
            return Sample(count: sorted.count, missing: missing, mean: center, sigma: 0, median: median,
                          minimum: min, maximum: max, skewness: nil, kurtosis: nil)
        }
        var third = 0.0, fourth = 0.0
        for value in sorted {
            let z = ((value - center) - residual) / sigma, square = z * z
            third += square * z
            fourth += square * square
        }
        let skewness = n > 2 ? n / ((n - 1) * (n - 2)) * third : nil
        let kurtosis = n > 3 ? n * (n + 1) * fourth / ((n - 1) * (n - 2) * (n - 3))
            - 3 * (n - 1) * (n - 1) / ((n - 2) * (n - 3)) : nil
        return Sample(count: sorted.count, missing: missing, mean: center, sigma: sigma, median: median,
                      minimum: min, maximum: max, skewness: skewness, kurtosis: kurtosis)
    }
}

extension DistributionIdentification.Sample {
    var summaryTable: MinitabProjectTable {
        .init(section: nil, title: "Исходные данные",
              headers: ["N", "Пропуски", "Среднее", "Ст. откл.", "Медиана", "Мин.", "Макс.", "Асимметрия", "Эксцесс"],
              rows: [[.number(Double(count)), .number(Double(missing)), .number(mean), .number(sigma),
                      .number(median), .number(minimum), .number(maximum),
                      skewness.map(Cell.number) ?? .missing, kurtosis.map(Cell.number) ?? .missing]])
    }
}

extension DistributionIdentification.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        var tables = options.descriptive ? [sample.summaryTable] : []
        var tests = [[Cell]](), parameters = [[Cell]](), failures = [[Cell]](), percentiles = [[Cell]]()
        for candidate in candidates {
            let name = Cell.text(candidate.model.name)
            switch candidate.fit {
            case .unavailable(let reason):
                failures.append([name, .text(reason)])
                continue
            case .normal(let plot):
                parameters.append([name, .number(plot.mean), .missing, .number(plot.sigma), .missing])
            case .flexible(let fit, _):
                parameters.append([name, number(fit[.location]), number(fit[.shape]), number(fit[.scale]), number(fit[.threshold])])
            }
            tests.append([name, number(candidate.statistic), candidate.pBound.map { .text($0.rawValue) } ?? .missing,
                          number(candidate.pValue), number(candidate.likelihoodRatioP)])
            for point in candidate.percentiles {
                percentiles.append([name, .number(point.percent), number(point.value), number(point.standardError),
                                    number(point.lower), number(point.upper)])
            }
        }
        if options.fitTests, !tests.isEmpty {
            tables.append(.init(section: nil, title: "Проверка согласия",
                                headers: ["Распределение", "AD", "Знак p", "p", "p отношения правдоподобий"], rows: tests))
        }
        if options.estimates, !parameters.isEmpty {
            tables.append(.init(section: nil, title: "Оценки параметров",
                                headers: ["Распределение", "Положение", "Форма", "Масштаб", "Порог"], rows: parameters))
        }
        if let lambda {
            tables.append(.init(section: nil, title: "Бокс — Кокс", headers: ["λ"], rows: [[.number(lambda)]]))
        }
        if let johnson { tables.append(johnson.parameterTable) }
        if !failures.isEmpty {
            tables.append(.init(section: nil, title: "Недоступные модели", headers: ["Распределение", "Причина"], rows: failures))
        }
        if !percentiles.isEmpty {
            let level = String(format: "%.15g%%", options.confidence * 100)
            tables.append(.init(section: nil, title: "Процентили",
                                headers: ["Распределение", "%", "Оценка", "Ст. ошибка", "Нижняя " + level, "Верхняя " + level],
                                rows: percentiles))
        }
        return tables
    }
}
