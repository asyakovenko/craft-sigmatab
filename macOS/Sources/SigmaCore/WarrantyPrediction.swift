import Foundation

public enum WarrantyPrediction {
    public static let title = "Прогноз гарантийных обращений"
    public typealias Analysis = ReliabilityDistributionID
    private typealias Curve = ReliabilityDistributionOverview.FittedCurve
    public static let maxPeriods = 1_024

    public struct Options: Codable, Equatable, Sendable {
        public var model = Analysis.Model.weibull
        public var method = Analysis.Method.likelihood
        public var estimates: [Double]?
        public var periods = 5
        public var production: [Int] = []
        public var warrantyLength: Double?
        public var unitCost: Double?
        public var confidence = 0.95
        public var confidenceSide = Analysis.ConfidenceSide.twoSided
        public var plotFailures = true
        public var plotCost = true
        public var plotConfidence = false

        public init() {}

        var valid: Bool {
            Analysis.models.contains(model) && (1...maxPeriods).contains(periods)
            && [0, 1, periods].contains(production.count)
            && production.allSatisfy { (0...WorkbookReading.maxCells).contains($0) }
            && (warrantyLength.map { $0 > 0 && $0.isFinite } ?? true)
            && (unitCost.map { $0 >= 0 && $0.isFinite } ?? true)
            && confidence > 0 && (1 + confidence) / 2 < 1
            && (estimates.map { Curve(model: model, parameters: $0) != nil } ?? true)
        }
    }

    public struct Forecast: Codable, Equatable, Sendable {
        public let period: Int
        public let production: Int
        public let potential: Int
        public let failures: Analysis.Estimate
        public let cost: Analysis.Estimate?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let parameters: [Double]
        public let usedRows: Int
        public let omittedRows: Int
        public let shipped: Int
        public let observed: Int
        public let atRisk: Int
        public let current: Analysis.Estimate
        public let forecast: [Forecast]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: inputs, metrics: [], warrantyPrediction: self)
        }

        var exportTables: [MinitabProjectTable] {
            var tables = [
                MinitabProjectTable(section: title, title: "Распределение",
                                    headers: ["Модель"] + options.model.reliabilityParameterLabels,
                                    rows: [[.text(options.model.name)] + parameters.map(Cell.number)]),
                MinitabProjectTable(section: title, title: "Текущие гарантийные обращения",
                                    headers: ["Отгружено", "Отказы", "Под риском", "Ожидалось", "Нижняя граница", "Верхняя граница"],
                                    rows: [[.number(Double(shipped)), .number(Double(observed)), .number(Double(atRisk))] + current.valueAndLimits]),
                MinitabProjectTable(section: title, title: "Прогноз отказов",
                                    headers: ["Период", "Выпуск", "Под риском", "Ожидается", "Нижняя граница", "Верхняя граница"],
                                    rows: forecast.map { row in
                    [.number(Double(row.period)), .number(Double(row.production)), .number(Double(row.potential))] + row.failures.valueAndLimits
                })
            ]
            if options.unitCost != nil {
                tables.append(.init(section: title, title: "Прогноз затрат",
                                    headers: ["Период", "Ожидается", "Нижняя граница", "Верхняя граница"],
                                    rows: forecast.compactMap { row in row.cost.map { [.number(Double(row.period))] + $0.valueAndLimits } }))
            }
            return tables
        }

        func validate() throws {
            func estimateValid(_ estimate: Analysis.Estimate, from value: Double) -> Bool {
                estimate.valid && estimate.value == value && value >= 0 && estimate.standardError == nil
                && (estimate.lower.map { (0...value).contains($0) } ?? (options.confidenceSide == .upper))
                && (estimate.upper.map { $0 >= value } ?? (options.confidenceSide == .lower))
                && (estimate.lower != nil) == (options.confidenceSide != .upper)
                && (estimate.upper != nil) == (options.confidenceSide != .lower)
            }
            guard options.valid, Curve(model: options.model, parameters: parameters) != nil,
                  !inputs.isEmpty, (1...WorkbookReading.maxCells).contains(shipped), (1...shipped).contains(usedRows),
                  (0...WorkbookReading.maxCells).contains(omittedRows), (0...shipped).contains(observed),
                  (0...(shipped - observed)).contains(atRisk), current.value <= Double(shipped),
                  estimateValid(current, from: current.value),
                  forecast.count == options.periods else { throw badResult }
            var population = atRisk
            var previous = 0.0
            for (index, row) in forecast.enumerated() {
                let production = options.production.count > 1 ? options.production[index] : options.production.first ?? 0
                population += production
                guard row.period == index + 1, row.production == production, row.potential == population,
                      row.failures.value >= previous, row.failures.value <= Double(population) + 1e-8,
                      estimateValid(row.failures, from: row.failures.value) else { throw badResult }
                if let cost = options.unitCost {
                    guard let result = row.cost, estimateValid(result, from: row.failures.value * cost),
                          result.lower == row.failures.lower.map({ $0 * cost }),
                          result.upper == row.failures.upper.map({ $0 * cost }) else { throw badResult }
                } else if row.cost != nil { throw badResult }
                previous = row.failures.value
            }
        }
    }

    public static func run(_ input: IntervalReliability.Input, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid, input.failureMode == nil else { throw badOptions }
        let (names, samples) = try IntervalReliability.prepare([input], by: nil, cancellation: cancellation)
        let sample = samples[0]
        guard sample.rows.allSatisfy({ $0.lower >= 0 }) else {
            throw SigmaError.invalid("Для прогноза укажите неотрицательное начало каждого интервала.")
        }
        let parameters: [Double]
        if let estimates = options.estimates {
            parameters = estimates
        } else {
            var fitting = Analysis.Options()
            fitting.models = [options.model]
            fitting.method = options.method
            let sampleFit = try IntervalReliability.fit(sample, options: fitting, cancellation: cancellation)
            let model = sampleFit.candidates[0]
            if let issue = model.issue { throw SigmaError.invalid(issue) }
            parameters = model.parameters
        }
        guard let curve = Curve(model: options.model, parameters: parameters) else { throw badOptions }
        let limit = options.warrantyLength ?? .infinity
        var shipped = 0, observed = 0, current = 0.0, cohortCounts: [Double: Int] = [:]
        for (index, row) in sample.rows.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            shipped += row.frequency
            let censored = !row.upper.isFinite
            if !censored { observed += row.frequency }
            if censored || row.exact {
                // Exact events contribute the failure probability at their observed age.
                current += Double(row.frequency) * -expm1(-curve.cumulativeHazard(at: min(row.lower, limit)))
                if censored, row.lower < limit { cohortCounts[row.lower, default: 0] += row.frequency }
            } else {
                let end = min(row.upper, limit)
                if row.lower < end {
                    let startHazard = curve.cumulativeHazard(at: row.lower)
                    if startHazard.isFinite {
                        current += Double(row.frequency) * exp(-startHazard)
                            * -expm1(startHazard - curve.cumulativeHazard(at: end))
                    }
                }
            }
        }
        let atRisk = cohortCounts.values.reduce(0, +)
        let cohorts = cohortCounts.keys.sorted().map { (age: $0, count: cohortCounts[$0]!, hazard: curve.cumulativeHazard(at: $0)) }
        guard cohorts.allSatisfy({ $0.hazard.isFinite }) else {
            throw SigmaError.invalid("Вероятность дожития одного из классов отгрузки равна нулю.")
        }
        let schedule = (0..<options.periods).map {
            options.production.count > 1 ? options.production[$0] : options.production.first ?? 0
        }
        let newFailure = (1...options.periods).map { -expm1(-curve.cumulativeHazard(at: min(Double($0), limit))) }
        var potential = atRisk, previous = 0.0, rows: [Forecast] = []
        for period in 1...options.periods {
            try cancellation()
            var prediction = 0.0
            for (index, cohort) in cohorts.enumerated() {
                if index.isMultiple(of: 256) { try cancellation() }
                let end = min(cohort.age + Double(period), limit)
                prediction += Double(cohort.count) * -expm1(cohort.hazard - curve.cumulativeHazard(at: end))
            }
            for i in 0..<period { prediction += Double(schedule[i]) * newFailure[period - i - 1] }
            potential += schedule[period - 1]
            guard prediction.isFinite else { throw badOptions }
            // Different sums can round in opposite directions when the forecast reaches a plateau.
            let bounded = max(previous, min(Double(potential), prediction))
            let estimate = try limits(bounded, options: options)
            let cost = options.unitCost.map { unit in
                Analysis.Estimate(value: bounded * unit, standardError: nil,
                                  lower: estimate.lower.map { $0 * unit }, upper: estimate.upper.map { $0 * unit })
            }
            rows.append(Forecast(period: period, production: schedule[period - 1],
                                 potential: potential, failures: estimate, cost: cost))
            previous = bounded
        }
        let result = Result(options: options, inputs: names, parameters: parameters, usedRows: sample.rows.count,
                            omittedRows: sample.missing, shipped: shipped, observed: observed, atRisk: atRisk,
                            current: try limits(current, options: options), forecast: rows)
        try result.validate()
        return result
    }

    private static func limits(_ value: Double, options: Options) throws -> Analysis.Estimate {
        guard value.isFinite, value >= 0 else { throw badOptions }
        let tail = (1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1)
        let lower: Double? = if options.confidenceSide == .upper { nil }
            else if value == 0 { 0 }
            else { try ChiSquare.quantile(tail, df: 2 * value) / 2 }
        let upper = options.confidenceSide == .lower ? nil : try ChiSquare.quantile(1 - tail, df: 2 * (value + 1)) / 2
        return Analysis.Estimate(value: value, standardError: nil, lower: lower, upper: upper)
    }

    private static let badOptions = SigmaError.invalid("Проверьте распределение, срок гарантии, стоимость, доверие и план выпуска.")
    private static let badResult = SigmaError.invalid("Повреждён отчёт прогноза гарантийных обращений.")
}
