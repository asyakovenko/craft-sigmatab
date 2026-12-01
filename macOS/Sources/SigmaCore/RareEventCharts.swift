import Foundation

public struct GeometricChartResult: Sendable {
    public let series: ControlChartSeries
    public let intervals: Int
    public let missing: Int
    public let probability: Double
    public let benneyanLength: Double?
}

public struct EventTimeChartResult: Sendable {
    public let series: ControlChartSeries
    public let intervals: Int
    public let missing: Int
    public let shape: Double
    public let scale: Double
}

extension ControlCharts {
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
                                 benneyan: Bool = true, options: ControlChartOptions = .init(tests: [1, 2])) throws -> GeometricChartResult {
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
        let chart = series(.g, samples, tests: options.orderedTests, unit: input == .dates ? .days : .opportunities,
                           benneyanLength: length.flatMap(Int.init(exactly:)))
        return GeometricChartResult(series: chart, intervals: actual.count,
                                    missing: values.count - actual.count - (input == .dates ? 1 : 0),
                                    probability: rate, benneyanLength: length)
    }

    public static func eventTime(_ data: [Double?], input: EventTimeInput, distribution: EventTimeDistribution = .weibull,
                                 shape: Double? = nil, scale: Double? = nil,
                                 options: ControlChartOptions = .init(tests: [1, 2])) throws -> EventTimeChartResult {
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
        let chart = series(.t, samples, tests: options.orderedTests, unit: input == .hours ? .hours : .days, zoneLimits: zones)
        return EventTimeChartResult(series: chart, intervals: actual.count,
                                    missing: values.count - actual.count - (input == .dates ? 1 : 0),
                                    shape: fitted.shape, scale: fitted.scale)
    }

    private static func normalTail(_ width: Double) throws -> Double {
        let tail = erfc(width / sqrt(2)) / 2
        guard tail > 0 else { throw Statistics.rangeError }
        return tail
    }

    private static func dateIntervals(_ data: [Double?], wholeDays: Bool) throws -> [Double?] {
        let valid = try Statistics.observations(data)
        guard zip(valid, valid.dropFirst()).allSatisfy({ $0 <= $1 }) else {
            throw SigmaError.invalid("Даты и время событий должны идти в хронологическом порядке.")
        }
        guard !data.isEmpty else { return [] }
        return [nil] + zip(data, data.dropFirst()).map { earlier, later in
            guard let earlier, let later else { return nil }
            return wholeDays ? floor(later) - floor(earlier) : later - earlier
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
