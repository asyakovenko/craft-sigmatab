import Foundation

public enum OneSampleEquivalence {
    public static let title = "Одновыборочный тест эквивалентности"
    static let plotSection = "Craft SigmaTab · Интервал эквивалентности"

    struct Options {
        var lower: Double?
        var upper: Double?
        var relative = false
        var alpha = 0.05
        var alternateInterval = false
    }

    enum Table: String, CaseIterable {
        case method = "TMETHOD", descriptive = "TDSTATISTICS", difference = "TDMEAN", test = "TTEST"
    }

    // TOST accepts equality. Keep a tail strictly above alpha on that
    // side even when rounding to binary64 would produce alpha itself.
    static func differenceTail(_ statistic: Double, lower: Bool, df: Double, alpha: Double,
                               distance: Double, residual: Double, limit: Double, error: Double,
                               critical: Double, interval: inout (Double, Double)?,
                               moments: (Double) throws -> (Decimal, Decimal?)) throws -> Double {
        let p = try StudentT.survival(lower ? statistic : -statistic, df: df)
        guard abs(p - alpha) <= 1e-8 * alpha, statistic != 0,
              let level = Decimal(string: String(alpha), locale: Locale(identifier: "en_US_POSIX")) else { return p }
        let unit = error.binade
        let delta = NormalCapability.distance(distance, limit, residual)
        let high = delta.high / unit, low = delta.low / unit
        guard high.isFinite, low.isFinite else { throw Statistics.rangeError }
        let (variance, pairDistance) = try moments(unit)
        let difference = pairDistance ?? ((EqualVariances.decimal(high) + EqualVariances.decimal(low)) * Decimal(delta.shift == 0 ? 1 : 4))
        let se = Statistics.decimalRoot(variance)
        guard se > 0 else { throw Statistics.rangeError }
        if difference == 0 { return 0.5 }
        let area = try EqualVariances.tBoundary(abs(difference) / se, df: Decimal(df)).area / 2
        let tail = lower == (difference > 0) ? area : 1 - area
        guard let rounded = Double(tail.description), (0...1).contains(rounded) else { throw Statistics.rangeError }
        // Use the same centered moments for the interval as for the near-threshold
        // tail. The bound is the origin of the contrast, not a clamp on the result.
        let origin = limit / unit
        if critical > 0, abs(origin) <= 1e36 {
            let margin = try Statistics.refinedTMargin(critical, error: se, df: Decimal(df), area: 2 * level)
            let center = EqualVariances.decimal(origin) + difference
            guard let lo = Double((center - margin).description), let hi = Double((center + margin).description) else { throw Statistics.rangeError }
            interval = (lo * unit, hi * unit)
        }
        return rounded == alpha && tail > level ? alpha.nextUp : rounded
    }

    static func squares(_ values: [Double], count: Int, deviation: Double, unit: Double) throws -> Decimal {
        if !values.isEmpty { return try EqualVariances.sumOfSquares(values, scale: unit, cancellation: {}) }
        let sd = EqualVariances.decimal(deviation / unit)
        return sd * sd * Decimal(count - 1)
    }

    private struct Test {
        let lower: Bool
        let limit: Double
        let statistic: Double
        let p: Double

        var null: String { "Δ " + (lower ? "≤ " : "≥ ") + AnalysisMetric.reportText(limit, precise: true) }
        var alternative: String { "Δ " + (lower ? "> " : "< ") + AnalysisMetric.reportText(limit, precise: true) }

        init(lower: Bool, limit: Double, difference: Double, residual: Double, error: Double,
             df: Double, alpha: Double, critical: Double, interval: inout (Double, Double)?,
             variance: (Double) throws -> Decimal) throws {
            self.lower = lower
            self.limit = limit
            statistic = ((difference - limit) + residual) / error
            guard statistic.isFinite else { throw Statistics.rangeError }
            p = try differenceTail(statistic, lower: lower, df: df, alpha: alpha, distance: difference,
                                   residual: residual, limit: limit, error: error,
                                   critical: critical, interval: &interval) { (try variance($0), nil) }
        }
    }

    static func report(sheet: Worksheet, column: Column?, summary: (count: Int, mean: Double, deviation: Double)?,
                       target: Double, options: Options, tables selected: Set<Table>, intervalPlot: Bool,
                       diagnostics: Set<TTestPlots.Kind>, lines: [String]) throws -> AnalysisRun {
        let values: [Double]
        let meanResidual: Double
        let sample: (count: Int, mean: Double, deviation: Double)
        if let column {
            guard column.kind == .numeric else { throw SigmaError.invalid("Для TOST укажите числовой столбец.") }
            values = try Statistics.observations(column.sampleNumbers)
            let (mean, residual) = try Statistics.sampleCenter(values)
            sample = (values.count, mean, try Statistics.sampleDeviation(values, center: mean, residual: residual))
            meanResidual = residual
        } else {
            guard let summary, diagnostics.isEmpty else {
                throw SigmaError.invalid("Гистограмма, график отдельных значений и диаграмма размаха требуют исходных наблюдений.")
            }
            values = []
            sample = summary
            meanResidual = 0
        }
        guard sample.count >= 2, sample.deviation > 0 else {
            throw SigmaError.invalid("Для TOST нужны не менее двух наблюдений и положительное стандартное отклонение.")
        }
        guard options.lower != nil || options.upper != nil else {
            throw SigmaError.invalid("Для TOST укажите LLIMIT, ULIMIT или обе границы эквивалентности.")
        }
        guard !options.relative || target > 0 else {
            throw SigmaError.invalid("При RMEAN целевое значение должно быть положительным.")
        }
        let lower = options.lower.map { options.relative ? $0 * target : $0 }
        let upper = options.upper.map { options.relative ? $0 * target : $0 }
        if let lower, let upper, lower >= upper {
            throw SigmaError.invalid("Нижняя граница эквивалентности должна быть меньше верхней.")
        }
        let alternate = options.alternateInterval && lower != nil && upper != nil
        guard options.alpha > 0, options.alpha <= (alternate ? 0.25 : 0.5) else {
            throw SigmaError.invalid(alternate ? "Для альтернативного интервала α должно быть в (0; 0,25]."
                : "Уровень значимости α должен быть в (0; 0,5].")
        }
        let contrast = NormalCapability.distance(sample.mean, target, meanResidual)
        guard contrast.shift == 0 else { throw Statistics.rangeError }
        let difference = contrast.high
        let standardError = sample.deviation / sqrt(Double(sample.count))
        guard difference.isFinite, standardError.isFinite, standardError > 0,
              lower?.isFinite != false, upper?.isFinite != false else { throw Statistics.rangeError }
        let df = Double(sample.count - 1)
        let critical = try StudentT.inverseSurvival(options.alpha, df: df)
        var interval: (Double, Double)?
        let tests = try [(true, lower), (false, upper)].compactMap { isLower, bound -> Test? in
            guard let bound else { return nil }
            return try Test(lower: isLower, limit: bound, difference: difference, residual: contrast.low,
                            error: standardError, df: df, alpha: options.alpha,
                            critical: critical, interval: &interval) { unit in
                try squares(values, count: sample.count, deviation: sample.deviation, unit: unit)
                    / Decimal(sample.count - 1) / Decimal(sample.count)
            }
        }
        let margin = critical * standardError
        let (low, high) = interval ?? (difference + (contrast.low - margin), difference + (contrast.low + margin))
        var ciLower = lower.map { _ in low }
        var ciUpper = upper.map { _ in high }
        if !alternate, let lower, let upper {
            let midpoint = lower / 2 + upper / 2
            ciLower = min(midpoint, low)
            ciUpper = max(midpoint, high)
        }
        guard ciLower?.isFinite != false, ciUpper?.isFinite != false else { throw Statistics.rangeError }
        let level = 1 - options.alpha * (alternate ? 2 : 1)
        let p = tests.map(\.p).max() ?? 1
        let passed = p <= options.alpha
        let decision: String
        if tests.count == 2 {
            decision = passed ? "Эквивалентность подтверждена" : "Эквивалентность не подтверждена"
        } else {
            decision = passed ? "Односторонняя гипотеза подтверждена" : "Односторонняя гипотеза не подтверждена"
        }
        let label = column?.name ?? "Сводные данные"
        let results = selected.isEmpty && !intervalPlot && diagnostics.isEmpty ? Set(Table.allCases) : selected
        var tables: [MinitabProjectTable] = []
        if results.contains(.method) {
            var rows: [[Cell]] = [[.text("Целевое значение"), .number(target)], [.text("Уровень значимости α"), .number(options.alpha)]]
            if let lower { rows.append(limitRow("Нижняя граница", entered: options.lower, actual: lower, relative: options.relative)) }
            if let upper { rows.append(limitRow("Верхняя граница", entered: options.upper, actual: upper, relative: options.relative)) }
            tables.append(.init(section: nil, title: "Метод", headers: ["Параметр", "Значение"], rows: rows))
        }
        if results.contains(.descriptive) {
            tables.append(.init(section: nil, title: "Описательная статистика",
                                headers: ["Выборка", "N", "Среднее", "Стандартное отклонение", "Стандартная ошибка"],
                                rows: [[.text(label), .number(Double(sample.count)), .number(sample.mean),
                                        .number(sample.deviation), .number(standardError)]]))
        }
        if results.contains(.difference) {
            let percent = Cell.number((level * 1000).rounded() / 10).text + "%"
            tables.append(.init(section: nil, title: "Разность среднего и целевого значения",
                                headers: ["Разность", "Стандартная ошибка", "Нижняя граница ДИ \(percent)",
                                          "Верхняя граница ДИ \(percent)", "Нижняя граница эквивалентности", "Верхняя граница эквивалентности"],
                                rows: [[.number(difference), .number(standardError), cell(ciLower), cell(ciUpper), cell(lower), cell(upper)]]))
        }
        if results.contains(.test) || results.contains(.difference) {
            tables.append(.init(section: nil, title: "Решение",
                                headers: ["H₀", "H₁", "p", "Результат"],
                                rows: [[.text(tests.map(\.null).joined(separator: " или ")),
                                        .text(tests.map(\.alternative).joined(separator: " и ")), .number(p), .text(decision)]]))
        }
        if results.contains(.test) {
            tables.append(.init(section: nil, title: "Проверка гипотез", headers: ["H₀", "DF", "T", "p"],
                                rows: tests.map { [.text($0.null), .number(df), .number($0.statistic), .number($0.p)] }))
        }
        if intervalPlot {
            tables.append(.init(section: plotSection, title: label, headers: Plot.headers,
                                rows: [[.number(difference), cell(ciLower), cell(ciUpper), cell(lower), cell(upper),
                                        .number(level), .text(decision)]]))
        }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: column.map { [$0.name] } ?? [], parameters: [], metrics: [])
        report.minitabCommandLines = lines
        report.minitabSourceColumns = column.map { [$0.id] }
        report.minitabTables = tables.isEmpty ? nil : tables
        report.tTestPlots = try TTestPlots.singleSample(kinds: diagnostics, label: label, values: values,
                                                        interval: (sample.mean, ciLower.map { $0 + target }, ciUpper.map { $0 + target }),
                                                        confidence: level, reference: nil)
        return report
    }

    private static func cell(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }

    private static func limitRow(_ label: String, entered: Double?, actual: Double, relative: Bool) -> [Cell] {
        guard relative, let entered else { return [.text(label), .number(actual)] }
        return [.text(label + " (" + AnalysisMetric.reportText(entered, precise: true) + " × цель)"), .number(actual)]
    }

    public struct Plot {
        static let headers = ["Разность", "Нижняя граница ДИ", "Верхняя граница ДИ",
                              "Нижний предел", "Верхний предел", "Уровень доверия", "Решение"]
        public let label: String
        public let isRatio: Bool
        public let difference: Double
        public let lower: Double?
        public let upper: Double?
        public let lowerLimit: Double?
        public let upperLimit: Double?
        public let confidence: Double
        public let decision: String

        public init?(table: MinitabProjectTable) {
            guard table.section == OneSampleEquivalence.plotSection, table.headers.count == Self.headers.count,
                  table.headers.dropFirst() == Self.headers.dropFirst(),
                  [Self.headers[0], "Отношение"].contains(table.headers[0]),
                  table.rows.count == 1, let row = table.rows.first, row.count == Self.headers.count,
                  let mean = row[0].number, let confidence = row[5].number, confidence > 0, confidence < 1,
                  case .text(let decision) = row[6] else { return nil }
            let points = row.prefix(5).compactMap(\.number)
            guard points.allSatisfy(\.isFinite), let min = points.min(), let max = points.max(),
                  (max - min).isFinite, row[1].number != nil || row[2].number != nil,
                  (row[1].number == nil) == (row[3].number == nil),
                  (row[2].number == nil) == (row[4].number == nil),
                  (row[1].number ?? -.infinity) <= (row[2].number ?? .infinity),
                  (row[3].number ?? -.infinity) < (row[4].number ?? .infinity) else { return nil }
            label = table.title ?? ""
            isRatio = table.headers[0] == "Отношение"
            difference = mean
            lower = row[1].number
            upper = row[2].number
            lowerLimit = row[3].number
            upperLimit = row[4].number
            self.confidence = confidence
            self.decision = decision
        }
    }
}
