import Foundation

public enum AugmentedDickeyFuller {
    public static let title = "Расширенный тест Дики — Фуллера"

    public enum Criterion: Int, CaseIterable, Codable, Identifiable, Sendable {
        case fixed, aic, bic, tStatistic

        public var id: Self { self }
        public var title: String {
            switch self {
            case .fixed: "Заданный лаг"
            case .aic: "Минимум AIC"
            case .bic: "Минимум BIC"
            case .tStatistic: "t-статистика"
            }
        }
    }

    public enum Terms: Int, CaseIterable, Codable, Identifiable, Sendable {
        case none, constant, linear, quadratic

        public var id: Self { self }
        public var title: String {
            switch self {
            case .none: "Без дополнительных членов"
            case .constant: "Константа"
            case .linear: "Константа и линейный тренд"
            case .quadratic: "Константа и тренд второй степени"
            }
        }
    }

    public enum PlotSeries: String, CaseIterable, Codable, Identifiable, Sendable {
        case original, differenced

        public var id: Self { self }
        public var title: String { self == .original ? "Исходный ряд" : "Первые разности" }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var maximumLag: Int?
        public var criterion: Criterion
        public var terms: Terms
        public var significance: Double
        public var plots: Set<PlotSeries>
        public var showMethod: Bool
        public var showTest: Bool

        public init(maximumLag: Int? = nil, criterion: Criterion = .aic, terms: Terms = .constant,
                    significance: Double = 0.05, plots: Set<PlotSeries> = Set(PlotSeries.allCases),
                    showMethod: Bool = true, showTest: Bool = true) {
            self.maximumLag = maximumLag
            self.criterion = criterion
            self.terms = terms
            self.significance = significance
            self.plots = plots
            self.showMethod = showMethod
            self.showTest = showTest
        }

        var validSignificance: Bool { significance > 0.000001 && significance < 0.999999 }
    }

    public struct Diagnostic: Codable, Equatable, Identifiable, Sendable {
        public let series: PlotSeries
        public let seriesPlot: TimeSeriesPlot.Result
        public let autocorrelation: SeriesCorrelations.Result?
        public let partialAutocorrelation: SeriesCorrelations.Result?

        public var id: PlotSeries { series }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let series: String
        public let options: Options
        public let firstRow: Int
        public let sampleCount: Int
        public let maximumLag: Int
        public let selectedLag: Int
        public let statistic: Double
        public let pValue: Double
        public let criticalValue: Double?
        public let plots: [Diagnostic]

        public var regressionRows: Int { sampleCount - selectedLag - 1 }
        public var rejectUnitRoot: Bool { criticalValue.map { statistic <= $0 } ?? (pValue <= options.significance) }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: AugmentedDickeyFuller.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [series], metrics: [], adf: self)
        }

        func validate() throws {
            let error = SigmaError.invalid("Повреждён сохранённый результат теста Дики — Фуллера.")
            guard (20...WorkbookReading.maxCells).contains(sampleCount),
                  (1...WorkbookReading.maxCells - sampleCount + 1).contains(firstRow),
                  maximumLag == (options.maximumLag ?? defaultLag(sampleCount)),
                  (0...sampleCount / 2 - 3).contains(maximumLag), (0...maximumLag).contains(selectedLag),
                  options.criterion != .fixed || selectedLag == maximumLag,
                  statistic.isFinite, (0...1).contains(pValue), options.validSignificance,
                  criticalValue == DickeyFullerDistribution.critical(options.significance, terms: options.terms,
                                                                     rows: regressionRows),
                  plots.map(\.series) == PlotSeries.allCases.filter(options.plots.contains) else { throw error }
            for plot in plots {
                let shift = plot.series == .differenced ? 1 : 0
                let count = sampleCount - shift
                guard plot.seriesPlot.rowCount == count, plot.seriesPlot.options.timeAxis.start == firstRow + shift,
                      plot.seriesPlot.series.count == 1 else { throw error }
                try plot.seriesPlot.validate()
                for (result, method) in [(plot.autocorrelation, SeriesCorrelations.Method.autocorrelation),
                                         (plot.partialAutocorrelation, .partial)] {
                    if let result {
                        guard result.method == method, result.sampleCount == count, result.firstRow == firstRow + shift else { throw error }
                        try result.validate()
                    }
                }
            }
        }
    }

    public static func test(_ column: Column, options: Options = .init(),
                            cancellation: () throws -> Void = {}) throws -> Result {
        try cancellation()
        let input = column.sampleNumbers
        guard column.kind == .numeric, let start = input.firstIndex(where: { $0 != nil }),
              let end = input.lastIndex(where: { $0 != nil }), end - start + 1 >= 20 else {
            throw SigmaError.invalid("Для теста Дики — Фуллера нужны не менее 20 наблюдений в числовом ряду.")
        }
        let count = end - start + 1
        guard end < WorkbookReading.maxCells else { throw Statistics.rangeError }
        let values = input[start...end].compactMap { $0 }
        guard values.count == count else { throw SigmaError.invalid("Внутри временного ряда есть пропуски.") }
        guard values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        guard options.validSignificance else {
            throw SigmaError.invalid("Уровень значимости должен быть строго между 0,000001 и 0,999999.")
        }
        let maximum = options.maximumLag ?? defaultLag(count)
        guard (0...count / 2 - 3).contains(maximum) else {
            throw SigmaError.invalid("Максимальный лаг должен быть от 0 до \(count / 2 - 3).")
        }
        let scale = values.lazy.map(abs).max() ?? 0
        guard scale > 0, values.contains(where: { $0 != values[0] }) else { throw noVariation }
        let anchor = options.terms == .none ? 0 : values[0]
        let normalized = values.map { value in
            let delta = value - anchor
            return delta.isFinite ? delta / scale : value / scale - anchor / scale
        }
        let delta = zip(normalized.dropFirst(), normalized).map(-)
        let selected = try selectLag(maximum, levels: normalized, differences: delta, options: options,
                                     cancellation: cancellation)
        let (columns, response) = try design(lag: selected, start: selected, terms: options.terms,
                                             levels: normalized, differences: delta, cancellation: cancellation)
        let fit = try LinearRegression.qr(columns, rhs: response, cancellation: cancellation)
        let residualSD = sqrt(fit.sse / Double(response.count - columns.count))
        let standardError = fit.inverse[0].reduce(0, hypot) * residualSD
        let statistic = fit.coefficients[0] / standardError
        let tolerance = Double.ulpOfOne * 8 * sqrt(Double(response.count))
        guard statistic.isFinite, residualSD > (response.lazy.map(abs).max() ?? 0) * tolerance else { throw noVariation }
        let pValue = DickeyFullerDistribution.pValue(statistic, terms: options.terms)
        let critical = DickeyFullerDistribution.critical(options.significance, terms: options.terms, rows: response.count)
        let plots = try PlotSeries.allCases.filter(options.plots.contains).map { series in
            let isDiff = series == .differenced
            let data = isDiff ? zip(values.dropFirst(), values).map(-) : values
            return try diagnostic(series, data: data, name: column.name, id: column.id,
                                  offset: start + (isDiff ? 1 : 0), cancellation: cancellation)
        }
        return Result(series: column.name, options: options, firstRow: start + 1, sampleCount: count,
                      maximumLag: maximum, selectedLag: selected, statistic: statistic, pValue: pValue,
                      criticalValue: critical, plots: plots)
    }

    private static let noVariation = SigmaError.invalid("У ряда недостаточно случайной вариации для оценки теста Дики — Фуллера.")

    private static func defaultLag(_ count: Int) -> Int {
        min(count / 2 - 3, Int(12 * pow(Double(count) / 100, 0.25)))
    }

    private static func design(lag: Int, start: Int, terms: Terms, levels: [Double], differences: [Double],
                               cancellation: () throws -> Void) throws -> ([[Double]], [Double]) {
        let rows = start..<differences.count
        let width = terms.rawValue + lag + 1
        guard width <= WorkbookReading.maxCells / rows.count else {
            throw SigmaError.invalid("Матрица теста Дики — Фуллера превышает лимит размера листа. Уменьшите максимальный лаг.")
        }
        let time = rows.map { 2 * Double($0 - start) / Double(rows.count - 1) - 1 }
        var columns = [Array(levels[rows])]
        if terms.rawValue >= 1 { columns.append(Array(repeating: 1, count: rows.count)) }
        if terms.rawValue >= 2 { columns.append(time) }
        if terms.rawValue >= 3 { columns.append(time.map { $0 * $0 }) }
        columns += (0..<lag).map { index in
            let shift = index + 1
            return Array(differences[(rows.lowerBound - shift)..<(rows.upperBound - shift)])
        }
        let scaled = try columns.map { column -> [Double] in
            try cancellation()
            let length = column.reduce(0, hypot)
            return length > 0 ? column.map { $0 / length } : column
        }
        return (scaled, Array(differences[rows]))
    }

    private static func selectLag(_ maximum: Int, levels: [Double], differences: [Double], options: Options,
                                  cancellation: () throws -> Void) throws -> Int {
        guard maximum > 0, options.criterion != .fixed else { return maximum }
        let (columns, response) = try design(lag: maximum, start: maximum, terms: options.terms,
                                             levels: levels, differences: differences, cancellation: cancellation)
        let (_, rotated, rank) = try LinearRegression.qrFactor(columns, rhs: response, cancellation: cancellation)
        let base = 1 + options.terms.rawValue
        guard rank >= base else { throw noVariation }
        let largestLag = rank - base
        var rss = Array(repeating: 0.0, count: rotated.count + 1)
        for index in rotated.indices.reversed() { rss[index] = rss[index + 1] + rotated[index] * rotated[index] }
        if options.criterion == .tStatistic {
            for lag in (0...largestLag).reversed() where lag > 0 {
                let width = base + lag
                let df = Double(response.count - width)
                // The t statistic of the last column uses the final row of R.
                let t = abs(rotated[width - 1]) / sqrt(rss[width] / df)
                // ADF selects lags at a fixed two-sided 5%, independent of the unit-root test level.
                if try StudentT.survival(t, df: df) < 0.025 { return lag }
            }
            return 0
        }
        let n = Double(response.count)
        let penalty = options.criterion == .bic ? log(n) : 2
        func score(_ lag: Int) -> Double {
            let width = base + lag
            return n * log(rss[width] / n) + Double(width) * penalty
        }
        return (0...largestLag).min { score($0) < score($1) } ?? 0
    }

    private static func diagnostic(_ series: PlotSeries, data: [Double], name: String, id: String, offset: Int,
                                   cancellation: () throws -> Void) throws -> Diagnostic {
        guard data.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let title = series == .original ? name : "Δ \(name)"
        let column = Column(id: id, name: title, kind: .numeric, values: data.map(Cell.number))
        var plotOptions = TimeSeriesPlot.Options()
        plotOptions.timeAxis.start = offset + 1
        plotOptions.title = series.title
        let plot = try TimeSeriesPlot.build([column], options: plotOptions, cancellation: cancellation)
        var acf: SeriesCorrelations.Result?, pacf: SeriesCorrelations.Result?
        if data.contains(where: { $0 != data[0] }) {
            var aligned = column
            aligned.values = Array(repeating: .missing, count: offset) + column.values
            acf = try SeriesCorrelations.fit(.autocorrelation, first: aligned, cancellation: cancellation)
            pacf = try SeriesCorrelations.fit(.partial, first: aligned, cancellation: cancellation)
        }
        return Diagnostic(series: series, seriesPlot: plot, autocorrelation: acf, partialAutocorrelation: pacf)
    }
}

extension AugmentedDickeyFuller.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        var tables: [MinitabProjectTable] = []
        if options.showMethod {
            tables.append(.init(section: nil, title: "Метод",
                                headers: ["Максимальный лаг", "Критерий выбора", "Дополнительные члены",
                                          "Выбранный лаг", "Наблюдений в ряду", "Строк в регрессии"],
                                rows: [[.number(Double(maximumLag)), .text(options.criterion.title), .text(options.terms.title),
                                        .number(Double(selectedLag)), .number(Double(sampleCount)), .number(Double(regressionRows))]]))
        }
        if options.showTest {
            var headers = ["Статистика", "p-значение", "Значимость, %"]
            var values: [Cell] = [.number(statistic), .number(pValue), .number(100 * options.significance)]
            if let criticalValue {
                headers.append("Критическое значение")
                values.append(.number(criticalValue))
            }
            headers.append("Единичный корень")
            values.append(.text(rejectUnitRoot ? "H₀ отклоняется" : "Недостаточно данных для отклонения H₀"))
            tables.append(.init(section: nil, title: "Проверка единичного корня", headers: headers, rows: [values]))
        }
        for plot in plots {
            for diagnostic in [plot.autocorrelation, plot.partialAutocorrelation].compactMap({ $0 }) {
                tables.append(.init(section: nil, title: "\(plot.series.title) · \(diagnostic.method.rawValue)",
                                    headers: ["Лаг", diagnostic.method.rawValue, "Граница ±"],
                                    rows: diagnostic.values.map {
                                        [.number(Double($0.lag)), .number($0.coefficient), $0.limit.map(Cell.number) ?? .missing]
                                    }))
            }
        }
        return tables
    }
}
