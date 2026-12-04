import Foundation

public enum AssistantGraphicalAnalysis {
    public static let title = "Графический анализ"
    public static let scatterPanelSection = "Assistant · Scatterplot panel"

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case histogram = "XHIST"
        case boxplot = "XBOXPLOT"
        case individual = "XINDPLOT"
        case bars = "XCHART"
        case pie = "XPIECHART"
        case pareto = "XPARETO"
        case timeSeries = "XTSPLOT"
        case scatterplot = "XPLOT"
        case screener = "XMATRIXPLOT"

        public var id: Self { self }
        public var title: String {
            switch self {
            case .histogram: "Гистограмма"
            case .boxplot: "Диаграмма размаха"
            case .individual: "График отдельных значений"
            case .bars: "Столбчатая диаграмма"
            case .pie: "Круговая диаграмма"
            case .pareto: "Диаграмма Парето"
            case .timeSeries: "График временного ряда"
            case .scatterplot: "Диаграмма рассеяния"
            case .screener: "Сравнение связей с откликом"
            }
        }

        public var categorical: Bool { self == .bars || self == .pie || self == .pareto }
        public var relationship: Bool { self == .scatterplot || self == .screener }
        public var groupLimit: Int { self == .boxplot || self == .individual || self == .scatterplot ? 2 : 1 }
        var reportTitle: String { "Помощник · " + title }
    }

    struct Options {
        var groups: [Column] = []
        var names: Column?
        var counts: [Column] = []
        var order = PieChart.Order.original
        var combine: Double?
        var noOthers = false
        var consecutive = false
        var normalCurve = false
        var percent = false
        var showCumulative = true
    }

    private struct Slice {
        let label: String
        let rows: [Int]
    }

    static func reports(_ kind: Kind, columns: [Column], options: Options, in sheet: Worksheet,
                        command: [String], cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let extra = options.groups + [options.names].compactMap { $0 } + options.counts
        guard !columns.isEmpty, Set(columns.map(\.id)).count == columns.count, columns.count <= 32,
              options.groups.count <= kind.groupLimit, Set(options.groups.map(\.id)).count == options.groups.count,
              (columns + extra).allSatisfy({ $0.dataRowCount <= WorkbookReading.maxCells }),
              kind.categorical || columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Проверьте столбцы данных и группировки графического анализа.")
        }
        let title = kind.reportTitle
        let sources = columns + extra
        var results: [AnalysisRun]
        switch kind {
        case .histogram:
            var samples: [(String, [Double])] = []
            for column in columns {
                let groups = try slices(column.dataRowCount, by: options.groups.first, cancellation: cancellation)
                for slice in groups {
                    let values = slice.rows.compactMap { column.values[$0].number }
                    if values.isEmpty { continue }
                    let label = options.groups.isEmpty ? column.name : columns.count == 1 ? slice.label : column.name + " · " + slice.label
                    samples.append((label, values))
                }
            }
            guard (1...32).contains(samples.count), samples.reduce(0, { $0 + $1.1.count }) <= WorkbookReading.maxCells else {
                throw SigmaError.invalid("Для гистограммы нужны заполненные данные и не более 32 панелей.")
            }
            let combined = samples.flatMap { $0.1 }
            let edges: [Double]
            if let automatic = HistogramAutomaticIntervals.cutpoints(for: combined) {
                edges = automatic
            } else {
                let bins = try Statistics.histogram(combined.map(Optional.some))
                edges = [bins[0].lower] + bins.map(\.upper)
            }
            let panels = try samples.map { label, values in
                let bins = try Statistics.histogram(values.map(Optional.some), cutpoints: edges)
                let curve = try options.normalCurve ? normalCurve(values, bins: bins) : []
                return MinitabProjectGraph.Histogram.Panel(label: label, bins: bins, fit: curve)
            }
            var report = base(title, sources: sources, sheet: sheet)
            var graph = MinitabProjectGraph(title: kind.title)
            graph.histograms = [.init(xAxis: columns.count == 1 ? columns[0].name : "Значение", yAxis: "Частота", panels: panels, sharedY: true)]
            report.minitabGraphs = [graph]
            report.minitabTables = [try summary(samples)]
            results = [report]
        case .boxplot, .individual:
            var settings = CategoryPlots.Options()
            settings.layout = .overlay
            settings.sameY = true
            settings.title = title
            results = [try CategoryPlots.report(kind == .boxplot ? .boxplot : .individual, responses: columns, factors: options.groups,
                                                 by: [], frequencies: [], options: settings, source: sheet, command: command,
                                                 cancellation: cancellation)]
        case .bars, .pie:
            guard options.names != nil || columns.count == 1 else {
                throw SigmaError.invalid("Для итоговых значений укажите столбец названий категорий.")
            }
            let categories = options.names ?? columns[0]
            let summaries = options.names == nil ? [nil as Column?] : columns.map(Optional.some)
            if kind == .bars {
                var report = base(title, sources: sources, sheet: sheet)
                let sets = try slices(categories.dataRowCount, by: options.groups.first, cancellation: cancellation)
                guard summaries.count * sets.count <= 64 else {
                    throw SigmaError.invalid("Для столбчатой диаграммы допустимо не более 64 панелей.")
                }
                report.minitabGraphs = try summaries.flatMap { values in
                    try sets.map { set in
                        let axis = options.groups.isEmpty ? categories : select(categories, rows: set.rows)
                        let sample = options.groups.isEmpty ? values : values.map { select($0, rows: set.rows) }
                        let part = try BarChartAnalysis.report(in: sheet, categories: axis, series: nil, response: sample,
                                                              statistic: sample == nil ? .count : .sum, cancellation: cancellation)
                        guard let bars = part.minitabGraphs?.first?.bars else { throw Statistics.rangeError }
                        let order = bars.categories.indices.sorted { lhs, rhs in
                            let a = bars.values[0][lhs] ?? 0, b = bars.values[0][rhs] ?? 0
                            if options.order == .original || a == b { return lhs < rhs }
                            return options.order == .increasing ? a < b : a > b
                        }
                        let name = [values?.name, set.label.isEmpty ? nil : set.label].compactMap { $0 }.joined(separator: " · ")
                        var amounts = order.map { bars.values[0][$0] }
                        if options.percent {
                            let values = amounts.compactMap { $0 }
                            let sum = values.reduce(0, +)
                            guard sum > 0, sum.isFinite, values.allSatisfy({ $0 >= 0 }) else {
                                throw SigmaError.invalid("Для процентов нужны неотрицательные значения с положительной суммой.")
                            }
                            amounts = amounts.map { $0.map { $0 / sum * 100 } }
                        }
                        let sorted = MinitabProjectGraph.Bars(categories: order.map { bars.categories[$0] }, labels: bars.labels,
                                                              values: [amounts], categoryAxis: bars.categoryAxis,
                                                              valueAxis: options.percent ? "Процент" : bars.valueAxis, stacked: false)
                        return MinitabProjectGraph(title: name.isEmpty ? kind.title : name, bars: sorted)
                    }
                }
                results = [report]
            } else {
                var settings = PieChart.Options()
                settings.order = options.order
                settings.combine = options.combine ?? 0
                settings.labels = [.category, .percent]
                results = try summaries.map { values in
                    var report = base(title + (summaries.count > 1 ? " · " + (values?.name ?? categories.name) : ""), sources: sources, sheet: sheet)
                    report.minitabTables = try PieChart.tables(categories: categories, summary: values, grouping: options.groups,
                                                              frequency: nil, includedRows: nil, exclude: false, options: settings,
                                                              cancellation: cancellation)
                    return report
                }
            }
        case .pareto:
            guard columns.count == 1, options.counts.count <= 32 else {
                throw SigmaError.invalid("Укажите один столбец названий дефектов.")
            }
            let counts = options.counts.isEmpty ? [nil as Column?] : options.counts.map(Optional.some)
            var settings = ParetoAnalysis.Options()
            settings.combineAfter = options.noOthers ? nil : options.combine ?? 95
            settings.showCumulative = options.showCumulative
            results = try counts.map { values in
                settings.title = title + (counts.count > 1 ? " · " + (values?.name ?? columns[0].name) : "")
                return try ParetoAnalysis.report(in: sheet, defects: columns[0], frequencies: values,
                                                 by: options.groups.first, options: settings, cancellation: cancellation)
            }
        case .timeSeries:
            let series: [Column]
            if let grouping = options.groups.first {
                guard columns.count == 1 else { throw SigmaError.invalid("Группировка требует одного столбца ряда.") }
                let source = columns[0]
                series = try slices(source.dataRowCount, by: grouping, cancellation: cancellation).enumerated().compactMap { index, slice in
                    let values = slice.rows.map { source.values[$0] }
                    guard values.contains(where: { $0.number != nil }) else { return nil }
                    return Column(id: "C\(index + 1)", name: slice.label, kind: .numeric, values: values, storedRowCount: values.count)
                }
            } else {
                series = columns
            }
            let count = series.reduce(0) { $0 + $1.dataRowCount }
            guard !series.isEmpty, series.count <= 32, !options.consecutive || count <= WorkbookReading.maxCells / series.count else {
                throw Statistics.rangeError
            }
            var offset = 0
            let plotted = options.consecutive ? series.map { source in
                let values = Array(repeating: Cell.missing, count: offset) + source.values.prefix(source.dataRowCount)
                offset += source.dataRowCount
                return Column(id: source.id, name: source.name, kind: source.kind, values: values, storedRowCount: values.count)
            } : series
            var settings = TimeSeriesPlot.Options()
            settings.layout = .overlay
            settings.preserveGaps = true
            settings.title = title
            let result = try TimeSeriesPlot.build(plotted, options: settings, cancellation: cancellation)
            results = [result.report(in: sheet, sourceColumns: sources.map(\.id))]
        case .scatterplot, .screener:
            guard kind == .scatterplot ? columns.count == 2 : columns.count >= 2 else {
                throw SigmaError.invalid("Укажите отклик Y и столбцы предикторов X.")
            }
            results = [try relationships(title, columns: columns, groups: options.groups, sheet: sheet, cancellation: cancellation)]
        }
        let cards = try checkCard(kind, columns: columns, options: options, cancellation: cancellation)
        for index in results.indices {
            var used = Set<String>()
            results[index].minitabSourceColumns = sources.map(\.id).filter { used.insert($0).inserted }
            if kind != .pareto { results[index].minitabCommandLines = command }
            results[index].minitabTables = (results[index].minitabTables ?? []) + cards
        }
        return results
    }

    private static func relationships(_ title: String, columns: [Column], groups: [Column], sheet: Worksheet,
                                      cancellation: () throws -> Void) throws -> AnalysisRun {
        let response = columns[0], predictors = columns.dropFirst()
        let count = min(response.dataRowCount, predictors.map(\.dataRowCount).max() ?? 0)
        let facets = try slices(count, by: groups.dropFirst().first, cancellation: cancellation)
        guard !facets.isEmpty, predictors.count * facets.count <= 64,
              count <= WorkbookReading.maxCells / max(1, predictors.count * 5) else { throw Statistics.rangeError }
        var tables: [MinitabProjectTable] = [], rows: [[Cell]] = []
        var options = MarginalPlot.Options()
        options.margins = .none
        options.groupColumns = Array(groups.prefix(1))
        options.regress = true
        options.regressByGroup = !options.groupColumns.isEmpty
        let q = -Statistics.normalQuantile(0.025)
        for predictor in predictors {
            for facet in facets {
                try cancellation()
                let result = try CorrelationAnalysis.calculate(response, predictor, spearman: false, quantile: q,
                                                                rows: facet.rows, cancellation: cancellation)
                guard result.count > 0 else { continue }
                let graph = try MarginalPlot.tables(x: predictor, y: response, frequency: nil, selectedRows: Set(facet.rows.map { $0 + 1 }),
                                                    exclude: false, options: options, cancellation: cancellation)
                let name = facet.label.isEmpty ? predictor.name : predictor.name + " · " + facet.label
                tables.append(.init(section: scatterPanelSection, title: name, headers: ["Панель"], rows: [[.text(name)]]))
                tables += graph
                rows.append([.text(name), .number(Double(result.count)), numeric(result.coefficient), numeric(result.probability)])
                if let group = groups.first {
                    for category in try slices(count, by: group, within: facet.rows, cancellation: cancellation) {
                        let fit = try CorrelationAnalysis.calculate(response, predictor, spearman: false, quantile: q,
                                                                    rows: category.rows, cancellation: cancellation)
                        if fit.count == 0 { continue }
                        rows.append([.text(name + " · " + category.label), .number(Double(fit.count)),
                                     numeric(fit.coefficient), numeric(fit.probability)])
                    }
                }
            }
        }
        guard !tables.isEmpty else { throw SigmaError.invalid("В столбцах нет полных пар X и Y.") }
        var report = base(title, sources: columns + groups, sheet: sheet)
        report.minitabTables = tables + [.init(section: nil, title: "Связи между переменными",
                                               headers: ["Сравнение", "Пары", "r Пирсона", "p"], rows: rows)]
        return report
    }

    private static func slices(_ count: Int, by group: Column?, within rows: [Int]? = nil,
                               cancellation: () throws -> Void) throws -> [Slice] {
        let rows = rows ?? Array(0..<count)
        guard let group else { return [Slice(label: "", rows: rows)] }
        var values: [Cell: [Int]] = [:]
        var order: [Cell] = []
        for (i, row) in rows.enumerated() {
            if i.isMultiple(of: 1024) { try cancellation() }
            let key = group.values.indices.contains(row) ? group.values[row] : .missing
            if values[key] == nil { order.append(key) }
            values[key, default: []].append(row)
        }
        return order.map { Slice(label: $0 == .missing || $0 == .text("") ? "*" : group.displayText(for: $0), rows: values[$0] ?? []) }
    }

    private static func select(_ source: Column, rows: [Int]) -> Column {
        let values = rows.map { source.values.indices.contains($0) ? source.values[$0] : .missing }
        var selected = source
        selected.values = values
        selected.storedRowCount = values.count
        return selected
    }

    private static func base(_ title: String, sources: [Column], sheet: Worksheet) -> AnalysisRun {
        AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                    inputs: sources.map(\.name), metrics: [])
    }

    private static func numeric(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }

    private static func normalCurve(_ values: [Double], bins: [HistogramBin]) throws -> [MinitabProjectGraph.Histogram.Panel.Point] {
        guard let first = bins.first, let last = bins.last else { return [] }
        let stats = try Statistics.describe(values.map(Optional.some))
        guard let sigma = stats.stdev, sigma > 0 else { return [] }
        let width = first.upper - first.lower
        let span = last.upper - first.lower
        let height = Double(stats.count) * (width / sigma) / sqrt(2 * Double.pi)
        guard height.isFinite else { throw Statistics.rangeError }
        var curve: [MinitabProjectGraph.Histogram.Panel.Point] = []
        for i in 0...120 {
            let x = first.lower + Double(i) / 120 * span
            guard curve.last?.x != x else { continue }
            let z = (x - stats.mean) / sigma
            curve.append(.init(x: x, y: height * exp(-0.5 * z * z)))
        }
        return curve
    }

    private static func summary(_ samples: [(String, [Double])]) throws -> MinitabProjectTable {
        .init(section: nil, title: "Сравнение распределений", headers: ["Выборка", "N", "Среднее", "Медиана", "Ст. откл."],
              rows: try samples.map { label, values in
                  let s = try Statistics.describe(values.map(Optional.some))
                  return [.text(label), .number(Double(s.count)), .number(s.mean), .number(s.median), numeric(s.stdev)]
              })
    }

    private static func checkCard(_ kind: Kind, columns: [Column], options: Options,
                                  cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let inputs = columns + [options.names].compactMap { $0 } + options.counts + options.groups
        var card: [[Cell]] = []
        for column in inputs {
            try cancellation()
            let raw = column.values.prefix(column.dataRowCount)
            let missing = raw.count { $0 == .missing || $0 == .text("") }
            card.append([.text(column.name), .text("Пропуски"), .number(Double(missing))])
            if !kind.categorical && column.kind == .numeric && !options.groups.contains(where: { $0.id == column.id }) {
                let values = raw.compactMap(\.number)
                let outliers = BoxPlotSummary.fit(values, whiskersAtObservations: true)?.outliers.count ?? 0
                card.append([.text(column.name), .text("Выбросы за 1,5 межквартильного размаха"), .number(Double(outliers))])
            }
        }
        return [.init(section: nil, title: "Карта проверки", headers: ["Столбец", "Проверка", "Число точек"], rows: card)]
    }
}
