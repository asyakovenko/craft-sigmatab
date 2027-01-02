import Foundation

// Show which side of the decision boundary a rounded p-value falls on.
public func reportedPValue(_ value: Double?, alpha: Double? = nil, format: (Double?) -> String = { number in
    guard let number else { return "—" }
    if number > 0 && number < 1e-12 {
        return number.formatted(.number.notation(.scientific).precision(.significantDigits(1...17)))
    }
    return Cell.number(number).text
}) -> String {
    let text = format(value)
    let threshold = alpha ?? 0.05
    guard let value, value.isFinite, value != threshold, text == format(threshold) else { return text }
    return (value < threshold ? "< " : "> ") + text
}

extension MinitabProjectTable {
    static func varianceLevel(in tables: [Self]) -> Double? {
        let methods = tables.filter {
            ($0.section == EqualVariances.title || $0.section == TwoVariances.title)
                && $0.title == "Гипотезы и уровень значимости" && $0.headers == ["H₀", "H₁", "α"]
        }
        guard methods.count == 1, let method = methods.first, method.rows.count == 1,
              let row = method.rows.first, row.count == 3, let level = row[2].number,
              level > 0, level < 1 else { return nil }
        return level
    }

    static func inferenceProbability(_ value: Double, level: Double?) -> String {
        // NODEFAULT may omit TMETHOD. Do not invent a 5% level for these tables.
        guard let level else { return AnalysisMetric.reportText(value, precise: true) }
        return reportedPValue(value, alpha: level)
    }

    public func resultText(_ cell: Cell, column: Int) -> String {
        guard let value = cell.number, headers.indices.contains(column),
              title == "Описательная статистика" || title == "Оценка парной разности",
              headers.contains("Стандартная ошибка среднего") else { return cell.text }
        let name = headers[column]
        if name == "Среднее" || name.hasPrefix("Нижняя граница ") || name.hasPrefix("Верхняя граница ") {
            return AnalysisMetric.reportText(value, precise: true)
        }
        return cell.text
    }

    public func probabilityColumn(generalLinear: Bool) -> Int? {
        if generalLinear { return headers.firstIndex(of: "p") }
        if title == "Итог проверки", headers == ["α", "p-value", "Вывод"] { return 1 }
        guard title == "Проверка гипотезы" || title == "Критерии равенства дисперсий" else { return nil }
        return headers.firstIndex(of: "p-value")
    }
}

extension AnalysisRun {
    // Format only the display copy. The project and worksheet keep binary64 values.
    public func inferenceDisplayTable(_ table: MinitabProjectTable) -> MinitabProjectTable {
        let ranks = rankTest != nil || oneSampleNonparametric != nil
        let equivalence = [OneSampleEquivalence.title, TwoSampleEquivalence.title,
                           TwoSampleEquivalence.pairedTitle, CrossoverEquivalence.title].contains(title)
        let variance = table.section == EqualVariances.title || table.section == TwoVariances.title
        let interval = variance && table.title == "Доверительный интервал для отношения" && table.headers.count == 4
        let column: Int?
        let level: Double?
        var precise: [Int] = []
        if ranks || (equivalence && ["Метод", "Параметры проверки", "Разность среднего и целевого значения",
                                      "Разность средних", "Отношение средних"].contains(table.title ?? "")) {
            precise = table.headers.indices.filter { index in
                let header = table.headers[index]
                if ranks {
                    return ["Медиана", "Оценка медианы Уолша", "Оценка Ходжеса–Лемана",
                            "Нижняя граница", "Верхняя граница", "Порог K"].contains(header)
                }
                return header == "Значение" || header.hasPrefix("Нижн") || header.hasPrefix("Верхн")
                    || header == "Разность" || header == "Отношение"
            }
            guard !precise.isEmpty else { return table }
            column = nil
            level = nil
        } else if variance {
            column = table.headers == ["Метод", "Статистика", "DF1", "DF2", "p-value"] ? 4 : nil
            guard column != nil || interval else { return table }
            level = MinitabProjectTable.varianceLevel(in: minitabTables ?? [])
        } else {
            // TOST can show just the individual tests without the method table.
            if table.title == "Решение", table.headers == ["H₀", "H₁", "p", "Результат"] { column = 2 }
            else if table.title == "Проверка гипотез", table.headers == ["H₀", "DF", "T", "p"] { column = 3 }
            else { return table }
            let levels = (minitabTables ?? []).filter {
                ($0.title == "Метод" || $0.title == "Параметры проверки") && $0.headers == ["Параметр", "Значение"]
            }.flatMap(\.rows).compactMap { row -> Double? in
                guard row.count == 2, row[0] == .text("Уровень значимости α"),
                      let x = row[1].number, x > 0, x <= 0.5 else { return nil }
                return x
            }
            level = levels.count == 1 ? levels.first : nil
        }
        let rows = table.rows.map { row in
            var cells = row
            if let column, row.indices.contains(column), let p = row[column].number {
                cells[column] = .text(MinitabProjectTable.inferenceProbability(p, level: level))
            } else {
                let indices = interval && row.count == 4 && row[0] == .text("F-тест") ? [2, 3] : precise
                for i in indices where row.indices.contains(i) {
                    if let x = row[i].number { cells[i] = .text(AnalysisMetric.reportText(x, precise: true)) }
                }
            }
            return cells
        }
        return .init(section: table.section, title: table.title, headers: table.headers, rows: rows)
    }
}

public enum ResultTableExport {
    /// Converts one table already selected for display. It does not select tables from an analysis.
    public static func blocks(for table: MinitabProjectTable, missing: String = "—", hidesUpperTriangle: Bool = false, wrapsStemLeaves: Bool = false) throws -> [ResultRTF.Block] {
        try table.validate()
        var blocks: [ResultRTF.Block] = []
        if let section = table.section { blocks.append(.text(section)) }
        if let title = table.title { blocks.append(.text(title)) }
        let probability = table.probabilityColumn(generalLinear: false)
        blocks.append(.headedTable(headers: table.headers, rows: table.rows.enumerated().map { index, row in
            row.enumerated().map { column, cell in
                if hidesUpperTriangle && column > index + 1 { return "" }
                if column == probability, let p = cell.number {
                    return reportedPValue(p, alpha: table.headers.first == "α" ? row.first?.number : nil)
                }
                let value = cell == .missing ? missing : table.resultText(cell, column: column)
                // Long unbroken leaves otherwise run off the page in HTML readers.
                guard wrapsStemLeaves, column == 2, value.utf8.count > 30,
                      value.utf8.allSatisfy({ (48...57).contains($0) }) else { return value }
                let bytes = Array(value.utf8)
                return stride(from: 0, to: bytes.count, by: 30).map {
                    String(decoding: bytes[$0..<min($0 + 30, bytes.count)], as: UTF8.self)
                }.joined(separator: "\u{200B}")
            }
        }))
        return blocks
    }
}
