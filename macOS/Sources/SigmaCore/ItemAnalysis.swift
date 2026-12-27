import Foundation

public enum ItemAnalysis {
    public struct Sections: OptionSet, Codable, Equatable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let correlation = Self(rawValue: 1 << 0)
        public static let covariance = Self(rawValue: 1 << 1)
        public static let summary = Self(rawValue: 1 << 2)
        public static let alpha = Self(rawValue: 1 << 3)
        public static let omitted = Self(rawValue: 1 << 4)
        public static let matrixPlot = Self(rawValue: 1 << 5)
        public static let standard: Self = [.correlation, .summary, .alpha, .omitted]
        static let all: Self = [.standard, .covariance, .matrixPlot]
    }

    public struct Summary: Codable, Equatable, Sendable {
        public let mean: Double
        public let deviation: Double
    }

    public struct Omission: Codable, Equatable, Sendable {
        public let summary: Summary
        public let adjustedCorrelation: Double?
        public let multipleRSquared: Double?
        public let alpha: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let variables: [String]
        public let count: Int
        public let excluded: Int
        public let standardized: Bool
        public let sections: Sections
        public let covariance: [[Double]]
        public let correlation: [[Double?]]
        public let summaries: [Summary]
        public let total: Summary
        public let alpha: Double?
        public let omissions: [Omission]
        public let observations: [[Double]]?

        public func report(in sheet: Worksheet) -> AnalysisRun {
            let parameters = standardized ? ["Стандартизация для расчёта согласованности"] : []
            return AnalysisRun(title: "Согласованность шкалы", worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: variables, parameters: parameters,
                               metrics: [], itemAnalysis: self)
        }

        func validate() throws {
            let width = variables.count
            func valid(_ summary: Summary) -> Bool {
                summary.mean.isFinite && summary.deviation.isFinite && summary.deviation >= 0
            }
            func coefficient(_ number: Double?) -> Bool {
                number.map { $0.isFinite && $0 <= 1 } ?? true
            }
            guard width >= 2, count >= 2, excluded >= 0, count <= WorkbookReading.maxCells / width,
                  excluded <= WorkbookReading.maxCells / width - count, width <= WorkbookReading.maxCells / width,
                  !sections.isEmpty, sections.isSubset(of: .all),
                  covariance.count == width,
                  covariance.allSatisfy({ $0.count == width && $0.allSatisfy(\.isFinite) }),
                  correlation.count == width,
                  correlation.allSatisfy({ $0.count == width && $0.allSatisfy { $0.map { (-1...1).contains($0) } ?? true } }),
                  summaries.count == width, summaries.allSatisfy(valid), valid(total), coefficient(alpha),
                  omissions.count == (sections.contains(.omitted) ? width : 0),
                  omissions.allSatisfy({ valid($0.summary) && coefficient($0.alpha) &&
                      ($0.adjustedCorrelation.map { (-1...1).contains($0) } ?? true) &&
                      ($0.multipleRSquared.map { (0...1).contains($0) } ?? true) }),
                  sections.contains(.matrixPlot) == (observations != nil),
                  observations.map({ $0.count == width && $0.allSatisfy { $0.count == count && $0.allSatisfy(\.isFinite) } }) ?? true
            else { throw SigmaError.invalid("Повреждён сохранённый анализ согласованности шкалы.") }
        }
    }

    public static func fit(_ columns: [Column], standardized: Bool = false, sections: Sections = .standard,
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard !sections.isEmpty, sections.isSubset(of: .all) else {
            throw SigmaError.invalid("Выберите хотя бы один результат анализа шкалы.")
        }
        let plots = sections.contains(.matrixPlot)
        let prepared = try PrincipalComponents.prepare(columns, matrix: .covariance, includeRaw: plots,
                                                       cancellation: cancellation)
        let design = prepared.design
        let width = columns.count, count = prepared.rows.count
        let indices = 0..<width
        let rows = 0..<count
        let gram = design.multiply(design, transpose: true)
        guard gram.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }

        let means = try columns.map { column in try Statistics.center(prepared.rows.compactMap { column.values[$0].number }) }
        let deviations = indices.map { sqrt(gram[$0, $0]) }
        if standardized, let constant = deviations.firstIndex(of: 0) {
            throw SigmaError.invalid("Для стандартизации нужна вариация в столбце «\(columns[constant].name)».")
        }
        let correlation: [[Double?]] = indices.map { row in
            indices.map { column in
                guard deviations[row] > 0, deviations[column] > 0 else { return nil }
                if row == column { return 1 }
                return max(-1, min(1, gram[row, column] / deviations[row] / deviations[column]))
            }
        }
        let rawTotals = rows.map { row in indices.reduce(0.0) { $0 + design[row, $1] } }
        let total = Summary(mean: means.reduce(0, +), deviation: sqrt(LinearRegression.dot(rawTotals, rawTotals)))
        let summaries = indices.map { Summary(mean: means[$0], deviation: deviations[$0]) }
        let variances = indices.map { standardized ? 1.0 : gram[$0, $0] }
        let scaledTotals = standardized ? rows.map { row in
            indices.reduce(0.0) { $0 + design[row, $1] / deviations[$1] }
        } : rawTotals
        let alpha = alphaFor(size: width, individualVariance: variances.reduce(0, +),
                             totalVariance: LinearRegression.dot(scaledTotals, scaledTotals))
        let omissions: [Omission]
        if sections.contains(.omitted) {
            let multiple = try squaredMultipleCorrelations(correlation)
            omissions = try indices.map { omitted in
                try cancellation()
                var variance = 0.0, cross = 0.0
                for row in rows {
                    let value = standardized ? design[row, omitted] / deviations[omitted] : design[row, omitted]
                    let adjusted = scaledTotals[row] - value
                    variance += adjusted * adjusted
                    cross += value * adjusted
                }
                let corr: Double? = variances[omitted] > 0 && variance > 0
                    ? max(-1, min(1, cross / sqrt(variances[omitted]) / sqrt(variance))) : nil
                let remaining = indices.filter { $0 != omitted }
                let mean = standardized ? 0 : remaining.reduce(0.0) { $0 + means[$1] }
                let adjustedAlpha = alphaFor(size: width - 1, individualVariance: remaining.reduce(0.0) { $0 + variances[$1] },
                                             totalVariance: variance)
                return Omission(summary: Summary(mean: mean, deviation: sqrt(variance)), adjustedCorrelation: corr,
                                multipleRSquared: multiple[omitted], alpha: adjustedAlpha)
            }
        } else {
            omissions = []
        }
        let observations = plots ? indices.map { column in rows.map { prepared.raw[$0, column] } } : nil
        let result = Result(variables: columns.map(\.name), count: count,
                            excluded: (columns.map(\.dataRowCount).max() ?? count) - count,
                            standardized: standardized, sections: sections,
                            covariance: indices.map { i in indices.map { gram[i, $0] } }, correlation: correlation,
                            summaries: summaries, total: total, alpha: alpha, omissions: omissions, observations: observations)
        try result.validate()
        return result
    }

    private static func alphaFor(size: Int, individualVariance: Double, totalVariance: Double) -> Double? {
        guard size > 1, totalVariance > 0 else { return nil }
        return Double(size) / Double(size - 1) * (1 - individualVariance / totalVariance)
    }

    private static func squaredMultipleCorrelations(_ correlations: [[Double?]]) throws -> [Double?] {
        let usable = correlations.indices.filter { correlations[$0][$0] != nil }
        var result = Array<Double?>(repeating: nil, count: correlations.count)
        guard !usable.isEmpty else { return result }
        var matrix = MixedMatrix(rows: usable.count, columns: usable.count)
        for (i, row) in usable.enumerated() {
            for (j, column) in usable.enumerated() { matrix[i, j] = correlations[row][column] ?? 0 }
        }
        guard let eigen = matrix.spectralDecomposition(), let largest = eigen.values.last else {
            throw SigmaError.invalid("Не удалось рассчитать множественные корреляции.")
        }
        let tolerance = largest * Double(usable.count) * Double.ulpOfOne
        for (i, item) in usable.enumerated() {
            var nullWeight = 0.0, precision = 0.0
            for (j, value) in eigen.values.enumerated() {
                let component = eigen.vectors[i, j]
                let weight = component * component
                if value <= tolerance { nullWeight += weight }
                else { precision += weight / value }
            }
            // A null-space vector involving this item makes it predictable from the other items.
            result[item] = nullWeight > Double(usable.count) * Double.ulpOfOne ? 1 : max(0, min(1, 1 - 1 / precision))
        }
        return result
    }
}

extension ItemAnalysis.Result {
    var exportTables: [MinitabProjectTable] {
        func number(_ x: Double?) -> Cell { x.map(Cell.number) ?? .missing }
        var settings: [[Cell]] = [
            [.text("Наблюдения"), .number(Double(count))], [.text("Пропущено строк"), .number(Double(excluded))],
            [.text("Пункты"), .number(Double(variables.count))], [.text("Стандартизация"), .text(standardized ? "Да" : "Нет")]
        ]
        if sections.contains(.alpha) { settings.append([.text("Альфа Кронбаха"), number(alpha)]) }
        var tables = [MinitabProjectTable(section: nil, title: "Согласованность шкалы",
                                           headers: ["Показатель", "Значение"], rows: settings)]
        if sections.contains(.summary) {
            let items = Array(zip(variables, summaries)) + [("Сумма", total)]
            let rows: [[Cell]] = items.map { [.text($0.0), .number(Double(count)), .number($0.1.mean), .number($0.1.deviation)] }
            tables.append(.init(section: nil, title: "Пункты и сумма",
                                headers: ["Пункт", "N", "Среднее", "Ст. отклонение"], rows: rows))
        }
        if sections.contains(.omitted) {
            let rows: [[Cell]] = zip(variables, omissions).map { name, item in
                [.text(name), .number(item.summary.mean), .number(item.summary.deviation),
                 number(item.adjustedCorrelation), number(item.multipleRSquared), number(item.alpha)]
            }
            tables.append(.init(section: nil, title: "Исключение одного пункта",
                                headers: ["Исключённый пункт", "Ср. суммы", "Ст. откл.", "r с остальными", "Множ. R²", "α"], rows: rows))
        }
        for correlated in [true, false] where sections.contains(correlated ? .correlation : .covariance) {
            let rows = variables.indices.map { i in
                [Cell.text(variables[i])] + (correlated ? correlation[i].map(number) : covariance[i].map(Cell.number))
            }
            tables.append(.init(section: nil, title: correlated ? "Корреляционная матрица" : "Ковариационная матрица",
                                headers: ["Пункт"] + variables, rows: rows))
        }
        return tables
    }
}
