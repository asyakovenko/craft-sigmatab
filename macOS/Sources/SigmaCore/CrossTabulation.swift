import Foundation

enum CrossTabulation {
    static let title = "Таблица сопряжённости и критерий χ²"

    enum Display: String, CaseIterable {
        case counts = "COUNTS", expected = "EXPECTED", residuals = "RESIDUALS"
        case standardized = "SRESIDUALS", adjusted = "ARESIDUALS", contribution = "XRESIDUALS"
        case rowPercent = "ROWPERCENTS", columnPercent = "COLPERCENTS", totalPercent = "TOTPERCENTS"

        var title: String {
            switch self {
            case .counts: "Наблюдаемые частоты"
            case .expected: "Ожидаемые частоты"
            case .residuals: "Остатки"
            case .standardized: "Стандартизованные остатки"
            case .adjusted: "Скорректированные остатки"
            case .contribution: "Вклады в χ² Пирсона"
            case .rowPercent: "Проценты по строкам"
            case .columnPercent: "Проценты по столбцам"
            case .totalPercent: "Проценты от общего числа"
            }
        }
    }

    static func categories(_ rows: Column, _ columns: Column, frequency: Column?,
                           cancellation: () throws -> Void) throws -> CorrespondenceAnalysis.Table {
        guard rows.id != columns.id, frequency.map({ $0.kind == .numeric && $0.id != rows.id && $0.id != columns.id }) ?? true else {
            throw SigmaError.invalid("Укажите отдельные столбцы для строк, столбцов и числовых частот.")
        }
        var counts: [Cell: [Cell: Double]] = [:]
        var columnLevels = Set<Cell>()
        for (index, pair) in zip(rows.values, columns.values).enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            let (row, column) = pair
            guard row != .missing, row != .text(""), column != .missing, column != .text("") else { continue }
            guard row.number?.isFinite != false, column.number?.isFinite != false else { throw Statistics.rangeError }
            var weight = 1.0
            if let frequency {
                weight = index < frequency.values.count ? frequency.values[index].number ?? 0 : 0
                guard weight.isFinite else { throw Statistics.rangeError }
                if weight < 1 { continue }
                guard CorrespondenceAnalysis.validFrequency(weight) else {
                    throw SigmaError.invalid("Частоты должны быть целыми числами.")
                }
            }
            counts[row, default: [:]][column, default: 0] += weight
            columnLevels.insert(column)
        }
        func ordered(_ levels: Set<Cell>, accordingTo input: Column) -> [Cell] {
            var remaining = levels
            let order = (input.levelOrder ?? []).filter { remaining.remove($0) != nil }
            return order + remaining.sorted(by: Cell.levelPrecedes)
        }
        let rowOrder = ordered(Set(counts.keys), accordingTo: rows)
        let columnOrder = ordered(columnLevels, accordingTo: columns)
        guard rowOrder.count >= 2, columnOrder.count >= 2 else {
            throw SigmaError.invalid("Для сравнения нужны хотя бы две категории строк и два столбца.")
        }
        guard rowOrder.count <= WorkbookReading.maxCells / columnOrder.count else { throw Statistics.rangeError }
        return .init(rowNames: rowOrder.map { rows.displayText(for: $0) },
                     columnNames: columnOrder.map { columns.displayText(for: $0) },
                     frequencies: rowOrder.map { row in columnOrder.map { counts[row]?[$0] ?? 0 } })
    }

    static func tables(_ input: CorrespondenceAnalysis.Table, rowHeading: String, columnHeading: String?,
                       display: [Display], test: Bool, margins: Bool,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let rows = input.rowNames.count, columns = input.columnNames.count
        let tableWidth = columns + (margins ? 2 : 1)
        let tableHeight = rows + (margins ? 1 : 0)
        guard tableHeight <= (WorkbookReading.maxCells - 24) / tableWidth / max(1, display.count) else {
            throw Statistics.rangeError
        }
        var columnTotals = Array(repeating: 0.0, count: columns)
        let rowTotals = input.frequencies.map { row in
            for (j, count) in row.enumerated() { columnTotals[j] += count }
            return row.reduce(0, +)
        }
        let total = rowTotals.reduce(0, +)
        guard total <= 9_007_199_254_740_991, total > 0 else { throw Statistics.rangeError }
        guard rowTotals.allSatisfy({ $0 > 0 }), columnTotals.allSatisfy({ $0 > 0 }) else {
            throw SigmaError.invalid("Исключите категории, у которых сумма наблюдений равна нулю.")
        }
        var outputs = Array(repeating: [[Cell]](), count: display.count)
        var pearson = 0.0, likelihood = 0.0, belowOne = 0, belowFive = 0
        let marginalStatistics: Set<Display> = [.counts, .rowPercent, .columnPercent, .totalPercent]
        for (i, row) in input.frequencies.enumerated() {
            try cancellation()
            var outputRows = Array(repeating: [Cell.text(input.rowNames[i])], count: display.count)
            for (j, observed) in row.enumerated() {
                let rowTotal = rowTotals[i], columnTotal = columnTotals[j]
                let expected = rowTotal * columnTotal / total
                let difference = observed - expected
                let contribution = difference * difference / expected
                if test {
                    pearson += contribution
                    likelihood += observed == 0 ? expected : observed * log(observed / expected) - difference
                    if expected < 1 { belowOne += 1 }
                    if expected < 5 { belowFive += 1 }
                }
                for (index, statistic) in display.enumerated() {
                    let value: Double = switch statistic {
                    case .counts: observed
                    case .expected: expected
                    case .residuals: difference
                    case .standardized: difference / sqrt(expected)
                    case .adjusted: difference / sqrt(expected * ((total - rowTotal) / total) * ((total - columnTotal) / total))
                    case .contribution: contribution
                    case .rowPercent: 100 * observed / rowTotal
                    case .columnPercent: 100 * observed / columnTotal
                    case .totalPercent: 100 * observed / total
                    }
                    outputRows[index].append(.number(value))
                }
            }
            for (index, statistic) in display.enumerated() {
                if margins && marginalStatistics.contains(statistic) {
                    let value: Double = switch statistic {
                    case .counts: rowTotals[i]
                    case .rowPercent: 100
                    default: 100 * rowTotals[i] / total
                    }
                    outputRows[index].append(.number(value))
                }
                outputs[index].append(outputRows[index])
            }
        }
        let heading = columnHeading.map { rowHeading + " / " + $0 } ?? rowHeading
        var tables = zip(display, outputs).map { statistic, values in
            let hasMargins = margins && marginalStatistics.contains(statistic)
            let headers = [heading] + input.columnNames + (hasMargins ? ["Всего"] : [])
            var rows = values
            if hasMargins {
                let totals = (columnTotals + [total]).map { count -> Cell in
                    .number(statistic == .counts ? count : statistic == .columnPercent ? 100 : 100 * count / total)
                }
                rows.append([.text("Всего")] + totals)
            }
            return MinitabProjectTable(section: title, title: statistic.title, headers: headers, rows: rows)
        }
        if test {
            let df = (rows - 1) * (columns - 1)
            func result(_ name: String, _ value: Double) throws -> [Cell] {
                [.text(name), .number(value), .number(Double(df)),
                 belowOne > 0 ? .missing : .number(try ChiSquare.survival(value, df: df))]
            }
            tables.append(.init(section: title, title: "Проверка гипотезы о независимости",
                                headers: ["Метод", "χ²", "DF", "p-value"],
                                rows: try [result("Пирсон", pearson), result("Отношение правдоподобия", max(0, 2 * likelihood))]))
            if belowFive > 0 {
                tables.append(.init(section: title, title: "Малые ожидаемые частоты",
                                    headers: ["Ожидаемая частота", "Число ячеек"],
                                    rows: [[.text("Меньше 5"), .number(Double(belowFive))],
                                           [.text("Меньше 1"), .number(Double(belowOne))]]))
            }
        }
        return tables
    }
}
