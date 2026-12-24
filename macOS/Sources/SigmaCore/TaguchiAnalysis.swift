import Foundation

public enum TaguchiAnalysis {
    public static let title = "Анализ плана Тагути"
    public static let customTitle = "Определить собственный план Тагути"
    public static let signalPlotSection = "Тагути · Отклик от сигнала"
    public static let interactionMatrixSection = "Тагути · Матрица взаимодействий"

    public enum Characteristic: String, CaseIterable, Codable, Sendable {
        case sn, mean, slope, deviation

        public var title: String {
            switch self {
            case .sn: "Отношение сигнал/шум"
            case .mean: "Средние"
            case .slope: "Наклоны"
            case .deviation: "Стандартные отклонения"
            }
        }

        public var tableOption: String {
            switch self {
            case .sn: "TSN"
            case .mean: "TMEANS"
            case .slope: "TSLOPES"
            case .deviation: "TSTDS"
            }
        }
    }

    public enum Goal: String, CaseIterable, Sendable {
        case nominal = "NOMTWO", deviation = "NOMONE", smaller = "LOWER", larger = "HIGHER"

        public var title: String {
            switch self {
            case .nominal: "Номинальное, по среднему и отклонению"
            case .deviation: "Номинальное, по отклонению"
            case .smaller: "Меньше — лучше"
            case .larger: "Больше — лучше"
            }
        }
    }

    public enum Reference: Equatable, Sendable {
        case fixed(signal: Double, response: Double)
        case average(signal: Double)
        case free
    }

    public struct Options: Sendable {
        public var goal = Goal.nominal
        public var reference = Reference.fixed(signal: 0, response: 0)
        public var adjusted = false
        public var logDeviation = false
        public var terms: [RegressionTerm]? = nil
        public var tables: Set<Characteristic>? = nil
        public var models: Set<Characteristic> = []
        public var graphs: Set<Characteristic> = []
        public var interactionPlots = false
        var interactionRows: [String] = []
        var interactionColumns: [String] = []
        var signalPlots = false

        public init() {}
    }

    struct Observation {
        let sourceRow: Int
        let setting: [Cell]
        let metrics: [Characteristic: Double]
        let intercept: Double?
        let coefficientOfVariation: Double?
        let reference: (signal: Double, response: Double)?
    }

    struct Measurement {
        let signal: Double
        let response: Double
    }

    public struct SavedModel: Codable, Equatable, Sendable {
        public let characteristic: Characteristic
        public let model: LinearRegressionModel
    }

    public struct Result: Sendable {
        let responses: [String]
        let factors: [String]
        let observations: [Observation]
        public let tables: [MinitabProjectTable]
        let fits: [Characteristic: LinearRegressionResult]

        public var savedModels: [SavedModel] {
            Characteristic.allCases.compactMap { kind in fits[kind].map { SavedModel(characteristic: kind, model: $0.model) } }
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            var run = AnalysisRun(title: TaguchiAnalysis.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: responses + factors,
                                  metrics: [.init("Сочетания уровней", Double(observations.count))])
            run.minitabTables = tables
            return run
        }
    }

    public static func predictors(in models: [SavedModel]) -> [RegressionPredictor] {
        var seen = Set<String>()
        return models.flatMap { $0.model.predictors }.filter { seen.insert($0.id).inserted }
    }

    public static func predict(_ models: [SavedModel], levels: [String: Cell], in sheet: Worksheet) throws -> AnalysisRun {
        let predictors = predictors(in: models)
        let settings = Dictionary(uniqueKeysWithValues: predictors.map {
            ($0.id, levels[$0.id] ?? $0.levels.first ?? .missing)
        })
        let output = try models.map { entry in
            let values = entry.model.predictors.map { settings[$0.id] ?? .missing }
            return Cell.number(try entry.model.predict(values).value)
        }
        var report = AnalysisRun(title: "Прогноз по плану Тагути", worksheet: sheet.name,
                                 worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: predictors.map(\.name), metrics: [])
        report.minitabTables = [MinitabProjectTable(section: nil, title: nil,
                                                   headers: predictors.map(\.name) + models.map { $0.characteristic.title },
                                                   rows: [predictors.map { settings[$0.id] ?? .missing } + output])]
        return report
    }

    static func orderedLevels(_ column: Column) -> [Cell] {
        let observed = Set(column.values.filter { $0 != .missing })
        if let order = column.levelOrder?.filter(observed.contains), Set(order) == observed { return order }
        return observed.sorted(by: Cell.levelPrecedes)
    }

    public static func define(in sheet: Worksheet, factorIDs: [String], signalID: String? = nil) throws -> Worksheet {
        let (factors, signal) = try resolve(sheet, factorIDs: factorIDs, signalID: signalID)
        let levels = factors.map(orderedLevels)
        guard zip(factors, levels).allSatisfy({ TaguchiDesign.validLevels($1, kind: $0.kind, maximum: 100) }) else {
            throw SigmaError.invalid("Для каждого фактора нужны как минимум два разных уровня.")
        }
        let validRows = factors[0].values.indices.filter { row in
            factors.allSatisfy { $0.values[row] != .missing } && (signal?.values[row] != .missing)
        }
        guard !validRows.isEmpty else { throw SigmaError.invalid("На листе нет полных опытов.") }
        let signalLevels = signal.map { column in Set(validRows.compactMap { column.values[$0].number }).sorted() } ?? []
        guard signal == nil || (signalLevels.count >= 2 && signalLevels.allSatisfy(\.isFinite)) else {
            throw SigmaError.invalid("Задайте хотя бы два числовых уровня сигнального фактора.")
        }
        let runs = signal == nil ? validRows.count : Set(validRows.map { row in factors.map { $0.values[row] } }).count
        var draft = sheet
        draft.taguchiPlan = TaguchiDesign.Layout(runs: runs, factors: factorIDs, levels: levels,
                                                arrayColumns: Array(1...factors.count), fullLevels: [],
                                                signal: signalID, signalLevels: signalLevels, interactions: [],
                                                designType: 0, designTypeLevel: 0, designSelection: 0,
                                                isStock: false, isCustom: true, displayCoded: false)
        draft.factorialLayout = nil
        draft.responseSurfacePlan = nil
        draft.mixturePlan = nil
        return draft
    }

    private static func resolve(_ sheet: Worksheet, factorIDs: [String], signalID: String?) throws -> ([Column], Column?) {
        let byID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let factors = factorIDs.compactMap { byID[$0] }
        let signal = signalID.flatMap { byID[$0] }
        let validSignal = signalID.map { id in
            signal?.kind == .numeric && signal?.values.count == sheet.rowCount && !factorIDs.contains(id)
        } ?? true
        guard (2...50).contains(factors.count), factors.count == factorIDs.count,
              Set(factorIDs).count == factors.count,
              factors.allSatisfy({ $0.kind != .dateSerial && $0.values.count == sheet.rowCount }),
              validSignal
        else { throw SigmaError.invalid("Выберите от 2 до 50 факторов и отдельный числовой столбец для сигнала.") }
        return (factors, signal)
    }

    public static func analyze(_ sheet: Worksheet, responseIDs: [String], factorIDs: [String], signalID: String?,
                               options: Options = .init(), cancellation: () throws -> Void = {}) throws -> Result {
        let (factors, signal) = try resolve(sheet, factorIDs: factorIDs, signalID: signalID)
        let responses = responseIDs.compactMap { id in sheet.columns.first(where: { $0.id == id }) }
        let dynamic = signal != nil
        let center: Characteristic = dynamic ? .slope : .mean
        let supported: Set<Characteristic> = [.sn, center, .deviation]
        let requested = options.tables ?? [.sn, center]
        let terms = options.terms ?? factorIDs.map { RegressionTerm([$0]) }
        guard !responses.isEmpty, responses.count == responseIDs.count,
              Set(responseIDs).count == responses.count, Set(responseIDs).isDisjoint(with: factorIDs),
              responses.allSatisfy({ $0.kind == .numeric && $0.values.count == sheet.rowCount && $0.id != signalID }),
              requested.union(options.models).union(options.graphs).isSubset(of: supported),
              !options.signalPlots || dynamic,
              !terms.isEmpty,
              terms.allSatisfy({ (1...2).contains($0.predictorIDs.count)
                  && Set($0.predictorIDs).count == $0.predictorIDs.count
                  && Set($0.predictorIDs).isSubset(of: Set(factorIDs)) })
        else { throw SigmaError.invalid("Проверьте отклики, факторы и параметры анализа Тагути.") }

        var groups: [[Cell]: (row: Int, data: [Measurement])] = [:]
        for row in 0..<sheet.rowCount {
            if row.isMultiple(of: 256) { try cancellation() }
            let key = factors.map { $0.values[row] }
            let x = signal == nil ? 0 : signal?.values[row].number
            guard !key.contains(.missing), let x, x.isFinite else { continue }
            let data = responses.compactMap { response -> Measurement? in
                guard let y = response.values[row].number, y.isFinite else { return nil }
                return Measurement(signal: x, response: y)
            }
            if !data.isEmpty { groups[key, default: (row, [])].data += data }
        }
        guard !groups.isEmpty else { throw SigmaError.invalid("Нет полных сочетаний с измеренными откликами.") }
        let ordered = groups.sorted { $0.value.row < $1.value.row }
        let observations = try ordered.map { setting, group in
            try cancellation()
            return try measure(group.data, row: group.row, setting: setting, dynamic: dynamic, options: options)
        }
        let compactFactors = factors.enumerated().map { index, factor -> Column in
            var column = Column(id: factor.id, name: factor.name, kind: factor.kind, values: observations.map { $0.setting[index] })
            column.levelOrder = orderedLevels(factor)
            return column
        }

        let interactions = terms.filter { $0.predictorIDs.count == 2 }
        let pairs = Set(interactions.map { Set($0.predictorIDs) })
        let participating = Set(pairs.flatMap { $0 })
        let chosenAxes = options.interactionRows + options.interactionColumns
        guard chosenAxes.allSatisfy(participating.contains), chosenAxes.isEmpty || !options.graphs.isEmpty else {
            throw SigmaError.invalid("Для матрицы выберите график и факторы, участвующие во взаимодействиях модели.")
        }

        var tables = [MinitabProjectTable(section: nil, title: "Характеристики опытов",
                                          headers: ["Строка"] + factors.map(\.name) + [.sn, center, .deviation].map(\.title),
                                          rows: observations.map { observation in
            [.number(Double(observation.sourceRow + 1))] + observation.setting
                + [.sn, center, .deviation].map { cell(observation.metrics[$0]) }
        })]
        var fits: [Characteristic: LinearRegressionResult] = [:]
        for metric in Characteristic.allCases where supported.contains(metric) {
            let values = observations.map { cell($0.metrics[metric]) }
            if requested.contains(metric), values.contains(where: { $0.number != nil }) {
                tables.append(responseTable(metric, values: values, factors: compactFactors))
            }
            let response = Column(id: "TAGUCHI", name: metric.title, kind: .numeric, values: values)
            if options.models.contains(metric) {
                let modelIDs = Set(terms.flatMap(\.predictorIDs))
                let predictors = compactFactors.filter { modelIDs.contains($0.id) }
                let levels = Dictionary(uniqueKeysWithValues: predictors.map { ($0.id, orderedLevels($0)) })
                let fit = try LinearRegression.fit(response: response, predictors: predictors, categorical: modelIDs,
                                                   factorCoding: .effects, allowSaturated: true, explicitTerms: terms,
                                                   sequentialSS: true, categoricalLevels: levels, cancellation: cancellation)
                fits[metric] = fit
                tables.append(contentsOf: try fit.glmTables(in: sheet, requested: ["NODEFAULT", "TSUMMARY", "TANOVA", "TCOEFFICIENTS"],
                                                            diagnostics: nil, tests: [], means: []).map {
                    MinitabProjectTable(section: metric.title, title: $0.title, headers: $0.headers, rows: $0.rows)
                })
            }
            if options.graphs.contains(metric) {
                tables += try RawEffectsPlot.tables(response: response, factors: compactFactors, interaction: false, full: false,
                                                    title: nil, lower: nil, upper: nil, cancellation: cancellation)
                if options.interactionPlots {
                    for term in interactions {
                        let pair = compactFactors.filter { term.predictorIDs.contains($0.id) }
                        tables += try RawEffectsPlot.tables(response: response, factors: Array(pair.reversed()), interaction: true, full: false,
                                                            title: nil, lower: nil, upper: nil, cancellation: cancellation)
                    }
                } else if !interactions.isEmpty {
                    tables += try interactionMatrix(response: response, factors: compactFactors, pairs: pairs,
                                                    options: options, cancellation: cancellation)
                }
            }
        }
        if options.signalPlots, let signal {
            let totalRows = groups.values.reduce(groups.count) { $0 + $1.data.count }
            guard totalRows <= WorkbookReading.maxCells / 3 else { throw Statistics.rangeError }
            let ranked = observations.sorted { left, right in
                let lhs = left.metrics[.sn] ?? -.infinity, rhs = right.metrics[.sn] ?? -.infinity
                return lhs == rhs ? left.sourceRow < right.sourceRow : lhs > rhs
            }
            for observation in ranked {
                try cancellation()
                let slope = observation.metrics[.slope]
                var rows = [[cell(observation.metrics[.sn]), cell(slope), cell(observation.metrics[.deviation])]]
                for (index, measured) in (groups[observation.setting]?.data ?? []).enumerated() {
                    if index.isMultiple(of: 256) { try cancellation() }
                    let fitted: Double?
                    if let reference = observation.reference, let slope {
                        fitted = reference.response.addingProduct(slope, measured.signal - reference.signal)
                    } else { fitted = nil }
                    rows.append([.number(measured.signal), .number(measured.response), cell(fitted)])
                }
                tables.append(.init(section: signalPlotSection, title: "Строка \(observation.sourceRow + 1)",
                                    headers: [signal.name, "Отклик", "Подгонка"], rows: rows))
            }
        }
        return Result(responses: responses.map(\.name), factors: factors.map(\.name),
                      observations: observations, tables: tables, fits: fits)
    }

    private static func cell(_ value: Double?) -> Cell {
        value.flatMap { $0.isFinite ? .number($0) : nil } ?? .missing
    }

    private static func interactionMatrix(response: Column, factors: [Column], pairs: Set<Set<String>>,
                                          options: Options, cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let ids = factors.map(\.id)
        let names = Dictionary(grouping: factors, by: \.name)
        let byID = Dictionary(uniqueKeysWithValues: factors.map { factor in
            var labelled = factor
            if (names[factor.name]?.count ?? 0) > 1 { labelled.name += " (\(factor.id))" }
            return (factor.id, labelled)
        })
        let rowIDs = options.interactionRows.isEmpty ? ids : options.interactionRows
        let columnIDs = options.interactionColumns.isEmpty ? ids : options.interactionColumns
        let standard = options.interactionRows.isEmpty && options.interactionColumns.isEmpty
        var panels: [MinitabProjectTable] = [], usedRows = Set<String>(), usedColumns = Set<String>()
        var remaining = WorkbookReading.maxCells / 3
        for (index, rowID) in rowIDs.enumerated() {
            guard let row = byID[rowID] else { continue }
            for (position, columnID) in columnIDs.enumerated()
                where (!standard || index < position) && pairs.contains(Set([rowID, columnID])) {
                guard let column = byID[columnID] else { continue }
                let plot = try RawEffectsPlot.tables(response: response, factors: [row, column], interaction: true, full: false,
                                                     title: nil, lower: nil, upper: nil, cancellation: cancellation)
                panels += plot.dropFirst()
                remaining -= plot.dropFirst().reduce(0) { $0 + $1.rows.count }
                guard remaining >= 0 else { throw Statistics.rangeError }
                usedRows.insert(rowID)
                usedColumns.insert(columnID)
            }
        }
        guard !panels.isEmpty else {
            throw SigmaError.invalid("У выбранных строк и столбцов нет общих взаимодействий модели.")
        }
        let rowNames = rowIDs.filter(usedRows.contains).compactMap { byID[$0]?.name }
        let columnNames = columnIDs.filter(usedColumns.contains).compactMap { byID[$0]?.name }
        return [matrixSettings(rowNames: rowNames, columnNames: columnNames,
                               title: "Матрица взаимодействий · " + response.name)] + panels
    }

    static func matrixSettings(rowNames: [String], columnNames: [String], title: String?) -> MinitabProjectTable {
        let axes = (0..<max(rowNames.count, columnNames.count)).map { i in
            [rowNames.indices.contains(i) ? Cell.text(rowNames[i]) : .missing,
             columnNames.indices.contains(i) ? Cell.text(columnNames[i]) : .missing]
        }
        return MinitabProjectTable(section: interactionMatrixSection, title: title,
                                           headers: ["Строки", "Столбцы"], rows: axes)
    }

    private static func responseTable(_ metric: Characteristic, values: [Cell], factors: [Column]) -> MinitabProjectTable {
        let levels = factors.map(orderedLevels)
        let means = factors.indices.map { index in
            let grouped = Dictionary(grouping: zip(factors[index].values, values), by: { $0.0 })
            return levels[index].map { level in average((grouped[level] ?? []).compactMap { $0.1.number }) }
        }
        let deltas = means.map { items -> Double? in
            let numbers = items.compactMap { $0 }
            guard let high = numbers.max(), let low = numbers.min() else { return nil }
            return high - low
        }
        let rowCount = levels.map(\.count).max() ?? 0
        var rows = [[Cell]]()
        for level in 0..<rowCount {
            let cells: [Cell] = means.map { $0.indices.contains(level) ? cell($0[level]) : .missing }
            rows.append([.number(Double(level + 1))] + cells)
        }
        rows.append([.text("Размах")] + deltas.map(cell))
        rows.append([.text("Ранг")] + deltas.map { delta in
            guard let delta else { return .missing }
            return .number(Double(1 + deltas.compactMap { $0 }.count(where: { $0 > delta })))
        })
        return MinitabProjectTable(section: nil, title: "Таблица откликов · " + metric.title,
                                   headers: ["Уровень"] + factors.map(\.name), rows: rows)
    }

    private static func average(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        var result = 0.0
        for (index, value) in values.enumerated() { result += (value - result) / Double(index + 1) }
        return result.isFinite ? result : nil
    }

    private static func measure(_ data: [Measurement], row: Int, setting: [Cell], dynamic: Bool, options: Options) throws -> Observation {
        let y = data.map(\.response)
        guard let mu = average(y) else { throw Statistics.rangeError }
        var metrics: [Characteristic: Double] = [:]
        var intercept: Double?, cv: Double?
        var reference: (signal: Double, response: Double)?
        if dynamic {
            let x0: Double, y0: Double, fittedParameters: Int
            switch options.reference {
            case .fixed(let signal, let response):
                x0 = signal
                y0 = response
                fittedParameters = 1
            case .average(let signal):
                x0 = signal
                guard let reference = average(data.filter { $0.signal == signal }.map(\.response)) else {
                    throw SigmaError.invalid("Для каждой комбинации нужен отклик на заданном уровне сигнала.")
                }
                y0 = reference
                fittedParameters = 1
            case .free:
                guard let meanSignal = average(data.map(\.signal)) else { throw Statistics.rangeError }
                x0 = meanSignal
                y0 = mu
                fittedParameters = 2
            }
            guard x0.isFinite, y0.isFinite else { throw Statistics.rangeError }
            let sxx = data.reduce(0.0) { $0 + pow($1.signal - x0, 2) }
            if sxx > 0, Set(data.map(\.signal)).count >= 2 {
                let slope = data.reduce(0.0) { $0 + ($1.signal - x0) * ($1.response - y0) } / sxx
                if slope.isFinite {
                    metrics[.slope] = slope
                    intercept = y0 - x0 * slope
                    reference = (x0, y0)
                }
                if data.count > fittedParameters {
                    let sse = data.reduce(0.0) { $0 + pow($1.response - y0 - slope * ($1.signal - x0), 2) }
                    let mse = sse / Double(data.count - fittedParameters)
                    metrics[.deviation] = sqrt(mse)
                    metrics[.sn] = 10 * log10(slope * slope / mse - (options.adjusted ? 1 / sxx : 0))
                }
            }
        } else {
            metrics[.mean] = mu
            let variance = y.count > 1 ? y.reduce(0.0) { $0 + pow($1 - mu, 2) } / Double(y.count - 1) : .nan
            let sd = sqrt(variance)
            metrics[.deviation] = sd
            cv = mu == 0 ? nil : sd / mu
            switch options.goal {
            case .nominal:
                guard y.allSatisfy({ $0 >= 0 }) else { throw SigmaError.invalid("Для номинального отношения S/N укажите неотрицательные отклики.") }
                metrics[.sn] = 10 * log10(mu * mu / variance - (options.adjusted ? 1 / Double(y.count) : 0))
            case .deviation: metrics[.sn] = -10 * log10(variance)
            case .smaller:
                guard y.allSatisfy({ $0 >= 0 }) else { throw SigmaError.invalid("Для цели «Меньше — лучше» укажите неотрицательные отклики.") }
                metrics[.sn] = -10 * log10(average(y.map { $0 * $0 }) ?? .nan)
            case .larger:
                guard y.allSatisfy({ $0 > 0 }) else { throw SigmaError.invalid("Для цели «Больше — лучше» укажите положительные отклики.") }
                metrics[.sn] = -10 * log10(average(y.map { 1 / ($0 * $0) }) ?? .nan)
            }
        }
        if options.logDeviation, let value = metrics[.deviation] { metrics[.deviation] = log(value) }
        return Observation(sourceRow: row, setting: setting, metrics: metrics.filter { $0.value.isFinite },
                           intercept: intercept, coefficientOfVariation: cv, reference: reference)
    }
}

extension MinitabProjectTable {
    /// A signal plot stores its summary before the measurements in a single project table.
    public var projectReportTables: [MinitabProjectTable] {
        guard section == TaguchiAnalysis.signalPlotSection, headers.count == 3,
              let summary = rows.first, summary.count == 3 else { return [self] }
        let label = title ?? "Отклик от сигнала"
        return [
            .init(section: nil, title: "\(label) · Статистика", headers: ["S/N", "Наклон", "Ст. откл."], rows: [summary]),
            .init(section: nil, title: "\(label) · Измерения", headers: headers, rows: Array(rows.dropFirst()))
        ]
    }
}
