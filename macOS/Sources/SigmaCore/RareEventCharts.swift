import Foundation

public struct RareEventDisplaySettings: Sendable {
    public let percentiles: [Double]
    public let lower: Double?
    public let upper: Double?

    public init(percentiles: [Double] = [], lower: Double? = nil, upper: Double? = nil) {
        self.percentiles = percentiles
        self.lower = lower
        self.upper = upper
    }

    fileprivate func lines(count: Int, limits: ControlLimits, quantile: (Double) -> Double) throws -> [RareEventDisplayLine]? {
        guard percentiles.allSatisfy({ $0.isFinite && $0 > 0 && $0 < 100 }) else {
            throw SigmaError.invalid("Задайте процентили строго между 0 и 100.")
        }
        guard [lower, upper].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 > 0 }),
              (lower ?? 0) <= (upper ?? .infinity) else {
            throw SigmaError.invalid("Ограничители должны быть положительными. Нижний не может превышать верхний.")
        }
        var lines: [RareEventDisplayLine] = []
        if let lower, lower > limits.lower {
            lines.append(.init(kind: .lower, start: 1, end: count, value: lower))
        }
        if let upper, upper < limits.upper {
            lines.append(.init(kind: .upper, start: 1, end: count, value: upper))
        }
        for percentile in Set(percentiles).sorted() {
            let value = quantile(log1p(-percentile / 100))
            guard value.isFinite else { throw Statistics.rangeError }
            guard value != limits.center else { continue }
            let clipped = value < limits.center ? max(value, lower ?? value) : min(value, upper ?? value)
            lines.append(.init(kind: .percentile, start: 1, end: count, value: clipped, percentile: percentile))
        }
        return lines.isEmpty ? nil : lines
    }
}

public struct RareEventDisplayLine: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case lower = "LB"
        case upper = "UB"
        case percentile = "PL"
    }

    public let kind: Kind
    public let start: Int
    public let end: Int
    public let value: Double
    public internal(set) var percentile: Double? = nil
}

public struct GeometricChartResult: Sendable {
    public let series: ControlChartSeries
    public let intervals: Int
    public let missing: Int
    public let probability: Double
    public let benneyanLength: Double?

    public var stageStatistics: RareEventStageStatistics {
        .init(chart: series, metrics: metrics, estimates: [.probability: probability])
    }

    public var metrics: [AnalysisMetric] {
        var values = [AnalysisMetric("Интервалы", Double(intervals)), AnalysisMetric("Пропущено интервалов", Double(missing)),
                      AnalysisMetric("Вероятность события", probability)]
        if let benneyanLength { values.append(.init("Длина серии нулей для Benneyan", benneyanLength)) }
        return values
    }
}

public struct EventTimeChartResult: Sendable {
    public let series: ControlChartSeries
    public let intervals: Int
    public let missing: Int
    public let shape: Double
    public let scale: Double

    public var stageStatistics: RareEventStageStatistics {
        .init(chart: series, metrics: metrics, estimates: [.shape: shape, .scale: scale])
    }

    public var metrics: [AnalysisMetric] {
        [.init("Интервалы", Double(intervals)), .init("Пропущено интервалов", Double(missing)),
         .init("Форма", shape), .init("Масштаб", scale)]
    }
}

public enum RareEventStorage: String, CaseIterable, Sendable {
    case probability = "LOCATION"
    case shape = "SSHAPE"
    case scale = "SSCALE"
    case points = "PPOINTS"
    case center = "CENLINE"
    case limits = "CONLIMITS"
    case stages = "STAGES"
    case tests = "TRESULTS"

    public static func options(geometric: Bool) -> [Self] {
        (geometric ? [.probability] : [.shape, .scale]) + [.points, .center, .limits, .stages, .tests]
    }

    private var columnName: String {
        switch self {
        case .probability: "PROP"
        case .shape, .scale: rawValue
        case .points: "PPOI"
        case .center: "CENL"
        case .limits: "CONL"
        case .stages: "STAG"
        case .tests: "TRES"
        }
    }

    func output(_ values: [Cell], kind: Column.Kind = .numeric, rowCount: Int? = nil) -> Column {
        .init(id: "", name: columnName, kind: kind, values: values, storedRowCount: rowCount)
    }
}

public struct RareEventStageStatistics: Sendable {
    let chart: ControlChartSeries
    let metrics: [AnalysisMetric]
    let estimates: [RareEventStorage: Double]
}

public struct RareEventStageFit: Sendable {
    public let charts: [ControlChartSeries]
    public let metrics: [AnalysisMetric]
    public let stageTable: MinitabProjectTable?

    let estimates: [RareEventStorage: [Double]]

    public func columns(for storage: [RareEventStorage], rules: [Int], benneyan: Bool) -> [Column] {
        guard let chart = charts.first else { return [] }

        return storage.flatMap { kind -> [Column] in
            func numbers(_ value: (ControlChartPoint) -> Double?) -> Column {
                kind.output(chart.points.map { value($0).map(Cell.number) ?? .missing })
            }
            switch kind {
            case .probability, .shape, .scale:
                guard let values = estimates[kind] else { return [] }
                let padding = Array(repeating: Cell.missing, count: chart.points.count - values.count)
                return [kind.output(values.map(Cell.number) + padding, rowCount: values.count)]
            case .points:
                return [numbers { $0.value }]
            case .center:
                return [numbers { $0.limits?.center }]
            case .limits:
                return [numbers { $0.value == nil ? nil : $0.limits?.lower },
                        numbers { $0.value == nil ? nil : $0.limits?.upper }]
            case .stages:
                guard stageTable != nil else { return [] }
                return [kind.output(chart.points.map { $0.stage.map(Cell.text) ?? .missing }, kind: .text)]
            case .tests:
                var columns = rules.map { rule in
                    numbers { $0.value == nil ? nil : ($0.tests.contains(rule) ? 1 : 0) }
                }
                if benneyan, chart.kind == .g {
                    columns.append(numbers { $0.value == nil ? nil : ($0.benneyan == true ? 1 : 0) })
                }
                return columns
            }
        }
    }

    public func report(in sheet: Worksheet, source: Column, title: String, parameters: [String] = [],
                       stage: Column?, sourceIDs: [String], labelsInside: Bool = false, displayCount: Int? = nil,
                       split: RareEventSplit? = nil, showTestResults: Bool = true) -> AnalysisRun {
        let stageDescription = stage.map { ["Стадии по \($0.name)"] } ?? []
        var reportCharts = charts
        for index in reportCharts.indices where reportCharts[index].kind == .t {
            if labelsInside { reportCharts[index].rareEventLabelsInside = true }
            reportCharts[index].rareEventDisplayCount = displayCount
            reportCharts[index].rareEventSplit = split
        }
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: [source.name], parameters: parameters + stageDescription, metrics: metrics, controlCharts: reportCharts)
        var tables = stageTable.map { [$0] } ?? []
        if showTestResults, let table = timeChartTestResults() { tables.append(table) }
        run.minitabTables = tables.isEmpty ? nil : tables
        var seen = Set<String>()
        run.minitabSourceColumns = sourceIDs.filter { seen.insert($0).inserted }
        return run
    }

    private func timeChartTestResults() -> MinitabProjectTable? {
        var pointsByTest: [Int: [String]] = [:]
        for chart in charts where chart.kind == .t {
            for point in chart.points where !point.tests.isEmpty {
                let label = String(point.index)
                for test in point.tests { pointsByTest[test, default: []].append(label) }
            }
        }
        guard !pointsByTest.isEmpty else { return nil }
        let rows: [[Cell]] = pointsByTest.sorted { $0.key < $1.key }.map { test, points in
            [.number(Double(test)), .text(points.joined(separator: ", "))]
        }
        return .init(section: nil, title: "Результаты тестов карты T", headers: ["Тест", "Сигнальные точки"], rows: rows)
    }
}

extension ControlCharts {
    public static func fitRareEventStages(_ data: [Double?], stage: Column?, starts: Set<Cell>? = nil,
                                          chronological: Bool, cancellation: () throws -> Void = {},
                                          validateCount: (Int) throws -> Void = { _ in },
                                          calculate: ([Double?], Int) throws -> RareEventStageStatistics) throws -> RareEventStageFit {
        if stage != nil, chronological { try validateEventDates(data) }
        let ranges = try stageRanges(data, column: stage, starts: starts, cancellation: cancellation)
        try validateCount(ranges.count)
        var fits: [(label: String?, statistics: RareEventStageStatistics)] = []
        var estimates: [RareEventStorage: [Double]] = [:]
        for (index, stage) in ranges.enumerated() {
            try cancellation()
            do {
                let statistics = try calculate(Array(data[stage.range]), index)
                fits.append((stage.label, statistics))
                for (kind, value) in statistics.estimates { estimates[kind, default: []].append(value) }
            } catch {
                guard let label = stage.label else { throw error }
                throw SigmaError.invalid("Стадия «\(label)», строка \(stage.range.lowerBound + 1). \(error.localizedDescription)")
            }
        }
        guard stage != nil, let first = fits.first else {
            return .init(charts: fits.map { $0.statistics.chart }, metrics: fits.flatMap { $0.statistics.metrics }, stageTable: nil, estimates: estimates)
        }
        let charts = joinStages(fits.compactMap { fit in fit.label.map { ($0, [fit.statistics.chart]) } })
        let table = MinitabProjectTable(section: nil, title: "Стадии процесса",
            headers: ["Стадия"] + first.statistics.metrics.map(\.name),
            rows: fits.map { fit in [.text(fit.label ?? "")] + fit.statistics.metrics.map { .number($0.value) } })
        return .init(charts: charts, metrics: [], stageTable: table, estimates: estimates)
    }

    public enum GeometricInput: Sendable {
        case dates, between, until
    }

    public enum EventTimeInput: Sendable {
        case dates, elapsedTime, days, hours
    }

    public enum EventTimeDistribution: String, CaseIterable, Identifiable, Sendable {
        case weibull, exponential
        public var id: Self { self }
    }

    public static func geometric(_ data: [Double?], input: GeometricInput, probability: Double? = nil,
                                 benneyan: Bool = true, options: ControlChartOptions = .init(tests: [1, 2]),
                                 display: RareEventDisplaySettings = .init()) throws -> GeometricChartResult {
        try options.validate()
        let values: [Double?]
        switch input {
        case .dates:
            values = try dateIntervals(data, wholeDays: true)
        case .between, .until:
            let offset = input == .until ? 1.0 : 0
            values = try data.enumerated().map { index, count in
                guard let count else { return nil }
                guard count.isFinite, count >= offset, count.rounded(.towardZero) == count else {
                    throw SigmaError.invalid("Строка \(index + 1): число возможностей должно быть целым и не меньше \(Int(offset)).")
                }
                return count - offset
            }
        }
        let actual = try Statistics.observations(values)
        guard !actual.isEmpty else { throw SigmaError.invalid("Нет заполненных интервалов между событиями.") }
        let rate: Double
        if let probability {
            rate = probability
        } else {
            guard actual.count >= 2 else { throw SigmaError.invalid("Для оценки вероятности нужны хотя бы два интервала.") }
            rate = try (1 - 1 / Double(actual.count)) / (1 + Statistics.center(actual))
        }
        guard rate > 0, rate < 1 else { throw SigmaError.invalid("Вероятность события должна быть строго между 0 и 1.") }
        let tail = try normalTail(options.limitWidth)
        let logFailure = log1p(-rate)
        func quantile(logSurvival: Double) -> Double {
            let position = logSurvival / logFailure
            let upper = ceil(position)
            guard upper > 1 else { return 0 }
            if upper >= 0x1p53 { return position }
            let fraction = -expm1(logSurvival - (upper - 1) * logFailure) / rate
            return upper - 2 + min(1, max(0, fraction))
        }
        let limits = ControlLimits(lower: quantile(logSurvival: log1p(-tail)), center: quantile(logSurvival: -log(2)),
                                   upper: quantile(logSurvival: log(tail)))
        guard limits.upper.isFinite else { throw Statistics.rangeError }
        let length = benneyan ? ceil(log(tail) / log(rate)) : nil
        let samples = values.map { Sample(value: $0, size: $0 == nil ? 0 : 1, limits: limits) }
        var chart = series(.g, samples, tests: options.orderedTests, unit: input == .dates ? .days : .opportunities,
                           benneyanLength: length.flatMap(Int.init(exactly:)))
        chart.rareEventDisplayLines = try display.lines(count: samples.count, limits: limits, quantile: quantile)
        return GeometricChartResult(series: chart, intervals: actual.count,
                                    missing: values.count - actual.count - (input == .dates ? 1 : 0),
                                    probability: rate, benneyanLength: length)
    }

    public static func eventTime(_ data: [Double?], input: EventTimeInput, distribution: EventTimeDistribution = .weibull,
                                 shape: Double? = nil, scale: Double? = nil,
                                 options: ControlChartOptions = .init(tests: [1, 2]),
                                 display: RareEventDisplaySettings = .init()) throws -> EventTimeChartResult {
        try options.validate()
        let values = try input == .dates ? dateIntervals(data, wholeDays: false) : data
        let actual = try Statistics.observations(values)
        guard !actual.isEmpty, actual.allSatisfy({ $0 >= 0 }) else {
            throw SigmaError.invalid("Нужны заполненные неотрицательные интервалы между событиями.")
        }
        guard shape.map({ $0.isFinite && $0 > 0 }) ?? true,
              scale.map({ $0.isFinite && $0 > 0 }) ?? true,
              distribution == .weibull || shape == nil || shape == 1 else {
            throw SigmaError.invalid("Параметры распределения должны быть положительными. Для экспоненциального закона форма равна 1.")
        }
        let fitted = try fitEventTime(actual, shape: distribution == .exponential ? 1 : shape, scale: scale)
        func quantile(logSurvival: Double) -> Double {
            exp(log(fitted.scale) + log(-logSurvival) / fitted.shape)
        }
        let center = quantile(logSurvival: -log(2))
        func percentiles(_ width: Double) throws -> ControlLimits {
            let tail = try normalTail(width)
            let upper = quantile(logSurvival: log(tail))
            guard upper.isFinite else { throw Statistics.rangeError }
            return ControlLimits(lower: quantile(logSurvival: log1p(-tail)), center: center, upper: upper)
        }
        let limits = try percentiles(options.limitWidth)
        let zones = try (one: percentiles(1), two: percentiles(2))
        let samples = values.map { Sample(value: $0, size: $0 == nil ? 0 : 1, limits: limits) }
        var chart = series(.t, samples, tests: options.orderedTests, unit: input == .hours ? .hours : .days, zoneLimits: zones)
        chart.rareEventDisplayLines = try display.lines(count: samples.count, limits: limits, quantile: quantile)
        return EventTimeChartResult(series: chart, intervals: actual.count,
                                    missing: values.count - actual.count - (input == .dates ? 1 : 0),
                                    shape: fitted.shape, scale: fitted.scale)
    }

    private static func normalTail(_ width: Double) throws -> Double {
        let tail = erfc(width / sqrt(2)) / 2
        guard tail > 0 else { throw Statistics.rangeError }
        return tail
    }

    private static func validateEventDates(_ data: [Double?]) throws {
        let valid = try Statistics.observations(data)
        guard zip(valid, valid.dropFirst()).allSatisfy({ $0 <= $1 }) else {
            throw SigmaError.invalid("Даты и время событий должны идти в хронологическом порядке.")
        }
    }

    private static func dateIntervals(_ data: [Double?], wholeDays: Bool) throws -> [Double?] {
        try validateEventDates(data)
        guard !data.isEmpty else { return [] }
        return [nil] + zip(data, data.dropFirst()).map { earlier, later in
            guard let earlier, let later else { return nil }
            let elapsed = later - earlier
            return wholeDays ? elapsed.rounded(.towardZero) : elapsed
        }
    }

    static func fitEventTime(_ values: [Double], shape: Double?, scale: Double?) throws -> (shape: Double, scale: Double) {
        if let shape, let scale { return (shape, scale) }
        let result: (shape: Double, scale: Double)
        if values.contains(0) {
            result = try fitWithZeroIntervals(values, shape: shape, scale: scale)
        } else {
            let logs = values.map(log)
            let fittedShape: Double
            if let shape {
                fittedShape = shape
            } else if let scale {
                let ratios = logs.map { $0 - log(scale) }
                let average = try Statistics.center(ratios)
                guard ratios.contains(where: { $0 != 0 }) else { throw constantIntervalError }
                fittedShape = try solveShape { k in
                    1 / k + average - ratios.reduce(0) { $0 + $1 * exp(k * $1) } / Double(ratios.count)
                }
            } else {
                let least = logs.min(), most = logs.max()
                guard let least, let most, least < most else { throw constantIntervalError }
                let shifted = logs.map { $0 - most }
                let average = try Statistics.center(shifted)
                fittedShape = try solveShape { k in
                    var numerator = 0.0, denominator = 0.0
                    for x in shifted {
                        let weight = exp(x * k)
                        numerator += x * weight
                        denominator += weight
                    }
                    return 1 / k + average - numerator / denominator
                }
            }
            if let scale {
                result = (fittedShape, scale)
            } else if fittedShape == 1 {
                result = (1, try Statistics.center(values))
            } else {
                guard let anchor = logs.max() else { throw constantIntervalError }
                let meanPower = logs.reduce(0) { $0 + exp(fittedShape * ($1 - anchor)) } / Double(logs.count)
                result = (fittedShape, exp(anchor + log(meanPower) / fittedShape))
            }
        }
        guard result.shape > 0, result.shape.isFinite, result.scale > 0, result.scale.isFinite else {
            throw constantIntervalError
        }
        return result
    }

    private static func solveShape(_ score: (Double) -> Double) throws -> Double {
        var upper = 1.0
        while score(upper) > 0, upper < 0x1p60 { upper *= 2 }
        guard score(upper) <= 0 else { throw constantIntervalError }
        var lower = 0.0
        for _ in 0..<100 {
            let midpoint = lower + (upper - lower) / 2
            if midpoint == lower || midpoint == upper { return midpoint }
            if score(midpoint) > 0 { lower = midpoint } else { upper = midpoint }
        }
        return lower + (upper - lower) / 2
    }

    private static func fitWithZeroIntervals(_ values: [Double], shape: Double?, scale: Double?) throws -> (Double, Double) {
        let sorted = values.sorted()
        var pairs: [(x: Double, y: Double)] = []
        var start = 0
        while start < sorted.count {
            var end = start + 1
            while end < sorted.count, sorted[end] == sorted[start] { end += 1 }
            if sorted[start] > 0 {
                let rank = (Double(start + 1) + Double(end)) / 2
                let x = -log1p(-(rank - 0.3) / (Double(sorted.count) + 0.4))
                pairs += Array(repeating: (x, sorted[start]), count: end - start)
            }
            start = end
        }
        guard !pairs.isEmpty else { throw constantIntervalError }
        if shape == 1, scale == nil {
            let fitScale = pairs.reduce(0) { $0 + $1.x * $1.y } / pairs.reduce(0) { $0 + pow($1.x, 2) }
            return (1, fitScale)
        }
        let logs = pairs.map { (x: log($0.x), y: log($0.y)) }
        let xMean = try Statistics.center(logs.map(\.x)), yMean = try Statistics.center(logs.map(\.y))
        if let shape { return (shape, exp(yMean - xMean / shape)) }
        let intercept = scale.map(log)
        let slope: Double
        if let intercept {
            slope = logs.reduce(0) { $0 + $1.x * ($1.y - intercept) } / logs.reduce(0) { $0 + pow($1.x, 2) }
        } else {
            slope = logs.reduce(0) { $0 + ($1.x - xMean) * ($1.y - yMean) } /
                logs.reduce(0) { $0 + pow($1.x - xMean, 2) }
        }
        return (1 / slope, scale ?? exp(yMean - slope * xMean))
    }

    private static let constantIntervalError = SigmaError.invalid("По этим интервалам нельзя оценить параметры. Проверьте данные или задайте исторические параметры.")
}
