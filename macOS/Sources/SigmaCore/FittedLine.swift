import Foundation

public enum FittedLine {
    public static let title = "Линия регрессии"

    struct Archive: Codable {
        enum Key: String, CodingKey { case snapshot = "CraftSigmaTab.FittedLine.v1" }

        let result: Result
        let historical: Bool

        func encodedText() throws -> String {
            try result.validate()
            let data = try JSONEncoder().encode(self)
            guard data.count <= WorkbookReading.maxFile else { throw Statistics.rangeError }
            return String(decoding: data, as: UTF8.self)
        }

        static func decode(_ text: String) throws -> Self {
            guard text.utf8.count <= WorkbookReading.maxFile else { throw WorkbookReading.archiveError }
            let archive = try JSONDecoder().decode(Self.self, from: Data(text.utf8))
            try archive.result.validate()
            return archive
        }
    }

    public enum Degree: Int, CaseIterable, Codable, Sendable {
        case linear = 1, quadratic, cubic

        public var title: String {
            switch self {
            case .linear: "Линейная"
            case .quadratic: "Квадратичная"
            case .cubic: "Кубическая"
            }
        }
    }

    public enum Residual: Int, CaseIterable, Codable, Sendable {
        case raw = 1, standardized, deleted

        public var title: String {
            switch self {
            case .raw: "Обычные остатки"
            case .standardized: "Стандартизованные остатки"
            case .deleted: "Удалённые стьюдентизированные остатки"
            }
        }
    }

    public enum Diagnostic: String, CaseIterable, Codable, Sendable {
        case histogram = "GHISTOGRAM", normal = "GNORMAL", fits = "GFITS", order = "GORDER"

        public var title: String {
            switch self {
            case .histogram: "Гистограмма остатков"
            case .normal: "Нормальный вероятностный график"
            case .fits: "Остатки и прогнозы"
            case .order: "Остатки по порядку"
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var degree = Degree.linear
        public var logX = false
        public var logY = false
        public var logXScale = false
        public var logYScale = false
        public var showConfidence = false
        public var showPrediction = false
        public var confidence = 0.95
        public var residual = Residual.raw
        public var diagnostics = Set<Diagnostic>()
        public var fourPack = false
        public var graphTitle: String?
        public var windowTitle: String?

        public init() {}
    }

    public struct Point: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let x: Double
        public let y: Double
    }

    public struct CurvePoint: Codable, Equatable, Identifiable, Sendable {
        public let x: Double
        public let prediction: RegressionPrediction
        public var id: Double { x }
    }

    public struct Panel: Codable, Equatable, Sendable {
        public let title: String
        public let xLabel: String
        public let points: [Point]
        public let histogram: [HistogramBin]?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let response: String
        public let predictor: String
        public let observed: [Point]
        public let curve: [CurvePoint]
        public let coefficients: [Double]
        public let fit: LinearRegressionResult
        public let sequential: [RegressionANOVARow]
        public let panels: [Panel]

        public var graphTitle: String { options.graphTitle ?? "\(response) и \(predictor)" }
        public var equation: String {
            let x = options.logX ? "log₁₀(\(predictor))" : predictor
            let y = options.logY ? "log₁₀(\(response))" : response
            let units = ["", " \(x)", " \(x)²", " \(x)³"]
            let rhs = zip(coefficients.indices, coefficients).map { index, value in
                let magnitude = Cell.number(abs(value)).text
                if index == 0 { return (value < 0 ? "−" : "") + magnitude }
                return (value < 0 ? " − " : " + ") + magnitude + units[index]
            }.joined()
            return "\(y) = \(rhs)"
        }

        var reportParameters: [String] { [options.degree.title, "Доверие \(options.confidence.formatted(.percent))"] }
        var reportMetrics: [AnalysisMetric] {
            [AnalysisMetric("Использовано строк", Double(fit.observations.count)),
             AnalysisMetric("Пропущено строк", Double(fit.missing))]
        }

        func validate() throws {
            let count = observed.count
            let terms = options.degree.rawValue + 1
            guard (terms + 1...WorkbookReading.maxCells).contains(count),
                  (0...(WorkbookReading.maxCells - count)).contains(fit.missing),
                  options.confidence > 0, options.confidence < 1,
                  coefficients.count == terms, fit.coefficients.count == terms, fit.errorDF == count - terms,
                  sequential.count == terms - 1, curve.count == 121,
                  zip(observed, observed.dropFirst()).allSatisfy({ $0.id < $1.id }),
                  observed.first.map({ $0.id >= 1 }) == true,
                  observed.last.map({ $0.id <= count + fit.missing }) == true,
                  fit.observations.count == count,
                  zip(observed, fit.observations).allSatisfy({ $0.id == $1.row }),
                  zip(curve, curve.dropFirst()).allSatisfy({ $0.x <= $1.x }),
                  observed.allSatisfy({ (!options.logX || $0.x > 0) && (!options.logY || $0.y > 0) }),
                  curve.allSatisfy({ point in
                      let y = point.prediction
                      return (!options.logX || point.x > 0) && (!options.logY || y.predictionLower > 0)
                          && y.predictionLower <= y.meanLower && y.meanLower <= y.value
                          && y.value <= y.meanUpper && y.meanUpper <= y.predictionUpper
                  }),
                  panels.allSatisfy({ panel in
                      panel.points.count <= count && (panel.histogram?.count ?? 0) <= WorkbookReading.maxCells
                  }) else { throw SigmaError.invalid("Сохранённая линия регрессии повреждена.") }
        }

        public func report(in sheet: Worksheet, sourceColumns: [String]? = nil) -> AnalysisRun {
            func row(_ item: RegressionANOVARow) -> [Cell] {
                [.text(item.source), .number(Double(item.df)), .number(item.sumSquares),
                 item.meanSquare.map(Cell.number) ?? .missing, item.f.map(Cell.number) ?? .missing,
                 item.p.map(Cell.number) ?? .missing]
            }
            let headers = ["Источник", "DF", "Сумма квадратов", "Средний квадрат", "F", "p"]
            let traditional = fit.anova.enumerated().filter { $0.offset == 0 || $0.offset > options.degree.rawValue }.map { row($0.element) }
            let tables = [
                MinitabProjectTable(section: nil, title: "Уравнение регрессии", headers: ["Модель"], rows: [[.text(equation)]]),
                MinitabProjectTable(section: nil, title: "Сводка модели", headers: ["S", "R², %", "Скорр. R², %"],
                                    rows: [[.number(fit.s), .number(100 * fit.rSquared), .number(100 * max(0, fit.adjustedRSquared))]]),
                MinitabProjectTable(section: nil, title: "Дисперсионный анализ", headers: headers, rows: traditional),
                MinitabProjectTable(section: nil, title: "Последовательный дисперсионный анализ", headers: headers, rows: sequential.map(row))
            ]
            var result = AnalysisRun(title: options.windowTitle ?? FittedLine.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [response, predictor],
                                     parameters: reportParameters, metrics: reportMetrics)
            result.fittedLine = self
            result.minitabSourceColumns = sourceColumns
            result.minitabTables = tables
            return result
        }
    }

    static func backTransform(_ value: Double, logarithm: Bool) throws -> Double {
        let output = logarithm ? pow(10, value) : value
        guard output.isFinite, !logarithm || output > 0 else { throw Statistics.rangeError }
        return output
    }

    public static func fit(response: Column, predictor: Column, options: Options = Options(), residualVariables: [Column] = [],
                           cancellation: () throws -> Void = {}) throws -> Result {
        let count = response.values.count
        guard response.kind != .text, predictor.kind != .text, predictor.id != response.id,
              predictor.values.count == count, residualVariables.allSatisfy({ $0.kind != .text && $0.values.count == count }) else {
            throw SigmaError.invalid("Укажите числовой отклик, другой числовой предиктор и столбцы одинаковой длины.")
        }
        func transform(_ value: Double, logarithm: Bool) throws -> Double {
            guard value.isFinite, !logarithm || value > 0 else {
                throw SigmaError.invalid("Для log₁₀ нужны положительные конечные значения.")
            }
            return logarithm ? log10(value) : value
        }
        var observed: [Point] = []
        var x = Array(repeating: Cell.missing, count: count), y = x
        var low = Double.infinity, high = -Double.infinity
        for i in 0..<count {
            if i.isMultiple(of: 2048) { try cancellation() }
            guard let xRaw = predictor.values[i].number, let yRaw = response.values[i].number else { continue }
            let value = try transform(xRaw, logarithm: options.logX)
            low = min(low, value)
            high = max(high, value)
            x[i] = .number(value)
            y[i] = .number(try transform(yRaw, logarithm: options.logY))
            observed.append(Point(id: i + 1, x: xRaw, y: yRaw))
        }
        guard let coding = LinearRegressionModel.InputCoding(low: low, high: high) else {
            throw SigmaError.invalid("Значения предиктора на полных строках должны различаться.")
        }
        var codedX = predictor, transformedY = response
        codedX.kind = .numeric
        codedX.values = try x.map { $0 == .missing ? .missing : try coding.encode($0) }
        transformedY.kind = .numeric
        transformedY.values = y
        let terms = (1...options.degree.rawValue).map { RegressionTerm(Array(repeating: predictor.id, count: $0)) }
        let fit = try LinearRegression.fit(response: transformedY, predictors: [codedX], confidence: options.confidence,
                                           explicitTerms: terms, sequentialSS: true, cancellation: cancellation)
        let scaled = fit.coefficients.map(\.estimate)
        var coefficients = [scaled.last!]
        for estimate in scaled.dropLast().reversed() {
            var expanded = Array(repeating: 0.0, count: coefficients.count + 1)
            expanded[0] = estimate
            for i in coefficients.indices {
                let slope = coefficients[i] / coding.halfSpan
                expanded[i] -= slope * coding.midpoint
                expanded[i + 1] += slope
            }
            coefficients = expanded
        }
        guard coefficients.allSatisfy(\.isFinite) else { throw Statistics.rangeError }

        let curve = try (0...120).map { index -> CurvePoint in
            let value = -1 + Double(index) / 60
            let rawX = try backTransform(coding.midpoint + value * coding.halfSpan, logarithm: options.logX)
            let fit = try fit.model.predict([.number(value)])
            func original(_ value: Double) throws -> Double { try backTransform(value, logarithm: options.logY) }
            return try CurvePoint(x: rawX, prediction: RegressionPrediction(value: original(fit.value), standardError: fit.standardError,
                                      meanLower: original(fit.meanLower), meanUpper: original(fit.meanUpper),
                                      predictionLower: original(fit.predictionLower), predictionUpper: original(fit.predictionUpper)))
        }
        let termRows = Array(fit.anova.prefix(1 + options.degree.rawValue).dropFirst())
        let sequential = try termRows.indices.map { index in
            let remainder = termRows.dropFirst(index + 1).reduce(fit.s * fit.s * Double(fit.errorDF)) { $0 + $1.sumSquares }
            let df = fit.errorDF + termRows.count - index - 1
            let numerator = termRows[index].sumSquares
            let statistic = remainder > 0 ? numerator / (remainder / Double(df)) : nil
            let p = try statistic.map { try Statistics.fSurvival($0, numeratorDF: 1, denominatorDF: Double(df)) }
            return RegressionANOVARow(source: Degree(rawValue: index + 1)?.title ?? "", df: 1, sumSquares: numerator,
                                      meanSquare: numerator, f: statistic.flatMap { $0.isFinite ? $0 : nil }, p: p)
        }

        let active = options.fourPack ? Set(Diagnostic.allCases) : options.diagnostics
        var panels: [Panel] = []
        if !active.isEmpty || !residualVariables.isEmpty {
            let residuals = fit.observations.compactMap { item -> (observation: RegressionObservation, residual: Double)? in
                let value: Double?
                switch options.residual {
                case .raw: value = item.residual
                case .standardized: value = item.standardizedResidual
                case .deleted:
                    value = item.standardizedResidual.flatMap { residual in
                        let remaining = Double(fit.errorDF) - residual * residual
                        return fit.errorDF > 1 && remaining > 0
                            ? residual * sqrt(Double(fit.errorDF - 1) / remaining) : nil
                    }
                }
                return value.flatMap { $0.isFinite ? (item, $0) : nil }
            }
            if !residuals.isEmpty {
                for panel in Diagnostic.allCases where active.contains(panel) {
                    switch panel {
                    case .histogram:
                        let bins = try Statistics.histogram(residuals.map { Optional($0.residual) })
                        panels.append(Panel(title: panel.title, xLabel: "Остаток", points: [], histogram: bins))
                    case .normal:
                        let ordered = residuals.sorted { $0.residual < $1.residual }
                        let points = ordered.enumerated().map { index, item in
                            let x = Statistics.normalQuantile((Double(index + 1) - 0.3) / (Double(ordered.count) + 0.4))
                            return Point(id: item.observation.row, x: x, y: item.residual)
                        }
                        panels.append(Panel(title: panel.title, xLabel: "Нормальный квантиль", points: points, histogram: nil))
                    case .fits, .order:
                        let points = residuals.map { item in
                            Point(id: item.observation.row, x: panel == .fits ? item.observation.fitted : Double(item.observation.row), y: item.residual)
                        }
                        panels.append(Panel(title: panel.title, xLabel: panel == .fits ? "Прогноз" : "Строка", points: points, histogram: nil))
                    }
                }
                for variable in residualVariables {
                    let points = residuals.compactMap { item -> Point? in
                        let row = item.observation.row
                        guard let value = variable.values[row - 1].number, value.isFinite else { return nil }
                        return Point(id: row, x: value, y: item.residual)
                    }
                    if !points.isEmpty {
                        panels.append(Panel(title: "Остатки и \(variable.name)", xLabel: variable.name, points: points, histogram: nil))
                    }
                }
            }
        }
        return Result(options: options, response: response.name, predictor: predictor.name,
                      observed: observed, curve: curve, coefficients: coefficients, fit: fit, sequential: sequential, panels: panels)
    }
}
