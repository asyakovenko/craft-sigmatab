import Foundation

public enum ReliabilityDistributionID {
    public static let title = "Подбор распределения с цензурированием"
    public typealias Model = DistributionIdentification.Model
    public static let models: [Model] = [.smallestExtreme, .weibull, .shiftedWeibull, .exponential,
        .shiftedExponential, .normal, .lognormal, .shiftedLognormal, .logistic, .loglogistic, .shiftedLoglogistic]
    public static let defaultModels: [Model] = [.weibull, .lognormal, .exponential, .normal]

    public enum Method: String, CaseIterable, Codable, Sendable {
        case likelihood = "Максимальное правдоподобие"
        case leastSquares = "Наименьшие квадраты (LSXY)"
    }

    public enum Position: String, CaseIterable, Codable, Sendable {
        case medianRank = "Медианный ранг"
        case herdJohnson = "Херд — Джонсон"
        case modifiedKaplanMeier = "Модифицированный Каплан — Мейер"
        case kaplanMeier = "Каплан — Мейер"

        public var command: String {
            switch self {
            case .medianRank: "MEDRANK"
            case .herdJohnson: "HJ"
            case .modifiedKaplanMeier: "MKM"
            case .kaplanMeier: "KM"
            }
        }

        func probability(forIndex index: Int, count: Int) -> Double {
            let i = Double(index), n = Double(count)
            switch self {
            case .medianRank: return (i + 0.7) / (n + 0.4)
            case .herdJohnson: return (i + 1) / (n + 1)
            case .modifiedKaplanMeier: return (i + 0.5) / n
            case .kaplanMeier: return index == count - 1 ? 1 - 0.1 / n : (i + 1) / n
            }
        }
    }

    public enum Ties: String, CaseIterable, Codable, Sendable {
        case all = "Все точки"
        case average = "Медиана"
        case maximum = "Максимум"
    }

    public enum ConfidenceSide: String, CaseIterable, Codable, Sendable {
        case twoSided = "Двусторонний"
        case lower = "Нижняя граница"
        case upper = "Верхняя граница"
    }

    public enum Censoring: Sendable {
        case none
        case indicator(Column, value: Cell? = nil)
        case time(Double)
        case failureRank(Int)
    }

    public struct Input: Sendable {
        public let time: Column
        public let frequency: Column?
        public let censoring: Censoring
        let failureMode: Column?

        public init(time: Column, frequency: Column? = nil, censoring: Censoring = .none) {
            self.init(time: time, frequency: frequency, censoring: censoring, failureMode: nil)
        }

        init(time: Column, frequency: Column?, censoring: Censoring, failureMode: Column?) {
            self.time = time
            self.frequency = frequency
            self.censoring = censoring
            self.failureMode = failureMode
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var models = defaultModels
        public var method = Method.likelihood
        public var position = Position.medianRank
        public var ties = Ties.all
        public var percentiles = [1.0, 5, 10, 50]
        public var confidence = 0.95
        public var confidenceSide = ConfidenceSide.twoSided
        public var separate = false
        public var title: String?
        public var xLabel: String?
        public var xMinimum: Double?
        public var xMaximum: Double?

        public init() {}

        var valid: Bool {
            !models.isEmpty && models.allSatisfy(ReliabilityDistributionID.models.contains)
                && Set(models).count == models.count && !percentiles.isEmpty
                && percentiles.allSatisfy { $0 > 0 && $0 < 100 }
                && Set(percentiles).count == percentiles.count
                && confidence > 0 && (1 + confidence) / 2 < 1
                && (xMinimum?.isFinite ?? true) && (xMaximum?.isFinite ?? true)
                && (xMinimum ?? -.infinity) < (xMaximum ?? .infinity)
        }
    }

    public struct Point: Codable, Equatable, Sendable {
        public let time: Double
        public let probability: Double
    }

    public struct Estimate: Codable, Equatable, Sendable {
        public let value: Double
        public let standardError: Double?
        public let lower: Double?
        public let upper: Double?

        var valid: Bool {
            value.isFinite && (standardError.map { $0 >= 0 && $0.isFinite } ?? true)
                && (lower?.isFinite ?? true) && (upper?.isFinite ?? true)
                && (lower ?? -.infinity) <= (upper ?? .infinity)
        }
    }

    public struct Candidate: Codable, Equatable, Identifiable, Sendable {
        public let model: Model
        public let parameters: [Double]
        public let statistic: Double?
        public let correlation: Double?
        public let percentiles: [Estimate?]
        public let meanTime: Estimate?
        public let line: [Point]
        public let issue: String?
        public let inference: Inference?
        public var id: Model { model }
        public var threshold: Double { model.nested != nil ? parameters.last ?? 0 : 0 }
    }

    public struct Inference: Codable, Equatable, Sendable {
        public let parameters: [Estimate]
        public let probabilities: [Estimate?]
        public let logLikelihood: Double?
        public internal(set) var covariance: [[Double]]? = nil
    }

    public struct Sample: Codable, Equatable, Sendable {
        public let name: String
        public let failures: Int
        public let censored: Int
        public let missing: Int
        public let points: [Point]
        public let candidates: [Candidate]
        public var intervalCounts: IntervalReliability.Counts? = nil
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let samples: [Sample]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: samples.first?.intervalCounts == nil ? ReliabilityDistributionID.title : IntervalReliability.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], reliabilityDistributionID: self)
        }

        func validate() throws {
            func valid(_ point: Point) -> Bool {
                point.time.isFinite && point.probability > 0 && point.probability < 1
            }
            guard options.valid, !inputs.isEmpty, !samples.isEmpty, samples.allSatisfy({ sample in
                (1...WorkbookReading.maxCells).contains(sample.failures)
                && (0...(WorkbookReading.maxCells - sample.failures)).contains(sample.censored) && sample.missing >= 0
                && (sample.intervalCounts.map { counts in
                    (0...sample.failures).contains(counts.exact) && (0...(sample.failures - counts.exact)).contains(counts.left)
                    && counts.interval == sample.failures - counts.exact - counts.left && counts.right == sample.censored
                } ?? !sample.points.isEmpty)
                && sample.points.count <= sample.failures && sample.points.allSatisfy(valid)
                && sample.candidates.map(\.model) == options.models && sample.candidates.allSatisfy { fit in
                    fit.parameters.allSatisfy(\.isFinite) && (fit.statistic.map { $0 >= 0 && $0.isFinite } ?? true)
                    && (fit.correlation.map { (0...1).contains($0) } ?? true) && fit.line.allSatisfy(valid)
                    && (fit.meanTime?.valid ?? true) && fit.percentiles.allSatisfy { $0?.valid ?? true }
                    && (fit.inference.map { inference in
                        inference.parameters.map(\.value) == fit.parameters && inference.parameters.allSatisfy(\.valid)
                        && (inference.logLikelihood?.isFinite ?? true)
                        && (inference.covariance.map { matrix in
                            (1...3).contains(matrix.count) && matrix.count <= fit.parameters.count
                            && matrix.allSatisfy { $0.count == matrix.count && $0.allSatisfy(\.isFinite) }
                            && matrix.indices.allSatisfy { matrix[$0][$0] >= 0 }
                        } ?? true)
                        && inference.probabilities.allSatisfy { estimate in
                            guard let estimate else { return true }
                            return estimate.valid && (0...1).contains(estimate.value)
                                && (estimate.lower.map { (0...1).contains($0) } ?? true)
                                && (estimate.upper.map { (0...1).contains($0) } ?? true)
                        }
                    } ?? true)
                    && (fit.issue == nil ? fit.percentiles.count == options.percentiles.count : fit.line.isEmpty)
                }
            }) else { throw SigmaError.invalid("Повреждён отчёт подбора распределений с цензурированием.") }
        }
    }

    struct Record {
        let time: Double
        let weight: Int
        let failure: Bool
        var cause: Cell? = nil
    }

    struct PreparedSample {
        let name: String
        let records: [Record]
        let missing: Int
        let failures: Int
        let censored: Int
    }

    private static let badInput = SigmaError.invalid("Проверьте столбцы времени, частот и цензурирования.")

    public static func run(_ inputs: [Input], by group: Column? = nil, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid else { throw badInput }
        let (names, samples) = try prepare(inputs, by: group, cancellation: cancellation)
        let fits = try samples.map { try fit($0, options: options, cancellation: cancellation) }
        return Result(options: options, inputs: names, samples: fits)
    }

    static func fit(_ sample: PreparedSample, options: Options, times: [Double]? = nil, cancellation: () throws -> Void) throws -> Sample {
        try cancellation()
        guard sample.failures > 0 else { throw SigmaError.invalid("В выборке «\(sample.name)» нет наблюдаемых отказов.") }
        let points = try plotPositions(sample.records, count: sample.failures + sample.censored,
                                       options: options, cancellation: cancellation)
        let fits = try options.models.map { model in
            try cancellation()
            do {
                return try candidate(model, data: sample.records, points: points, options: options, times: times, cancellation: cancellation)
            } catch let error as SigmaError {
                return Candidate(model: model, parameters: [], statistic: nil, correlation: nil,
                                 percentiles: [], meanTime: nil, line: [], issue: error.localizedDescription, inference: nil)
            }
        }
        return Sample(name: sample.name, failures: sample.failures, censored: sample.censored,
                      missing: sample.missing, points: points, candidates: fits)
    }

    static func prepare(_ inputs: [Input], by group: Column?,
                        cancellation: () throws -> Void) throws -> ([String], [PreparedSample]) {
        guard (1...50).contains(inputs.count), group == nil || inputs.count == 1 else { throw badInput }
        var names: [String] = [], samples: [PreparedSample] = []
        func include(_ column: Column) {
            if !names.contains(column.name) { names.append(column.name) }
        }
        for input in inputs {
            try cancellation()
            include(input.time)
            if let frequency = input.frequency { include(frequency) }
            if case .indicator(let indicator, _) = input.censoring { include(indicator) }
            if let group { include(group) }
            for (name, raw, missing) in try records(input, by: group, cancellation: cancellation) {
                try cancellation()
                let outcomes = try applyCutoff(raw, censoring: input.censoring)
                let failures = outcomes.reduce(0) { $0 + ($1.failure ? $1.weight : 0) }
                let count = outcomes.reduce(0) { $0 + $1.weight }
                samples.append(PreparedSample(name: name, records: outcomes, missing: missing,
                                              failures: failures, censored: count - failures))
            }
        }
        guard !samples.isEmpty else { throw badInput }
        return (names, samples)
    }

    static func intervalsWithFailureModes(_ inputs: [Input], by group: Column?,
                                          cancellation: () throws -> Void) throws -> [IntervalReliability.Input] {
        let (_, samples) = try prepare(inputs, by: group, cancellation: cancellation)
        return samples.map { sample in
            let rows = sample.records
            let times = rows.map { Cell.number($0.time) }
            let upper = rows.map { $0.failure ? Cell.number($0.time) : .missing }
            let causes = rows.map { $0.failure ? $0.cause ?? .missing : .missing }
            let causeKind: Column.Kind = causes.contains { if case .text = $0 { true } else { false } } ? .text : .numeric
            return IntervalReliability.Input(
                lower: Column(id: "", name: sample.name, kind: .numeric, values: times),
                upper: Column(id: "", name: "Конец", kind: .numeric, values: upper),
                frequency: Column(id: "", name: "Частота", kind: .numeric, values: rows.map { .number(Double($0.weight)) }),
                failureMode: Column(id: "", name: "Причина отказа", kind: causeKind, values: causes))
        }
    }

    private static func records(_ input: Input, by group: Column?,
                                cancellation: () throws -> Void) throws -> [(String, [Record], Int)] {
        guard input.time.kind == .numeric, input.frequency?.kind != .text,
              input.frequency?.kind != .dateSerial else { throw badInput }
        let indicator: Column?, censored: Cell?
        if case .indicator(let column, let explicit) = input.censoring {
            let levels = Set(column.values.filter { $0 != .missing })
            guard column.kind != .dateSerial, (1...2).contains(levels.count),
                  explicit.map(levels.contains) ?? true else { throw badInput }
            indicator = column
            censored = explicit ?? levels.sorted(by: Cell.levelPrecedes).first
        } else {
            indicator = nil
            censored = nil
        }
        var strata: [Cell: [Record]] = [:], missing: [Cell: Int] = [:]
        var weightedCount = 0
        for row in 0..<min(input.time.dataRowCount, input.time.values.count) {
            if row.isMultiple(of: 256) { try cancellation() }
            let key: Cell
            if let group {
                guard group.values.indices.contains(row), group.values[row] != .missing else { continue }
                key = group.values[row]
            } else { key = .text(input.time.name) }
            let status = indicator.flatMap { $0.values.indices.contains(row) ? $0.values[row] : nil }
            let weightValue = input.frequency.flatMap { $0.values.indices.contains(row) ? $0.values[row].number : nil }
            guard let value = input.time.values[row].number, value.isFinite,
                  indicator == nil || (status != nil && status != .missing),
                  input.frequency == nil || weightValue != nil else {
                missing[key, default: 0] += 1
                continue
            }
            guard let weight = Int(exactly: weightValue ?? 1), weight >= 0,
                  weight <= WorkbookReading.maxCells - weightedCount else { throw badInput }
            if weight == 0 { continue }
            weightedCount += weight
            let cause = input.failureMode.flatMap { $0.values.indices.contains(row) ? $0.values[row] : nil }
            strata[key, default: []].append(Record(time: value, weight: weight,
                                                 failure: censored == nil || status != censored, cause: cause))
        }
        return strata.keys.sorted(by: Cell.levelPrecedes).map { key in
            (key.text, strata[key]!.sorted { first, second in
                first.time == second.time ? (first.failure && !second.failure) : first.time < second.time
            }, missing[key, default: 0])
        }
    }

    private static func applyCutoff(_ records: [Record], censoring: Censoring) throws -> [Record] {
        switch censoring {
        case .none, .indicator: return records
        case .time(let t):
            guard t.isFinite else { throw badInput }
            return records.map { $0.time < t ? $0 : Record(time: t, weight: $0.weight, failure: false) }
        case .failureRank(let rank):
            let n = records.reduce(0) { $0 + $1.weight }
            guard (1...n).contains(rank) else { throw badInput }
            var remaining = rank - 1
            var output: [Record] = []
            for row in records {
                if row.weight <= remaining {
                    output.append(row)
                    remaining -= row.weight
                } else {
                    if remaining > 0 { output.append(Record(time: row.time, weight: remaining, failure: true, cause: row.cause)) }
                    output.append(Record(time: row.time, weight: n - rank + 1, failure: false))
                    break
                }
            }
            return output
        }
    }

    static func plotPositions(_ records: [Record], count: Int, options: Options,
                                     cancellation: () throws -> Void) throws -> [Point] {
        let n = Double(count)
        var rank = 0.0, survival = 1.0, remaining = count
        var points: [Point] = [], tied: [Double] = []
        var time: Double?
        func flush() {
            guard let time, !tied.isEmpty else { return }
            let value = options.ties == .maximum ? tied[tied.count - 1]
                : (tied[(tied.count - 1) / 2] + tied[tied.count / 2]) / 2
            points.append(Point(time: time, probability: value))
            tied.removeAll(keepingCapacity: true)
        }
        for row in records {
            try cancellation()
            if !row.failure { remaining -= row.weight; continue }
            if time != row.time { flush(); time = row.time }
            for _ in 0..<row.weight {
                if remaining.isMultiple(of: 512) { try cancellation() }
                let atRisk = Double(remaining)
                let p: Double
                switch options.position {
                case .medianRank:
                    rank += (n + 1 - rank) / (atRisk + 1)
                    p = (rank - 0.3) / (n + 0.4)
                case .herdJohnson:
                    survival *= atRisk / (atRisk + 1)
                    p = 1 - survival
                case .kaplanMeier, .modifiedKaplanMeier:
                    let next = survival * ((atRisk - 1) / atRisk)
                    if options.position == .modifiedKaplanMeier { p = 1 - (survival + next) / 2 }
                    else { p = 1 - (next == 0 ? 0.1 * survival : next) }
                    survival = next
                }
                remaining -= 1
                if options.ties == .all { points.append(Point(time: row.time, probability: p)) }
                else { tied.append(p) }
            }
        }
        flush()
        return points
    }

    public static func timeCoordinate(_ time: Double, model: Model, threshold: Double) -> Double? {
        let raw = time - threshold
        let value = usesLogTime(model) ? log(raw) : raw
        return value.isFinite ? value : nil
    }

    public static func probabilityCoordinate(_ probability: Double, model: Model) -> Double {
        family(model).quantile(probability)
    }

    static func usesLogTime(_ model: Model) -> Bool {
        [.weibull, .shiftedWeibull, .lognormal, .shiftedLognormal, .exponential,
         .shiftedExponential, .loglogistic, .shiftedLoglogistic].contains(model)
    }

    static func family(_ model: Model) -> EstimationTestPlan.Family {
        switch model {
        case .normal, .lognormal, .shiftedLognormal: .normal
        case .logistic, .loglogistic, .shiftedLoglogistic: .logistic
        default: .extreme
        }
    }
}

extension ReliabilityDistributionID.Model {
    public var reliabilityParameterLabels: [String] {
        switch self {
        case .weibull: ["Форма", "Масштаб"]
        case .shiftedWeibull: ["Форма", "Масштаб", "Порог"]
        case .exponential: ["Масштаб"]
        case .shiftedExponential: ["Масштаб", "Порог"]
        case .shiftedLognormal, .shiftedLoglogistic: ["Положение", "Масштаб", "Порог"]
        default: ["Положение", "Масштаб"]
        }
    }
}

extension ReliabilityDistributionID.Estimate {
    var valueAndLimits: [Cell] {
        [.number(value), lower.map(Cell.number) ?? .missing, upper.map(Cell.number) ?? .missing]
    }

    var estimateCells: [Cell] {
        [.number(value), standardError.map(Cell.number) ?? .missing,
         lower.map(Cell.number) ?? .missing, upper.map(Cell.number) ?? .missing]
    }
}
