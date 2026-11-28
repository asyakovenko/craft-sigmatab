import Foundation

enum ControlChartTables {
    static func table(_ chart: ControlChartSeries) -> MinitabProjectTable {
        let rows: [[Cell]] = chart.points.map { point in
            let row: [Cell] = [
                .number(Double(point.index)), point.label.map(Cell.text) ?? .missing, .number(Double(point.size)),
                point.value.map(Cell.number) ?? .missing, point.limits.map { .number($0.lower) } ?? .missing,
                point.limits.map { .number($0.center) } ?? .missing, point.limits.map { .number($0.upper) } ?? .missing,
                .number(point.isSignal ? 1 : 0)
            ]
            return chart.kind == .zone ? row + [point.zoneScore.map(Cell.number) ?? .missing] : row
        }
        return .init(section: nil, title: tableTitle(chart.kind), headers: pointHeaders(chart.kind), rows: rows)
    }

    private static let headers = ["Индекс", "Метка", "Размер", "Значение", "НКГ", "Центр", "ВКГ", "Сигнал"]

    private static func pointHeaders(_ kind: ControlChartKind) -> [String] {
        kind == .zone ? headers + ["Накопленный балл"] : headers
    }

    private static func tableTitle(_ kind: ControlChartKind) -> String {
        switch kind {
        case .cusumUpper: "CUSUM · верхняя сумма"
        case .cusumLower: "CUSUM · нижняя сумма"
        case .vMask: "CUSUM с V-маской · точки карты"
        case .movingAverage: "Скользящее среднее · точки карты"
        case .zone: "Зонная карта · точки и баллы"
        case .generalizedVariance: "Обобщённая дисперсия · точки карты"
        case .hotelling: "T² Хотеллинга · точки карты"
        case .mewma: "MEWMA · точки карты"
        default: "EWMA · точки карты"
        }
    }

    static func restore(tables: [MinitabProjectTable], lines: [String]) -> [ControlChartSeries]? {
        guard let verb = lines.first?.split(whereSeparator: \.isWhitespace).first else { return nil }
        let command = verb.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: ";."))
        let kinds = MultivariateControlChart.Method(rawValue: command)?.kinds ?? TimeWeightedCharts.Method(rawValue: command)?.kinds
        guard let kinds else { return nil }
        var charts: [ControlChartSeries] = []
        for kind in kinds {
            let hasMissingObservations = kind == .generalizedVariance || kind == .hotelling || kind == .mewma
            let headers = pointHeaders(kind)
            guard let table = tables.first(where: { $0.title == tableTitle(kind) && $0.headers == headers }),
                  !table.rows.isEmpty, table.rows.count <= WorkbookReading.maxCells / headers.count else { return nil }
            var points: [ControlChartPoint] = []
            for (offset, row) in table.rows.enumerated() {
                guard row.count == headers.count, row[0].number == Double(offset + 1),
                      let rawSize = row[2].number, let size = Int(exactly: rawSize),
                      size >= (hasMissingObservations ? 0 : 1),
                      let signal = row[7].number, signal == 0 || signal == 1 else { return nil }
                let value = row[3].number
                guard value?.isFinite == true || (hasMissingObservations && row[3] == .missing && signal == 0) else {
                    return nil
                }
                let limits: ControlLimits?
                if let lower = row[4].number, lower.isFinite, let center = row[5].number, center.isFinite,
                   let upper = row[6].number, upper.isFinite, lower <= center, center <= upper {
                    limits = .init(lower: lower, center: center, upper: upper)
                } else {
                    guard kind == .vMask || hasMissingObservations && value == nil,
                          row[4...6].allSatisfy({ $0 == .missing }), signal == 0 else { return nil }
                    limits = nil
                }
                let score = kind == .zone ? row[8].number : nil
                guard kind != .zone || score.map({ $0.isFinite && $0 >= 0 }) == true else { return nil }
                points.append(.init(index: offset + 1, label: row[1] == .missing ? nil : row[1].text, size: size,
                                    exposure: nil, value: value, limits: limits,
                                    tests: signal == 1 ? [1] : [], benneyan: nil, zoneScore: score))
            }
            charts.append(.init(kind: kind, points: points, unit: nil))
        }
        return charts
    }
}
