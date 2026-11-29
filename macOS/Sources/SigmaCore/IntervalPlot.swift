import Foundation

enum IntervalPlot {
    static let title = "Интервальный график"

    enum Bars {
        case confidence(Double)
        case standardError(Double)
    }

    enum Layout { case separate, panels, overlay }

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
        var layout = Layout.separate
        var splitBy = false
        var sameY = false
        var panelLayout = MinitabProjectGraph.IndividualValuePlot.PanelLayout()
    }

    private struct Batch {
        let response: Column
        let panel: [Cell]
        let samples: [Sample]
    }

    private struct GraphKey: Hashable {
        let response: String?
        let panel: [Cell]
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

    static func report(_ responses: [Column], factors: [Column], by: [Column], frequencies: [Column], sheet: Worksheet,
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
        let grouping = by + factors
        let order = grouping.map {
            Dictionary(($0.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        }
        func precedes(_ a: [Cell], _ b: [Cell]) -> Bool {
            guard let index = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
            if a[index] == .missing || b[index] == .missing { return a[index] != .missing }
            let x = order[index][a[index]] ?? Int.max, y = order[index][b[index]] ?? Int.max
            return x == y ? Cell.levelPrecedes(a[index], b[index]) : x < y
        }
        let sources = responses + grouping + frequencies
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: responses.map(\.name), parameters: [], metrics: [])
        var tables: [MinitabProjectTable] = []
        var graphs: [MinitabProjectGraph] = []
        var batches: [Batch] = []
        func name(_ levels: [Cell], columns: [Column]) -> String {
            zip(columns, levels).map { $1 == .missing ? "*" : $0.displayText(for: $1) }.joined(separator: " · ")
        }
        for (number, response) in responses.enumerated() {
            let freq = frequencies.count == 1 ? frequencies.first : (frequencies.isEmpty ? nil : frequencies[number])
            var data: [[Cell]: [Observation]] = [:]
            for (row, item) in response.values.enumerated() {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard let value = item.number else { continue }
                let levels = grouping.map { column -> Cell in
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
            guard !data.isEmpty else { throw SigmaError.invalid("Для интервального графика нужны наблюдения.") }
            let levels = data.keys.sorted(by: precedes)
            let byLevels = Dictionary(grouping: levels) { Array($0.prefix(by.count)) }
            var seen = Set<[Cell]>()
            for level in levels {
                let panel = Array(level.prefix(by.count))
                guard seen.insert(panel).inserted, let members = byLevels[panel] else { continue }
                let samples = try members.map { member in
                    let label = name(Array(member.dropFirst(by.count)), columns: factors)
                    return try Sample(label: label.isEmpty ? response.name : label, observations: data[member]!)
                }
                batches.append(.init(response: response, panel: panel, samples: samples))
            }
        }
        let keys = batches.map {
            GraphKey(response: options.layout == .separate ? $0.response.id : nil, panel: options.splitBy ? $0.panel : [])
        }
        let parts = Dictionary(grouping: batches.indices, by: { keys[$0] })
        var graphsSeen = Set<GraphKey>()
        for key in keys where graphsSeen.insert(key).inserted {
            guard let indices = parts[key], let index = indices.first else { continue }
            let first = batches[index].response
            var chartBatches = indices.map { batches[$0] }
            if options.panelLayout.variablesFirst == false {
                chartBatches.sort { precedes($0.panel, $1.panel) }
            }
            let date = first.kind == .dateSerial ? first.dateDisplay ?? .dateTime : nil
            guard chartBatches.allSatisfy({ ($0.response.kind == .dateSerial ? $0.response.dateDisplay ?? .dateTime : nil) == date }) else {
                throw SigmaError.invalid("Для общего графика выберите переменные с одинаковым форматом дат или числовые переменные.")
            }
            let family = options.bonferroni ? Double(chartBatches.reduce(0) { $0 + $1.samples.count }) : 1
            let tail = (1 - confidence) / family / (options.side == 0 ? 2 : 1)
            let panelName = name(key.panel, columns: by)
            let multipleResponses = Set(chartBatches.map { $0.response.id }).count > 1
            let titleParts = [title, multipleResponses ? "" : first.name, panelName].filter { !$0.isEmpty }
            let graphTitle = options.title ?? titleParts.joined(separator: " · ")
            let valueAxis = options.valueAxis ?? (multipleResponses ? "Значение" : first.name)
            let categoryAxis = options.categoryAxis ?? (factors.isEmpty ? "Переменная" : factors.map(\.name).joined(separator: " · "))
            var overlayPanels: [[Cell]: Int] = [:]
            var rows: [[Cell]] = []
            var panelNames: [String] = []
            var panelGroups: [[MinitabProjectGraph.IndividualValuePlot.Group]] = []
            let showPanelLabels = !by.isEmpty && !options.splitBy || options.layout == .panels && multipleResponses
            for batch in chartBatches {
                try cancellation()
                let panelLevel = options.splitBy ? "" : name(batch.panel, columns: by)
                let responseLevel = options.layout == .panels && multipleResponses ? batch.response.name : ""
                let panelLabel = [responseLevel, panelLevel].filter { !$0.isEmpty }.joined(separator: " · ")
                let overlay = options.layout == .overlay && multipleResponses
                let panelIndex: Int
                if overlay, let previous = overlayPanels[batch.panel] {
                    panelIndex = previous
                } else {
                    panelIndex = panelNames.count
                    panelNames.append(panelLabel)
                    panelGroups.append([])
                    if overlay { overlayPanels[batch.panel] = panelIndex }
                }
                let pooledDF = batch.samples.reduce(0) { $0 + $1.n - 1 }
                let pooledVariance = pooledDF > 0
                    ? batch.samples.reduce(0) { $0 + $1.variance * (($1.n - 1) / pooledDF) } : 0
                func display(_ point: Double?) -> Cell {
                    guard let point else { return .missing }
                    if let date, let text = WorksheetDates.format(point, as: date) { return .text(text) }
                    return .number(point)
                }
                for sample in batch.samples {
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
                    let label = overlay && !factors.isEmpty ? batch.response.name + " · " + sample.label : sample.label
                    panelGroups[panelIndex].append(.init(label: label, values: [sample.mean], mean: sample.mean,
                        confidenceInterval: interval, series: overlay ? batch.response.name : nil))
                    let panelColumns: [Cell] = showPanelLabels ? [.text(panelLabel)] : []
                    rows.append(panelColumns + [.text(label), .number(sample.n), display(sample.mean), display(lower), display(upper)])
                }
            }
            let panels = zip(panelNames, panelGroups).map { MinitabProjectGraph.IndividualValuePlot.Panel(label: $0, groups: $1) }
            guard options.panelLayout.isValid(for: panels.count) else {
                throw SigmaError.invalid("В сетке RC недостаточно мест для панелей графика.")
            }
            let intervalTitle: String
            if let multiplier {
                intervalTitle = "Стандартная ошибка × \(multiplier.formatted())"
            } else {
                let method = options.bonferroni ? "Интервалы Бонферрони" : "Доверительные интервалы"
                intervalTitle = "\(method) · \(confidence.formatted(.percent))"
            }
            let headers = (showPanelLabels ? ["Панель"] : []) + ["Группа", "N", "Среднее", "Нижняя граница", "Верхняя граница"]
            tables.append(.init(section: graphTitle, title: intervalTitle, headers: headers, rows: rows))
            let plot = MinitabProjectGraph.IndividualValuePlot(categoryAxis: categoryAxis, valueAxis: valueAxis,
                    panels: panels, showsIndividualSymbols: false, reference: options.reference,
                    errorBarMultiplier: multiplier, valueDateDisplay: date,
                    panelLayout: options.panelLayout == .init() ? nil : options.panelLayout)
            guard plot.isValid else { throw Statistics.rangeError }
            var graph = MinitabProjectGraph(title: graphTitle)
            graph.individualValuePlots = [plot]
            graphs.append(graph)
        }
        if options.sameY {
            let bounds = graphs.flatMap { $0.individualValuePlots ?? [] }.flatMap { plot in
                plot.panels.flatMap(\.groups).flatMap { [$0.mean, $0.confidenceInterval?.lower, $0.confidenceInterval?.upper].compactMap { $0 } }
                    + [plot.reference].compactMap { $0 }
            }
            guard let minValue = bounds.min(), let maxValue = bounds.max(), (maxValue - minValue).isFinite else {
                throw Statistics.rangeError
            }
            for i in graphs.indices {
                graphs[i].individualValuePlots?[0].valueRange = minValue...maxValue
            }
        }
        run.minitabTables = tables
        run.minitabGraphs = graphs
        run.minitabSourceColumns = sources.map(\.id)
        run.minitabCommandLines = command
        return run
    }
}
