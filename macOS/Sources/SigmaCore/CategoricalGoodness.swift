import Foundation

public enum CategoricalGoodness {
    public static let title = "Критерий согласия χ² для одной переменной"

    static func report(sheet: Worksheet, raw: Column?, counts: [Double]?, labels: [Cell]?, probabilities: [Double]?,
                       historical: [Double]?, sources: [Column], command: String, fractionalCounts: Bool = false, cancellation: () throws -> Void) throws -> AnalysisRun {
        let categories: [Cell], observed: [Double]
        if let raw {
            guard counts == nil, labels == nil else { throw SigmaError.invalid("Выберите исходные категории или сводные частоты.") }
            var totals: [Cell: Double] = [:]
            for (index, cell) in raw.values.enumerated() where cell != .missing {
                if index.isMultiple(of: 1024) { try cancellation() }
                totals[cell, default: 0] += 1
            }
            let levels = HeatmapAnalysis.orderedLevels(Set(totals.keys), in: raw)
            observed = levels.map { totals[$0]! }
            categories = levels.map { .text(raw.displayText(for: $0)) }
        } else {
            guard let counts, counts.count >= 2 else { throw SigmaError.invalid("Укажите минимум две наблюдаемые частоты.") }
            observed = counts
            categories = labels ?? counts.indices.map { .number(Double($0 + 1)) }
        }
        let k = observed.count, n = observed.reduce(0, +)
        guard k >= 2, k <= WorkbookReading.maxCells / 5, categories.count == k, !categories.contains(.missing),
              Set(categories).count == k, n.isFinite, n > 0,
              observed.allSatisfy({ $0.isFinite && $0 >= 0 && (fractionalCounts || $0.rounded() == $0) }) else {
            throw SigmaError.invalid("Проверьте категории и целые неотрицательные частоты.")
        }
        let proportions: [Double]
        if let historical {
            let total = historical.reduce(0, +)
            guard probabilities == nil, total.isFinite, total > 0, historical.allSatisfy({ $0 >= 0 && $0.rounded() == $0 }) else {
                throw SigmaError.invalid("Проверьте исторические частоты.")
            }
            proportions = historical.map { $0 / total }
        } else {
            proportions = probabilities ?? Array(repeating: 1 / Double(k), count: k)
        }
        guard proportions.count == k, proportions.allSatisfy({ $0 > 0 && $0 <= 1 }),
              abs(proportions.reduce(0, +) - 1) <= 1e-9 else {
            throw SigmaError.invalid("Для каждой категории укажите положительную долю. Сумма долей должна равняться единице.")
        }
        var chi = 0.0
        let rows = try observed.indices.map { i -> [Cell] in
            if i.isMultiple(of: 1024) { try cancellation() }
            let expected = n * proportions[i], delta = observed[i] - expected
            let contribution = delta * (delta / expected)
            chi += contribution
            guard chi.isFinite else { throw Statistics.rangeError }
            return [.text(categories[i].text), .number(proportions[i]), .number(observed[i]), .number(expected), .number(contribution)]
        }
        let p = try ChiSquare.survival(chi, df: k - 1)
        var seen = Set<String>()
        let unique = sources.filter { seen.insert($0.id).inserted }
        var run = AnalysisRun(title: ([title] + unique.prefix(1).map(\.name)).joined(separator: " · "),
                              worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: unique.map(\.name), metrics: [])
        run.minitabTables = [
            .init(section: nil, title: PoissonGoodness.countsTitle, headers: ["Категория","Заданная доля","Наблюдаемая частота","Ожидаемая частота","Вклад в χ²"], rows: rows),
            .init(section: nil, title: "Критерий χ²", headers: ["N","Степени свободы","χ²","p-value"],
                  rows: [[.number(n), .number(Double(k - 1)), .number(chi), .number(p)]])
        ]
        run.minitabSourceColumns = unique.map(\.id)
        run.minitabCommandLines = command.components(separatedBy: .newlines)
        return run
    }
}
