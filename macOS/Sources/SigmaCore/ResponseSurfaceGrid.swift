import Foundation

extension ResponseSurfaceGrid: TabularReport {
    var exportTables: [MinitabProjectTable] {
        let last = Double(values.count - 1)
        let coordinates = values.indices.map { Double($0) / last }
        var rows: [[Cell]] = []
        for (row, line) in values.enumerated() {
            let vertical = y.at(coordinates[row])
            for (column, value) in line.enumerated() {
                rows.append([.number(x.at(coordinates[column])), .number(vertical), value.map(Cell.number) ?? .missing])
            }
        }
        var tables: [MinitabProjectTable] = []
        if !fixed.isEmpty {
            tables.append(.init(section: response, title: "Фиксированные факторы", headers: ["Фактор и значение"],
                                rows: fixed.map { [.text($0)] }))
        }
        tables.append(.init(section: response, title: "Координаты поверхности", headers: [x.name, y.name, response], rows: rows))
        return tables
    }
}

public struct ResponseSurfaceGrid: Codable, Equatable, Sendable {
    public struct Axis: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let lower: Double
        public let upper: Double

        public init(id: String, name: String, lower: Double, upper: Double) {
            self.id = id
            self.name = name
            self.lower = lower
            self.upper = upper
        }

        public func at(_ fraction: Double) -> Double {
            lower * (1 - fraction) + upper * fraction
        }

        var valid: Bool { lower.isFinite && upper.isFinite && lower < upper && (upper - lower).isFinite }
    }

    public let x: Axis
    public let y: Axis
    public let response: String
    public let fixed: [String]
    public let values: [[Double?]]

    public var bounds: ClosedRange<Double> {
        let numbers = values.flatMap { $0 }.compactMap { $0 }
        return (numbers.min() ?? 0)...(numbers.max() ?? 0)
    }

    public static func make(model: LinearRegressionModel, x: Axis, y: Axis, fixed: [String: Cell],
                            count: Int = 25) throws -> Self {
        let error = SigmaError.invalid("Выберите два разных непрерывных фактора и проверьте пределы графика.")
        let ids = model.predictors.map(\.id)
        guard x.valid, y.valid, x.id != y.id, (2...101).contains(count),
              let horizontal = ids.firstIndex(of: x.id), let vertical = ids.firstIndex(of: y.id),
              !model.predictors[horizontal].isCategorical, !model.predictors[vertical].isCategorical else { throw error }
        var holdNames: [String] = []
        var input = Array(repeating: Cell.missing, count: ids.count)
        for (index, predictor) in model.predictors.enumerated() where index != horizontal && index != vertical {
            guard let value = fixed[predictor.id], value != .missing else {
                throw SigmaError.invalid("Укажите фиксированное значение для «\(predictor.name)».")
            }
            _ = try predictor.encode(value)
            input[index] = value
            holdNames.append("\(predictor.name) = \(value.text)")
        }
        let evaluate = try model.responseEvaluator()
        let fractions = (0..<count).map { Double($0) / Double(count - 1) }
        let mesh = fractions.map { row in
            input[vertical] = .number(y.at(row))
            return fractions.map { col in
                input[horizontal] = .number(x.at(col))
                return try? evaluate(input)
            }
        }
        let result = Self(x: x, y: y, response: model.response, fixed: holdNames, values: mesh)
        try result.validate()
        return result
    }

    public func report(for model: AnalysisRun) -> AnalysisRun {
        var run = AnalysisRun(title: "Графики поверхности · \(response)", worksheet: model.worksheet,
                              worksheetID: model.worksheetID, worksheetRevision: model.worksheetRevision,
                              inputs: [x.name, y.name], metrics: [])
        run.surfacePlot = self
        return run
    }

    func validate() throws {
        guard x.valid, y.valid, x.id != y.id, (2...101).contains(values.count),
              values.allSatisfy({ $0.count == values.count && $0.allSatisfy { $0?.isFinite ?? true } }),
              values.contains(where: { $0.contains { $0 != nil } }),
              (bounds.upperBound - bounds.lowerBound).isFinite else {
            throw SigmaError.invalid("Нет допустимых значений отклика в выбранном диапазоне графика.")
        }
    }
}
