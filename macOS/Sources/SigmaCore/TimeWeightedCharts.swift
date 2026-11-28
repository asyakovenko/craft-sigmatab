import Foundation

public enum TimeWeightedCharts {
    public enum Method: String, Sendable {
        case cusum = "CUSUM"
        case vMask = "VMASK"
        case ewma = "EWMACHART"
        case movingAverage = "MACHART"
        case zone = "ZONE"

        public var title: String {
            switch self {
            case .cusum: "Карта CUSUM"
            case .vMask: "Карта CUSUM с V-маской"
            case .ewma: "Карта EWMA"
            case .movingAverage: "Карта скользящего среднего"
            case .zone: "Зонная контрольная карта"
            }
        }

        public var usesCusumPlan: Bool { self == .cusum || self == .vMask }

        var kinds: [ControlChartKind] {
            switch self {
            case .cusum: [.cusumUpper, .cusumLower]
            case .vMask: [.vMask]
            case .ewma: [.ewma]
            case .movingAverage: [.movingAverage]
            case .zone: [.zone]
            }
        }
    }

    public struct Options: Sendable {
        public var target: Double?
        public var sigma: Double?
        public var weight = 0.2
        public var length = 3
        public var width: Double?
        public var allowance = 0.5
        public var maskOrigin = 0
        public var maskSubgroupSize: Int?
        public var zoneWeights = [0.0, 2.0, 4.0, 8.0]
        public var zoneReset = false
        public init() {}
    }

    public static func report(in sheet: Worksheet, columns: [Column], grouping: NormalCapability.Grouping,
                              method: Method, options: Options = .init(),
                              cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let width = options.width ?? (method.usesCusumPlan ? 4 : 3)
        guard width.isFinite, width > 0, options.target?.isFinite ?? true,
              method.usesCusumPlan || (1...6).contains(width),
              options.sigma.map({ $0.isFinite && $0 > 0 }) ?? true,
              method != .ewma || (options.weight > 0 && options.weight <= 1),
              method != .movingAverage || (1...WorkbookReading.maxCells).contains(options.length),
              !method.usesCusumPlan || (options.allowance.isFinite && options.allowance > 0) else {
            throw SigmaError.invalid("Проверьте параметры контрольной карты.")
        }
        if method == .zone {
            guard options.zoneWeights.count == 4, options.zoneWeights.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw SigmaError.invalid("Укажите четыре неотрицательных веса зон.")
            }
        }
        guard let first = columns.first else { throw SigmaError.invalid("Выберите столбец измерений.") }
        let layout = try NormalCapabilityDispersion.layout(columns, grouping: grouping)
        guard !layout.groups.isEmpty, layout.groups.allSatisfy({ !$0.isEmpty }) else {
            throw SigmaError.invalid("В каждой подгруппе требуется хотя бы одно измерение.")
        }
        let origin = options.maskOrigin == 0 ? layout.groups.count : options.maskOrigin
        if method == .vMask {
            guard (1...layout.groups.count).contains(origin) else {
                throw SigmaError.invalid("Выберите существующую подгруппу для центра V-маски.")
            }
            guard options.maskSubgroupSize.map({ $0 > 0 }) ?? true else {
                throw SigmaError.invalid("Условный размер подгруппы должен быть положительным.")
            }
        }
        let observations = layout.groups.flatMap { $0 }
        guard observations.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let average = try Statistics.center(observations)
        let target = options.target ?? (method.usesCusumPlan ? 0 : average)
        let sigma = try options.sigma ?? NormalCapabilityDispersion.estimate(
            layout, transform: { $0 }, method: layout.individuals ? .averageMovingRange : .pooled,
            options: .init(), cancellation: cancellation
        ).sigma
        guard sigma.isFinite, sigma > 0 else {
            throw SigmaError.invalid("Для контрольной карты требуется положительное σ.")
        }

        let standardizedZones = method == .zone && layout.groups.contains { $0.count != layout.groups[0].count }
        var zonePoints: [ControlChartPoint] = []
        var zoneScore = 0.0
        var side = 0
        var smoothed = target
        var varianceFactor = 0.0
        var window: [Double] = []
        var inverseSizes = 0.0
        var cumulative = 0.0
        var upper = 0.0
        var lower = 0.0
        var samples: [ControlCharts.Sample] = []
        var lowerSamples: [ControlCharts.Sample] = []
        for (index, group) in layout.groups.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let mean = try Statistics.center(group)
            let size = Double(group.count)
            let value: Double
            let limits: ControlLimits?
            switch method {
            case .zone:
                let standardError = sigma / sqrt(size)
                let z = (mean - target) / standardError
                guard z.isFinite else { throw Statistics.rangeError }
                let newSide = z == 0 ? side : (z < 0 ? -1 : 1)
                if side != newSide { zoneScore = 0 }
                side = newSide
                let distance = abs(z)
                let zone = distance <= 1 ? 0 : distance <= 2 ? 1 : distance <= 3 ? 2 : 3
                zoneScore += options.zoneWeights[zone]
                guard zoneScore.isFinite else { throw Statistics.rangeError }
                let signal = zoneScore >= options.zoneWeights[3]
                let zoneLimits = try ControlCharts.limits(standardizedZones ? 0 : target,
                                                          standardizedZones ? 1 : standardError, 3)
                zonePoints.append(.init(index: index + 1, label: layout.labels[index], size: group.count,
                                        exposure: nil, value: standardizedZones ? z : mean, limits: zoneLimits,
                                        tests: signal ? [1] : [], benneyan: nil, zoneScore: zoneScore))
                if options.zoneReset && signal { zoneScore = 0 }
                continue
            case .movingAverage:
                let count = Double(min(index + 1, options.length))
                let inverseSize = 1 / size
                if index < options.length {
                    window.append(mean)
                    smoothed = index == 0 ? mean : smoothed + (mean - smoothed) / count
                    inverseSizes += inverseSize
                } else {
                    let slot = index % options.length
                    smoothed += (mean - window[slot]) / count
                    window[slot] = mean
                    inverseSizes += inverseSize - 1 / Double(layout.groups[index - options.length].count)
                }
                limits = try ControlCharts.limits(target, sigma * (sqrt(inverseSizes) / count), width)
                value = smoothed
            case .ewma:
                let remaining = 1 - options.weight
                smoothed = remaining * smoothed + options.weight * mean
                varianceFactor = remaining * remaining * varianceFactor + options.weight * options.weight / size
                limits = try ControlCharts.limits(target, sigma * sqrt(varianceFactor), width)
                value = smoothed
            case .vMask:
                cumulative += mean - target
                value = cumulative
                limits = nil
            case .cusum:
                let standardError = sigma / sqrt(size)
                let reference = options.allowance * standardError
                upper = max(0, upper + (mean - target) - reference)
                lower = min(0, lower + (mean - target) + reference)
                limits = try ControlCharts.limits(0, standardError, width)
                guard reference.isFinite, lower.isFinite else { throw Statistics.rangeError }
                lowerSamples.append(.init(value: lower, label: layout.labels[index], size: group.count, limits: limits))
                value = upper
            }
            guard value.isFinite else { throw Statistics.rangeError }
            samples.append(.init(value: value, label: layout.labels[index], size: group.count, limits: limits))
        }
        if method == .vMask, let center = samples[origin - 1].value {
            for index in 0..<origin {
                if index.isMultiple(of: 256) { try cancellation() }
                let subgroupSize = options.maskSubgroupSize ?? samples[index].size
                let standardError = sigma / sqrt(Double(subgroupSize))
                let multiplier = width + options.allowance * Double(origin - 1 - index)
                samples[index].limits = try ControlCharts.limits(center, standardError, multiplier)
            }
        }
        let kinds = method.kinds
        var charts = method == .zone
            ? [ControlChartSeries(kind: .zone, points: zonePoints, unit: nil)]
            : [ControlCharts.series(kinds[0], samples, tests: [1])]
        if method == .cusum { charts.append(ControlCharts.series(.cusumLower, lowerSamples, tests: [1])) }

        var sources = columns
        var lines: [String]
        switch grouping {
        case .size(let size):
            lines = ["\(method.rawValue) \(first.id) \(size)"]
        case .identifiers(let ids):
            sources.append(ids)
            lines = ["\(method.rawValue) \(first.id) \(ids.id)"]
        case .acrossRows:
            lines = [method.rawValue, "RSUB " + columns.map(\.id).joined(separator: " ")]
        }
        var parameters: [String] = []
        if method.usesCusumPlan {
            lines.append("TARGET \(target)")
            if options.width != nil || options.allowance != 0.5 {
                lines.append("PLAN \(width) \(options.allowance)")
            }
            if method == .vMask {
                parameters.append("Центр маски в подгруппе \(origin)")
                if options.maskOrigin != 0 { lines.append("VMASK \(origin)") }
                if let size = options.maskSubgroupSize { lines.append("SUBGROUP \(size)") }
            }
        } else {
            if let mean = options.target { lines.append("MU \(mean)") }
            if let width = options.width { lines.append("DEFTEST 1 \(width)") }
            if method == .ewma && options.weight != 0.2 { lines.append("WEIGHT \(options.weight)") }
            if method == .zone {
                if options.zoneReset { lines.append("RESET") }
                if options.zoneWeights != Options().zoneWeights {
                    lines.append("WEIGHT " + options.zoneWeights.map { String($0) }.joined(separator: " "))
                }
                if standardizedZones { parameters.append("Стандартизованные средние") }
            }
            if method == .movingAverage {
                parameters.append("Длина окна \(options.length)")
                if options.length != 3 { lines.append("SPAN \(options.length)") }
            }
        }
        if let sigma = options.sigma { lines.append("SIGMA \(sigma)") }
        var run = AnalysisRun(title: "\(method.title) · \(first.name)", worksheet: sheet.name,
                              worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name),
                              parameters: parameters,
                              metrics: [.init("Наблюдения", Double(observations.count)),
                                        .init("Цель", target), .init("σ", sigma)], controlCharts: charts)
        run.minitabSourceColumns = sources.map(\.id)
        run.minitabCommandLines = lines.dropLast().map { $0 + ";\n" } + [lines.last! + ".\n"]
        run.minitabTables = charts.map(ControlChartTables.table)
        return run
    }
}
