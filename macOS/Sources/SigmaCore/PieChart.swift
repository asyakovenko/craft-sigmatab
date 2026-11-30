import Foundation

public struct PieChart {
    public enum Style: Int, CaseIterable {
        case pie, donut, semicircle

        public var title: String {
            switch self {
            case .pie: "Круг"
            case .donut: "Кольцо"
            case .semicircle: "Полукольцо"
            }
        }
    }

    public enum Order: CaseIterable {
        case original, increasing, decreasing

        public var title: String {
            switch self {
            case .original: "По категориям или строкам листа"
            case .increasing: "От меньшего сектора к большему"
            case .decreasing: "От большего сектора к меньшему"
            }
        }
    }

    public struct Labels: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let category = Self(rawValue: 1)
        public static let amount = Self(rawValue: 2)
        public static let percent = Self(rawValue: 4)
    }

    public struct Slice {
        public let name: String
        public let colorIndex: Int
        public let amount: Double
        public let fraction: Double
    }

    public struct Panel {
        public let name: String
        public let slices: [Slice]
    }

    public let style: Style
    public let angle: Double
    public let diameter: Double
    public let labels: Labels
    public let legend: Bool
    public let columns: Int?
    public let margin: Double?
    public let panels: [Panel]

    private static let tableSection = "PIECHART · Секторы"
    private static let headers = ["Номер панели", "Панель", "Цвет", "Категория", "Значение", "Доля"]

    public static func isPieTable(_ table: MinitabProjectTable) -> Bool { table.section == tableSection }

    public init?(table: MinitabProjectTable) {
        guard Self.isPieTable(table), table.headers == Self.headers,
              (1...WorkbookReading.maxCells / Self.headers.count).contains(table.rows.count),
              let parts = table.title?.split(separator: " "), parts.count == 7,
              let code = Int(parts[0]), let style = Style(rawValue: code),
              let angle = Double(parts[1]), angle.isFinite, let diameter = Double(parts[2]), (0...1).contains(diameter), diameter > 0,
              let labels = Int(parts[3]), (0...7).contains(labels), parts[4] == "0" || parts[4] == "1",
              let columns = Int(parts[5]), (0...64).contains(columns),
              let margin = Double(parts[6]), margin == -1 || (0...0.25).contains(margin) else { return nil }
        var fragments: [(name: String, slices: [Slice], colors: Set<Int>)] = []
        for row in table.rows {
            guard row.count == Self.headers.count,
                  let key = row[0].number, let index = Int(exactly: key), (0...fragments.count).contains(index),
                  let color = row[2].number, let palette = Int(exactly: color), palette >= 0,
                  case .text(let category) = row[3], let amount = row[4].number, amount > 0, amount.isFinite,
                  let fraction = row[5].number, (0...1).contains(fraction) else { return nil }
            let name = row[1] == .missing ? "" : row[1].text
            if index == fragments.count { fragments.append((name: name, slices: [], colors: [])) }
            guard fragments[index].name == name, fragments[index].colors.insert(palette).inserted else { return nil }
            fragments[index].slices.append(.init(name: category, colorIndex: palette, amount: amount, fraction: fraction))
        }
        guard fragments.allSatisfy({ abs($0.slices.reduce(0, { $0 + $1.fraction }) - 1) <= 1e-10 }) else { return nil }
        self.style = style
        self.angle = angle
        self.diameter = diameter
        self.labels = Labels(rawValue: labels)
        legend = parts[4] == "1"
        self.columns = columns == 0 ? nil : columns
        self.margin = margin < 0 ? nil : margin
        panels = fragments.map { .init(name: $0.name, slices: $0.slices) }
    }

    struct Options {
        var style = Style.pie
        var order = Order.original
        var angle = 90.0
        var diameter = 1.0
        var combine = 0.0
        var labels: Labels = []
        var legend = true
        var omitMissing = false
        var separate = false
        var columns: Int?
        var margin: Double?
    }

    private struct Totals {
        var amounts: [Cell: Double] = [:]
        var order: [Cell] = []
    }

    static func tables(categories: Column, summary: Column?, grouping: [Column], frequency: Column?,
                       includedRows: Set<Int>?, exclude: Bool, options: Options,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let inputs = [categories] + grouping + [summary, frequency].compactMap { $0 }
        let count = categories.dataRowCount
        guard count > 0, inputs.allSatisfy({ $0.dataRowCount == count && $0.values.count >= count }),
              summary?.kind != .text, frequency == nil || frequency?.kind == .numeric else {
            throw SigmaError.invalid("Столбцы диаграммы должны иметь одинаковую длину. Для значений и частот выберите числовые данные.")
        }
        guard options.angle.isFinite, options.diameter > 0, options.diameter <= 1, (0...100).contains(options.combine) else {
            throw SigmaError.invalid("Проверьте угол, диаметр и порог объединения секторов.")
        }

        var groups: [[Cell]: Totals] = [:]
        var colors: [Cell: Int] = [:]
        for row in 0..<count {
            if row.isMultiple(of: 256) { try cancellation() }
            if let includedRows, includedRows.contains(row + 1) == exclude { continue }
            let level = categories.values[row]
            let key = grouping.map { $0.values[row] }
            guard level.number?.isFinite != false,
                  key.allSatisfy({ $0.number?.isFinite != false }) else { throw Statistics.rangeError }
            if options.omitMissing, level == .missing || key.contains(.missing) { continue }
            let value: Double
            if let summary {
                guard let amount = summary.values[row].number else { continue }
                guard amount.isFinite, amount >= 0 else { throw SigmaError.invalid("Значение в строке \(row + 1) должно быть неотрицательным.") }
                value = amount
            } else { value = 1 }
            let repetitions: Double
            if let frequency {
                guard let weight = frequency.values[row].number else { continue }
                guard weight >= 0, Int(exactly: weight) != nil else {
                    throw SigmaError.invalid("Частота в строке \(row + 1) должна быть целым неотрицательным числом.")
                }
                repetitions = weight
            } else { repetitions = 1 }
            let amount = value * repetitions
            guard amount.isFinite else { throw Statistics.rangeError }
            if amount == 0 { continue }
            if colors[level] == nil { colors[level] = colors.count }
            if groups[key]?.amounts[level] == nil { groups[key, default: Totals()].order.append(level) }
            groups[key, default: Totals()].amounts[level, default: 0] += amount
            guard groups.count <= 512 else { throw SigmaError.invalid("Диаграмма превышает 512 панелей.") }
        }
        guard !groups.isEmpty else { throw SigmaError.invalid("Нет наблюдений с положительным вкладом в диаграмму.") }

        func orderIndex(_ column: Column) -> [Cell: Int] {
            (column.levelOrder ?? []).enumerated().reduce(into: [:]) { index, entry in
                if index[entry.element] == nil { index[entry.element] = entry.offset }
            }
        }
        func precedes(_ left: Cell, _ right: Cell, indices: [Cell: Int]) -> Bool {
            if left == .missing { return false }
            if right == .missing { return true }
            let first = indices[left] ?? Int.max, second = indices[right] ?? Int.max
            return first == second ? Cell.levelPrecedes(left, right) : first < second
        }
        let orderedGroups = grouping.map(orderIndex)
        let categoryOrder = orderIndex(categories)
        let keys = groups.keys.sorted { a, b in
            guard let axis = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
            return precedes(a[axis], b[axis], indices: orderedGroups[axis])
        }
        let results = try keys.map { key -> Panel in
            try cancellation()
            guard let group = groups[key] else { throw Statistics.rangeError }
            let levels = summary != nil ? group.order : group.order.sorted { precedes($0, $1, indices: categoryOrder) }
            let total = levels.reduce(0) { $0 + group.amounts[$1, default: 0] }
            guard total.isFinite, total > 0 else { throw Statistics.rangeError }
            var slices: [Slice] = []
            var other = 0.0
            for level in levels {
                let value = group.amounts[level, default: 0]
                let fraction = value / total
                if options.combine > 0, fraction <= options.combine / 100 {
                    other += value
                } else {
                    let display = level == .text("") ? "Пустая строка" : categories.displayText(for: level)
                    slices.append(.init(name: display, colorIndex: colors[level, default: 0], amount: value, fraction: fraction))
                }
            }
            if options.order != .original {
                slices.sort { options.order == .increasing ? $0.amount < $1.amount : $0.amount > $1.amount }
            }
            if other > 0 {
                slices.append(.init(name: "Другие", colorIndex: colors.count, amount: other, fraction: other / total))
            }
            let title = zip(grouping, key).map { $0.name + " = " + $0.displayText(for: $1) }.joined(separator: " · ")
            return .init(name: title, slices: slices)
        }
        let settings = [String(options.style.rawValue), String(options.angle), String(options.diameter),
                        String(options.labels.rawValue), options.legend ? "1" : "0",
                        String(options.columns ?? 0), String(options.margin ?? -1)].joined(separator: " ")
        return try (options.separate ? results.map { [$0] } : [results]).map { panels in
            let rows = panels.enumerated().flatMap { index, panel in
                panel.slices.map { slice -> [Cell] in
                    [.number(Double(index)), panel.name.isEmpty ? .missing : .text(panel.name), .number(Double(slice.colorIndex)),
                     .text(slice.name), .number(slice.amount), .number(slice.fraction)]
                }
            }
            let table = MinitabProjectTable(section: tableSection, title: settings, headers: headers, rows: rows)
            guard PieChart(table: table) != nil else { throw Statistics.rangeError }
            return table
        }
    }
}
