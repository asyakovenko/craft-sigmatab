import Foundation

public enum AnalysisOfMeans {
    public static let title = "Анализ средних"
    public static let section = "ANOM · Границы решения"

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        (table.section == section || table.section?.hasPrefix(section + "\n") == true) && table.headers.count == 7 && table.rows.count >= 2
            && table.rows.allSatisfy { row in
                row.count == 7 && row[0] != .missing && row.dropFirst().allSatisfy { $0.number?.isFinite == true }
            }
    }

    public static func figureTitle(in table: MinitabProjectTable) -> String? {
        guard let value = table.section, value.hasPrefix(section + "\n") else { return nil }
        return String(value.dropFirst(section.count + 1))
    }

    static func countTable(response: Column, sampleSize: Int?, alpha: Double, title: String?) throws -> MinitabProjectTable {
        guard response.kind == .numeric, alpha > 0, alpha < 1, sampleSize.map({ $0 > 0 }) ?? true else {
            throw SigmaError.invalid("Проверьте числовой отклик, размер выборки и уровень значимости.")
        }
        var values = [Double]()
        for cell in response.values where cell != .missing {
            guard values.count < 500, let y = cell.number, y.isFinite, y >= 0, y == y.rounded(),
                  sampleSize.map({ y <= Double($0) }) ?? true else {
                throw SigmaError.invalid("Укажите до 500 неотрицательных целых счётчиков. Число дефектных единиц не может превышать размер выборки.")
            }
            values.append(y / Double(sampleSize ?? 1))
        }
        guard values.count >= 2 else { throw SigmaError.invalid("Для анализа средних нужны минимум две выборки.") }
        let k = Double(values.count)
        let mean = try Statistics.center(values)
        let sd = sampleSize.map { sqrt(mean * (1 - mean) / Double($0)) } ?? sqrt(mean)
        let tail = alpha / (k == 2 ? 2 : 2 * k)
        guard tail > 0 else { throw Statistics.rangeError }
        let width = -Statistics.normalQuantile(tail) * sd * sqrt((k - 1) / k)
        let lower = max(0, mean - width)
        let upper = sampleSize == nil ? mean + width : min(1, mean + width)
        guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
        let label = sampleSize == nil ? "Число событий" : "Доля"
        let name = sampleSize == nil ? "Анализ средних Пуассона" : "Биномиальный анализ средних"
        let rows: [[Cell]] = values.enumerated().map { i, value in
            let signal = value <= lower || value >= upper
            return [.number(Double(i + 1)), .number(value), .number(mean), .number(lower), .number(upper),
                    .number(signal ? 1 : 0), .number(alpha)]
        }
        return .init(section: section, title: title ?? (name + " для " + response.name),
                     headers: ["Выборка", label, "Средняя", "Нижняя граница", "Верхняя граница", "Сигнал", "α"], rows: rows)
    }
    private struct Summary {
        var count = 0
        var mean = 0.0
        var ss = 0.0

        mutating func add(_ y: Double) {
            count += 1
            let delta = y - mean
            mean += delta / Double(count)
            ss += delta * (y - mean)
        }
    }

    private static func sidak(_ alpha: Double, comparisons: Int, df: Double) throws -> Double {
        try StudentT.inverseSurvival(-expm1(log1p(-alpha) / Double(comparisons)) / 2, df: df)
    }

    private static func critical(alpha: Double, levels: Int, df: Double, balanced: Bool) throws -> Double {
        if balanced && levels == 2 { return try StudentT.inverseSurvival(alpha / 2, df: df) }
        guard balanced, (0.001...0.1).contains(alpha) else { return try sidak(alpha, comparisons: levels, df: df) }

        // Balanced-design critical-value curves used by Minitab 22 at the four tabulated alpha levels.
        let anchors = [0.1, 0.05, 0.01, 0.001]
        let coefficients = [
            [1.2092, 0.7992, 0.6238, 0.4797, 1.6819, -0.2155, 0.4529, -0.6095],
            [1.7011, 0.6047, 0.7102, 1.4605, 1.9102, 0.2250, 0.6300, -0.2202],
            [2.3539, 0.5176, 0.7107, 4.3161, 2.3629, 4.6400, 1.8640, 0.3204],
            [3.1981, 0.3619, 0.7886, 8.3489, 3.1003, 22.7005, 5.1277, 0.7271]
        ]
        let x = log(Double(levels)), y = log(Double(levels - 2)), z = 1 / (df - 1)
        func h(_ c: [Double]) -> Double {
            c[0] + c[1] * pow(x, c[2]) + (c[3] + c[4] * x) * z + (c[5] + c[6] * y + c[7] * y * y) * z * z
        }
        let i = alpha > anchors[1] ? 0 : (alpha > anchors[2] ? 1 : 2)
        let fraction = (anchors[i] - alpha) / (anchors[i] - anchors[i + 1])
        return h(coefficients[i]) + fraction * (h(coefficients[i + 1]) - h(coefficients[i]))
    }

    static func normalTables(response: Column, factors: [Column], alpha: Double, title: String?,
                             cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        guard (1...2).contains(factors.count), Set(([response] + factors).map(\.id)).count == factors.count + 1,
              response.kind == .numeric, alpha > 0, alpha < 1 else {
            throw SigmaError.invalid("Укажите числовой отклик, один или два разных фактора и уровень значимости между 0 и 1.")
        }
        var grand = Summary(), cells = [[Cell]: Summary]()
        var margins = Array(repeating: [Cell: Summary](), count: factors.count)
        for (i, cell) in response.values.enumerated() {
            if i.isMultiple(of: 1024) { try cancellation() }
            guard let y = cell.number, y.isFinite else { continue }
            let key = factors.map { i < $0.values.count ? $0.values[i] : .missing }
            guard !key.contains(.missing) else { continue }
            grand.add(y)
            cells[key, default: Summary()].add(y)
            for j in key.indices { margins[j][key[j], default: Summary()].add(y) }
        }
        let levels = factors.indices.map { HeatmapAnalysis.orderedLevels(Set(margins[$0].keys), in: factors[$0]) }
        let balanced = Set(cells.values.map(\.count)).count == 1
        let df = Double(grand.count - cells.count)
        guard df > 0, levels.allSatisfy({ $0.count >= 2 }) else {
            throw SigmaError.invalid("Нужны как минимум два уровня каждого фактора и остаточные степени свободы.")
        }
        let maxLevels = factors.count == 1 ? 100 : 50
        guard levels.allSatisfy({ $0.count <= maxLevels }) else { throw SigmaError.invalid("Допустимо до \(maxLevels) уровней каждого фактора.") }
        if factors.count == 2 && (!balanced || levels[0].count * levels[1].count != cells.count) {
            throw SigmaError.invalid("Для двух факторов нужны все сочетания уровней и равное число наблюдений в каждой ячейке.")
        }
        let mse = cells.values.reduce(0) { $0 + $1.ss } / df
        let total = Double(grand.count)
        guard mse.isFinite, mse >= 0, grand.mean.isFinite else { throw Statistics.rangeError }
        func row(_ label: String, _ value: Double, _ center: Double, _ width: Double) throws -> [Cell] {
            let lower = center - width, upper = center + width
            guard value.isFinite, lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
            return [.text(label), .number(value), .number(center), .number(lower), .number(upper),
                    .number(value < lower || value > upper ? 1 : 0), .number(alpha)]
        }
        func table(_ caption: String, axis: String, rows: [[Cell]], figureTitle: String? = nil) -> MinitabProjectTable {
            .init(section: figureTitle.map { section + "\n" + $0 } ?? section, title: caption, headers: [axis, caption == "Эффекты взаимодействия" ? "Эффект" : "Среднее", "Центр", "Нижняя граница", "Верхняя граница", "Сигнал", "α"], rows: rows)
        }
        var tables = [MinitabProjectTable]()
        if factors.count == 2 {
            let a = levels[0].count, b = levels[1].count
            let comparisons = a == 2 && b == 2 ? 1 : (min(a, b) == 2 ? max(a, b) : a * b)
            let width = try sidak(alpha, comparisons: comparisons, df: df) * sqrt(mse * Double((a - 1) * (b - 1)) / total)
            var rows = [[Cell]]()
            for first in levels[0] {
                try cancellation()
                for second in levels[1] {
                    let effect = cells[[first, second]]!.mean - margins[0][first]!.mean - margins[1][second]!.mean + grand.mean
                    rows.append(try row(first.text + " · " + second.text, effect, 0, width))
                }
            }
            tables.append(table("Эффекты взаимодействия", axis: factors.map(\.name).joined(separator: " · "), rows: rows,
                                figureTitle: title ?? ("Двухфакторный анализ средних для " + response.name)))
        }
        for i in factors.indices {
            let h = try critical(alpha: alpha, levels: levels[i].count, df: df, balanced: balanced)
            let rows = try levels[i].map { level in
                let group = margins[i][level]!, n = Double(group.count)
                return try row(level.text, group.mean, grand.mean, h * sqrt(mse * (total - n) / (total * n)))
            }
            let caption = factors.count == 1 ? (title ?? ("Нормальный анализ средних для " + response.name)) : "Главные эффекты для " + factors[i].name
            tables.append(table(caption, axis: factors[i].name, rows: rows))
        }
        return tables
    }
}
