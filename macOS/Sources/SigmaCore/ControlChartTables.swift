import Foundation

public enum ControlChartTables {
    static func table(_ chart: ControlChartSeries) -> MinitabProjectTable {
        let rows: [[Cell]] = chart.points.map { point in
            let row: [Cell] = [
                .number(Double(point.index)), point.label.map(Cell.text) ?? .missing, .number(Double(point.size)),
                point.value.map(Cell.number) ?? .missing, point.limits.map { .number($0.lower) } ?? .missing,
                point.limits.map { .number($0.center) } ?? .missing, point.limits.map { .number($0.upper) } ?? .missing,
                .number(point.isSignal ? 1 : 0)
            ]
            if chart.kind == .zone { return row + [point.zoneScore.map(Cell.number) ?? .missing] }
            if individualKinds.contains(chart.kind) {
                return row + [point.stage.map(Cell.text) ?? .missing,
                              point.startsStage.map { .number($0 ? 1 : 0) } ?? .missing,
                              point.tests.isEmpty ? .missing : .text(point.tests.map(String.init).joined(separator: " "))]
            }
            return row
        }
        return .init(section: nil, title: tableTitle(chart.kind), headers: pointHeaders(chart.kind), rows: rows)
    }

    private static let individualKinds: Set<ControlChartKind> = [.individuals, .movingRange]
    private static let headers = ["Индекс", "Метка", "Размер", "Значение", "НКГ", "Центр", "ВКГ", "Сигнал"]

    private static func pointHeaders(_ kind: ControlChartKind) -> [String] {
        if kind == .zone { return headers + ["Накопленный балл"] }
        if individualKinds.contains(kind) { return headers + ["Стадия", "Начало стадии", "Правила"] }
        return headers
    }

    private static func tableTitle(_ kind: ControlChartKind) -> String {
        switch kind {
        case .individuals: "I · точки карты"
        case .movingRange: "MR · точки карты"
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

    public static func isIndividualPointTable(_ table: MinitabProjectTable) -> Bool {
        individualKinds.contains { table.title == tableTitle($0) && table.headers == pointHeaders($0) }
    }

    static func restore(tables: [MinitabProjectTable], lines: [String]) -> [ControlChartSeries]? {
        guard let verb = lines.first?.split(whereSeparator: \.isWhitespace).first else { return nil }
        let command = verb.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: ";."))
        let individual = ControlCharts.IndividualMethod.allCases.first {
            command == $0.rawValue || command.count >= 4 && $0.rawValue.hasPrefix(command)
        }
        let kinds = individual?.kinds
            ?? MultivariateControlChart.Method(rawValue: command)?.kinds ?? TimeWeightedCharts.Method(rawValue: command)?.kinds
        guard let kinds else { return nil }
        var charts: [ControlChartSeries] = []
        for kind in kinds {
            let individual = individualKinds.contains(kind)
            let hasMissingObservations = individual || kind == .generalizedVariance || kind == .hotelling || kind == .mewma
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
                var stage: String?
                var startsStage: Bool?
                var rules = signal == 1 ? [1] : []
                if individual {
                    if case .text(let label) = row[8], !label.isEmpty,
                       let boundary = row[9].number, boundary == 0 || boundary == 1 {
                        stage = label
                        startsStage = boundary == 1
                        guard boundary == 1 || points.last?.stage == label else { return nil }
                    } else if row[8] != .missing || row[9] != .missing || points.last?.stage != nil { return nil }
                    let tokens = row[10] == .missing ? [] : row[10].text.split(separator: " ")
                    rules = tokens.compactMap { Int($0) }
                    guard rules.count == tokens.count, rules == Set(rules).sorted(),
                          rules.allSatisfy({ (1...(kind == .movingRange ? 4 : 8)).contains($0) }),
                          rules.isEmpty == (signal == 0) else { return nil }
                }
                points.append(.init(index: offset + 1, label: row[1] == .missing ? nil : row[1].text, size: size,
                                    exposure: nil, value: value, limits: limits, tests: rules, benneyan: nil,
                                    zoneScore: score, stage: stage, startsStage: startsStage))
            }
            charts.append(.init(kind: kind, points: points, unit: nil))
        }
        return charts
    }
}
