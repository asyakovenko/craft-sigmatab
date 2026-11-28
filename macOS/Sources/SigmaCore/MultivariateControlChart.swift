import Foundation

public enum MultivariateControlChart {
    public enum Method: String, Sendable {
        case variance = "GENVAR"
        case hotelling = "TSQUARED"
        case combined = "TSGV"
        case mewma = "MEWMA"

        public var title: String {
            switch self {
            case .variance: "Карта обобщённой дисперсии"
            case .hotelling: "Карта T² Хотеллинга"
            case .combined: "Карты T² и обобщённой дисперсии"
            case .mewma: "Многомерная карта EWMA"
            }
        }

        var kinds: [ControlChartKind] {
            switch self {
            case .variance: [.generalizedVariance]
            case .hotelling: [.hotelling]
            case .combined: [.hotelling, .generalizedVariance]
            case .mewma: [.mewma]
            }
        }
    }

    public enum Grouping: Sendable {
        case size(Int)
        case identifiers(Column)
    }

    public struct EWMAOptions: Sendable {
        public var weight = 0.1
        public var averageRunLength = 200.0
        public var historicalMeans: [Double]?
        public init() {}
    }

    public static func report(in sheet: Worksheet, columns: [Column], grouping: Grouping,
                              method: Method = .variance, historicalCovariance: Int? = nil,
                              ewma: EWMAOptions = .init(), cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let order = columns.count
        let rows = columns.map(\.dataRowCount).max() ?? 0
        guard order >= 2, rows > 0, order <= WorkbookReading.maxCells / rows,
              order <= WorkbookReading.maxCells / order,
              Set(columns.map(\.id)).count == order, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Выберите как минимум два разных числовых столбца.")
        }
        let (ranges, subgroup) = try subgroupRanges(grouping, rows: rows, columns: columns)
        let groups = try ranges.map { range, label in
            let data = try range.compactMap { row -> [Double]? in
                if row.isMultiple(of: 256) { try cancellation() }
                let values = columns.compactMap { $0.values.indices.contains(row) ? $0.values[row].number : nil }
                guard values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                return values.count == order ? values : nil
            }
            return (data: data, label: label)
        }
        let includesVariance = method == .variance || method == .combined
        if includesVariance, !groups.contains(where: { $0.data.count > order }) {
            throw SigmaError.invalid("Хотя бы в одной подгруппе должно быть больше полных наблюдений, чем переменных.")
        }
        let individuals = !includesVariance && groups.allSatisfy { $0.data.count <= 1 }
        let totalDF = groups.reduce(0) { $0 + max(0, $1.data.count - 1) }
        var pooled = MixedMatrix(rows: order, columns: order)
        var determinants: [Double?] = []
        for group in groups {
            try cancellation()
            let size = group.data.count
            guard size > 1 else {
                if includesVariance { determinants.append(nil) }
                continue
            }
            let covariance = try covariance(of: group.data, order: order)
            if historicalCovariance == nil {
                let weight = Double(size - 1) / Double(totalDF)
                for row in 0..<order {
                    for col in 0..<order { pooled[row, col] += weight * covariance[row, col] }
                }
            }
            if includesVariance {
                determinants.append(size > order ? try determinant(covariance, allowSingular: true) : nil)
            }
        }
        if individuals { pooled = try successiveCovariance(groups.flatMap(\.data), order: order) }
        if let id = historicalCovariance {
            guard method == .variance || method == .mewma else {
                throw SigmaError.invalid("Историческую матрицу можно использовать для обобщённой дисперсии или MEWMA.")
            }
            let covariance = try sheet.matrixColumns(id)
            guard covariance.count == order, covariance.allSatisfy({ $0.values.count == order }) else {
                throw SigmaError.invalid("Размер исторической матрицы должен соответствовать числу переменных.")
            }
            for row in 0..<order {
                for col in 0..<order {
                    guard let value = covariance[col].values[row].number, value.isFinite,
                          value == covariance[row].values[col].number else {
                        throw SigmaError.invalid("Историческая ковариационная матрица должна быть числовой и симметричной.")
                    }
                    pooled[row, col] = value
                }
            }
        }
        var charts: [ControlChartSeries] = []
        let analyzedGroups = groups.filter { $0.data.count >= (individuals ? 1 : 2) }
        if method == .mewma {
            let samples = try mewmaSamples(groups: groups, data: analyzedGroups.flatMap(\.data),
                                           covariance: pooled, order: order, individuals: individuals,
                                           options: ewma, cancellation: cancellation)
            charts.append(ControlCharts.series(.mewma, samples, tests: [1]))
        } else if method != .variance {
            try cancellation()
            let samples = try hotellingSamples(groups: groups, data: analyzedGroups.flatMap(\.data),
                                               groupCount: analyzedGroups.count, covariance: pooled,
                                               order: order, totalDF: totalDF, individuals: individuals,
                                               cancellation: cancellation)
            charts.append(ControlCharts.series(.hotelling, samples, tests: [1]))
        }
        if includesVariance {
            let center = try determinant(pooled)
            let samples = try groups.indices.map { index -> ControlCharts.Sample in
                let size = groups[index].data.count
                let limits = try size > order ? varianceLimits(center, size: size, order: order) : nil
                return .init(value: determinants[index], label: groups[index].label, size: size, limits: limits)
            }
            charts.append(ControlCharts.series(.generalizedVariance, samples, tests: [1]))
        }
        let sources = columns + (subgroup.map { [$0] } ?? [])
        let selector = switch grouping {
        case .size(let size): String(size)
        case .identifiers(let ids): ids.id
        }
        let command = method.rawValue + " " + columns.map(\.id).joined(separator: " ") + " " + selector
        var run = AnalysisRun(title: method.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name),
                              metrics: [.init(individuals ? "Наблюдения" : "Подгруппы", Double(groups.count))],
                              controlCharts: charts)
        run.minitabSourceColumns = sources.map(\.id)
        var lines = [command]
        if let id = historicalCovariance { lines.append("SIGMA M\(id)") }
        if method == .mewma {
            if let means = ewma.historicalMeans { lines.append("MU " + means.map { String($0) }.joined(separator: " ")) }
            if ewma.weight != EWMAOptions().weight { lines.append("WEIGHT \(ewma.weight)") }
            if ewma.averageRunLength != EWMAOptions().averageRunLength { lines.append("ARL \(ewma.averageRunLength)") }
        }
        run.minitabCommandLines = lines.dropLast().map { $0 + ";\n" } + [lines.last! + ".\n"]
        run.minitabTables = charts.map(ControlChartTables.table)
        return run
    }

    private static func subgroupRanges(_ grouping: Grouping, rows: Int, columns: [Column])
        throws -> ([(Range<Int>, String?)], Column?) {
        switch grouping {
        case .size(let size):
            guard size >= 1, size <= rows else {
                throw SigmaError.invalid("Укажите положительный размер подгруппы в пределах числа строк.")
            }
            return (stride(from: 0, to: rows, by: size).map { ($0..<min(rows, $0 + size), nil) }, nil)
        case .identifiers(let ids):
            guard !columns.contains(where: { $0.id == ids.id }), ids.values.count >= rows else {
                throw SigmaError.invalid("Укажите отдельный столбец меток подгрупп для всех строк.")
            }
            var ranges: [(Range<Int>, String?)] = []
            var start = 0
            while start < rows {
                let id = ids.values[start]
                if id == .missing {
                    guard columns.allSatisfy({ !$0.values.indices.contains(start) || $0.values[start] == .missing }) else {
                        throw SigmaError.invalid("Для каждого измерения укажите подгруппу.")
                    }
                    start += 1
                    continue
                }
                var end = start + 1
                while end < rows && ids.values[end] == id { end += 1 }
                ranges.append((start..<end, id.text))
                start = end
            }
            return (ranges, ids)
        }
    }

    private static func successiveCovariance(_ data: [[Double]], order: Int) throws -> MixedMatrix {
        guard data.count > order else { throw Statistics.rangeError }
        var differences = MixedMatrix(rows: data.count - 1, columns: order)
        let scale = sqrt(2 * Double(data.count - 1))
        for row in 0..<(data.count - 1) {
            for column in 0..<order {
                differences[row, column] = (data[row + 1][column] - data[row][column]) / scale
            }
        }
        let covariance = differences.multiply(differences, transpose: true)
        guard covariance.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return covariance
    }

    private static func mewmaSamples(groups: [(data: [[Double]], label: String?)], data: [[Double]],
                                     covariance: MixedMatrix, order: Int, individuals: Bool,
                                     options: EWMAOptions, cancellation: () throws -> Void) throws -> [ControlCharts.Sample] {
        guard options.weight > 0, options.weight <= 1, options.averageRunLength.isFinite, options.averageRunLength >= 1 else {
            throw SigmaError.invalid("Укажите вес больше 0 и не больше 1, а также ARL от 1.")
        }
        guard let inverse = covariance.inversePositiveDefinite()?.matrix else {
            throw SigmaError.invalid("Для MEWMA требуется положительно определённая ковариационная матрица.")
        }
        let means: [Double]
        if let historical = options.historicalMeans {
            guard historical.count == order, historical.allSatisfy(\.isFinite) else {
                throw SigmaError.invalid("Укажите одно историческое среднее для каждой переменной.")
            }
            means = historical
        } else {
            means = try (0..<order).map { column in try Statistics.center(data.map { $0[column] }) }
        }
        let upper = try MultivariateEWMALimit.value(order: order, weight: options.weight,
                                                  averageRunLength: options.averageRunLength, cancellation: cancellation)
        let limits = ControlLimits(lower: 0, center: 0, upper: upper)
        let r = options.weight
        let remaining = 1 - r
        var ewma = Array(repeating: 0.0, count: order)
        var covarianceFactor = 0.0
        return try groups.map { group in
            try cancellation()
            let size = group.data.count
            guard size >= (individuals ? 1 : 2) else { return .init(value: nil, label: group.label, size: size, limits: nil) }
            for column in 0..<order {
                let average = try Statistics.center(group.data.map { $0[column] })
                ewma[column] = remaining * ewma[column] + r * (average - means[column])
            }
            covarianceFactor = remaining * remaining * covarianceFactor + r * r / Double(size)
            let value = inverse.quadratic(ewma) / covarianceFactor
            guard value.isFinite else { throw Statistics.rangeError }
            return .init(value: max(0, value), label: group.label, size: size, limits: limits)
        }
    }

    private static func hotellingSamples(groups: [(data: [[Double]], label: String?)], data: [[Double]],
                                         groupCount: Int, covariance: MixedMatrix, order: Int, totalDF: Int,
                                         individuals: Bool, cancellation: () throws -> Void) throws -> [ControlCharts.Sample] {
        guard groupCount > 1, let inverse = covariance.inversePositiveDefinite()?.matrix else {
            throw SigmaError.invalid("Для карты T² нужны несколько подгрупп и положительно определённая матрица.")
        }
        let globalMeans = try (0..<order).map { column in try Statistics.center(data.map { $0[column] }) }
        var bySize: [Int: ControlLimits] = [:]
        return try groups.map { group in
            try cancellation()
            let size = group.data.count
            guard size >= (individuals ? 1 : 2) else { return .init(value: nil, label: group.label, size: size, limits: nil) }
            let deviations = try globalMeans.enumerated().map { column, mean in
                try Statistics.center(group.data.map { $0[column] }) - mean
            }
            let value = Double(size) * inverse.quadratic(deviations)
            guard value.isFinite else { throw Statistics.rangeError }
            let limits: ControlLimits
            if let cached = bySize[size] {
                limits = cached
            } else {
                limits = try hotellingLimits(order: order, size: size, totalSize: data.count,
                                              totalDF: totalDF, individuals: individuals)
                bySize[size] = limits
            }
            return .init(value: max(0, value), label: group.label, size: size, limits: limits)
        }
    }

    private static func hotellingLimits(order: Int, size: Int, totalSize: Int, totalDF: Int,
                                        individuals: Bool) throws -> ControlLimits {
        let p = Double(order)
        // Published Minitab examples use the total normal probability outside ±3σ.
        let probability = 1 - erfc(3 / sqrt(2.0))
        let median: Double
        let upper: Double
        if individuals {
            let m = Double(totalSize)
            let scale = (m - 1) * (m - 1) / m
            let shape = ((2 * (m - 1) * (m - 1) / (3 * m - 4)) - p - 1) / 2
            guard shape > 0 else { throw SigmaError.invalid("Для карты T² требуется больше индивидуальных наблюдений.") }
            median = try scale * betaQuantile(0.5, a: p / 2, b: shape)
            upper = try scale * betaQuantile(probability, a: p / 2, b: shape)
        } else {
            let residualDF = Double(totalDF - order + 1)
            guard residualDF > 0 else { throw Statistics.rangeError }
            let scale = Double(totalDF) * (1 - Double(size) / Double(totalSize))
            let middle = try betaQuantile(0.5, a: p / 2, b: residualDF / 2)
            let tail = try betaQuantile(probability, a: p / 2, b: residualDF / 2)
            median = scale * (middle / (1 - middle))
            upper = scale * (tail / (1 - tail))
        }
        guard median.isFinite, upper.isFinite, upper > 0 else { throw Statistics.rangeError }
        return .init(lower: 0, center: median, upper: upper)
    }

    private static func betaQuantile(_ probability: Double, a: Double, b: Double) throws -> Double {
        var lower = 0.0, upper = 1.0
        for _ in 0..<60 {
            let mid = (lower + upper) / 2
            if try StudentT.regularizedBeta(mid, a: a, b: b) < probability { lower = mid }
            else { upper = mid }
        }
        return (lower + upper) / 2
    }

    private static func covariance(of data: [[Double]], order: Int) throws -> MixedMatrix {
        var centered = MixedMatrix(rows: data.count, columns: order)
        let scale = sqrt(Double(data.count - 1))
        for column in 0..<order {
            let values = data.map { $0[column] }
            let mean = try Statistics.center(values)
            for (row, value) in values.enumerated() { centered[row, column] = (value - mean) / scale }
        }
        let covariance = centered.multiply(centered, transpose: true)
        guard covariance.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return covariance
    }

    private static func determinant(_ matrix: MixedMatrix, allowSingular: Bool = false) throws -> Double {
        guard matrix.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        guard let factor = matrix.inversePositiveDefinite() else {
            if allowSingular { return 0 }
            throw SigmaError.invalid("Ковариационная матрица должна быть положительно определённой.")
        }
        let value = exp(factor.logDeterminant)
        guard value.isFinite, value > 0 || allowSingular else { throw Statistics.rangeError }
        return value
    }

    private static func varianceLimits(_ center: Double, size: Int, order: Int) throws -> ControlLimits {
        var relativeMoment = 1.0
        for offset in 1...order {
            relativeMoment *= 1 + 2 / Double(size - offset)
        }
        // The ratio b₂ / b₁² is the product of (n − i + 2) / (n − i), minus one.
        let relativeWidth = 3 * sqrt(relativeMoment - 1)
        return try ControlCharts.limits(center, center, relativeWidth, nonnegative: true)
    }
}
