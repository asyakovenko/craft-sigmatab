import Foundation

public enum FactorAnalysis {
    public enum Extraction: String, CaseIterable, Codable, Sendable {
        case principalComponents = "Главные компоненты"
        case maximumLikelihood = "Максимальное правдоподобие"
    }

    public enum Rotation: String, CaseIterable, Codable, Sendable {
        case none = "Без вращения"
        case varimax = "Varimax"
        case quartimax = "Quartimax"
        case equimax = "Equimax"
        case orthomax = "Orthomax"
    }

    public enum Plot: String, Codable, Sendable { case scree, scores, loadings, biplot }

    public enum Output: String, CaseIterable, Sendable {
        case loadings = "Нагрузки"
        case coefficients = "Коэффициенты оценок"
        case scores = "Факторные оценки"
        case eigenvalues = "Собственные значения"
        case eigenvectors = "Собственные векторы"
        case residual = "Остаточная матрица"
        case rotation = "Матрица вращения"
    }

    public struct Options: Sendable {
        public var extraction: Extraction = .principalComponents
        public var matrix: PrincipalComponents.Matrix = .correlation
        public var count: Int?
        public var rotation: Rotation = .none
        public var gamma: Double = 0.5
        public var maxIterations = 25
        public var convergence = 0.005
        public var priorCommunalities: [Double]?

        public init() {}
    }

    public struct Iteration: Codable, Equatable, Sendable {
        public let objective: Double
        public let change: Double
        public let halvings: Int
        public let exact: Bool
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variables: [String]
        public let rowCount: Int
        public let extraction: Extraction
        public let matrix: PrincipalComponents.Matrix
        public let rotation: Rotation
        public let gamma: Double?
        public let usedInitialLoadings: Bool
        public let completeRows: [Int]
        public let scores: [[Double]]
        public let initial: [[Double]]
        public let loadings: [[Double]]
        public let communalities: [Double]
        public let proportions: [Double]?
        public let coefficients: [[Double]]?
        public let eigenvalues: [Double]?
        public let eigenvectors: [[Double]]?
        public let residual: [[Double]]?
        public let rotationMatrix: [[Double]]?
        public let iterations: [Iteration]
        public let converged: Bool
        public let boundary: [Int]

        public var totalProportion: Double? { proportions?.reduce(0, +) }

        func validate() throws {
            let p = variables.count, k = loadings.count
            func matches(_ values: [[Double]]?, columns: Int, rows: Int) -> Bool {
                values.map { $0.count == columns && $0.allSatisfy { $0.count == rows } } ?? true
            }
            guard p >= 2, (1...p).contains(k), max(p, rowCount) <= WorkbookReading.maxCells / p,
                  initial.count == k, communalities.count == p,
                  matches(initial, columns: k, rows: p), matches(loadings, columns: k, rows: p),
                  matches(coefficients, columns: k, rows: p), proportions.map({ $0.count == k }) ?? true,
                  eigenvalues.map({ $0.count == p }) ?? true, matches(eigenvectors, columns: p, rows: p),
                  matches(residual, columns: p, rows: p), matches(rotationMatrix, columns: k, rows: k),
                  (rowCount == 0 && completeRows.isEmpty && scores.isEmpty) ||
                    (completeRows.count >= 2 && rowCount >= completeRows.count && matches(scores, columns: k, rows: completeRows.count) &&
                     completeRows.allSatisfy({ (1...rowCount).contains($0) }) &&
                     zip(completeRows, completeRows.dropFirst()).allSatisfy({ $0 < $1 })),
                  boundary.allSatisfy(variables.indices.contains) else {
                throw SigmaError.invalid("Повреждены сохранённые результаты факторного анализа.")
            }
        }

        public func columns(_ output: Output) -> [Column] {
            func column(_ name: String, _ cells: [Cell]) -> Column {
                Column(id: name, name: name, kind: .numeric, values: cells)
            }
            let values: [[Double]]?
            switch output {
            case .loadings: values = loadings
            case .coefficients: values = coefficients
            case .eigenvalues: values = eigenvalues.map { [$0] }
            case .eigenvectors: values = eigenvectors
            case .residual: values = residual
            case .rotation: values = rotationMatrix
            case .scores:
                return scores.enumerated().map { i, data in
                    var cells = Array(repeating: Cell.missing, count: rowCount)
                    for (row, value) in zip(completeRows, data) { cells[row - 1] = .number(value) }
                    return column("Фактор \(i + 1)", cells)
                }
            }
            return (values ?? []).enumerated().map { index, data in
                let name = output == .eigenvalues ? output.rawValue : "\(output.rawValue) \(index + 1)"
                return column(name, data.map(Cell.number))
            }
        }

        public func report(in sheet: Worksheet, plot: Plot? = nil, detail: Int? = nil,
                           sorted: Bool? = nil, cutoff: Double? = nil) -> AnalysisRun {
            AnalysisRun(title: "Факторный анализ", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: variables, metrics: [],
                        factorAnalysis: self, factorPlot: plot, factorDetail: detail, factorSorted: sorted, factorCutoff: cutoff)
        }
    }

    public static func fit(_ observations: [Column], options: Options = Options(),
                           matrixColumns: [Column] = [], initialLoadings: [Column] = [],
                           cancellation: () throws -> Void = {}) throws -> Result {
        let sample = matrixColumns.isEmpty && !observations.isEmpty
            ? try PrincipalComponents.prepare(observations, matrix: options.matrix, cancellation: cancellation) : nil
        let dataMatrix = sample.map { $0.design.multiply($0.design, transpose: true) }
        let suppliedMatrix = matrixColumns.isEmpty ? nil : try numericMatrix(matrixColumns, rows: matrixColumns.count)
        let matrix = dataMatrix ?? suppliedMatrix
        let width = matrix?.rows ?? initialLoadings.first?.sampleNumbers.count ?? 0
        let count = options.count ?? (initialLoadings.isEmpty ? width : initialLoadings.count)
        guard width >= 2, width <= WorkbookReading.maxCells / width, count > 0, count <= width else {
            throw SigmaError.invalid("Укажите хотя бы две переменные и допустимое число факторов.")
        }
        if options.extraction == .maximumLikelihood {
            guard options.matrix == .correlation else {
                throw SigmaError.invalid("Для максимального правдоподобия используйте корреляционную матрицу.")
            }
            guard !initialLoadings.isEmpty || options.count != nil else {
                throw SigmaError.invalid("Для максимального правдоподобия укажите число факторов.")
            }
        }
        if let suppliedMatrix {
            for i in 0..<width {
                guard suppliedMatrix[i, i] >= 0,
                      options.matrix != .correlation || abs(suppliedMatrix[i, i] - 1) <= 1e-10 else {
                    throw SigmaError.invalid("Проверьте диагональ исходной матрицы.")
                }
                for j in 0..<i {
                    let a = suppliedMatrix[i, j], b = suppliedMatrix[j, i]
                    guard abs(a - b) <= 1e-10 * max(1, abs(a), abs(b)) else {
                        throw SigmaError.invalid("Исходная матрица должна быть симметричной.")
                    }
                }
            }
        }
        if let matrix, !matrix.values.allSatisfy(\.isFinite) { throw Statistics.rangeError }
        let inverse = options.extraction == .maximumLikelihood ? matrix?.inversePositiveDefinite()?.matrix : nil
        let initial: MixedMatrix
        var eigenvalues: [Double]?
        var eigenvectors: [[Double]]?
        var likelihood: LikelihoodFit?
        if !initialLoadings.isEmpty {
            guard initialLoadings.count == count else {
                throw SigmaError.invalid("Укажите один столбец начальных нагрузок на каждый фактор.")
            }
            initial = try numericMatrix(initialLoadings, rows: width)
        } else if let matrix {
            if options.extraction == .maximumLikelihood {
                guard let inverse else {
                    throw SigmaError.invalid("Для максимального правдоподобия нужна положительно определённая корреляционная матрица.")
                }
                let fit = try fitLikelihood(matrix, count: count, inverse: inverse, prior: options.priorCommunalities,
                                            maximum: options.maxIterations, tolerance: options.convergence, cancellation: cancellation)
                likelihood = fit
                initial = orient(fit.loadings)
            } else {
                guard let decomposition = matrix.spectralDecomposition(), let largest = decomposition.values.last,
                      largest > 0, decomposition.values.allSatisfy({ $0.isFinite && $0 >= -Double.ulpOfOne * Double(width) * largest }) else {
                    throw SigmaError.invalid("Для разложения нужна положительно полуопределённая матрица.")
                }
                let values = decomposition.values.reversed().map { max(0, $0) }
                let vectors = columns(of: orient(decomposition.vectors), reversed: true)
                var loadings = MixedMatrix(rows: width, columns: count)
                for j in 0..<count {
                    for i in 0..<width { loadings[i, j] = vectors[j][i] * sqrt(values[j]) }
                }
                eigenvalues = values
                eigenvectors = vectors
                initial = loadings
            }
        } else {
            throw SigmaError.invalid("Укажите исходные наблюдения, матрицу или начальные нагрузки.")
        }

        let gamma: Double?
        switch options.rotation {
        case .none: gamma = nil
        case .varimax: gamma = 1
        case .quartimax: gamma = 0
        case .equimax: gamma = Double(count) / 2
        case .orthomax:
            guard (0...1).contains(options.gamma) else { throw SigmaError.invalid("Введите гамму от 0 до 1.") }
            gamma = options.gamma
        }
        let transform = try gamma.map { try rotation(initial, gamma: $0, cancellation: cancellation) }
        let loads = transform.map { initial.multiply($0) } ?? initial
        let reproduced = loads.multiply(loads, transposeOther: true)
        let communalities = (0..<width).map { reproduced[$0, $0] }
        let variances = columns(of: loads).map { $0.reduce(0) { $0 + $1 * $1 } }
        let total = matrix.map { input in (0..<width).reduce(0) { $0 + input[$1, $1] } }
        let proportions = total.flatMap { denominator in denominator > 0 ? variances.map { $0 / denominator } : nil }
        let coefficients: MixedMatrix?
        if matrix == nil {
            coefficients = nil
        } else if options.extraction == .maximumLikelihood {
            coefficients = inverse?.multiply(loads)
        } else {
            let cross = loads.multiply(loads, transpose: true)
            coefficients = cross.inversePositiveDefinite().map { loads.multiply($0.matrix) } ??
                cross.spectralDecomposition().map { eig in
                    let largest = eig.values.last ?? 0
                    var scaled = eig.vectors
                    for column in 0..<count {
                        let value = eig.values[column]
                        let inverse = value > Double.ulpOfOne * Double(count) * largest ? 1 / value : 0
                        for row in 0..<count { scaled[row, column] *= inverse }
                    }
                    return loads.multiply(scaled.multiply(eig.vectors, transposeOther: true))
                }
        }
        let scores: [[Double]]
        if let sample, let coefficients {
            let factor = sqrt(Double(sample.rows.count - 1))
            scores = columns(of: sample.design.multiply(coefficients)).map { $0.map { $0 * factor } }
        } else {
            scores = []
        }
        let names = !matrixColumns.isEmpty ? matrixColumns.map(\.name) : observations.map(\.name)
        let variables = names.isEmpty ? (1...width).map { "Переменная \($0)" } : names
        let residual = matrix.map { columns(of: $0.subtract(reproduced)) }
        let result = Result(variables: variables, rowCount: scores.isEmpty ? 0 : (sample?.rowCount ?? 0),
                            extraction: options.extraction, matrix: options.matrix, rotation: options.rotation, gamma: gamma,
                            usedInitialLoadings: !initialLoadings.isEmpty,
                            completeRows: scores.isEmpty ? [] : (sample?.rows.map { $0 + 1 } ?? []), scores: scores,
                            initial: columns(of: initial), loadings: columns(of: loads), communalities: communalities,
                            proportions: proportions, coefficients: coefficients.map { columns(of: $0) }, eigenvalues: eigenvalues,
                            eigenvectors: eigenvectors, residual: residual, rotationMatrix: transform.map { columns(of: $0) },
                            iterations: likelihood?.iterations ?? [], converged: likelihood?.converged ?? true,
                            boundary: likelihood?.boundary ?? [])
        guard result.communalities.allSatisfy(\.isFinite), result.proportions?.allSatisfy(\.isFinite) != false,
              [result.initial, result.loadings, result.scores, result.coefficients ?? [], residual ?? []].allSatisfy({
                  $0.allSatisfy { $0.allSatisfy(\.isFinite) }
              }) else { throw Statistics.rangeError }
        return result
    }

    private static func numericMatrix(_ columns: [Column], rows: Int) throws -> MixedMatrix {
        guard rows > 0, rows <= WorkbookReading.maxCells / columns.count, Set(columns.map(\.id)).count == columns.count else {
            throw SigmaError.invalid("Размер исходной матрицы выходит за пределы расчёта.")
        }
        var matrix = MixedMatrix(rows: rows, columns: columns.count)
        for (j, column) in columns.enumerated() {
            let numbers = column.sampleNumbers
            guard column.kind == .numeric, numbers.count == rows else {
                throw SigmaError.invalid("Для каждого столбца матрицы требуется \(rows) числовых значений.")
            }
            for (i, value) in numbers.enumerated() {
                guard let value, value.isFinite else {
                    throw SigmaError.invalid("В матрице требуются числовые значения без пропусков.")
                }
                matrix[i, j] = value
            }
        }
        return matrix
    }

    private static func columns(of matrix: MixedMatrix, reversed: Bool = false) -> [[Double]] {
        (0..<matrix.columns).map { index in
            let j = reversed ? matrix.columns - 1 - index : index
            return (0..<matrix.rows).map { matrix[$0, j] }
        }
    }

    private static func orient(_ matrix: MixedMatrix) -> MixedMatrix {
        var signed = matrix
        for j in 0..<matrix.columns {
            let pivot = (0..<matrix.rows).max { abs(matrix[$0, j]) < abs(matrix[$1, j]) } ?? 0
            if matrix[pivot, j] < 0 {
                for i in 0..<matrix.rows { signed[i, j] = -matrix[i, j] }
            }
        }
        return signed
    }

    private static func rotation(_ loadings: MixedMatrix, gamma: Double, cancellation: () throws -> Void) throws -> MixedMatrix {
        let p = loadings.rows, k = loadings.columns
        var normalized = loadings
        var transform = MixedMatrix.identity(k)
        guard k > 1 else { return transform }
        for i in 0..<p {
            let length = (0..<k).reduce(0.0) { hypot($0, normalized[i, $1]) }
            if length > 0 {
                for j in 0..<k { normalized[i, j] /= length }
            }
        }
        let weight = gamma / Double(p)
        for _ in 0..<100 {
            try cancellation()
            var maxAngle = 0.0
            for a in 0..<(k - 1) {
                for b in (a + 1)..<k {
                    var sumU = 0.0, sumV = 0.0, contrast = 0.0, cross = 0.0
                    for row in 0..<p {
                        let x = normalized[row, a], y = normalized[row, b]
                        let u = x * x - y * y, v = 2 * x * y
                        sumU += u
                        sumV += v
                        contrast += u * u - v * v
                        cross += u * v
                    }
                    let angle = atan2(2 * (cross - weight * sumU * sumV), contrast - weight * (sumU * sumU - sumV * sumV)) / 4
                    maxAngle = max(maxAngle, abs(angle))
                    if abs(angle) < 1e-12 { continue }
                    let c = cos(angle), s = sin(angle)
                    for row in 0..<p {
                        let x = normalized[row, a], y = normalized[row, b]
                        normalized[row, a] = c * x + s * y
                        normalized[row, b] = c * y - s * x
                    }
                    for row in 0..<k {
                        let x = transform[row, a], y = transform[row, b]
                        transform[row, a] = c * x + s * y
                        transform[row, b] = c * y - s * x
                    }
                }
            }
            if maxAngle < 1e-8 { break }
        }
        let rotated = columns(of: loadings.multiply(transform))
        let sizes = rotated.map { $0.reduce(0.0) { hypot($0, $1) } }
        let order = sizes.indices.sorted { sizes[$0] > sizes[$1] }
        var ordered = transform
        for (j, i) in order.enumerated() {
            let pivot = rotated[i].max { abs($0) < abs($1) } ?? 0
            for row in 0..<k { ordered[row, j] = pivot < 0 ? -transform[row, i] : transform[row, i] }
        }
        return ordered
    }
}

extension FactorAnalysis.Result {
    package func loadingOrder(_ columns: [[Double]], sorted: Bool) -> [Int] {
        guard sorted else { return Array(variables.indices) }
        let order = variables.indices.map { row in
            let factor = columns.indices.max { abs(columns[$0][row]) < abs(columns[$1][row]) } ?? 0
            return (row: row, factor: factor, magnitude: abs(columns[factor][row]))
        }
        return order.sorted {
            if $0.factor != $1.factor { return $0.factor < $1.factor }
            if $0.magnitude != $1.magnitude { return $0.magnitude > $1.magnitude }
            return $0.row < $1.row
        }.map(\.row)
    }

    func exportTables(detail: Int, sorted: Bool, cutoff: Double?) -> [MinitabProjectTable] {
        let names = loadings.indices.map { "Фактор \($0 + 1)" }
        var conditions: [[Cell]] = [
            [.text("Метод"), .text(usedInitialLoadings ? "Начальные нагрузки" : extraction.rawValue)],
            [.text("Матрица"), .text(matrix.title)], [.text("Вращение"), .text(rotation.rawValue)],
            [.text("Факторы"), .number(Double(names.count))], [.text("Полных строк"), .number(Double(completeRows.count))],
            [.text("Сходимость"), .text(converged ? "Да" : "Нет")]
        ]
        if let cutoff { conditions.append([.text("Обнуление нагрузок по модулю ниже"), .number(cutoff)]) }
        if let totalProportion { conditions.append([.text("Доля объяснённой вариации"), .number(totalProportion)]) }
        if !boundary.isEmpty { conditions.append([.text("На границе"), .text(boundary.map { variables[$0] }.joined(separator: ", "))]) }
        var tables = [MinitabProjectTable(section: nil, title: "Факторный анализ", headers: ["Параметр", "Значение"], rows: conditions)]
        let rows = loadingOrder(loadings, sorted: sorted).map { row in
            let values = loadings.map { column in Cell.number(abs(column[row]) < (cutoff ?? 0) ? 0 : column[row]) }
            return [Cell.text(variables[row])] + values + [.number(communalities[row])]
        }
        tables.append(.init(section: nil, title: "Нагрузки", headers: ["Переменная"] + names + ["Общность"], rows: rows))
        if let proportions {
            tables.append(.init(section: nil, title: "Доли вариации", headers: names, rows: [proportions.map(Cell.number)]))
        }
        if detail >= 2, let coefficients {
            let weights = variables.indices.map { row in
                [Cell.text(variables[row])] + coefficients.map { Cell.number($0[row]) }
            }
            tables.append(.init(section: nil, title: "Коэффициенты оценок", headers: ["Переменная"] + names, rows: weights))
        }
        if detail >= 3, !iterations.isEmpty {
            let steps: [[Cell]] = iterations.enumerated().map { i, step in
                [.number(Double(i + 1)), .number(step.objective), .number(step.change), .number(Double(step.halvings)),
                 .text(step.exact ? "Точный" : "Приближённый")]
            }
            tables.append(.init(section: nil, title: "Итерации",
                                headers: ["Итерация", "Целевая функция", "Макс. изменение", "Делений шага", "Гессиан"], rows: steps))
        }
        return tables
    }
}
