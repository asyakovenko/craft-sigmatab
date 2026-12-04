import Foundation

public enum ParetoAnalysis {
    public enum Layout: String, CaseIterable, Codable, Sendable {
        case combined, separate, independent

        public var label: String {
            switch self {
            case .combined: "Общая сетка"
            case .separate: "Отдельно, общий порядок"
            case .independent: "Отдельно, порядок по группе"
            }
        }
    }

    public struct Options: Sendable {
        public var combineAfter: Double? = 95
        public var layout: Layout = .combined
        public var showCumulative = true
        public var xLabel: String?
        public var yLabel: String?
        public var title: String?
        public init() {}
    }

    public struct Result: Codable, Equatable, Sendable {
        public struct Panel: Codable, Equatable, Sendable {
            public struct Entry: Codable, Equatable, Sendable {
                public let label: String
                public let frequency: Double
                public let percent: Double
                public let cumulative: Double
            }

            public let label: String?
            public let entries: [Entry]
            public var total: Double { entries.reduce(0) { $0 + $1.frequency } }
        }
        public let panels: [Panel]
        public let layout: Layout
        public let showCumulative: Bool
        public let xLabel: String
        public let yLabel: String

        func validate() throws {
            guard (1...25).contains(panels.count), panels.allSatisfy({ panel in
                (1...2_048).contains(panel.entries.count) && panel.total.isFinite && panel.total > 0
                    && panel.entries.allSatisfy {
                        $0.frequency.isFinite && $0.frequency >= 0 && (0...100).contains($0.percent)
                            && (0...100).contains($0.cumulative)
                    }
            }) else { throw SigmaError.invalid("Сохранённая диаграмма Парето повреждена.") }
        }
    }

    static let headers = ["Категория", "Частота", "Доля, %", "Накопленная доля, %"]

    public static func report(in sheet: Worksheet, defects: Column, frequencies: Column? = nil,
                              by: Column? = nil, options: Options = .init(),
                              cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let count = defects.dataRowCount
        let columns = [defects, frequencies, by].compactMap { $0 }
        guard (1...WorkbookReading.maxCells).contains(count), columns.allSatisfy({
            $0.dataRowCount == count && $0.values.count >= count
        }), frequencies.map({ $0.kind == .numeric }) != false, defects.kind != .dateSerial, by?.kind != .dateSerial else {
            throw SigmaError.invalid("Выберите столбцы категорий и числовых частот одной непустой длины.")
        }
        let cutoff = options.combineAfter.map { $0 > 0 && $0 < 1 ? $0 * 100 : $0 }
        guard cutoff.map({ (1...100).contains($0) }) != false else {
            throw SigmaError.invalid("Порог объединения должен быть от 1 до 100%.")
        }
        var groups: [Cell: [Cell: Double]] = [:]
        for index in 0..<count {
            if index.isMultiple(of: 256) { try cancellation() }
            let defect = defects.values[index]
            let group = by?.values[index] ?? .missing
            guard defect != .missing else { continue }
            guard defect.number?.isFinite != false, group.number?.isFinite != false else { throw Statistics.rangeError }
            let weight: Double
            if let frequencies {
                let cell = frequencies.values[index]
                if cell == .missing { continue }
                guard let number = cell.number, number.isFinite, number >= 0 else {
                    throw SigmaError.invalid("В строке \(index + 1) частота должна быть неотрицательным числом.")
                }
                weight = number
            } else {
                weight = 1
            }
            groups[group, default: [:]][defect, default: 0] += weight
        }
        groups = groups.filter { $0.value.values.contains(where: { $0 > 0 }) }
        guard !groups.isEmpty, groups.count <= 25 else {
            throw SigmaError.invalid("Для диаграммы Парето нужны положительные частоты и не более 25 групп.")
        }
        let keys = groups.keys.sorted(by: Cell.levelPrecedes)
        var overall: [Cell: Double] = [:]
        for frequencies in groups.values {
            for (defect, value) in frequencies { overall[defect, default: 0] += value }
        }
        guard overall.count <= 2_048, overall.values.reduce(0, +).isFinite else { throw Statistics.rangeError }
        let layout = by == nil ? .combined : options.layout
        let ordering = layout == .separate ? groups[keys[0]]! : overall
        let commonOrder = ranked(overall.keys, using: ordering)
        let commonLimit = displayedCount(commonOrder, using: overall, cutoff: cutoff)
        var panels: [Result.Panel] = []
        for key in keys {
            try cancellation()
            let counts = groups[key]!
            let order = layout == .independent ? ranked(counts.keys, using: counts) : commonOrder
            let limit = layout == .independent ? displayedCount(order, using: counts, cutoff: cutoff) : commonLimit
            var ordered = order.prefix(limit).map { ($0.text, counts[$0, default: 0]) }
            if limit < order.count {
                let remaining = order.dropFirst(limit).reduce(0) { $0 + counts[$1, default: 0] }
                let names = Set(order.map(\.text))
                var other = "Прочие"
                while names.contains(other) { other += " ·" }
                ordered.append((other, remaining))
            }
            let total = ordered.reduce(0) { $0 + $1.1 }
            var running = 0.0
            let entries = ordered.enumerated().map { index, item -> Result.Panel.Entry in
                running += item.1
                return .init(label: item.0, frequency: item.1, percent: min(100, item.1 / total * 100),
                             cumulative: index == ordered.count - 1 ? 100 : min(100, running / total * 100))
            }
            panels.append(.init(label: by.map { "\($0.name) = \(key.text)" }, entries: entries))
        }
        let plot = Result(panels: panels, layout: layout, showCumulative: options.showCumulative,
                          xLabel: options.xLabel ?? "Дефект", yLabel: options.yLabel ?? frequencies?.name ?? "Количество")
        try plot.validate()
        let title = options.title ?? "Диаграмма Парето · " + defects.name
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name), metrics: [])
        run.pareto = plot
        run.minitabTables = panels.map { panel in
            MinitabProjectTable(section: panel.label, title: nil, headers: headers,
                rows: panel.entries.map { [.text($0.label), .number($0.frequency), .number($0.percent), .number($0.cumulative)] })
        }
        run.minitabSourceColumns = columns.map(\.id)
        var lines = ["PARETO " + defects.id]
        if let frequencies { lines.append("COUNTS " + frequencies.id) }
        if let by { lines.append("BY " + by.id) }
        if layout == .separate { lines.append("SEPARATE") }
        if layout == .independent { lines.append("INDEPEND") }
        lines.append(cutoff.map { "OTHERS " + String($0) } ?? "NOOTHERS")
        if !options.showCumulative { lines.append("NOCUMULATIVE") }
        lines += ["XLABEL " + SessionSyntax.Token(value: plot.xLabel, quoted: true).text,
                  "YLABEL " + SessionSyntax.Token(value: plot.yLabel, quoted: true).text]
        if options.title != nil { lines.append("TITLE " + SessionSyntax.Token(value: title, quoted: true).text) }
        run.minitabCommandLines = lines.dropLast().map { $0 + ";\n" } + [lines.last! + ".\n"]
        return run
    }

    static func restore(tables: [MinitabProjectTable], lines: [String]) -> Result? {
        let commands = lines.enumerated().compactMap { index, source in
            try? SessionSyntax.read(Substring(source.trimmingCharacters(in: .whitespacesAndNewlines)), number: index + 1)
        }
        let tables = tables.filter { $0.title != "Карта проверки" }
        guard commands.first?.verb == "PARETO", (1...25).contains(tables.count),
              tables.allSatisfy({ $0.headers == headers && (1...2_048).contains($0.rows.count) }) else { return nil }
        let panels = tables.map { table in
            Result.Panel(label: table.section, entries: table.rows.compactMap { row in
                guard row.count == 4, case .text(let label) = row[0], let count = row[1].number,
                      let percent = row[2].number, let cumulative = row[3].number else { return nil }
                return .init(label: label, frequency: count, percent: percent, cumulative: cumulative)
            })
        }
        guard zip(panels, tables).allSatisfy({ $0.entries.count == $1.rows.count }) else { return nil }
        let verbs = Set(commands.map(\.verb))
        let layout: Layout = verbs.contains("INDEPEND") ? .independent : verbs.contains("SEPARATE") ? .separate : .combined
        func label(_ verb: String, fallback: String) -> String {
            commands.first { $0.verb == verb }?.tokens.dropFirst().first?.value ?? fallback
        }
        let plot = Result(panels: panels, layout: layout, showCumulative: !verbs.contains("NOCUMULATIVE"),
                          xLabel: label("XLABEL", fallback: "Дефект"), yLabel: label("YLABEL", fallback: "Количество"))
        return (try? plot.validate()) == nil ? nil : plot
    }

    static func ranked(_ keys: Dictionary<Cell, Double>.Keys, using values: [Cell: Double]) -> [Cell] {
        keys.sorted {
            let first = values[$0, default: 0], second = values[$1, default: 0]
            return first == second ? Cell.levelPrecedes($0, $1) : first > second
        }
    }

    static func displayedCount(_ order: [Cell], using values: [Cell: Double], cutoff: Double?) -> Int {
        guard let cutoff, cutoff < 100 else { return order.count }
        let total = values.values.reduce(0, +)
        var running = 0.0
        for (index, category) in order.enumerated() {
            running += values[category, default: 0]
            if running / total * 100 > cutoff { return index + 1 }
        }
        return order.count
    }
}
