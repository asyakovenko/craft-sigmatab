import Foundation

enum NormalCapabilityDispersion {
    struct Layout {
        let data: [Double?]
        let groups: [[Double]]
        let individuals: Bool
        let labels: [String?]
    }

    static func layout(_ columns: [Column], grouping: NormalCapability.Grouping) throws -> Layout {
        guard let first = columns.first, columns.allSatisfy({ $0.kind == .numeric }),
              columns.reduce(0, { $0 + $1.dataRowCount }) <= WorkbookReading.maxCells else {
            throw SigmaError.invalid("Выберите числовые столбцы измерений.")
        }
        let data = first.sampleNumbers
        switch grouping {
        case .size(1):
            return Layout(data: data, groups: data.map { $0.map { [$0] } ?? [] }, individuals: true,
                          labels: Array(repeating: nil, count: data.count))
        case .size(let size):
            let groups = try ControlCharts.groups(data, by: .size(size))
            return Layout(data: data, groups: groups.map(\.values), individuals: false, labels: groups.map(\.label))
        case .identifiers(let column):
            guard column.kind == .numeric || column.kind == .text || column.kind == .dateSerial else {
                throw SigmaError.invalid("Столбец подгрупп должен содержать числа, текст или даты.")
            }
            let rows = data.indices.map { $0 < column.values.count ? column.values[$0] : .missing }
            let groups = try ControlCharts.groups(data, by: .identifiers(rows))
            return Layout(data: data, groups: groups.map(\.values), individuals: groups.allSatisfy { $0.values.count <= 1 },
                          labels: groups.map(\.label))
        case .acrossRows:
            let lengths = Set(columns.map(\.dataRowCount))
            guard lengths.count == 1 else { throw SigmaError.invalid("Столбцы подгрупп должны быть одинаковой длины.") }
            let rows = data.indices.map { index in columns.map { $0.values[index].number } }
            return Layout(data: rows.flatMap { $0 }, groups: rows.map { $0.compactMap { $0 } }, individuals: columns.count == 1,
                          labels: Array(repeating: nil, count: rows.count))
        }
    }

    static func estimate(
        _ layout: Layout, transform: (Double) -> Double, method: NormalCapability.Estimator,
        options: NormalCapability.Options, cancellation: () throws -> Void
    ) throws -> (sigma: Double, df: Double) {
        try cancellation()
        let error = SigmaError.invalid("Проверьте метод оценки σ, подгруппы и соседние наблюдения.")
        if layout.individuals {
            return try movingEstimate(layout.data.map { $0.map(transform) }, method: method, span: options.span,
                                      correction: options.withinCorrection, cancellation: cancellation)
        }
        guard [.pooled, .ranges, .deviations].contains(method) else { throw error }
        let groups = layout.groups.filter { $0.count >= 2 }
        let df = Double(groups.reduce(0) { $0 + $1.count - 1 })
        guard df > 0 else { throw error }
        var combined = 0.0, weights = 0.0, effectiveDF = 0.0
        for (index, original) in groups.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            let data = original.map(transform)
            let n = data.count, groupDF = Double(n - 1)
            if method == .ranges {
                guard n <= 100, let a = data.min(), let b = data.max() else { throw error }
                let (d2, d3) = rangeConstants(n)
                let weight = pow(d2 / d3, 2)
                combined += weight * ((b - a) / d2)
                weights += weight
                continue
            }
            let variance = try Statistics.sampleVariance(data, center: Statistics.center(data))
            if method == .pooled {
                combined += variance * (groupDF / df)
            } else {
                let c4 = Statistics.c4(degreesOfFreedom: groupDF)
                let weight = options.withinCorrection ? c4 * c4 / (1 - c4 * c4) : 1
                combined += weight * sqrt(variance) / (options.withinCorrection ? c4 : 1)
                weights += weight
                effectiveDF += groupDF * sbarFactor(n)
            }
        }
        switch method {
        case .pooled:
            return (sqrt(combined) / (options.withinCorrection ? Statistics.c4(degreesOfFreedom: df) : 1), df)
        case .ranges: return (combined / weights, 0.9 * df)
        default: return (combined / weights, effectiveDF)
        }
    }

    static func movingEstimate(_ values: [Double?], method: NormalCapability.Estimator, span requestedSpan: Int,
                               correction: Bool, cancellation: () throws -> Void) throws -> (sigma: Double, df: Double) {
        let span = method == .successive ? 2 : requestedSpan
        let error = SigmaError.invalid("Проверьте метод, длину окна и число соседних наблюдений для оценки σ.")
        guard method == .successive || method.usesMovingRange, (2...100).contains(span), values.count >= span else { throw error }
        let ranges = try movingRanges(values, span: span, cancellation: cancellation).compactMap { $0 }
        return try movingEstimate(ranges: ranges, method: method, span: span, correction: correction)
    }

    static func movingEstimate(ranges: [Double], method: NormalCapability.Estimator, span: Int,
                               correction: Bool) throws -> (sigma: Double, df: Double) {
        guard !ranges.isEmpty else { throw SigmaError.invalid("Нет соседних наблюдений для оценки σ.") }
        let df = Double(ranges.count)
        if method == .successive {
            let rms = sqrt(ranges.reduce(0) { $0 + pow($1 / sqrt(2 * df), 2) })
            return (correction ? rms / successiveCorrection(ranges.count + 1) : rms, df)
        }
        if method == .medianMovingRange {
            let sorted = ranges.sorted()
            let median = sorted[(sorted.count - 1) / 2] / 2 + sorted[sorted.count / 2] / 2
            return (median / medianConstant(span), df)
        }
        return (try Statistics.center(ranges) / rangeConstants(span).0, df)
    }

    static func movingRanges(_ values: [Double?], span: Int, cancellation: () throws -> Void) throws -> [Double?] {
        try values.indices.map { end in
            if end.isMultiple(of: 1024) { try cancellation() }
            guard end + 1 >= span else { return nil }
            let window = values[(end + 1 - span)...end].compactMap { $0 }
            guard window.count == span, let low = window.min(), let high = window.max() else { return nil }
            return high - low
        }
    }

    static func boxCox(_ layout: Layout, method: NormalCapability.Estimator, options: NormalCapability.Options,
                       cancellation: () throws -> Void) throws -> Double {
        let logCenter = try Statistics.center(layout.data.compactMap { $0.map(log) })
        func loss(_ lambda: Double) throws -> Double {
            try cancellation()
            func transform(_ x: Double) -> Double {
                let logRatio = log(x) - logCenter
                return lambda == 0 ? logRatio : expm1(lambda * logRatio) / lambda
            }
            if options.scope == .overall {
                let values = try Statistics.observations(layout.data.map { $0.map(transform) })
                return try Statistics.sampleVariance(values, center: Statistics.center(values))
            }
            if options.betweenWithin != nil {
                return try BetweenWithinCapability.estimate(layout, transform: transform, withinMethod: method,
                                                            options: options, cancellation: cancellation).combined
            }
            return try estimate(layout, transform: transform, method: method, options: options, cancellation: cancellation).sigma
        }
        let grid = (0...40).map { -5 + Double($0) / 4 }
        let scores = try grid.map(loss)
        guard let best = scores.indices.min(by: { scores[$0] < scores[$1] }), scores[best] > 0,
              scores[best].isFinite else { throw Statistics.rangeError }
        var lower = grid[max(0, best - 1)], upper = grid[min(grid.count - 1, best + 1)]
        for _ in 0..<36 {
            let a = lower + (upper - lower) / 3, b = upper - (upper - lower) / 3
            if try loss(a) <= loss(b) { upper = b } else { lower = a }
        }
        let result = lower + (upper - lower) / 2
        return try loss(result) <= scores[best] ? result : grid[best]
    }

    static func rangeConstants(_ n: Int) -> (d2: Double, d3: Double) {
        if n <= 25 { return ControlCharts.rangeConstants[n - 2] }
        let x = Double(n)
        let d2 = n <= 50 ? extendedRanges[n - 26] : 3.4873 + x * (0.0250141 - 0.00009823 * x)
        let d3 = 0.80818 + x * (-0.0051871 + x * (0.00005098 - 0.00000019 * x))
        return (d2, d3)
    }

    private static func medianConstant(_ n: Int) -> Double {
        if n <= 25 { return medianRanges[n - 2] }
        let x = Double(n)
        return 2.88606 + x * (0.051313 + x * (-0.00049243 + 0.00000188 * x))
    }

    private static func sbarFactor(_ n: Int) -> Double {
        switch n {
        case 2: 0.88
        case 3: 0.92
        case 4: 0.94
        case 5: 0.95
        case 6...7: 0.96
        case 8...9: 0.97
        case 10...17: 0.98
        case 18...64: 0.99
        default: 1
        }
    }

    private static func successiveCorrection(_ n: Int) -> Double {
        if n <= CapabilityRangeConstants.successive.count + 1 { return CapabilityRangeConstants.successive[n - 2] }
        return 1 - 0.438 / Double(n)
    }

    private static let extendedRanges = [
        3.964, 3.997, 4.027, 4.057, 4.086, 4.113, 4.139, 4.165, 4.189, 4.213,
        4.236, 4.259, 4.280, 4.301, 4.322, 4.341, 4.361, 4.379, 4.398, 4.415,
        4.433, 4.450, 4.466, 4.482, 4.498
    ]
    private static let medianRanges = [
        0.954, 1.588, 1.978, 2.257, 2.472, 2.645, 2.791, 2.915, 3.024, 3.121,
        3.207, 3.285, 3.356, 3.422, 3.482, 3.538, 3.591, 3.640, 3.686, 3.730,
        3.771, 3.811, 3.847, 3.883
    ]
}
