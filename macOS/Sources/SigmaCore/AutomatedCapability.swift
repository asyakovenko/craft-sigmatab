import Foundation

public enum AutomatedCapability {
    public static let title = "Автоматическая оценка пригодности"
    typealias Model = DistributionIdentification.Model

    public enum Method: Codable, Hashable, Identifiable, Sendable {
        case parametric(DistributionIdentification.Model)
        case nonparametric

        public static let ordered: [Self] = [
            Model.normal, .weibull, .lognormal, .smallestExtreme, .largestExtreme, .gamma, .logistic, .loglogistic,
            .exponential, .shiftedWeibull, .shiftedLognormal, .shiftedGamma, .shiftedLoglogistic, .shiftedExponential,
            .boxCox, .johnson
        ].map(Self.parametric) + [.nonparametric]

        public var id: String {
            if case .parametric(let model) = self { return model.rawValue }
            return "NPAR"
        }

        public var name: String {
            if case .parametric(let model) = self { return model.name }
            return "Непараметрический"
        }

        var model: Model? {
            if case .parametric(let model) = self { return model }
            return nil
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var lower: Double?
        public var upper: Double?
        public var target: Double?
        public var alpha = 0.05
        public var tolerance = 6.0
        public var automatic = true
        public var preferred: Method?
        public var lambda: Double?
        public var johnson: JohnsonTransformation.Parameters?
        public var naming = NonparametricCapability.Naming.sixSigma
        public var method = NonnormalCapability.Method.zScore
        public var percent = false
        public var confidence = NormalCapability.Confidence.none
        public var confidenceLevel = 0.95
        public var showGraph = true
        public var graphTitle: String?
        public var windowTitle: String?

        public init(lower: Double? = nil, upper: Double? = nil) {
            self.lower = lower
            self.upper = upper
        }

        public var multiplier: Double { percent ? 100 : 1_000_000 }
        public var units: String { percent ? "%" : "PPM" }

        var valid: Bool {
            guard (lower != nil || upper != nil), [lower, upper, target].allSatisfy({ $0?.isFinite ?? true }),
                  automatic || preferred != nil, (0.01...0.25).contains(alpha), tolerance > 0, tolerance <= 8,
                  confidenceLevel > 0, confidenceLevel < 1,
                  lambda.map({ (-5...5).contains($0) && preferred == .parametric(.boxCox) }) ?? true,
                  johnson.map({ $0.valid && preferred == .parametric(.johnson) }) ?? true else { return false }
            if let lower, let upper { return upper > lower && (upper - lower).isFinite }
            return true
        }
    }

    private enum Input: Codable, Equatable, Sendable {
        case size(Int), identifiers(String), acrossRows

        init(_ grouping: NormalCapability.Grouping) {
            switch grouping {
            case .size(let size): self = .size(size)
            case .identifiers(let column): self = .identifiers(column.id)
            case .acrossRows: self = .acrossRows
            }
        }

        func resolve(in sheet: Worksheet) throws -> NormalCapability.Grouping {
            switch self {
            case .size(let size): return .size(size)
            case .acrossRows: return .acrossRows
            case .identifiers(let id):
                guard let column = sheet.columns.first(where: { $0.id == id }) else {
                    throw SigmaError.invalid("Столбец меток подгрупп удалён.")
                }
                return .identifiers(column)
            }
        }
    }

    public enum Analysis: Codable, Equatable, Sendable {
        case normal(NormalCapability.Result)
        case nonnormal(NonnormalCapability.Result)
        case nonparametric(NonparametricCapability.Result)

        var overall: Double? {
            switch self {
            case .normal(let result): result.overall?.spread?.estimate
            case .nonnormal(let result): result.pp
            case .nonparametric(let result): result.cnp
            }
        }

        var overallCentered: Double? {
            switch self {
            case .normal(let result): result.overall?.centered?.estimate
            case .nonnormal(let result): result.ppk
            case .nonparametric(let result): result.cnpk
            }
        }

        var within: NormalCapability.Model? {
            if case .normal(let result) = self { return result.within }
            return nil
        }

        var observed: Double? {
            switch self {
            case .normal(let result): result.observed.total
            case .nonnormal(let result): result.observed.total
            case .nonparametric(let result): result.outside.proportion
            }
        }

        func validate(method: Method, count: Int) throws {
            let invalid = SigmaError.invalid("Выбранный метод не соответствует отчёту о пригодности.")
            switch self {
            case .normal(let result):
                if method == .parametric(.normal) {
                    guard result.lambda == nil && result.johnsonParameters == nil else { throw invalid }
                } else if method == .parametric(.boxCox) {
                    guard result.lambda != nil else { throw invalid }
                } else {
                    guard method == .parametric(.johnson), result.johnsonParameters != nil else { throw invalid }
                }
                guard result.count == count else { throw invalid }
                try result.validate()
            case .nonnormal(let result):
                guard method.model?.distribution == result.distribution.distribution, result.count == count else { throw invalid }
                try result.validate()
            case .nonparametric(let result):
                guard method == .nonparametric, result.count == count else { throw invalid }
                try result.validate()
            }
        }
    }

    public struct Evaluation: Codable, Equatable, Identifiable, Sendable {
        public let method: Method
        public var location: Double?
        public var scale: Double?
        public var threshold: Double?
        public var shape: Double?
        public var statistic: Double?
        public var pValue: Double?
        public var pBound: NonnormalProbabilityPlot.Bound?
        public var ppk: Double?
        public var cpk: Double?
        public var failure: String?
        public var id: Method { method }

        public func meets(_ alpha: Double) -> Bool {
            guard failure == nil, let pValue, pBound != .upper else { return false }
            return pValue > alpha || (pValue == alpha && pBound == .lower)
        }

        fileprivate var valid: Bool {
            [location, scale, threshold, shape, statistic, ppk, cpk].allSatisfy { $0?.isFinite ?? true }
                && (pValue.map { (0...1).contains($0) } ?? (pBound == nil))
                && (failure.map { !$0.isEmpty } ?? true)
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let inputs: [String]
        private let inputIDs: [String]
        private let input: Input
        public let options: Options
        public let sample: DistributionIdentification.Sample
        public let selected: Method
        public let analysis: Analysis
        public let evaluations: [Evaluation]

        fileprivate init(columns: [Column], grouping: NormalCapability.Grouping, options: Options,
                         sample: DistributionIdentification.Sample, selected: Method, analysis: Analysis, evaluations: [Evaluation]) {
            inputs = columns.map(\.name)
            inputIDs = columns.map(\.id)
            input = Input(grouping)
            self.options = options
            self.sample = sample
            self.selected = selected
            self.analysis = analysis
            self.evaluations = evaluations
        }

        public var selection: Evaluation? { evaluations.first { $0.method == selected } }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: options.windowTitle ?? AutomatedCapability.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], automatedCapability: self)
        }

        public func rerun(_ method: Method, in sheet: Worksheet, cancellation: () throws -> Void = {}) throws -> Result {
            let columns = try inputIDs.map { id in
                guard let column = sheet.columns.first(where: { $0.id == id }) else {
                    throw SigmaError.invalid("Столбец измерений удалён.")
                }
                return column
            }
            var settings = options
            if options.preferred != method {
                settings.lambda = nil
                settings.johnson = nil
            }
            settings.preferred = method
            return try AutomatedCapability.fit(columns, grouping: input.resolve(in: sheet),
                                               options: settings, cancellation: cancellation)
        }

        func validate() throws {
            let expected = options.automatic ? Method.ordered : [selected]
            guard !inputs.isEmpty, inputs.count == inputIDs.count, options.valid, sample.valid,
                  evaluations.map(\.method) == expected, evaluations.allSatisfy(\.valid), selection?.failure == nil,
                  let row = selection, row.ppk == analysis.overallCentered, row.cpk == analysis.within?.centered?.estimate,
                  selected == (options.preferred ?? evaluations.first(where: { $0.meets(options.alpha) })?.method ?? .nonparametric)
            else { throw SigmaError.invalid("Повреждён отчёт автоматической пригодности.") }
            try analysis.validate(method: selected, count: sample.count)
        }
    }

    public static func fit(_ columns: [Column], grouping: NormalCapability.Grouping, options: Options,
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid else { throw SigmaError.invalid("Проверьте спецификации, уровень значимости и настройки пригодности.") }
        let layout = try NormalCapabilityDispersion.layout(columns, grouping: grouping)
        let data = try Statistics.observations(layout.data)
        let sample = try DistributionIdentification.describe(data.sorted(), missing: layout.data.count - data.count)
        let methods = options.automatic ? Method.ordered : [options.preferred ?? .nonparametric]
        var settings = DistributionIdentification.Options()
        settings.models = methods.compactMap(\.model)
        settings.showIntervals = false
        settings.lambda = options.lambda
        let identified = try settings.models.isEmpty || sample.sigma == 0 ? nil
            : DistributionIdentification.fit(columns, grouping: grouping, options: settings, cancellation: cancellation)
        var rows: [Evaluation] = []
        var analyses: [Method: Analysis] = [:]
        for method in methods {
            try cancellation()
            let candidate = identified?.candidates.first { $0.model == method.model }
            var row = Evaluation(method: method, statistic: candidate?.statistic, pValue: candidate?.pValue, pBound: candidate?.pBound)
            do {
                if sample.sigma == 0 && method != .nonparametric {
                    throw SigmaError.invalid("Для подбора нужны различающиеся значения.")
                }
                let analysis = try calculate(method, columns: columns, grouping: grouping, options: options,
                                             identified: identified, candidate: candidate, cancellation: cancellation)
                row.ppk = analysis.overallCentered
                row.cpk = analysis.within?.centered?.estimate
                switch analysis {
                case .normal(let report):
                    row.location = report.mean
                    row.scale = report.overall?.sigma
                    if method == .parametric(.johnson), let parameters = options.johnson {
                        let transformed = try NormalCapability.probabilitySample(data.sorted(), johnson: parameters)
                        let test = try NormalProbabilityPlot.evaluate(sorted: transformed.values, cancellation: cancellation)
                        row.statistic = test.statistic
                        row.pValue = test.pValue
                        row.pBound = nil
                    }
                case .nonnormal(let report):
                    row.location = report.distribution[.location]
                    row.scale = report.distribution[.scale]
                    row.threshold = report.distribution[.threshold]
                    row.shape = report.distribution[.shape]
                case .nonparametric: break
                }
                analyses[method] = analysis
            } catch let error as SigmaError {
                if options.preferred == method || method == .nonparametric { throw error }
                row.failure = error.localizedDescription
            }
            rows.append(row)
        }
        let selected = options.preferred ?? rows.first(where: { $0.meets(options.alpha) })?.method ?? .nonparametric
        guard let analysis = analyses[selected] else { throw Statistics.rangeError }
        let result = Result(columns: columns, grouping: grouping, options: options, sample: sample,
                            selected: selected, analysis: analysis, evaluations: rows)
        try result.validate()
        return result
    }

    private static func calculate(_ method: Method, columns: [Column], grouping: NormalCapability.Grouping, options: Options,
                                  identified: DistributionIdentification.Result?, candidate: DistributionIdentification.Candidate?,
                                  cancellation: () throws -> Void) throws -> Analysis {
        if method == .nonparametric {
            let interval: NonparametricCapability.ConfidenceInterval = switch options.confidence {
            case .none: .none
            case .one: .upper
            case .two: .twoSided
            }
            let settings = NonparametricCapability.Options(lower: options.lower, upper: options.upper, target: options.target,
                tolerance: options.tolerance, naming: options.naming, percent: options.percent, interval: interval,
                confidence: options.confidenceLevel, showGraph: options.showGraph, graphTitle: options.graphTitle)
            return try .nonparametric(NonparametricCapability.fit(columns, options: settings, cancellation: cancellation))
        }
        if method.model?.distribution != nil {
            guard case .flexible(let fitted, _)? = candidate?.fit else {
                if case .unavailable(let message)? = candidate?.fit { throw SigmaError.invalid(message) }
                throw Statistics.rangeError
            }
            var settings = NonnormalCapability.Options(lower: options.lower, upper: options.upper)
            settings.distribution = fitted.distribution
            settings.historical = fitted.distribution.parameters.compactMap { fitted[$0] }
            settings.target = options.target
            settings.tolerance = options.tolerance
            settings.naming = options.naming
            settings.method = options.method
            settings.percent = options.percent
            settings.showGraph = options.showGraph
            settings.graphTitle = options.graphTitle
            return try .nonnormal(NonnormalCapability.fit(columns, options: settings, fitted: fitted, cancellation: cancellation))
        }
        var settings = NormalCapability.Options(lower: options.lower, upper: options.upper, target: options.target)
        settings.tolerance = options.tolerance
        settings.naming = options.naming
        settings.method = options.method
        settings.percent = options.percent
        settings.confidence = options.confidence
        settings.confidenceLevel = options.confidenceLevel
        settings.showGraph = options.showGraph
        settings.graphTitle = options.graphTitle
        if method == .parametric(.boxCox) {
            guard let lambda = identified?.lambda else { throw SigmaError.invalid("Для Бокса — Кокса не удалось подобрать λ.") }
            settings.boxCox = true
            settings.lambda = lambda
        } else if method == .parametric(.johnson) {
            guard let parameters = options.johnson ?? identified?.johnson?.parameters else {
                throw SigmaError.invalid("Подходящее преобразование Джонсона не найдено.")
            }
            settings.scope = .overall
            settings.johnsonParameters = parameters
        }
        return try .normal(NormalCapability.fit(columns, grouping: grouping, options: settings, cancellation: cancellation))
    }

    enum Output: String, CaseIterable {
        case name = "NAME", upper = "USL", target = "STARGET", lower = "LSL", mean = "MEAN", median = "MEDIAN", count = "N"
        case within = "SDT", overall = "SDO", outside = "PPMT", distribution = "DISTRIBUTION"
        case cp = "CP", cpk = "CPK", pp = "PP", ppk = "PPK"

        func column(for result: Result) -> Column {
            if self == .name || self == .distribution {
                let value = self == .name ? result.inputs.joined(separator: " · ") : result.selected.name
                return Column(id: "", name: rawValue, kind: .text, values: [.text(value)])
            }
            let value: Double? = switch self {
            case .name, .distribution: nil
            case .upper: result.options.upper
            case .target: result.options.target
            case .lower: result.options.lower
            case .mean: result.sample.mean
            case .median: result.sample.median
            case .count: Double(result.sample.count)
            case .within: result.analysis.within?.sigma
            case .overall: result.sample.sigma
            case .outside: result.analysis.observed.map { $0 * result.options.multiplier }
            case .cp: result.analysis.within?.spread?.estimate
            case .cpk: result.analysis.within?.centered?.estimate
            case .pp: result.analysis.overall
            case .ppk: result.analysis.overallCentered
            }
            return Column(id: "", name: rawValue, kind: .numeric, values: [value.map(Cell.number) ?? .missing])
        }
    }
}

extension AutomatedCapability.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        let mode = options.preferred != nil ? "Задан вручную" : "Автоматический"
        var tables = [MinitabProjectTable(section: nil, title: "Выбор метода", headers: ["Метод", "Выбор", "α"],
                                           rows: [[.text(selected.name), .text(mode), .number(options.alpha)]]),
                      sample.summaryTable]
        switch analysis {
        case .normal(let report): tables += report.exportTables
        case .nonnormal(let report): tables += report.exportTables
        case .nonparametric(let report): tables += report.exportTables
        }
        if options.automatic {
            let rows: [[Cell]] = evaluations.map { entry in
                let name = entry.method.name + (entry.method == selected ? " · выбран" : "")
                return [.text(name), number(entry.statistic), entry.pBound.map { .text($0.rawValue) } ?? .missing,
                        number(entry.pValue), number(entry.ppk), number(entry.cpk), number(entry.location),
                        number(entry.scale), number(entry.threshold), number(entry.shape)]
            }
            tables.append(.init(section: nil, title: "Сравнение методов",
                                headers: ["Метод", "AD", "Знак p", "p", "Ppk / Cnpk", "Cpk", "Положение", "Масштаб", "Порог", "Форма"],
                                rows: rows))
            let failures: [[Cell]] = evaluations.compactMap { entry in
                entry.failure.map { [.text(entry.method.name), .text($0)] }
            }
            if !failures.isEmpty {
                tables.append(.init(section: nil, title: "Недоступные методы", headers: ["Метод", "Причина"], rows: failures))
            }
        }
        return tables
    }
}
