import Foundation

enum IntervalPlot {
    static let title = "Интервальный график"

    enum Bars {
        case confidence(Double)
        case standardError(Double)
    }

    struct Options {
        var bars = Bars.confidence(0.95)
        var side = 0
        var pooled = false
        var bonferroni = false
        var omitMissing = false
        var title: String?
        var categoryAxis: String?
        var valueAxis: String?
        var reference: Double?
    }

    private struct Observation {
        let value: Double
        let weight: Double
    }

    private struct Sample {
        let label: String
        let n: Double
        let mean: Double
        let variance: Double

        init(label: String, observations: [Observation]) throws {
            let count = observations.reduce(0) { $0 + $1.weight }
            guard count > 0, count <= 9_007_199_254_740_992, let anchor = observations.first?.value else {
                throw Statistics.rangeError
            }
            let center = anchor + observations.reduce(0) { $0 + ($1.value - anchor) * ($1.weight / count) }
            let variance = count > 1 ? observations.reduce(0) {
                $0 + pow(($1.value - center) * sqrt($1.weight / (count - 1)), 2)
            } : 0
            guard center.isFinite, variance.isFinite else { throw Statistics.rangeError }
            self.label = label
            n = count
            mean = center
            self.variance = variance
        }
    }

    static func report(_ responses: [Column], factors: [Column], frequencies: [Column], sheet: Worksheet,
                       command: [String], options: Options, cancellation: () throws -> Void) throws -> AnalysisRun {
        let confidence: Double
        let multiplier: Double?
        switch options.bars {
        case .confidence(let level):
            guard level > 0, level < 1 else { throw SigmaError.invalid("Введите уровень доверия больше 0 и меньше 100%.") }
            confidence = level
            multiplier = nil
        case .standardError(let factor):
            guard factor.isFinite, factor > 0 else { throw SigmaError.invalid("Множитель стандартной ошибки должен быть положительным.") }
            confidence = 0.95
            multiplier = factor
        }
        let order = factors.map {
            Dictionary(($0.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        }
        let sources = responses + factors + frequencies
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: responses.map(\.name), parameters: [], metrics: [])
        var tables: [MinitabProjectTable] = []
        var graphs: [MinitabProjectGraph] = []
        for (number, response) in responses.enumerated() {
            let freq = frequencies.count == 1 ? frequencies.first : (frequencies.isEmpty ? nil : frequencies[number])
            var data: [[Cell]: [Observation]] = [:]
            for (row, item) in response.values.enumerated() {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard let value = item.number else { continue }
                let levels = factors.map { column -> Cell in
                    guard column.values.indices.contains(row), column.values[row] != .text("") else { return .missing }
                    return column.values[row]
                }
                if options.omitMissing, levels.contains(.missing) { continue }
                let weight: Double
                if let freq {
                    guard freq.values.indices.contains(row), let count = freq.values[row].number else { continue }
                    guard count.isFinite, count >= 0, count.rounded(.towardZero) == count else {
                        throw SigmaError.invalid("Частоты должны быть неотрицательными целыми числами.")
                    }
                    if count == 0 { continue }
                    weight = count
                } else {
                    weight = 1
                }
                data[levels, default: []].append(.init(value: value, weight: weight))
            }
            guard !data.isEmpty, data.count <= 2_048 else {
                throw SigmaError.invalid("Для интервального графика нужны наблюдения и не более 2048 групп.")
            }
            let levels = data.keys.sorted { a, b in
                guard let index = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
                if a[index] == .missing || b[index] == .missing { return a[index] != .missing }
                let x = order[index][a[index]] ?? Int.max, y = order[index][b[index]] ?? Int.max
                return x == y ? Cell.levelPrecedes(a[index], b[index]) : x < y
            }
            let samples = try levels.map { level in
                let name = zip(factors, level).map { $1 == .missing ? "*" : $0.displayText(for: $1) }.joined(separator: " · ")
                return try Sample(label: name.isEmpty ? response.name : name, observations: data[level]!)
            }
            let pooledDF = samples.reduce(0) { $0 + $1.n - 1 }
            let pooledVariance = pooledDF > 0 ? samples.reduce(0) { $0 + $1.variance * (($1.n - 1) / pooledDF) } : 0
            let family = options.bonferroni ? Double(samples.count) : 1
            let tail = (1 - confidence) / family / (options.side == 0 ? 2 : 1)
            let date = response.kind == .dateSerial ? response.dateDisplay ?? .dateTime : nil
            let name = options.title ?? "Интервальный график · \(response.name)"
            let valueAxis = options.valueAxis ?? response.name
            let categoryAxis = options.categoryAxis ?? (factors.isEmpty ? "Переменная" : factors.map(\.name).joined(separator: " · "))
            var groups: [MinitabProjectGraph.IndividualValuePlot.Group] = []
            var rows: [[Cell]] = []
            for sample in samples {
                try cancellation()
                let df = options.pooled ? pooledDF : sample.n - 1
                let variance = options.pooled ? pooledVariance : sample.variance
                var lower: Double?, upper: Double?
                var interval: MinitabProjectGraph.ConfidenceInterval?
                if df > 0 {
                    let critical = try multiplier ?? StudentT.inverseSurvival(tail, df: df)
                    let margin = critical * sqrt(variance / sample.n)
                    let low = sample.mean - margin, high = sample.mean + margin
                    guard low.isFinite, high.isFinite else { throw Statistics.rangeError }
                    lower = options.side == 1 ? nil : low
                    upper = options.side == -1 ? nil : high
                    let start = lower ?? sample.mean, end = upper ?? sample.mean
                    interval = .init(lower: min(start, end), upper: max(start, end), level: confidence)
                }
                groups.append(.init(label: sample.label, values: [sample.mean], mean: sample.mean, confidenceInterval: interval))
                func display(_ point: Double?) -> Cell {
                    guard let point else { return .missing }
                    if let date, let text = WorksheetDates.format(point, as: date) { return .text(text) }
                    return .number(point)
                }
                rows.append([.text(sample.label), .number(sample.n), display(sample.mean), display(lower), display(upper)])
            }
            let intervalTitle: String
            if let multiplier {
                intervalTitle = "Стандартная ошибка × \(multiplier.formatted())"
            } else {
                let method = options.bonferroni ? "Интервалы Бонферрони" : "Доверительные интервалы"
                intervalTitle = "\(method) · \(confidence.formatted(.percent))"
            }
            tables.append(.init(section: name, title: intervalTitle,
                                headers: ["Группа", "N", "Среднее", "Нижняя граница", "Верхняя граница"], rows: rows))
            let plot = MinitabProjectGraph.IndividualValuePlot(categoryAxis: categoryAxis, valueAxis: valueAxis,
                    panels: [.init(label: "", groups: groups)], showsIndividualSymbols: false, reference: options.reference,
                    errorBarMultiplier: multiplier, valueDateDisplay: date)
            guard plot.isValid else { throw Statistics.rangeError }
            var graph = MinitabProjectGraph(title: name)
            graph.individualValuePlots = [plot]
            graphs.append(graph)
        }
        run.minitabTables = tables
        run.minitabGraphs = graphs
        run.minitabSourceColumns = sources.map(\.id)
        run.minitabCommandLines = command
        return run
    }
}
