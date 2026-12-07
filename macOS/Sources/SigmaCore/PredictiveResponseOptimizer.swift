import Foundation

public enum PredictiveResponseOptimizer {
    public static let title = "Оптимизация прогнозных откликов"
    public static let predictionTitle = "Прогноз нескольких откликов"
    private static let invalid = SigmaError.invalid("Проверьте цели, границы и параметры GOPT.")

    fileprivate struct Classification {
        let predicted: Cell
        let levels: [Cell]
        let probabilities: [Double]
        let optimized: Set<Cell>

        func table(for response: String) -> MinitabProjectTable {
            let rows: [[Cell]] = zip(levels, probabilities).map { level, probability in
                [level, .number(probability), .text(optimized.contains(level) ? "Да" : "Нет")]
            }
            return .init(section: nil, title: "Классы отклика «\(response)»",
                         headers: ["Класс", "Вероятность", "Оптимизируемый класс"], rows: rows)
        }
    }

    private struct Forecast {
        let value: Double
        var classification: Classification? = nil
    }

    private struct Scorer {
        var levels: [Cell] = []
        var defaultClasses: Set<Cell> = []
        let predict: ([Cell]) throws -> Forecast
    }

    static func canOptimize(_ model: PredictiveModelDiagram.BoundModel) -> Bool {
        (try? scorer(model, classes: nil)) != nil
    }

    public struct Form: Equatable, Identifiable, Sendable {
        public enum SearchLimit: Equatable, Sendable {
            case iterations(Int)
            case minutes(Double)
        }

        public struct Objective: Equatable, Sendable {
            public let name: String
            fileprivate let selector: String
            public let levels: [Cell]
            public var selectedClasses: Set<Cell>
            public var goal = ResponseOptimizer.Goal.maximize
            public var lower: Double
            public var target: Double
            public var upper: Double
            public var weight = 1.0
            public var importance = 1.0
        }

        fileprivate let reference: String
        public var id: String { reference }
        public var objectives: [Objective]
        public let factors: [ResponseOptimizer.Factor]
        public var holds: [String: [Cell]] = [:]
        public var solutionCount = 1
        public var missingStrategy: ResponseOptimizer.MissingStrategy?
        public var missingPredictors: Set<String>
        public var searchLimit: SearchLimit?
        public var minimumDesirability: Double?

        public func command() throws -> String {
            func quoted(_ value: String) throws -> String {
                guard !value.contains(where: \.isNewline) else { throw invalid }
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            func literal(_ value: Cell) throws -> String {
                switch value {
                case .number(let number) where number.isFinite: return String(number)
                case .text(let text): return try quoted(text)
                default: throw invalid
                }
            }
            guard !objectives.isEmpty, solutionCount > 0, Set(holds.keys).isSubset(of: Set(factors.map(\.id))) else { throw invalid }
            var lines = ["GOPT " + (try quoted(reference)), "GOAL " + objectives.map {
                switch $0.goal { case .minimize: "1"; case .target: "2"; case .maximize: "3" }
            }.joined(separator: " ")]
            let lower = objectives.map { $0.goal == .minimize ? $0.target : $0.lower }
            let upper = objectives.map { $0.goal == .maximize ? $0.target : $0.upper }
            for (name, values) in [("MINACCEPT", lower), ("TARGET", objectives.map(\.target)), ("MAXACCEPT", upper),
                                   ("UTWEIGHT", objectives.map(\.weight)), ("IMPORTANCE", objectives.map(\.importance))] {
                guard values.allSatisfy(\.isFinite) else { throw invalid }
                lines.append(name + " " + values.map { String($0) }.joined(separator: " "))
            }
            for (index, objective) in objectives.enumerated() {
                let criterion = ResponseOptimizer.Criterion(goal: objective.goal, lower: lower[index], target: objective.target,
                                                             upper: upper[index], weight: objective.weight, importance: objective.importance)
                guard criterion.valid, objective.selectedClasses.isSubset(of: Set(objective.levels)) else { throw invalid }
                if !objective.levels.isEmpty {
                    let classes = objective.levels.filter { objective.selectedClasses.contains($0) }
                    guard !classes.isEmpty, [lower[index], objective.target, upper[index]].allSatisfy({ (0...1).contains($0) }) else {
                        throw invalid
                    }
                    lines.append("OPTCLASS " + (try quoted(objective.selector)) + " " + (try classes.map(literal)).joined(separator: " "))
                }
            }
            for (index, factor) in factors.enumerated() {
                guard let values = holds[factor.id], !values.isEmpty else { continue }
                let tokens: [String]
                if values == [.missing], factor.allowsMissing {
                    if case .range = factor.domain { tokens = ["*"] } else { tokens = ["\"\""] }
                } else {
                    tokens = try values.map(literal)
                }
                lines.append("HOLD \(index + 1) " + tokens.joined(separator: " "))
            }
            if let missingStrategy {
                let eligible = Set(factors.filter(\.allowsMissing).map(\.id))
                let selected = factors.enumerated().compactMap { index, factor in
                    missingPredictors.contains(factor.id) && holds[factor.id] == nil ? String(index + 1) : nil
                }
                guard missingPredictors.isSubset(of: eligible), !selected.isEmpty else {
                    throw SigmaError.invalid("Выберите предикторы с допустимыми пропусками без заданных ограничений.")
                }
                lines.append("MISSALLOW \(missingStrategy.rawValue)")
                lines.append("PREDICTORS " + selected.joined(separator: " "))
            }
            if let searchLimit {
                lines.append("STOPRULE")
                switch searchLimit {
                case .iterations(let count):
                    guard count >= 0 else { throw invalid }
                    lines.append("SEARCHES \(count)")
                case .minutes(let minutes):
                    guard minutes >= 0, (minutes * 60).isFinite else { throw invalid }
                    lines.append("TIMEMINUTES \(minutes)")
                }
            }
            if let minimumDesirability {
                guard searchLimit != nil, minimumDesirability > 0, minimumDesirability <= 1 else { throw invalid }
                lines.append("MINDESIRE \(minimumDesirability)")
            }
            lines.append("TSOLUTION \(solutionCount)")
            return lines.joined(separator: ";\n  ") + "."
        }
    }

    public static func savedModelReference(for report: AnalysisRun, in project: SigmaProject) -> String? {
        let references = PredictiveModelDiagram.storedPredictiveSelectors(for: report)
        guard !references.isEmpty, project.runs.contains(report), !project.isOutdated(report) else { return nil }
        return references.first { reference in
            let binding = try? PredictiveModelDiagram.bind([reference], in: project.workbook, from: project.runs, cancellation: {})
            guard let model = binding?.models.first, model.report.id == report.id else { return false }
            return canOptimize(model)
        }
    }

    public static func form(for report: AnalysisRun, in project: SigmaProject) throws -> Form {
        let reference: String
        let selectors: [String]
        if report.title == PredictiveModelDiagram.title {
            guard let diagram = report.parameters.first, diagram.hasPrefix("model_diagram|"),
                  project.runs.contains(report), !project.isOutdated(report) else { throw invalid }
            reference = diagram
            selectors = Array(report.parameters.dropFirst())
        } else {
            guard let model = savedModelReference(for: report, in: project) else { throw invalid }
            reference = model
            selectors = [model]
        }
        let bound = try PredictiveModelDiagram.bind(selectors, in: project.workbook, from: project.runs, cancellation: {})
        guard bound.sheet.id == report.worksheetID else { throw invalid }
        let objectives = try bound.models.map { model -> Form.Objective in
            let score = try scorer(model, classes: nil)
            let values = score.levels.isEmpty ? model.response.values.compactMap(\.number).filter(\.isFinite) : []
            var low = values.min() ?? 0, high = values.max() ?? 1
            if low == high {
                let padding = max(1, abs(low) * 0.1)
                low -= padding
                high += padding
            }
            return Form.Objective(name: model.response.name, selector: model.selector, levels: score.levels,
                                  selectedClasses: score.defaultClasses, lower: low, target: high, upper: high)
        }
        let columns = bound.sheet.columns.compactMap { column in bound.predictors[column.id].map { (column, $0) } }
            .sorted { $0.1.id < $1.1.id }
        let factors = try columns.map { column, predictor in
            let domain = try factor(column, predictor: predictor, hold: nil, models: bound.models, cancellation: {})
            let relevant = bound.models.filter { $0.columnIDs.contains(column.id) }
            let missing = try relevant.allSatisfy { try canHoldMissing(column, in: $0, cancellation: {}) }
            return ResponseOptimizer.Factor(id: domain.id, name: domain.name, domain: domain.domain, allowsMissing: missing)
        }
        return Form(reference: reference, objectives: objectives, factors: factors,
                    missingPredictors: Set(factors.filter(\.allowsMissing).map(\.id)))
    }

    public struct Profile: Codable, Equatable, Sendable {
        let selectors: [String]
        let classes: [String: [SessionSyntax.Token]]
        let criteria: [ResponseOptimizer.Criterion]
        public let responses: [String]
        public let factors: [ResponseOptimizer.Factor]
        public fileprivate(set) var solutions: [[Cell]]
        public fileprivate(set) var solutionTable: MinitabProjectTable?

        private func accepts(_ settings: [Cell]) -> Bool {
            settings.count == factors.count && zip(factors, settings).allSatisfy { $0.contains($1) }
        }

        func validate() throws {
            guard !selectors.isEmpty, Set(selectors).count == selectors.count,
                  Set(classes.keys).isSubset(of: Set(selectors)), classes.values.allSatisfy({ !$0.isEmpty }),
                  selectors.count == responses.count, selectors.count == criteria.count, criteria.allSatisfy(\.valid),
                  !factors.isEmpty, Set(factors.map(\.id)).count == factors.count,
                  Set(factors.map(\.name)).count == factors.count,
                  !solutions.isEmpty, solutions.allSatisfy(accepts) else { throw invalid }
            if let solutionTable {
                try solutionTable.validate()
                guard solutionTable.rows.count == solutions.count else { throw invalid }
            }
            for factor in factors {
                switch factor.domain {
                case .range(let low, let high):
                    guard low <= high, (high - low).isFinite else { throw invalid }
                case .levels(let levels):
                    guard !levels.isEmpty, Set(levels).count == levels.count,
                          levels == [.missing] || levels.allSatisfy({ $0 != .missing && $0.number?.isFinite != false })
                    else { throw invalid }
                }
            }
        }

        public struct Presentation {
            public let score: ([Cell]) throws -> ResponseOptimizer.Solution
            public let responseFactors: [Set<Int>]
            public let factorOrder: [Int]
        }

        private typealias ForecastEvaluator = ([Cell]) throws -> (ResponseOptimizer.Evaluation, [Classification?])

        public func evaluator(in project: SigmaProject) throws -> ([Cell]) throws -> ResponseOptimizer.Solution {
            score(using: try forecastEvaluator(in: project).evaluate)
        }

        public func presentation(in project: SigmaProject) throws -> Presentation {
            let forecast = try forecastEvaluator(in: project)
            return Presentation(score: score(using: forecast.evaluate), responseFactors: forecast.projections.map(Set.init),
                                factorOrder: forecast.factorOrder(in: project.workbook))
        }

        private func score(using evaluate: @escaping ForecastEvaluator) -> ([Cell]) throws -> ResponseOptimizer.Solution {
            { settings in
                let (result, _) = try evaluate(settings)
                let output = responses.indices.map { index in
                    ResponseOptimizer.Response(name: responses[index], value: result.values[index],
                                               desirability: result.desirabilities[index], interval: nil)
                }
                return .init(settings: settings, responses: output, desirability: exp(result.logDesirability))
            }
        }

        fileprivate struct BoundForecast {
            let evaluate: ([Cell]) throws -> (ResponseOptimizer.Evaluation, [Classification?])
            let projections: [[Int]]
            let factorIDs: [String]
            let sheet: Worksheet
            let models: [PredictiveModelDiagram.BoundModel]

            func factorOrder(in workbook: Workbook) -> [Int] {
                let details = PredictiveModelDiagram.modelDetails(models, in: workbook)
                let importance = PredictiveModelDiagram.averageImportance(models, details: details, on: sheet)
                return factorIDs.indices.sorted {
                    importance[factorIDs[$0], default: -.infinity] > importance[factorIDs[$1], default: -.infinity]
                }
            }
        }

        fileprivate func forecastEvaluator(in project: SigmaProject) throws -> BoundForecast {
            try validate()
            let (sheet, models, predictors) = try PredictiveModelDiagram.bind(selectors, in: project.workbook,
                                                                               from: project.runs, cancellation: {})
            let columns = sheet.columns.filter { predictors[$0.id] != nil }
            guard columns.count == factors.count, models.map(\.response.name) == responses else { throw invalid }
            let names = Dictionary(grouping: columns, by: \.name)
            let bindings = try factors.enumerated().map { position, factor in
                guard let matches = names[factor.name], matches.count == 1, let column = matches.first else { throw invalid }
                return (column.id, position)
            }
            let positions = Dictionary(uniqueKeysWithValues: bindings)
            let projections = try models.map { model in
                try model.columnIDs.map { id in
                    guard let position = positions[id] else { throw invalid }
                    return position
                }
            }
            let scorers = try models.map { try scorer($0, classes: classes[$0.selector]) }
            let total = criteria.reduce(0) { $0 + $1.importance }
            let weights = criteria.map { $0.importance / total }
            let evaluate: ForecastEvaluator = { settings in
                guard accepts(settings) else { throw invalid }
                let forecasts = try scorers.indices.map { index in
                    let forecast = try scorers[index].predict(projections[index].map { settings[$0] })
                    guard forecast.value.isFinite else { throw invalid }
                    return forecast
                }
                let result = ResponseOptimizer.evaluate(settings, values: forecasts.map(\.value), criteria: criteria, weights: weights)
                return (result, forecasts.map(\.classification))
            }
            return BoundForecast(evaluate: evaluate, projections: projections, factorIDs: bindings.map(\.0), sheet: sheet, models: models)
        }

        private var bestStoredDesirability: Double? {
            let scores = solutionTable?.rows.compactMap { row in
                row.first?.number.flatMap { (0...1).contains($0) ? $0 : nil }
            } ?? []
            return scores.count == solutions.count ? scores.max() : nil
        }

        public func isImprovement(_ candidate: ResponseOptimizer.Solution,
                                  score: ([Cell]) throws -> ResponseOptimizer.Solution) rethrows -> Bool {
            guard accepts(candidate.settings), !solutions.contains(candidate.settings) else { return false }
            if let bestStoredDesirability { return candidate.desirability > bestStoredDesirability }
            return try solutions.allSatisfy { try score($0).desirability < candidate.desirability }
        }

        fileprivate mutating func append(_ settings: [Cell], reportTable: MinitabProjectTable?, in project: SigmaProject,
                                        onlyIfBetter: Bool) throws -> Bool {
            let evaluate = try forecastEvaluator(in: project).evaluate
            let (result, classifications) = try evaluate(settings)
            if onlyIfBetter {
                if let highest = bestStoredDesirability {
                    guard exp(result.logDesirability) > highest else { return false }
                } else {
                    guard try solutions.allSatisfy({ try evaluate($0).0.logDesirability < result.logDesirability }) else { return false }
                }
            }
            let fields = solutionHeaders(responses, classifications: classifications)
            let header = solutionTable?.headers ?? reportTable?.headers ?? fields + factors.map(\.name)
            guard header.starts(with: fields) else { throw invalid }
            let positions = Dictionary(uniqueKeysWithValues: factors.enumerated().map { ($0.element.name, $0.offset) })
            let displayed = try header.dropFirst(fields.count).map { name in
                guard let index = positions[name] else { throw invalid }
                return index
            }
            guard solutions.count < WorkbookReading.maxCells / header.count else { throw invalid }
            let saved = try solutionTable?.rows ?? solutions.map { settings in
                let (previous, classes) = try evaluate(settings)
                return solutionValues(previous, classifications: classes) + displayed.map { settings[$0] }
            }
            let row = solutionValues(result, classifications: classifications) + displayed.map { settings[$0] }
            solutionTable = .init(section: nil, title: "Решение", headers: header, rows: saved + [row])
            solutions.append(settings)
            try validate()
            return true
        }
    }

    public static func appendingSettings(_ settings: [Cell], to run: AnalysisRun, in project: SigmaProject,
                                         onlyIfBetter: Bool = false) throws -> AnalysisRun {
        guard project.runs.first(where: { $0.id == run.id }) == run,
              !project.isOutdated(run), var profile = run.predictiveOptimization else {
            throw SigmaError.invalid("Исходные данные или отчёт оптимизации изменились.")
        }
        guard !profile.solutions.contains(settings) else { return run }
        let previous = profile
        let table = run.minitabTables?.first { $0.title == "Решение" }
        guard try profile.append(settings, reportTable: table, in: project, onlyIfBetter: onlyIfBetter) else { return run }
        var amended = run
        amended.predictiveOptimization = profile
        if let archived = run.minitabGraphCommand {
            amended.minitabGraphCommand = try updatingProfile(profile, replacing: previous, in: archived)
        }
        return amended
    }

    private static func updatingProfile(_ profile: Profile, replacing previous: Profile,
                                        in command: MinitabGraphCommand) throws -> MinitabGraphCommand {
        let key = NSRegularExpression.escapedPattern(for: MinitabProjectOutput.ExtraKey.predictiveOptimization.rawValue)
        let regex = try NSRegularExpression(pattern: "\"" + key + #""\s*:\s*("(?:[^"\\]++|\\.)*+")"#)
        var members = command.members
        for (path, data) in command.members where path.hasSuffix("/group.json") {
            guard let source = String(data: data, encoding: .utf8) else { continue }
            let range = NSRange(source.startIndex..<source.endIndex, in: source)
            guard let match = regex.firstMatch(in: source, range: range),
                  let value = Range(match.range(at: 1), in: source),
                  let encoded = try? JSONDecoder().decode(String.self, from: Data(source[value].utf8)),
                  let prior = try? JSONDecoder().decode(MinitabProjectOutput.Snapshot<Profile>.self, from: Data(encoded.utf8)),
                  prior.result == previous else { continue }
            let replacement = try MinitabProjectOutput.Snapshot(result: profile, historical: prior.historical).encodedText()
            let literal = try JSONEncoder().encode(replacement)
            var group = source
            // Preserve native chart and table data, including non-JSON numeric placeholders.
            group.replaceSubrange(value, with: String(decoding: literal, as: UTF8.self))
            let updated = Data(group.utf8)
            guard updated.count <= WorkbookReading.maxFile else { throw Statistics.rangeError }
            members[path] = updated
            return .init(prefix: command.prefix, metadata: command.metadata, members: members,
                         previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath)
        }
        throw WorkbookReading.archiveError
    }

    public static func prediction(_ settings: [Cell], from run: AnalysisRun, in project: SigmaProject) throws -> AnalysisRun {
        guard project.runs.first(where: { $0.id == run.id }) == run, !project.isOutdated(run),
              let profile = run.predictiveOptimization else {
            throw SigmaError.invalid("Для прогноза нужен актуальный отчёт оптимизации.")
        }
        let forecast = try profile.forecastEvaluator(in: project)
        let (result, classifications) = try forecast.evaluate(settings)
        let order = forecast.factorOrder(in: project.workbook)
        let names = order.map { profile.factors[$0].name }
        let settingsRows = order.map { [Cell.text(profile.factors[$0].name), settings[$0]] }
        let intervals = forecast.models.indices.map { index -> GeneralizedPredictionBatch.Estimate? in
            guard case .linear(let model, let errorDF)? = forecast.models[index].report.predictionFit,
                  let estimate = try? model.batchPredictionEvaluator(confidence: 0.95, interval: .twoSided, errorDF: errorDF)
            else { return nil }
            return try? estimate(forecast.projections[index].map { settings[$0] }, 1)
        }
        let showIntervals = intervals.contains { $0 != nil }
        let intervalHeaders = ["Ст. ошибка прогноза", "95% ДИ, нижняя", "95% ДИ, верхняя", "95% ПИ, нижняя", "95% ПИ, верхняя"]
        let fittedRows = profile.responses.indices.map { index -> [Cell] in
            let row: [Cell] = [.text(profile.responses[index]), classifications[index]?.predicted ?? .number(result.values[index])]
            guard showIntervals else { return row }
            let estimate = intervals[index]
            let values = [estimate?.standardError, estimate?.lower, estimate?.upper, estimate?.predictionLower, estimate?.predictionUpper]
            return row + values.map { $0.map(Cell.number) ?? .missing }
        }
        var tables = [MinitabProjectTable(section: nil, title: "Настройки предикторов", headers: ["Предиктор", "Значение"], rows: settingsRows),
                      MinitabProjectTable(section: nil, title: "Прогнозы", headers: ["Отклик", "Прогноз"] + (showIntervals ? intervalHeaders : []),
                                          rows: fittedRows)]
        tables += zip(profile.responses, classifications).compactMap { response, classification in classification?.table(for: response) }
        let desirabilities: [[Cell]] = zip(profile.responses, result.desirabilities).map { [.text($0.0), .number($0.1)] }
        tables.append(.init(section: nil, title: "Желательность", headers: ["Отклик", "Желательность"],
                            rows: desirabilities + [[.text("Совокупная желательность"), .number(exp(result.logDesirability))]]))
        var prediction = AnalysisRun(title: predictionTitle, worksheet: forecast.sheet.name, worksheetID: forecast.sheet.id,
                                     worksheetRevision: forecast.sheet.dataRevision, inputs: names, metrics: [])
        prediction.minitabTables = tables
        prediction.minitabSourceColumns = order.map { forecast.factorIDs[$0] } + forecast.models.map(\.response.id)
        return prediction
    }

    private static func solutionHeaders(_ responses: [String], classifications: [Classification?]) -> [String] {
        var headers = ["Совместная желательность"]
        for (response, classification) in zip(responses, classifications) {
            headers += ["\(response) · Желательность", "\(response) · Прогноз"]
            if let classification { headers += classification.levels.map { "\(response) · P(\($0.text))" } }
        }
        return headers
    }

    private static func solutionValues(_ result: ResponseOptimizer.Evaluation, classifications: [Classification?]) -> [Cell] {
        var values: [Cell] = [.number(exp(result.logDesirability))]
        for (index, classification) in classifications.enumerated() {
            values += [.number(result.desirabilities[index]), classification?.predicted ?? .number(result.values[index])]
            if let classification { values += classification.probabilities.map(Cell.number) }
        }
        return values
    }

    struct StoredData {
        let inputs: [String]
        let outputs: [Column]
        let destinations: [SessionSyntax.Token]
    }

    static func run(_ command: SessionSyntax.Command, in workbook: Workbook, active: Worksheet, reports: [AnalysisRun],
                    cancellation: () throws -> Void) throws -> (report: AnalysisRun, storedSheet: Worksheet?, data: StoredData?) {
        guard command.main.tokens.count == 2, let reference = command.main.tokens.last, reference.quoted else { throw invalid }
        let diagram = reference.value.hasPrefix("model_diagram|") ? reports.first {
            $0.title == PredictiveModelDiagram.title && $0.parameters.first == reference.value
        } : nil
        if reference.value.hasPrefix("model_diagram|"), diagram == nil {
            throw SigmaError.invalid("Для GOPT нужна сохранённая диаграмма MDIAGRAM.")
        }
        let selectors = diagram.map { Array($0.parameters.dropFirst()) } ?? [reference.value]
        let (sheet, models, predictors) = try PredictiveModelDiagram.bind(selectors, in: workbook, from: reports, cancellation: cancellation)
        if let diagram, diagram.worksheetID != sheet.id || diagram.worksheetRevision != sheet.dataRevision {
            throw SigmaError.invalid("Для GOPT заново постройте диаграмму для актуального листа.")
        }
        let columns = sheet.columns.filter { predictors[$0.id] != nil }.sorted {
            (predictors[$0.id]?.id ?? 0) < (predictors[$1.id]?.id ?? 0)
        }
        let positions = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($0.element.id, $0.offset) })
        var holds: [Int: [SessionSyntax.Token]] = [:]
        var classes: [String: [SessionSyntax.Token]] = [:]
        var options: [String: [SessionSyntax.Token]] = [:]
        var missingPredictors: [SessionSyntax.Token]?
        var parent: String?
        let supported: Set<String> = ["GOAL", "MINACCEPT", "TARGET", "MAXACCEPT", "UTWEIGHT", "IMPORTANCE", "RANDOMIZE",
                                     "STOPRULE", "SEARCHES", "TIMEMINUTES", "MINDESIRE",
                                     "NODEFAULT", "THOLD", "TPARAMETER", "TPREDICTION", "TSOLUTION", "IMPSHOW", "SSOL", "NUMSOL", "WORKSHEET",
                                     "SDATA", "PREDICTORS", "GICECURVE", "MISSALLOW"]
        for line in command.subcommands where !line.tokens.isEmpty {
            let tokens = Array(line.tokens.dropFirst())
            if line.verb == "PREDICTORS", parent == "MISSALLOW" {
                guard missingPredictors == nil, !tokens.isEmpty else { throw invalid }
                missingPredictors = tokens
                continue
            }
            parent = line.verb
            switch line.verb {
            case "HOLD":
                guard let raw = tokens.first?.number, let id = Int(exactly: raw), (1...columns.count).contains(id),
                      tokens.count >= 2, holds[id] == nil else {
                    throw SigmaError.invalid("Проверьте номер и значения предиктора в HOLD.")
                }
                holds[id] = Array(tokens.dropFirst())
            case "OPTCLASS":
                guard let token = tokens.first, token.quoted, selectors.contains(token.value), tokens.count >= 2,
                      classes[token.value] == nil else { throw invalid }
                classes[token.value] = Array(tokens.dropFirst())
            default:
                guard supported.contains(line.verb) else {
                    throw SigmaError.invalid("Подкоманда \(line.verb) пока недоступна для GOPT.")
                }
                guard options.updateValue(tokens, forKey: line.verb) == nil else { throw invalid }
            }
        }
        let outputNames = ["THOLD", "TPARAMETER", "TPREDICTION"]
        guard (outputNames + ["NODEFAULT", "STOPRULE", "SSOL", "GICECURVE"]).allSatisfy({ options[$0]?.isEmpty != false }),
              options["SSOL"] != nil || (options["NUMSOL"] == nil && options["WORKSHEET"] == nil),
              options["IMPSHOW"] == nil || options["TSOLUTION"] != nil,
              (options["SDATA"] != nil) == (options["PREDICTORS"] != nil) else { throw invalid }
        let stopChildren = ["SEARCHES", "TIMEMINUTES", "MINDESIRE"].filter { options[$0] != nil }
        if options["STOPRULE"] != nil {
            guard stopChildren.contains("SEARCHES") != stopChildren.contains("TIMEMINUTES") else { throw invalid }
        } else if !stopChildren.isEmpty { throw invalid }
        func scalar(_ key: String, default fallback: Double) throws -> Double {
            guard let tokens = options[key] else { return fallback }
            guard tokens.count == 1, let number = tokens[0].number, number.isFinite else { throw invalid }
            return number
        }
        let missingStrategy: ResponseOptimizer.MissingStrategy?
        let requestedMissing: Set<Int>
        if options["MISSALLOW"] != nil {
            let mode = try scalar("MISSALLOW", default: 0)
            guard let value = Int(exactly: mode), let strategy = ResponseOptimizer.MissingStrategy(rawValue: value) else { throw invalid }
            missingStrategy = strategy
            if let missingPredictors {
                let ids = missingPredictors.compactMap { $0.number.flatMap { Int(exactly: $0) } }
                requestedMissing = Set(ids)
                guard requestedMissing.count == missingPredictors.count,
                      requestedMissing.allSatisfy((1...columns.count).contains) else { throw invalid }
            } else {
                requestedMissing = Set(1...columns.count)
            }
        } else {
            missingStrategy = nil
            requestedMissing = []
        }
        let randomize = try scalar("RANDOMIZE", default: 12_345)
        let searches = try scalar("SEARCHES", default: 240)
        let desire = try scalar("MINDESIRE", default: 1)
        let minutes = try scalar("TIMEMINUTES", default: 5)
        let requested = try scalar("TSOLUTION", default: 1)
        let storedCount = try scalar("NUMSOL", default: 1)
        let predictorCount = try scalar("IMPSHOW", default: 0)
        let minimumWidth = 1 + columns.count + 2 * models.count
        guard let seed = UInt64(exactly: randomize), let generations = Int(exactly: searches), generations >= 0,
              desire > 0, desire <= 1, minutes >= 0, (minutes * 60).isFinite,
              let reportLimit = Int(exactly: requested), let storageLimit = Int(exactly: storedCount),
              let predictorLimit = Int(exactly: predictorCount), reportLimit > 0, storageLimit > 0, predictorLimit >= -1,
              max(reportLimit, storageLimit) <= WorkbookReading.maxCells / minimumWidth else { throw invalid }
        let storeName: String?
        if let name = options["WORKSHEET"] {
            guard name.count == 1 else { throw invalid }
            let value: String?
            if name[0].quoted {
                value = name[0].value
            } else if let id = try SessionCalculator.constantID(name[0]) {
                value = sheet.resolvedConstant(id)?.text
            } else { value = nil }
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.count <= 31 else { throw invalid }
            storeName = value
        } else { storeName = options["SSOL"] == nil ? nil : "Решения GOPT" }
        let all = options["NODEFAULT"] == nil
        let showPredictions = all || options["TPREDICTION"] != nil
        let showSolution = all || options["TSOLUTION"] != nil
        let showProfile = all || options["GICECURVE"] != nil
        let solutionLimit = max(showSolution || showProfile ? reportLimit : 1, storeName == nil ? 1 : storageLimit)

        func numbers(_ key: String, default fallback: Double? = nil) throws -> [Double] {
            if options[key] == nil, let fallback { return Array(repeating: fallback, count: models.count) }
            guard let tokens = options[key], tokens.count == models.count else { throw invalid }
            let values = tokens.compactMap(\.number)
            guard values.count == models.count, values.allSatisfy(\.isFinite) else { throw invalid }
            return values
        }
        let goals: [ResponseOptimizer.Goal] = try numbers("GOAL").map { code in
            switch code {
            case 1: .minimize
            case 2: .target
            case 3: .maximize
            default: throw invalid
            }
        }
        let lower = try numbers("MINACCEPT"), target = try numbers("TARGET"), upper = try numbers("MAXACCEPT")
        let weights = try numbers("UTWEIGHT", default: 1), importance = try numbers("IMPORTANCE", default: 1)
        let criteria = try goals.indices.map { i in
            let model = models[i]
            let isClass = model.report.storedRandomForestClassification != nil || model.report.storedTreeNetClassification != nil
                || model.report.automaticClassificationModel != nil || model.selector.hasPrefix("binary_logistic_regression|")
            let criterion = ResponseOptimizer.Criterion(goal: goals[i], lower: lower[i], target: target[i], upper: upper[i],
                                                        weight: weights[i], importance: importance[i])
            guard criterion.valid, lower[i] <= target[i], target[i] <= upper[i],
                  !isClass || [lower[i], target[i], upper[i]].allSatisfy({ (0...1).contains($0) }) else { throw invalid }
            return criterion
        }
        let scorers = try models.map { model in try scorer(model, classes: classes[model.selector]) }
        let projection = try models.map { model in
            try model.columnIDs.map { id in
                guard let position = positions[id] else { throw invalid }
                return position
            }
        }
        let stored: StoredData?
        if let outputs = options["SDATA"], let inputs = options["PREDICTORS"] {
            stored = try batch(inputs: inputs, destinations: outputs, active: active, columns: columns, predictors: predictors,
                               responses: models.map(\.response.name), criteria: criteria, scorers: scorers, projection: projection,
                               cancellation: cancellation)
        } else { stored = nil }
        if let stored, !showProfile, storeName == nil, options["TSOLUTION"] == nil, outputNames.allSatisfy({ options[$0] == nil }) {
            var report = AnalysisRun(title: title, worksheet: active.name, worksheetID: active.id,
                                     worksheetRevision: active.dataRevision, inputs: columns.map(\.name), parameters: [], metrics: [])
            report.minitabTables = []
            report.minitabSourceColumns = stored.inputs
            report.minitabCommandLines = command.text.components(separatedBy: .newlines)
            return (report, nil, stored)
        }
        var unavailableMissing: [String] = []
        let factors = try columns.enumerated().map { index, column in
            guard let predictor = predictors[column.id] else { throw invalid }
            let hold = holds[index + 1]
            let bounds = try factor(column, predictor: predictor, hold: hold, models: models, cancellation: cancellation)
            guard hold == nil, requestedMissing.contains(index + 1) else { return bounds }
            let relevant = models.filter { $0.columnIDs.contains(column.id) }
            guard try relevant.allSatisfy({ try canHoldMissing(column, in: $0, cancellation: cancellation) }) else {
                if missingPredictors != nil { unavailableMissing.append(column.name) }
                return bounds
            }
            return .init(id: bounds.id, name: bounds.name, domain: bounds.domain, allowsMissing: true)
        }
        var lastSettings = Array<[Cell]?>(repeating: nil, count: models.count)
        var lastValues = Array(repeating: 0.0, count: models.count)
        let stopScore = options["STOPRULE"] != nil && options["MINDESIRE"] == nil ? Double.infinity : log(desire)
        let solutions = try ResponseOptimizer.optimizePredictive(criteria: criteria, factors: factors, limit: solutionLimit, seed: seed,
            generations: options["TIMEMINUTES"] == nil ? generations : Int.max,
            seconds: options["SEARCHES"] == nil ? minutes * 60 : nil, stopScore: stopScore,
            missingStrategy: missingStrategy, predict: { settings in
                for i in scorers.indices {
                    let values = projection[i].map { settings[$0] }
                    if lastSettings[i] != values {
                        lastValues[i] = try scorers[i].predict(values).value
                        lastSettings[i] = values
                    }
                }
                return lastValues
            }, cancellation: cancellation)
        guard let result = solutions.first else { throw invalid }
        func classify(_ solution: ResponseOptimizer.Evaluation) throws -> [Classification?] {
            try scorers.indices.map { i in
                try cancellation()
                return try scorers[i].predict(projection[i].map { solution.settings[$0] }).classification
            }
        }
        let classifications = try (showPredictions || showSolution || showProfile || storeName != nil) ? classify(result) : []
        var tables: [MinitabProjectTable] = []
        if all || options["TPARAMETER"] != nil {
            let rows: [[Cell]] = models.indices.map { i in
                [.text(models[i].response.name), .text(goals[i].rawValue), .number(lower[i]), .number(target[i]),
                 .number(upper[i]), .number(weights[i]), .number(importance[i])]
            }
            tables.append(.init(section: nil, title: "Параметры", headers: ["Отклик", "Цель", "Нижняя граница", "Целевое значение",
                                                                          "Верхняя граница", "Вес", "Важность"], rows: rows))
        }
        if all || options["THOLD"] != nil {
            let rows: [[Cell]] = columns.indices.compactMap { index in
                let values = holds[index + 1]
                let factor = factors[index]
                guard values != nil || factor.allowsMissing else { return nil }
                let display = factor.domain == .levels([.missing]) ? "Пропуск" : values?.map(\.value).joined(separator: ", ") ?? "—"
                let row: [Cell] = [.number(Double(index + 1)), .text(columns[index].name), .text(display)]
                return missingStrategy == nil ? row : row + [.text(factor.contains(.missing) ? "Да" : "Нет")]
            }
            if !rows.isEmpty {
                let headers = ["ID", "Предиктор", "Заданные значения"] + (missingStrategy == nil ? [] : ["Допускает пропуск"])
                tables.append(.init(section: nil, title: "Ограничения", headers: headers, rows: rows))
            }
        }
        if showPredictions {
            let hasClasses = classifications.contains { $0 != nil }
            var headers = ["Отклик", "Прогноз / вероятность цели", "Желательность"]
            if hasClasses { headers.append("Класс") }
            let rows: [[Cell]] = models.indices.map { i in
                let summary: [Cell] = [.text(models[i].response.name), .number(result.values[i]), .number(result.desirabilities[i])]
                return hasClasses ? summary + [classifications[i]?.predicted ?? .text("—")] : summary
            }
            tables.append(.init(section: nil, title: "Прогнозы", headers: headers, rows: rows))
            for (model, classification) in zip(models, classifications) {
                if let classification { tables.append(classification.table(for: model.response.name)) }
            }
        }
        var storedSheet: Worksheet?
        var solutionTable: MinitabProjectTable?
        if showSolution || showProfile || storeName != nil {
            var headers = solutionHeaders(models.map(\.response.name), classifications: classifications)
            let scores = PredictiveModelDiagram.averageImportance(models, details: PredictiveModelDiagram.modelDetails(models, in: workbook), on: sheet)
            let ranked = columns.indices.sorted { scores[columns[$0].id, default: -.infinity] > scores[columns[$1].id, default: -.infinity] }
            let reportedPredictors: [Int]
            switch predictorLimit {
            case -1: reportedPredictors = Array(ranked.indices)
            case 0: reportedPredictors = ranked.indices.filter { scores[columns[ranked[$0]].id] != 0 }
            default: reportedPredictors = Array(ranked.indices.prefix(predictorLimit))
            }
            let predictorOffset = headers.count
            headers += ranked.map { columns[$0].name }
            guard headers.count <= 2_048, solutions.count <= WorkbookReading.maxCells / headers.count else { throw invalid }
            let rows: [[Cell]] = try solutions.enumerated().map { index, solution in
                let classes = try index == 0 ? classifications : classify(solution)
                return solutionValues(solution, classifications: classes) + ranked.map { solution.settings[$0] }
            }
            if showSolution || showProfile {
                let visible = Array(0..<predictorOffset) + reportedPredictors.map { predictorOffset + $0 }
                let table = MinitabProjectTable(section: nil, title: "Решение", headers: visible.map { headers[$0] },
                                                rows: rows.prefix(reportLimit).map { row in visible.map { row[$0] } })
                if showSolution { tables.append(table) }
                if showProfile { solutionTable = table }
            }
            if let storeName {
                let existing = Set(workbook.sheets.map { $0.name.lowercased() })
                var name = storeName
                var index = 2
                while existing.contains(name.lowercased()) {
                    let suffix = " (\(index))"
                    name = String(storeName.prefix(31 - suffix.count)) + suffix
                    index += 1
                }
                let storedRows = rows.prefix(storageLimit)
                let storedColumns = headers.enumerated().map { index, header in
                    let cells = storedRows.map { $0[index] }
                    let kind: Column.Kind
                    if index >= predictorOffset {
                        kind = columns[ranked[index - predictorOffset]].kind
                    } else {
                        kind = cells.first?.number == nil ? .text : .numeric
                    }
                    return Column(id: "C\(index + 1)", name: header, kind: kind, values: cells, storedRowCount: storedRows.count)
                }
                storedSheet = Worksheet(id: 0, name: name, rowCount: storedRows.count, columns: storedColumns)
            }
        }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name), parameters: [], metrics: [])
        report.minitabTables = tables
        if !unavailableMissing.isEmpty {
            report.minitabOutputText = ["Поиск исключил пропуски для предикторов: " + unavailableMissing.joined(separator: ", ") + "."]
        }
        if showProfile {
            report.predictiveOptimization = Profile(selectors: selectors, classes: classes, criteria: criteria,
                                                     responses: models.map(\.response.name), factors: factors,
                                                     solutions: solutions.prefix(reportLimit).map(\.settings),
                                                     solutionTable: solutionTable)
        }
        report.minitabSourceColumns = columns.map(\.id) + models.map(\.response.id)
        report.minitabCommandLines = command.text.components(separatedBy: .newlines)
        return (report, storedSheet, stored)
    }

    private static func batch(inputs: [SessionSyntax.Token], destinations: [SessionSyntax.Token], active: Worksheet,
                              columns: [Column], predictors: [String: PredictiveModelDiagram.Predictor], responses: [String],
                              criteria: [ResponseOptimizer.Criterion], scorers: [Scorer], projection: [[Int]],
                              cancellation: () throws -> Void) throws -> StoredData {
        let error = SigmaError.invalid("Для SDATA укажите все входные столбцы одинаковой длины и отдельный столбец для каждого результата.")
        let sources = try SessionCommands.expandColumns(inputs).map { try SessionCommands.column($0, in: active) }
        let targets = try SessionCommands.expandColumns(destinations)
        let multiple = responses.count > 1
        var layout: [(name: String, kind: Column.Kind)] = multiple ? [("Совместная желательность", .numeric)] : []
        for (name, scorer) in zip(responses, scorers) {
            let kind: Column.Kind = scorer.levels.isEmpty || scorer.levels.first?.number != nil ? .numeric : .text
            layout += [("\(name) · Желательность", .numeric), ("\(name) · Прогноз", kind)]
            layout += scorer.levels.map { ("\(name) · P(\($0.text))", .numeric) }
        }
        guard sources.count == columns.count, let rows = sources.first?.dataRowCount, rows > 0,
              sources.allSatisfy({ $0.dataRowCount == rows }), zip(sources, columns).allSatisfy({ $0.kind == $1.kind }),
              targets.count == layout.count, rows <= WorkbookReading.maxCells / layout.count else { throw error }
        let total = criteria.reduce(0) { $0 + $1.importance }
        let weights = criteria.map { $0.importance / total }
        let levels = columns.map { predictors[$0.id]?.levels }
        var output = Array(repeating: [Cell](), count: layout.count)
        for row in 0..<rows {
            try cancellation()
            let settings = sources.map { row < $0.values.count ? $0.values[row] : .missing }
            for (index, value) in settings.enumerated() where value != .missing {
                guard value.number?.isFinite != false, levels[index]?.contains(value) != false else {
                    throw SigmaError.invalid("Проверьте уровень предиктора «\(columns[index].name)» в строке \(row + 1).")
                }
            }
            var combined: Double? = 0
            var values: [Cell] = multiple ? [.missing] : []
            for index in scorers.indices {
                try cancellation()
                let projected = projection[index].map { settings[$0] }
                let forecast: Forecast?
                if projected.contains(.missing) { forecast = try? scorers[index].predict(projected) }
                else { forecast = try scorers[index].predict(projected) }
                if let forecast, forecast.value.isFinite {
                    let criterion = criteria[index]
                    let log = criterion.logDesirability(criterion.satisfaction(forecast.value))
                    combined = combined.map { $0 + weights[index] * log }
                    values += [.number(exp(log)), forecast.classification?.predicted ?? .number(forecast.value)]
                    if let classification = forecast.classification { values += classification.probabilities.map(Cell.number) }
                } else {
                    combined = nil
                    values += Array(repeating: .missing, count: 2 + scorers[index].levels.count)
                }
            }
            if multiple, let combined { values[0] = .number(exp(combined)) }
            for index in output.indices { output[index].append(values[index]) }
        }
        return .init(inputs: sources.map(\.id), outputs: zip(layout, output).map { field, values in
            Column(id: "", name: field.name, kind: field.kind, values: values, storedRowCount: rows)
        }, destinations: targets)
    }

    private static func factor(_ column: Column, predictor: PredictiveModelDiagram.Predictor,
                               hold: [SessionSyntax.Token]?, models: [PredictiveModelDiagram.BoundModel],
                               cancellation: () throws -> Void) throws -> ResponseOptimizer.Factor {
        func error() -> SigmaError { .invalid("Проверьте ограничения предиктора «\(column.name)».") }
        if let hold, hold.count == 1, let token = hold.first,
           predictor.categorical ? token.quoted && token.value.isEmpty : !token.quoted && token.value == "*" {
            for model in models where model.columnIDs.contains(column.id) {
                guard try canHoldMissing(column, in: model, cancellation: cancellation) else {
                    throw SigmaError.invalid("Пропуск нельзя зафиксировать для предиктора «\(column.name)» в модели «\(model.response.name)».")
                }
            }
            return .init(id: column.id, name: column.name, domain: .levels([.missing]))
        }
        let domain: ResponseOptimizer.Factor.Domain
        if predictor.categorical {
            let levels = predictor.levels ?? Set(column.values.filter { $0 != .missing })
            let requested = try hold?.map { token -> Cell in
                if column.kind == .text { return .text(token.value) }
                guard let number = token.number, number.isFinite else { throw error() }
                return .number(number)
            } ?? levels.sorted(by: Cell.levelPrecedes)
            guard !requested.isEmpty, Set(requested).count == requested.count, Set(requested).isSubset(of: levels)
            else { throw error() }
            domain = .levels(requested)
        } else {
            var low = Double.infinity, high = -Double.infinity
            for (index, cell) in column.values.enumerated() {
                if index.isMultiple(of: 4_096) { try cancellation() }
                if let number = cell.number, number.isFinite {
                    low = min(low, number)
                    high = max(high, number)
                }
            }
            if let hold {
                let values = hold.compactMap(\.number)
                guard (1...2).contains(values.count), values.count == hold.count, let first = values.first,
                      let last = values.last, first >= low, last <= high else { throw error() }
                low = first
                high = last
            }
            guard low.isFinite, high.isFinite, low <= high, (high - low).isFinite else { throw error() }
            domain = .range(low, high)
        }
        return .init(id: column.id, name: column.name, domain: domain)
    }

    private static func canHoldMissing(_ column: Column, in model: PredictiveModelDiagram.BoundModel,
                                       cancellation: () throws -> Void) throws -> Bool {
        let run = model.report
        if let fitted = run.fittedMARS, let replacements = fitted.missingReplacements,
           let index = fitted.inputs.firstIndex(of: column.name) {
            return replacements[index] == .missing
        }
        if let forest = run.storedRandomForestRegression, let missing = forest.trainingMissing,
           let index = forest.inputs.firstIndex(where: { $0.name == column.name }) {
            return missing[index]
        }
        if let forest = run.storedRandomForestClassification, let missing = forest.trainingMissing,
           let index = forest.inputs.firstIndex(where: { $0.name == column.name }) {
            return missing[index]
        }
        guard run.fittedMARS != nil || run.nativeMARS != nil || run.storedTreeNetClassification != nil
                || run.storedTreeNetRegression != nil || run.storedRandomForestClassification != nil
                || run.storedRandomForestRegression != nil else { return false }
        let training = run.storedTreeNetRegression?.partialDependenceTraining ?? run.storedTreeNetClassification?.partialDependenceTraining
        for index in 0..<(training?.rows.count ?? model.response.values.count) {
            if index.isMultiple(of: 4_096) { try cancellation() }
            let row = training?.rows[index] ?? index
            if model.response.values.indices.contains(row), model.response.values[row] != .missing,
               !column.values.indices.contains(row) || column.values[row] == .missing { return true }
        }
        return false
    }

    private static func scorer(_ model: PredictiveModelDiagram.BoundModel, classes: [SessionSyntax.Token]?) throws -> Scorer {
        let report = model.report
        func classIndex(_ token: SessionSyntax.Token, in levels: [Cell]) -> Int? {
            levels.firstIndex { level in
                if case .text(let name) = level { return name == token.value }
                return token.number.map { level == .number($0) } ?? false
            }
        }
        func classification(_ fitted: any TreeClassificationScoring) throws -> Scorer {
            let defaultIndex = fitted.binary ? fitted.event : fitted.classes.indices.min {
                Cell.levelPrecedes(fitted.classes[$0], fitted.classes[$1])
            } ?? 0
            let selected = classes?.compactMap { classIndex($0, in: fitted.classes) } ?? [defaultIndex]
            guard !selected.isEmpty, Set(selected).count == selected.count, (classes?.count ?? selected.count) == selected.count,
                  !fitted.binary || selected.count == 1 else { throw invalid }
            let order = fitted.probabilityOrder
            let levels = order.map { fitted.classes[$0] }
            let optimized = Set(selected.map { fitted.classes[$0] })
            return .init(levels: levels, defaultClasses: optimized) { inputs in
                guard let prediction = try fitted.score(inputs.map { [$0] }, cancellation: {}).first,
                      prediction.probabilities.count == levels.count, fitted.classes.indices.contains(prediction.index),
                      prediction.probabilities.allSatisfy({ (0...1).contains($0) }) else { throw invalid }
                let total = selected.reduce(0) { $0 + prediction.probabilities[$1] }
                let details = Classification(predicted: fitted.classes[prediction.index], levels: levels,
                                             probabilities: order.map { prediction.probabilities[$0] }, optimized: optimized)
                return .init(value: min(1, total), classification: details)
            }
        }
        if let model = report.storedRandomForestClassification { return try classification(model) }
        if let model = report.storedTreeNetClassification { return try classification(model) }
        if report.automaticClassificationModel != nil { return try classification(AutomaticClassification.Forecast(report)) }
        if case .generalized(.binary(let fit))? = report.predictionFit,
           let generalized = report.generalizedFit {
            let levels: [Cell]
            if let event = fit.event {
                let alternatives = Set(model.response.values.filter { $0 != .missing && $0 != event })
                guard alternatives.count == 1, let nonEvent = alternatives.first else { throw invalid }
                levels = [event, nonEvent]
            } else {
                levels = [.text("Event"), .text("Non-event")]
            }
            let selected: Int
            if let classes {
                guard classes.count == 1, let token = classes.first, let index = classIndex(token, in: levels) else { throw invalid }
                selected = index
            } else { selected = 0 }
            let estimate = try generalized.estimateEvaluator(confidence: nil, interval: .twoSided)
            return .init(levels: levels, defaultClasses: [levels[selected]]) { inputs in
                let probability = try estimate(inputs).fit
                let probabilities = [probability, 1 - probability]
                let details = Classification(predicted: levels[probability >= 0.5 ? 0 : 1], levels: levels,
                                             probabilities: probabilities, optimized: [levels[selected]])
                return .init(value: probabilities[selected], classification: details)
            }
        }
        guard classes == nil else { throw invalid }
        if let model = report.storedTreeNetRegression ?? report.storedRandomForestRegression {
            return .init { inputs in
                guard let value = try model.predict(inputs.map { [$0] }, cancellation: {}).first?.number else { throw invalid }
                return .init(value: value)
            }
        }
        if let model = report.nativeMARS {
            return .init { inputs in
                guard let value = try model.predict(inputs) else { throw invalid }
                return .init(value: value)
            }
        }
        if let model = report.fittedMARS { return .init { .init(value: try model.predict($0)) } }
        if case .linear(let model, _)? = report.predictionFit {
            let evaluate = try model.responseEvaluator(center: false)
            return .init { .init(value: try evaluate($0)) }
        }
        throw invalid
    }
}
