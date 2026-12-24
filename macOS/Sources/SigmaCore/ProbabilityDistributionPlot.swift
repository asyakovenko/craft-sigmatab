import Foundation

public struct ProbabilityDistributionPlot {
    public static let title = "График распределения вероятностей"

    public enum Region: Int, CaseIterable, Codable {
        case right = 1, left, both, middle

        public var title: String {
            switch self {
            case .right: "Правый хвост"
            case .left: "Левый хвост"
            case .both: "Оба хвоста"
            case .middle: "Между границами"
            }
        }
    }

    public struct Point: Codable, Equatable, Sendable {
        public let x: Double
        public let height: Double
        public let shadedRegion: Int
    }

    public struct Series: Codable, Equatable, Sendable {
        public let name: String
        public let discrete: Bool
        public let points: [Point]
    }

    public let series: [Series]

    public init(imported: MinitabDistributionPlot) {
        series = imported.massSeries ?? [.init(name: imported.subtitles.first ?? Self.title, discrete: false, points: imported.points)]
    }

    private static let densitySection = "DPLOT · Плотность"
    private static let massSection = "DPLOT · Масса"
    private static let pointHeaders = ["X", "Высота", "Область"]
    private static let regionHeaders = ["Нижняя граница", "Верхняя граница", "Вероятность"]
    private static let maxPoints = 5_000

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == densitySection || table.section == massSection
    }

    public init?(tables: [MinitabProjectTable]) {
        let curves = tables.filter(Self.isPlotTable)
        guard !curves.isEmpty else { return nil }
        var series: [Series] = []
        for table in curves {
            guard let name = table.title, table.headers == Self.pointHeaders,
                  (1...Self.maxPoints).contains(table.rows.count) else { return nil }
            let points = table.rows.compactMap { row -> Point? in
                guard row.count == 3, let x = row[0].number, x.isFinite,
                      let height = row[1].number, height.isFinite, height >= 0,
                      let code = row[2].number, let shaded = Int(exactly: code), (-1...2).contains(shaded) else { return nil }
                return Point(x: x, height: height, shadedRegion: shaded)
            }
            guard points.count == table.rows.count,
                  zip(points, points.dropFirst()).allSatisfy({ $0.x < $1.x }) else { return nil }
            series.append(.init(name: name, discrete: table.section == Self.massSection, points: points))
        }
        guard let minimum = series.compactMap({ $0.points.first?.x }).min(),
              let maximum = series.compactMap({ $0.points.last?.x }).max(),
              (maximum - minimum).isFinite else { return nil }
        self.series = series
    }

    struct Shade {
        let region: Region
        let byX: Bool
        let values: [Double]
    }

    struct Distribution {
        let kind: ContinuousDistribution
        let first: Double
        let second: Double
        let third: Double
        let table: DiscreteProbabilityTable?
        let countTrials: Bool
        let label: String

        private var offset: Double { countTrials ? second : 0 }
        private var symmetricCenter: Double? {
            switch kind {
            case .normal, .cauchy, .logistic, .laplace: first
            case .student: 0
            default: nil
            }
        }

        private func calculate(_ operation: String, _ x: Double) throws -> Double {
            if let table { return table.calculate(operation, x) }
            let inverse = operation == "INVCDF"
            let value = try kind.calculate(operation, x: inverse ? x : x - offset, first: first, second: second, third: third)
            return inverse ? value + offset : value
        }

        private func upperTail(_ x: Double) throws -> Double {
            if let center = symmetricCenter {
                if kind == .normal { return erfc(ContinuousDistribution.standardize(x, location: center, scale: second) / sqrt(2)) / 2 }
                return try calculate("CDF", center + (center - x))
            }
            if kind == .exponential { return x <= second ? 1 : exp(-ContinuousDistribution.standardize(x, location: second, scale: first)) }
            if kind == .geometric {
                let failures = ceil(x - offset)
                if failures <= 0 { return 1 }
                // Preserve exact powers at quantile boundaries without losing tiny event rates.
                let survival = 1 - first
                return 1 - survival == first ? pow(survival, failures) : exp(failures * log1p(-first))
            }
            // Evaluate P(X >= ceil(x)) directly when the CDF would round to one.
            if kind == .poisson {
                return x <= 0 ? 1 : try ChiSquare.gammaTails(first, shape: ceil(x)).lower
            }
            if kind == .binomial {
                if x <= 0 { return 1 }
                if x > first { return 0 }
                if ceil(x) == first { return pow(second, first) }
                return try ContinuousDistribution.binomialTails(Int(ceil(x)) - 1, n: Int(first), p: second).upper
            }
            if let table {
                return try table.predecessor(of: x).map { 1 - (try calculate("CDF", $0)) } ?? 1
            }
            let boundary = kind.isDiscrete ? ceil(x) - 1 : x
            return 1 - (try calculate("CDF", boundary))
        }

        private func upperQuantile(_ probability: Double) throws -> Double {
            if let center = symmetricCenter {
                let lower = try calculate("INVCDF", probability)
                return center + (center - lower)
            }
            if kind == .exponential { return second.addingProduct(-first, log(probability)) }
            if probability < Double.ulpOfOne.squareRoot(), kind == .poisson || kind == .binomial || kind == .geometric {
                // Search the drawable grid for the first k with P(X > k) <= probability.
                // Subtracting a rare tail from one can round the inverse CDF input to 1.
                guard let start = Int(exactly: try calculate("INVCDF", 0.0005)),
                      start >= 0, start <= 9_007_199_254_740_991 - ProbabilityDistributionPlot.maxPoints else {
                    throw Statistics.rangeError
                }
                var low = start, high = start + ProbabilityDistributionPlot.maxPoints - 1
                guard try upperTail(Double(high + 1)) <= probability else {
                    throw SigmaError.invalid("Диапазон дискретного распределения слишком широк для DPLOT.")
                }
                while low < high {
                    let mid = low + (high - low) / 2
                    if try upperTail(Double(mid + 1)) > probability { low = mid + 1 } else { high = mid }
                }
                return Double(low)
            }
            return try calculate("INVCDF", 1 - probability)
        }

        private struct Interval {
            var lower: Double? = nil
            var upper: Double? = nil

            func contains(_ x: Double) -> Bool { x >= (lower ?? -.infinity) && x <= (upper ?? .infinity) }
        }

        private func intervals(_ shade: Shade?) throws -> [Interval] {
            guard let shade else { return [] }
            let value = shade.values[0]
            switch shade.region {
            case .left:
                return [.init(upper: shade.byX ? value : try calculate("INVCDF", value))]
            case .right:
                return [.init(lower: shade.byX ? value : try upperQuantile(value))]
            case .middle:
                let end = shade.values[1]
                return [.init(lower: shade.byX ? value : try calculate("INVCDF", value),
                              upper: shade.byX ? end : try upperQuantile(end))]
            case .both:
                if !shade.byX {
                    let tail = value / 2
                    return [.init(upper: try calculate("INVCDF", tail)), .init(lower: try upperQuantile(tail))]
                }
                let left = try calculate("CDF", value)
                let right = try upperTail(value)
                if left <= right {
                    return [.init(upper: value), .init(lower: left > 0 ? try upperQuantile(left) : nil)]
                        .filter { $0.lower != nil || $0.upper != nil }
                }
                return [.init(upper: right > 0 ? try calculate("INVCDF", right) : nil), .init(lower: value)]
                    .filter { $0.lower != nil || $0.upper != nil }
            }
        }

        private func probability(_ interval: Interval) throws -> Double {
            if let lower = interval.lower {
                let tail = try upperTail(lower)
                guard let upper = interval.upper else { return tail }
                if tail < 0.5, kind == .geometric || kind == .poisson || kind == .binomial {
                    return tail - (try upperTail(floor(upper) + 1))
                }
                let cumulative = try calculate("CDF", upper)
                if kind.isDiscrete {
                    if let table {
                        let before = table.predecessor(of: lower).map { table.calculate("CDF", $0) } ?? 0
                        return cumulative - before
                    }
                    return cumulative - (try calculate("CDF", ceil(lower) - 1))
                }
                return tail < 0.5 ? tail - (try upperTail(upper)) : cumulative - (try calculate("CDF", lower))
            }
            return try interval.upper.map { try calculate("CDF", $0) } ?? 1
        }

        private func densityBounds(around center: Double) throws -> (lower: Double, upper: Double)? {
            switch kind {
            case .normal, .student, .logistic: break
            default: return nil
            }
            // The reference scale starts at the outer quantiles and trims at 0.9% of peak density.
            let outerTail = 0.000_000_5
            let divisions = 1_000
            let outerLower = try calculate("INVCDF", outerTail)
            let outerUpper = try upperQuantile(outerTail)
            let cutoff = try calculate("PDF", center) * 0.009
            guard outerLower < center, center < outerUpper, cutoff.isFinite, cutoff > 0 else { return nil }

            func firstAboveCutoff(from endpoint: Double, step: Double) throws -> Double? {
                guard step.isFinite, step != 0 else { return nil }
                let stepsToCenter = (center - endpoint) / step
                guard stepsToCenter.isFinite, stepsToCenter >= 0 else { return nil }
                var first = 0
                var last = Int(min(Double(divisions), stepsToCenter))
                guard try calculate("PDF", endpoint.addingProduct(Double(last), step)) > cutoff else { return nil }
                while first < last {
                    let middle = (first + last) / 2
                    let x = endpoint.addingProduct(Double(middle), step)
                    if try calculate("PDF", x) > cutoff { last = middle }
                    else { first = middle + 1 }
                }
                return endpoint.addingProduct(Double(first), step)
            }

            let leftStep = (outerUpper - outerLower) / Double(divisions)
            guard let lower = try firstAboveCutoff(from: outerLower, step: leftStep) else { return nil }
            // The right-hand scan uses the width that remains after trimming the left tail.
            let rightStep = (lower - outerUpper) / Double(divisions)
            guard let upper = try firstAboveCutoff(from: outerUpper, step: rightStep), lower < upper else { return nil }
            return (lower, upper)
        }

        private func grid(including bounds: [Double]) throws -> [Double] {
            if let table { return table.support.compactMap(\.number) }
            if kind.isDiscrete {
                var low = try calculate("INVCDF", 0)
                var high = try calculate("INVCDF", 1)
                if !high.isFinite || high - low >= Double(ProbabilityDistributionPlot.maxPoints) {
                    let supportLow = low, supportHigh = high
                    low = try calculate("INVCDF", 0.0005)
                    high = try calculate("INVCDF", 0.9995)
                    // Include the first possible bar on each side of a fractional cutoff.
                    for x in bounds where x >= supportLow && (!supportHigh.isFinite || x <= supportHigh) {
                        low = min(low, floor(x))
                        high = max(high, ceil(x))
                    }
                }
                guard high >= low, high - low < Double(ProbabilityDistributionPlot.maxPoints),
                      let start = Int(exactly: low), let end = Int(exactly: high),
                      abs(low) <= 9_007_199_254_740_991, abs(high) <= 9_007_199_254_740_991 else {
                    throw SigmaError.invalid("Диапазон дискретного распределения слишком широк для DPLOT.")
                }
                return (start...end).map(Double.init)
            }
            let supportLow = try calculate("INVCDF", 0)
            let supportHigh = try calculate("INVCDF", 1)
            let extra = bounds.filter { $0 >= (supportLow.isFinite ? supportLow : -.infinity)
                && $0 <= (supportHigh.isFinite ? supportHigh : .infinity) }
            let median = try calculate("INVCDF", 0.5)
            let anchors: [Double]
            if let bounds = try densityBounds(around: median) {
                anchors = [bounds.lower, median, bounds.upper]
            } else {
                let quantileLow = try calculate("INVCDF", 0.001)
                let quantileHigh = try calculate("INVCDF", 0.999)
                let low = supportLow.isFinite ? supportLow : quantileLow
                let high = supportHigh.isFinite ? supportHigh : quantileHigh
                anchors = [low, quantileLow, median, quantileHigh, high]
            }
            let knots = Set(anchors + extra).sorted()
            guard knots.count > 1, knots.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            let values = zip(knots, knots.dropFirst()).flatMap { left, right in
                (0..<64).map { step in
                    let fraction = Double(step) / 64
                    return left * (1 - fraction) + right * fraction
                }
            }
            return Set(values + knots).sorted()
        }

        func tables(shade: Shade?, cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
            let intervals = try intervals(shade)
            let boundaries = intervals.flatMap { [$0.lower, $0.upper].compactMap { $0 } }
            guard boundaries.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            if intervals.count == 2, let left = intervals[0].upper, let right = intervals[1].lower, left >= right {
                throw SigmaError.invalid("Для выбранного распределения укажите две раздельные границы хвостов.")
            }
            let grid = try grid(including: boundaries)
            guard (1...ProbabilityDistributionPlot.maxPoints).contains(grid.count) else {
                throw SigmaError.invalid("На графике DPLOT помещается до \(ProbabilityDistributionPlot.maxPoints) точек на распределение.")
            }
            var rows = try grid.enumerated().compactMap { index, x -> [Cell]? in
                if index.isMultiple(of: 256) { try cancellation() }
                let height = try calculate("PDF", x)
                // Some continuous densities have infinite height at the boundary of their support.
                guard height.isFinite, height >= 0 else { return nil }
                let shading = intervals.firstIndex(where: { $0.contains(x) }).map { $0 + 1 } ?? (shade == nil ? -1 : 0)
                return [.number(x), .number(height), .number(Double(shading))]
            }
            // Minitab 22.6 keeps unshaded bars at or above 0.5% of the peak.
            // Keep full precision and the requested endpoints for shaded tails.
            if shade == nil, table == nil, [.binomial, .poisson, .geometric].contains(kind),
               let peak = rows.lazy.compactMap({ $0[1].number }).max() {
                let cutoff = peak * 0.005
                rows.removeAll { ($0[1].number ?? 0) < cutoff }
            }
            guard !rows.isEmpty else { throw Statistics.rangeError }
            let curve = MinitabProjectTable(section: kind.isDiscrete ? ProbabilityDistributionPlot.massSection : ProbabilityDistributionPlot.densitySection,
                                          title: label, headers: ProbabilityDistributionPlot.pointHeaders, rows: rows)
            guard let shade else { return [curve] }
            let probabilities = try intervals.map { interval -> [Cell] in
                let mass = try probability(interval)
                guard mass.isFinite else { throw Statistics.rangeError }
                return [interval.lower.map(Cell.number) ?? .missing, interval.upper.map(Cell.number) ?? .missing,
                        .number(max(0, min(1, mass)))]
            }
            return [curve, .init(section: shade.region.title, title: label, headers: ProbabilityDistributionPlot.regionHeaders, rows: probabilities)]
        }
    }
}

public extension ContinuousDistribution {
    var dplotParameterCount: ClosedRange<Int> {
        switch self {
        case .discrete: 0...0
        case .student, .chiSquare, .poisson, .geometric: 1...1
        case .exponential: 1...2
        case .hypergeometric, .triangular: 3...3
        default: hasOptionalThreshold ? 2...3 : 2...2
        }
    }
}
