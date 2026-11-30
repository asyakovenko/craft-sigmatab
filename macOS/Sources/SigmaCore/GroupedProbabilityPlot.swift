import Foundation

public struct GroupedProbabilityPlot {
    public enum Distribution: String, CaseIterable, Sendable {
        case normal = "NORMAL", lognormal = "LNORMAL"

        public var title: String { self == .normal ? "Нормальное" : "Логнормальное" }
    }

    public struct Group {
        public let label: String
        public let count: Int
        public let fit: NormalProbabilityPlot
    }

    public enum PercentileLabels: Int {
        case hidden = 0, both, measurement, probability
    }

    public struct PercentileLine {
        public let group: Int
        public let score: Double
        public let measurement: Double
        public let labels: PercentileLabels
    }

    struct Options {
        var distribution: Distribution = .normal
        var scale: NormalityTest.Scale = .percent
        var confidence: Double? = 0.95
        var overlay = false
        var title: String?
        var windowTitle: String?
        var percentileValues: [Double] = []
        var percentilesAreMeasurements = false
        var percentileLabels: PercentileLabels = .both
    }

    public let title: String
    public let axis: String
    public let distribution: Distribution
    public let scale: NormalityTest.Scale
    public let confidence: Double?
    public let groups: [Group]
    public let percentileLines: [PercentileLine]

    private static let summary = "PPLOT · Параметры"
    private static let coordinates = "PPLOT · Точки"
    private static let labels = "PPLOT · Столбцы"
    private static let labelHeaders = ["Роль", "Столбец"]
    private static let percentiles = "PPLOT · Процентили"
    private static let percentileHeaders = ["Номер группы", "Квантиль", "Измерение", "Подписи"]
    static let maxPercentiles = 100

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == summary || table.section == coordinates || table.section == labels || table.section == percentiles
    }

    static func reports(in sheet: Worksheet, responses: [Column], by keys: [Column], frequencies: [Column], options: Options,
                        command: [String], cancellation: () throws -> Void) throws -> [AnalysisRun] {
        guard !responses.isEmpty, responses.allSatisfy({ $0.kind == .numeric }),
              Set(responses.map(\.id)).count == responses.count, keys.count <= 3 else {
            throw SigmaError.invalid("Выберите числовые измерения и до трёх столбцов группировки для PPLOT.")
        }
        guard frequencies.count <= 1 || frequencies.count == responses.count else { throw Statistics.rangeError }
        let lognormal = options.distribution == .lognormal
        if options.percentilesAreMeasurements {
            guard !lognormal || options.percentileValues.allSatisfy({ $0 > 0 }) else {
                throw SigmaError.invalid("Для DVALUE логнормального графика укажите положительные значения.")
            }
        } else {
            guard options.percentileValues.allSatisfy({ $0 > 0 && $0 < 100 }) else {
                throw SigmaError.invalid("Для PTILES укажите процентили строго между 0 и 100.")
            }
        }
        let inputs = responses.enumerated().map { index, column in
            (column: column, frequency: frequencies.count > 1 ? frequencies[index] : frequencies.first)
        }
        let batches = options.overlay ? [inputs] : inputs.map { [$0] }
        return try batches.map { batch in
            let columns = batch.map(\.column)
            var groups: [Group] = []
            for (column, frequency) in batch {
                for sample in try CapabilityCase.split([column], by: keys, cancellation: cancellation) {
                    let values = try observations(sample, frequencies: frequency, cancellation: cancellation)
                    if values.isEmpty { continue }
                    let label = columns.count > 1 && !keys.isEmpty
                        ? column.name + " · " + sample.column.name : sample.column.name
                    guard values.count >= 2,
                          options.distribution == .normal || values.allSatisfy({ $0 > 0 }) else {
                        throw SigmaError.invalid("Для ряда «\(label)» нужны два измерения. Логнормальное распределение требует положительных значений.")
                    }
                    let input = options.distribution == .lognormal ? values.map(log) : values
                    let plot = try NormalProbabilityPlot.fit(sorted: input.sorted(), adjustedScale: true, medianRank: true,
                                                              cancellation: cancellation)
                    groups.append(Group(label: label, count: values.count, fit: plot))
                    guard groups.count <= 512 else { throw Statistics.rangeError }
                }
            }
            let axis = columns.count == 1 ? columns[0].name : "Измерение"
            let title = options.title ?? "Вероятностный график · " + axis
            let settings: [Cell] = [.text(options.distribution.rawValue), .text(options.scale.rawValue),
                                    options.confidence.map(Cell.number) ?? .missing]
            let rows = groups.map { group -> [Cell] in
                let fit = group.fit
                return [.text(group.label), .number(Double(group.count)), .number(fit.mean), .number(fit.sigma),
                        .number(fit.test.statistic), .number(fit.test.pValue)] + settings
            }
            let points = groups.enumerated().flatMap { index, group in
                group.fit.points.map { point -> [Cell] in
                    [.number(Double(index)), .number(Double(point.id)), .number(point.value), .number(point.quantile)]
                }
            }
            var seenFrequencies = Set<String>()
            let frequencyColumns = batch.compactMap(\.frequency).filter { seenFrequencies.insert($0.id).inserted }
            var tables = [
                MinitabProjectTable(section: summary, title: title,
                    headers: ["Группа", "N", "Расположение", "Масштаб", "AD", "p", "Распределение", "Шкала", "Доверие"], rows: rows),
                MinitabProjectTable(section: labels, title: nil, headers: labelHeaders,
                    rows: columns.map { [.text("Измерение"), .text($0.name)] }
                        + keys.map { [.text("Группировка"), .text($0.name)] }
                        + frequencyColumns.map { [.text("Частота"), .text($0.name)] }),
                MinitabProjectTable(section: coordinates, title: nil,
                    headers: ["Номер группы", "Ранг", axis, "Квантиль"], rows: points)
            ]
            guard Self(tables: tables) != nil else {
                throw SigmaError.invalid("Для вероятностного графика нужны группы с ненулевым разбросом.")
            }
            if !options.percentileValues.isEmpty {
                let references = try groups.enumerated().flatMap { index, group in
                    try options.percentileValues.map { value -> [Cell] in
                        let fit = group.fit
                        let score: Double, measurement: Double
                        if options.percentilesAreMeasurements {
                            measurement = value
                            score = ((lognormal ? log(value) : value) - fit.mean) / fit.sigma
                        } else {
                            score = Statistics.normalQuantile(value / 100)
                            let estimate = fit.mean + score * fit.sigma
                            measurement = lognormal ? exp(estimate) : estimate
                        }
                        guard (score * score).isFinite, measurement.isFinite,
                              abs(measurement) != WorkbookReading.minitabMissingNumber,
                              !lognormal || measurement > 0 else { throw Statistics.rangeError }
                        return [.number(Double(index)), .number(score), .number(measurement),
                                .number(Double(options.percentileLabels.rawValue))]
                    }
                }
                tables.append(.init(section: percentiles, title: nil, headers: percentileHeaders, rows: references))
            }
            var report = AnalysisRun(title: options.windowTitle ?? title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name),
                                     parameters: (keys + frequencyColumns).map(\.name), metrics: [])
            report.minitabTables = tables
            var seenSources = Set<String>()
            report.minitabSourceColumns = (columns + keys + frequencyColumns).map(\.id).filter { seenSources.insert($0).inserted }
            report.minitabCommandLines = command
            return report
        }
    }

    private static func observations(_ sample: CapabilityCase, frequencies: Column?,
                                     cancellation: () throws -> Void) throws -> [Double] {
        let measurements = sample.column.sampleNumbers
        guard let frequencies else { return try Statistics.observations(measurements) }
        let weights = sample.companion(frequencies).sampleNumbers
        var values: [Double] = []
        for (row, pair) in zip(measurements, weights).enumerated() {
            if row.isMultiple(of: 8192) { try cancellation() }
            guard let measurement = pair.0, let frequency = pair.1 else { continue }
            guard measurement.isFinite, frequency.isFinite else { throw Statistics.rangeError }
            // Minitab takes the absolute frequency before truncating it to an integer.
            guard let count = Int(exactly: abs(frequency).rounded(.towardZero)),
                  count <= WorkbookReading.maxCells - values.count else {
                throw SigmaError.invalid("Сумма частот превышает лимит наблюдений для PPLOT.")
            }
            values.append(contentsOf: repeatElement(measurement, count: count))
        }
        return values
    }

    static func savedLabels(in tables: [MinitabProjectTable], lines: [String],
                            source: Worksheet?, sourceColumns: [String]) -> (inputs: [String], parameters: [String])? {
        guard let summary = tables.first(where: { $0.section == Self.summary }), !summary.rows.isEmpty,
              let coordinates = tables.first(where: { $0.section == Self.coordinates }),
              coordinates.headers.count == 4 else { return nil }
        if let labelTable = tables.first(where: { $0.section == labels && $0.headers == labelHeaders }) {
            var inputs: [String] = [], grouping: [String] = [], frequencies: [String] = []
            for row in labelTable.rows {
                guard row.count == 2, case .text(let role) = row[0], case .text(let name) = row[1],
                      !name.isEmpty else { return nil }
                switch role {
                case "Измерение": inputs.append(name)
                case "Группировка": grouping.append(name)
                case "Частота": frequencies.append(name)
                default: return nil
                }
            }
            guard (1...512).contains(inputs.count), grouping.count <= 3, frequencies.count <= inputs.count else { return nil }
            return (inputs, grouping + frequencies)
        }
        let count = SessionCommands.archivedProbabilityPlotInputCount(lines) ?? 1
        let names = sourceColumns.compactMap { id in source?.columns.first(where: { $0.id == id })?.name }
        let parameters = names.count == sourceColumns.count && names.count >= count && names.count - count <= 3
            ? Array(names.dropFirst(count)) : []
        if count == 1 { return ([coordinates.headers[2]], parameters) }
        if sourceColumns.count == count, summary.rows.count == count {
            let originalNames = summary.rows.compactMap { $0.first?.text }.filter { !$0.isEmpty }
            if originalNames.count == count { return (originalNames, []) }
        }
        return (names.count == sourceColumns.count && names.count >= count ? Array(names.prefix(count)) : [], parameters)
    }

    public init?(tables: [MinitabProjectTable]) {
        guard let summary = tables.first(where: { $0.section == Self.summary }), summary.headers.count == 9,
              let coordinates = tables.first(where: { $0.section == Self.coordinates }), coordinates.headers.count == 4,
              (1...512).contains(summary.rows.count), coordinates.rows.count <= summary.rows.count * 600,
              let first = summary.rows.first, first.count == 9,
              let distribution = Distribution(rawValue: first[6].text),
              let scale = NormalityTest.Scale(rawValue: first[7].text),
              first[8] == .missing || first[8].number.map({ $0 > 0 && $0 < 1 }) == true else { return nil }
        var points = Array(repeating: [NormalProbabilityPlot.Point](), count: summary.rows.count)
        for row in coordinates.rows {
            guard row.count == 4, let group = row[0].number.flatMap(Int.init(exactly:)), points.indices.contains(group),
                  let rank = row[1].number.flatMap(Int.init(exactly:)), rank > (points[group].last?.id ?? -1),
                  let x = row[2].number, x.isFinite, distribution == .normal || exp(x).isFinite,
                  let y = row[3].number, y.isFinite, y > (points[group].last?.quantile ?? -.infinity) else { return nil }
            points[group].append(.init(id: rank, quantile: y, value: x))
        }
        var groups: [Group] = []
        for (i, row) in summary.rows.enumerated() {
            guard row.count == 9, row[6...] == first[6...], case .text(let name) = row[0], !name.isEmpty,
                  let count = row[1].number.flatMap(Int.init(exactly:)), (2...WorkbookReading.maxCells).contains(count),
                  let mean = row[2].number, let sigma = row[3].number,
                  let statistic = row[4].number, let p = row[5].number,
                  points[i].first?.id == 0, points[i].last?.id == count - 1,
                  points[i].count == min(600, count) else { return nil }
            let fit = NormalProbabilityPlot(test: .init(statistic: statistic, pValue: p), mean: mean, sigma: sigma,
                                            points: points[i])
            guard fit.valid else { return nil }
            groups.append(Group(label: name, count: count, fit: fit))
        }
        var references: [PercentileLine] = []
        if let table = tables.first(where: { $0.section == Self.percentiles }) {
            guard table.headers == Self.percentileHeaders, table.rows.count <= groups.count * Self.maxPercentiles else { return nil }
            for row in table.rows {
                guard row.count == 4, let group = row[0].number.flatMap(Int.init(exactly:)), groups.indices.contains(group),
                      let score = row[1].number, (score * score).isFinite,
                      let measurement = row[2].number, measurement.isFinite,
                      abs(measurement) != WorkbookReading.minitabMissingNumber, distribution == .normal || measurement > 0,
                      let style = row[3].number.flatMap(Int.init(exactly:)), let labels = PercentileLabels(rawValue: style)
                else { return nil }
                references.append(.init(group: group, score: score, measurement: measurement, labels: labels))
            }
        }
        title = summary.title ?? "Вероятностный график"
        axis = coordinates.headers[2]
        self.distribution = distribution
        self.scale = scale
        confidence = first[8].number
        self.groups = groups
        percentileLines = references
    }
}
