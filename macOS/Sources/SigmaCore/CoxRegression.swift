import Foundation

public enum CoxRegression {
    public static let title = "Регрессия Кокса"
    public typealias Side = Probit.Side

    public enum Ties: String, CaseIterable, Codable, Sendable {
        case efron = "Эфрон", breslow = "Бреслоу"
    }

    public enum TermTest: String, CaseIterable, Codable, Sendable {
        case wald = "Вальд", likelihood = "Отношение правдоподобий", score = "Критерий счёта"
    }

    public enum Output: String, CaseIterable, Codable, Sendable {
        case coefficient = "COEFFICIENT", error = "SECOEFFICIENT", z = "STST", p = "SPVALUES"
        case logLikelihood = "LOGLIKELIHOOD", eventTime = "STETIME", martingale = "MARRESIDUALS", deviance = "DEVRESIDUALS"
        case schoenfeld = "SCHRESIDUALS", scaledSchoenfeld = "WSCHRESIDUALS", score = "SCRESIDUALS", dfbeta = "DFBETAS"
    }

    public enum Table: String, CaseIterable, Codable, Sendable {
        case method = "TMETHOD", levels = "TLEVELS", iterations = "TSTEP", censoring = "TCENSORING", coefficients = "TCOEFFICIENTS"
        case terms = "TANOVA", summary = "TSUMMARY", goodness = "TGOODNESS", risks = "TRRISK", survival = "TSURVIVAL", equation = "TEQUATION"
        case proportion = "TPHTEST", selection = "TMSDETAILS"
    }

    public enum TimeTransform: String, CaseIterable, Codable, Sendable {
        case identity = "Время", logarithm = "Логарифм", rank = "Ранги", kaplanMeier = "Каплан — Мейер"
    }

    public enum MatrixOutput: String, CaseIterable, Codable, Sendable {
        case covariance = "SCOVARIANCES", correlation = "SCORRELATION", design = "XMATRIX"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var countingProcess = false
        public var ties: Ties = .efron
        public var confidence = 0.95
        public var side: Side = .twoSided
        public var coding: RegressionFactorCoding = .reference
        public var increment: [Double] = []
        public var center: [Double]?
        public var scale: [Double]?
        public var codingLevels: [Double]?
        public var robust = false
        public var termTest: TermTest = .wald
        public var timeTransform: TimeTransform = .identity
        public var selection: Selection?
        public var iterations = 25
        public var estimateTolerance = 1e-8
        public var likelihoodTolerance = 1e-10
        public var rankTolerance = 8.88e-12
        public var tables: Set<Table> = [.method, .censoring, .coefficients, .terms, .summary, .goodness, .risks, .equation]
        public var profiles: [[Cell]] = []
        public var survivalPlot = false
        public var deviancePlot = false
        public var andersenPlot = false
        public var complementaryLogLog = false
        public init() {}

        var valid: Bool {
            (0 < confidence && confidence < 1) && (1...1_000).contains(iterations)
                && [rankTolerance, estimateTolerance, likelihoodTolerance].allSatisfy { $0.isFinite && $0 > 0 }
                && rankTolerance < 1 && increment.allSatisfy { $0.isFinite && $0 != 0 }
                && profiles.count <= 100 && (selection?.valid ?? true) && selection?.method != .validation
                && (!countingProcess || (!survivalPlot && !tables.contains(.survival)))
        }
    }

    public struct Input: Sendable {
        let response: Column
        let entry: Column?
        let censor: Column?
        let censorValue: Cell?
        let continuous: [Column]
        let categorical: [Column]
        let strata: [Column]
        let subject: Column?
        let cluster: Column?
        let arjas: [Column]
        let variables: [Column]
        let references: [String: Cell]
        let terms: [RegressionTerm]?

        public init(response: Column, entry: Column? = nil, censor: Column? = nil, censorValue: Cell? = nil,
                    continuous: [Column] = [], categorical: [Column] = [], strata: [Column] = [],
                    subject: Column? = nil, cluster: Column? = nil, arjas: [Column] = [], variables: [Column] = [], references: [String: Cell] = [:],
                    terms: [RegressionTerm]? = nil) {
            self.response = response
            self.entry = entry
            self.censor = censor
            self.censorValue = censorValue
            self.continuous = continuous
            self.categorical = categorical
            self.strata = strata
            self.subject = subject
            self.cluster = cluster
            self.arjas = arjas
            self.variables = variables
            self.references = references
            self.terms = terms
        }
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let name: String
        public let value: Double
        public let error: Double
        public let z: Double?
        public let p: Double?
        public let lower: Double?
        public let upper: Double?
    }

    public struct Censoring: Codable, Equatable, Sendable {
        public let stratum: [Cell]
        public let events: Int
        public let censored: Int
    }

    public struct RelativeRisk: Codable, Equatable, Sendable {
        public let predictor: String
        public let difference: String
        public let ratio: Double
        public let lower: Double?
        public let upper: Double?
    }

    public struct SurvivalPoint: Codable, Equatable, Sendable {
        public let time: Double
        public let atRisk: Int
        public let events: Int
        public let value: Double
        public let lower: Double?
        public let upper: Double?
    }

    public struct Survival: Codable, Equatable, Sendable {
        public let stratum: [Cell]
        public let profile: [Cell]
        public let points: [SurvivalPoint]
    }

    public struct ProportionTest: Codable, Equatable, Sendable {
        public let test: RegressionChiSquareTest
        public let correlation: Double?
    }

    public struct PlotPoint: Codable, Equatable, Sendable {
        public let x: Double
        public let y: Double
    }

    public struct PlotSeries: Codable, Equatable, Sendable {
        public let name: String
        public let points: [PlotPoint]
    }

    public struct Diagnostic: Codable, Equatable, Sendable {
        let index: Int
        public let subject: Cell?
        public let riskScore: Double
        public let eventCount: Int
        public let martingale: Double
        public let deviance: Double?
        let score: [Double]
        let schoenfeld: [Double]?
        let scaledSchoenfeld: [Double]?
        let dfbeta: [Double]
    }

    public struct Result: Codable, Equatable, Sendable {
        public let inputs: [String]
        public let options: Options
        public let predictors: [RegressionPredictor]
        public let censoring: [Censoring]
        public let omitted: Int
        public let censorValue: Cell?
        public let coefficients: [Coefficient]
        public let steps: [Double]
        public let logLikelihood: Double
        public let nullLogLikelihood: Double
        public let goodness: [RegressionChiSquareTest]
        public let tests: [RegressionChiSquareTest]
        public let proportionalHazards: [ProportionTest]
        public let andersen: [PlotSeries]
        public let diagnosticPlots: [DiagnosticPlot]
        public let transformedTimes: [Double]
        public let selectionSteps: [SelectionStep]
        public let risks: [RelativeRisk]
        public let survival: [Survival]
        public let diagnostics: [Diagnostic]
        public let designRows: Int
        let storageRows: Int
        let covarianceData: Data
        let designData: Data

        public var events: Int { censoring.reduce(0) { $0 + $1.events } }
        public var censored: Int { censoring.reduce(0) { $0 + $1.censored } }
        public var aic: Double { -2 * logLikelihood + 2 * Double(coefficients.count) }
        public var bic: Double { -2 * logLikelihood + log(Double(events)) * Double(coefficients.count) }
        public var correctedAIC: Double? {
            let p = Double(coefficients.count), n = Double(events)
            return n > p + 1 ? aic + 2 * p * (p + 1) / (n - p - 1) : nil
        }
        public var pseudoRSquared: Double? {
            guard events > 0, nullLogLikelihood < 0 else { return nil }
            let n = Double(designRows)
            return expm1(2 * (nullLogLikelihood - logLikelihood) / n) / expm1(2 * nullLogLikelihood / n)
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], coxRegression: self)
        }

        public func columns(for output: Output, cancellation: () throws -> Void = {}) throws -> [Column] {
            let rows: [[Double?]]
            switch output {
            case .coefficient: rows = [coefficients.map(\.value)]
            case .error: rows = [coefficients.map(\.error)]
            case .z: rows = [coefficients.map(\.z)]
            case .p: rows = [coefficients.map(\.p)]
            case .logLikelihood: rows = [[nullLogLikelihood, logLikelihood]]
            case .eventTime:
                guard !transformedTimes.isEmpty else { throw SigmaError.invalid("Включите критерий пропорциональности рисков.") }
                rows = [transformedTimes]
            case .martingale, .deviance, .schoenfeld, .scaledSchoenfeld, .score, .dfbeta:
                let width = output == .martingale || output == .deviance ? 1 : coefficients.count
                guard width > 0, storageRows <= WorkbookReading.maxCells / width else { throw Statistics.rangeError }
                var data = Array(repeating: Array<Double?>(repeating: nil, count: storageRows), count: width)
                for (i, residual) in diagnostics.enumerated() {
                    if i.isMultiple(of: 128) { try cancellation() }
                    switch output {
                    case .martingale: data[0][residual.index] = residual.martingale
                    case .deviance: data[0][residual.index] = residual.deviance
                    case .schoenfeld, .scaledSchoenfeld, .score, .dfbeta:
                        let values = output == .score ? residual.score : output == .dfbeta ? residual.dfbeta
                            : output == .schoenfeld ? residual.schoenfeld : residual.scaledSchoenfeld
                        if let values {
                            for j in 0..<width { data[j][residual.index] = values[j] }
                        }
                    default: break
                    }
                }
                rows = data
            }
            return rows.enumerated().map { i, values in
                let name = rows.count == 1 ? output.rawValue : "\(output.rawValue)\(i + 1)"
                return Column(id: "", name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing },
                              storedRowCount: values.count)
            }
        }

        public func columns(for output: MatrixOutput) throws -> [Column] {
            let p = coefficients.count
            let rows = output == .design ? designRows : p
            guard p > 0, let matrix = MixedMatrix(rows: rows, columns: p, packed: output == .design ? designData : covarianceData) else {
                throw invalid
            }
            return (0..<p).map { j in
                Column(id: "", name: coefficients[j].name, kind: .numeric, values: (0..<rows).map { i in
                    if output != .correlation { return .number(matrix[i, j]) }
                    let denominator = sqrt(matrix[i, i]) * sqrt(matrix[j, j])
                    return denominator > 0 ? .number(matrix[i, j] / denominator) : .missing
                })
            }
        }

        var exportTables: [MinitabProjectTable] {
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            func label(_ cells: [Cell]) -> Cell { cells.isEmpty ? .missing : .text(cells.map(\.text).joined(separator: " · ")) }
            var tables = [MinitabProjectTable(section: title, title: "Сводка модели",
                                               headers: ["События", "Цензурировано", "Исключено", "LogLikelihood", "AIC", "AICc", "BIC"],
                                               rows: [[.number(Double(events)), .number(Double(censored)), .number(Double(omitted)),
                                                       .number(logLikelihood), .number(aic), number(correctedAIC), number(events > 0 ? bic : nil)]])]
            if !coefficients.isEmpty {
                tables.append(.init(section: title, title: "Коэффициенты", headers: ["Член", "Оценка", "SE", "Z", "p", "Нижняя граница", "Верхняя граница"],
                                    rows: coefficients.map { [.text($0.name), .number($0.value), .number($0.error), number($0.z),
                                                               number($0.p), number($0.lower), number($0.upper)] }))
            }
            if !goodness.isEmpty { tables.append(.chiSquare(goodness, section: "Согласие модели")) }
            if !tests.isEmpty { tables.append(.chiSquare(tests, section: "Члены модели")) }
            if !proportionalHazards.isEmpty {
                tables.append(.chiSquare(proportionalHazards.map(\.test), section: "Пропорциональность рисков"))
            }
            if !risks.isEmpty {
                tables.append(.init(section: title, title: "Относительные риски",
                                    headers: ["Предиктор", "Изменение", "Отношение рисков", "Нижняя граница", "Верхняя граница"],
                                    rows: risks.map { [.text($0.predictor), .text($0.difference), .number($0.ratio), number($0.lower), number($0.upper)] }))
            }
            for curve in survival where !curve.points.isEmpty {
                let stratum = label(curve.stratum), profile = label(curve.profile)
                tables.append(.init(section: title, title: "Вероятность выживания",
                                    headers: ["Страта", "Профиль", "Время", "Под риском", "События", "Вероятность", "Нижняя граница", "Верхняя граница"],
                                    rows: curve.points.map { [stratum, profile, .number($0.time), .number(Double($0.atRisk)),
                                                              .number(Double($0.events)), .number($0.value), number($0.lower), number($0.upper)] }))
            }
            return tables
        }

        func validate() throws {
            let p = coefficients.count
            guard options.valid, (0..<LikelihoodRegression.maxParameters).contains(p), p > 0 || options.selection != nil,
                  (1...WorkbookReading.maxCells).contains(storageRows), (1...WorkbookReading.maxCells).contains(designRows),
                  omitted >= 0, [logLikelihood, nullLogLikelihood].allSatisfy(\.isFinite), steps.allSatisfy(\.isFinite),
                  !censoring.isEmpty, censoring.allSatisfy({ (0...designRows).contains($0.events) && (0...designRows).contains($0.censored) }),
                  diagnostics.count <= storageRows, Set(diagnostics.map(\.index)).count == diagnostics.count,
                  p == 0 ? covarianceData.isEmpty && designData.isEmpty :
                      MixedMatrix(rows: p, columns: p, packed: covarianceData) != nil &&
                      MixedMatrix(rows: designRows, columns: p, packed: designData) != nil,
                  selectionSteps.allSatisfy({ $0.logLikelihood.isFinite && ($0.criterion?.isFinite ?? true) && ($0.p.map { (0...1).contains($0) } ?? true) }),
                  coefficients.allSatisfy({ [$0.value, $0.error, $0.z ?? 0, $0.p ?? 0, $0.lower ?? 0, $0.upper ?? 0].allSatisfy(\.isFinite) }),
                  risks.allSatisfy({ [$0.ratio, $0.lower ?? 0, $0.upper ?? 0].allSatisfy(\.isFinite) }),
                  transformedTimes.allSatisfy(\.isFinite),
                  proportionalHazards.allSatisfy({ ($0.correlation.map { (-1...1).contains($0) } ?? true) }),
                  (andersen + diagnosticPlots.flatMap(\.series)).allSatisfy({ series in
                      series.points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
                  }),
                  (goodness + tests + proportionalHazards.map(\.test)).allSatisfy({ $0.df > 0 && $0.statistic.isFinite && (0...1).contains($0.p) }),
                  survival.allSatisfy({ series in series.points.allSatisfy {
                      $0.time.isFinite && (0...1).contains($0.value) && (0...1).contains($0.lower ?? 0) && (0...1).contains($0.upper ?? 1)
                  } }),
                  diagnostics.allSatisfy({ row in
                      (0..<storageRows).contains(row.index) && row.eventCount >= 0 && row.riskScore.isFinite
                      && row.martingale.isFinite && (row.deviance?.isFinite ?? true)
                      && [row.score, row.dfbeta, row.schoenfeld, row.scaledSchoenfeld].compactMap { $0 }
                          .allSatisfy { $0.count == p && $0.allSatisfy(\.isFinite) }
                  }) else { throw invalid }
        }
    }

    static let invalid = SigmaError.invalid("Проверьте столбцы и параметры регрессии Кокса.")
    static let noConvergence = SigmaError.invalid("Регрессия Кокса не сошлась. Проверьте предикторы, число событий и предел итераций.")

    struct Optimization {
        let estimates: [Double]
        let evaluation: RiskSets.Evaluation
        let covariance: MixedMatrix
        let steps: [Double]
    }

    static func optimize(_ sets: RiskSets, size: Int, options: Options, trace: Bool,
                                 cancellation: () throws -> Void) throws -> Optimization {
        var beta = Array(repeating: 0.0, count: size)
        if size == 0 {
            guard let state = try sets.evaluate([], trace: trace, cancellation: cancellation) else { throw noConvergence }
            return Optimization(estimates: [], evaluation: state, covariance: MixedMatrix(rows: 0, columns: 0),
                                steps: [state.logLikelihood])
        }
        guard var state = try sets.evaluate(beta, cancellation: cancellation) else { throw noConvergence }
        var steps = [state.logLikelihood]
        for iteration in 0...options.iterations {
            try cancellation()
            guard let covariance = state.information.inversePositiveDefinite(relativePivotTolerance: sqrt(options.rankTolerance))?.matrix,
                  covariance.values.allSatisfy(\.isFinite) else {
                throw iteration == 0 ? LikelihoodRegression.dependent : noConvergence
            }
            let change = covariance.multiply(MixedMatrix(column: state.score)).values
            let largest = change.map(abs).max() ?? 0
            if largest <= options.estimateTolerance && abs(LinearRegression.dot(change, state.score)) <= options.likelihoodTolerance {
                if trace {
                    guard let traced = try sets.evaluate(beta, trace: true, cancellation: cancellation) else { throw noConvergence }
                    state = traced
                }
                return Optimization(estimates: beta, evaluation: state, covariance: covariance, steps: steps)
            }
            guard iteration < options.iterations, largest.isFinite else { throw noConvergence }
            var step = 1.0, improved = false
            for _ in 0..<36 {
                let candidate = zip(beta, change).map { $0 + step * $1 }
                if let evaluation = try sets.evaluate(candidate, cancellation: cancellation),
                   evaluation.logLikelihood >= state.logLikelihood - 8 * state.logLikelihood.ulp {
                    beta = candidate
                    state = evaluation
                    steps.append(evaluation.logLikelihood)
                    improved = true
                    break
                }
                step *= 0.5
            }
            guard improved else { throw noConvergence }
        }
        throw noConvergence
    }
}

extension CoxRegression {
    public static func fit(_ input: Input, options: Options = .init(), cancellation: () throws -> Void = {}) throws -> Result {
        let predictors = input.continuous + input.categorical
        let numeric = input.continuous.count
        let predictorIDs = Set(predictors.map(\.id)), categoricalIDs = Set(input.categorical.map(\.id))
        guard options.valid, input.response.kind == .numeric, input.entry?.kind != .text,
              !options.countingProcess || input.entry != nil,
              input.subject == nil || options.countingProcess, input.cluster == nil || options.robust,
              input.censor != nil || input.censorValue == nil,
              !predictors.isEmpty, predictorIDs.count == predictors.count, input.continuous.allSatisfy({ $0.kind != .text }),
              input.strata.count <= 2, input.variables.allSatisfy({ $0.kind != .text }), Set(input.strata.map(\.id)).count == input.strata.count,
              Set(input.references.keys).isSubset(of: categoricalIDs), options.coding == .reference || input.references.isEmpty,
              options.increment.isEmpty || options.increment.count == numeric,
              options.codingLevels == nil || options.center == nil && options.scale == nil else { throw invalid }

        let sourceRows = input.response.dataRowCount
        guard sourceRows > 0, sourceRows <= WorkbookReading.maxCells, predictors.count < LikelihoodRegression.maxParameters else {
            throw invalid
        }
        func cell(_ column: Column, row: Int) -> Cell { row < column.values.count ? column.values[row] : .missing }
        let censorValue = input.censorValue ?? input.censor?.values.filter { $0 != .missing }.min(by: Cell.levelPrecedes)
        var observations: [Observation] = []
        for i in 0..<sourceRows {
            if i.isMultiple(of: 128) { try cancellation() }
            guard let end = cell(input.response, row: i).number, end.isFinite,
                  predictors.allSatisfy({ cell($0, row: i) != .missing }) else { continue }
            let start: Double
            if let entry = input.entry {
                guard let number = cell(entry, row: i).number, number.isFinite else { continue }
                start = number
            } else { start = 0 }
            guard end >= start else { throw SigmaError.invalid("В строке \(i + 1) начало позже конца наблюдения.") }
            if options.countingProcess && end == start { continue }
            let stratum = input.strata.map { cell($0, row: i) }
            if stratum.contains(.missing) { continue }
            let censor = input.censor.map { cell($0, row: i) }
            if censor == .some(.missing) { continue }
            observations.append(Observation(source: i, start: start == end ? start.nextDown : start, end: end,
                                            event: censor == nil || censor != censorValue, stratum: stratum,
                                            subject: input.subject.map { cell($0, row: i) },
                                            cluster: input.cluster.map { cell($0, row: i) }))
        }
        let events = observations.filter(\.event).count
        guard events > 0 else { throw SigmaError.invalid("Для регрессии Кокса нужны наблюдаемые события.") }
        guard observations.count <= WorkbookReading.maxCells / predictors.count else { throw Statistics.rangeError }

        var means: [Double] = [], shifts: [Double] = [], divisors: [Double] = [], metadata: [RegressionPredictor] = []
        func settings(_ values: [Double]?, count: Int, name: String) throws -> [Double]? {
            guard let values else { return nil }
            guard (values.isEmpty || values.count == count), values.allSatisfy(\.isFinite) else {
                throw SigmaError.invalid("Проверьте число и значения аргументов \(name).")
            }
            return values
        }
        let from = try settings(options.center, count: numeric, name: "LOCATION")
        let divisor = try settings(options.scale, count: numeric, name: "SCALE")
        let levels = try settings(options.codingLevels, count: 2 * numeric, name: "LEVELS")
        for (i, column) in predictors.enumerated() {
            try cancellation()
            if i < numeric {
                let values = observations.compactMap { cell(column, row: $0.source).number }
                guard values.count == observations.count else { throw invalid }
                let mean = try Statistics.center(values)
                means.append(mean)
                if let levels {
                    let lo = levels.isEmpty ? values.min()! : levels[i * 2]
                    let hi = levels.isEmpty ? values.max()! : levels[i * 2 + 1]
                    shifts.append(lo / 2 + hi / 2)
                    divisors.append(hi / 2 - lo / 2)
                } else {
                    shifts.append(from.map { $0.isEmpty ? mean : $0[i] } ?? 0)
                    let spread = values.reduce(0.0) { hypot($0, $1 - mean) } / sqrt(Double(max(1, values.count - 1)))
                    divisors.append(divisor.map { $0.isEmpty ? spread : $0[i] } ?? 1)
                }
                guard divisors[i] > 0, divisors[i].isFinite else { throw LikelihoodRegression.dependent }
                metadata.append(RegressionPredictor(id: column.id, name: column.name, levels: [], coding: nil, nested: nil))
            } else {
                var values = Array(Set(observations.map { cell(column, row: $0.source) })).sorted(by: Cell.levelPrecedes)
                if let reference = input.references[column.id] {
                    guard let position = values.firstIndex(of: reference) else { throw invalid }
                    values.remove(at: position)
                    values.insert(reference, at: 0)
                }
                guard values.count > 1 else { throw LikelihoodRegression.dependent }
                metadata.append(RegressionPredictor(id: column.id, name: column.name, levels: values, coding: options.coding, nested: nil))
            }
        }
        let design = try RegressionDesign(predictors: metadata, terms: [], limit: LikelihoodRegression.maxParameters,
                                          limitError: invalid, explicitTerms: input.terms)
        let width = design.names.count - 1
        guard width > 0, observations.count > width, observations.count <= WorkbookReading.maxCells / (width + 1) else { throw invalid }
        let reference: [Cell] = means.map(Cell.number) + metadata.dropFirst(numeric).compactMap {
            $0.coding == .effects ? $0.levels.last : $0.referenceLevel
        }
        func coded(_ value: Cell, index: Int) throws -> Cell {
            if index >= numeric { return value }
            guard let number = value.number, number.isFinite else { throw invalid }
            let normalized = (number - shifts[index]) / divisors[index]
            guard normalized.isFinite else { throw Statistics.rangeError }
            return .number(normalized)
        }
        func designRow(_ raw: [Cell], columns: [Int]) throws -> [Double] {
            guard raw.count == predictors.count else { throw invalid }
            let values = try raw.enumerated().map { try coded($0.element == .missing ? reference[$0.offset] : $0.element, index: $0.offset) }
            let row = try design.row(design.encode(values))
            return columns.map { row[$0 + 1] }
        }
        let codedColumns = try predictors.enumerated().map { index, column in
            Column(id: column.id, name: column.name, kind: column.kind, values: try observations.map {
                try coded(cell(column, row: $0.source), index: index)
            })
        }
        let scaled = try LikelihoodRegression.designMatrix(design, predictors: codedColumns, rows: Array(observations.indices),
                                                          cancellation: cancellation)
        let candidates = observations.indices.map { row in (1...width).map { scaled.matrix[row, $0] } }
        let (selected, selectionSteps) = try select(options, design: design, rows: observations, matrix: candidates,
                                                    scales: Array(scaled.scales.dropFirst()), events: events, cancellation: cancellation)
        let groups = selected.sorted().map { design.groups[$0] }
        let selectedColumns = groups.flatMap { $0.range.map { $0 - 1 } }
        let positions = Dictionary(uniqueKeysWithValues: selectedColumns.enumerated().map { ($0.element, $0.offset) })
        let p = selectedColumns.count
        let names = selectedColumns.map { design.names[$0 + 1] }
        let centers = selectedColumns.map { scaled.centers[$0 + 1] }, scales = selectedColumns.map { scaled.scales[$0 + 1] }
        let x = candidates.map { row in selectedColumns.map { row[$0] } }
        let sets = RiskSets(rows: observations, x: x, ties: options.ties)
        let full = try optimize(sets, size: p, options: options, trace: true, cancellation: cancellation)
        let influence = try sets.influence(full.evaluation, cancellation: cancellation)
        let zeros = Array(repeating: 0.0, count: p)
        guard let null = try sets.evaluate(zeros, trace: options.robust, cancellation: cancellation) else { throw noConvergence }
        let likelihood = full.evaluation.logLikelihood
        let covariance: MixedMatrix, scoreInformation: MixedMatrix
        if options.robust && p > 0 {
            let clustered = sandwich(influence, observations: observations, size: p)
            covariance = full.covariance.multiply(clustered).multiply(full.covariance)
            scoreInformation = sandwich(try sets.influence(null, cancellation: cancellation), observations: observations, size: p)
        } else {
            covariance = full.covariance
            scoreInformation = null.information
        }

        let rawBeta = zip(full.estimates, scales).map(/)
        var rawCovariance = covariance, rawDesign = MixedMatrix(rows: observations.count, columns: p)
        for j in 0..<p {
            for i in 0..<p { rawCovariance[i, j] = covariance[i, j] / scales[i] / scales[j] }
            for i in observations.indices { rawDesign[i, j] = x[i][j] * scales[j] + centers[j] }
        }
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.side == .twoSided ? 2 : 1))
        func lower(_ value: Double) -> Double? { options.side == .upper || !value.isFinite ? nil : value }
        func upper(_ value: Double) -> Double? { options.side == .lower || !value.isFinite ? nil : value }
        let coefficients = rawBeta.indices.map { i in
            let error = sqrt(max(0, rawCovariance[i, i]))
            let z = error > 0 ? rawBeta[i] / error : nil
            return Coefficient(name: names[i], value: rawBeta[i], error: error, z: z, p: z.map { erfc(abs($0) / sqrt(2)) },
                               lower: lower(rawBeta[i] - critical * error), upper: upper(rawBeta[i] + critical * error))
        }
        var goodness: [RegressionChiSquareTest] = []
        if p > 0 && !options.robust { goodness.append(try .init(TermTest.likelihood.rawValue, p, max(0, 2 * (likelihood - null.logLikelihood)))) }
        if p > 0, let inverse = covariance.inversePositiveDefinite()?.matrix {
            goodness.append(try .init(TermTest.wald.rawValue, p, max(0, inverse.quadratic(full.estimates))))
        }
        if p > 0, let inverse = scoreInformation.inversePositiveDefinite()?.matrix {
            goodness.append(try .init(TermTest.score.rawValue, p, max(0, inverse.quadratic(null.score))))
        }

        let test = options.robust ? .wald : options.termTest
        let tests: [RegressionChiSquareTest] = try groups.compactMap { group in
            guard options.tables.contains(.terms) else { return nil }
            try cancellation()
            guard let start = positions[group.range.lowerBound - 1] else { throw invalid }
            let range = start..<(start + group.range.count)
            if test == .wald {
                guard let inverse = covariance.squareBlock(range).inversePositiveDefinite()?.matrix else { return nil }
                return try .init(group.name, range.count, max(0, inverse.quadratic(Array(full.estimates[range]))))
            }
            let retained = (0..<p).filter { !range.contains($0) }
            let reducedDesign = x.map { row in retained.map { row[$0] } }
            let reduced = retained.isEmpty ? nil : try optimize(RiskSets(rows: observations, x: reducedDesign, ties: options.ties),
                                                               size: retained.count, options: options, trace: false, cancellation: cancellation)
            if test == .likelihood {
                return try .init(group.name, range.count, max(0, 2 * (likelihood - (reduced?.evaluation.logLikelihood ?? null.logLikelihood))))
            }
            var restricted = zeros
            for (index, estimate) in zip(retained, reduced?.estimates ?? []) { restricted[index] = estimate }
            guard let state = try sets.evaluate(restricted, cancellation: cancellation),
                  let inverse = state.information.inversePositiveDefinite()?.matrix else { throw noConvergence }
            return try .init(group.name, range.count, max(0, inverse.quadratic(state.score)))
        }
        let used = Set(groups.flatMap(\.predictors))
        var risks: [RelativeRisk] = []
        if options.tables.contains(.risks) {
            for i in predictors.indices where used.contains(i) {
                try cancellation()
                func contrast(_ a: Cell, _ b: Cell, title: String) throws -> RelativeRisk? {
                    var high = reference, low = reference
                    high[i] = a; low[i] = b
                    let change = zip(try designRow(high, columns: selectedColumns), try designRow(low, columns: selectedColumns)).map(-)
                    let mean = LinearRegression.dot(change, rawBeta)
                    let ratio = exp(mean), error = sqrt(max(0, rawCovariance.quadratic(change)))
                    guard ratio.isFinite, ratio > 0 else { return nil }
                    return RelativeRisk(predictor: predictors[i].name, difference: title, ratio: ratio,
                                        lower: lower(exp(mean - critical * error)), upper: upper(exp(mean + critical * error)))
                }
                if i < numeric {
                    let increment = options.increment.isEmpty ? 1 : options.increment[i]
                    if let result = try contrast(.number(means[i] + increment), reference[i], title: Cell.number(increment).text) {
                        risks.append(result)
                    }
                } else {
                    let values = metadata[i].levels
                    for low in values.indices.dropLast() {
                        for high in (low + 1)..<values.count {
                            if let result = try contrast(values[high], values[low], title: "\(values[high].text) / \(values[low].text)") {
                                risks.append(result)
                            }
                        }
                    }
                }
            }
        }
        var survival: [Survival] = []
        if options.survivalPlot || options.tables.contains(.survival) {
            let profiles = options.profiles.isEmpty ? [reference] : options.profiles
            guard profiles.count * observations.count <= WorkbookReading.maxCells else { throw invalid }
            for profile in profiles {
                try cancellation()
                let designRow = try designRow(profile, columns: selectedColumns)
                let scaledRow = designRow.indices.map { (designRow[$0] - centers[$0]) / scales[$0] }
                let eta = LinearRegression.dot(scaledRow, full.estimates)
                for trace in full.evaluation.traces {
                    let weight = exp(eta - trace.offset)
                    guard weight.isFinite else { throw Statistics.rangeError }
                    var hazard = 0.0, variance = 0.0, mean = zeros
                    let points = trace.jumps.map { jump in
                        let step = weight * jump.baseline
                        hazard += step
                        variance += weight * weight * jump.variance
                        for i in 0..<p { mean[i] += weight * jump.baselineCenter[i] }
                        let gradient = (0..<p).map { hazard * scaledRow[$0] - mean[$0] }
                        let error = sqrt(max(0, variance + (p > 0 ? covariance.quadratic(gradient) : 0)))
                        let probability = exp(-hazard)
                        let left: Double, right: Double
                        if options.complementaryLogLog && hazard > 0 {
                            let logHazard = log(hazard), margin = critical * error / hazard
                            left = exp(-exp(logHazard + margin))
                            right = exp(-exp(logHazard - margin))
                        } else {
                            left = exp(-hazard - critical * error)
                            right = exp(min(0, -hazard + critical * error))
                        }
                        return SurvivalPoint(time: jump.time, atRisk: jump.atRisk, events: jump.events, value: probability,
                                             lower: lower(left), upper: upper(right))
                    }
                    survival.append(Survival(stratum: trace.stratum.name,
                                             profile: zip(profile, reference).map { $0 == .missing ? $1 : $0 }, points: points))
                }
            }
        }
        let grouped: [[Int]]
        if input.subject != nil {
            var order: [Cell] = [], groups: [Cell: [Int]] = [:]
            for i in observations.indices {
                let id = observations[i].subject ?? .missing
                if groups[id] == nil { order.append(id) }
                groups[id, default: []].append(i)
            }
            grouped = order.compactMap { groups[$0] }
        } else { grouped = observations.indices.map { [$0] } }
        var diagnostics: [Diagnostic] = []
        for (index, group) in grouped.enumerated() {
            if index.isMultiple(of: 128) { try cancellation() }
            let first = group[0], total = group.reduce(0.0) { $0 + influence[$1].expected }
            let eventCount = group.reduce(0) { $0 + (observations[$1].event ? 1 : 0) }
            let d = Double(eventCount)
            let martingale = d - total
            let deviance: Double?
            if eventCount == 0 { deviance = -sqrt(2 * total) }
            else if total > 0 {
                deviance = copysign(sqrt(max(0, 2 * (total - d + d * log(d / total)))), martingale)
            } else { deviance = nil }
            let score = group.reduce(zeros) { zip($0, influence[$1].score).map(+) }
            let eventScores = group.compactMap { influence[$0].schoenfeld }
            let schoenfeld: [Double]? = eventScores.isEmpty ? nil : eventScores.reduce(zeros) { zip($0, $1).map(+) }
            let scaledSchoenfeld = p > 0 ? schoenfeld.map { covariance.multiply(MixedMatrix(column: $0)).values } : nil
            let dfbeta = p > 0 ? full.covariance.multiply(MixedMatrix(column: score)).values : []
            diagnostics.append(Diagnostic(index: input.subject == nil ? observations[first].source : index,
                subject: observations[first].subject,
                riskScore: group.reduce(0) { sum, i in sum + LinearRegression.dot(x[i], full.estimates) + LinearRegression.dot(centers, rawBeta) } / Double(group.count),
                eventCount: eventCount, martingale: martingale, deviance: deviance, score: zip(score, scales).map(*),
                schoenfeld: schoenfeld.map { zip($0, scales).map(*) },
                scaledSchoenfeld: scaledSchoenfeld.map { zip($0, scales).map { $0 / $1 * Double(events) } },
                dfbeta: zip(dfbeta, scales).map(/)))
        }
        let proportional: ([ProportionTest], [Double])
        if options.tables.contains(.proportion), p > 0 {
            proportional = try proportionalHazards(observations: observations, influence: influence, covariance: covariance,
                                                    names: names, transform: options.timeTransform,
                                                    cancellation: cancellation)
        } else { proportional = ([], []) }
        let andersen = options.andersenPlot ? andersenPlot(full.evaluation.traces, origin: LinearRegression.dot(centers, rawBeta)) : []
        let diagnosticPlots = try modelPlots(arjas: input.arjas, variables: input.variables, rows: observations,
                                            evaluation: full.evaluation, influence: influence, cancellation: cancellation)
        let counts = sets.strata.map { stratum in
            let events = stratum.events.reduce(0) { $0 + $1.rows.count }
            return Censoring(stratum: stratum.name, events: events, censored: stratum.entries.count - events)
        }
        let inputs = ([input.response, input.entry, input.censor, input.subject, input.cluster].compactMap { $0 }
                      + predictors + input.strata + input.arjas + input.variables).map(\.name)
        let result = Result(inputs: inputs, options: options, predictors: metadata, censoring: counts,
                            omitted: sourceRows - observations.count, censorValue: censorValue, coefficients: coefficients,
                            steps: options.tables.contains(.iterations) ? full.steps : [], logLikelihood: likelihood,
                            nullLogLikelihood: null.logLikelihood, goodness: goodness, tests: tests,
                            proportionalHazards: proportional.0, andersen: andersen, diagnosticPlots: diagnosticPlots, transformedTimes: proportional.1, selectionSteps: selectionSteps,
                            risks: risks, survival: survival,
                            diagnostics: diagnostics, designRows: observations.count, storageRows: input.subject == nil ? sourceRows : grouped.count,
                            covarianceData: rawCovariance.packed, designData: rawDesign.packed)
        try result.validate()
        return result
    }

    static func sandwich(_ influence: [RiskSets.Influence], observations: [Observation], size: Int) -> MixedMatrix {
        let zeros = Array(repeating: 0.0, count: size)
        var scores: [[Double]]
        if observations.first?.cluster != nil {
            var groups: [Cell: Int] = [:]
            scores = []
            for (i, row) in observations.enumerated() {
                let key = row.cluster ?? .missing
                let index = groups[key] ?? scores.count
                if index == scores.count { groups[key] = index; scores.append(zeros) }
                scores[index] = zip(scores[index], influence[i].score).map(+)
            }
        } else { scores = influence.map(\.score) }
        var matrix = MixedMatrix(rows: scores.count, columns: size)
        for column in 0..<size {
            for row in scores.indices { matrix[row, column] = scores[row][column] }
        }
        return matrix.multiply(matrix, transpose: true)
    }
}

extension CoxRegression {
    private static func proportionalHazards(observations: [Observation], influence: [RiskSets.Influence], covariance: MixedMatrix,
                                            names: [String], transform: TimeTransform, cancellation: () throws -> Void)
        throws -> ([ProportionTest], [Double]) {
        let events = observations.indices.filter { observations[$0].event }.sorted { observations[$0].end < observations[$1].end }
        let times = events.map { observations[$0].end }
        guard times.count > 1, times.first != times.last else { return ([], times) }
        let transformed: [Double]
        switch transform {
        case .identity: transformed = times
        case .logarithm:
            guard times.allSatisfy({ $0 > 0 }) else { throw SigmaError.invalid("Для логарифма нужны положительные времена событий.") }
            transformed = times.map(log)
        case .rank:
            var rank = Array(repeating: 0.0, count: times.count), first = 0
            while first < times.count {
                var last = first + 1
                while last < times.count, times[last] == times[first] { last += 1 }
                for i in first..<last { rank[i] = (Double(first + last) + 1) / 2 }
                first = last
            }
            transformed = rank
        case .kaplanMeier:
            let starts = observations.map(\.start).sorted(), ends = observations.map(\.end).sorted()
            var entering = 0, exiting = 0, first = 0, survival = 1.0
            var values: [Double] = []
            while first < times.count {
                try cancellation()
                let time = times[first]
                while entering < starts.count, starts[entering] < time { entering += 1 }
                while exiting < ends.count, ends[exiting] < time { exiting += 1 }
                var last = first + 1
                while last < times.count, times[last] == time { last += 1 }
                values += Array(repeating: survival, count: last - first)
                survival *= 1 - Double(last - first) / Double(entering - exiting)
                first = last
            }
            transformed = values
        }
        let middle = try Statistics.center(transformed)
        let g = transformed.map { $0 - middle }
        let sumSquares = LinearRegression.dot(g, g), d = Double(events.count)
        guard sumSquares > 0, sumSquares.isFinite else { return ([], transformed) }
        let p = names.count
        var score = MixedMatrix(rows: events.count, columns: p)
        for (i, event) in events.enumerated() {
            if i.isMultiple(of: 256) { try cancellation() }
            guard let residual = influence[event].schoenfeld else { throw invalid }
            for j in 0..<p { score[i, j] = residual[j] }
        }
        let contrast = score.multiply(MixedMatrix(column: g), transpose: true).values
        let scaled = score.multiply(covariance)
        var tests: [ProportionTest] = []
        for j in 0..<p {
            let column = (0..<events.count).map { scaled[$0, j] }
            let center = try Statistics.center(column)
            let within = column.map { $0 - center }
            let denominator = sqrt(LinearRegression.dot(within, within) * sumSquares)
            let product = LinearRegression.dot(g, within)
            let variance = covariance[j, j]
            if variance > 0 {
                let result = try RegressionChiSquareTest(names[j], 1, d * product * product / (variance * sumSquares))
                tests.append(ProportionTest(test: result, correlation: denominator > 0 ? max(-1, min(1, product / denominator)) : nil))
            }
        }
        let statistic = d * max(0, covariance.quadratic(contrast)) / sumSquares
        tests.append(ProportionTest(test: try .init("Вся модель", p, statistic), correlation: nil))
        return (tests, transformed)
    }

    private static func andersenPlot(_ traces: [RiskSets.Trace], origin: Double) -> [PlotSeries] {
        guard let first = traces.first, traces.count > 1 else { return [] }
        let lhs = exp(-origin - first.offset)
        return traces.dropFirst().map { trace in
            let rhs = exp(-origin - trace.offset)
            let times = Set(first.jumps.map(\.time) + trace.jumps.map(\.time)).sorted()
            var i = 0, j = 0, x = 0.0, y = 0.0
            var points = [PlotPoint(x: 0, y: 0)]
            for t in times {
                if i < first.jumps.count, first.jumps[i].time == t { x += lhs * first.jumps[i].baseline; i += 1 }
                if j < trace.jumps.count, trace.jumps[j].time == t { y += rhs * trace.jumps[j].baseline; j += 1 }
                if x.isFinite, y.isFinite { points.append(PlotPoint(x: x, y: y)) }
            }
            let names = [trace.stratum.name, first.stratum.name].map { $0.map(\.text).joined(separator: " · ") }
            return PlotSeries(name: "\(names[0]) / \(names[1])", points: points)
        }
    }
}
