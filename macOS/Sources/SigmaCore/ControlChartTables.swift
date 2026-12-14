import Foundation

public enum ControlChartTables {
    static func table(_ chart: ControlChartSeries) -> MinitabProjectTable {
        let staged = chart.points.first?.stage != nil
        let rows: [[Cell]] = chart.points.map { point in
            let row: [Cell] = [
                .number(Double(point.index)), point.label.map(Cell.text) ?? .missing, .number(Double(point.size)),
                point.value.map(Cell.number) ?? .missing, point.limits.map { .number($0.lower) } ?? .missing,
                point.limits.map { .number($0.center) } ?? .missing, point.limits.map { .number($0.upper) } ?? .missing,
                .number(point.isSignal ? 1 : 0)
            ]
            if chart.kind == .zone { return row + [point.zoneScore.map(Cell.number) ?? .missing] }
            let rules: Cell = point.tests.isEmpty ? .missing : .text(point.tests.map(String.init).joined(separator: " "))
            let stageFields = [point.stage.map(Cell.text) ?? .missing,
                               point.startsStage.map { .number($0 ? 1 : 0) } ?? .missing]
            if rareEventKinds.contains(chart.kind) {
                return row + [rules, point.benneyan.map { .number($0 ? 1 : 0) } ?? .missing,
                              chart.unit.map { .text($0.rawValue) } ?? .missing] + (staged ? stageFields : [])
            }
            if individualKinds.contains(chart.kind) { return row + stageFields + [rules] }
            if subgroupKinds.contains(chart.kind) || chart.kind.attributeCommand != nil {
                var fields = [rules, chart.axisLabel.map(Cell.text) ?? .missing]
                if chart.kind.attributeCommand != nil { fields.append(point.exposure.map(Cell.number) ?? .missing) }
                return row + fields + (staged ? stageFields : [])
            }
            return row
        }
        return .init(section: nil, title: tableTitle(chart.kind),
                     headers: pointHeaders(chart.kind, staged: staged), rows: rows)
    }

    private static let displayHeaders = ["Линия", "Первая точка", "Последняя точка", "Значение", "Процентиль"]

    private static func displayTitle(_ kind: ControlChartKind) -> String {
        "\(kind.rawValue.uppercased()) · линии отображения"
    }

    static func displayTable(_ chart: ControlChartSeries) -> MinitabProjectTable? {
        guard let lines = chart.rareEventDisplayLines, !lines.isEmpty else { return nil }
        return .init(section: nil, title: displayTitle(chart.kind), headers: displayHeaders, rows: lines.map { line in
            [.text(line.kind.rawValue), .number(Double(line.start)), .number(Double(line.end)),
             .number(line.value), line.percentile.map(Cell.number) ?? .missing]
        })
    }

    static func isRareEventDisplayTable(_ table: MinitabProjectTable) -> Bool {
        table.headers == displayHeaders && rareEventKinds.contains { table.title == displayTitle($0) }
    }

    private static let insideStageLabels = MinitabProjectTable(section: nil, title: "T · подписи стадий",
        headers: ["Режим"], rows: [[.text("INLABELS")]])

    static func stageLabelTable(_ chart: ControlChartSeries) -> MinitabProjectTable? {
        chart.kind == .t && chart.rareEventLabelsInside == true ? insideStageLabels : nil
    }

    static func isStageLabelTable(_ table: MinitabProjectTable) -> Bool {
        table.title == insideStageLabels.title && table.headers == insideStageLabels.headers
    }

    private static let observationLimitTitle = "T · последние наблюдения"
    private static let observationLimitHeaders = ["Число наблюдений"]

    static func observationLimitTable(_ chart: ControlChartSeries) -> MinitabProjectTable? {
        guard chart.kind == .t, let count = chart.rareEventDisplayCount, count > 0 else { return nil }
        return .init(section: nil, title: observationLimitTitle, headers: observationLimitHeaders,
                     rows: [[.text(String(count))]])
    }

    static func isObservationLimitTable(_ table: MinitabProjectTable) -> Bool {
        table.title == observationLimitTitle && table.headers == observationLimitHeaders
    }

    private static let splitTitle = "T · сегменты"
    private static let splitHeaders = ["Режим"]

    static func splitTable(_ chart: ControlChartSeries) -> MinitabProjectTable? {
        guard chart.kind == .t, let split = chart.rareEventSplit else { return nil }
        let value: String
        switch split {
        case .stages: value = "Stages"
        case .size(let size): value = String(size)
        }
        return .init(section: nil, title: splitTitle, headers: splitHeaders, rows: [[.text(value)]])
    }

    static func isSplitTable(_ table: MinitabProjectTable) -> Bool {
        table.title == splitTitle && table.headers == splitHeaders
    }

    private static func restoreDisplayLines(in tables: [MinitabProjectTable], kind: ControlChartKind,
                                            count: Int) -> [RareEventDisplayLine]? {
        guard let table = tables.first(where: { $0.title == displayTitle(kind) && $0.headers == displayHeaders }),
              !table.rows.isEmpty else { return nil }
        var lines: [RareEventDisplayLine] = []
        for row in table.rows {
            guard row.count == displayHeaders.count, let role = RareEventDisplayLine.Kind(rawValue: row[0].text),
                  let first = row[1].number.flatMap(Int.init(exactly:)), let last = row[2].number.flatMap(Int.init(exactly:)),
                  first > 0, last >= first, last <= count, let value = row[3].number, value.isFinite, value >= 0 else { return nil }
            let percentile = row[4].number
            if role == .percentile {
                guard let percentile, 0 < percentile, percentile < 100 else { return nil }
            } else {
                guard row[4] == .missing, value > 0 else { return nil }
            }
            lines.append(.init(kind: role, start: first, end: last, value: value, percentile: percentile))
        }
        return lines
    }

    private static let individualKinds: Set<ControlChartKind> = [.individuals, .movingRange]
    private static let subgroupKinds: Set<ControlChartKind> = [.mean, .range, .standardDeviation]
    private static let rareEventKinds: [ControlChartKind] = [.g, .t]
    private static let headers = ["Индекс", "Метка", "Размер", "Значение", "НКГ", "Центр", "ВКГ", "Сигнал"]
    static let laneySigmaTitle = "Поправка Лейни (σZ)"

    static func laneySigmaTable(_ value: Double) -> MinitabProjectTable {
        .init(section: nil, title: laneySigmaTitle, headers: ["σZ"], rows: [[.number(value)]])
    }

    static func laneySigma(in table: MinitabProjectTable) -> Double? {
        guard table.title == laneySigmaTitle, table.headers == ["σZ"], table.rows.count == 1,
              let row = table.rows.first, row.count == 1, let value = row.first?.number,
              value.isFinite, value >= 0 else { return nil }
        return value
    }

    private static func pointHeaders(_ kind: ControlChartKind, staged: Bool = false) -> [String] {
        if kind == .zone { return headers + ["Накопленный балл"] }
        if rareEventKinds.contains(kind) {
            return headers + ["Правила", "Benneyan", "Единица"] + (staged ? ["Стадия", "Начало стадии"] : [])
        }
        if individualKinds.contains(kind) { return headers + ["Стадия", "Начало стадии", "Правила"] }
        if subgroupKinds.contains(kind) || kind.attributeCommand != nil {
            var fields = ["Правила", "Подписи оси"]
            if kind.attributeCommand != nil { fields.append("Объём выборки") }
            return headers + fields + (staged ? ["Стадия", "Начало стадии"] : [])
        }
        return headers
    }

    private static func matches(_ table: MinitabProjectTable, kind: ControlChartKind) -> Bool {
        table.title == tableTitle(kind) &&
            (table.headers == pointHeaders(kind) || table.headers == pointHeaders(kind, staged: true))
    }

    private static func tableTitle(_ kind: ControlChartKind) -> String {
        switch kind {
        case .individuals: "I · точки карты"
        case .movingRange: "MR · точки карты"
        case .mean: "X̄ · точки карты"
        case .range: "R · точки карты"
        case .standardDeviation: "S · точки карты"
        case .c, .p, .np, .u, .laneyP, .laneyU: "\(kind.attributeSymbol ?? kind.rawValue.uppercased()) · точки карты"
        case .g: "G · точки карты"
        case .t: "T · точки карты"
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

    public static func isMeasurementPointTable(_ table: MinitabProjectTable) -> Bool {
        laneySigma(in: table) != nil || isRareEventPointTable(table) || isRareEventDisplayTable(table) || isStageLabelTable(table)
            || isObservationLimitTable(table) || isSplitTable(table) || individualKinds.union(subgroupKinds).union(ControlChartKind.attributeKinds)
            .contains { matches(table, kind: $0) }
    }

    static func isRareEventPointTable(_ table: MinitabProjectTable) -> Bool {
        rareEventKinds.contains { matches(table, kind: $0) }
    }

    static func restore(tables: [MinitabProjectTable], lines: [String]) -> [ControlChartSeries]? {
        let verb = lines.first?.split(whereSeparator: \.isWhitespace).first ?? ""
        let command = verb.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: ";."))
        let measurement = ControlCharts.MeasurementMethod.allCases.first {
            command == $0.rawValue || command.count >= 4 && $0.rawValue.hasPrefix(command)
        }
        var kinds = (command.count >= 4 && "ZMRCHART".hasPrefix(command) ? [ControlChartKind.individuals, .movingRange] : measurement?.kinds)
            ?? ControlChartKind.attributeKind(command: command).map { [$0] }
            ?? MultivariateControlChart.Method(rawValue: command)?.kinds ?? TimeWeightedCharts.Method(rawValue: command)?.kinds
        if let assistant = AssistantControlComparison.Kind.allCases.first(where: { command.count >= 4 && $0.command.hasPrefix(command) }) {
            kinds = assistant.series
        }
        if let assistant = AssistantControlComparison.Kind.allCases.first(where: {
            command.count >= 4 && AssistantMonitoringCharts.command($0).hasPrefix(command)
        }) {
            let laney = lines.dropFirst().contains { line in
                let verb = try? SessionSyntax.read(line[...], number: 0).verb
                return verb == "LANEY" || verb == "LANE"
            }
            if laney && assistant == .proportion { kinds = [.laneyP] }
            else if laney && assistant == .defects { kinds = [.laneyU] }
            else { kinds = assistant.series }
        }
        if command.count >= 4 && "BWCHART".hasPrefix(command) {
            let spreads = [ControlChartKind.range, .standardDeviation].filter { kind in tables.contains { matches($0, kind: kind) } }
            guard spreads.count == 1 else { return nil }
            kinds = [.individuals, .movingRange] + spreads
        }
        let availableKinds = kinds ?? rareEventKinds.filter { kind in tables.contains { matches($0, kind: kind) } }
        guard !availableKinds.isEmpty else { return nil }
        var charts: [ControlChartSeries] = []
        for kind in availableKinds {
            let individual = individualKinds.contains(kind)
            let subgroup = subgroupKinds.contains(kind)
            let attribute = kind.attributeCommand != nil
            let rare = rareEventKinds.contains(kind)
            let hasMissingObservations = individual || subgroup || attribute || rare || kind == .generalizedVariance || kind == .hotelling || kind == .mewma
            guard let table = tables.first(where: { matches($0, kind: kind) }),
                  !table.rows.isEmpty, table.rows.count <= WorkbookReading.maxCells / table.headers.count else { return nil }
            let staged = (attribute || subgroup || rare) && table.headers == pointHeaders(kind, staged: true)
            var points: [ControlChartPoint] = []
            var axisLabel: String?
            var unit: RareEventUnit?
            for (offset, row) in table.rows.enumerated() {
                guard row.count == table.headers.count, row[0].number == Double(offset + 1),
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
                var benneyan: Bool?
                var rules = signal == 1 ? [1] : []
                if rare {
                    guard let rowUnit = RareEventUnit(rawValue: row[10].text),
                          rowUnit == .days || (kind == .g ? rowUnit == .opportunities : rowUnit == .hours),
                          unit == nil || unit == rowUnit,
                          size == (value == nil ? 0 : 1),
                          value.map({ $0 >= 0 }) ?? true else { return nil }
                    unit = rowUnit
                    if row[9] != .missing {
                        guard kind == .g, let flag = row[9].number, flag == 0 || flag == 1,
                              flag == 0 || value == 0 else { return nil }
                        benneyan = flag == 1
                    }
                }
                if individual || staged {
                    let labelIndex = individual ? 8 : attribute || rare ? 11 : 10
                    let stageField = row[labelIndex], boundaryField = row[labelIndex + 1]
                    if case .text(let label) = stageField, !label.isEmpty,
                       let boundary = boundaryField.number, boundary == 0 || boundary == 1 {
                        stage = label
                        startsStage = boundary == 1
                        guard boundary == 1 || points.last?.stage == label else { return nil }
                    } else if staged || stageField != .missing || boundaryField != .missing || points.last?.stage != nil {
                        return nil
                    }
                }
                if subgroup || attribute {
                    if offset == 0, case .text(let name) = row[9], !name.isEmpty { axisLabel = name }
                    guard row[9] == (axisLabel.map(Cell.text) ?? .missing) else { return nil }
                }
                if individual || subgroup || attribute || rare {
                    let field = row[individual ? 10 : 8]
                    let tokens = field == .missing ? [] : field.text.split(separator: " ")
                    rules = tokens.compactMap { Int($0) }
                    let maximum = kind == .individuals || kind == .mean || kind == .t ? 8 : 4
                    guard rules.count == tokens.count, Set(rules).count == rules.count,
                          rules.allSatisfy({ (1...maximum).contains($0) }),
                          (rules.isEmpty && benneyan != true) == (signal == 0) else { return nil }
                }
                let exposure = attribute ? row[10].number : nil
                if attribute {
                    if kind == .c || value == nil {
                        guard row[10] == .missing else { return nil }
                    } else {
                        guard let exposure, exposure.isFinite, exposure > 0,
                              size == (Int(exactly: exposure) ?? 0),
                              kind == .u || exposure.rounded(.towardZero) == exposure else { return nil }
                    }
                }
                points.append(.init(index: offset + 1, label: row[1] == .missing ? nil : row[1].text, size: size,
                                    exposure: exposure, value: value, limits: limits, tests: rules, benneyan: benneyan,
                                    zoneScore: score, stage: stage, startsStage: startsStage))
            }
            var chart = ControlChartSeries(kind: kind, points: points, unit: unit, axisLabel: axisLabel)
            if rare { chart.rareEventDisplayLines = restoreDisplayLines(in: tables, kind: kind, count: points.count) }
            if kind == .t {
                if tables.contains(where: { isStageLabelTable($0) && $0.rows == insideStageLabels.rows }) {
                    chart.rareEventLabelsInside = true
                }
                if let rows = tables.first(where: isObservationLimitTable)?.rows,
                   rows.count == 1, let row = rows.first, row.count == 1,
                   case .text(let text) = row[0], let count = Int(text), count > 0 {
                    chart.rareEventDisplayCount = count
                }
                if let rows = tables.first(where: isSplitTable)?.rows,
                   rows.count == 1, let row = rows.first, row.count == 1, case .text(let value) = row[0] {
                    if value == "Stages" { chart.rareEventSplit = .stages }
                    else if let size = Int(value), size > 0 { chart.rareEventSplit = .size(size) }
                }
            }
            charts.append(chart)
        }
        return charts
    }
}
