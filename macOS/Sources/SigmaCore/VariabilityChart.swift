import Foundation

public struct VariabilityChart {
    public static let title = "Диаграмма вариабельности"
    public static let multiVariTitle = "Многофакторная диаграмма вариации"
    static let factorMeanCommands = ["MUAON", "MUBON", "MUCON", "MUDON", "MUEON", "MUFON", "MUGON"]

    public enum Spread: String, Hashable, CaseIterable, Codable, Sendable {
        case none = "", range = "RANGE", box = "BOXPLOT"

        public var label: String {
            switch self {
            case .none: "Скрыть"
            case .range: "Минимум и максимум"
            case .box: "Ящик с усами"
            }
        }
    }

    public struct Settings: Codable, Hashable, Sendable {
        public var multiVari = false
        public var points = true
        public var jitter = false
        public var spread = Spread.range
        public var connect = true
        public var overall = true
        public var factorMeans: Set<Int> = []
        public var deviations = false
        public var deviationMean = true
        public var logarithmic = false
        public var sameScale = false
        public var allByCombinations = true

        public init() {}

        init(flags: Set<String>) {
            multiVari = flags.contains("MVARCHART")
            points = flags.contains("DATAON")
            jitter = flags.contains("JITTER")
            spread = flags.contains("BOXPLOT") ? .box : flags.contains("RANGE") ? .range : .none
            connect = flags.contains("CELLON")
            overall = flags.contains("OMEAN")
            factorMeans = Set(VariabilityChart.factorMeanCommands.indices.filter {
                flags.contains(VariabilityChart.factorMeanCommands[$0])
            })
            deviations = flags.contains("GSTD")
            deviationMean = flags.contains("SMEAN")
            logarithmic = flags.contains("LOGS")
            sameScale = flags.contains("SAME")
            allByCombinations = !flags.contains("INDT")
        }

        var displayOptions: [String] {
            var options: [String] = multiVari ? ["MVARCHART"] : []
            if points { options.append("DATAON") }
            if points && jitter { options.append("JITTER") }
            if spread != .none { options.append(spread.rawValue) }
            if connect { options.append("CELLON") }
            if overall { options.append("OMEAN") }
            options += VariabilityChart.factorMeanCommands.indices.compactMap {
                factorMeans.contains($0) ? VariabilityChart.factorMeanCommands[$0] : nil
            }
            if deviations {
                options.append("GSTD")
                if deviationMean { options.append("SMEAN") }
            }
            if logarithmic { options.append("LOGS") }
            if sameScale { options.append("SAME") }
            return options
        }

        public func commandLines(responses: [String], factors: [String], by: [String], fromBuilder: Bool) -> [String] {
            var lines = ["NMVARCHART", "RESPONSE " + responses.joined(separator: " "), "FACTORS " + factors.joined(separator: " ")]
            if fromBuilder { lines += ["NODTITLE", "IGRAPH"] }
            if !by.isEmpty {
                lines.append("SEPARATE " + by.joined(separator: " "))
                if by.count > 1 && !allByCombinations { lines.append("INDT") }
            }
            lines += displayOptions.filter { flag in
                if let factor = VariabilityChart.factorMeanCommands.firstIndex(of: flag) {
                    return factor < factors.count - 1
                }
                return !fromBuilder || (flag != "GSTD" && flag != "SMEAN")
            }
            return lines
        }
    }

    public struct Observation {
        public let row: Int
        public let value: Double
    }

    public struct Group {
        public let levels: [Cell]
        public let mean: Double
        public let minimum: Double
        public let maximum: Double
        public let deviation: Double?
        public let observations: [Observation]

        public var box: BoxPlotSummary? {
            BoxPlotSummary.fit(observations.map(\.value), whiskersAtObservations: true)
        }
    }

    public struct Band {
        public let level: Cell
        public let range: Range<Int>
        public let mean: Double
    }

    public let settings: Settings
    public let response: String
    public let panel: String?
    public let factors: [String]
    public let groups: [Group]
    public let bounds: ClosedRange<Double>
    public let deviationBounds: ClosedRange<Double>?
    public let overallMean: Double
    public let meanDeviation: Double?
    public let jitterSeed: Int
    private let dateFormats: [Column.DateDisplay?]

    public var brushableRows: IndexSet {
        guard settings.points, !settings.multiVari else { return [] }
        return IndexSet(groups.flatMap { $0.observations.map(\.row) })
    }

    private static let settingsSection = "NMVARCHART DISPLAY"
    private static let sampleSection = "NMVARCHART VALUES"
    private static let cellSection = "NMVARCHART CELLS"
    private static let settingsHeaders = ["Отклик", "Настройки", "База", "Нижняя граница", "Верхняя граница",
                                          "Нижняя граница SD", "Верхняя граница SD", "Общее среднее", "Среднее SD", "Форматы дат"]
    private static let sampleHeaders = ["Сочетание", "Строка", "Значение"]
    private static let groupHeaders = ["N", "Среднее", "Минимум", "Максимум", "Стандартное отклонение"]

    public static func isInternalTable(_ table: MinitabProjectTable) -> Bool {
        table.section == settingsSection || table.section == sampleSection
    }

    public static func safeForExport(_ tables: [MinitabProjectTable]) -> Bool {
        guard tables.count == 3, tables.map(\.section) == [settingsSection, cellSection, sampleSection],
              tables.allSatisfy({ (try? $0.validate()) != nil }),
              let plot = VariabilityChart(tables: tables),
              tables[1].title == "Статистика по сочетаниям факторов", tables[2].title == nil,
              case .text(let flags) = tables[0].rows[0][1], case .text(let dates) = tables[0].rows[0][9] else { return false }
        let actual = flags.split(separator: " ").map(String.init)
        let expected = plot.settings.displayOptions + (plot.settings.allByCombinations ? [] : ["INDT"])
        guard Set(actual).count == actual.count, Set(actual) == Set(expected),
              dates.split(separator: " ").allSatisfy({ $0 == "-" || Column.DateDisplay(rawValue: String($0)) != nil }),
              (tables[0].rows[0][5] == .missing) == (tables[0].rows[0][6] == .missing),
              tables[0].rows[0][8] == .missing || plot.meanDeviation.map({ $0.isFinite && $0 >= 0 }) == true,
              !plot.settings.logarithmic || (plot.bounds.lowerBound > 0 && plot.groups.allSatisfy({ $0.observations.allSatisfy { $0.value > 0 } })) else { return false }
        let rows = plot.groups.flatMap { $0.observations.map(\.row) }
        return Set(rows).count == rows.count
    }

    public init?(tables: [MinitabProjectTable]) {
        guard let settings = tables.first(where: { $0.section == Self.settingsSection }),
              settings.headers == Self.settingsHeaders, settings.rows.count == 1,
              let metadata = settings.rows.first, metadata.count == Self.settingsHeaders.count,
              case .text(let response) = metadata[0], case .text(let flags) = metadata[1],
              let seed = metadata[2].number.flatMap(Int.init(exactly:)), (0...Int(Int32.max)).contains(seed),
              let rows = tables.first(where: { $0.section == Self.cellSection }), !rows.rows.isEmpty,
              let samples = tables.first(where: { $0.section == Self.sampleSection }), samples.headers == Self.sampleHeaders,
              let bounds = Self.bounds(metadata[3], metadata[4]),
              let overall = metadata[7].number, overall.isFinite, case .text(let dates) = metadata[9] else { return nil }
        let factorCount = rows.headers.count - Self.groupHeaders.count
        let formats = dates.split(separator: " ").map { Column.DateDisplay(rawValue: String($0)) }
        guard formats.count == factorCount else { return nil }
        guard (1...8).contains(factorCount), Array(rows.headers.suffix(Self.groupHeaders.count)) == Self.groupHeaders else { return nil }
        var byCell = [[Observation]](repeating: [], count: rows.rows.count)
        for row in samples.rows {
            guard row.count == Self.sampleHeaders.count,
                  let index = row[0].number.flatMap(Int.init(exactly:)), byCell.indices.contains(index),
                  let source = row[1].number.flatMap(Int.init(exactly:)), (1...WorkbookReading.maxCells).contains(source),
                  let value = row[2].number, value.isFinite else { return nil }
            byCell[index].append(Observation(row: source, value: value))
        }
        var groups: [Group] = []
        for (index, row) in rows.rows.enumerated() {
            guard row.count == rows.headers.count, row[factorCount] == .number(Double(byCell[index].count)),
                  !byCell[index].isEmpty, let mean = row[factorCount + 1].number, mean.isFinite,
                  let range = Self.bounds(row[factorCount + 2], row[factorCount + 3]),
                  range.contains(mean) else { return nil }
            let sd = row[factorCount + 4]
            guard sd == .missing || sd.number.map({ $0.isFinite && $0 >= 0 }) == true else { return nil }
            groups.append(Group(levels: Array(row.prefix(factorCount)), mean: mean, minimum: range.lowerBound,
                                maximum: range.upperBound, deviation: sd.number, observations: byCell[index]))
        }
        self.settings = Settings(flags: Set(flags.split(separator: " ").map(String.init)))
        self.response = response
        self.panel = settings.title
        self.factors = Array(rows.headers.prefix(factorCount))
        self.groups = groups
        self.bounds = bounds
        self.deviationBounds = Self.bounds(metadata[5], metadata[6])
        self.overallMean = overall
        self.meanDeviation = metadata[8].number
        self.jitterSeed = seed
        self.dateFormats = formats
    }

    private static func bounds(_ low: Cell, _ high: Cell) -> ClosedRange<Double>? {
        guard let low = low.number, let high = high.number, low.isFinite, high.isFinite, low <= high else { return nil }
        return low...high
    }

    public func label(_ level: Cell, at factor: Int) -> String {
        guard dateFormats.indices.contains(factor), let format = dateFormats[factor], let serial = level.number else {
            return level.text
        }
        return WorksheetDates.format(serial, as: format) ?? level.text
    }

    public func bands(at factor: Int) -> [Band] {
        guard factors.indices.contains(factor) else { return [] }
        var bands: [Band] = []
        var start = 0
        while start < groups.count {
            var end = start + 1
            let prefix = groups[start].levels.prefix(factor + 1)
            while end < groups.count && groups[end].levels.prefix(factor + 1).elementsEqual(prefix) { end += 1 }
            let values = groups[start..<end].flatMap { $0.observations.map(\.value) }
            let average = (try? Statistics.center(values)) ?? groups[start].mean
            bands.append(Band(level: groups[start].levels[factor], range: start..<end, mean: average))
            start = end
        }
        return bands
    }

    private struct Panel {
        let name: String?
        let observations: [[Cell]: [Observation]]
    }

    static func reports(responses: [Column], factors: [Column], by: [Column], settings: Settings, jitterSeed: Int?,
                        sheet: Worksheet, command: String, chartTitle: String? = nil, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let sources = responses + factors + by
        let count = (settings.multiVari ? sources.map(\.dataRowCount).max() : responses.first?.dataRowCount) ?? 0
        guard (1...8).contains(factors.count), count > 0, count <= WorkbookReading.maxCells,
              Set(sources.map(\.id)).count == sources.count, responses.allSatisfy({ $0.kind == .numeric }),
              (settings.multiVari || sources.allSatisfy({ $0.dataRowCount == count && $0.values.count >= count })) else {
            throw SigmaError.invalid("Выберите числовые отклики и от одного до восьми факторов. Все столбцы должны быть разными и одинаковой длины.")
        }
        let ranks = (factors + by).map { column in
            Dictionary(uniqueKeysWithValues: HeatmapAnalysis.orderedLevels(Set(column.values.prefix(count)), in: column)
                .enumerated().map { ($1, $0) })
        }
        func precedes(_ first: [Cell], _ second: [Cell], ranks: [[Cell: Int]]) -> Bool {
            guard let index = first.indices.first(where: { first[$0] != second[$0] }) else { return false }
            return ranks[index][first[index]]! < ranks[index][second[index]]!
        }
        let dateFormats = factors.map { $0.kind == .dateSerial ? ($0.dateDisplay ?? .dateTime).rawValue : "-" }
        let bySelections = settings.allByCombinations || by.isEmpty ? [Array(by.indices)] : by.indices.map { [$0] }
        let seed = settings.jitter ? (jitterSeed ?? Int.random(in: 1...Int(Int32.max))) : 0
        var reports: [AnalysisRun] = []
        var budget = WorkbookReading.maxCells
        for response in responses {
            try cancellation()
            var panels: [Panel] = []
            for selection in bySelections {
                var strata: [[Cell]: [[Cell]: [Observation]]] = [:]
                for row in 0..<count {
                    if row.isMultiple(of: 256) { try cancellation() }
                    guard row < response.values.count, let value = response.values[row].number, value.isFinite else { continue }
                    let factorLevels = factors.map { row < $0.values.count ? $0.values[row] : .missing }
                    let panelLevels = selection.map { by[$0].values[row] }
                    guard !factorLevels.contains(.missing), !panelLevels.contains(.missing) else { continue }
                    if settings.logarithmic && value <= 0 {
                        throw SigmaError.invalid("Логарифмическая шкала требует положительных откликов.")
                    }
                    strata[panelLevels, default: [:]][factorLevels, default: []].append(Observation(row: row + 1, value: value))
                    budget -= Self.sampleHeaders.count
                    guard budget >= 0, strata.count + panels.count + reports.count <= 300 else { throw Statistics.rangeError }
                }
                let order = selection.map { ranks[factors.count + $0] }
                for key in strata.keys.sorted(by: { precedes($0, $1, ranks: order) }) {
                    let columns = selection.map { by[$0] }
                    let label = zip(columns, key).map { column, level in
                        let formatted = column.kind == .dateSerial
                            ? level.number.flatMap { WorksheetDates.format($0, as: column.dateDisplay ?? .dateTime) } : nil
                        return "\(column.name) = \(formatted ?? level.text)"
                    }.joined(separator: " · ")
                    panels.append(Panel(name: label.isEmpty ? nil : label, observations: strata[key]!))
                }
            }
            if panels.isEmpty { continue }
            let charts = try panels.map { panel in
                try cancellation()
                if settings.multiVari {
                    let levelCounts = factors.indices.map { ranks[$0].keys.filter { $0 != .missing }.count }
                    let combinations = levelCounts.reduce(1.0) { $0 * Double($1) }
                    guard levelCounts.allSatisfy({ $0 >= 2 }), Double(panel.observations.count) >= 0.6 * combinations else {
                        throw SigmaError.invalid("У каждого фактора должно быть минимум два уровня. Нужны наблюдения хотя бы для 60% сочетаний.")
                    }
                }
                let groups = try panel.observations.keys.sorted { precedes($0, $1, ranks: ranks) }.map { key in
                    try cancellation()
                    let observations = panel.observations[key]!
                    let values = observations.map(\.value)
                    let average = try Statistics.center(values)
                    let deviation = values.count > 1 ? sqrt(try Statistics.sampleVariance(values, center: average)) : nil
                    return Group(levels: key, mean: average, minimum: values.min()!, maximum: values.max()!,
                                 deviation: deviation, observations: observations)
                }
                return (panel.name, groups)
            }
            let shared = settings.sameScale ? Self.limits(charts.flatMap { $0.1 }, settings: settings) : nil
            for (name, groups) in charts {
                try cancellation()
                let (limits, deviations) = shared ?? Self.limits(groups, settings: settings)
                let overall = try Statistics.center(groups.flatMap { $0.observations.map(\.value) })
                let sds = groups.compactMap(\.deviation)
                let meanSD = sds.isEmpty ? nil : try Statistics.center(sds)
                let flags = settings.displayOptions + (settings.allByCombinations ? [] : ["INDT"])
                let metadata = MinitabProjectTable(section: settingsSection, title: name, headers: settingsHeaders, rows: [
                    [.text(response.name), .text(flags.joined(separator: " ")), .number(Double(seed)),
                     .number(limits.lowerBound), .number(limits.upperBound), deviations.map { .number($0.lowerBound) } ?? .missing,
                     deviations.map { .number($0.upperBound) } ?? .missing, .number(overall), meanSD.map(Cell.number) ?? .missing,
                     .text(dateFormats.joined(separator: " "))]
                ])
                let cellRows = groups.map { group in
                    group.levels + [.number(Double(group.observations.count)), .number(group.mean), .number(group.minimum),
                                    .number(group.maximum), group.deviation.map(Cell.number) ?? .missing]
                }
                let cells = MinitabProjectTable(section: cellSection, title: "Статистика по сочетаниям факторов",
                                                headers: factors.map(\.name) + groupHeaders, rows: cellRows)
                let values = MinitabProjectTable(section: sampleSection, title: nil, headers: sampleHeaders,
                                                 rows: groups.enumerated().flatMap { index, group in
                    group.observations.map { [.number(Double(index)), .number(Double($0.row)), .number($0.value)] }
                })
                budget -= settingsHeaders.count + cellRows.count * cells.headers.count
                guard budget >= 0 else { throw Statistics.rangeError }
                let title = chartTitle ?? [settings.multiVari ? Self.multiVariTitle : Self.title, response.name, name].compactMap { $0 }.joined(separator: " · ")
                let inputs = [response] + factors + by
                var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                      worksheetRevision: sheet.dataRevision, inputs: inputs.map(\.name), metrics: [])
                run.minitabSourceColumns = inputs.map(\.id)
                run.minitabCommandLines = command.components(separatedBy: .newlines)
                run.minitabTables = [metadata, cells, values]
                reports.append(run)
            }
        }
        guard !reports.isEmpty else { throw SigmaError.invalid("Нет полных наблюдений для диаграммы вариабельности.") }
        return reports
    }

    private static func limits(_ groups: [Group], settings: Settings) -> (ClosedRange<Double>, ClosedRange<Double>?) {
        let extrema = settings.points || settings.spread != .none
        let lower = groups.map { extrema ? $0.minimum : $0.mean }.min()!
        let upper = groups.map { extrema ? $0.maximum : $0.mean }.max()!
        let deviations = groups.compactMap(\.deviation)
        let sdBounds = deviations.min().flatMap { low in deviations.max().map { low...$0 } }
        return (lower...upper, sdBounds)
    }
}
