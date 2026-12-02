import Foundation

public enum PoissonGoodness {
    public static let title = "Критерий согласия для распределения Пуассона"
    public static let countsTitle = "Наблюдаемые и ожидаемые частоты"

    static func report(sheet: Worksheet, variable: Column, frequency: Column?, specifiedMean: Double?,
                       command: String, cancellation: () throws -> Void) throws -> AnalysisRun {
        guard variable.kind == .numeric, frequency.map({ $0.kind == .numeric && $0.values.count == variable.values.count }) ?? true else {
            throw SigmaError.invalid("Выберите числовые столбцы наблюдений и частот одинаковой длины.")
        }
        var counts: [Int: Double] = [:], n = 0.0, sum = 0.0
        for (i, cell) in variable.values.enumerated() {
            if i.isMultiple(of: 1024) { try cancellation() }
            guard let value = cell.number else { continue }
            let weight: Double
            if let frequency {
                guard let f = frequency.values[i].number else { continue }
                guard f.isFinite, f >= 0, f.rounded() == f else { throw SigmaError.invalid("Частоты должны быть целыми и неотрицательными.") }
                weight = f
            } else { weight = 1 }
            guard let k = Int(exactly: value), k >= 0, value < 9_007_199_254_740_992 else {
                throw SigmaError.invalid("Число событий должно быть неотрицательным целым.")
            }
            guard weight > 0 else { continue }
            n += weight
            guard n < 9_007_199_254_740_992 else { throw Statistics.rangeError }
            sum += value * weight
            counts[k, default: 0] += weight
        }
        let levels = counts.keys.sorted()
        guard let first = levels.first, let last = levels.last, last - first >= 2 else {
            throw SigmaError.invalid("Для критерия нужны как минимум три возможные категории.")
        }
        let mean = specifiedMean ?? (sum / n)
        guard mean > 0, mean.isFinite else { throw SigmaError.invalid("Среднее распределения Пуассона должно быть положительным.") }
        func tails(at k: Int) throws -> (cdf: Double, upper: Double) {
            if k < 0 { return (0, 1) }
            let tails = try ChiSquare.gammaTails(mean, shape: Double(k + 1))
            return (tails.upper, tails.lower)
        }
        // Binary searches avoid iterating through gaps in sparse count data.
        func firstTrue(in range: ClosedRange<Int>, _ condition: (Int) throws -> Bool) rethrows -> Int {
            var low = range.lowerBound, high = range.upperBound
            while low < high {
                let mid = low + (high - low) / 2
                if try condition(mid) { high = mid } else { low = mid + 1 }
            }
            return low
        }
        let leftIndex = try firstTrue(in: 0...max(0, levels.count - 3)) { try n * tails(at: levels[$0]).cdf >= 2 }
        let low = levels[leftIndex]
        let earliestRight = firstTrue(in: (leftIndex + 1)...(levels.count - 1)) { levels[$0] >= low + 2 }
        let rightEnd = try firstTrue(in: earliestRight...levels.count) { try n * tails(at: levels[$0] - 1).upper < 2 }
        let high = levels[max(earliestRight, rightEnd - 1)]
        func mass(_ lower: Int, _ upper: Int) throws -> Double {
            if lower == upper { return exp(Double(lower) * log(mean) - mean - lgamma(Double(lower) + 1)) }
            let start = try tails(at: lower - 1), end = try tails(at: upper)
            return start.cdf > 0.5 ? start.upper - end.upper : end.cdf - start.cdf
        }
        var rows: [[Cell]] = [], cursor = 0, chi = 0.0
        func append(_ label: String, through limit: Int, probability: Double) throws {
            let expected = n * probability
            guard expected > 0, expected.isFinite else { throw Statistics.rangeError }
            var observed = 0.0
            while cursor < levels.count, levels[cursor] <= limit {
                observed += counts[levels[cursor]]!
                cursor += 1
            }
            let delta = observed - expected, contribution = delta * delta / expected
            chi += contribution
            guard chi.isFinite else { throw Statistics.rangeError }
            rows.append([.text(label), .number(probability), .number(observed), .number(expected), .number(contribution)])
        }
        try append(low == 0 ? "0" : "≤" + String(low), through: low, probability: tails(at: low).cdf)
        var start = low + 1
        while start < high {
            try cancellation()
            guard rows.count < WorkbookReading.maxCells / 5 else { throw Statistics.rangeError }
            let end = try n * mass(start, start) >= 2 ? start : firstTrue(in: start...(high - 1)) { try n * mass(start, $0) >= 2 }
            try append(start == end ? String(start) : "\(start)–\(end)", through: end, probability: mass(start, end))
            start = end + 1
        }
        try append("≥" + String(high), through: last, probability: tails(at: high - 1).upper)
        let df = rows.count - (specifiedMean == nil ? 2 : 1)
        let p = try ChiSquare.survival(chi, df: df)
        var report = AnalysisRun(title: title + " · " + variable.name, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [variable.name], metrics: [])
        report.minitabTables = [
            .init(section: nil, title: "Параметры распределения", headers: ["N", "Среднее выборки", "Среднее распределения"],
                  rows: [[.number(n), .number(sum / n), .number(mean)]]),
            .init(section: nil, title: countsTitle, headers: [variable.name, "Вероятность", "Наблюдаемая частота", "Ожидаемая частота", "Вклад в χ²"], rows: rows),
            .init(section: nil, title: "Критерий χ²", headers: ["Степени свободы", "χ²", "p-value"],
                  rows: [[.number(Double(df)), .number(chi), .number(p)]])
        ]
        report.minitabSourceColumns = ([variable] + [frequency].compactMap { $0 }).map(\.id)
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        return report
    }
}
