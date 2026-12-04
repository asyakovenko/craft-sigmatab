import Foundation

public enum DescriptiveStatistics {
    public static let title = "Описательная статистика"

    public enum Metric: String, CaseIterable, Codable, Sendable {
        case n = "N", missing = "NMISS", count = "COUNT", cumulativeN = "CUMN"
        case percent = "PERCENT", cumulativePercent = "CUMPERCENT"
        case mean = "MEAN", standardError = "SEMEAN", deviation = "STDEV", variance = "VARIANCE"
        case coefficient = "CVARIATION", trimmedMean = "TRMEAN", sum = "SUMS", minimum = "MIN"
        case lowerQuartile = "QONE", median = "MEDIAN", upperQuartile = "QTHREE", maximum = "MAX"
        case range = "RANGE", interquartileRange = "IQRANGE", squares = "SSQ"
        case skewness = "SKEWNESS", kurtosis = "KURTOSIS", mssd = "MSSD", mode = "MODE"

        init?(command: String) {
            switch command {
            case "NMISSING": self = .missing
            case "STDEVIATION": self = .deviation
            case "SUM": self = .sum
            case "MINIMUM": self = .minimum
            case "MAXIMUM": self = .maximum
            case "Q1": self = .lowerQuartile
            case "Q3": self = .upperQuartile
            case "IQR": self = .interquartileRange
            default:
                guard let metric = Self.allCases.first(where: { $0.rawValue == command || $0.rawValue.prefix(4) == command })
                else { return nil }
                self = metric
            }
        }

        var keys: [String] {
            switch self {
            case .lowerQuartile: ["Q1"]
            case .upperQuartile: ["Q3"]
            case .interquartileRange: ["IQR"]
            case .mode: ["MODE", "MODECOUNT"]
            default: [rawValue]
            }
        }

        var headers: [String] {
            switch self {
            case .n: ["N"]
            case .missing: ["N*"]
            case .count: ["Total Count"]
            case .cumulativeN: ["CumN"]
            case .percent: ["Percent"]
            case .cumulativePercent: ["CumPct"]
            case .mean: ["Mean"]
            case .standardError: ["SE Mean"]
            case .deviation: ["StDev"]
            case .variance: ["Variance"]
            case .coefficient: ["CoefVar"]
            case .trimmedMean: ["TrMean"]
            case .sum: ["Sum"]
            case .minimum: ["Minimum"]
            case .lowerQuartile: ["Q1"]
            case .median: ["Median"]
            case .upperQuartile: ["Q3"]
            case .maximum: ["Maximum"]
            case .range: ["Range"]
            case .interquartileRange: ["IQR"]
            case .squares: ["Sum of Squares"]
            case .skewness: ["Skewness"]
            case .kurtosis: ["Kurtosis"]
            case .mssd: ["MSSD"]
            case .mode: ["Mode", "N for Mode"]
            }
        }

        public var label: String { headers[0] }
    }

    public enum Graph: String, CaseIterable, Codable, Sendable {
        case histogram = "GHISTOGRAM", normalHistogram = "GNHISTOGRAM"
        case individual = "GINDPLOT", boxplot = "GBOXPLOT", summary = "GSUMMARY"

        init?(command: String) {
            guard let graph = Self.allCases.first(where: { $0.rawValue == command || $0.rawValue.prefix(4) == command })
            else { return nil }
            self = graph
        }

        public var label: String {
            switch self {
            case .histogram: "Гистограмма"
            case .normalHistogram: "Гистограмма с нормальной кривой"
            case .individual: CategoryPlots.Kind.individual.title
            case .boxplot: CategoryPlots.Kind.boxplot.title
            case .summary: GraphicalSummary.title
            }
        }
    }

    public static let defaults: Set<Metric> = [.n, .missing, .mean, .standardError, .deviation,
                                               .minimum, .lowerQuartile, .median, .upperQuartile, .maximum]

    static func reports(in sheet: Worksheet, responses: [Column], groups: [Column], metrics: Set<Metric>,
                        graphs: Set<Graph>, includeMissing: Bool, command: String,
                        cancellation: () throws -> Void) throws -> [AnalysisRun] {
        guard !responses.isEmpty, responses.allSatisfy({ $0.kind == .numeric }),
              Set(groups.map(\.id)).count == groups.count else {
            throw SigmaError.invalid("Для DESCRIBE выберите числовые переменные и разные столбцы группировки.")
        }
        if !groups.isEmpty, Set((responses + groups).map(\.dataRowCount)).count != 1 {
            throw SigmaError.invalid("Для DESCRIBE с BY столбцы должны иметь одинаковую длину.")
        }
        let groups = groups.map { column in
            var result = column
            if result.kind == .text, result.levelOrder == nil {
                var seen = Set<Cell>()
                result.levelOrder = result.values.filter { $0 != .missing && seen.insert($0).inserted }
            }
            return result
        }
        let metrics = Metric.allCases.filter(metrics.contains)
        let keys = metrics.flatMap(\.keys)
        let groupOutputs = groups.isEmpty ? [] : ["GVALUES"]
        let columns = try StoredStatistics.columns(sources: responses, groups: groups, requests: groupOutputs + keys,
            includeMissing: includeMissing, omitEmpty: true, expand: false, cancellation: cancellation)
        let rowCount = columns.first?.values.count ?? 0
        var rows: [[Cell]] = []
        for (index, response) in responses.enumerated() {
            for group in 0..<rowCount {
                try cancellation()
                let levels = groups.indices.map { i -> Cell in
                    let value = columns[i].values[group]
                    return groups[i].kind == .dateSerial && value != .missing ? .text(groups[i].displayText(for: value)) : value
                }
                let values = keys.indices.map { columns[groups.count + $0 * responses.count + index].values[group] }
                rows.append([.text(response.name)] + levels + values)
            }
        }
        let headers = ["Переменная"] + groups.map(\.name) + metrics.flatMap(\.headers)
        let lines = command.components(separatedBy: .newlines)
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: responses.map(\.name),
                                 parameters: groups.map(\.name), metrics: [])
        report.minitabTables = [.init(section: nil, title: nil, headers: headers, rows: rows)]
        report.minitabCommandLines = lines
        report.minitabSourceColumns = (responses + groups).map(\.id)
        var extras: [AnalysisRun] = []
        var figures: [MinitabProjectGraph] = []
        for graph in Graph.allCases where graphs.contains(graph) {
            switch graph {
            case .histogram, .normalHistogram:
                for response in responses {
                    figures.append(try histogram(graph, sheet: sheet, response: response, groups: groups,
                                                  includeMissing: includeMissing, cancellation: cancellation))
                }
            case .individual, .boxplot:
                var options = CategoryPlots.Options()
                options.omitMissing = !includeMissing
                let result = try CategoryPlots.report(graph == .individual ? .individual : .boxplot,
                    responses: responses, factors: groups, by: [], frequencies: [], options: options,
                    source: sheet, command: lines, cancellation: cancellation)
                figures += result.minitabGraphs ?? []
            case .summary:
                extras += try GraphicalSummary.reports(sheet: sheet, responses: responses, groups: groups,
                                                        confidence: 0.95, command: command, cancellation: cancellation).map(\.report)
            }
        }
        report.minitabGraphs = figures.isEmpty ? nil : figures
        return [report] + extras
    }

    private static func histogram(_ graph: Graph, sheet: Worksheet, response: Column, groups: [Column],
                                  includeMissing: Bool, cancellation: () throws -> Void) throws -> MinitabProjectGraph {
        let fit = graph == .normalHistogram ? HistogramAnalysis.NormalFit() : nil
        let runs = try HistogramAnalysis.reports(in: sheet, columns: [response], groups: groups,
                                                  omitMissingGroups: !includeMissing, normalFit: fit, cancellation: cancellation)
        let panels: [MinitabProjectGraph.Histogram.Panel]
        if fit != nil {
            let groups = runs.compactMap { $0.minitabTables?.first.flatMap(FittedHistogram.init(table:)) }.flatMap(\.groups)
            panels = groups.map { group in
                let low = group.bins.first!.lower, high = group.bins.last!.upper
                let step = (high - low) / 200
                var points: [MinitabProjectGraph.Histogram.Panel.Point] = []
                if group.deviation ?? 0 > 0 {
                    let width = group.bins[0].upper - group.bins[0].lower
                    for i in 0...200 {
                        let x = i == 200 ? high : low + Double(i) * step
                        let y = group.normalDensity(at: x) * width * Double(group.count)
                        if y.isFinite, points.last.map({ x > $0.x }) != false {
                            points.append(.init(x: x, y: y))
                        }
                    }
                }
                return .init(label: group.label, bins: group.bins, fit: points)
            }
        } else {
            panels = runs.map { run in
                .init(label: run.parameters.joined(separator: " · "), bins: run.histogram, fit: [])
            }
        }
        let histogram = MinitabProjectGraph.Histogram(xAxis: response.name, yAxis: "Частота", panels: panels, sharedY: true)
        guard histogram.isValid else { throw Statistics.rangeError }
        return MinitabProjectGraph(title: "\(graph.label) · \(response.name)", histograms: [histogram])
    }
}
