import Foundation

public enum AttributeCapability {
    public enum Model: String, Codable, Sendable {
        case binomial = "BCAPA", poisson = "PCAPA"

        public var title: String { self == .binomial ? "Биномиальная пригодность" : "Пуассоновская пригодность" }
        public var rateLabel: String { self == .binomial ? "% дефектных изделий" : "Дефекты на единицу (DPU)" }
        public var displayScale: Double { self == .binomial ? 100 : 1 }
    }

    public enum Sizes: Sendable {
        case constant(Double), column(Column)
    }

    public struct Options: Equatable, Codable, Sendable {
        public var historicalRate: Double?
        public var target: Double
        public var tests: Set<Int>
        public var showGraphs: Bool
        public var graphTitle: String?
        public var windowTitle: String?

        public init(historicalRate: Double? = nil, target: Double = 0, tests: Set<Int> = [1], showGraphs: Bool = true,
                    graphTitle: String? = nil, windowTitle: String? = nil) {
            self.historicalRate = historicalRate
            self.target = target
            self.tests = tests
            self.showGraphs = showGraphs
            self.graphTitle = graphTitle
            self.windowTitle = windowTitle
        }

        func valid(for model: Model) -> Bool {
            target.isFinite && target >= 0 && (model == .poisson || target <= 100)
                && tests.allSatisfy { (1...4).contains($0) }
                && (historicalRate.map { $0.isFinite && $0 >= 0 && (model == .poisson || $0 <= 1) } ?? true)
        }
    }

    public struct Interval: Codable, Equatable, Sendable {
        public let estimate: Double
        public let lower: Double
        public let upper: Double
    }

    public struct ProcessZ: Codable, Equatable, Sendable {
        public let estimate: Double?
        public let lower: Double?
        public let upper: Double?
    }

    public struct Point: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let exposure: Double
        public let rate: Double
        public let cumulative: Double
    }

    public struct DistributionPoint: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let expected: Double
        public let observed: Double
    }

    public enum Output: String, CaseIterable, Sendable {
        case name = "NAME"
        case average = "PAVERAGE", averageLow = "PALC", averageHigh = "PAUC"
        case percent = "PDEFECTIVE", percentLow = "PDLC", percentHigh = "PDUC", percentTarget = "PDTARGET"
        case ppm = "PPM", ppmLow = "PPML", ppmHigh = "PPMU"
        case z = "ZPROCESS", zLow = "ZPLC", zHigh = "ZPUC"
        case defects = "DEFECTS", defectsLow = "DEFL", defectsHigh = "DEFU"
        case dpu = "DPU", dpuLow = "DPUL", dpuHigh = "DPUU"
        case minimum = "DMINIMUM", maximum = "DMAXIMUM", dpuTarget = "DTARGET"

        public static func available(for model: Model) -> [Self] {
            if model == .binomial {
                return [.name, .average, .averageLow, .averageHigh, .percent, .percentLow, .percentHigh,
                        .percentTarget, .ppm, .ppmLow, .ppmHigh, .z, .zLow, .zHigh]
            }
            return [.name, .defects, .defectsLow, .defectsHigh, .dpu, .dpuLow, .dpuHigh, .minimum, .maximum, .dpuTarget]
        }

        public var title: String {
            switch self {
            case .name: "Переменная"
            case .average: "Доля дефектных изделий"
            case .averageLow: "Доля · нижняя граница"
            case .averageHigh: "Доля · верхняя граница"
            case .percent: "% дефектных изделий"
            case .percentLow: "% · нижняя граница"
            case .percentHigh: "% · верхняя граница"
            case .percentTarget: "Целевой % дефектных изделий"
            case .ppm: "Дефектных изделий на миллион"
            case .ppmLow: "PPM · нижняя граница"
            case .ppmHigh: "PPM · верхняя граница"
            case .z: "Z процесса"
            case .zLow: "Z · нижняя граница"
            case .zHigh: "Z · верхняя граница"
            case .defects: "Среднее число дефектов"
            case .defectsLow: "Дефекты · нижняя граница"
            case .defectsHigh: "Дефекты · верхняя граница"
            case .dpu: "Дефекты на единицу (DPU)"
            case .dpuLow: "DPU · нижняя граница"
            case .dpuHigh: "DPU · верхняя граница"
            case .minimum: "Минимум DPU"
            case .maximum: "Максимум DPU"
            case .dpuTarget: "Целевой DPU"
            }
        }

        public func column(_ results: [Result]) -> Column {
            let values = self == .name ? results.map { Cell.text($0.series) }
                : results.map { value(in: $0).map(Cell.number) ?? .missing }
            return Column(id: "", name: title, kind: self == .name ? .text : .numeric, values: values)
        }

        fileprivate func value(in result: Result) -> Double? {
            let rate = result.rate
            return switch self {
            case .name: nil
            case .average, .dpu: rate.estimate
            case .averageLow, .dpuLow: rate.lower
            case .averageHigh, .dpuHigh: rate.upper
            case .percent: 100 * rate.estimate
            case .percentLow: 100 * rate.lower
            case .percentHigh: 100 * rate.upper
            case .percentTarget, .dpuTarget: result.options.target
            case .ppm: 1_000_000 * rate.estimate
            case .ppmLow: 1_000_000 * rate.lower
            case .ppmHigh: 1_000_000 * rate.upper
            case .z: result.processZ?.estimate
            case .zLow: result.processZ?.lower
            case .zHigh: result.processZ?.upper
            case .defects: result.meanDefects?.estimate
            case .defectsLow: result.meanDefects?.lower
            case .defectsHigh: result.meanDefects?.upper
            case .minimum: result.points.lazy.map(\.rate).min()
            case .maximum: result.points.lazy.map(\.rate).max()
            }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let model: Model
        public let options: Options
        public let series: String
        public let sizes: String
        public let totalDefects: Double
        public let totalExposure: Double
        public let rate: Interval
        public let processZ: ProcessZ?
        public let meanDefects: Interval?
        public let chart: ControlChartSeries
        public let points: [Point]
        public let equalSizes: Bool
        public let distribution: [DistributionPoint]
        public let bins: [HistogramBin]

        public var missing: Int { chart.points.count - points.count }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: options.windowTitle ?? model.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [series, sizes], metrics: [], attributeCapability: self)
        }

        func validate() throws {
            let error = SigmaError.invalid("Повреждён отчёт о пригодности по данным о дефектах.")
            let intervals = [rate, meanDefects].compactMap { $0 }
            let chartKinds: Set<ControlChartKind> = model == .binomial ? [.p, .laneyP] : [.u, .laneyU]
            guard options.valid(for: model), !points.isEmpty, points.count <= chart.points.count,
                  chart.points.count <= WorkbookReading.maxCells, chartKinds.contains(chart.kind),
                  totalDefects.isFinite, totalDefects >= 0, totalExposure.isFinite, totalExposure > 0,
                  intervals.allSatisfy({ interval in
                      interval.estimate.isFinite && interval.estimate >= 0 && interval.lower.isFinite
                          && interval.upper.isFinite && interval.lower >= 0 && interval.upper >= interval.lower
                  }), (processZ != nil) == (model == .binomial), (meanDefects != nil) == (model == .poisson),
                  [processZ?.estimate, processZ?.lower, processZ?.upper].allSatisfy({ $0?.isFinite ?? true }),
                  distribution.count == (equalSizes ? points.count : 0),
                  distribution.allSatisfy({ $0.expected.isFinite && $0.observed.isFinite && $0.observed >= 0 && $0.expected >= 0 }),
                  (1...30).contains(bins.count), bins.allSatisfy({ $0.count >= 0 && $0.count <= points.count
                      && $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper }),
                  bins.reduce(0, { $0 + $1.count }) == points.count else { throw error }
            var populated = 0
            for (index, point) in chart.points.enumerated() {
                guard point.index == index + 1, point.tests.allSatisfy(options.tests.contains) else { throw error }
                guard let value = point.value else {
                    guard point.exposure == nil, point.limits == nil else { throw error }
                    continue
                }
                guard populated < points.count else { throw error }
                let observation = points[populated]
                guard observation.id == point.index, let limits = point.limits,
                      [limits.lower, limits.center, limits.upper].allSatisfy(\.isFinite),
                      limits.lower <= limits.center, limits.center <= limits.upper,
                      observation.exposure == point.exposure, observation.exposure.isFinite, observation.exposure > 0,
                      observation.rate == value, value.isFinite, value >= 0, observation.cumulative.isFinite,
                      observation.cumulative >= 0 else { throw error }
                populated += 1
            }
            guard populated == points.count else { throw error }
        }
    }

    public static func fit(_ model: Model, series: Column, sizes: Sizes, options: Options = .init(), laney: Bool = false,
                           cancellation: () throws -> Void = {}) throws -> Result {
        try cancellation()
        guard series.kind == .numeric, options.valid(for: model) else {
            throw SigmaError.invalid("Проверьте числовой столбец дефектов, цель, историческое значение и правила 1–4.")
        }
        var counts = series.sampleNumbers
        let exposure: [Double?], sizeLabel: String
        switch sizes {
        case .constant(let value):
            guard value.isFinite, value > 0, model == .poisson || value.rounded(.towardZero) == value else {
                throw SigmaError.invalid("Укажите допустимый положительный размер выборки.")
            }
            exposure = Array(repeating: value, count: counts.count)
            sizeLabel = "Размер выборки \(value.formatted())"
        case .column(let column):
            guard column.kind == .numeric else { throw SigmaError.invalid("Размеры должны быть в числовом столбце.") }
            var values = column.sampleNumbers
            let length = max(values.count, counts.count)
            if counts.count < length { counts += Array(repeating: nil, count: length - counts.count) }
            if values.count < length { values += Array(repeating: nil, count: length - values.count) }
            exposure = values
            sizeLabel = column.name
        }
        guard counts.count <= WorkbookReading.maxCells else { throw Statistics.rangeError }
        let binomial = model == .binomial
        let rows = try ControlCharts.attributeRows(counts: counts, sizes: exposure, binomial: binomial)
        var total = 0.0, units = 0.0
        var points: [Point] = []
        var observed: [Double] = []
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            guard let row else { continue }
            total += row.count
            units += row.exposure
            points.append(Point(id: index + 1, exposure: row.exposure, rate: row.rate, cumulative: total / units))
            observed.append(row.count)
        }
        guard units > 0, units.isFinite, total.isFinite, total < 4_503_599_627_370_496 else {
            throw SigmaError.invalid("Нужны заполненные выборки с допустимым суммарным числом дефектов.")
        }
        let estimate = options.historicalRate ?? (total / units)
        guard estimate.isFinite else { throw Statistics.rangeError }
        let limits: Interval
        let processZ: ProcessZ?, meanDefects: Interval?
        if binomial {
            let successes = options.historicalRate == nil ? total : estimate * units
            let failures = units - successes
            let lower = successes > 0 ? try betaQuantile(0.025, a: successes, b: failures + 1) : 0
            let upper = failures > 0 ? try betaQuantile(0.975, a: successes + 1, b: failures) : 1
            limits = Interval(estimate: estimate, lower: lower, upper: upper)
            processZ = ProcessZ(estimate: z(estimate), lower: z(upper), upper: z(lower))
            meanDefects = nil
        } else {
            let lower = total > 0 ? try poissonMean(0.975, shape: total) : 0
            let upper = try poissonMean(0.025, shape: total + 1)
            limits = Interval(estimate: estimate, lower: lower / units, upper: upper / units)
            let n = Double(points.count)
            meanDefects = Interval(estimate: estimate * (units / n), lower: lower / n, upper: upper / n)
            processZ = nil
        }
        let intervals = [limits, meanDefects].compactMap { $0 }
        guard intervals.allSatisfy({ $0.estimate.isFinite && $0.lower.isFinite && $0.upper.isFinite }) else {
            throw Statistics.rangeError
        }
        let chartKind: ControlChartKind = binomial ? (laney ? .laneyP : .p) : (laney ? .laneyU : .u)
        let chart = try ControlCharts.attributes(chartKind, counts: counts, sizes: exposure,
                                                 options: .init(tests: options.tests, historicalMean: options.historicalRate)).series
        let sameSize = points.allSatisfy { $0.exposure == points[0].exposure }
        let distribution = sameSize ? try expectedCounts(observed, model: model, size: points[0].exposure,
                                                         rate: estimate, cancellation: cancellation) : []
        let bins = try Statistics.histogram(points.map { $0.rate * model.displayScale })
        return Result(model: model, options: options, series: series.name, sizes: sizeLabel, totalDefects: total,
                      totalExposure: units, rate: limits, processZ: processZ, meanDefects: meanDefects,
                      chart: chart, points: points, equalSizes: sameSize, distribution: distribution, bins: bins)
    }

    private static func z(_ probability: Double) -> Double? {
        guard probability > 0, probability < 1 else { return nil }
        return -Statistics.normalQuantile(probability)
    }

    private static func betaCDF(_ x: Double, a: Double, b: Double) throws -> Double {
        guard a + b >= 1_000_000, min(a, b) < 2048, a != 1, b != 1 else {
            return try ToleranceFactors.betaProbability(x, a: a, b: b)
        }
        if b < a { return 1 - (try betaCDF(1 - x, a: b, b: a)) }
        if x <= 0 { return 0 }
        // Rare events: sum the positive series (DLMF 8.17.8). Beyond this
        // range the remaining tail is smaller than the plotting resolution.
        if x * b > a + 12 * sqrt(a) + 48 { return 1 }
        // Stirling difference for log Γ(a+b) - log Γ(b) with b > 997000.
        let total = a + b
        let logScale = a * log(b * x) + (total - 0.5) * log1p(a / b) - a
            - a / (12 * b * total) - lgamma(a + 1) + b * log1p(-x)
        var term = 1.0, sum = 1.0
        for i in 0..<4096 {
            term *= (total + Double(i)) * x / (a + Double(i + 1))
            sum += term
            if term <= sum * Double.ulpOfOne { return min(1, exp(logScale) * sum) }
        }
        throw Statistics.rangeError
    }

    private static func betaQuantile(_ probability: Double, a: Double, b: Double) throws -> Double {
        var low = 0.0, high = 1.0
        for _ in 0..<62 {
            let mid = low + (high - low) / 2
            if try betaCDF(mid, a: a, b: b) < probability { low = mid }
            else { high = mid }
        }
        return (low + high) / 2
    }

    // P(X <= k) is the upper gamma probability with shape k + 1.
    private static func poissonCDF(shape: Double) -> (Double) throws -> Double {
        if shape < 500_000 { return { try ChiSquare.gammaTails($0, shape: shape).upper } }
        let tail = ToleranceFactors.centeredGammaTail(shape: shape)
        let scale = sqrt(shape)
        return { tail(($0 - shape) / scale) }
    }

    private static func poissonMean(_ tail: Double, shape: Double) throws -> Double {
        let cdf = poissonCDF(shape: shape)
        var low = 0.0, high = shape + 20 * sqrt(shape) + 40
        while try cdf(high) > tail { high *= 2 }
        for _ in 0..<62 {
            let mid = low + (high - low) / 2
            if try cdf(mid) > tail { low = mid }
            else { high = mid }
        }
        return (low + high) / 2
    }

    private static func expectedCounts(_ observed: [Double], model: Model, size: Double, rate: Double,
                                       cancellation: () throws -> Void) throws -> [DistributionPoint] {
        let mean = size * rate
        let upper = model == .binomial ? size : ceil(mean + 12 * sqrt(mean) + 30)
        guard let highest = Int(exactly: upper), highest < Int.max / 4 else { throw Statistics.rangeError }
        func cdf(_ k: Int) throws -> Double {
            if model == .poisson { return try poissonCDF(shape: Double(k + 1))(mean) }
            if k == highest { return 1 }
            let a = size - Double(k), b = Double(k + 1)
            if rate < 0.5 { return 1 - (try betaCDF(rate, a: b, b: a)) }
            return try betaCDF(1 - rate, a: a, b: b)
        }
        var current = 0, probability = try cdf(0)
        return try observed.sorted().enumerated().map { index, count in
            if index.isMultiple(of: 1024) { try cancellation() }
            let position = (Double(index) + 0.5) / Double(observed.count)
            if probability < position {
                var low = current + 1, high = highest
                while low < high {
                    let mid = low + (high - low) / 2
                    if try cdf(mid) < position { low = mid + 1 }
                    else { high = mid }
                }
                current = low
                probability = try cdf(current)
            }
            return DistributionPoint(id: index + 1, expected: Double(current), observed: count)
        }
    }
}

extension AttributeCapability.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        let binomial = model == .binomial
        var headers = ["Выборки", "Пропуски", binomial ? "Дефектные изделия" : "Дефекты", "Объём"]
        var totals: [Cell] = [.number(Double(points.count)), .number(Double(missing)),
                              .number(totalDefects), .number(totalExposure)]
        if let historical = options.historicalRate {
            headers.append(binomial ? "Историческая доля" : "Исторический DPU")
            totals.append(.number(historical))
        }
        if options.showGraphs {
            headers += ["Правила", "Сигналы"]
            totals += [.text(options.tests.sorted().map(String.init).joined(separator: ", ")),
                       .number(Double(chart.points.lazy.filter(\.isSignal).count))]
        }
        typealias Output = AttributeCapability.Output
        func row(_ value: Output, _ lower: Output? = nil, _ upper: Output? = nil) -> [Cell] {
            [.text(value.title)] + [value, lower, upper].map { $0?.value(in: self).map(Cell.number) ?? .missing }
        }
        let rows = binomial
            ? [row(.percent, .percentLow, .percentHigh), row(.ppm, .ppmLow, .ppmHigh),
               row(.z, .zLow, .zHigh), row(.percentTarget)]
            : [row(.dpu, .dpuLow, .dpuHigh), row(.defects, .defectsLow, .defectsHigh),
               row(.minimum), row(.maximum), row(.dpuTarget)]
        return [.init(section: nil, title: "Выборки", headers: headers, rows: [totals]),
                .init(section: nil, title: model.title,
                      headers: ["Показатель", "Оценка", "Нижняя 95%", "Верхняя 95%"], rows: rows)]
    }
}
