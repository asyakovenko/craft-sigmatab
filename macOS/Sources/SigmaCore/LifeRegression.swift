import Foundation

public enum LifeRegression {
    public static let title = "Регрессия по данным о сроке службы"
    public typealias Distribution = EstimationTestPlan.Distribution
    public typealias Side = Probit.Side
    public typealias Relationship = AcceleratedTestPlan.Relationship

    public enum Graph: String, CaseIterable, Codable, Sendable {
        case standardized = "SPPLOT", coxSnell = "EPPLOT"
        public var title: String {
            self == .standardized ? "Стандартизованные остатки" : "Остатки Кокса — Снелла"
        }
    }

    public enum Output: String, CaseIterable, Sendable {
        case residual = "RESIDUAL", standardized = "SRESIDUAL", coxSnell = "CRESIDUAL"
        case percentile = "PERCENTILE", percentileError = "SEPERCENTILE", percentileLimits = "CLPERCENTILE"
        case survival = "SURVPROBABILITY", survivalLimits = "CLSURVPROBABILITY"
        case failure = "CFPROBABILITY", failureLimits = "CLCFPROBABILITY"
        case coefficient = "COEFFICIENT", coefficientError = "SECOEFFICIENT", coefficientLimits = "CLCOEFFICIENT"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var distribution: Distribution = .weibull
        public var relationship: Relationship = .linear
        public var acceleration: Acceleration?
        public var confidence = 0.95
        public var side: Side = .twoSided
        public var iterations = 20
        public var likelihoodTolerance = 1e-9
        public var coefficientTolerance = 1e-9
        public var rankTolerance = 1e-18
        public var fixedShapeOrScale: Double?
        public var start: [Double]?
        public var percents: [Double] = []
        public var times: [Double] = []
        public var profiles: [[Cell]] = []
        public var predictObserved = false
        public var failureProbabilities = false
        public var graphs: Set<Graph> = [.standardized, .coxSnell]
        public var graphConfidence = false
        public var brief = 2
        public var showSteps = false
        public init() {}

        var valid: Bool {
            (0 < confidence && confidence < 1) && (1...10_000).contains(iterations)
                && [likelihoodTolerance, coefficientTolerance, rankTolerance].allSatisfy { $0.isFinite && $0 > 0 }
                && (fixedShapeOrScale.map { $0.isFinite && $0 > 0 && distribution != .exponential } ?? true)
                && (start?.allSatisfy(\.isFinite) ?? true) && (0...3).contains(brief)
                && percents.allSatisfy { 0 < $0 && $0 < 100 } && times.allSatisfy(\.isFinite)
                && percents.count <= 1_000 && times.count <= 1_000 && profiles.count <= 10_000
                && (percents.count + times.count) * profiles.count <= 100_000
                && (acceleration?.valid ?? true)
        }
    }

    public struct Input: Sendable {
        let response: Column
        let end: Column?
        let censor: Column?
        let censorValue: Cell?
        let frequency: Column?
        let predictors: [Column]
        let factors: Set<String>
        let references: [String: Cell]
        let terms: [RegressionTerm]?

        public init(response: Column, end: Column? = nil, censor: Column? = nil, censorValue: Cell? = nil,
                    frequency: Column? = nil, predictors: [Column], factors: Set<String> = [],
                    references: [String: Cell] = [:], terms: [RegressionTerm]? = nil) {
            self.response = response
            self.end = end
            self.censor = censor
            self.censorValue = censorValue
            self.frequency = frequency
            self.predictors = predictors
            self.factors = factors
            self.references = references
            self.terms = terms
        }
    }

    public struct Estimate: Codable, Equatable, Sendable {
        public let value: Double
        public let standardError: Double?
        public let lower: Double?
        public let upper: Double?

        var valid: Bool {
            [value, standardError ?? 0, lower ?? 0, upper ?? 0].allSatisfy(\.isFinite)
                && (standardError ?? 0) >= 0
        }
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let name: String
        public let estimate: Estimate
        public let z: Double?
        public let p: Double?
    }

    public struct Prediction: Codable, Equatable, Sendable {
        public let profile: [Cell]
        public let at: Double
        public let estimate: Estimate
        public let survival: Estimate?
    }

    public struct Point: Codable, Equatable, Sendable {
        public let value: Double
        public let probability: Double
        public let theoretical: Double
    }

    public struct Band: Codable, Equatable, Sendable {
        public let theoretical: Double
        public let lower: Double?
        public let upper: Double?
    }

    struct Residual: Codable, Equatable, Sendable {
        let row: Int
        let ordinary: Double
        let standardized: Double
        let coxSnell: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public let inputs: [String]
        public let options: Options
        public let predictors: [RegressionPredictor]
        public let counts: IntervalReliability.Counts
        public let excluded: Int
        public let logLikelihood: Double
        public let steps: [Double]
        public let coefficients: [Coefficient]
        public let percentiles: [Prediction]
        public let probabilities: [Prediction]
        public let tests: [RegressionChiSquareTest]
        public let graphs: [Graph: [Point]]
        public let confidenceBands: [Graph: [Band]]
        public let accelerationPlots: AccelerationPlots?
        public let adjustedAndersonDarling: Double?
        public let diagnosticIssue: String?
        let sourceRows: Int
        let residuals: [Residual]
        let covariance: Data

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: options.acceleration?.specializedAnalysis == true ? acceleratedTitle : title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], lifeRegression: self)
        }

        public func columns(for output: Output) throws -> [Column] {
            func limits(_ values: [Estimate]) -> [[Double?]] {
                (options.side == .upper ? [] : [values.map(\.lower)])
                    + (options.side == .lower ? [] : [values.map(\.upper)])
            }
            let data: [[Double?]]
            switch output {
            case .residual, .standardized, .coxSnell:
                var rows = Array<Double?>(repeating: nil, count: sourceRows)
                for residual in residuals {
                    rows[residual.row] = output == .residual ? residual.ordinary
                        : output == .standardized ? residual.standardized : residual.coxSnell
                }
                data = [rows]
            case .percentile: data = [percentiles.map { $0.estimate.value }]
            case .percentileError: data = [percentiles.map { $0.estimate.standardError }]
            case .percentileLimits: data = limits(percentiles.map(\.estimate))
            case .survival: data = [probabilities.map { $0.survival?.value }]
            case .survivalLimits: data = limits(probabilities.compactMap(\.survival))
            case .failure: data = [probabilities.map { $0.estimate.value }]
            case .failureLimits: data = limits(probabilities.map(\.estimate))
            case .coefficient: data = [coefficients.map { $0.estimate.value }]
            case .coefficientError: data = [coefficients.map { $0.estimate.standardError }]
            case .coefficientLimits: data = limits(coefficients.map(\.estimate))
            }
            guard data.allSatisfy({ !$0.isEmpty }) else { throw SigmaError.invalid("Укажите условия прогноза для \(output.rawValue).") }
            return data.enumerated().map { index, values in
                Column(id: "", name: output.rawValue + String(index + 1), kind: .numeric,
                       values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: values.count)
            }
        }

        public func covarianceColumns() throws -> [Column] {
            let size = coefficients.count
            guard let matrix = MixedMatrix(rows: size, columns: size, packed: covariance) else { throw invalid }
            return (0..<size).map { column in
                Column(id: "", name: "VCCOEF\(column + 1)", kind: .numeric,
                       values: (0..<size).map { .number(matrix[$0, column]) })
            }
        }

        var exportTables: [MinitabProjectTable] {
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            func values(_ estimate: Estimate?) -> [Cell] {
                [number(estimate?.value), number(estimate?.standardError), number(estimate?.lower), number(estimate?.upper)]
            }
            let section = options.acceleration?.specializedAnalysis == true ? acceleratedTitle : title
            let headers = ["Оценка", "SE", "Нижняя граница", "Верхняя граница"]
            let totals = [counts.exact, counts.right, counts.left, counts.interval, excluded].map { Cell.number(Double($0)) }
            var tables = [
                MinitabProjectTable(section: section, title: "Цензурирование",
                                    headers: ["Точные отказы", "Правое", "Левое", "Интервальное", "Исключено", "LogLikelihood"],
                                    rows: [totals + [.number(logLikelihood)]]),
                MinitabProjectTable(section: section, title: "Коэффициенты", headers: ["Член"] + headers + ["Z", "p"],
                                    rows: coefficients.map { [.text($0.name)] + values($0.estimate) + [number($0.z), number($0.p)] })
            ]
            if !tests.isEmpty { tables.append(.chiSquare(tests, section: section)) }
            let names = predictors.map(\.name)
            if !percentiles.isEmpty {
                tables.append(.init(section: section, title: "Процентили срока службы", headers: names + ["Процент"] + headers,
                                    rows: percentiles.map { $0.profile + [.number($0.at)] + values($0.estimate) }))
            }
            if !probabilities.isEmpty {
                let failure = options.failureProbabilities
                tables.append(.init(section: section, title: failure ? "Вероятность отказа" : "Вероятность выживания",
                                    headers: names + ["Время"] + headers, rows: probabilities.map {
                    $0.profile + [.number($0.at)] + values(failure ? $0.estimate : $0.survival)
                }))
            }
            return tables
        }

        func validate() throws {
            guard options.valid, (1...WorkbookReading.maxCells).contains(sourceRows), logLikelihood.isFinite,
                  (accelerationPlots?.validate(predictorCount: predictors.count) ?? true),
                  steps.allSatisfy(\.isFinite), !coefficients.isEmpty, coefficients.count <= LikelihoodRegression.maxParameters,
                  (adjustedAndersonDarling.map { $0.isFinite && $0 >= 0 } ?? true),
                  tests.allSatisfy({ $0.df > 1 && $0.statistic.isFinite && (0...1).contains($0.p) }),
                  confidenceBands.values.joined().allSatisfy({ $0.theoretical.isFinite && ($0.lower?.isFinite ?? true) && ($0.upper?.isFinite ?? true) }),
                  coefficients.allSatisfy({ $0.estimate.valid && ($0.z?.isFinite ?? true) && ($0.p.map { (0...1).contains($0) } ?? true) }),
                  percentiles.allSatisfy({ $0.at.isFinite && $0.estimate.valid }),
                  probabilities.allSatisfy({ $0.at.isFinite && $0.estimate.valid && ($0.survival?.valid ?? false) }),
                  residuals.allSatisfy({ (0..<sourceRows).contains($0.row) && [$0.ordinary, $0.standardized, $0.coxSnell].allSatisfy(\.isFinite) }),
                  graphs.values.joined().allSatisfy({ $0.value.isFinite && (0..<1).contains($0.probability) && $0.theoretical.isFinite })
            else { throw invalid }
            _ = try covarianceColumns()
        }
    }

    static let invalid = SigmaError.invalid("Проверьте данные и параметры регрессии по сроку службы.")
    private static let noConvergence = SigmaError.invalid("Оценки регрессии по сроку службы не сошлись. Проверьте модель и начальные значения.")
    private typealias Row = IntervalReliability.Observation

    public static func logTime(_ distribution: Distribution) -> Bool {
        [.weibull, .exponential, .lognormal, .loglogistic].contains(distribution)
    }

    public static func run(_ input: Input, options: Options = .init(), cancellation: () throws -> Void = {}) throws -> Result {
        let logarithmic = logTime(options.distribution), family = EstimationTestPlan.Family(options.distribution)
        let ids = Set(input.predictors.map(\.id))
        guard options.valid, !input.predictors.isEmpty, input.factors.isSubset(of: ids),
              Set(input.references.keys).isSubset(of: input.factors),
              input.end == nil || input.censor == nil,
              [input.response, input.end, input.frequency].compactMap({ $0 }).allSatisfy({ $0.kind == .numeric }),
              input.predictors.allSatisfy({ input.factors.contains($0.id) || $0.kind == .numeric }) else { throw invalid }
        if let acceleration = options.acceleration {
            let numeric = ids.subtracting(input.factors)
            guard Set(acceleration.relationships.keys).isSubset(of: numeric),
                  Set(acceleration.design.keys).isSubset(of: numeric), !numeric.isEmpty else { throw invalid }
        }
        let sourceRows = max(input.response.dataRowCount, input.end?.dataRowCount ?? 0)
        guard sourceRows > 0 else { throw invalid }
        let censorValue = input.censorValue ?? input.censor?.values.filter { $0 != .missing }.min(by: Cell.levelPrecedes)
        var original: [Row] = [], transformed: [Row] = [], indices: [Int] = []
        var total = 0, jacobian = 0.0
        func cell(_ column: Column, _ i: Int) -> Cell { i < column.values.count ? column.values[i] : .missing }
        for i in 0..<sourceRows {
            if i.isMultiple(of: 256) { try cancellation() }
            let start = cell(input.response, i).number
            let end = input.end.flatMap { cell($0, i).number }
            guard start != nil || end != nil else { continue }
            if input.predictors.contains(where: { cell($0, i) == .missing }) { continue }
            let row: Row
            let weight: Int
            if let frequency = input.frequency {
                guard let value = cell(frequency, i).number else { continue }
                guard let count = Int(exactly: value), count >= 0, count <= WorkbookReading.maxCells - total else { throw invalid }
                if count == 0 { continue }
                weight = count
            } else { weight = 1 }
            if input.end != nil {
                row = Row(lower: start ?? -.infinity, upper: end ?? .infinity, frequency: weight)
            } else if let start {
                let indicator = input.censor.map { cell($0, i) }
                if indicator == .some(.missing) { continue }
                let censored = indicator != nil && indicator == censorValue
                row = Row(lower: start, upper: censored ? .infinity : start, frequency: weight)
            } else { continue }
            guard row.lower <= row.upper, row.lower < .infinity, row.upper > -.infinity,
                  weight <= WorkbookReading.maxCells - total else { throw invalid }
            if logarithmic, row.upper <= 0 { throw invalid }
            if logarithmic, row.lower <= 0, row.upper == .infinity { continue }
            let lower = logarithmic ? (row.lower > 0 ? log(row.lower) : -.infinity) : row.lower
            let upper = logarithmic ? log(row.upper) : row.upper
            if logarithmic, row.exact { jacobian += Double(weight) * upper }
            transformed.append(Row(lower: lower, upper: upper, frequency: weight))
            original.append(row)
            indices.append(i)
            total += weight
        }
        let counts = IntervalReliability.counts(original)
        guard counts.right < total else { throw SigmaError.invalid("Для регрессии нужны наблюдения со сведениями об отказе.") }
        guard sourceRows <= WorkbookReading.maxCells / input.predictors.count else { throw invalid }

        func transform(_ value: Cell, index: Int) throws -> Cell {
            let id = input.predictors[index].id
            if input.factors.contains(id) { return value }
            guard let number = value.number else { throw invalid }
            let relationship = options.acceleration?.relationships[id] ?? options.relationship
            switch relationship {
            case .arrhenius, .inverseTemperature:
                let numerator = relationship == .arrhenius ? 11604.83 : 1
                let absolute = number + 273.16
                guard absolute > 0, (numerator / absolute).isFinite else { throw invalid }
                return .number(numerator / absolute)
            case .linear, .power:
                return .number(try relationship.transform(number))
            }
        }
        var encoded: [Column] = [], metadata: [RegressionPredictor] = []
        for (index, column) in input.predictors.enumerated() {
            try cancellation()
            let categorical = input.factors.contains(column.id)
            var levels = categorical ? Array(Set(indices.map { cell(column, $0) })).sorted(by: Cell.levelPrecedes) : []
            if let reference = input.references[column.id] {
                guard let index = levels.firstIndex(of: reference) else { throw invalid }
                levels.remove(at: index)
                levels.insert(reference, at: 0)
            }
            guard !categorical || levels.count > 1 else { throw LikelihoodRegression.dependent }
            metadata.append(RegressionPredictor(id: column.id, name: column.name, levels: levels,
                                                coding: categorical ? .reference : nil, nested: nil))
            encoded.append(Column(id: column.id, name: column.name, kind: column.kind,
                                  values: try indices.map { try transform(cell(column, $0), index: index) }))
        }
        if let terms = input.terms {
            let components = Set(terms.map { $0.predictorIDs.sorted() })
            for term in components where term.count > 1 {
                for i in term.indices {
                    var parent = term
                    parent.remove(at: i)
                    guard components.contains(parent) else {
                        throw SigmaError.invalid("Добавьте член модели меньшего порядка: \(parent.joined(separator: "*")).")
                    }
                }
            }
        }
        let design = try RegressionDesign(predictors: metadata, terms: [], limit: LikelihoodRegression.maxParameters,
                                          limitError: invalid, explicitTerms: input.terms)
        guard transformed.count >= design.names.count,
              transformed.count <= WorkbookReading.maxCells / design.names.count else { throw LikelihoodRegression.dependent }
        let x = try LikelihoodRegression.designMatrix(design, predictors: encoded, rows: Array(indices.indices), cancellation: cancellation)
        let normalized = try fit(transformed, x: x, family: family, options: options, cancellation: cancellation)
        let width = design.names.count, logScale = normalized.logScale, scale = exp(logScale)
        let estimatedScale = options.distribution != .exponential && options.fixedShapeOrScale == nil
        let shape = options.distribution == .weibull
        let explicitScale = options.distribution != .exponential
        let scaleParameter = shape ? 1 / scale : scale
        let size = width + (explicitScale ? 1 : 0)
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.side == .twoSided ? 2 : 1))
        var conversion = MixedMatrix(rows: size, columns: normalized.covariance.rows)
        conversion[0, 0] = 1
        for i in 1..<width {
            conversion[0, i] = -x.centers[i] / x.scales[i]
            conversion[i, i] = 1 / x.scales[i]
        }
        if estimatedScale { conversion[width, width] = shape ? -scaleParameter : scaleParameter }
        let covariance = conversion.multiply(normalized.covariance).multiply(conversion, transposeOther: true)
        let coef = conversion.multiply(MixedMatrix(column: normalized.parameters)).values
        func estimate(_ center: Double, se: Double, exponentiate: Bool = false, derivative: Double? = nil,
                      convert: (Double) -> Double = { $0 }) -> Estimate {
            func map(_ value: Double) -> Double { exponentiate ? exp(value) : convert(value) }
            let value = map(center)
            let lower = map(center - critical * se), upper = map(center + critical * se)
            return Estimate(value: value, standardError: se * (derivative ?? (exponentiate ? value : 1)),
                            lower: options.side == .upper || !lower.isFinite ? nil : lower,
                            upper: options.side == .lower || !upper.isFinite ? nil : upper)
        }
        var coefficients = design.names.indices.map { i in
            let error = sqrt(max(0, covariance[i, i]))
            let z = error > 0 ? coef[i] / error : nil
            return Coefficient(name: design.names[i], estimate: estimate(coef[i], se: error),
                               z: z, p: z.map { erfc(abs($0) / sqrt(2)) })
        }
        if explicitScale {
            let scaleEstimate = estimatedScale
                ? estimate(shape ? -logScale : logScale, se: sqrt(max(0, normalized.covariance[width, width])), exponentiate: true)
                : Estimate(value: scaleParameter, standardError: nil, lower: nil, upper: nil)
            coefficients.append(Coefficient(name: shape ? "Форма" : "Масштаб", estimate: scaleEstimate, z: nil, p: nil))
        }

        let tests: [RegressionChiSquareTest]
        if options.brief == 3 {
            let testFit = LikelihoodRegression.Fit(estimates: normalized.parameters, covariance: normalized.covariance,
                                                   eta: [], loss: normalized.loss)
            tests = try design.groups.filter { $0.range.count > 1 }.map {
                try RegressionChiSquareTest.wald($0.name, $0.range, fit: testFit)
            }
        } else { tests = [] }
        let amount = options.percents.count + options.times.count
        if options.predictObserved, amount * indices.count > 100_000 { throw invalid }
        let profiles = options.predictObserved && amount > 0 ? indices.map { i in input.predictors.map { cell($0, i) } } : options.profiles
        guard amount == 0 || !profiles.isEmpty else {
            throw SigmaError.invalid("Укажите значения предикторов для прогноза.")
        }
        let locationCoefficients = Array(normalized.parameters.prefix(width))
        func coordinates(_ profile: [Cell]) throws -> [Double] {
            guard profile.count == metadata.count else { throw invalid }
            let values = try profile.enumerated().map { try transform($0.element, index: $0.offset) }
            let row = try design.row(design.encode(values))
            let coordinates = row.indices.map { (row[$0] - x.centers[$0]) / x.scales[$0] }
            guard coordinates.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            return coordinates
        }
        func line(mu: Double, scale: Double, covariance: MixedMatrix, row: [Double], freeScale: Bool) -> StressLine {
            StressLine(location: mu, scale: scale) { probability in
                let offset = scale * family.quantile(probability)
                let gradient = row + (freeScale ? [offset] : [])
                let error = sqrt(max(0, covariance.quadratic(gradient)))
                return estimate(mu + offset, se: error, exponentiate: logarithmic)
            }
        }
        var percentiles: [Prediction] = [], probabilities: [Prediction] = []
        for profile in profiles {
            try cancellation()
            let normalizedRow = try coordinates(profile)
            let mu = LinearRegression.dot(normalizedRow, locationCoefficients)
            let fitted = line(mu: mu, scale: scale, covariance: normalized.covariance, row: normalizedRow, freeScale: estimatedScale)
            for percent in options.percents {
                percentiles.append(Prediction(profile: profile, at: percent, estimate: fitted.quantile(percent / 100), survival: nil))
            }
            for time in options.times {
                if logarithmic && time <= 0 {
                    probabilities.append(Prediction(profile: profile, at: time,
                        estimate: Estimate(value: 0, standardError: 0, lower: nil, upper: nil),
                        survival: Estimate(value: 1, standardError: 0, lower: nil, upper: nil)))
                    continue
                }
                let z = ((logarithmic ? log(time) : time) - mu) / scale
                let gradient = normalizedRow.map { -$0 / scale } + (estimatedScale ? [-z] : [])
                let error = sqrt(max(0, normalized.covariance.quadratic(gradient)))
                let failure = estimate(z, se: error, derivative: family.density(z), convert: { family.tails($0).failure })
                let survival = Estimate(value: family.tails(z).survival, standardError: failure.standardError,
                    lower: options.side == .upper ? nil : family.tails(z + critical * error).survival,
                    upper: options.side == .lower ? nil : family.tails(z - critical * error).survival)
                probabilities.append(Prediction(profile: profile, at: time, estimate: failure, survival: survival))
            }
        }
        if options.percents.count > 1 {
            let order = Dictionary(zip(options.percents, options.percents.indices), uniquingKeysWith: { first, _ in first })
            percentiles.sort { order[$0.at, default: 0] < order[$1.at, default: 0] }
        }
        if options.times.count > 1 {
            let order = Dictionary(zip(options.times, options.times.indices), uniquingKeysWith: { first, _ in first })
            probabilities.sort { order[$0.at, default: 0] < order[$1.at, default: 0] }
        }
        let fitted = x.matrix.multiply(MixedMatrix(column: Array(normalized.parameters.prefix(width)))).values
        func hazard(_ z: Double) -> Double {
            if family == .extreme { return exp(z) }
            return ReliabilityDistributionID.intervalContribution(lower: z, upper: .infinity, exact: false,
                weight: 1, mu: 0, logSigma: 0, family: family).loss
        }
        var residuals: [Residual] = [], diagnostic: [Row] = []
        for (i, row) in transformed.enumerated() {
            if i.isMultiple(of: 256) { try cancellation() }
            let lower = (row.lower - fitted[i]) / scale, upper = (row.upper - fitted[i]) / scale
            let representative = lower.isFinite && upper.isFinite ? lower + (upper - lower) / 2 : (lower.isFinite ? lower : upper)
            let coxSnell = hazard(representative)
            if coxSnell.isFinite, representative.isFinite {
                residuals.append(Residual(row: indices[i], ordinary: representative * scale, standardized: representative, coxSnell: coxSnell))
            }
            if options.brief > 0 || !options.graphs.isEmpty {
                diagnostic.append(Row(lower: lower, upper: upper, frequency: row.frequency))
            }
        }
        var plots: [Graph: [Point]] = [:], confidenceBands: [Graph: [Band]] = [:]
        var adjustedAndersonDarling: Double?, diagnosticIssue: String?
        if !diagnostic.isEmpty {
            do {
                let empirical = try plotPositions(diagnostic, interval: input.end != nil, total: total, cancellation: cancellation)
                adjustedAndersonDarling = ReliabilityDistributionID.adjustedAndersonDarling(empirical.map {
                    (model: family.tails($0.time).failure, empirical: $0.probability)
                })
                for graph in options.graphs {
                    func axis(_ z: Double) -> Double { graph == .standardized ? z : hazard(z) }
                    plots[graph] = empirical.compactMap { point in
                        let value = axis(point.time), theoretical = axis(family.quantile(point.probability))
                        guard value.isFinite, theoretical.isFinite else { return nil }
                        return Point(value: value, probability: point.probability, theoretical: theoretical)
                    }
                    if options.graphConfidence, let first = empirical.first, let last = empirical.last {
                        let minimum = min(family.quantile(0.01), family.quantile(first.probability))
                        let maximum = max(family.quantile(0.995), family.quantile(last.probability))
                        confidenceBands[graph] = (0...72).compactMap { i in
                            let z = minimum + (maximum - minimum) * Double(i) / 72
                            var gradient = Array(repeating: 0.0, count: normalized.parameters.count)
                            gradient[0] = 1 / scale
                            if estimatedScale { gradient[width] = z }
                            let se = sqrt(max(0, normalized.covariance.quadratic(gradient)))
                            let center = axis(z), lower = axis(z - critical * se), upper = axis(z + critical * se)
                            guard center.isFinite else { return nil }
                            return Band(theoretical: center,
                                        lower: options.side == .upper || !lower.isFinite ? nil : lower,
                                        upper: options.side == .lower || !upper.isFinite ? nil : upper)
                        }
                    }
                }
            } catch let error as SigmaError {
                diagnosticIssue = error.localizedDescription
            }
        }
        let accelerationPlots: AccelerationPlots?
        if let settings = options.acceleration, !settings.graphs.isEmpty {
            let profiles = indices.map { i in input.predictors.map { cell($0, i) } }
            accelerationPlots = try stressPlots(settings: settings, options: options, metadata: metadata, profiles: profiles,
                                                rows: original, transformed: transformed, interval: input.end != nil, logarithmic: logarithmic,
                                                fitted: { profile in
                let row = try coordinates(profile)
                let mu = LinearRegression.dot(row, locationCoefficients)
                guard mu.isFinite else { throw Statistics.rangeError }
                return line(mu: mu, scale: scale, covariance: normalized.covariance, row: row, freeScale: estimatedScale)
            }, individual: { observations in
                var matrix = MixedMatrix(rows: observations.count, columns: 1)
                for i in observations.indices { matrix[i, 0] = 1 }
                var independentOptions = options
                independentOptions.start = nil
                independentOptions.fixedShapeOrScale = nil
                let x = LikelihoodRegression.DesignMatrix(matrix: matrix, centers: [0], scales: [1])
                let model = try fit(observations, x: x, family: family, options: independentOptions, cancellation: cancellation)
                return line(mu: model.parameters[0], scale: exp(model.logScale), covariance: model.covariance, row: [1],
                            freeScale: options.distribution != .exponential)
            }, cancellation: cancellation)
        } else { accelerationPlots = nil }
        let sources = ([input.response, input.end, input.censor, input.frequency].compactMap { $0 } + input.predictors).map(\.name)
        let result = Result(inputs: sources, options: options, predictors: metadata, counts: counts,
                            excluded: sourceRows - indices.count, logLikelihood: -normalized.loss - jacobian,
                            steps: options.showSteps ? normalized.losses.map { -$0 - jacobian } : [],
                            coefficients: coefficients, percentiles: percentiles, probabilities: probabilities,
                            tests: tests, graphs: plots, confidenceBands: confidenceBands, accelerationPlots: accelerationPlots,
                            adjustedAndersonDarling: adjustedAndersonDarling, diagnosticIssue: diagnosticIssue,
                            sourceRows: sourceRows, residuals: residuals, covariance: covariance.packed)
        try result.validate()
        return result
    }

    static func plotPositions(_ rows: [IntervalReliability.Observation], interval: Bool, total: Int, cancellation: () throws -> Void)
        throws -> [ReliabilityDistributionID.Point] {
        if !interval {
            let records = rows.map { ReliabilityDistributionID.Record(time: $0.lower, weight: $0.frequency, failure: $0.exact) }
                .sorted { $0.time == $1.time ? $0.failure && !$1.failure : $0.time < $1.time }
            return try ReliabilityDistributionID.plotPositions(records, count: total, options: .init(), cancellation: cancellation)
        }
        let masses = try IntervalReliability.turnbull(rows.sorted { $0.upper < $1.upper }, tolerance: 1e-6, cancellation: cancellation)
        var cumulative = 0.0
        return masses.compactMap { mass in
            cumulative += mass.probability
            guard mass.upper.isFinite, cumulative > 0, cumulative < 1 - 1e-12 else { return nil }
            return ReliabilityDistributionID.Point(time: mass.upper, probability: cumulative)
        }
    }

    private struct Fit {
        let parameters: [Double]
        let covariance: MixedMatrix
        let logScale: Double
        let loss: Double
        let losses: [Double]
    }

    private static func fit(_ rows: [Row], x: LikelihoodRegression.DesignMatrix, family: EstimationTestPlan.Family,
                            options: Options, cancellation: () throws -> Void) throws -> Fit {
        let p = x.matrix.columns
        let fixed = options.distribution == .exponential ? 0 : options.fixedShapeOrScale.map {
            (options.distribution == .weibull ? -1 : 1) * log($0)
        }
        let scaleEstimated = fixed == nil, size = p + (scaleEstimated ? 1 : 0)
        let observed = rows.map { row in
            row.lower.isFinite && row.upper.isFinite ? row.lower + (row.upper - row.lower) / 2
                : (row.lower.isFinite ? row.lower : row.upper)
        }
        let center = try Statistics.center(observed)
        let spread = observed.reduce(0.0) { hypot($0, $1 - center) } / sqrt(Double(observed.count))
        var theta = Array(repeating: 0.0, count: size)
        theta[0] = center
        if scaleEstimated { theta[p] = log(max(spread, Double.leastNormalMagnitude)) }
        if let start = options.start {
            guard start.count == size, !scaleEstimated || start[p] > 0 else { throw invalid }
            theta[0] = LinearRegression.dot(Array(start.prefix(p)), x.centers) + start[0]
            for i in 1..<p { theta[i] = start[i] * x.scales[i] }
            if scaleEstimated { theta[p] = log(start[p]) }
        }
        let base = x.matrix.multiply(x.matrix, transpose: true)
        guard base.inversePositiveDefinite(relativePivotTolerance: sqrt(options.rankTolerance)) != nil else {
            throw LikelihoodRegression.dependent
        }
        func evaluate(_ theta: [Double]) throws -> ([ReliabilityDistributionID.Likelihood], Double) {
            let location = x.matrix.multiply(MixedMatrix(column: Array(theta.prefix(p)))).values
            let logScale = fixed ?? theta[p]
            var values: [ReliabilityDistributionID.Likelihood] = []
            values.reserveCapacity(rows.count)
            var loss = 0.0
            for (i, row) in rows.enumerated() {
                if i.isMultiple(of: 256) { try cancellation() }
                let value = ReliabilityDistributionID.intervalContribution(lower: row.lower, upper: row.upper, exact: row.exact,
                    weight: Double(row.frequency), mu: location[i], logSigma: logScale, family: family)
                values.append(value)
                loss += value.loss
            }
            return (values, loss)
        }
        var (values, loss) = try evaluate(theta)
        var losses = [loss]
        for iteration in 0...options.iterations {
            try cancellation()
            guard loss.isFinite, values.allSatisfy(\.valid) else { throw noConvergence }
            var weighted = x.matrix
            for column in 0..<p {
                for i in rows.indices { weighted[i, column] *= values[i].mm }
            }
            let block = x.matrix.multiply(weighted, transpose: true)
            var hessian = MixedMatrix(rows: size, columns: size)
            for column in 0..<p {
                for i in column..<p { hessian[i, column] = block[i, column] }
            }
            var gradient = x.matrix.multiply(MixedMatrix(column: values.map(\.mu)), transpose: true).values
            if scaleEstimated {
                let cross = x.matrix.multiply(MixedMatrix(column: values.map(\.ms)), transpose: true).values
                for i in 0..<p { hessian[p, i] = cross[i] }
                hessian[p, p] = values.reduce(0) { $0 + $1.ss }
                gradient.append(values.reduce(0) { $0 + $1.sigma })
            }
            let covariance = hessian.inversePositiveDefinite(relativePivotTolerance: 1e-9)?.matrix
            var inverse = covariance
            var damping = 1e-6
            while inverse == nil && damping <= 1e6 {
                var shifted = hessian
                for i in theta.indices { shifted[i, i] += damping * max(1, abs(hessian[i, i])) }
                inverse = shifted.inversePositiveDefinite()?.matrix
                damping *= 10
            }
            guard let inverse, inverse.values.allSatisfy(\.isFinite) else { throw noConvergence }
            let step = inverse.multiply(MixedMatrix(column: gradient)).values
            let length = step.map(abs).max() ?? .infinity
            if let covariance, length <= options.coefficientTolerance,
               abs(LinearRegression.dot(gradient, step)) <= options.likelihoodTolerance {
                return Fit(parameters: theta, covariance: covariance, logScale: fixed ?? theta[p], loss: loss, losses: losses)
            }
            guard iteration < options.iterations, length.isFinite else { throw noConvergence }
            var fraction = 1.0
            var improved = false
            for _ in 0..<42 {
                let next = zip(theta, step).map { $0 - fraction * $1 }
                let (evaluations, nextLoss) = try evaluate(next)
                if nextLoss.isFinite, nextLoss <= loss + 8 * loss.ulp, evaluations.allSatisfy(\.valid) {
                    theta = next
                    values = evaluations
                    loss = nextLoss
                    if options.showSteps { losses.append(loss) }
                    improved = true
                    break
                }
                fraction /= 2
            }
            guard improved else { throw noConvergence }
        }
        throw noConvergence
    }
}
