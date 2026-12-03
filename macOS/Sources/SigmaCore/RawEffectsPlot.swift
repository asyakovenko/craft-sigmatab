import Foundation

public enum RawEffectsPlot {
    public static let mainTitle = "График главных эффектов"
    public static let interactionTitle = "График взаимодействий"
    public static let panelSection = "ANOVA · Средние по данным"
    public static let optionsSection = "ANOVA · Параметры графика средних"

    static func tables(response: Column, factors: [Column], interaction: Bool, full: Bool,
                       title: String?, lower: Double?, upper: Double?, trials: Column? = nil, cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        guard factors.count >= (interaction ? 2 : 1), Set(factors.map(\.id)).count == factors.count,
              !factors.contains(where: { $0.id == response.id }), response.kind == .numeric else {
            throw SigmaError.invalid("Выберите числовой отклик и разные столбцы факторов.")
        }
        if let lower, let upper, lower >= upper { throw SigmaError.invalid("Минимум оси должен быть меньше максимума.") }
        func observation(_ row: Int) -> (value: Double, weight: Double)? {
            guard let y = response.values[row].number, y.isFinite else { return nil }
            guard let trials else { return (y, 1) }
            guard trials.values.indices.contains(row), let n = trials.values[row].number,
                  n.isFinite, n > 0, y >= 0, y <= n else { return nil }
            return (y / n, n)
        }
        var grand = 0.0, totalWeight = 0.0
        for row in response.values.indices {
            guard let (value, weight) = observation(row) else { continue }
            totalWeight += weight
            grand += (value - grand) / totalWeight * weight
        }
        guard totalWeight > 0, totalWeight.isFinite, grand.isFinite else { throw SigmaError.invalid("Нет доступных числовых значений отклика.") }
        let settings = MinitabProjectTable(section: optionsSection, title: title ?? ((interaction ? interactionTitle : mainTitle) + " для " + response.name),
            headers: ["Фактор", "Тип", "Общая средняя", "Минимум Y", "Максимум Y", "Полная матрица"],
            rows: factors.map { [.text($0.name), .text(interaction ? "INTERACT" : "MAIN"), .number(grand),
                                  lower.map(Cell.number) ?? .missing, upper.map(Cell.number) ?? .missing, .number(full ? 1 : 0)] })
        var tables = [settings], remaining = WorkbookReading.maxCells / 3
        for i in factors.indices {
            let partners = interaction ? factors.indices.filter { i < $0 || (full && factors.count > 2 && i != $0) } : [i]
            for j in partners {
                try cancellation()
                let axis = factors[j], series = factors[i]
                var buckets = [Cell: [Cell: (mean: Double, weight: Double)]]()
                var xs = [Cell](), groups = [Cell](), seenX = Set<Cell>(), seenGroups = Set<Cell>()
                for k in response.values.indices {
                    if k.isMultiple(of: 1024) { try cancellation() }
                    guard k < axis.values.count, k < series.values.count else { continue }
                    let x = axis.values[k], group = interaction ? series.values[k] : Cell.text("Среднее")
                    if x != .missing, seenX.insert(x).inserted { xs.append(x) }
                    if group != .missing, seenGroups.insert(group).inserted { groups.append(group) }
                    guard x != .missing, group != .missing, let (value, weight) = observation(k) else { continue }
                    let prior = buckets[x]?[group] ?? (mean: 0.0, weight: 0.0)
                    let total = prior.weight + weight
                    let mean = prior.mean + (value - prior.mean) / total * weight
                    guard total.isFinite, mean.isFinite else { throw Statistics.rangeError }
                    if prior.weight == 0 {
                        remaining -= 1
                        guard remaining >= 0 else { throw SigmaError.invalid("Слишком много точек для графика.") }
                    }
                    buckets[x, default: [:]][group] = (mean, total)
                }
                if axis.kind != .text { xs.sort(by: Cell.levelPrecedes) }
                if series.kind != .text { groups.sort(by: Cell.levelPrecedes) }
                let order = Dictionary(uniqueKeysWithValues: groups.enumerated().map { ($0.element, $0.offset) })
                var rows = [[Cell]]()
                for x in xs {
                    guard let points = buckets[x] else { continue }
                    for group in points.keys.sorted(by: { order[$0]! < order[$1]! }) {
                        rows.append([x, group, .number(points[group]!.mean)])
                    }
                }
                guard !rows.isEmpty else { throw SigmaError.invalid("Для выбранных факторов нет совместных наблюдений.") }
                tables.append(.init(section: panelSection, title: interaction ? axis.name + " × " + series.name : axis.name,
                    headers: [axis.name, interaction ? series.name : "", response.name], rows: rows))
            }
        }
        return tables
    }
}
