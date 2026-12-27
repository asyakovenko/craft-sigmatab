import Foundation

public enum Probit {
    public static let title = "Пробит-анализ"
    public typealias Estimate = ReliabilityDistributionID.Estimate
    public typealias Side = ReliabilityDistributionID.ConfidenceSide
    public typealias Layout = RepairableGrowth.Layout

    public enum Distribution: String, Codable, CaseIterable, Sendable {
        case normal = "Нормальное"
        case lognormal = "Логнормальное"
        case logistic = "Логистическое"
        case loglogistic = "Логлогистическое"
        case extreme = "Минимальное экстремальное"
        case weibull = "Вейбулла"

        var logarithmic: Bool { self == .lognormal || self == .loglogistic || self == .weibull }
        var link: BinaryLogistic.Link {
            switch self {
            case .normal, .lognormal: .normit
            case .logistic, .loglogistic: .logit
            case .extreme, .weibull: .gompit
            }
        }

        func quantile(_ p: Double) -> Double { link.intercept(events: p, others: 1 - p) }
        func transform(_ stress: Double) -> Double { logarithmic ? log(stress) : stress }

        public func probabilityCoordinate(_ fraction: Double) -> Double? {
            guard fraction > 0, fraction < 1 else { return nil }
            return quantile(fraction)
        }

        public var usesLogStress: Bool { logarithmic }
    }

    public enum Format: String, Codable, CaseIterable, Sendable {
        case frequency = "Отклик и частота"
        case eventsTrials = "События и испытания"
        case eventsOther = "События и несобытия"
        case otherTrials = "Несобытия и испытания"
    }

    public enum Graph: String, Codable, CaseIterable, Sendable {
        case probability = "Вероятностный график"
        case survival = "Вероятность выживания"
        case failure = "Вероятность события"
        case pearson = "Остатки Пирсона"
        case deviance = "Остатки девианса"
    }

    public enum Output: String, CaseIterable, Sendable {
        case pearson = "PRESIDUAL", deviance = "DRESIDUAL", event = "EPROBABILITY"
        case percent = "PPERCENT", percentile = "PERCENTILE", percentileErrors = "SEPERCENTILE", percentileLimits = "CLPERCENTILE"
        case stress = "SSTRESS", survival = "SURVPROBABILITY", failure = "CFPROBABILITY"
        case survivalLimits = "CLSURVPROBABILITY", failureLimits = "CLCFPROBABILITY"
        case coefficients = "COEFFICIENT", coefficientErrors = "SECOEFFICIENT"
    }

    public struct Input: Sendable {
        public let response: Column
        public let counts: Column?
        public let stress: Column
        public let factor: Column?

        public init(response: Column, counts: Column? = nil, stress: Column, factor: Column? = nil) {
            self.response = response
            self.counts = counts
            self.stress = stress
            self.factor = factor
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var format = Format.eventsTrials
        public var distribution = Distribution.normal
        public var confidence = 0.95
        public var side = Side.twoSided
        public var normalApproximation = false
        public var natural = 0.0
        public var estimateNatural = false
        public var event: Cell?
        public var reference: Cell?
        public var start: [Double] = []
        public var iterations = 20
        public var likelihoodTolerance = 0.0001
        public var coefficientTolerance = 0.0001
        public var additionalPercents: [Double] = []
        public var stresses: [Double] = []
        public var failureProbabilities = false
        public var hosmerGroups = 10
        public var brief = 2
        public var showSteps = false
        public var graphConfidence = true
        public var graphs: Set<Graph> = [.probability]
        public var layout = Layout.overlay

        public init() {}

        var valid: Bool {
            confidence > 0 && confidence < 1 && (1 + confidence) / 2 < 1
                && natural >= 0 && natural < 1 && (1...10_000).contains(iterations)
                && likelihoodTolerance > 0 && likelihoodTolerance.isFinite
                && coefficientTolerance > 0 && coefficientTolerance.isFinite
                && start.count <= LikelihoodRegression.maxParameters && start.allSatisfy(\.isFinite)
                && additionalPercents.count <= 10_000 && additionalPercents.allSatisfy { $0 > 0 && $0 < 100 }
                && stresses.count <= 10_000 && stresses.allSatisfy { $0.isFinite && (!distribution.logarithmic || $0 > 0) }
                && (3...1_000).contains(hosmerGroups) && (0...3).contains(brief)
        }

        var critical: Double {
            -Statistics.normalQuantile((1 - confidence) / (side == .twoSided ? 2 : 1))
        }
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let term: String
        public let estimate: Double
        public let standardError: Double
        public let z: Double
        public let p: Double
    }

    public struct Parameter: Codable, Equatable, Sendable {
        public let name: String
        public let estimate: Estimate
    }

    public struct Percentile: Codable, Equatable, Sendable {
        public let percent: Double
        public let estimate: Estimate?
    }

    public struct Probability: Codable, Equatable, Sendable {
        public let stress: Double
        public let failure: Estimate

        // Keep small tails directly. Older projects have only the failure estimate.
        private let survivalValue: Double?
        private let survivalLower: Double?
        private let survivalUpper: Double?

        fileprivate init(stress: Double, failure: Estimate, survival: Estimate) {
            self.stress = stress
            self.failure = failure
            survivalValue = survival.value < 0.5 ? survival.value : nil
            survivalLower = survival.lower.flatMap { $0 < 0.5 ? $0 : nil }
            survivalUpper = survival.upper.flatMap { $0 < 0.5 ? $0 : nil }
        }

        public var survival: Estimate {
            Estimate(value: survivalValue ?? (1 - failure.value), standardError: failure.standardError,
                     lower: survivalLower ?? failure.upper.map { 1 - $0 },
                     upper: survivalUpper ?? failure.lower.map { 1 - $0 })
        }
    }

    public struct Observation: Codable, Equatable, Sendable {
        public let stress: Double
        public let group: Int
        public let events: Double
        public let trials: Double
        public let probability: Double
        public let pearson: Double?
        public let deviance: Double
        let sourceRows: [Int]
    }

    public struct Group: Codable, Equatable, Sendable {
        public let label: String
        public let parameters: [Parameter]
        public let characteristics: [Parameter]
        public let percentiles: [Percentile]
        public let probabilities: [Probability]
        public let graph: [Probability]
        public let potency: Estimate?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let sourceRows: Int
        public let omitted: Int
        public let event: Cell?
        public let coefficients: [Coefficient]
        public let natural: Estimate
        public let logLikelihood: Double
        public let steps: [Double]
        public let tests: [RegressionChiSquareTest]
        public let groups: [Group]
        public let observations: [Observation]
        let covariance: Data
        let covarianceSize: Int

        public var events: Double { observations.reduce(0) { $0 + $1.events } }
        public var trials: Double { observations.reduce(0) { $0 + $1.trials } }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], probit: self)
        }

        public func columns(for output: Output, cancellation: () throws -> Void = {}) throws -> [Column] {
            let numbers: [[Double?]]
            func limits(_ values: [Estimate?]) -> [[Double?]] {
                let lower = options.side == .upper ? [] : [values.map { $0?.lower }]
                return lower + (options.side == .lower ? [] : [values.map { $0?.upper }])
            }
            switch output {
            case .pearson, .deviance, .event:
                var row = Array<Double?>(repeating: nil, count: sourceRows)
                for (index, observation) in observations.enumerated() {
                    if index.isMultiple(of: 256) { try cancellation() }
                    let value = output == .pearson ? observation.pearson
                        : output == .deviance ? observation.deviance : observation.probability
                    for position in observation.sourceRows { row[position] = value }
                }
                numbers = [row]
            case .percent: numbers = groups.map { $0.percentiles.map(\.percent) }
            case .percentile: numbers = groups.map { $0.percentiles.map { $0.estimate?.value } }
            case .percentileErrors: numbers = groups.map { $0.percentiles.map { $0.estimate?.standardError } }
            case .percentileLimits: numbers = groups.flatMap { limits($0.percentiles.map(\.estimate)) }
            case .stress: numbers = groups.map { $0.probabilities.map(\.stress) }
            case .survival: numbers = groups.map { $0.probabilities.map { $0.survival.value } }
            case .failure: numbers = groups.map { $0.probabilities.map { $0.failure.value } }
            case .survivalLimits: numbers = groups.flatMap { limits($0.probabilities.map(\.survival)) }
            case .failureLimits: numbers = groups.flatMap { limits($0.probabilities.map(\.failure)) }
            case .coefficients: numbers = [coefficients.map(\.estimate)]
            case .coefficientErrors: numbers = [coefficients.map(\.standardError)]
            }
            guard numbers.contains(where: { !$0.isEmpty }) else {
                throw SigmaError.invalid("Для записи вероятностей задайте значения нагрузки в STRESS.")
            }
            return numbers.enumerated().map { index, values in
                Column(id: "", name: output.rawValue + String(index + 1), kind: .numeric,
                       values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: values.count)
            }
        }

        public func covarianceColumns() throws -> [Column] {
            guard let matrix = MixedMatrix(rows: covarianceSize, columns: covarianceSize, packed: covariance) else { throw invalid }
            return (0..<covarianceSize).map { column in
                Column(id: "", name: "VCCOEF\(column + 1)", kind: .numeric,
                       values: (0..<covarianceSize).map { .number(matrix[$0, column]) })
            }
        }

        var exportTables: [MinitabProjectTable] {
            var tables = [
                MinitabProjectTable(section: title, title: "Сводка", headers: ["События", "Испытания", "Исключено", "LogLikelihood"],
                                    rows: [[.number(events), .number(trials), .number(Double(omitted)), .number(logLikelihood)]]),
                MinitabProjectTable(section: title, title: "Коэффициенты", headers: ["Член", "Оценка", "SE", "Z", "p"],
                                    rows: coefficients.map { [.text($0.term), .number($0.estimate), .number($0.standardError), .number($0.z), .number($0.p)] })
            ]
            if !tests.isEmpty { tables.append(.chiSquare(tests, section: title)) }
            let headers = ["Оценка", "SE", "Нижняя граница", "Верхняя граница"]
            for group in groups {
                if !group.parameters.isEmpty {
                    tables.append(.init(section: group.label, title: "Параметры распределения", headers: ["Параметр"] + headers,
                                        rows: group.parameters.map { [.text($0.name)] + $0.estimate.estimateCells }))
                }
                if !group.percentiles.isEmpty {
                    tables.append(.init(section: group.label, title: "Процентили", headers: ["Процент"] + headers,
                                        rows: group.percentiles.map { [.number($0.percent)] + ($0.estimate?.estimateCells ?? Array(repeating: .missing, count: 4)) }))
                }
                if !group.probabilities.isEmpty {
                    let failure = options.failureProbabilities
                    tables.append(.init(section: group.label, title: failure ? "Вероятность события" : "Вероятность выживания",
                                        headers: ["Нагрузка"] + headers, rows: group.probabilities.map {
                        var cells = (failure ? $0.failure : $0.survival).estimateCells
                        if options.side == .upper { cells[2] = .missing }
                        if options.side == .lower { cells[3] = .missing }
                        return [.number($0.stress)] + cells
                    }))
                }
            }
            return tables
        }

        func validate() throws {
            func valid(_ probability: Estimate) -> Bool {
                probability.valid && (0...1).contains(probability.value)
                    && (probability.lower.map { (0...1).contains($0) } ?? true)
                    && (probability.upper.map { (0...1).contains($0) } ?? true)
            }
            func complementary(_ p: Double?, _ q: Double?) -> Bool {
                guard let p, let q else { return p == nil && q == nil }
                return abs(p + q - 1) <= 8 * Double.ulpOfOne
            }
            func validPoint(_ point: Probability) -> Bool {
                let p = point.failure, q = point.survival
                return point.stress.isFinite && valid(p) && valid(q)
                    && complementary(p.value, q.value) && complementary(p.lower, q.upper) && complementary(p.upper, q.lower)
            }
            guard options.valid, !inputs.isEmpty, (1...WorkbookReading.maxCells).contains(sourceRows),
                  (0...sourceRows).contains(omitted), valid(natural), logLikelihood.isFinite, steps.allSatisfy(\.isFinite),
                  (2...LikelihoodRegression.maxParameters).contains(coefficients.count),
                  covarianceSize == coefficients.count || covarianceSize == coefficients.count + 1,
                  MixedMatrix(rows: covarianceSize, columns: covarianceSize, packed: covariance) != nil,
                  (1...50).contains(groups.count), !observations.isEmpty,
                  coefficients.allSatisfy({ $0.estimate.isFinite && $0.standardError > 0 && $0.standardError.isFinite
                      && $0.z.isFinite && (0...1).contains($0.p) }),
                  tests.allSatisfy({ $0.df > 0 && $0.statistic.isFinite && $0.statistic >= 0 && (0...1).contains($0.p) }) else { throw invalid }
            var used = Set<Int>()
            for observation in observations {
                guard groups.indices.contains(observation.group), observation.stress.isFinite,
                      (0...1).contains(observation.probability), observation.trials > 0, observation.trials.isFinite,
                      (0...observation.trials).contains(observation.events), observation.deviance.isFinite,
                      observation.pearson?.isFinite ?? true, !observation.sourceRows.isEmpty,
                      observation.sourceRows.allSatisfy({ (0..<sourceRows).contains($0) && used.insert($0).inserted }) else { throw invalid }
            }
            guard used.count == sourceRows - omitted else { throw invalid }
            for group in groups {
                guard group.parameters.allSatisfy({ $0.estimate.valid }), group.characteristics.allSatisfy({ $0.estimate.valid }),
                      group.percentiles.allSatisfy({ (0..<100).contains($0.percent) && ($0.estimate?.valid ?? true) }),
                      group.probabilities.allSatisfy(validPoint), group.graph.allSatisfy(validPoint),
                      group.potency?.valid ?? true else { throw invalid }
            }
        }
    }

    private struct Key: Hashable {
        let stress: Double
        let group: Cell
    }

    private struct Pattern {
        let key: Key
        var events = 0.0
        var others = 0.0
        var rows: [Int] = []
        var total: Double { events + others }
    }

    private struct Fit {
        let model: LikelihoodRegression.Fit
        let natural: Double
        let covariance: MixedMatrix
        let steps: [Double]
        var hasNaturalError: Bool { covariance.rows > model.estimates.count }
    }

    private struct Design {
        let matrix: MixedMatrix
        let center: Double
        let scale: Double
        let groupCount: Int
        let parallel: Bool

        func basis(group: Int, at stress: Double, extra: Bool = false) -> [Double] {
            var vector = Array(repeating: 0.0, count: matrix.columns + (extra ? 1 : 0))
            vector[0] = 1
            vector[1] = (stress - center) / scale
            if group > 0 {
                vector[group + 1] = 1
                if !parallel { vector[group + groupCount] = vector[1] }
            }
            return vector
        }

        func withUnscaledCovariates(_ fit: Fit) -> ([Double], MixedMatrix) {
            var transform = MixedMatrix.identity(fit.covariance.rows)
            transform[0, 1] = -center / scale
            transform[1, 1] = 1 / scale
            if !parallel {
                for group in 1..<groupCount {
                    transform[group + 1, group + groupCount] = -center / scale
                    transform[group + groupCount, group + groupCount] = 1 / scale
                }
            }
            let centered = fit.model.estimates + (fit.hasNaturalError ? [fit.natural] : [])
            let estimates = transform.multiply(MixedMatrix(column: centered)).values
            let covariance = transform.multiply(fit.covariance).multiply(transform, transposeOther: true)
            return (estimates, covariance)
        }
    }

    public static func run(_ input: Input, options: Options = .init(), cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid else { throw invalid }
        let (patterns, levels, event) = try prepare(input, options: options, cancellation: cancellation)
        let levelIndex = Dictionary(uniqueKeysWithValues: levels.enumerated().map { ($0.element, $0.offset) })
        let indices = patterns.map { levelIndex[$0.key.group]! }
        let x = patterns.map { options.distribution.transform($0.key.stress) }
        let center = try Statistics.center(x)
        let scale = x.reduce(0.0) { hypot($0, $1 - center) } / sqrt(Double(x.count))
        guard scale > 0, scale.isFinite else { throw LikelihoodRegression.dependent }
        func design(parallel: Bool) -> Design {
            let columns = levels.count + 1 + (parallel ? 0 : levels.count - 1)
            var matrix = MixedMatrix(rows: x.count, columns: columns)
            for (row, stress) in x.enumerated() {
                let group = indices[row]
                matrix[row, 0] = 1
                matrix[row, 1] = (stress - center) / scale
                if group > 0 {
                    matrix[row, group + 1] = 1
                    if !parallel { matrix[row, group + levels.count] = matrix[row, 1] }
                }
            }
            return Design(matrix: matrix, center: center, scale: scale, groupCount: levels.count, parallel: parallel)
        }
        let parallel = design(parallel: true)
        let fitted = try fit(patterns, design: parallel, options: options, cancellation: cancellation)
        var tests: [RegressionChiSquareTest] = []
        if levels.count > 1 && patterns.count >= levels.count * 2
            && patterns.count <= WorkbookReading.maxCells / (levels.count * 2) {
            let separate = design(parallel: false)
            let values = fitted.model.eta.map { Evaluation($0, link: options.distribution.link, natural: fitted.natural) }
            let information = try observedInformation(patterns, matrix: separate.matrix, values: values,
                                                     natural: fitted.natural, includeNatural: fitted.hasNaturalError,
                                                     cancellation: cancellation)
            if let inverse = information.inversePositiveDefinite()?.matrix {
                let score = separate.matrix.multiply(MixedMatrix(column: zip(values, patterns).map { $0.score($1) }),
                                                     transpose: true).values
                let interaction = (levels.count + 1)..<separate.matrix.columns
                let statistic = inverse.squareBlock(interaction).quadratic(Array(score[interaction]))
                tests.append(try RegressionChiSquareTest("Равенство наклонов", interaction.count, max(0, statistic)))
            }
        }
        let fit = fitted
        let design = parallel
        let (raw, covariance) = design.withUnscaledCovariates(fit)
        let names = ["Константа", input.stress.name] + levels.dropFirst().map(\.text)
        let coefficients = names.enumerated().map { index, name in
            let error = sqrt(covariance[index, index])
            let z = raw[index] / error
            return Coefficient(term: name, estimate: raw[index], standardError: error, z: z, p: erfc(abs(z) / sqrt(2)))
        }
        if levels.count > 1 {
            let effects = 2..<(levels.count + 1)
            if let information = fit.covariance.squareBlock(effects).inversePositiveDefinite()?.matrix {
                let statistic = information.quadratic(Array(fit.model.estimates[effects]))
                tests.append(try RegressionChiSquareTest(input.factor?.name ?? "Фактор", effects.count, max(0, statistic)))
            }
        }
        let observations = try observations(patterns, indices: indices, fit: fit, link: options.distribution.link,
                                            cancellation: cancellation)
        let df = patterns.count - fit.covariance.rows
        if df > 0 {
            if observations.allSatisfy({ $0.pearson != nil }) {
                tests.append(try RegressionChiSquareTest("Пирсон", df, observations.reduce(0) { $0 + pow($1.pearson ?? 0, 2) }))
            }
            tests.append(try RegressionChiSquareTest("Девианс", df, observations.reduce(0) { $0 + $1.deviance * $1.deviance }))
        }
        if options.brief == 3, let test = try hosmer(observations, count: options.hosmerGroups) { tests.append(test) }
        let observedGroups = Dictionary(grouping: observations, by: \.group)
        let low = (1...10).map { Double($0) }
        let central = stride(from: 20.0, through: 90, by: 10).map { $0 }
        let high = (91...99).map { Double($0) }
        let percents = Set(low + central + high + options.additionalPercents).sorted()
        guard percents.count + options.stresses.count <= WorkbookReading.maxCells / levels.count else { throw invalid }
        let groups = try levels.enumerated().map { index, level in
            try cancellation()
            let sample = observedGroups[index] ?? []
            return try group(index: index, label: level.text, sample: sample, options: options, design: design,
                             fit: fit, percents: percents, cancellation: cancellation)
        }
        let se = fit.hasNaturalError ? sqrt(fit.covariance[fit.covariance.rows - 1, fit.covariance.rows - 1]) : nil
        let natural = bounds(fit.natural, se: se, critical: options.critical, side: options.side, constrainProbability: true)
        let result = Result(options: options, inputs: [input.response.name, input.stress.name]
                            + [input.counts, input.factor].compactMap { $0?.name }, sourceRows: input.response.values.count,
                            omitted: input.response.values.count - patterns.reduce(0) { $0 + $1.rows.count }, event: event,
                            coefficients: coefficients, natural: natural, logLikelihood: -fit.model.loss,
                            steps: options.showSteps ? fit.steps : [], tests: tests, groups: groups, observations: observations,
                            covariance: covariance.packed, covarianceSize: covariance.rows)
        try result.validate()
        return result
    }

    private static func prepare(_ input: Input, options: Options, cancellation: () throws -> Void) throws -> ([Pattern], [Cell], Cell?) {
        let columns = [input.response, input.stress] + [input.counts, input.factor].compactMap { $0 }
        guard Set(columns.map(\.id)).count == columns.count,
              columns.allSatisfy({ $0.values.count == input.response.values.count }), input.stress.kind == .numeric,
              input.counts.map({ $0.kind == .numeric }) ?? true,
              options.format == .frequency || (input.response.kind == .numeric && input.counts != nil),
              options.event == nil || options.format == .frequency, options.reference == nil || input.factor != nil else { throw invalid }
        let levels = options.format == .frequency ? BinaryLogistic.levels(in: input.response) : []
        let event = options.event ?? levels.last
        guard options.format != .frequency || (levels.count == 2 && levels.contains(event ?? .missing)) else { throw invalid }
        var patterns: [Key: Pattern] = [:], groups: Set<Cell> = []
        for row in input.response.values.indices {
            if row.isMultiple(of: 256) { try cancellation() }
            guard columns.allSatisfy({ $0.values[row] != .missing && $0.values[row] != .text("") }) else { continue }
            guard let stress = input.stress.values[row].number, stress.isFinite, !options.distribution.logarithmic || stress > 0 else {
                throw SigmaError.invalid("Проверьте значение нагрузки в строке \(row + 1).")
            }
            func count(_ column: Column) throws -> Double {
                guard let value = column.values[row].number, let integer = Int32(exactly: value), integer >= 0 else {
                    throw SigmaError.invalid("Проверьте целые числа событий и испытаний в строке \(row + 1).")
                }
                return value
            }
            let positive: Double, negative: Double
            let other = try input.counts.map(count) ?? 1
            switch options.format {
            case .frequency:
                positive = input.response.values[row] == event ? other : 0
                negative = other - positive
            case .eventsTrials:
                positive = try count(input.response)
                negative = other - positive
            case .eventsOther:
                positive = try count(input.response)
                negative = other
            case .otherTrials:
                negative = try count(input.response)
                positive = other - negative
            }
            guard positive >= 0, negative >= 0 else { throw invalid }
            guard positive + negative > 0 else { continue }
            let level = input.factor?.values[row] ?? .text("Все испытания")
            groups.insert(level)
            guard groups.count <= 50 else { throw invalid }
            let key = Key(stress: stress, group: level)
            patterns[key, default: Pattern(key: key)].events += positive
            patterns[key, default: Pattern(key: key)].others += negative
            patterns[key, default: Pattern(key: key)].rows.append(row)
        }
        var order = groups.sorted(by: Cell.levelPrecedes)
        if let reference = options.reference {
            guard let index = order.firstIndex(of: reference) else { throw invalid }
            order.remove(at: index)
            order.insert(reference, at: 0)
        }
        guard !order.isEmpty, patterns.count >= order.count + 1, patterns.count <= WorkbookReading.maxCells / (order.count + 1),
              patterns.values.contains(where: { $0.events > 0 }), patterns.values.contains(where: { $0.others > 0 }) else { throw invalid }
        let mapping = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        let sorted = patterns.values.sorted {
            $0.key.group == $1.key.group ? $0.key.stress < $1.key.stress : mapping[$0.key.group]! < mapping[$1.key.group]!
        }
        return (sorted, order, event)
    }

    private static let invalid = SigmaError.invalid("Проверьте значения нагрузки, события, частоты и настройки пробит-анализа.")
    private static let convergence = SigmaError.invalid("Оценки пробит-модели не сошлись. Проверьте разделение событий и число итераций.")
}

extension Probit {
    private struct Evaluation {
        let eventLoss: Double
        let otherLoss: Double
        let eventScore: Double
        let otherScore: Double
        let eventWeight: Double
        let otherWeight: Double
        let density: Double
        let baseComplement: Double

        var p: Double { exp(-eventLoss) }
        var q: Double { exp(-otherLoss) }

        init(_ eta: Double, link: BinaryLogistic.Link, natural: Double) {
            let base = link.evaluate(eta)
            let remaining = 1 - natural
            baseComplement = base.complement
            density = remaining * base.slope
            otherLoss = base.otherLoss - log1p(-natural)
            otherScore = base.otherScore
            otherWeight = base.otherWeight
            if natural == 0 {
                eventLoss = base.eventLoss
                eventScore = base.eventScore
                eventWeight = base.eventWeight
            } else {
                let p = natural + remaining * base.probability
                let weight = remaining * base.probability / p
                eventLoss = -log(p)
                eventScore = density / p
                eventWeight = weight == 0 ? 0
                    : weight * (base.eventWeight - (1 - weight) * base.eventScore * base.eventScore)
            }
        }

        func loss(_ pattern: Pattern) -> Double {
            weighted(pattern.events, eventLoss) + weighted(pattern.others, otherLoss)
        }

        func score(_ pattern: Pattern) -> Double {
            weighted(pattern.events, eventScore) - weighted(pattern.others, otherScore)
        }

        func info(_ pattern: Pattern) -> Double {
            weighted(pattern.events, eventWeight) + weighted(pattern.others, otherWeight)
        }

        func fisher(_ pattern: Pattern) -> Double {
            let scale = sqrt(p) * sqrt(q)
            return scale > 0 ? pattern.total * pow(density / scale, 2) : 0
        }
    }

    private static func weighted(_ count: Double, _ value: Double) -> Double { count == 0 ? 0 : count * value }

    private static func ignoringDegenerateFit<T>(_ run: () throws -> T) throws -> T? {
        do { return try run() }
        catch is SigmaError { return nil }
    }

    private static func fit(_ patterns: [Pattern], design: Design, options: Options,
                            cancellation: () throws -> Void) throws -> Fit {
        let events = patterns.reduce(0) { $0 + $1.events }
        let others = patterns.reduce(0) { $0 + $1.others }
        let frequency = events / (events + others)
        let link = options.distribution.link
        let width = design.matrix.columns
        guard options.start.isEmpty || options.start.count == width else {
            throw SigmaError.invalid("Столбец начальных значений должен содержать \(width) чисел.")
        }

        func evaluate(_ c: Double, startingAt warm: [Double]? = nil) throws -> (LikelihoodRegression.Fit, [Double]) {
            let start: [Double]
            if let warm {
                start = warm
            } else if options.start.isEmpty {
                let p = min(0.98, max(0.02, (frequency - c) / (1 - c)))
                start = [options.distribution.quantile(p)] + Array(repeating: 0, count: width - 1)
            } else {
                var centered = options.start
                centered[0] += design.center * centered[1]
                centered[1] *= design.scale
                if !design.parallel {
                    for group in 1..<design.groupCount {
                        centered[group + 1] += design.center * centered[group + design.groupCount]
                        centered[group + design.groupCount] *= design.scale
                    }
                }
                start = centered
            }
            var trace: [Double] = []
            let result = try LikelihoodRegression.fit(x: design.matrix, start: start, iterations: options.iterations,
                likelihoodTolerance: options.likelihoodTolerance, coefficientTolerance: min(options.coefficientTolerance, 1e-8),
                noConvergence: convergence, cancellation: cancellation, stepReported: { trace.append(-$0) }) { idx, eta in
                let value = Evaluation(eta, link: link, natural: c), row = patterns[idx]
                let observed = value.info(row)
                return LikelihoodRegression.Row(loss: value.loss(row), score: value.score(row),
                                                weight: c == 0 ? observed : value.fisher(row))
            }
            return (result, trace)
        }

        let c: Double, best: LikelihoodRegression.Fit, trace: [Double]
        if options.estimateNatural {
            // For c greater than the overall observed fraction the score in c is negative.
            let zero = try evaluate(0)
            var winner = (rate: 0.0, fit: zero.0, steps: zero.1)
            func trial(_ natural: Double) throws -> Double {
                try cancellation()
                guard let fit = try ignoringDegenerateFit({ try evaluate(natural, startingAt: winner.fit.estimates) }) else {
                    return .infinity
                }
                if fit.0.loss < winner.fit.loss { winner = (natural, fit.0, fit.1) }
                return fit.0.loss
            }
            if options.natural > 0 && options.natural < frequency { _ = try trial(options.natural) }
            let golden = (sqrt(5.0) - 1) / 2
            var a = 0.0, b = frequency
            var left = b - golden * (b - a), right = a + golden * (b - a)
            var low = try trial(left), high = try trial(right)
            for _ in 0..<44 {
                if b - a < 1e-9 { break }
                if low <= high {
                    b = right
                    right = left
                    high = low
                    left = b - golden * (b - a)
                    low = try trial(left)
                } else {
                    a = left
                    left = right
                    low = high
                    right = a + golden * (b - a)
                    high = try trial(right)
                }
            }
            c = winner.rate
            best = winner.fit
            trace = winner.steps
        } else {
            c = options.natural
            (best, trace) = try evaluate(c)
        }
        let includeNatural = options.estimateNatural && c > 0
        let covariance: MixedMatrix
        if c == 0 {
            covariance = best.covariance
        } else {
            let values = best.eta.map { Evaluation($0, link: link, natural: c) }
            let information = try observedInformation(patterns, matrix: design.matrix, values: values,
                                                     natural: c, includeNatural: includeNatural, cancellation: cancellation)
            guard let inverse = information.inversePositiveDefinite()?.matrix else { throw convergence }
            covariance = inverse
        }
        return Fit(model: best, natural: c, covariance: covariance, steps: trace)
    }

    private static func observedInformation(_ patterns: [Pattern], matrix: MixedMatrix, values: [Evaluation],
                                            natural: Double, includeNatural: Bool,
                                            cancellation: () throws -> Void) throws -> MixedMatrix {
        let width = matrix.columns
        var weightedDesign = matrix
        var cross = Array(repeating: 0.0, count: width), naturalInformation = 0.0
        for i in patterns.indices {
            if i.isMultiple(of: 256) { try cancellation() }
            let value = values[i], pattern = patterns[i], weight = value.info(pattern)
            for j in 0..<width { weightedDesign[i, j] *= weight }
            if includeNatural {
                let derivative = weighted(pattern.events, value.eventScore / ((1 - natural) * value.p))
                for j in 0..<width { cross[j] += derivative * matrix[i, j] }
                naturalInformation += weighted(pattern.events, pow(value.baseComplement / value.p, 2))
                    + pattern.others / pow(1 - natural, 2)
            }
        }
        let block = matrix.multiply(weightedDesign, transpose: true)
        guard includeNatural else { return block }
        var augmented = MixedMatrix(rows: width + 1, columns: width + 1)
        for j in 0..<width {
            for i in 0..<width { augmented[i, j] = block[i, j] }
            augmented[j, width] = cross[j]
            augmented[width, j] = cross[j]
        }
        augmented[width, width] = naturalInformation
        return augmented
    }

    private static func observations(_ patterns: [Pattern], indices: [Int], fit: Fit, link: BinaryLogistic.Link,
                                     cancellation: () throws -> Void) throws -> [Observation] {
        try patterns.enumerated().map { index, row in
            if index.isMultiple(of: 256) { try cancellation() }
            let value = Evaluation(fit.model.eta[index], link: link, natural: fit.natural)
            let delta = row.events * value.q - row.others * value.p
            let variance = row.total * value.p * value.q
            let residual = variance > 0 ? delta / sqrt(variance) : (delta == 0 ? 0 : nil)
            let saturated = weighted(row.events, log(row.total / row.events)) + weighted(row.others, log(row.total / row.others))
            let deviance = (delta < 0 ? -1.0 : 1.0) * sqrt(2 * max(0, value.loss(row) - saturated))
            return Observation(stress: row.key.stress, group: indices[index], events: row.events, trials: row.total,
                               probability: value.p, pearson: residual, deviance: deviance, sourceRows: row.rows)
        }
    }

    private static func hosmer(_ input: [Observation], count: Int) throws -> RegressionChiSquareTest? {
        let observations = input.sorted { $0.probability < $1.probability }
        let total = observations.reduce(0) { $0 + $1.trials }
        let divisor = min(Double(count), total)
        var accumulated = 0.0, observed = 0.0, expected = 0.0, other = 0.0, statistic = 0.0
        var groups = 0, cut = 1.0
        for (i, row) in observations.enumerated() {
            accumulated += row.trials
            observed += row.events
            expected += row.trials * row.probability
            other += row.trials * (1 - row.probability)
            if i + 1 < observations.count,
               observations[i + 1].probability == row.probability || accumulated < floor(total * cut / divisor) { continue }
            guard expected > 0, other > 0 else { return nil }
            statistic += pow(observed - expected, 2) * (1 / expected + 1 / other)
            groups += 1
            observed = 0
            expected = 0
            other = 0
            while cut < divisor, floor(total * cut / divisor) <= accumulated { cut += 1 }
        }
        return groups > 2 ? try RegressionChiSquareTest("Хосмер — Лемешоу", groups - 2, statistic) : nil
    }

    private static func bounds(_ value: Double, se: Double?, critical: Double, side: Side,
                               constrainProbability: Bool = false, positive: Bool = false) -> Estimate {
        let span = se.map { critical * $0 }
        let limits = span.map { span -> (Double, Double) in
            if constrainProbability { return (max(0, value - span), min(1, value + span)) }
            if positive { return (value * exp(-span / value), value * exp(span / value)) }
            return (value - span, value + span)
        }
        return Estimate(value: value, standardError: se, lower: side == .upper ? nil : limits?.0,
                        upper: side == .lower ? nil : limits?.1)
    }

    private static func ratioLimits(_ ratio: Double, denominator: Double, residual: [Double],
                                    divisor: [Double], covariance: MixedMatrix, critical: Double) -> (Double?, Double?) {
        let k = critical * critical
        let aa = denominator * denominator - k * covariance.quadratic(divisor)
        guard aa > 0 else { return (nil, nil) }
        let bb = 2 * k * LinearRegression.dot(residual, covariance.multiply(MixedMatrix(column: divisor)).values)
        let cc = -k * max(0, covariance.quadratic(residual))
        let root = sqrt(max(0, bb * bb - 4 * aa * cc))
        return (ratio + (-bb - root) / (2 * aa), ratio + (-bb + root) / (2 * aa))
    }

    private static func group(index: Int, label: String, sample: [Observation], options: Options,
                              design: Design, fit: Fit, percents: [Double], cancellation: () throws -> Void) throws -> Group {
        let coefficients = fit.model.estimates + (fit.hasNaturalError ? [fit.natural] : [])
        let cov = fit.covariance, critical = options.critical
        let atCenter = design.basis(group: index, at: design.center, extra: fit.hasNaturalError)
        var slope = Array(repeating: 0.0, count: atCenter.count)
        slope[1] = 1
        if !design.parallel, index > 0 { slope[index + design.groupCount] = 1 }
        let a = LinearRegression.dot(atCenter, coefficients), b = LinearRegression.dot(slope, coefficients)
        func predictor(_ x: Double) -> [Double] { zip(atCenter, slope).map { $0 + x * $1 } }
        func error(_ gradient: [Double]) -> Double { sqrt(max(0, cov.quadratic(gradient))) }
        func probability(_ stress: Double) -> Probability {
            let x = (options.distribution.transform(stress) - design.center) / design.scale
            var gradient = predictor(x)
            let eta = a + b * x
            let value = Evaluation(eta, link: options.distribution.link, natural: fit.natural)
            let se: Double
            if fit.hasNaturalError {
                gradient = gradient.map { $0 * value.density }
                gradient[gradient.count - 1] = value.baseComplement
                se = error(gradient)
            } else {
                se = value.density * error(gradient)
            }
            if fit.hasNaturalError || options.normalApproximation {
                func interval(_ p: Double) -> Estimate {
                    bounds(p, se: se, critical: critical, side: .twoSided, constrainProbability: true)
                }
                return Probability(stress: stress, failure: interval(value.p), survival: interval(value.q))
            }
            let width = design.scale / b
            let widthGradient = slope.map { -design.scale * $0 / (b * b) }
            let locationGradient = predictor(-a / b).map { -design.scale * $0 / b }
            let residual = zip(locationGradient, widthGradient).map { -$0 - eta * $1 }
            let limits = ratioLimits(eta, denominator: width, residual: residual, divisor: widthGradient,
                                     covariance: cov, critical: critical)
            let lower = limits.0.map { Evaluation($0, link: options.distribution.link, natural: fit.natural) }
            let upper = limits.1.map { Evaluation($0, link: options.distribution.link, natural: fit.natural) }
            return Probability(stress: stress,
                failure: Estimate(value: value.p, standardError: se, lower: lower?.p, upper: upper?.p),
                survival: Estimate(value: value.q, standardError: se, lower: upper?.q, upper: lower?.q))
        }

        let percentiles = try percents.enumerated().map { i, percent -> Percentile in
            if i.isMultiple(of: 256) { try cancellation() }
            let p = percent / 100
            guard b != 0, p > fit.natural else { return Percentile(percent: percent, estimate: nil) }
            let z = options.distribution.quantile((p - fit.natural) / (1 - fit.natural))
            let x = (z - a) / b
            var gradient = predictor(x)
            if fit.hasNaturalError {
                let value = options.distribution.link.evaluate(z)
                guard value.slope > 0 else { return Percentile(percent: percent, estimate: nil) }
                gradient[gradient.count - 1] = value.complement / ((1 - fit.natural) * value.slope)
            }
            let v = max(0, cov.quadratic(gradient))
            let scale = design.scale, center = design.center
            let stress = center + x * scale, se = scale * sqrt(v) / abs(b)
            let limits: (Double?, Double?)
            if options.normalApproximation {
                limits = (stress - critical * se, stress + critical * se)
            } else {
                let interval = ratioLimits(x, denominator: b, residual: gradient.map { -$0 }, divisor: slope,
                                           covariance: cov, critical: critical)
                limits = (interval.0.map { center + scale * $0 }, interval.1.map { center + scale * $0 })
            }
            let logged = options.distribution.logarithmic
            let estimate = Estimate(value: logged ? exp(stress) : stress, standardError: logged ? exp(stress) * se : se,
                lower: options.side == .upper ? nil : limits.0.map { logged ? exp($0) : $0 },
                upper: options.side == .lower ? nil : limits.1.map { logged ? exp($0) : $0 })
            return Percentile(percent: percent, estimate: estimate.valid ? estimate : nil)
        }
        var parameters: [Parameter] = [], summary: [Parameter] = []
        if b > 0 {
            let location = design.center - design.scale * a / b, scale = design.scale / b
            let locationGradient = predictor(-a / b).map { -design.scale * $0 / b }
            let scaleGradient = slope.map { -design.scale * $0 / (b * b) }
            let locationError = error(locationGradient), scaleError = error(scaleGradient)
            if options.distribution == .weibull {
                parameters = [
                    Parameter(name: "Форма", estimate: bounds(1 / scale, se: scaleError / (scale * scale), critical: critical, side: options.side, positive: true)),
                    Parameter(name: "Масштаб", estimate: bounds(exp(location), se: exp(location) * locationError, critical: critical, side: options.side, positive: true))
                ]
            } else {
                parameters = [
                    Parameter(name: options.distribution == .normal ? "Среднее" : "Положение",
                              estimate: bounds(location, se: locationError, critical: critical, side: options.side)),
                    Parameter(name: options.distribution == .normal ? "Ст. отклонение" : "Масштаб",
                              estimate: bounds(scale, se: scaleError, critical: critical, side: options.side, positive: true))
                ]
            }
            parameters = parameters.filter { $0.estimate.valid }
            if options.brief == 3 { summary = characteristics(options.distribution, location: location, scale: scale) }
        }
        let potency: Estimate?
        if index > 0, options.distribution.logarithmic, design.parallel, b > 0 {
            let shift = fit.model.estimates[index + 1], slopeRaw = b / design.scale
            let logarithm = -shift / slopeRaw, ratio = exp(logarithm)
            let denominator = slope.map { $0 / design.scale }
            var residual = denominator.map { -logarithm * $0 }
            residual[index + 1] -= 1
            let limits = ratioLimits(logarithm, denominator: slopeRaw, residual: residual, divisor: denominator,
                                     covariance: cov, critical: critical)
            let value = Estimate(value: ratio, standardError: ratio * error(residual) / slopeRaw,
                                 lower: options.side == .upper ? nil : limits.0.map(exp),
                                 upper: options.side == .lower ? nil : limits.1.map(exp))
            potency = value.valid ? value : nil
        } else { potency = nil }
        let prediction = options.stresses.map(probability)
        let graph: [Probability]
        if !options.graphs.isDisjoint(with: [.probability, .failure, .survival]), let lo = sample.first?.stress, let hi = sample.last?.stress {
            let low = options.distribution.transform(lo), high = options.distribution.transform(hi)
            graph = (0...80).map { index in
                let position = Double(index) / 80
                let x = low * (1 - position) + high * position
                return probability(options.distribution.logarithmic ? exp(x) : x)
            }
        } else { graph = [] }
        return Group(label: label, parameters: parameters, characteristics: summary,
                     percentiles: percentiles, probabilities: prediction, graph: graph, potency: potency)
    }

    private static func characteristics(_ distribution: Distribution, location: Double, scale: Double) -> [Parameter] {
        let mean: Double?, sd: Double?
        switch distribution {
        case .normal:
            mean = location; sd = scale
        case .logistic:
            mean = location; sd = scale * Double.pi / sqrt(3)
        case .extreme:
            mean = location - 0.5772156649015329 * scale; sd = scale * Double.pi / sqrt(6)
        case .lognormal:
            let value = exp(location + scale * scale / 2)
            mean = value; sd = value * sqrt(expm1(scale * scale))
        case .loglogistic:
            func moment(_ n: Double) -> Double {
                let x = Double.pi * n * scale
                return exp(n * location) * x / sin(x)
            }
            mean = scale < 1 ? moment(1) : nil
            sd = scale < 0.5 ? sqrt(max(0, moment(2) - pow(moment(1), 2))) : nil
        case .weibull:
            let a: Double = lgamma(1 + scale)
            let b: Double = lgamma(1 + 2 * scale)
            let value = exp(location + a)
            mean = value; sd = value * sqrt(max(0, expm1(b - 2 * a)))
        }
        let quartiles = [0.25, 0.5, 0.75].map { fraction in
            let value = location + scale * distribution.quantile(fraction)
            return distribution.logarithmic ? exp(value) : value
        }
        return zip(["Среднее", "Ст. отклонение", "Квартиль 25 %", "Медиана", "Квартиль 75 %"], [mean, sd] + quartiles.map(Optional.some))
            .compactMap { name, value in
                guard let value, value.isFinite else { return nil }
                return Parameter(name: name, estimate: Estimate(value: value, standardError: nil, lower: nil, upper: nil))
            }
    }
}
