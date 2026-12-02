import Foundation

extension TTestResult {
    public func sampleStatisticsTable(labels: [String]) -> MinitabProjectTable? {
        guard sampleSummaries.count == 2, labels.count == 2 else { return nil }
        let rows = zip(labels, sampleSummaries).map { label, sample -> [Cell] in
            let deviation = sqrt(sample.variance)
            return [.text(label), .number(Double(sample.count)), .number(sample.mean),
                    .number(deviation), .number(deviation / sqrt(Double(sample.count)))]
        }
        return .init(section: nil, title: "Описательная статистика",
                     headers: ["Выборка", "N", "Среднее", "Стандартное отклонение", "Стандартная ошибка среднего"],
                     rows: rows)
    }
}

enum TTestReport: String {
    case one = "Одновыборочный t-тест"
    case paired = "Парный t-тест"
    case independent = "Двухвыборочный t-тест"

    private static let historicalSuffix = " · прежняя версия листа"
    private static let settingsSection = "Craft SigmaTab · t-тест"
    private static let settingsTitle = "Параметры теста"
    private static let settingsHeaders = ["Тип", "Описание"]

    struct Restored {
        let kind: TTestReport
        let historical: Bool
        let inputs: [String]
        let parameters: [String]
        let metrics: [AnalysisMetric]
        let settings: MinitabProjectTable?
        let metricTable: MinitabProjectTable?
    }

    static func exportSettings(_ report: AnalysisRun) -> MinitabProjectTable? {
        guard kind(report.title) != nil, !report.metrics.isEmpty,
              !report.inputs.isEmpty || !report.parameters.isEmpty else { return nil }
        let rows = report.inputs.map { [Cell.text("Вход"), .text($0)] }
            + report.parameters.map { [.text("Параметр"), .text($0)] }
        return .init(section: settingsSection, title: settingsTitle, headers: settingsHeaders, rows: rows)
    }

    static func restore(title: String, tables: [MinitabProjectTable], lines: [String],
                        source: Worksheet?, sourceColumns: [String], plots: TTestPlots?) -> Restored? {
        guard let kind = kind(title) else { return nil }
        var settings: MinitabProjectTable?
        var inputs: [String] = [], parameters: [String] = []
        let candidates = tables.filter {
            $0.section == settingsSection && $0.title == settingsTitle && $0.headers == settingsHeaders
        }
        if candidates.count == 1, let saved = candidates.first, (1...16).contains(saved.rows.count) {
            for row in saved.rows {
                guard row.count == 2, case .text(let field) = row[0], case .text(let text) = row[1] else {
                    return nil
                }
                switch field {
                case "Вход": inputs.append(text)
                case "Параметр": parameters.append(text)
                default: return nil
                }
            }
            settings = saved
        }
        var metricTable: MinitabProjectTable?
        var metrics: [AnalysisMetric] = []
        if let table = tables.first(where: { $0.section == nil && $0.title == nil && $0.headers == ["Показатель", "Значение"] }),
           (4...9).contains(table.rows.count) {
            let rows = table.rows.compactMap { row -> AnalysisMetric? in
                guard row.count == 2, case .text(let label) = row[0], let value = row[1].number, value.isFinite else { return nil }
                return AnalysisMetric(label, value)
            }
            let names = Set(rows.map(\.name))
            if names.count == table.rows.count,
               names.isSuperset(of: [kind == .paired ? "Пары (N)" : "Наблюдения (N)", "Пропуски", "Оценка", "Стандартная ошибка"]) {
                metricTable = table
                metrics = rows
            }
        }
        guard settings != nil || metricTable != nil else { return nil }
        let historical = title.hasSuffix(historicalSuffix)
        if settings == nil {
            let columns = sourceColumns.compactMap { id in source?.columns.first { $0.id == id } }
            if let legacy = SessionCommands.archivedTTestReport(lines, kind: kind, columns: columns, plots: plots, historical: historical) {
                inputs = legacy.inputs
                parameters = legacy.parameters
            }
        }
        return Restored(kind: kind, historical: historical, inputs: inputs, parameters: parameters,
                        metrics: metrics, settings: settings, metricTable: metricTable)
    }

    private static func kind(_ title: String) -> Self? {
        Self(rawValue: title.hasSuffix(historicalSuffix) ? String(title.dropLast(historicalSuffix.count)) : title)
    }
}
