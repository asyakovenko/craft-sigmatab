import Foundation

public enum HeatmapAnalysis {
    public enum Statistic: String, CaseIterable, Codable, Sendable {
        case count = "N", missing = "NMISSING", sum = "SUM", mean = "MEAN"
        case median = "MEDIAN", deviation = "STDEV", minimum = "MINIMUM", maximum = "MAXIMUM"

        public var label: String {
            switch self {
            case .count: "Количество"
            case .missing: "Число пропусков"
            case .sum: "Сумма"
            case .mean: "Среднее"
            case .median: "Медиана"
            case .deviation: "Стандартное отклонение"
            case .minimum: "Минимум"
            case .maximum: "Максимум"
            }
        }

        public var needsNumeric: Bool { self != .count && self != .missing }
    }

    public static func report(in sheet: Worksheet, rows: Column, columns: Column, response: Column?,
                              statistic: Statistic, center: Double? = nil,
                              cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let grouped = try categoricalSummary(columns, series: rows, response: response,
                                             statistic: statistic, cancellation: cancellation)
        let tiles: [MinitabProjectGraph.Heatmap.Tile] = grouped.values.enumerated().flatMap { y, values in
            values.enumerated().compactMap { x, value in value.map { .init(x: x, y: y, value: $0) } }
        }
        let values = tiles.map(\.value)
        guard var low = values.min(), var high = values.max() else {
            throw SigmaError.invalid("В выбранных группах нет значений для расчёта.")
        }
        if let center {
            let span = max(abs(center - low), abs(high - center))
            if span > 0 {
                low = center - span
                high = center + span
            }
        }
        let legend = response.map { "\(statistic.label) (\($0.name))" } ?? statistic.label
        let heatmap = MinitabProjectGraph.Heatmap(columns: grouped.categories, rows: grouped.series,
            tiles: tiles, columnAxis: columns.name, rowAxis: rows.name, statistic: legend,
            low: low, high: high, center: low == high ? nil : center, upperXAxis: true, diverging: true)
        guard heatmap.isValid else { throw SigmaError.invalid("Проверьте подписи категорий и диапазон тепловой карты.") }
        let sources = [response, rows, columns].compactMap { $0 }
        let title = "Тепловая карта · " + (response?.name ?? "\(rows.name) × \(columns.name)")
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), metrics: [])
        run.minitabGraphs = [.init(title: title, heatmap: heatmap)]
        run.minitabSourceColumns = sources.map(\.id)
        var command = ["HMAP" + (response.map { " " + $0.id } ?? "") + ";\n"]
        if response != nil { command.append(statistic.rawValue + ";\n") }
        command += [
            "RVARIABLE \(rows.id);\n", "CVARIABLE \(columns.id);\n", "GRADIENT;\n",
            "DIVERGING" + (center.map { " " + String($0) } ?? "") + ".\n"
        ]
        run.minitabCommandLines = command
        return run
    }

    static func categoricalSummary(_ categories: Column, series: Column?, response: Column?, statistic: Statistic,
                                   cancellation: () throws -> Void)
        throws -> (categories: [String], series: [String], values: [[Double?]]) {
        let count = categories.dataRowCount
        let axes = [categories, series].compactMap { $0 }
        let inputs = axes + [response].compactMap { $0 }
        guard (1...WorkbookReading.maxCells).contains(count), inputs.allSatisfy({
            $0.values.count >= count && $0.dataRowCount == count
                && $0.values.prefix(count).allSatisfy { $0.number?.isFinite != false }
        }) else { throw SigmaError.invalid("Столбцы графика должны иметь одинаковую непустую длину.") }
        guard categories.id != series?.id, axes.allSatisfy({ $0.kind != .dateSerial }) else {
            throw SigmaError.invalid("Выберите разные категориальные столбцы.")
        }
        guard !statistic.needsNumeric || response?.kind == .numeric, statistic != .missing || response != nil else {
            throw SigmaError.invalid("Выберите столбец для показателя «\(statistic.label)».")
        }
        let x = levels(categories, count: count)
        let y = series.map { levels($0, count: count) } ?? [.text(response?.name ?? statistic.label)]
        guard !x.isEmpty, !y.isEmpty, y.count <= 2_048 / x.count else {
            throw SigmaError.invalid("График превышает 2048 сочетаний категорий.")
        }
        let xIndex = Dictionary(uniqueKeysWithValues: x.enumerated().map { ($1, $0) })
        let yIndex = Dictionary(uniqueKeysWithValues: y.enumerated().map { ($1, $0) })
        var grouped: [Int: [Cell]] = [:]
        for i in 0..<count {
            if i.isMultiple(of: 256) { try cancellation() }
            let seriesIndex = series.map { yIndex[$0.values[i]]! } ?? 0
            let offset = seriesIndex * x.count + xIndex[categories.values[i]]!
            grouped[offset, default: []].append(response?.values[i] ?? .number(1))
        }
        var values = Array(repeating: Array<Double?>(repeating: nil, count: x.count), count: y.count)
        for (index, cells) in grouped {
            try cancellation()
            guard let value = try summarize(cells, by: statistic) else { continue }
            guard value.isFinite, value != WorkbookReading.minitabMissingNumber else { throw Statistics.rangeError }
            values[index / x.count][index % x.count] = value
        }
        return (x.map(\.text), y.map(\.text), values)
    }

    private static func levels(_ column: Column, count: Int) -> [Cell] {
        orderedLevels(Set(column.values.prefix(count)), in: column)
    }

    static func orderedLevels(_ observed: Set<Cell>, in column: Column) -> [Cell] {
        var recorded = Set<Cell>()
        let ordered = column.levelOrder?.filter { observed.contains($0) && $0 != .missing && recorded.insert($0).inserted } ?? []
        let implicit = observed.subtracting(ordered).filter { $0 != .missing }.sorted {
            if column.kind != .text { return Cell.levelPrecedes($0, $1) }
            let comparison = $0.text.compare($1.text, options: .caseInsensitive, locale: .current)
            return comparison == .orderedSame ? $0.text > $1.text : comparison == .orderedAscending
        }
        let missing: [Cell] = observed.contains(.missing) ? [.missing] : []
        return column.kind == .text ? missing + ordered + implicit : ordered + implicit + missing
    }

    static func summarize(_ cells: [Cell], by statistic: Statistic) throws -> Double? {
        let present = cells.filter { $0 != .missing }
        if statistic == .count { return Double(present.count) }
        if statistic == .missing { return Double(cells.count - present.count) }
        let values = try Statistics.observations(present.map(\.number))
        guard !values.isEmpty else { return nil }
        switch statistic {
        case .sum: return values.reduce(0, +)
        case .mean: return try Statistics.center(values)
        case .median: return try Statistics.describe(values.map(Optional.some)).median
        case .deviation:
            guard values.count > 1 else { return nil }
            return sqrt(try Statistics.sampleVariance(values, center: Statistics.center(values)))
        case .minimum: return values.min()
        case .maximum: return values.max()
        case .count, .missing: return nil
        }
    }
}
