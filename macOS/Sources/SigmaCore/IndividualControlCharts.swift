import Foundation

extension ControlCharts {
    enum MeasurementMethod: String, CaseIterable {
        case combined = "IMRCHART", individuals = "ICHART", movingRange = "MRCHART"
        case xbarRange = "XRCHART", xbarDeviation = "XSCHART"
        case xbar = "XBARCHART", rangeOnly = "RCHART", deviationOnly = "SCHART"

        var dispersion: Dispersion? {
            switch self {
            case .xbarRange, .rangeOnly: .range
            case .xbarDeviation, .xbar, .deviationOnly: .standardDeviation
            default: nil
            }
        }

        var kinds: [ControlChartKind] {
            switch self {
            case .combined: [.individuals, .movingRange]
            case .individuals: [.individuals]
            case .movingRange: [.movingRange]
            case .xbarRange: [.mean, .range]
            case .xbarDeviation: [.mean, .standardDeviation]
            case .xbar: [.mean]
            case .rangeOnly: [.range]
            case .deviationOnly: [.standardDeviation]
            }
        }

        var title: String {
            switch self {
            case .combined: "Контрольная карта I–MR"
            case .individuals: "Контрольная карта I"
            case .movingRange: "Контрольная карта MR"
            case .xbarRange: "Контрольная карта X̄–R"
            case .xbarDeviation: "Контрольная карта X̄–S"
            case .xbar: "Контрольная карта X̄"
            case .rangeOnly: "Контрольная карта R"
            case .deviationOnly: "Контрольная карта S"
            }
        }
    }

    struct MeasurementSettings {
        var stage: Column?
        var startValues: Set<Cell>?
        var stamps: [Column] = []
        var estimation: EstimationSelection?
        var estimationColumnID: String?
        var span = 2
        var unbiasSigma = true
        var singletonEstimate = NormalCapability.Estimator.averageMovingRange
        var means: [Double?] = []
        var sigmas: [Double?] = []
        var tests: [Int] = [1]
        var testColumnID: String?
        var testLengths: [Int: Int] = [:]
        var width = 3.0
    }

    static func stampLabel(_ columns: [Column], row: Int) -> String? {
        let parts = columns.compactMap { column -> String? in
            guard column.values.indices.contains(row), column.values[row] != .missing else { return nil }
            let label = column.displayText(for: column.values[row])
            return label.isEmpty ? nil : label
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func individualReport(_ method: MeasurementMethod, column: Column, in sheet: Worksheet,
                                 settings: MeasurementSettings, command: [String], title: String?,
                                 cancellation: () throws -> Void) throws -> AnalysisRun {
        guard column.kind == .numeric else { throw SigmaError.invalid("Для контрольной карты выберите числовой столбец.") }
        let data = column.sampleNumbers
        guard !data.isEmpty else { throw SigmaError.invalid("В столбце нет числовых наблюдений.") }
        if let last = settings.estimation?.rows.max(), last > data.count {
            throw SigmaError.invalid("Номер выборки для оценки превышает число строк измерений.")
        }
        let ranges = try stageRanges(data, column: settings.stage, starts: settings.startValues, cancellation: cancellation)
        guard settings.means.count <= 1 || settings.means.count == ranges.count,
              settings.sigmas.count <= 1 || settings.sigmas.count == ranges.count else {
            throw SigmaError.invalid("Задайте один исторический параметр или по одному значению для каждой стадии.")
        }
        var all: [[ControlChartPoint]] = [[], []]
        var summary: [[Cell]] = []
        var observed = 0, missing = 0
        var sigma = 0.0
        for (index, stage) in ranges.enumerated() {
            try cancellation()
            let mean = settings.means.count > 1 ? settings.means[index] : (settings.means.first ?? nil)
            let deviation = settings.sigmas.count > 1 ? settings.sigmas[index] : (settings.sigmas.first ?? nil)
            var options = ControlChartOptions(orderedTests: settings.tests, limitWidth: settings.width,
                                              historicalMean: mean, historicalSigma: deviation)
            options.testLengths = settings.testLengths
            if let estimation = settings.estimation {
                options.estimationData = stage.range.map { estimation.uses($0 + 1) ? data[$0] : nil }
            }
            options.movingEstimator = settings.singletonEstimate
            options.correctMovingSigma = settings.unbiasSigma
            let result: ControlChartResult
            do { result = try individuals(Array(data[stage.range]), span: settings.singletonEstimate == .successive ? 2 : settings.span, options: options) }
            catch {
                guard let label = stage.label else { throw error }
                throw SigmaError.invalid("Стадия «\(label)», строка \(stage.range.lowerBound + 1). \(error.localizedDescription)")
            }
            observed += result.observations
            missing += result.missing
            sigma = result.sigma
            for (kindIndex, series) in result.series.enumerated() {
                for point in series.points {
                    let row = stage.range.lowerBound + point.index
                    let label = stampLabel(settings.stamps, row: row - 1)
                    all[kindIndex].append(.init(index: row, label: label, size: point.size, exposure: point.exposure,
                        value: point.value, limits: point.limits, tests: point.tests, benneyan: point.benneyan,
                        stage: stage.label, startsStage: stage.label == nil ? nil : point.index == 1))
                }
            }
            if let label = stage.label {
                var values: [Cell] = [.text(label), .number(Double(stage.range.lowerBound + 1)),
                                      .number(Double(stage.range.upperBound)), .number(Double(result.observations)), .number(sigma)]
                for chart in result.series where method.kinds.contains(chart.kind) {
                    if let limits = chart.points.first?.limits {
                        values += [.number(limits.lower), .number(limits.center), .number(limits.upper)]
                    }
                }
                summary.append(values)
            }
        }
        let charts = zip([ControlChartKind.individuals, .movingRange], all).compactMap { kind, points in
            method.kinds.contains(kind) ? ControlChartSeries(kind: kind, points: points, unit: nil) : nil
        }
        var stats = [AnalysisMetric("Наблюдения (N)", Double(observed)), AnalysisMetric("Пропуски", Double(missing))]
        if ranges.count == 1 { stats.append(.init("Стандартное отклонение процесса (σ)", sigma)) }
        let stages = settings.stage.map { ["Стадии по \($0.name)"] } ?? []
        let stamp = settings.stamps.isEmpty ? [] : ["Метки по " + settings.stamps.map(\.name).joined(separator: ", ")]
        var parameters = ["Длина окна \(settings.singletonEstimate == .successive ? 2 : settings.span)", "Границы \(settings.width.formatted())σ"] + stages + stamp
        parameters += controlChartNotes(lines: command)
        if settings.sigmas.isEmpty || settings.sigmas.contains(nil) {
            parameters.append("Оценка σ: " + settings.singletonEstimate.rawValue)
            if settings.singletonEstimate == .successive && !settings.unbiasSigma { parameters.append("Без поправки на смещение σ") }
        }
        var run = AnalysisRun(title: title ?? method.title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: [column.name], parameters: parameters,
                              metrics: stats, controlCharts: charts)
        run.minitabCommandLines = command
        var sources = Set<String>()
        run.minitabSourceColumns = ([column.id] + [settings.stage?.id, settings.testColumnID, settings.estimationColumnID].compactMap { $0 } + settings.stamps.map(\.id))
            .filter { sources.insert($0).inserted }
        run.minitabTables = charts.map(ControlChartTables.table)
        if !summary.isEmpty {
            let labels = method.kinds.flatMap { kind in
                let prefix = kind == .individuals ? "I" : "MR"
                return [prefix + " LCL", prefix + " CL", prefix + " UCL"]
            }
            run.minitabTables?.insert(.init(section: nil, title: "Границы по стадиям",
                                           headers: ["Стадия", "Первая строка", "Последняя строка", "N", "σ"] + labels, rows: summary), at: 0)
        }
        return run
    }

    static func stageRanges(_ data: [Double?], column: Column?, starts: Set<Cell>?,
                            cancellation: () throws -> Void) throws -> [(range: Range<Int>, label: String?)] {
        guard let column else { return [(data.indices, nil)] }
        func value(_ row: Int) -> Cell {
            guard column.values.indices.contains(row), column.values[row] != .text("") else { return .missing }
            return column.values[row]
        }
        guard let first = data.indices.first(where: { value($0) != .missing }) else {
            throw SigmaError.invalid("В столбце стадий нет значений.")
        }
        var ranges: [(Range<Int>, String?)] = []
        var used = Set<Cell>()
        var beginning = 0
        var current = value(first)
        used.insert(current)
        for index in data.indices {
            if index.isMultiple(of: 1024) { try cancellation() }
            let next = value(index)
            if next == .missing {
                guard data[index] == nil else { throw SigmaError.invalid("Укажите стадию в строке \(index + 1).") }
                continue
            }
            let changed = starts.map { $0.contains(next) && used.insert(next).inserted } ?? (next != current)
            if changed, index > beginning {
                ranges.append((beginning..<index, column.displayText(for: current)))
                current = next
                beginning = index
            }
        }
        ranges.append((beginning..<data.count, column.displayText(for: current)))
        return ranges
    }
}
