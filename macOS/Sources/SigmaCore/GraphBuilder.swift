import Foundation

public enum GraphBuilder {
    public enum Filter: String, CaseIterable, Codable, Sendable {
        case all = "Все"
        case distribution = "Распределения"
        case relationship = "Связи"
        case time = "Во времени"
    }

    public enum Field: String, CaseIterable, Codable, Sendable {
        case measurements = "Измерения"
        case response = "Ось Y"
        case x = "Ось X"
        case category = "Категория"
        case secondCategory = "Категория строк"
        case group = "Группировка"
        case size = "Размер пузырька"
        case summary = "Сводные значения"
        case time = "Метки времени"
        case factors = "Факторы"
        case value = "Отклик"

        public func accepts(_ column: Column) -> Bool {
            switch self {
            case .measurements, .response, .size, .summary, .value: column.kind == .numeric
            case .x: column.kind == .numeric || column.kind == .dateSerial
            case .category, .secondCategory, .group, .time, .factors: true
            }
        }
    }

    public enum Kind: String, CaseIterable, Codable, Hashable, Sendable {
        case histogram = "Гистограмма"
        case probability = "Вероятностный график"
        case box = "Диаграмма размаха"
        case interval = "Интервальный график"
        case individual = "График отдельных значений"
        case line = "Линейный график"
        case pareto = "Диаграмма Парето"
        case bar = "Столбчатая диаграмма"
        case pie = "Круговая диаграмма"
        case scatter = "Диаграмма рассеяния"
        case binned = "Рассеяние с интервалами"
        case bubble = "Пузырьковая диаграмма"
        case matrix = "Матрица рассеяния"
        case correlogram = "Коррелограмма"
        case parallel = "Параллельные координаты"
        case heatmap = "Тепловая карта"
        case tabulated = "Сводная статистика"
        case wafer = "Карта полупроводниковой пластины"
        case timeSeries = "Временной ряд"
        case area = "Диаграмма с областями"
        case variability = "Диаграмма вариабельности"

        public var fields: [Field] {
            switch self {
            case .histogram, .probability, .box, .interval, .individual, .parallel: [.measurements, .group]
            case .matrix, .correlogram: [.measurements]
            case .scatter, .binned: [.response, .x, .group]
            case .bubble: [.response, .x, .size, .group]
            case .line: [.measurements, .category, .group]
            case .bar, .pie, .pareto: [.category, .summary, .group]
            case .heatmap: [.category, .secondCategory, .summary]
            case .tabulated: [.secondCategory, .category, .summary]
            case .wafer: [.value, .response, .x, .group]
            case .timeSeries: [.measurements, .time, .group]
            case .area: [.measurements, .time]
            case .variability: [.measurements, .factors, .group]
            }
        }

        public func interval(for field: Field) -> ClosedRange<Int> {
            switch (self, field) {
            case (.tabulated, .secondCategory): 0...3
            case (.tabulated, .category): 0...2
            case (.tabulated, .summary): 0...30
            case (.matrix, .measurements): 2...20
            case (.parallel, .measurements), (.correlogram, .measurements): 2...30
            case (_, .measurements): 1...30
            case (.scatter, .response), (.binned, .response): 1...8
            case (_, .response), (_, .x), (_, .size), (_, .category), (_, .secondCategory), (_, .value): 1...1
            case (.variability, .group): 0...30
            case (_, .factors): 1...8
            case (_, .summary), (_, .group), (_, .time): 0...1
            }
        }

        public func accepts(_ column: Column, for field: Field) -> Bool {
            if self == .wafer && field == .x { return column.kind == .numeric }
            return field.accepts(column)
        }

        public func belongs(to filter: Filter) -> Bool {
            switch filter {
            case .all: true
            case .distribution: [.bar, .pareto, .box, .histogram, .interval, .individual, .line, .pie, .probability].contains(self)
            case .relationship: ![.timeSeries, .histogram, .probability].contains(self)
            case .time: self == .area || self == .timeSeries
            }
        }

        public var showsOverlay: Bool { [.probability, .line, .timeSeries].contains(self) }
        public var showsStatistic: Bool { [.bar, .line, .heatmap].contains(self) }
    }

    public struct TableSummary: Codable, Hashable, Sendable {
        public static let available: [WaferPlot.Statistic] = [
            .mean, .sum, .median, .deviation, .minimum, .maximum, .missing, .count, .percentile, .between, .equal
        ]
        public var statistics: Set<WaferPlot.Statistic>
        public var percentile = ""
        public var first = ""
        public var second = ""
        public var equalValues = ""

        public init(statistics: Set<WaferPlot.Statistic> = [.mean]) {
            self.statistics = statistics
        }

        public static func label(for statistic: WaferPlot.Statistic) -> String {
            switch statistic {
            case .between: "Процент в интервале"
            case .equal: "Процент заданных значений"
            default: statistic.label
            }
        }

        func arguments(for statistic: WaferPlot.Statistic) -> [String]? {
            func number(_ input: some StringProtocol) -> Double? {
                let text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                guard let value = Double(text), value.isFinite else { return nil }
                return value
            }
            let values: [Double]
            switch statistic {
            case .percentile:
                guard let value = number(percentile), (0...100).contains(value) else { return nil }
                values = [value]
            case .between:
                guard let lower = number(first), let upper = number(second), lower <= upper else { return nil }
                values = [lower, upper]
            case .equal:
                let parts = equalValues.split { $0.isWhitespace || $0 == ";" }
                values = parts.compactMap { number($0) }
                guard !values.isEmpty, values.count == parts.count else { return nil }
            default:
                return []
            }
            return values.map { String($0) }
        }
    }

    public struct Input: Codable, Hashable, Sendable {
        public var columns: [Field: [String]] = [:]
        public var statistic = HeatmapAnalysis.Statistic.mean
        public var distribution = GroupedProbabilityPlot.Distribution.normal
        public var overlay = false
        public var fittedLine = false
        public var ring = false
        public var cumulative = true
        public var confidence = 95.0
        public var variability = VariabilityChart.Settings()
        public var tableStatistics: Set<HeatmapAnalysis.Statistic> = [.mean]
        public var tableSummaries: [String: TableSummary]?
        public var tableLayers: [String] = []
        public var tableFrequency: String?
        public var tableCounts = true
        public var tableMargins = true
        public var tableRowPercent = false
        public var tableColumnPercent = false
        public var tableTotalPercent = false
        public var tableDisplayMissing = true
        public var tableCountMissing = false
        public var wafer = WaferPlot.Options()

        public init() {}

        public func tableSummary(for id: String) -> TableSummary {
            if let summary = tableSummaries?[id] { return summary }
            return TableSummary(statistics: Set(TableSummary.available.filter { statistic in
                statistic.summary.map(tableStatistics.contains) ?? false
            }))
        }

        public func command(for kind: Kind, in sheet: Worksheet) -> String? {
            let known = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
            var unique = Set<String>()
            for field in kind.fields {
                let ids = columns[field, default: []]
                guard kind.interval(for: field).contains(ids.count),
                      ids.allSatisfy({ id in
                          guard let column = known[id], kind.accepts(column, for: field),
                                id.first == "C", id.dropFirst().allSatisfy(\.isNumber), id.count > 1 else { return false }
                          return unique.insert(id).inserted
                      }) else { return nil }
            }
            func ids(_ field: Field) -> [String] { columns[field, default: []] }
            func list(_ field: Field) -> String { ids(field).joined(separator: " ") }
            let values = list(.measurements), group = list(.group)
            let category = list(.category), summary = list(.summary), x = list(.x), stamp = list(.time)
            let xy = ids(.response).map { "\($0) * \(x)" }.joined(separator: " ")
            var lines: [String]
            switch kind {
            case .histogram:
                lines = ["HISTOGRAM " + values]
                if !group.isEmpty { lines.append("SEPARATE " + group) }
            case .probability:
                lines = ["PPLOT " + values, distribution.rawValue]
                if !group.isEmpty { lines.append("SYMBOL " + group) }
            case .box, .interval, .individual:
                let verb = kind == .box ? "BOXPLOT" : (kind == .interval ? "INTPLOT" : "INDPLOT")
                let main = group.isEmpty ? values : "\(values) * \(group)"
                lines = [verb + " " + main]
                if kind == .interval {
                    guard (1...99.99).contains(confidence) else { return nil }
                    lines += ["INTBAR", "CIBAR \(confidence)"]
                }
            case .line:
                lines = ["LPLOT \(statistic.rawValue)(\(values)) * \(category)"]
                if !group.isEmpty { lines.append("GROUP " + group) }
            case .pareto:
                lines = ["PARETO " + category]
                if !summary.isEmpty { lines.append("COUNTS " + summary) }
                if !group.isEmpty { lines.append("BY " + group) }
                if !cumulative { lines.append("NOCUMULATIVE") }
            case .bar:
                lines = ["NCHART " + category + (group.isEmpty ? "" : " " + group)]
                if !summary.isEmpty { lines += ["FUNCTION " + summary, statistic.rawValue] }
            case .pie:
                lines = ["PIECHART " + (summary.isEmpty ? category : "\(summary) * \(category)")]
                if !group.isEmpty { lines.append("PANEL " + group) }
                if ring { lines.append("DONUT") }
            case .scatter:
                lines = ["PLOT " + xy]
                let suffix = group.isEmpty ? "" : " " + group
                if !group.isEmpty || fittedLine { lines.append("SYMBOL" + suffix) }
                if fittedLine { lines.append("REGRESS" + suffix) }
            case .binned:
                lines = ["NPLOT " + xy, "BINNED"]
                if !group.isEmpty { lines.append("MULTIPLE " + group) }
            case .bubble:
                lines = ["BUBBLEPLOT " + xy, "BSIZE " + list(.size)]
                if !group.isEmpty { lines.append("BSYMBOL " + group) }
            case .matrix:
                lines = ["MATRIXPLOT " + values]
            case .correlogram:
                lines = ["GCORRELATION " + values, "R"]
            case .parallel:
                lines = ["PARPLOT " + values]
                if !group.isEmpty { lines.append("GROUP " + group) }
            case .heatmap:
                lines = [summary.isEmpty ? "HMAP" : "HMAP " + summary,
                         "RVARIABLE " + list(.secondCategory), "CVARIABLE " + category,
                         summary.isEmpty ? "N" : statistic.rawValue]
            case .tabulated:
                let rows = ids(.secondCategory), cols = ids(.category)
                guard !(rows + cols).isEmpty else { return nil }
                let axes = rows + cols + tableLayers
                guard Set(axes).count == axes.count, tableLayers.allSatisfy({ known[$0] != nil }) else { return nil }
                lines = ["TABLE " + axes.joined(separator: " "), "ITABLE", "LAYOUT \(rows.count) \(cols.count)"]
                guard tableCounts || tableRowPercent || tableColumnPercent || tableTotalPercent
                    || !summary.isEmpty else { return nil }
                if let tableFrequency {
                    guard known[tableFrequency]?.kind == .numeric else { return nil }
                    lines.append("FREQUENCIES " + tableFrequency)
                }
                if !tableMargins { lines.append("NOALL") }
                if tableDisplayMissing {
                    let categories = axes.joined(separator: " ")
                    lines.append("DMISSING " + categories)
                    if tableCountMissing { lines.append("CMISSING " + categories) }
                }
                let summaries = ids(.summary).map { (id: $0, options: tableSummary(for: $0)) }
                for statistic in TableSummary.available {
                    let selected = summaries.filter { entry in
                        entry.options.statistics.isEmpty ? statistic == .count : entry.options.statistics.contains(statistic)
                    }
                    guard !selected.isEmpty else { continue }
                    if let basic = statistic.summary {
                        let key: String = switch basic {
                        case .mean, .median, .sum, .minimum, .maximum: basic.rawValue + "S"
                        default: basic.rawValue
                        }
                        lines.append(([key] + selected.map(\.id)).joined(separator: " "))
                    } else {
                        for entry in selected {
                            guard let arguments = entry.options.arguments(for: statistic) else { return nil }
                            lines.append(([statistic.rawValue] + arguments + [entry.id]).joined(separator: " "))
                        }
                    }
                }
                if tableCounts { lines.append("COUNTS") }
                if tableRowPercent { lines.append("ROWPERCENTS") }
                if tableColumnPercent { lines.append("COLPERCENTS") }
                if tableTotalPercent { lines.append("TOTPERCENTS") }
            case .wafer:
                guard let commands = wafer.commandLines(response: list(.value), x: x, y: list(.response),
                                                         group: ids(.group).first) else { return nil }
                lines = commands
            case .variability:
                lines = variability.commandLines(responses: ids(.measurements), factors: ids(.factors),
                                                 by: ids(.group), fromBuilder: true)
            case .timeSeries, .area:
                lines = [(kind == .area ? "ARGRAPH " : "TSPLOT ") + values]
                if !stamp.isEmpty { lines.append("STAMP " + stamp) }
                if !group.isEmpty { lines.append("GROUP " + group) }
            }
            if overlay, kind.showsOverlay, ids(.measurements).count > 1 { lines.append("OVERLAY") }
            return lines.joined(separator: ";\n") + "."
        }
    }

    public static func candidates(columns: [Column]) -> [Kind: Input] {
        let numeric = columns.filter { $0.kind == .numeric }
        let categories = columns.filter { $0.kind == .text }
        return Dictionary(uniqueKeysWithValues: Kind.allCases.compactMap { kind -> (Kind, Input)? in
            var input = Input()
            func put(_ field: Field, _ source: [Column], maxCount: Int = 1) {
                input.columns[field] = source.prefix(maxCount).map(\.id)
            }
            switch kind {
            case .scatter, .binned, .bubble:
                put(.response, numeric)
                put(.x, Array(numeric.dropFirst()))
                if kind == .bubble { put(.size, Array(numeric.dropFirst(2))) }
                put(.group, categories)
            case .bar, .pie, .pareto:
                put(.category, categories.isEmpty ? columns : categories)
                put(.group, Array(categories.dropFirst()))
            case .heatmap:
                let axes = categories.count >= 2 ? categories : columns
                put(.category, axes)
                put(.secondCategory, Array(axes.dropFirst()))
            case .tabulated:
                guard !columns.isEmpty else { return nil }
                let axes = categories.isEmpty ? columns : categories
                put(.secondCategory, axes)
                put(.category, Array(axes.dropFirst()))
                let assigned = Set(input.columns.values.flatMap { $0 })
                put(.summary, numeric.filter { !assigned.contains($0.id) })
            case .wafer:
                if let x = numeric.first(where: { $0.name.caseInsensitiveCompare("X") == .orderedSame }),
                   let y = numeric.first(where: { $0.name.caseInsensitiveCompare("Y") == .orderedSame }) {
                    let rest = numeric.filter { $0.id != x.id && $0.id != y.id }
                    let knownGroup = rest.first { ["lot", "wafer", "партия"].contains($0.name.lowercased()) }
                    let response = rest.first { $0.id != knownGroup?.id } ?? rest.first
                    put(.value, [response].compactMap { $0 })
                    put(.response, [y])
                    put(.x, [x])
                    put(.group, categories + rest.filter { $0.id != response?.id })
                } else {
                    put(.value, numeric)
                    put(.response, Array(numeric.dropFirst()))
                    put(.x, Array(numeric.dropFirst(2)))
                    put(.group, categories + Array(numeric.dropFirst(3)))
                }
            case .variability:
                if let response = numeric.first {
                    let remaining = columns.filter { $0.id != response.id }
                    let factors = remaining.filter { $0.kind != .numeric }
                    put(.measurements, [response])
                    put(.factors, factors.isEmpty ? remaining : factors, maxCount: 8)
                }
            case .line:
                if let category = categories.first ?? numeric.dropFirst().first {
                    put(.category, [category])
                    put(.measurements, numeric.filter { $0.id != category.id }, maxCount: 30)
                    put(.group, Array(categories.dropFirst()))
                }
            default:
                put(.measurements, numeric, maxCount: kind.interval(for: .measurements).upperBound)
                if kind.fields.contains(.group) { put(.group, categories) }
                if kind.fields.contains(.time) { put(.time, columns.filter { $0.kind == .dateSerial }) }
            }
            guard kind.fields.allSatisfy({ kind.interval(for: $0).contains(input.columns[$0, default: []].count) }) else {
                return nil
            }
            return (kind, input)
        })
    }
}
