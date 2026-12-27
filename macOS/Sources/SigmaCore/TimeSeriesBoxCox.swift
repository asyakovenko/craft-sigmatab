import Foundation

public enum TimeSeriesBoxCox {
    public static let title = "Преобразование Бокса — Кокса"

    public enum Mode: Codable, Equatable, Sendable {
        case automatic(lower: Double, upper: Double)
        case fixed(Double)

        var valid: Bool {
            switch self {
            case .automatic(let lower, let upper): lower >= -5 && upper <= 5 && lower < upper
            case .fixed(let lambda): (-5...5).contains(lambda)
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var period: Int?
        public var mode: Mode
        public var showMethod: Bool
        public var showPlots: Bool

        public init(period: Int? = nil, mode: Mode = .automatic(lower: -1, upper: 2),
                    showMethod: Bool = true, showPlots: Bool = true) {
            self.period = period
            self.mode = mode
            self.showMethod = showMethod
            self.showPlots = showPlots
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let columnID: String
        public let series: String
        public let options: Options
        public let firstRow: Int
        public let lastRow: Int
        public let rowCount: Int
        public let sampleCount: Int
        public let optimal: Double?
        public let lambda: Double
        public let usedBlocks: Int?
        public let transformed: Column?
        public let plot: TimeSeriesPlot.Result?

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: TimeSeriesBoxCox.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [series], metrics: [], boxCoxTimeSeries: self)
        }

        public func inputsAreUnchanged(from source: Worksheet, to destination: Worksheet) -> Bool {
            var ids = [columnID]
            if case .stamps(let columns)? = plot?.options.timeAxis.scale { ids += columns.map(\.id) }
            return source.id == destination.id && ids.allSatisfy { id in
                guard let old = source.columns.first(where: { $0.id == id }) else { return false }
                return old == destination.columns.first(where: { $0.id == id })
            }
        }

        func validate() throws {
            let error = SigmaError.invalid("Повреждён сохранённый результат преобразования Бокса — Кокса.")
            guard (1...WorkbookReading.maxCells).contains(rowCount), (1...rowCount).contains(firstRow),
                  (firstRow...rowCount).contains(lastRow), (1...lastRow - firstRow + 1).contains(sampleCount),
                  options.mode.valid, options.period.map({ $0 >= 2 && $0 <= (lastRow - firstRow + 1) / 2 }) ?? true,
                  (transformed == nil) == (lambda == 1), (plot != nil) == options.showPlots else { throw error }
            switch options.mode {
            case .fixed(let value):
                guard value == lambda, usedBlocks == nil, optimal == nil else { throw error }
            case .automatic(let lower, let upper):
                guard let optimal, (lower...upper).contains(optimal), lambda == rounded(optimal),
                      let usedBlocks, usedBlocks >= 2,
                      usedBlocks <= sampleCount / (options.period ?? 2) else { throw error }
            }
            if let transformed {
                guard transformed.kind == .numeric, transformed.values.count == rowCount,
                      transformed.values.enumerated().allSatisfy({ index, cell in
                          if cell == .missing { return true }
                          return (firstRow...lastRow).contains(index + 1) && cell.number?.isFinite == true
                      }), transformed.values.count(where: { $0 != .missing }) == sampleCount,
                      transformed.values[firstRow - 1] != .missing, transformed.values[lastRow - 1] != .missing else { throw error }
            }
            if let plot {
                guard plot.rowCount == rowCount, plot.options.layout == .separate, plot.options.preserveGaps,
                      plot.series.count == (transformed == nil ? 1 : 2), plot.series.first?.name == "Исходный ряд · \(series)",
                      transformed.map({ plot.series.last?.values == $0.values }) ?? true else { throw error }
                try plot.validate()
            }
        }
    }

    public static func fit(_ column: Column, options: Options = .init(), stamp: Column? = nil,
                           cancellation: () throws -> Void = {}) throws -> Result {
        try cancellation()
        let values = column.sampleNumbers
        guard column.kind == .numeric, let start = values.firstIndex(where: { $0 != nil }),
              let end = values.lastIndex(where: { $0 != nil }) else {
            throw SigmaError.invalid("Выберите числовой ряд с наблюдениями.")
        }
        let observations = values.compactMap { $0 }
        guard values.count <= WorkbookReading.maxCells, observations.allSatisfy({ $0 > 0 && $0.isFinite }) else {
            throw SigmaError.invalid("Для преобразования все наблюдения должны быть конечными положительными числами.")
        }
        let maxPeriod = (end - start + 1) / 2
        if let period = options.period, period < 2 || period > maxPeriod {
            throw SigmaError.invalid(maxPeriod < 2 ? "Для сезонного периода нужны хотя бы четыре строки ряда."
                                      : "Сезонный период должен быть от 2 до \(maxPeriod).")
        }
        guard options.mode.valid else { throw SigmaError.invalid("Укажите λ или возрастающие границы поиска от −5 до 5.") }
        var estimate: Double?, usedBlocks: Int?
        let lambda: Double
        switch options.mode {
        case .fixed(let value): lambda = value
        case .automatic(let lower, let upper):
            let solution = try optimal(values, period: options.period ?? 2, lower: lower, upper: upper,
                                       cancellation: cancellation)
            estimate = solution.estimate
            usedBlocks = solution.blocks
            lambda = rounded(solution.estimate)
        }
        let transformed: Column?
        if lambda == 1 {
            transformed = nil
        } else {
            let cells = try values.enumerated().map { index, value -> Cell in
                if index.isMultiple(of: 1_024) { try cancellation() }
                guard let value else { return .missing }
                let result = transforms(value, lambda: lambda)
                guard result.isFinite else { throw Statistics.rangeError }
                return .number(result)
            }
            transformed = Column(id: "", name: "Бокс — Кокс · \(column.name)", kind: .numeric,
                                 values: cells, storedRowCount: values.count)
        }
        var plot: TimeSeriesPlot.Result?
        if options.showPlots {
            var settings = TimeSeriesPlot.Options()
            settings.preserveGaps = true
            settings.showLegend = false
            settings.title = ""
            if let stamp {
                guard stamp.dataRowCount == values.count else {
                    throw SigmaError.invalid("Столбец меток и временной ряд должны иметь одинаковую длину.")
                }
                settings.timeAxis = .init(scale: .stamps([stamp]))
            }
            var original = column
            original.id = "C1"
            original.name = "Исходный ряд · \(column.name)"
            var graphColumns = [original]
            if let transformed {
                var graph = transformed
                graph.id = "C2"
                graph.name = "Преобразованный ряд"
                graphColumns.append(graph)
            }
            plot = try TimeSeriesPlot.build(graphColumns, options: settings, cancellation: cancellation)
        }
        return Result(columnID: column.id, series: column.name, options: options, firstRow: start + 1, lastRow: end + 1,
                      rowCount: values.count, sampleCount: observations.count, optimal: estimate, lambda: lambda,
                      usedBlocks: usedBlocks, transformed: transformed, plot: plot)
    }

    static func optimal(_ values: [Double?], period: Int, lower: Double, upper: Double,
                        cancellation: () throws -> Void) throws -> (estimate: Double, blocks: Int) {
        let blocksError = SigmaError.invalid("Для выбора λ нужны как минимум два полных блока данных.")
        guard period >= 2, values.count / period >= 2 else { throw blocksError }
        let count = values.count / period
        let start = values.count % period
        var blocks = [(logMean: Double, logDeviation: Double)]()
        var origin: (exponent: Int, mean: Double, deviation: Double)?
        for block in 0..<count {
            if block.isMultiple(of: 1_024) { try cancellation() }
            let range = (start + block * period)..<(start + (block + 1) * period)
            let observations = values[range].compactMap { $0 }
            guard observations.count == period, let peak = observations.max() else { continue }
            // A power of two preserves adjacent observations while keeping the variance in range.
            let scale = Double(sign: .plus, exponent: peak.exponent, significand: 1)
            let sample = try Statistics.sampleMoments(observations.map { $0 / scale }).summary
            guard sample.variance > 0 else {
                blocks.append((0, -.infinity))
                continue
            }
            let deviation = sqrt(sample.variance)
            // The score uses only ratios. Cancel the common scale before taking logarithms.
            if let origin {
                let shift = Double(peak.exponent - origin.exponent) * log(2.0)
                blocks.append((shift + log(sample.mean / origin.mean), shift + log(deviation / origin.deviation)))
            } else {
                origin = (peak.exponent, sample.mean, deviation)
                blocks.append((0, 0))
            }
        }
        guard blocks.count >= 2 else { throw blocksError }
        guard origin != nil else {
            throw SigmaError.invalid("Для выбора λ нужна вариация внутри сезонных блоков.")
        }
        // For two varying blocks the minimum equalizes their adjusted standard deviations.
        if blocks.count == 2, blocks[1].logMean != 0, blocks[1].logDeviation.isFinite {
            try cancellation()
            let estimate = 1 - blocks[1].logDeviation / blocks[1].logMean
            return (min(upper, max(lower, estimate)), 2)
        }
        func score(_ lambda: Double) throws -> Double {
            try cancellation()
            let logs = blocks.map { $0.logDeviation + (lambda - 1) * $0.logMean }
            let maximum = logs.max() ?? 0
            let scaled = logs.map { exp($0 - maximum) }
            let mean = scaled.reduce(0, +) / Double(blocks.count)
            let squaredRelativeDeviations = scaled.reduce(0) { sum, value in
                let delta = value / mean - 1
                return sum + delta * delta
            }
            return squaredRelativeDeviations
        }
        let grid = (0...24).map { lower + (upper - lower) * Double($0) / 24 }
        let scores = try grid.map(score)
        let best = scores.indices.min { scores[$0] < scores[$1] } ?? 0
        var lo = grid[max(0, best - 1)], hi = grid[min(grid.count - 1, best + 1)]
        let golden = (sqrt(5.0) - 1) / 2
        var left = hi - golden * (hi - lo), right = lo + golden * (hi - lo)
        var a = try score(left), b = try score(right)
        for _ in 0..<55 where hi - lo > 1e-9 {
            if a <= b {
                hi = right; right = left; b = a
                left = hi - golden * (hi - lo); a = try score(left)
            } else {
                lo = left; left = right; a = b
                right = lo + golden * (hi - lo); b = try score(right)
            }
        }
        let candidate = (lo + hi) / 2
        return (try score(candidate) < scores[best] ? candidate : grid[best], blocks.count)
    }

    static func rounded(_ estimate: Double) -> Double {
        if (0.25..<0.75).contains(estimate) { return 0.5 }
        let rounded = estimate.rounded(.toNearestOrAwayFromZero)
        return rounded == 0 ? 0 : rounded
    }

    static func transforms(_ value: Double, lambda: Double) -> Double {
        if lambda == 0 { return log(value) }
        return (lambda < 0 ? -1 : 1) * pow(value, lambda)
    }

    static func inverse(_ value: Double, lambda: Double, variance: Double = 0) -> Double? {
        let result: Double
        if lambda == 0 {
            result = exp(value) * (1 + variance / 2)
        } else {
            let power = lambda < 0 ? -value : value
            guard power > 0 else { return nil }
            let adjustment = variance == 0 ? 1 : 1 + variance * (1 - lambda) / (2 * pow(lambda * value, 2))
            result = pow(power, 1 / lambda) * adjustment
        }
        return result.isFinite && result > 0 ? result : nil
    }
}

extension TimeSeriesBoxCox.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        var headers = ["Наблюдения"]
        var values: [Cell] = [.number(Double(sampleCount))]
        if options.showMethod {
            if let period = options.period ?? usedBlocks.map({ _ in 2 }) {
                headers.append("Сезонный период")
                values.append(.number(Double(period)))
            }
            if case .automatic(let lower, let upper) = options.mode, let usedBlocks, let optimal {
                headers += ["Полные блоки", "Минимум λ", "Максимум λ", "Оптимальное λ", "Округлённое λ"]
                values += [.number(Double(usedBlocks)), .number(lower), .number(upper), .number(optimal), .number(lambda)]
            } else {
                headers.append("Заданное λ")
                values.append(.number(lambda))
            }
        }
        headers.append("Преобразование")
        let formula = lambda == 0 ? "ln(x)" : lambda == 1 ? "x" : "\(lambda < 0 ? "−" : "")x^(\(lambda))"
        values.append(.text(formula))
        return [.init(section: nil, title: options.showMethod ? "Метод" : "Сравнение рядов", headers: headers, rows: [values])]
    }
}
