import Foundation

public enum MARSRegression {
    public static let title = "Регрессия MARS"
    static let defaultValidationSeed = 12_345

    public struct Options: Sendable {
        public var maximumTerms = 30
        public var minimumObservations = 0
        public var missingValuePenalty = 0.0
        public var categoryPenalty = 0.0
        public var interactionOrder = 1
        public var interactionColumns: Set<String>?
        public var linearPredictors: Set<String> = []
        public var minimizeMAD = false
        public var validation: LinearRegression.Validation?
        var importancePercent: Double? = 100
        var diagnosticPlots = DiagnosticPlots()
        var plotsDependence = true
        var reportTables = Set(ReportTable.allCases)
        public init() {}
    }

    public static func defaultValidation(response: Column, weights: Column?, inDialog: Bool = false) -> LinearRegression.Validation {
        let observations = usableRows(response.sampleNumbers, weights: weights?.sampleNumbers).count
        if (inDialog ? response.dataRowCount > 2_000 : observations > 500) && observations >= 4 {
            return .testRandom(fraction: 0.3, seed: defaultValidationSeed)
        }
        return .foldsRandom(count: max(2, min(5, observations)), seed: defaultValidationSeed)
    }

    private static func usableRows(_ response: [Double?], weights: [Double?]?) -> [Int] {
        guard let weights else { return response.indices.filter { response[$0] != nil } }
        return zip(response, weights).enumerated().compactMap { row, values in
            values.0 != nil && (values.1 ?? 0) > 0 ? row : nil
        }
    }

    enum Factor: Codable, Hashable, Sendable {
        case hinge(column: Int, knot: Double, direction: Int, scale: Double)
        case categories(column: Int, levels: [Cell])
        case observed(column: Int)
        case product([Factor])

        var column: Int? {
            switch self {
            case .hinge(let column, _, _, _), .categories(let column, _), .observed(let column): column
            case .product: nil
            }
        }

        var atoms: [Factor] {
            if case .product(let factors) = self { return factors }
            return [self]
        }

        func multiplying(by factor: Factor) -> Factor {
            .product((atoms + [factor]).sorted { ($0.column ?? -1) < ($1.column ?? -1) })
        }

        func value(_ cell: (Int) -> Cell) -> Double {
            switch self {
            case .hinge(let column, let knot, let direction, let scale):
                guard let x = cell(column).number else { return 0 }
                return max(0, Double(direction) * ((x - knot) / scale))
            case .categories(let column, let levels): return levels.contains(cell(column)) ? 1 : 0
            case .observed(let column): return cell(column) == .missing ? 0 : 1
            case .product(let factors):
                return factors.reduce(1) { $0 * $1.value(cell) }
            }
        }

        func label(_ inputs: [String], maskedColumns: Set<Int> = []) -> String {
            let expression: String
            switch self {
            case .hinge(let column, let knot, let direction, let scale):
                let name = inputs[column]
                let difference = direction > 0 ? "\(name) − \(knot)" : "\(knot) − \(name)"
                expression = "max(0, \(difference)) / \(scale)"
            case .categories(let column, let levels):
                expression = "\(inputs[column]) ∈ {\(levels.map(\.text).joined(separator: ", "))}"
            case .observed(let column):
                return "I(\(inputs[column]) не пропущен)"
            case .product(let factors):
                return factors.map { "(\($0.label(inputs, maskedColumns: maskedColumns)))" }.joined(separator: " × ")
            }
            guard let column, maskedColumns.contains(column) else { return expression }
            let indicator = Factor.observed(column: column).label(inputs)
            return "(\(expression)) × \(indicator)"
        }
    }

    enum Output: String, Codable, Sendable {
        case fit = "SFIT"
        case residual = "SRES"
        case percentResidual = "SPRE"

        var baseName: String {
            switch self {
            case .fit: "Fit"
            case .residual: "Resid"
            case .percentResidual: "PResid"
            }
        }

        func column(for result: Result, response: Column, name: String) throws -> Column {
            let values: [Double?]
            switch self {
            case .fit: values = result.fits
            case .residual: values = result.residuals
            case .percentResidual:
                values = zip(response.sampleNumbers, result.residuals).map { actual, residual in
                    guard let actual, actual != 0, let residual else { return nil }
                    return 100 * residual / actual
                }
            }
            guard values.allSatisfy({ $0?.isFinite != false }) else { throw Statistics.rangeError }
            return Column(id: rawValue, name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        }
    }

    struct Candidate: Codable, Equatable, Sendable {
        let terms: [Int]
        let coefficients: [Double]
        let trainingR2: Double
        let trainingMAD: Double
        let testR2: Double?
        let testMAD: Double?
        let trainingMSE: Double?
        let testMSE: Double?
    }

    struct SelectionPath: Codable, Equatable, Sendable {
        let basis: [Factor]
        let candidates: [Candidate]
    }

    struct Importance: Codable, Equatable, Sendable {
        let scores: [Double]
        let displayPercent: Double
        let holdoutRows: [Int]
        let weightColumnID: String?
    }

    struct DiagnosticPlots: Codable, Equatable, Sendable {
        var fits = true
        var residuals = true
        var percentResiduals = false
        var errorPercent: Double? = nil

        var enabled: Bool { fits || residuals || errorPercent != nil }
    }

    struct BasisSettings: Codable, Equatable, Sendable {
        let maximumTerms: Int
        let minimumObservations: Int
        let interactionOrder: Int
        let eligibleInteractions: Set<Int>
        let linearPredictors: Set<Int>
        var missingValuePenalty: Double? = nil
        var categoryPenalty: Double? = nil
    }

    struct Diagnostics: Codable, Equatable, Sendable {
        let plots: DiagnosticPlots
        var samples: [MinitabProjectGraph.XY.Series]
        let holdoutRows: [Int]
        let folds: [[Int]]
        let settings: BasisSettings
        let weightColumnID: String?
        var errorTable: MinitabProjectTable? = nil
    }

    struct DependenceBounds: Codable, Equatable, Sendable {
        let minimum: Double
        let maximum: Double
    }

    enum ReportTable: String, Codable, CaseIterable, Sendable {
        case method = "TMET", response = "TRES", summary = "TSUM", equation = "TEQU"
    }

    struct ReportOutput: Codable, Equatable, Sendable {
        let tables: Set<ReportTable>
        let maximumTerms: Int
        let method: MinitabProjectTable?
        let response: MinitabProjectTable?
        let weightColumnID: String?
    }

    public struct Result: Codable, Equatable, Sendable {
        let inputs: [String]
        let categoricalLevels: [[Cell]?]
        let response: String
        let factors: [Factor]
        let coefficients: [Double]
        let fits: [Double?]
        let residuals: [Double?]
        let trainingR2: Double
        let trainingMAD: Double
        let testR2: Double?
        let testMAD: Double?
        var objectID: Int
        var foldCount: Int? = nil
        var selection: SelectionPath? = nil
        var storedOutputs: [Output]? = nil
        var alternativeIndex: Int? = nil
        var interactionOrder: Int? = nil
        var missingReplacements: [Cell]? = nil
        var trainingMSE: Double? = nil
        var testMSE: Double? = nil
        var selectionGraphUsesMAD: Bool? = nil
        var suppressDefaultOutput: Bool? = nil
        var importance: Importance? = nil
        var diagnostics: Diagnostics? = nil
        var dependenceBounds: [Int: DependenceBounds]? = nil

        var reportOutput: ReportOutput? = nil

        var weightColumnID: String? {
            reportOutput?.weightColumnID ?? diagnostics?.weightColumnID ?? importance?.weightColumnID
        }

        var title: String {
            alternativeIndex.map { "Альтернативная модель MARS (\($0))" } ?? MARSRegression.title
        }

        func validate() throws {
            func validAtom(_ factor: Factor) -> Bool {
                guard let column = factor.column, inputs.indices.contains(column) else { return false }
                switch factor {
                case .hinge(_, let knot, let direction, let scale):
                    return knot.isFinite && (direction == -1 || direction == 1) && scale.isFinite && scale > 0
                case .categories(_, let levels): return !levels.isEmpty
                case .observed: return true
                case .product: return false
                }
            }
            func validFactor(_ factor: Factor) -> Bool {
                guard case .product(let factors) = factor else { return validAtom(factor) }
                return factors.count >= 2 && factors.count <= (interactionOrder ?? 4)
                    && factors.allSatisfy(validAtom) && Set(factors.compactMap(\.column)).count == factors.count
            }
            func validMSE(_ mse: Double?) -> Bool {
                mse.map { $0.isFinite && $0 >= 0 } ?? true
            }
            if let output = reportOutput {
                try output.method?.validate()
                try output.response?.validate()
            }
            let invalid = SigmaError.invalid("Повреждена сохранённая модель MARS.")
            guard !inputs.isEmpty, inputs.count <= 2_048, categoricalLevels.count == inputs.count,
                  objectID >= 0, (alternativeIndex == nil || objectID > 0), interactionOrder.map({ (2...4).contains($0) }) ?? true, foldCount.map({ (2...100).contains($0) }) ?? true, factors.count <= 200, coefficients.count == factors.count + 1,
                  fits.count == residuals.count, fits.count <= WorkbookReading.maxCells,
                  coefficients.allSatisfy(\.isFinite), trainingR2.isFinite, trainingMAD.isFinite,
                  testR2?.isFinite != false, testMAD?.isFinite != false,
                  validMSE(trainingMSE), validMSE(testMSE),
                  fits.allSatisfy({ $0?.isFinite != false }), residuals.allSatisfy({ $0?.isFinite != false }),
                  factors.allSatisfy(validFactor),
                  alternativeIndex.map({ $0 == factors.count + 1 && selection == nil }) ?? true,
                  storedOutputs.map({ Set($0).count == $0.count }) ?? true else { throw invalid }
            if let missingReplacements {
                guard missingReplacements.count == inputs.count else { throw invalid }
                for (index, cell) in missingReplacements.enumerated() where cell != .missing {
                    if let levels = categoricalLevels[index] {
                        guard levels.contains(cell) else { throw invalid }
                    } else {
                        guard cell.number?.isFinite == true else { throw invalid }
                    }
                }
            }
            if let selection {
                guard selection.basis.count <= 200, selection.basis.allSatisfy(validFactor),
                      selection.candidates.count == selection.basis.count + 1,
                      selection.candidates.enumerated().allSatisfy({ count, candidate in
                          candidate.terms.count == count && Set(candidate.terms).count == count
                              && candidate.terms.allSatisfy(selection.basis.indices.contains)
                              && candidate.coefficients.count == count + 1 && candidate.coefficients.allSatisfy(\.isFinite)
                              && candidate.trainingR2.isFinite && candidate.trainingMAD.isFinite
                              && candidate.testR2?.isFinite != false && candidate.testMAD?.isFinite != false
                              && validMSE(candidate.trainingMSE) && validMSE(candidate.testMSE)
                      }) else { throw invalid }
            }
            if let importance {
                guard (0...100).contains(importance.displayPercent), importance.scores.count == inputs.count,
                      importance.scores.allSatisfy({ (0...100).contains($0) }),
                      importance.holdoutRows.allSatisfy(fits.indices.contains),
                      zip(importance.holdoutRows, importance.holdoutRows.dropFirst()).allSatisfy(<),
                      importance.weightColumnID?.isEmpty != true else { throw invalid }
            }
            if let diagnostics {
                let settings = diagnostics.settings
                let validationRows = diagnostics.holdoutRows + diagnostics.folds.flatMap { $0 }
                let samples = MinitabProjectGraph.XY(xAxis: "x", yAxis: "y", series: diagnostics.samples, connected: false)
                guard diagnostics.plots.enabled, samples.isValid,
                      diagnostics.weightColumnID?.isEmpty != true,
                      diagnostics.folds.count == (foldCount ?? 0),
                      diagnostics.folds.isEmpty || diagnostics.holdoutRows.isEmpty,
                      diagnostics.folds.allSatisfy({ !$0.isEmpty }),
                      validationRows.allSatisfy(fits.indices.contains), Set(validationRows).count == validationRows.count,
                      (1...200).contains(settings.maximumTerms), (0...fits.count).contains(settings.minimumObservations),
                      (1...4).contains(settings.interactionOrder),
                      (0...2).contains(settings.missingValuePenalty ?? 0), (0...5).contains(settings.categoryPenalty ?? 0),
                      settings.eligibleInteractions.allSatisfy(inputs.indices.contains),
                      settings.linearPredictors.allSatisfy({ inputs.indices.contains($0) && categoricalLevels[$0] == nil }) else {
                    throw invalid
                }
                if let percent = diagnostics.plots.errorPercent {
                    guard percent > 0, percent <= 100, let table = diagnostics.errorTable,
                          table.title == MARSPercentError.title else { throw invalid }
                    try table.validate()
                }
            }
            if let dependenceBounds {
                guard interactionOrder == nil, dependenceBounds.allSatisfy({ index, bounds in
                    inputs.indices.contains(index) && categoricalLevels[index] == nil
                        && bounds.minimum.isFinite && bounds.maximum.isFinite && bounds.minimum < bounds.maximum
                        && (bounds.maximum - bounds.minimum).isFinite
                }) else { throw invalid }
            }
        }

        func alternative(_ index: Int, response: Column, predictors: [Column], weights: Column? = nil,
                         cancellation: () throws -> Void) throws -> Result {
            guard let selection else {
                throw SigmaError.invalid("В проекте нет вариантов этой модели. Повторите расчёт MARS.")
            }
            guard index > 0, index <= selection.candidates.count else {
                throw SigmaError.invalid("Укажите индекс модели MARS от 1 до \(selection.candidates.count).")
            }
            let actual = response.sampleNumbers
            guard predictors.count == inputs.count, actual.count == fits.count,
                  predictors.allSatisfy({ $0.dataRowCount == actual.count }) else {
                throw SigmaError.invalid("В проекте отсутствуют исходные столбцы модели MARS.")
            }
            let size = index - 1
            let candidate = selection.candidates[size]
            let terms = candidate.terms.map { selection.basis[$0] }
            let fitted: [Double?] = try actual.indices.map { row in
                if row.isMultiple(of: 4096) { try cancellation() }
                return evaluate(terms, coefficients: candidate.coefficients, replacements: missingReplacements) {
                    predictors[$0].values[row]
                }
            }
            var result = Result(inputs: inputs, categoricalLevels: categoricalLevels, response: self.response,
                                factors: terms, coefficients: candidate.coefficients, fits: fitted,
                                residuals: MARSRegression.residuals(for: actual, fits: fitted), trainingR2: candidate.trainingR2,
                                trainingMAD: candidate.trainingMAD, testR2: candidate.testR2, testMAD: candidate.testMAD,
                                objectID: objectID, foldCount: foldCount, alternativeIndex: index,
                                interactionOrder: interactionOrder, missingReplacements: missingReplacements,
                                trainingMSE: candidate.trainingMSE, testMSE: candidate.testMSE)
            result.dependenceBounds = dependenceBounds
            result.reportOutput = reportOutput
            guard weights?.id == weightColumnID, weights.map({ $0.dataRowCount == actual.count }) ?? true else {
                throw SigmaError.invalid("В проекте отсутствует исходный столбец весов модели MARS.")
            }
            let weight = weights?.sampleNumbers
            let rows = MARSRegression.usableRows(actual, weights: weight)
            let columns = predictors.map(\.values)
            result.suppressDefaultOutput = suppressDefaultOutput
            if let importance, let trainingMSE = candidate.trainingMSE {
                let holdout = Set(importance.holdoutRows)
                let training = rows.filter { !holdout.contains($0) }
                let scores = try MARSRegression.importanceScores(factors: terms, columns: columns,
                                                                training: training, values: actual, weights: weight,
                                                                trainingMSE: trainingMSE, cancellation: cancellation)
                result.importance = .init(scores: scores, displayPercent: importance.displayPercent,
                                          holdoutRows: importance.holdoutRows, weightColumnID: importance.weightColumnID)
            }
            if var diagnostics {
                let heldOut = Set(diagnostics.holdoutRows)
                let training = rows.filter { !heldOut.contains($0) }
                var validationFits = [Int: Double]()
                if !diagnostics.folds.isEmpty, candidate.testMSE != nil {
                    let rowWeights = weight ?? Array(repeating: 1, count: actual.count)
                    let continuous = categoricalLevels.prefix { $0 == nil }.count
                    for fold in diagnostics.folds {
                        try cancellation()
                        let excluded = Set(fold)
                        let foldTraining = rows.filter { !excluded.contains($0) }
                        let path = try MARSRegression.fitPath(columns: columns, continuousCount: continuous, values: actual,
                                                               weight: rowWeights, training: foldTraining,
                                                               settings: diagnostics.settings, cancellation: cancellation)
                        guard path.indices.contains(size) else { throw Statistics.rangeError }
                        let replacements = try MARSRegression.missingReplacements(columns, continuousCount: continuous,
                                                                                   training: foldTraining, cancellation: cancellation)
                        for row in fold {
                            validationFits[row] = path[size].predict(columns, row: row, replacements: replacements)
                        }
                    }
                }
                let diagnostic = MARSRegression.diagnosticSamples(values: actual, fitted: fitted, training: training,
                    testing: diagnostics.holdoutRows, validationFits: validationFits)
                diagnostics.samples = diagnostic.series
                if let percent = diagnostics.plots.errorPercent {
                    let sampleWeights = MARSRegression.diagnosticWeights(weight, rows: diagnostic.rows)
                    diagnostics.errorTable = try MARSPercentError.table(diagnostic.series, weights: sampleWeights,
                                                                       percent: percent, cancellation: cancellation)
                }
                result.diagnostics = diagnostics
            }
            try result.validate()
            return result
        }

        func predict(_ row: [Cell]) throws -> Double {
            guard row.count == inputs.count else { throw SigmaError.invalid("Укажите значения всех предикторов в порядке модели MARS.") }
            for index in row.indices where row[index] != .missing {
                if let levels = categoricalLevels[index] {
                    guard levels.contains(row[index]) else { throw SigmaError.invalid("Неизвестный уровень предиктора «\(inputs[index])».") }
                } else if row[index].number == nil {
                    throw SigmaError.invalid("Для предиктора «\(inputs[index])» требуется число.")
                }
            }
            let prediction = evaluate(factors, coefficients: coefficients, replacements: missingReplacements) { row[$0] }
            guard prediction.isFinite else { throw Statistics.rangeError }
            return prediction
        }

        var reportMetrics: [AnalysisMetric] {
            guard suppressDefaultOutput != true else { return [] }
            var metrics = [AnalysisMetric("Базисные функции", Double(factors.count)),
                           AnalysisMetric("R² обучения (%)", trainingR2 * 100), AnalysisMetric("MAD обучения", trainingMAD)]
            if let testR2 { metrics.append(.init("R² проверки (%)", max(0, testR2) * 100)) }
            if let testMAD { metrics.append(.init("MAD проверки", testMAD)) }
            if let trainingMSE {
                metrics.append(.init("MSE обучения", trainingMSE))
                metrics.append(.init("RMSE обучения", trainingMSE.squareRoot()))
            }
            if let testMSE {
                metrics.append(.init("MSE проверки", testMSE))
                metrics.append(.init("RMSE проверки", testMSE.squareRoot()))
            }
            return metrics
        }

        var reportParameters: [String] {
            guard suppressDefaultOutput != true else { return [] }
            let order = interactionOrder ?? (factors.map { $0.atoms.count }.max() ?? 1)
            let model = order > 1 ? "Взаимодействия до порядка \(order)" : "Аддитивная модель"
            if let foldCount { return [model, "Кросс-валидация, блоков: \(foldCount)"] }
            return [model, testMAD == nil ? "Без проверки на отдельной выборке" : "Отдельная тестовая выборка"]
        }

        var selectionGraph: MinitabProjectGraph? {
            guard let selection, let minimizeMAD = selectionGraphUsesMAD else { return nil }
            let training = selection.candidates.enumerated().map { count, candidate in
                MinitabProjectGraph.ResidualScatter.Point(x: Double(count),
                    y: minimizeMAD ? candidate.trainingMAD : max(0, candidate.trainingR2) * 100)
            }
            let validation = selection.candidates.enumerated().compactMap { count, candidate in
                let value = minimizeMAD ? candidate.testMAD : candidate.testR2.map { max(0, $0) * 100 }
                return value.map { MinitabProjectGraph.ResidualScatter.Point(x: Double(count), y: $0) }
            }
            var series: [MinitabProjectGraph.XY.Series] = [.init(label: "Обучение", points: training)]
            if !validation.isEmpty {
                series.append(.init(label: foldCount == nil ? "Тестовая выборка" : "Кросс-валидация", points: validation))
            }
            let metric = minimizeMAD ? "MAD" : "R²"
            var graph = MinitabProjectGraph(title: "\(metric) по числу базисных функций")
            graph.xy = .init(xAxis: "Число базисных функций", yAxis: minimizeMAD ? metric : "R² (%)",
                             series: series, connected: true, referenceX: Double(factors.count))
            return graph
        }

        func importanceGraph(sourceColumns: [String]) -> MinitabProjectGraph? {
            guard let importance else { return nil }
            let scores = importance.scores
            let ranked = scores.indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
            let important = ranked.filter { scores[$0] > 0 }
            let displayedCount = Int(ceil(Double(important.count) * importance.displayPercent / 100))
            let displayed = importance.displayPercent == 0 ? ranked : Array(important.prefix(displayedCount))
            guard !displayed.isEmpty else { return nil }
            let names = Dictionary(grouping: inputs.indices, by: { inputs[$0] })
            let labels = displayed.map { index in
                let name = inputs[index]
                guard names[name]?.count != 1 else { return name }
                let id = sourceColumns.indices.contains(index + 1) ? sourceColumns[index + 1] : String(index + 1)
                return "\(name) [\(id)]"
            }
            let bars = MinitabProjectGraph.Bars(categories: labels, labels: ["Важность"], values: [displayed.map { scores[$0] }],
                                                categoryAxis: "Предиктор", valueAxis: "Относительная важность (%)",
                                                stacked: false, horizontal: true)
            return .init(title: "Относительная важность предикторов", bars: bars)
        }

        var diagnosticGraphs: [MinitabProjectGraph] {
            guard let diagnostics else { return [] }
            var graphs: [MinitabProjectGraph] = []
            if diagnostics.plots.fits {
                var graph = MinitabProjectGraph(title: "Прогноз и фактический отклик")
                graph.xy = .init(xAxis: response, yAxis: "Прогноз · \(response)", series: diagnostics.samples,
                                 connected: false, equalityLine: true, separatePanels: true)
                graphs.append(graph)
            }
            if diagnostics.plots.residuals,
               let graph = RandomForestRegression.residualGraph(diagnostics.samples, percent: diagnostics.plots.percentResiduals) {
                graphs.append(graph)
            }
            return graphs
        }

        private var dependenceGraphs: [MinitabProjectGraph] {
            guard let dependenceBounds else { return [] }
            let functions = Dictionary(grouping: factors.indices.compactMap { index in
                factors[index].column.map { (predictor: $0, term: index) }
            }, by: \.predictor)
            return functions.keys.sorted().compactMap { predictor in
                guard let bounds = dependenceBounds[predictor], let terms = functions[predictor] else { return nil }
                let step = (bounds.maximum - bounds.minimum) / 99
                var contributions: [(x: Double, effect: Double)] = []
                for index in 0..<100 {
                    let x = index == 99 ? bounds.maximum : bounds.minimum + Double(index) * step
                    guard x > (contributions.last?.x ?? -.infinity) else { continue }
                    let effect = terms.reduce(0.0) { value, entry in
                        value.addingProduct(coefficients[entry.term + 1], factors[entry.term].value { _ in .number(x) })
                    }
                    contributions.append((x, effect))
                }
                guard let minimum = contributions.map(\.effect).min() else { return nil }
                let points = contributions.map { MinitabProjectGraph.ResidualScatter.Point(x: $0.x, y: $0.effect - minimum) }
                let name = inputs[predictor]
                var graph = MinitabProjectGraph(title: "Частичная зависимость MARS · \(name)")
                graph.xy = .init(xAxis: name, yAxis: "Вклад в \(response)",
                                 series: [.init(label: name, points: points)], connected: true)
                return graph
            }
        }

        func reportGraphs(sourceColumns: [String]) -> [MinitabProjectGraph] {
            [selectionGraph, importanceGraph(sourceColumns: sourceColumns)].compactMap { $0 } + diagnosticGraphs + dependenceGraphs
        }

        func report(in sheet: Worksheet, sourceColumns: [String], command: String) -> AnalysisRun {
            var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: [response] + inputs,
                                  parameters: reportParameters, metrics: reportMetrics)
            run.minitabSourceColumns = sourceColumns
            run.minitabCommandLines = command.components(separatedBy: .newlines)
            run.fittedMARS = self
            let graphs = reportGraphs(sourceColumns: sourceColumns)
            if !graphs.isEmpty { run.minitabGraphs = graphs }
            let tables = reportOutput?.tables ?? (suppressDefaultOutput == true ? [] : [.equation])
            var output: [MinitabProjectTable] = []
            if alternativeIndex == nil {
                if tables.contains(.method), let method = reportOutput?.method { output.append(method) }
                if tables.contains(.response), let response = reportOutput?.response { output.append(response) }
            }
            if tables.contains(.equation) { output += equationTables }
            if tables.contains(.summary), let settings = reportOutput {
                output.append(summaryTable(maximumTerms: settings.maximumTerms))
            }
            if objectID > 0, suppressDefaultOutput != true, let selection {
                let rows: [[Cell]] = selection.candidates.enumerated().map { count, candidate in
                    [.number(Double(count + 1)), .number(Double(count)), .number(candidate.trainingR2 * 100),
                     .number(candidate.trainingMAD), candidate.testR2.map { .number(max(0, $0) * 100) } ?? .missing,
                     candidate.testMAD.map(Cell.number) ?? .missing]
                }
                output.append(.init(section: nil, title: "Модели MARS (SAMARS \(objectID))",
                                    headers: ["Индекс", "Базисные функции", "R² обучения (%)", "MAD обучения",
                                              "R² проверки (%)", "MAD проверки"], rows: rows))
            }
            if let table = diagnostics?.errorTable { output.append(table) }
            if !output.isEmpty { run.minitabTables = output }
            return run
        }

        private var equationTables: [MinitabProjectTable] {
            let maskedColumns: Set<Int>
            if let missingReplacements {
                maskedColumns = Set(missingReplacements.indices.filter { missingReplacements[$0] == .missing })
            } else {
                maskedColumns = Set((selection?.basis ?? factors).flatMap(\.atoms).compactMap {
                    if case .observed(let column) = $0 { return column }
                    return nil
                })
            }
            let names = ["Константа"] + factors.map { $0.label(inputs, maskedColumns: maskedColumns) }
            var output: [MinitabProjectTable] = [
                .init(section: nil, title: "Уравнение регрессии", headers: ["Базисная функция", "Коэффициент"],
                      rows: zip(names, coefficients).map { [.text($0), .number($1)] })
            ]
            let indicators = Set(factors.flatMap(\.atoms).compactMap(\.column)).intersection(maskedColumns).sorted()
            if !indicators.isEmpty {
                let rows: [[Cell]] = indicators.map { [.text(Factor.observed(column: $0).label(inputs)), .number(1), .number(0)] }
                output.append(.init(section: nil, title: "Индикаторы пропусков",
                                    headers: ["Индикатор", "Значение есть", "Значение пропущено"], rows: rows))
            }
            return output
        }

        private func summaryTable(maximumTerms: Int) -> MinitabProjectTable {
            let important = Set(factors.flatMap(\.atoms).compactMap(\.column)).count
            var rows: [[Cell]] = [
                [.text("Всего предикторов"), .number(Double(inputs.count))],
                [.text("Важные предикторы"), .number(Double(important))],
                [.text("Максимум базисных функций"), .number(Double(maximumTerms))],
                [.text(alternativeIndex == nil ? "Оптимальное число базисных функций" : "Число базисных функций"),
                 .number(Double(factors.count))]
            ]
            let statistics: [(String, Double?, Double?)] = [
                ("R² (%)", trainingR2 * 100, testR2.map { max(0, $0) * 100 }),
                ("RMSE", trainingMSE?.squareRoot(), testMSE?.squareRoot()),
                ("MSE", trainingMSE, testMSE),
                ("MAD", trainingMAD, testMAD)
            ]
            var headers = ["Показатель", "Обучение"]
            let hasTest = testMAD != nil
            if hasTest {
                headers.append(foldCount == nil ? "Тест" : "Кросс-валидация")
                rows = rows.map { $0 + [.missing] }
            }
            rows += statistics.map { name, training, test in
                [.text(name), training.map(Cell.number) ?? .missing] + (hasTest ? [test.map(Cell.number) ?? .missing] : [])
            }
            return .init(section: nil, title: "Сводка модели", headers: headers, rows: rows)
        }
    }

    private static func methodTable(options: Options, weight: Column?, foldCount: Int?, hasTest: Bool) -> MinitabProjectTable {
        let validation: String
        if let foldCount { validation = "Кросс-валидация (\(foldCount) блоков)" }
        else { validation = hasTest ? "Отдельная тестовая выборка" : "Без проверки" }
        var rows: [[Cell]] = [
            [.text("Критерий выбора модели"), .text(options.minimizeMAD ? "Минимум MAD" : "Максимум R²")],
            [.text("Проверка модели"), .text(validation)],
            [.text("Максимум базисных функций"), .text(String(options.maximumTerms))],
            [.text("Минимум наблюдений"), .text(options.minimumObservations == 0 ? "Авто" : String(options.minimumObservations))],
            [.text("Максимальный порядок взаимодействий"), .text(String(options.interactionOrder))],
            [.text("Штраф за пропуски"), .text(String(options.missingValuePenalty))],
            [.text("Штраф за число уровней"), .text(String(options.categoryPenalty))]
        ]
        if let weight { rows.append([.text("Столбец весов"), .text(weight.name)]) }
        return .init(section: nil, title: "Метод", headers: ["Параметр", "Значение"], rows: rows)
    }

    private static func responseTable(values: [Double?], training: [Int], testing: [Int]) throws -> MinitabProjectTable {
        let total = Double(training.count + testing.count)
        func sample(_ title: String, _ rows: [Int]) throws -> [Cell] {
            // MtbCore describes the response column over the selected rows without case weights.
            let sorted = rows.compactMap { values[$0] }.sorted()
            guard let minimum = sorted.first, let maximum = sorted.last else { throw Statistics.rangeError }
            let mean = try Statistics.center(sorted)
            let deviation = sorted.count > 1 ? sqrt(try Statistics.sampleVariance(sorted, center: mean)) : nil
            let quantiles = [0.25, 0.5, 0.75].map { Statistics.empiricalPercentile($0, in: sorted) }
            var row: [Cell] = [.text(title), .number(Double(sorted.count))]
            if !testing.isEmpty { row.append(.number(100 * Double(sorted.count) / total)) }
            return row + [.number(mean), deviation.map(Cell.number) ?? .missing]
                + ([minimum] + quantiles + [maximum]).map(Cell.number)
        }
        var headers = ["Выборка", "N"]
        var rows = [try sample("Обучение", training)]
        if !testing.isEmpty {
            headers.append("% от N")
            rows.append(try sample("Тест", testing))
        }
        headers += ["Среднее", "Ст. откл.", "Минимум", "Q1", "Медиана", "Q3", "Максимум"]
        return .init(section: nil, title: "Сведения об отклике", headers: headers, rows: rows)
    }

    private struct Fit {
        let factors: [Factor]
        let coefficients: [Double]
        let sse: Double

        func predict(_ predictors: [[Cell]], row: Int, replacements: [Cell]? = nil) -> Double {
            evaluate(factors, coefficients: coefficients, replacements: replacements) { predictors[$0][row] }
        }
    }

    private static func evaluate(_ terms: [Factor], coefficients: [Double], replacements: [Cell]?, cell: (Int) -> Cell) -> Double {
        zip(terms, coefficients.dropFirst()).reduce(coefficients[0]) { total, term in
            let basis = term.0.value { index in
                let value = cell(index)
                return value == .missing ? (replacements?[index] ?? .missing) : value
            }
            return total.addingProduct(term.1, basis)
        }
    }

    private static func residuals(for actual: [Double?], fits: [Double?]) -> [Double?] {
        zip(actual, fits).map { measured, predicted in
            guard let measured, let predicted else { return nil }
            return measured - predicted
        }
    }

    private static func missingReplacements(_ columns: [[Cell]], continuousCount: Int, training: [Int],
                                            cancellation: () throws -> Void) throws -> [Cell] {
        try columns.enumerated().map { index, column in
            try cancellation()
            // A predictor with missing values in the training set keeps its presence indicator.
            guard let last = training.last, !training.contains(where: { column[$0] == .missing }) else { return .missing }
            if index >= continuousCount { return column[last] }
            return .number(try Statistics.center(training.compactMap { column[$0].number }))
        }
    }

    static func diagnosticSamples(values: [Double?], fitted: [Double?], training: [Int], testing: [Int],
                                  validationFits: [Int: Double])
        -> (series: [MinitabProjectGraph.XY.Series], rows: [[Int]]) {
        func group(_ label: String, _ rows: [Int], prediction: (Int) -> Double?)
            -> (series: MinitabProjectGraph.XY.Series, rows: [Int]) {
            var included: [Int] = []
            let points = rows.compactMap { row -> MinitabProjectGraph.ResidualScatter.Point? in
                guard let actual = values[row], let fit = prediction(row) else { return nil }
                included.append(row)
                return .init(x: actual, y: fit)
            }
            return (.init(label: label, points: points), included)
        }
        var samples = [group("Обучение", training) { fitted[$0] }]
        if !testing.isEmpty {
            samples.append(group("Тестовая выборка", testing) { fitted[$0] })
        } else if !validationFits.isEmpty {
            samples.append(group("Кросс-валидация", validationFits.keys.sorted()) { validationFits[$0] })
        }
        return (samples.map(\.series), samples.map(\.rows))
    }

    static func diagnosticWeights(_ weights: [Double?]?, rows: [[Int]]) -> [[Double]]? {
        guard let weights else { return nil }
        return rows.map { $0.map { weights[$0] ?? 0 } }
    }

    static func dependenceBounds(columns: [[Cell]], predictors: [Int], training: [Int],
                                 cancellation: () throws -> Void) throws -> [Int: DependenceBounds] {
        var bounds: [Int: DependenceBounds] = [:]
        for predictor in predictors {
            try cancellation()
            let values = columns[predictor]
            var minimum = Double.infinity, maximum = -Double.infinity
            for row in training {
                guard values.indices.contains(row), let value = values[row].number else { continue }
                minimum = min(minimum, value)
                maximum = max(maximum, value)
            }
            if minimum < maximum, (maximum - minimum).isFinite {
                bounds[predictor] = .init(minimum: minimum, maximum: maximum)
            }
        }
        return bounds
    }

    static func fit(response: Column, continuous: [Column], categorical: [Column], weights: Column?, options: Options,
                    objectID: Int, storedOutputs: [Output] = [], storeAssignments: (([Cell]) -> Void)? = nil, cancellation: () throws -> Void) throws -> Result {
        let predictors = continuous + categorical
        let values = response.sampleNumbers
        let count = values.count
        let inputs = [response] + predictors + [weights].compactMap { $0 }
        let invalid = SigmaError.invalid("Проверьте длину и тип столбцов и настройки регрессии MARS.")
        guard response.kind == .numeric, !predictors.isEmpty,
              Set(inputs.map(\.id)).count == inputs.count,
              continuous.allSatisfy({ $0.kind == .numeric }),
              predictors.allSatisfy({ $0.kind != .dateSerial && $0.dataRowCount == count }),
              weights.map({ $0.kind == .numeric && $0.dataRowCount == count }) ?? true,
              options.validation?.column.map({ $0.dataRowCount == count }) ?? true,
              (1...200).contains(options.maximumTerms), (0...count).contains(options.minimumObservations),
              (0...2).contains(options.missingValuePenalty), (0...5).contains(options.categoryPenalty) else { throw invalid }
        guard (1...4).contains(options.interactionOrder) else {
            throw SigmaError.invalid("Укажите порядок взаимодействий MARS от 1 до 4.")
        }
        let predictorIDs = Set(predictors.map(\.id))
        guard options.linearPredictors.isSubset(of: Set(continuous.map(\.id))) else {
            throw SigmaError.invalid("В NTRANSFORM укажите числовые предикторы из CONTINUOUS.")
        }
        if let allowed = options.interactionColumns, allowed.count < 2 || !allowed.isSubset(of: predictorIDs) {
            throw SigmaError.invalid("Укажите два или более предиктора MARS для взаимодействий.")
        }
        let eligible = Set(predictors.indices.filter { options.interactionColumns?.contains(predictors[$0].id) ?? true })
        let linearPredictors = Set(continuous.indices.filter { options.linearPredictors.contains(continuous[$0].id) })
        let settings = BasisSettings(maximumTerms: options.maximumTerms, minimumObservations: options.minimumObservations,
                                     interactionOrder: options.interactionOrder, eligibleInteractions: eligible,
                                     linearPredictors: linearPredictors,
                                     missingValuePenalty: options.missingValuePenalty == 0 ? nil : options.missingValuePenalty,
                                     categoryPenalty: options.categoryPenalty == 0 ? nil : options.categoryPenalty)
        let columns = predictors.map { Array($0.values.prefix(count)) }
        let sampleWeights = weights?.sampleNumbers
        let weight = sampleWeights ?? Array(repeating: 1, count: count)
        guard weight.allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true }) else { throw invalid }
        let rows = usableRows(values, weights: sampleWeights)
        guard rows.count >= 3, rows.allSatisfy({ values[$0]?.isFinite == true }),
              Set(rows.compactMap { values[$0] }).count >= 2 else { throw invalid }
        if case .foldsColumn(let ids) = options.validation,
           rows.contains(where: { ids.values[$0] == .missing }) { throw invalid }
        let partition: LinearRegression.ValidationPartition?
        if case .foldsRandom(let count, let seed) = options.validation {
            guard count >= 2, count <= min(100, rows.count),
                  seed.map({ (1...Int(Int32.max)).contains($0) }) ?? true else {
                throw SigmaError.invalid("Проверьте число блоков и начальное число разбиения MARS.")
            }
            // Minitab 22.6 accepts RANDOMIZE here but CreateTheBins always uses the TreeNet seed pair.
            let blocks = try CARTClassificationFolds.assign(rows.compactMap { values[$0] }, count: count,
                                                           seed: defaultValidationSeed, secondarySeed: 13_579,
                                                           cancellation: cancellation)
            partition = .init(holdout: false, testing: blocks.map { $0.sorted() }, column: nil, seed: defaultValidationSeed)
        } else if case .testRandom(let fraction, let seed) = options.validation {
            let initialSeed = seed ?? defaultValidationSeed
            guard fraction > 0, fraction < 1, (1...Int(Int32.max)).contains(initialSeed) else { throw invalid }
            let test = try CARTHoldout.legacyTestRows(count: rows.count, fraction: fraction, seed: initialSeed,
                                                     cancellation: cancellation)
            guard !test.isEmpty, test.count < rows.count else {
                throw SigmaError.invalid("Измените долю тестовой выборки MARS или начальное число, чтобы в обе выборки вошли строки.")
            }
            partition = .init(holdout: true, testing: [test], column: nil, seed: initialSeed)
        } else {
            partition = try options.validation?.partition(rows, cancellation: cancellation)
        }
        let foldCount = partition.flatMap { $0.holdout ? nil : $0.testing.count }
        if let foldCount, !(2...100).contains(foldCount) { throw invalid }
        let testPositions = partition?.holdout == true ? Set(partition?.testing[0] ?? []) : []
        let training = rows.enumerated().compactMap { testPositions.contains($0.offset) ? nil : $0.element }
        let testing = testPositions.sorted().map { rows[$0] }
        guard training.count >= 3, Set(training.compactMap { values[$0] }).count >= 2 else { throw invalid }

        func moments(_ observations: [Int]) -> (weight: Double, sst: Double) {
            let total = observations.reduce(0.0) { $0 + (weight[$1] ?? 0) }
            let average = observations.reduce(0.0) { $0 + (values[$1] ?? 0) * (weight[$1] ?? 0) } / total
            let sst = observations.reduce(0.0) { sst, row in
                let deviation = (values[row] ?? 0) - average
                return sst + (weight[row] ?? 0) * deviation * deviation
            }
            return (total, sst)
        }

        func loss(_ model: Fit, rows: [Int], replacements: [Cell]? = nil) -> (sse: Double, absolute: Double) {
            rows.reduce(into: (sse: 0.0, absolute: 0.0)) { result, row in
                let error = (values[row] ?? 0) - model.predict(columns, row: row, replacements: replacements)
                let w = weight[row] ?? 0
                result.sse += w * error * error
                result.absolute += w * abs(error)
            }
        }

        func metrics(_ loss: (sse: Double, absolute: Double), moments: (weight: Double, sst: Double))
            -> (r2: Double, mad: Double, mse: Double) {
            let r2 = moments.sst > 0 ? 1 - loss.sse / moments.sst : (loss.sse == 0 ? 1 : 0)
            return (r2, loss.absolute / moments.weight, loss.sse / moments.weight)
        }

        func path(_ training: [Int]) throws -> [Fit] {
            try fitPath(columns: columns, continuousCount: continuous.count, values: values, weight: weight,
                        training: training, settings: settings, cancellation: cancellation)
        }

        let candidates = try path(training)
        let replacements = try missingReplacements(columns, continuousCount: continuous.count, training: training,
                                                    cancellation: cancellation)
        let trainingMoments = moments(training)
        let validationMoments = foldCount != nil ? moments(rows) : (testing.isEmpty ? nil : moments(testing))
        let trainingLoss = candidates.map { loss($0, rows: training) }
        var validationLoss: [(sse: Double, absolute: Double)] = []
        var validationFits: [(rows: [Int], models: [Fit], replacements: [Cell])] = []
        if let partition, foldCount != nil {
            validationLoss = Array(repeating: (0, 0), count: candidates.count)
            for excluded in partition.testing {
                try cancellation()
                let heldOut = excluded.map { rows[$0] }
                let foldTraining = partition.training(excluding: excluded, count: rows.count).map { rows[$0] }
                let fold = try path(foldTraining)
                let foldReplacements = try missingReplacements(columns, continuousCount: continuous.count, training: foldTraining,
                                                                cancellation: cancellation)
                if options.diagnosticPlots.enabled { validationFits.append((heldOut, fold, foldReplacements)) }
                // Only compare sizes fitted in every fold.
                validationLoss = Array(validationLoss.prefix(fold.count))
                for index in validationLoss.indices {
                    try cancellation()
                    let errors = loss(fold[index], rows: heldOut, replacements: foldReplacements)
                    validationLoss[index].sse += errors.sse
                    validationLoss[index].absolute += errors.absolute
                }
            }
        } else if !testing.isEmpty {
            validationLoss = candidates.map { loss($0, rows: testing, replacements: replacements) }
        }

        let ranking = validationLoss.isEmpty ? trainingLoss : validationLoss
        func score(_ index: Int) -> Double { options.minimizeMAD ? ranking[index].absolute : ranking[index].sse }
        var best = 0
        for index in ranking.indices.dropFirst() where meaningfullyLower(score(index), than: score(best)) {
            best = index
        }
        let chosen = candidates[best]
        let predicted: [Double?] = values.indices.map { chosen.predict(columns, row: $0, replacements: replacements) }
        let levels: [[Cell]?] = Array(repeating: nil, count: continuous.count) + columns.dropFirst(continuous.count).map {
            Set($0).subtracting([.missing]).sorted(by: Cell.levelPrecedes)
        }
        let basis = candidates.last?.factors ?? []
        let indexes = Dictionary(basis.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let models = try candidates.enumerated().map { size, candidate -> Candidate in
            let terms = candidate.factors.compactMap { indexes[$0] }
            guard terms.count == size else { throw Statistics.rangeError }
            let train = metrics(trainingLoss[size], moments: trainingMoments)
            let test = validationLoss.indices.contains(size) ? validationMoments.map { metrics(validationLoss[size], moments: $0) } : nil
            return Candidate(terms: terms, coefficients: candidate.coefficients, trainingR2: train.r2, trainingMAD: train.mad,
                             testR2: test?.r2, testMAD: test?.mad, trainingMSE: train.mse, testMSE: test?.mse)
        }
        let model = models[best]
        var result = Result(inputs: predictors.map(\.name), categoricalLevels: levels, response: response.name,
                            factors: chosen.factors, coefficients: chosen.coefficients, fits: predicted,
                            residuals: residuals(for: values, fits: predicted), trainingR2: model.trainingR2,
                            trainingMAD: model.trainingMAD, testR2: model.testR2, testMAD: model.testMAD,
                            objectID: objectID, foldCount: foldCount,
                            selection: SelectionPath(basis: basis, candidates: models), storedOutputs: storedOutputs,
                            interactionOrder: options.interactionOrder > 1 ? options.interactionOrder : nil,
                            missingReplacements: replacements, trainingMSE: model.trainingMSE, testMSE: model.testMSE)
        let requested = options.reportTables
        result.reportOutput = .init(tables: requested, maximumTerms: options.maximumTerms,
                                    method: requested.contains(.method)
                                        ? methodTable(options: options, weight: weights, foldCount: foldCount, hasTest: !testing.isEmpty) : nil,
                                    response: requested.contains(.response)
                                        ? try responseTable(values: values, training: training, testing: testing) : nil,
                                    weightColumnID: weights?.id)
        if let percent = options.importancePercent, let trainingMSE = model.trainingMSE {
            let scores = try importanceScores(factors: chosen.factors, columns: columns, training: training, values: values,
                                              weights: sampleWeights, trainingMSE: trainingMSE, cancellation: cancellation)
            result.importance = .init(scores: scores, displayPercent: percent, holdoutRows: testing,
                                      weightColumnID: weights?.id)
        }
        if options.diagnosticPlots.enabled {
            var crossValidation = [Int: Double]()
            for fold in validationFits {
                try cancellation()
                for row in fold.rows {
                    crossValidation[row] = fold.models[best].predict(columns, row: row, replacements: fold.replacements)
                }
            }
            let diagnostic = diagnosticSamples(values: values, fitted: predicted, training: training, testing: testing,
                                               validationFits: crossValidation)
            result.diagnostics = .init(plots: options.diagnosticPlots, samples: diagnostic.series, holdoutRows: testing,
                                       folds: validationFits.map(\.rows), settings: settings, weightColumnID: weights?.id)
            if let percent = options.diagnosticPlots.errorPercent {
                let errorWeights = diagnosticWeights(sampleWeights, rows: diagnostic.rows)
                result.diagnostics?.errorTable = try MARSPercentError.table(diagnostic.series, weights: errorWeights,
                                                                           percent: percent, cancellation: cancellation)
            }
        }
        if options.plotsDependence, options.interactionOrder == 1 {
            let used = Set(basis.compactMap(\.column))
            result.dependenceBounds = try dependenceBounds(columns: columns, predictors: continuous.indices.filter(used.contains),
                                                          training: training, cancellation: cancellation)
        }
        try result.validate()
        if let storeAssignments, let partition {
            var assignments = Array(repeating: Cell.missing, count: count)
            if partition.holdout {
                for row in training { assignments[row] = .text("Training") }
                for row in testing { assignments[row] = .text("Test") }
            } else {
                for (index, positions) in partition.testing.enumerated() {
                    for position in positions { assignments[rows[position]] = .number(Double(index + 1)) }
                }
            }
            storeAssignments(assignments)
        }
        return result
    }

    private static func meaningfullyLower(_ candidate: Double, than best: Double) -> Bool {
        guard candidate.isFinite else { return false }
        guard best.isFinite else { return candidate < best }
        let difference = best - candidate
        let magnitude = abs(best + candidate)
        return (magnitude == 0 ? difference : (2 / magnitude) * difference) > 1e-12
    }

    private static let ridge = 1e-7

    private static func regularizedFit(_ columns: [[Double]], roots: [Double], weightedResponse: [Double],
                                       totalWeight: Double, cancellation: () throws -> Void)
        throws -> (coefficients: [Double], inverse: [[Double]], centeredSquares: [Double], sse: Double) {
        let centeredSquares = columns.map { column in
            let mean = LinearRegression.dot(column, roots) / totalWeight
            return zip(column, roots).reduce(0.0) { sum, item in
                let deviation = item.0 - item.1 * mean
                return sum + deviation * deviation
            }
        }
        // Only the centered diagonal for each basis function is inflated by the ridge.
        let zeros = Array(repeating: 0.0, count: columns.count)
        let augmented = columns.enumerated().map { index, column in
            var penalty = zeros
            penalty[index] = sqrt(ridge * centeredSquares[index])
            return column + penalty
        }
        let fitted = try LinearRegression.qr([roots + zeros] + augmented,
                                             rhs: weightedResponse + zeros, cancellation: cancellation)
        let penalty = zip(centeredSquares, fitted.coefficients.dropFirst()).reduce(0.0) { sum, term in
            sum + term.0 * term.1 * term.1
        }
        return (fitted.coefficients, fitted.inverse, centeredSquares, max(0, fitted.sse - ridge * penalty))
    }

    private static func importanceScores(factors: [Factor], columns: [[Cell]], training: [Int], values: [Double?],
                                         weights: [Double?]?, trainingMSE: Double, cancellation: () throws -> Void) throws -> [Double] {
        var losses = Array(repeating: 0.0, count: columns.count)
        guard !factors.isEmpty else { return losses }
        let factorColumns = factors.map { Set($0.atoms.compactMap(\.column)) }
        let active = Set(factorColumns.flatMap { $0 })
        let trainingWeights = training.map { row in weights.map { $0[row] ?? 0 } ?? 1 }
        let roots = trainingWeights.map(sqrt)
        let totalWeight = trainingWeights.reduce(0, +)
        let weightedResponse = zip(training, roots).map { (values[$0] ?? 0) * $1 }
        let matrix = factors.map { factor in
            zip(training, roots).map { row, root in root * factor.value { columns[$0][row] } }
        }
        for predictor in active.sorted() {
            try cancellation()
            let reduced = matrix.indices.filter { !factorColumns[$0].contains(predictor) }.map { matrix[$0] }
            let fit = try regularizedFit(reduced, roots: roots, weightedResponse: weightedResponse,
                                         totalWeight: totalWeight, cancellation: cancellation)
            losses[predictor] = max(0, fit.sse / totalWeight - trainingMSE)
        }
        guard let peak = losses.max(), peak > 0 else { return losses }
        return losses.map { 100 * sqrt($0 / peak) }
    }

    static func forwardPenalty(observed: Int, rows: Int, levels: Int, missingPenalty: Double, categoryPenalty: Double) -> Double {
        let completeness = missingPenalty > 0 && observed < rows ? pow(Double(observed) / Double(rows), missingPenalty) : 1
        guard levels > 1, categoryPenalty > 0 else { return max(1e-9, completeness) }
        let categoryBase = min(1, log(Double(rows)) / (0.693147180559945 * Double(levels - 1)))
        return max(1e-9, completeness * pow(categoryBase, categoryPenalty))
    }

    private static func fitPath(columns: [[Cell]], continuousCount: Int, values: [Double?], weight: [Double?],
                                training: [Int], settings: BasisSettings, cancellation: () throws -> Void) throws -> [Fit] {
        let trainingWeights = training.map { weight[$0] ?? 0 }
        let rootWeights = trainingWeights.map(sqrt)
        let scaledResponse = zip(training, rootWeights).map { (values[$0] ?? 0) * $1 }
        let totalWeight = trainingWeights.reduce(0, +)
        let maximumWeight = trainingWeights.max() ?? 1
        let scaledWeights = trainingWeights.map { $0 / maximumWeight }
        let weightSum = scaledWeights.reduce(0, +)
        let effectiveCount = weightSum * weightSum / LinearRegression.dot(scaledWeights, scaledWeights)
        let pairPenalty = 1 + 4 / effectiveCount

        func vector(_ factor: Factor) -> [Double] {
            zip(training, rootWeights).map { row, root in
                root * factor.value { columns[$0][row] }
            }
        }

        func regress(_ factors: [Factor]) throws -> Fit {
            let fitted = try LinearRegression.qr([rootWeights] + factors.map(vector), rhs: scaledResponse, cancellation: cancellation)
            return Fit(factors: factors, coefficients: fitted.coefficients, sse: fitted.sse)
        }

        func backwardStep(_ factors: [Factor]) throws -> (model: Fit, removal: Int?) {
            let columns = factors.map(vector)
            let fitted = try regularizedFit(columns, roots: rootWeights, weightedResponse: scaledResponse,
                                            totalWeight: totalWeight, cancellation: cancellation)
            let model = Fit(factors: factors, coefficients: fitted.coefficients, sse: fitted.sse)
            guard !columns.isEmpty else { return (model, nil) }
            var bestIndex = 0
            var bestError = Double.infinity
            for index in columns.indices {
                try cancellation()
                let inverseRow = fitted.inverse[index + 1]
                let coefficient = fitted.coefficients[index + 1]
                let adjustment = coefficient / LinearRegression.dot(inverseRow, inverseRow)
                var remainingPenalty = 0.0
                // Use the ranked refit's residual error after subtracting its regularization penalty.
                for remaining in columns.indices where remaining != index {
                    let covariance = LinearRegression.dot(fitted.inverse[remaining + 1], inverseRow)
                    let reduced = fitted.coefficients[remaining + 1] - covariance * adjustment
                    remainingPenalty += fitted.centeredSquares[remaining] * reduced * reduced
                }
                let error = coefficient * adjustment - ridge * remainingPenalty
                if error <= bestError {
                    bestError = error
                    bestIndex = index
                }
            }
            return (model, bestIndex)
        }

        let numeric = (0..<continuousCount).map { index in
            training.indices.compactMap { position -> (Double, Int)? in
                columns[index][training[position]].number.map { ($0, position) }
            }.sorted { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) }
        }
        let hasMissing = columns.map { column in training.contains { column[$0] == .missing } }
        let groups = (continuousCount..<columns.count).map { index in
            Dictionary(grouping: training.indices.filter { columns[index][training[$0]] != .missing }) {
                columns[index][training[$0]]
            }
        }
        let predictorPenalties = columns.indices.map { index in
            let levels = index < continuousCount ? 0 : groups[index - continuousCount].count
            let observed: Int
            if index < continuousCount {
                observed = numeric[index].count
            } else if hasMissing[index], settings.missingValuePenalty != nil {
                observed = groups[index - continuousCount].values.reduce(0) { $0 + $1.count }
            } else {
                observed = training.count
            }
            return forwardPenalty(observed: observed, rows: training.count, levels: levels,
                                  missingPenalty: settings.missingValuePenalty ?? 0, categoryPenalty: settings.categoryPenalty ?? 0)
        }
        var knotCosts: [Double] = []
        for index in columns.indices {
            let varies = index < continuousCount
                ? numeric[index].first?.0 != numeric[index].last?.0
                : groups[index - continuousCount].count > 1
            if varies {
                let cost = settings.linearPredictors.contains(index) ? 0.333333 : (settings.eligibleInteractions.contains(index) ? 1.0 : 0.666667)
                knotCosts.append(settings.interactionOrder == 1 ? min(cost, 0.666667) : cost)
            }
            if hasMissing[index], training.contains(where: { columns[index][$0] != .missing }) {
                knotCosts.append(settings.interactionOrder == 1 ? 0.666667 : 1)
            }
        }
        let averageKnotCost = knotCosts.count <= 1 ? 0.333333 : knotCosts.reduce(0, +) / Double(knotCosts.count)
        let knotCost = averageKnotCost * 3
        let degreesLimit = effectiveCount - knotCost - 2
        var factors: [Factor] = []
        var fitted = try regress(factors)
        let relativeRoundoff = 8 * Double.ulpOfOne
        let residualRoundoff = fitted.sse * relativeRoundoff * relativeRoundoff
        var basis = [rootWeights.map { $0 / sqrt(totalWeight) }]
        let limit = settings.maximumTerms
        var occupiedSlots = 0
        var enteredIndicators = Set<Int>()
        var forwardSteps = 0
        // Complementary functions occupy slots even when they do not increase the rank.
        while occupiedSlots < limit, fitted.sse > residualRoundoff,
              Double(forwardSteps) * knotCost + Double(factors.count) + 1 < degreesLimit {
            try cancellation()
            let residual = zip(training, rootWeights).map { ((values[$0] ?? 0) - fitted.predict(columns, row: $0)) * $1 }
            let availableSlots = limit - occupiedSlots
            var best = (score: Double.infinity, terms: [Factor](), slots: 0, indicator: Int?.none)
            func consider(_ gain: Double, terms: @autoclosure () -> [Factor], slots: Int, indicator: Int? = nil,
                          penalty: Double = 1) {
                guard gain > 0 else { return }
                let mse = max(0, fitted.sse - gain) / totalWeight / penalty
                let score = mse <= 1e-12 ? 0 : mse
                guard meaningfullyLower(score, than: best.score) else { return }
                best = (score, terms(), slots, indicator)
            }
            func gain(_ term: Factor, basis: [[Double]], residual: [Double]) -> Double {
                guard !factors.contains(term) else { return 0 }
                let projected = orthogonalized(vector(term), against: basis)
                let norm = LinearRegression.dot(projected, projected)
                guard norm > 1e-18 else { return 0 }
                let score = LinearRegression.dot(projected, residual)
                return score * score / norm
            }
            var parents: [Factor?] = [nil]
            if settings.interactionOrder > 1 {
                parents += factors.filter { term in
                    term.atoms.count < settings.interactionOrder
                        && term.atoms.compactMap(\.column).allSatisfy(settings.eligibleInteractions.contains)
                }.map(Optional.some)
            }
            for parent in parents {
                let parentColumns = Set(parent?.atoms.compactMap(\.column) ?? [])
                let roots = parent.map(vector) ?? rootWeights
                // Minitab 22.6 stops expanding a parent with five or fewer supported observations.
                guard roots.lazy.filter({ $0 > 0 }).prefix(6).count == 6 else { continue }
                func term(_ factor: Factor) -> Factor { parent?.multiplying(by: factor) ?? factor }

                let eligible = columns.indices.filter { index in
                    parent == nil || (settings.eligibleInteractions.contains(index) && !parentColumns.contains(index))
                }
                let varyingCount = eligible.count { index in
                    if index < continuousCount {
                        let active = numeric[index].lazy.filter { roots[$0.1] > 0 }
                        return active.first?.0 != active.last?.0
                    }
                    return groups[index - continuousCount].values.count { positions in
                        positions.contains { roots[$0] > 0 }
                    } > 1
                }
                for index in eligible {
                    try cancellation()
                    var candidateBasis = basis
                    var candidateResidual = residual
                    var required: [Factor] = []
                    var requiredGain = 0.0
                    let newIndicator = hasMissing[index] && !enteredIndicators.contains(index) ? index : nil
                    let indicatorSlots = newIndicator == nil ? 0 : min(2, availableSlots - 1)
                    let predictorSlots = availableSlots - indicatorSlots
                    if hasMissing[index] {
                        let indicator = Factor.observed(column: index)
                        if newIndicator != nil {
                            let projected = orthogonalized(vector(indicator), against: basis)
                            let norm = sqrt(LinearRegression.dot(projected, projected))
                            if norm > 1e-9 {
                                let unit = projected.map { $0 / norm }
                                let effect = LinearRegression.dot(unit, residual)
                                requiredGain = effect * effect
                                consider(requiredGain, terms: [indicator], slots: min(2, availableSlots), indicator: index)
                                // Nonindicator terms for this predictor already evaluate to zero when it is missing.
                                required = [indicator]
                                candidateBasis.append(unit)
                                for row in residual.indices { candidateResidual[row] -= effect * unit[row] }
                            }
                            guard indicatorSlots > 0 else { continue }
                        }
                        if parent != nil {
                            let interaction = term(indicator)
                            let score = requiredGain + gain(interaction, basis: candidateBasis, residual: candidateResidual)
                            consider(score, terms: required + [interaction], slots: indicatorSlots + min(2, predictorSlots),
                                     indicator: newIndicator)
                        }
                    }
                    if index < continuousCount {
                        let pair = bestHinges(numeric[index], predictor: index, minimum: settings.minimumObservations,
                                              eligiblePredictors: varyingCount, roots: roots,
                                              basis: candidateBasis, residual: candidateResidual,
                                              residualSSE: fitted.sse - requiredGain, pairPenalty: pairPenalty,
                                              allowPair: !settings.linearPredictors.contains(index) && predictorSlots >= 2)
                        let score = requiredGain + pair.gain
                        if !pair.terms.isEmpty {
                            consider(score, terms: required + pair.terms.map(term), slots: indicatorSlots + pair.slots,
                                     indicator: newIndicator, penalty: predictorPenalties[index])
                        }
                    } else {
                        let category = try bestCategories(groups[index - continuousCount], minimum: settings.minimumObservations,
                                                          eligiblePredictors: varyingCount, roots: roots, basis: candidateBasis,
                                                          residual: candidateResidual, cancellation: cancellation)
                        if !category.levels.isEmpty {
                            consider(requiredGain + category.gain,
                                     terms: required + [term(.categories(column: index, levels: category.levels))],
                                     slots: indicatorSlots + min(2, predictorSlots), indicator: newIndicator,
                                     penalty: predictorPenalties[index])
                        }
                    }
                }
            }
            guard !best.terms.isEmpty else { break }
            for term in best.terms {
                let projected = orthogonalized(vector(term), against: basis)
                let norm = sqrt(LinearRegression.dot(projected, projected))
                guard norm > 1e-9 else { continue }
                factors.append(term)
                basis.append(projected.map { $0 / norm })
            }
            let expanded = try regress(factors)
            guard expanded.sse < fitted.sse else { break }
            fitted = expanded
            occupiedSlots += best.slots
            if let indicator = best.indicator { enteredIndicators.insert(indicator) }
            forwardSteps += 1
        }

        var terms = fitted.factors
        var path: [Fit] = []
        while true {
            try cancellation()
            let (model, removal) = try backwardStep(terms)
            path.append(model)
            guard let removal else { break }
            terms.remove(at: removal)
        }
        return path.reversed()
    }

    private static func orthogonalized(_ values: [Double], against basis: [[Double]]) -> [Double] {
        var residual = values
        for column in basis {
            let projection = LinearRegression.dot(column, residual)
            for row in residual.indices { residual[row] -= projection * column[row] }
        }
        return residual
    }

    private static func knotSpacing(minimum: Int, eligiblePredictors: Int, support: Int) -> (span: Int, left: Int, right: Int) {
        // Minitab 22.6 calculates the minimum span and centers it between the two endpoints.
        let alpha = 0.05
        let automatic = -log(-log(1 - alpha) / (Double(eligiblePredictors) * Double(support))) / 1.732868
        let edge = -log(alpha * 0.125 / Double(eligiblePredictors)) / 0.693147
        let span = minimum == 0 ? Int(automatic.rounded()) : minimum
        let scaledEdge = minimum == 0 ? edge : Double(span) * edge / automatic
        let boundary = max(2, span, Int(scaledEdge.rounded()))
        let preceding = (support - 2 * boundary - 1) % span
        let following = span - preceding
        let closest = min(preceding, following)
        let direction = preceding > following ? -1 : 1
        let rightEnd = boundary + (closest / 2) * direction
        let leftEnd = rightEnd + (closest.isMultiple(of: 2) ? 0 : direction)
        return (span, leftEnd, rightEnd)
    }

    static func interiorKnots(_ sorted: [(Double, Int)], minimum: Int, eligiblePredictors: Int,
                              roots: [Double]) -> Set<Double> {
        let support = sorted.count { roots[$0.1] > 0 }
        guard support > 1, eligiblePredictors > 0 else { return [] }
        let (span, leftEnd, rightEnd) = knotSpacing(minimum: minimum, eligiblePredictors: eligiblePredictors, support: support)
        guard support > leftEnd + rightEnd else { return [] }

        var left = support
        var right = -1
        var sinceLast = 0
        var knots = Set<Double>()
        for position in sorted.indices.dropFirst().reversed() {
            let (knot, row) = sorted[position]
            if roots[row] > 0 {
                left -= 1
                right += 1
                sinceLast += 1
            }
            if sinceLast >= span, left >= leftEnd, right >= rightEnd, knot > sorted[position - 1].0 {
                knots.insert(knot)
                sinceLast = 0
            }
        }
        return knots
    }

    private static func bestCategories(_ groups: [Cell: [Int]], minimum: Int, eligiblePredictors: Int,
                                       roots: [Double], basis: [[Double]], residual: [Double],
                                       cancellation: () throws -> Void) throws -> (gain: Double, levels: [Cell]) {
        guard groups.count > 1, eligiblePredictors > 0 else { return (0, []) }
        let zeros = Array(repeating: 0.0, count: basis.count)
        let levels = groups.keys.sorted(by: Cell.levelPrecedes)
        var remaining = try levels.map { level in
            try cancellation()
            var count = 0
            var square = 0.0, cross = 0.0
            var projection = zeros
            for row in groups[level] ?? [] where roots[row] > 0 {
                let root = roots[row]
                count += 1
                square += root * root
                cross += root * residual[row]
                for index in basis.indices { projection[index] += root * basis[index][row] }
            }
            return (level: level, count: count, square: square, cross: cross, projection: projection)
        }
        let support = remaining.reduce(0) { $0 + $1.count }
        guard support > 1 else { return (0, []) }
        let endpoint = knotSpacing(minimum: minimum, eligiblePredictors: eligiblePredictors, support: support).right
        var selected: [Cell] = []
        var selectedCount = 0
        var selectedSquare = 0.0, selectedCross = 0.0
        var selectedProjection = zeros
        var best = (gain: 0.0, levels: [Cell]())
        // Minitab adds the strongest remaining level to the group and saves the best group along the way.
        repeat {
            try cancellation()
            var next: Int?
            var nextGain = 0.0
            for (index, entry) in remaining.enumerated() where entry.count > 0 {
                let count = selectedCount + entry.count
                guard count > endpoint, support - count > endpoint else { continue }
                let intercept = selectedProjection[0] + entry.projection[0]
                let centered = selectedSquare + entry.square - intercept * intercept
                var square = centered
                for axis in basis.indices.dropFirst() {
                    let projection = selectedProjection[axis] + entry.projection[axis]
                    square -= projection * projection
                }
                if centered > 0, square > 0.0001 * centered {
                    let cross = selectedCross + entry.cross
                    let gain = cross * cross / square
                    if gain > nextGain {
                        next = index
                        nextGain = gain
                    }
                }
                if levels.count == 2 { break }
            }
            guard let next else { break }
            remaining.swapAt(next, remaining.count - 1)
            let entry = remaining.removeLast()
            selected.append(entry.level)
            selectedCount += entry.count
            selectedSquare += entry.square
            selectedCross += entry.cross
            for index in basis.indices { selectedProjection[index] += entry.projection[index] }
            if nextGain > best.gain { best = (nextGain, selected) }
        } while remaining.count > 2
        return (best.gain, best.levels.sorted(by: Cell.levelPrecedes))
    }

    private static func bestHinges(_ sorted: [(Double, Int)], predictor: Int, minimum: Int,
                                   eligiblePredictors: Int, roots: [Double],
                                   basis: [[Double]], residual: [Double], residualSSE: Double,
                                   pairPenalty: Double, allowPair: Bool) -> (gain: Double, terms: [Factor], slots: Int) {
        guard let first = sorted.first(where: { roots[$0.1] > 0 })?.0,
              let last = sorted.last(where: { roots[$0.1] > 0 })?.0, last > first else { return (0, [], 0) }
        let scale = last - first
        guard scale.isFinite else { return (0, [], 0) }
        // Weighted sums of 1, x, and x² give hinge norms and projections without allocating a column per knot.
        let residualOffset = 3 + 2 * basis.count
        var total = Array(repeating: 0.0, count: residualOffset + 2)
        var left = total
        func accumulate(_ point: (Double, Int), in sums: inout [Double]) {
            let root = roots[point.1]
            guard root > 0 else { return }
            let x = (point.0 - first) / scale
            sums[0] += root * root
            sums[1] += root * root * x
            sums[2] += root * root * x * x
            for index in basis.indices {
                let component = root * basis[index][point.1]
                sums[3 + 2 * index] += component
                sums[4 + 2 * index] += component * x
            }
            sums[residualOffset] += root * residual[point.1]
            sums[residualOffset + 1] += root * residual[point.1] * x
        }
        for point in sorted { accumulate(point, in: &total) }
        let rankTolerance = 1e-4
        let centeredLinearNorm = total[2] - total[4] * total[4]
        let linearNorm = basis.indices.dropFirst().reduce(centeredLinearNorm) { norm, index in
            let projection = total[4 + 2 * index]
            return norm - projection * projection
        }
        let linearIsIndependent = linearNorm > 1e-15 && linearNorm >= rankTolerance * centeredLinearNorm
        let linearCross = total[residualOffset + 1]
        let linear = Factor.hinge(column: predictor, knot: first, direction: 1, scale: scale)
        let linearEntry = (gain: linearIsIndependent ? linearCross * linearCross / linearNorm : 0,
                           terms: linearIsIndependent ? [linear] : [], slots: 1)
        var best = linearEntry
        guard allowPair else { return best }
        let knots = interiorKnots(sorted, minimum: minimum, eligiblePredictors: eligiblePredictors, roots: roots)
        guard !knots.isEmpty else { return best }
        var count = 0
        while count < sorted.count {
            let knot = sorted[count].0
            while count < sorted.count, sorted[count].0 == knot {
                accumulate(sorted[count], in: &left)
                count += 1
            }
            guard knots.contains(knot) else { continue }
            let x = (knot - first) / scale
            let right0 = total[0] - left[0], right1 = total[1] - left[1], right2 = total[2] - left[2]
            var aa = right2 - 2 * x * right1 + x * x * right0
            var bb = left[2] - 2 * x * left[1] + x * x * left[0]
            var ab = 0.0
            var positiveLinearCross = right2 - x * right1
            let positiveMean = (total[4] - left[4]) - x * (total[3] - left[3])
            let negativeMean = x * left[3] - left[4]
            let centeredPositiveNorm = aa - positiveMean * positiveMean
            let centeredNegativeNorm = bb - negativeMean * negativeMean
            for index in basis.indices {
                let j = 3 + 2 * index
                let plus = (total[j + 1] - left[j + 1]) - x * (total[j] - left[j])
                let minus = x * left[j] - left[j + 1]
                aa -= plus * plus
                bb -= minus * minus
                ab -= plus * minus
                positiveLinearCross -= plus * total[j + 1]
            }
            let j = residualOffset
            var projectedNorm = aa
            var projectedCross = (total[j + 1] - left[j + 1]) - x * (total[j] - left[j])
            // The native scan evaluates the right hinge after attempting to add the linear column.
            if linearIsIndependent {
                let projection = positiveLinearCross / linearNorm
                projectedNorm -= projection * positiveLinearCross
                projectedCross -= projection * linearCross
            }
            guard projectedNorm > max(1e-15, rankTolerance * centeredPositiveNorm) else { continue }
            let gain = linearEntry.gain + projectedCross * projectedCross / projectedNorm
            // Minitab scans from the largest knot and keeps the first exact tie.
            guard gain >= best.gain else { continue }
            let a = Factor.hinge(column: predictor, knot: knot, direction: 1, scale: scale)
            var terms = [a]
            let negativeNorm = bb - ab * ab / aa
            if negativeNorm > 1e-15, negativeNorm >= rankTolerance * centeredNegativeNorm {
                terms.append(.hinge(column: predictor, knot: knot, direction: -1, scale: scale))
            }
            best = (gain, terms, 2)
        }
        // The pair must beat the linear candidate after adjusting the pair's remaining error for complexity.
        let pairError = max(0, residualSSE - best.gain)
        let linearError = max(0, residualSSE - linearEntry.gain)
        return !linearIsIndependent || pairError * pairPenalty < linearError ? best : linearEntry
    }
}
