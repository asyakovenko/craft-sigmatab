import Foundation

public enum PrincipalComponents {
    public enum Matrix: String, CaseIterable, Codable, Sendable {
        case correlation, covariance

        public var title: String {
            switch self {
            case .correlation: "Корреляционная"
            case .covariance: "Ковариационная"
            }
        }
    }

    public enum Plot: String, Codable, Sendable {
        case scree, scores, loadings, biplot, outliers
    }

    public enum Output: CaseIterable, Sendable {
        case scores, coefficients, eigenvalues, distances
    }

    public struct Component: Codable, Equatable, Sendable {
        public let eigenvalue: Double
        public let proportion: Double
        public let cumulative: Double
    }

    public struct Observation: Codable, Equatable, Identifiable, Sendable {
        public let row: Int
        public let scores: [Double]
        public let distance: Double?
        public var id: Int { row }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variables: [String]
        public let rowCount: Int
        public let matrix: Matrix
        public let spectrum: [Component]
        public let coefficients: [[Double]]
        public let observations: [Observation]
        public let outlierLimit: Double?

        public var hasDistances: Bool { observations.first?.distance != nil }

        func validate() throws {
            let width = variables.count
            guard width >= 2, observations.count >= 2, rowCount >= observations.count,
                  max(rowCount, width) <= WorkbookReading.maxCells / width, spectrum.count == width,
                  (1...width).contains(coefficients.count),
                  coefficients.allSatisfy({ $0.count == width }),
                  observations.allSatisfy({ (1...rowCount).contains($0.row) && $0.scores.count == coefficients.count }),
                  zip(observations, observations.dropFirst()).allSatisfy({ $0.row < $1.row }) else {
                throw SigmaError.invalid("Повреждены сохранённые результаты PCA.")
            }
        }

        public func columns(_ output: Output) -> [Column] {
            func make(_ name: String, _ values: [Cell]) -> Column {
                Column(id: name, name: name, kind: .numeric, values: values)
            }
            switch output {
            case .scores, .distances:
                let isScore = output == .scores
                return (0..<(isScore ? coefficients.count : 1)).map { index in
                    var values = Array(repeating: Cell.missing, count: rowCount)
                    for observation in observations {
                        let number = isScore ? observation.scores[index] : observation.distance
                        if let number { values[observation.row - 1] = .number(number) }
                    }
                    return make(isScore ? "PC\(index + 1)" : "Расстояние Махаланобиса", values)
                }
            case .coefficients:
                return coefficients.enumerated().map { index, weights in
                    make("Нагрузки PC\(index + 1)", weights.map(Cell.number))
                }
            case .eigenvalues:
                return [make("Собственные значения", spectrum.map { .number($0.eigenvalue) })]
            }
        }

        public func report(in sheet: Worksheet, preferredPlot: Plot? = nil) -> AnalysisRun {
            AnalysisRun(title: "Метод главных компонент", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: variables, metrics: [],
                        principalComponents: self, principalComponentsPlot: preferredPlot)
        }
    }

    public static func fit(_ columns: [Column], matrix: Matrix = .correlation, count: Int? = nil,
                           cancellation: () throws -> Void = {}) throws -> Result {
        let width = columns.count
        let sample = try prepare(columns, matrix: matrix, includeRaw: matrix == .covariance, cancellation: cancellation)
        let (rows, rowCount, design, raw) = sample
        let retained = count ?? width
        guard retained > 0, retained <= width else {
            throw SigmaError.invalid("Число компонент должно быть от 1 до \(width).")
        }
        let sampleScale = sqrt(Double(rows.count - 1))

        let gram = design.multiply(design, transpose: true)
        guard gram.values.allSatisfy(\.isFinite), let eigen = gram.spectralDecomposition(),
              eigen.values.allSatisfy(\.isFinite), let largest = eigen.values.last, largest > 0 else {
            throw SigmaError.invalid("Не удалось получить спектр с положительной дисперсией.")
        }
        let tolerance = Double.ulpOfOne * Double(width) * largest
        let descending = Array(eigen.values.reversed())
        guard descending.allSatisfy({ $0 >= -tolerance }) else { throw Statistics.rangeError }
        let values = descending.map { max(0, $0) }
        let scaledTotal = values.reduce(0) { $0 + $1 / largest }
        var cumulative = 0.0
        let spectrum = values.map { eigenvalue in
            let proportion = (eigenvalue / largest) / scaledTotal
            cumulative += proportion
            return Component(eigenvalue: eigenvalue, proportion: proportion, cumulative: min(cumulative, 1))
        }

        let fullRank = rows.count > width && values[width - 1] > tolerance
        let projectionCount = fullRank ? width : retained
        var basis = MixedMatrix(rows: width, columns: projectionCount)
        var coefficients: [[Double]] = []
        for component in 0..<projectionCount {
            let source = width - 1 - component
            let weights = (0..<width).map { eigen.vectors[$0, source] }
            let pivot = weights.max { abs($0) < abs($1) } ?? 0
            let sign = pivot < 0 ? -1.0 : 1.0
            let oriented = weights.map { $0 * sign }
            for column in 0..<width { basis[column, component] = oriented[column] }
            if component < retained { coefficients.append(oriented) }
        }
        try cancellation()
        let projected = (matrix == .correlation ? design : raw).multiply(basis)
        let distanceProjection = fullRank ? (matrix == .correlation ? projected : design.multiply(basis)) : nil
        let scale = matrix == .correlation ? sampleScale : 1
        let observations = try rows.enumerated().map { index, row in
            if index.isMultiple(of: 1024) { try cancellation() }
            let scores = (0..<retained).map { projected[index, $0] * scale }
            let squared: Double?
            if let distanceProjection {
                squared = (0..<width).reduce(0) { sum, component in
                    let standardized = distanceProjection[index, component] / sqrt(values[component])
                    return sum + standardized * standardized
                }
            } else {
                squared = nil
            }
            let distance = squared.map { sqrt(max(0, $0)) * sampleScale }
            guard scores.allSatisfy(\.isFinite), squared?.isFinite != false, distance?.isFinite != false else {
                throw Statistics.rangeError
            }
            return Observation(row: row + 1, scores: scores, distance: distance)
        }
        let df = rows.count - width - 1
        let limit = try observations.first?.distance != nil && df > 0 ? referenceLimit(width: width, df: df) : nil
        return Result(variables: columns.map(\.name), rowCount: rowCount, matrix: matrix, spectrum: spectrum,
                      coefficients: coefficients, observations: observations, outlierLimit: limit)
    }

    static func prepare(_ columns: [Column], matrix: Matrix, includeRaw: Bool = false,
                        cancellation: () throws -> Void) throws -> (rows: [Int], rowCount: Int, design: MixedMatrix, raw: MixedMatrix) {
        let width = columns.count
        guard width >= 2, Set(columns.map(\.id)).count == width, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Укажите хотя бы два разных числовых столбца.")
        }
        let rowCount = columns[0].values.count
        guard columns.allSatisfy({ $0.values.count == rowCount }),
              max(rowCount, width) <= WorkbookReading.maxCells / width else {
            throw SigmaError.invalid("Размер матрицы выходит за пределы расчёта.")
        }
        var rows: [Int] = []
        for row in 0..<rowCount {
            if row.isMultiple(of: 1024) { try cancellation() }
            if columns.allSatisfy({ $0.values[row].number != nil }) { rows.append(row) }
        }
        guard rows.count > 1 else {
            throw SigmaError.invalid("Нужны хотя бы две строки без пропущенных значений.")
        }
        var design = MixedMatrix(rows: rows.count, columns: width)
        var raw = includeRaw ? design : MixedMatrix(rows: 0, columns: width)
        let sampleScale = sqrt(Double(rows.count - 1))
        for (column, variable) in columns.enumerated() {
            try cancellation()
            let values = rows.compactMap { variable.values[$0].number }
            let (mean, residual) = try Statistics.sampleCenter(values)
            let centered = values.map { ($0 - mean) - residual }
            if matrix == .correlation {
                guard let scale = centered.map(abs).max(), scale.isFinite else { throw Statistics.rangeError }
                guard scale > 0 else {
                    throw SigmaError.invalid("Для корреляционной матрицы нужна вариация в столбце «\(variable.name)».")
                }
                let scaled = centered.map { $0 / scale }
                let length = sqrt(scaled.reduce(0) { $0 + $1 * $1 })
                for row in rows.indices { design[row, column] = scaled[row] / length }
            } else {
                for row in rows.indices {
                    design[row, column] = centered[row] / sampleScale
                    if includeRaw { raw[row, column] = values[row] }
                }
            }
        }

        return (rows, rowCount, design, raw)
    }

    private static func referenceLimit(width: Int, df: Int) throws -> Double {
        let numerator = Double(width), denominator = Double(df)
        var lower = 0.0, upper = 1.0
        while try Statistics.fSurvival(upper, numeratorDF: numerator, denominatorDF: denominator) > 0.05 {
            upper *= 2
        }
        for _ in 0..<52 {
            let mid = (lower + upper) / 2
            if try Statistics.fSurvival(mid, numeratorDF: numerator, denominatorDF: denominator) > 0.05 {
                lower = mid
            } else {
                upper = mid
            }
        }
        return sqrt(numerator * (lower + upper) / 2)
    }
}

extension PrincipalComponents.Result {
    var exportTables: [MinitabProjectTable] {
        let names = coefficients.indices.map { "PC\($0 + 1)" }
        var conditions: [[Cell]] = [
            [.text("Матрица"), .text(matrix.title)], [.text("Полных строк"), .number(Double(observations.count))],
            [.text("Всего строк"), .number(Double(rowCount))], [.text("Компоненты"), .number(Double(names.count))]
        ]
        if let outlierLimit { conditions.append([.text("Порог расстояния Махаланобиса"), .number(outlierLimit)]) }
        let rows: [[Cell]] = spectrum.enumerated().map { index, value in
            [.text("PC\(index + 1)"), .number(value.eigenvalue), .number(value.proportion), .number(value.cumulative)]
        }
        let weights = variables.indices.map { row in
            [Cell.text(variables[row])] + coefficients.map { Cell.number($0[row]) }
        }
        return [
            .init(section: nil, title: "Главные компоненты", headers: ["Параметр", "Значение"], rows: conditions),
            .init(section: nil, title: "Спектр", headers: ["Компонента", "Собственное значение", "Доля", "Накопленная доля"], rows: rows),
            .init(section: nil, title: "Собственные векторы", headers: ["Переменная"] + names, rows: weights)
        ]
    }
}
