import Foundation

public enum PredictionIntervalKind: Int, CaseIterable, Codable, Sendable {
    case lower = -1
    case twoSided = 0
    case upper = 1

    public var includesLower: Bool { self != .upper }
    public var includesUpper: Bool { self != .lower }

    public var title: String {
        switch self {
        case .lower: "Нижняя граница"
        case .twoSided: "Двусторонний"
        case .upper: "Верхняя граница"
        }
    }

    func criticalValue(_ confidence: Double) -> Double {
        let tail = (1 - confidence) / (self == .twoSided ? 2 : 1)
        return abs(Statistics.normalQuantile(tail))
    }
}

public struct GeneralizedPredictionBatch: Codable, Equatable, Sendable {
    public struct Estimate: Codable, Equatable, Sendable {
        public let fit: Double
        public let standardError: Double
        public let lower: Double?
        public let upper: Double?
        public var predictionLower: Double? = nil
        public var predictionUpper: Double? = nil
        var modelScale: RegressionPrediction? = nil
    }

    public enum Issue: String, Codable, Sendable {
        case missing = "Пропуск во входных данных"
        case unknownLevel = "Уровень отсутствует в модели"
        case outsideDomain = "Вне области прогноза"
    }

    public enum Row: Codable, Equatable, Sendable {
        case fitted(Estimate)
        case skipped(Issue)

        var estimate: Estimate? {
            guard case .fitted(let value) = self else { return nil }
            return value
        }
    }

    public enum Statistic: String, CaseIterable, Codable, Sendable {
        case fit = "Оценка"
        case standardError = "Стандартная ошибка"
        case confidence = "Границы доверительного интервала"
        case prediction = "Границы предиктивного интервала"
        case originalFit = "Оценка в исходной шкале"
        case originalConfidence = "Доверительный интервал в исходной шкале"
        case originalPrediction = "Предиктивный интервал в исходной шкале"
    }

    public let response: String
    public let fitLabel: String
    public let link: String
    public let confidence: Double
    public internal(set) var worksheetID: Int
    public internal(set) var worksheetRevision: UUID?
    public let inputs: [String]
    public let rows: [Row]
    public let constantInputs: [[Cell]]?
    let savedIntervalKind: PredictionIntervalKind?
    var predictionIntervals: Bool? = nil
    var responseTransformed: Bool? = nil
    public internal(set) var constantWeights: [Double]? = nil
    public var hasPredictionIntervals: Bool { predictionIntervals == true }
    public var isResponseTransformed: Bool { responseTransformed == true }
    public var displayStatistics: [Statistic] {
        if isResponseTransformed {
            return hasPredictionIntervals ? [.originalFit, .standardError, .originalConfidence, .originalPrediction]
                : [.fit, .confidence, .originalFit, .standardError, .originalConfidence]
        }
        return hasPredictionIntervals ? [.fit, .standardError, .confidence, .prediction] : [.fit, .standardError, .confidence]
    }
    public var intervalKind: PredictionIntervalKind { savedIntervalKind ?? .twoSided }
    public var title: String {
        if constantInputs != nil { return "Прогноз · \(response)" }
        return "Прогноз по столбцам · \(response)"
    }
    public var fittedCount: Int { rows.reduce(0) { $0 + ($1.estimate == nil ? 0 : 1) } }

    public func report(in sheet: Worksheet, model: AnalysisRun) -> AnalysisRun {
        var parameters = [link, "Доверие \(confidence.formatted(.percent))", model.title]
        if isResponseTransformed { parameters.append("Прогноз в исходной шкале, SE на шкале модели") }
        if intervalKind == .lower { parameters.append("Нижняя доверительная граница") }
        if intervalKind == .upper { parameters.append("Верхняя доверительная граница") }
        if model.worksheetID == worksheetID && model.worksheetRevision != worksheetRevision { parameters.append("Модель из прежней редакции данных") }
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: worksheetID, worksheetRevision: worksheetRevision,
            inputs: inputs, parameters: parameters, metrics: [], generalizedPrediction: self)
        if model.fixedBatchStabilityModel == true, let predictors = model.storedLinearRegression?.predictors {
            let settings = constantInputs == nil ? ["Строка листа"] : predictors.map(\.name)
            run.minitabTables = [stabilityTable(settings: settings)]
        }
        return run
    }

    func matchesStabilityTable(_ table: MinitabProjectTable) -> Bool {
        guard constantWeights == nil, table.title?.hasPrefix("Прогноз · ") == true,
              table.rows.count == rows.count, table.headers.count >= 7 else { return false }
        let settings = Array(table.headers.dropLast(7))
        let expected = stabilityTable(settings: settings)
        return table.headers == expected.headers && table.rows == expected.rows
    }

    private func stabilityTable(settings: [String]) -> MinitabProjectTable {
        let headers = settings + ["Прогноз", "SE", "Нижняя ДГ", "Верхняя ДГ", "Нижняя ПГ", "Верхняя ПГ", "Примечание"]
        let values = rows.enumerated().map { index, row -> [Cell] in
            let inputs = constantInputs?[index] ?? [.number(Double(index + 1))]
            switch row {
            case .fitted(let estimate):
                let bounds = [estimate.lower, estimate.upper, estimate.predictionLower, estimate.predictionUpper]
                return inputs + [.number(estimate.fit), .number(estimate.standardError)]
                    + bounds.map { $0.map(Cell.number) ?? .missing } + [.missing]
            case .skipped(let issue):
                return inputs + Array(repeating: .missing, count: 6) + [.text(issue.rawValue)]
            }
        }
        return MinitabProjectTable(section: nil, title: "Прогноз · " + confidence.formatted(.percent),
                                   headers: headers, rows: values)
    }

    func columns(for statistics: Set<Statistic>, usedNames: Set<String>, includeMissingSide: Bool = false) -> [Column] {
        var names = usedNames
        var columns: [Column] = []
        func add(_ base: String, _ value: (Estimate) -> Double?) {
            var name = base
            var index = 1
            while !names.insert(name).inserted {
                name = "\(base)_\(index)"
                index += 1
            }
            columns.append(Column(id: "C\(columns.count + 1)", name: name, kind: .numeric, values: rows.map {
                $0.estimate.flatMap(value).map(Cell.number) ?? .missing
            }, storedRowCount: rows.count))
        }
        func addLimits(_ base: String, lower: (Estimate) -> Double?, upper: (Estimate) -> Double?) {
            if intervalKind.includesLower { add(base, lower) }
            else if includeMissingSide { add(base) { _ in nil } }
            if intervalKind.includesUpper { add(base, upper) }
            else if includeMissingSide { add(base) { _ in nil } }
        }
        if statistics.contains(.fit) { add("PFITS") { $0.modelScale?.value ?? $0.fit } }
        if statistics.contains(.standardError) { add("PSEFITS") { $0.standardError } }
        if statistics.contains(.confidence) { addLimits("CLIM", lower: { $0.modelScale?.meanLower ?? $0.lower },
                                                       upper: { $0.modelScale?.meanUpper ?? $0.upper }) }
        if statistics.contains(.prediction) && hasPredictionIntervals {
            addLimits("PLIM", lower: { $0.modelScale?.predictionLower ?? $0.predictionLower },
                      upper: { $0.modelScale?.predictionUpper ?? $0.predictionUpper })
        }
        if statistics.contains(.originalFit) && isResponseTransformed { add("BPFITS") { $0.fit } }
        if statistics.contains(.originalConfidence) && isResponseTransformed {
            addLimits("BCLIM", lower: { $0.lower }, upper: { $0.upper })
        }
        if statistics.contains(.originalPrediction) && isResponseTransformed && hasPredictionIntervals {
            addLimits("BPLIM", lower: { $0.predictionLower }, upper: { $0.predictionUpper })
        }
        return columns
    }
}

extension GeneralizedPredictionBatch: TabularReport {
    func validate() throws {
        let weightCount = constantWeights == nil ? 0 : 1
        let width = inputs.count - (rows.count == 1 ? weightCount : 0)
        guard confidence > 0, confidence < 1, !rows.isEmpty,
              rows.count <= WorkbookReading.maxCells / (fields.count + 2),
              constantWeights.map({ weights in
                  constantInputs != nil && weights.count == rows.count && weights.allSatisfy { $0.isFinite && $0 > 0 }
              }) ?? true,
              constantInputs.map({ values in
                  width >= 0 && width + weightCount < 2_048 && values.count == rows.count
                      && values.count <= WorkbookReading.maxCells / (width + weightCount + 1)
                      && values.allSatisfy { $0.count == width }
              }) ?? true,
              rows.allSatisfy({ row in
                  guard let value = row.estimate else { return true }
                  return value.standardError >= 0 && (value.modelScale != nil) == isResponseTransformed
                      && (intervalKind.includesLower || (value.lower == nil && value.predictionLower == nil))
                      && (intervalKind.includesUpper || (value.upper == nil && value.predictionUpper == nil))
                      && (hasPredictionIntervals || (value.predictionLower == nil && value.predictionUpper == nil))
              }) else { throw WorkbookReading.archiveError }
    }

    private var fields: [(String, (Estimate) -> Double?)] {
        var result: [(String, (Estimate) -> Double?)] = [
            (fitLabel, { $0.fit }), (isResponseTransformed ? "SE на шкале модели" : "SE", { $0.standardError })
        ]
        if intervalKind.includesLower { result.append(("Нижняя ДГ", { $0.lower })) }
        if intervalKind.includesUpper { result.append(("Верхняя ДГ", { $0.upper })) }
        if hasPredictionIntervals {
            if intervalKind.includesLower { result.append(("Нижняя ПГ", { $0.predictionLower })) }
            if intervalKind.includesUpper { result.append(("Верхняя ПГ", { $0.predictionUpper })) }
        }
        return result
    }

    var exportTables: [MinitabProjectTable] {
        let stats = fields
        let values = rows.enumerated().map { index, row -> [Cell] in
            var cells = [Cell.number(Double(index + 1))]
            cells += stats.map { row.estimate.flatMap($0.1).map(Cell.number) ?? .missing }
            if case .skipped(let issue) = row { cells.append(.text(issue.rawValue)) }
            else { cells.append(.missing) }
            return cells
        }
        var tables = [MinitabProjectTable(section: nil, title: title,
                                         headers: ["Строка"] + stats.map(\.0) + ["Состояние"], rows: values)]
        if let constantInputs, constantInputs.count > 1 {
            let headers = ["Строка"] + inputs + (constantWeights == nil ? [] : ["Вес"])
            let settings = constantInputs.enumerated().map { index, inputs -> [Cell] in
                var row = [Cell.number(Double(index + 1))] + inputs
                if let constantWeights { row.append(.number(constantWeights[index])) }
                return row
            }
            tables.append(MinitabProjectTable(section: nil, title: "Введённые условия", headers: headers, rows: settings))
        }
        return tables
    }
}

extension RegressionPredictor {
    public func acceptsPredictionColumn(_ column: Column) -> Bool {
        column.kind == predictionColumnKind
    }

    var predictionColumnKind: Column.Kind {
        if let factorLevel = levels.first, case .text = factorLevel { return .text }
        return .numeric
    }
}

extension StoredGeneralizedModel.Fit {
    public var predictors: [RegressionPredictor] {
        switch self {
        case .binary(let model): model.predictors
        case .poisson(let model): model.predictors
        }
    }

    public var confidence: Double {
        switch self {
        case .binary(let model): model.confidence
        case .poisson(let model): model.confidence
        }
    }

    public var intervalKind: PredictionIntervalKind {
        switch self {
        case .binary(let model): model.intervalKind
        case .poisson(let model): model.intervalKind
        }
    }

    public func estimate(_ values: [Cell], confidence: Double? = nil, interval: PredictionIntervalKind? = nil) throws
        -> GeneralizedPredictionBatch.Estimate {
        guard values.count == predictors.count else { throw SigmaError.invalid("Укажите значение каждого предиктора.") }
        return try estimateEvaluator(confidence: confidence, interval: interval ?? intervalKind)(values)
    }

    func estimateEvaluator(confidence: Double?, interval: PredictionIntervalKind, center: Bool = false) throws
        -> ([Cell]) throws -> GeneralizedPredictionBatch.Estimate {
        switch self {
        case .binary(let model):
            let evaluate = try model.predictionEvaluator(confidence: confidence, interval: interval, center: center)
            return { values in
                let p = try evaluate(values)
                return .init(fit: p.probability, standardError: p.standardError,
                             lower: interval.includesLower ? p.interval.lower : nil,
                             upper: interval.includesUpper ? p.interval.upper : nil)
            }
        case .poisson(let model):
            let evaluate = try model.predictionEvaluator(confidence: confidence, interval: interval)
            return { values in
                let p = try evaluate(values)
                return .init(fit: p.count, standardError: p.standardError,
                             lower: interval.includesLower ? p.lower : nil,
                             upper: interval.includesUpper ? p.upper : nil)
            }
        }
    }

    var responseIdentity: (id: String?, name: String) {
        switch self {
        case .binary(let model): (model.responseColumnID, model.response)
        case .poisson(let model): (model.responseColumnID, model.response)
        }
    }

    public func predict(in sheet: Worksheet, columns ids: [String], confidence: Double? = nil,
                        interval: PredictionIntervalKind? = nil, cancellation: () throws -> Void = {}) throws -> GeneralizedPredictionBatch {
        try PredictionFit.generalized(self).predict(in: sheet, columns: ids, confidence: confidence,
                                                    interval: interval, cancellation: cancellation)
    }

    func predict(in sheet: Worksheet, scenarios: [[Cell]], confidence: Double?, interval: PredictionIntervalKind? = nil,
                 cancellation: () throws -> Void = {}) throws -> GeneralizedPredictionBatch {
        try PredictionFit.generalized(self).predict(in: sheet, scenarios: scenarios, confidence: confidence,
                                                    interval: interval, cancellation: cancellation)
    }
}

public enum PredictionFit: Codable, Equatable, Sendable {
    case generalized(StoredGeneralizedModel.Fit)
    case linear(LinearRegressionModel, errorDF: Int?)

    public var predictors: [RegressionPredictor] {
        switch self {
        case .linear(let model, _): model.predictors
        case .generalized(let model): model.predictors
        }
    }

    public var confidence: Double {
        switch self {
        case .linear(let model, _): model.confidence
        case .generalized(let model): model.confidence
        }
    }

    public var intervalKind: PredictionIntervalKind {
        switch self {
        case .linear(let model, _): model.intervalKind
        case .generalized(let model): model.intervalKind
        }
    }

    var hasPredictionIntervals: Bool {
        if case .linear(let model, _) = self { return model.variabilityCountsColumnID == nil }
        return false
    }

    var hasResponseTransform: Bool {
        if case .linear(let model, _) = self { return model.responsePower != nil }
        return false
    }

    public var responseIdentity: (id: String?, name: String) {
        switch self {
        case .linear(let model, _): (model.responseColumnID, model.response)
        case .generalized(let model): model.responseIdentity
        }
    }

    public func predict(in sheet: Worksheet, columns ids: [String], weightColumn: String? = nil,
                        confidence: Double? = nil, interval: PredictionIntervalKind? = nil,
                        cancellation: () throws -> Void = {}) throws -> GeneralizedPredictionBatch {
        try predict(in: sheet, columnIDs: ids.map(Optional.some), defaults: [:], weightColumn: weightColumn,
                    confidence: confidence, interval: interval, cancellation: cancellation)
    }

    func predict(in sheet: Worksheet, columnIDs: [String?], defaults: [String: Double], weightColumn: String?,
                 confidence: Double?, interval: PredictionIntervalKind?, cancellation: () throws -> Void) throws -> GeneralizedPredictionBatch {
        let predictors = self.predictors
        let selected = columnIDs.map { id in id.flatMap { value in sheet.columns.first { $0.id == value } } }
        guard columnIDs.count == predictors.count,
              predictors.indices.allSatisfy({ index in
                  if let column = selected[index] { return predictors[index].acceptsPredictionColumn(column) }
                  return columnIDs[index] == nil && defaults[predictors[index].id] != nil
              }) else {
            throw SigmaError.invalid("Сопоставьте каждому предиктору столбец подходящего типа.")
        }
        let count = selected.compactMap { $0?.dataRowCount }.max() ?? 0
        guard count > 0, count <= sheet.rowCount, count <= WorkbookReading.maxCells,
              selected.compactMap({ $0 }).allSatisfy({ $0.values.count >= count }) else {
            throw SigmaError.invalid("Столбцы должны содержать строки для прогноза в пределах размера листа.")
        }
        let fixed = predictors.map { defaults[$0.id].map(Cell.number) }
        var weights: [Cell]?
        var inputs = predictors.indices.map { index in
            let name = predictors[index].name
            if let column = selected[index] { return "\(name) ← \(column.id) \(column.name)" }
            return "\(name) = \(fixed[index]?.text ?? "")"
        }
        if let weightColumn {
            guard hasPredictionIntervals, let source = sheet.columns.first(where: { $0.id == weightColumn }),
                  source.kind == .numeric, source.dataRowCount == count, source.values.count >= count else {
                throw SigmaError.invalid("Для весов укажите числовой столбец с одной строкой на прогноз.")
            }
            weights = source.values
            inputs.append("Вес ← \(source.id) \(source.name)")
        }
        return try predict(in: sheet, count: count, inputs: inputs, constantInputs: nil, weights: weights,
                           confidence: confidence, interval: interval ?? intervalKind, cancellation: cancellation,
                           settings: { row in selected.indices.map { selected[$0]?.values[row] ?? fixed[$0] ?? .missing } })
    }

    public func predict(in sheet: Worksheet, scenarios: [[Cell]], weights: [Double] = [], confidence: Double?,
                 interval: PredictionIntervalKind? = nil, cancellation: () throws -> Void = {}) throws -> GeneralizedPredictionBatch {
        let types = predictors.map(\.predictionColumnKind)
        guard !scenarios.isEmpty, scenarios.count <= WorkbookReading.maxCells, scenarios.allSatisfy({ values in
            values.count == types.count && zip(types, values).allSatisfy { kind, value in
                switch value {
                case .text: kind == .text
                case .number(let number): kind == .numeric && number.isFinite
                case .missing: false
                }
            }
        }) else {
            throw SigmaError.invalid("Укажите для каждого предиктора сценария значение подходящего типа.")
        }
        guard weights.isEmpty || (hasPredictionIntervals && weights.count == scenarios.count
                                  && weights.allSatisfy({ $0.isFinite && $0 > 0 })) else {
            throw SigmaError.invalid("Для каждого сценария нужен один положительный вес.")
        }
        var inputs = scenarios.count == 1
            ? zip(predictors, scenarios[0]).map { "\($0.name) = \($1.text)" }
            : predictors.map(\.name)
        if scenarios.count == 1, let weight = weights.first { inputs.append("Вес = \(Cell.number(weight).text)") }
        return try predict(in: sheet, count: scenarios.count, inputs: inputs, constantInputs: scenarios,
                           weights: weights.isEmpty ? nil : weights.map(Cell.number), confidence: confidence,
                           interval: interval ?? intervalKind, cancellation: cancellation, settings: { scenarios[$0] })
    }

    private func predict(in sheet: Worksheet, count: Int, inputs: [String], constantInputs: [[Cell]]?, weights: [Cell]?,
                         confidence level: Double?, interval: PredictionIntervalKind,
                         cancellation: () throws -> Void, settings: (Int) -> [Cell]) throws -> GeneralizedPredictionBatch {
        let label: String, link: String
        let evaluated: ([Cell], Double) throws -> GeneralizedPredictionBatch.Estimate
        switch self {
        case .linear(let model, let errorDF):
            let variability = model.variabilityCountsColumnID != nil
            label = variability ? "Оценка стандартного отклонения" : "Ожидаемый отклик"
            link = variability ? "Модель вариации · натуральный логарифм" : "Линейная модель"
            evaluated = try model.batchPredictionEvaluator(confidence: level ?? confidence, interval: interval, errorDF: errorDF)
        case .generalized(let fit):
            switch fit {
            case .binary(let model):
                label = "Вероятность события"
                link = model.link.rawValue
            case .poisson(let model):
                label = "Ожидаемое число событий"
                link = model.link.rawValue
            }
            let evaluator = try fit.estimateEvaluator(confidence: level, interval: interval)
            evaluated = { values, _ in try evaluator(values) }
        }
        let levels = predictors.map { Set($0.levels) }
        let rows: [GeneralizedPredictionBatch.Row] = try (0..<count).map { row in
            try cancellation()
            let values = settings(row)
            let inputs = zip(levels, values)
            let weight = weights?[row] ?? .number(1)
            if weight == .missing || inputs.contains(where: { allowed, value in
                value == .missing || ((value == .text("") || value == .text(" ")) && !allowed.contains(value))
            }) { return .skipped(.missing) }
            if inputs.contains(where: { !$0.isEmpty && !$0.contains($1) }) { return .skipped(.unknownLevel) }
            guard let number = weight.number, number.isFinite, number > 0 else { return .skipped(.outsideDomain) }
            do { return .fitted(try evaluated(values, number)) }
            catch is SigmaError { return .skipped(.outsideDomain) }
        }
        return GeneralizedPredictionBatch(response: responseIdentity.name, fitLabel: label, link: link, confidence: level ?? confidence,
            worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: inputs, rows: rows, constantInputs: constantInputs,
            savedIntervalKind: interval == .twoSided ? nil : interval, predictionIntervals: hasPredictionIntervals ? true : nil,
            responseTransformed: hasResponseTransform ? true : nil,
            constantWeights: constantInputs == nil ? nil : weights?.compactMap(\.number))
    }
}

extension AnalysisRun {
    public var predictionFit: PredictionFit? {
        if let model = storedLinearRegression ?? storedResponseSurface ?? regression?.model ?? factorialPredictionModel {
            let errorDF = regression?.errorDF ?? factorialAnalysis?.fit.errorDF ?? metrics.first { $0.name == "Остаточные степени свободы" }
                .flatMap { Int(exactly: $0.value) }
            return .linear(model, errorDF: errorDF ?? model.comparisonErrorDF)
        }
        return generalizedFit.map(PredictionFit.generalized)
    }
}

extension Workbook {
    public mutating func storeGeneralizedPredictions(_ batch: GeneralizedPredictionBatch,
                                                      statistics: Set<GeneralizedPredictionBatch.Statistic>) throws {
        guard let index = sheets.firstIndex(where: { $0.id == batch.worksheetID }),
              sheets[index].dataRevision == batch.worksheetRevision else {
            throw SigmaError.invalid("Данные листа изменились после прогноза. Выполните расчёт ещё раз.")
        }
        let original = sheets[index]
        guard !batch.rows.isEmpty, !statistics.isEmpty, statistics.isSubset(of: Set(batch.displayStatistics)) else {
            throw SigmaError.invalid("Для записи выберите хотя бы один показатель рассчитанного прогноза.")
        }
        var updated = original
        try updated.storeNumericColumns(batch.columns(for: statistics, usedNames: Set(original.columns.map(\.name))))
        try replaceSheet(updated, preservingRevisionWhenAppending: true)
    }
}
