import Foundation

public enum NonnormalCapability {
    public static let title = "Пригодность при ненормальном распределении"
    public static let sixpackTitle = "Диагностика ненормальной пригодности"

    public enum Method: String, CaseIterable, Codable, Sendable {
        case zScore = "Z-метод", iso = "ISO"
    }

    public struct SixpackOptions: Equatable, Codable, Sendable {
        public var charts = CapabilitySixpack.Options()
        public var span = 2
        public var withinCorrection = true

        public init() {}

        var valid: Bool { charts.valid && (2...100).contains(span) }
    }

    public struct Sixpack: Equatable, Codable, Sendable {
        public let charts: [ControlChartSeries]
        public let recent: [CapabilitySixpack.RecentGroup]
        public let probability: NonnormalProbabilityPlot
    }

    public struct Options: Equatable, Codable, Sendable {
        public var distribution = CapabilityDistribution.weibull
        public var lower: Double?
        public var upper: Double?
        public var lowerBoundary = false
        public var upperBoundary = false
        public var target: Double?
        public var tolerance = 6.0
        public var fixed: Double?
        public var threshold: Double?
        public var historical: [Double]?
        public var method = Method.zScore
        public var naming = NonparametricCapability.Naming.sixSigma
        public var percent = false
        public var benchmark = false
        public var showGraph = true
        public var graphTitle: String?
        public var windowTitle: String?
        public var sixpack: SixpackOptions?

        public init(lower: Double? = nil, upper: Double? = nil) {
            self.lower = lower
            self.upper = upper
        }

        public var units: String { percent ? "%" : "PPM" }
        public var multiplier: Double { percent ? 100 : 1_000_000 }
        public var indexLabels: [String] {
            if benchmark {
                switch naming {
                case .sixSigma: return ["Z.Bench", "Z.LSL", "Z.USL"]
                case .performance: return ["Zp.Bench", "Zp.LSL", "Zp.USL"]
                case .capability: return ["CZp.Bench", "CZp.LSL", "CZp.USL"]
                case .machine: return ["Zm.Bench", "Zm.LSL", "Zm.USL"]
                }
            }
            if naming == .sixSigma { return ["Pp", "PPL", "PPU", "Ppk"] }
            let prefix = naming == .capability ? "Cp" : naming == .machine ? "Pm" : "Pp"
            let suffix = method == .iso ? ".G" : ".Z"
            return ["", "L", "U", "k"].map { prefix + $0 + suffix }
        }

        var valid: Bool {
            guard lower != nil || upper != nil, !lowerBoundary || lower != nil, !upperBoundary || upper != nil,
                  [lower, upper, target, fixed, threshold].allSatisfy({ $0?.isFinite ?? true }),
                  (historical?.allSatisfy(\.isFinite) ?? true), tolerance.isFinite, tolerance > 0 else { return false }
            if let sixpack, !sixpack.valid || !showGraph { return false }
            if let lower, let upper { return upper > lower && (upper - lower).isFinite }
            return true
        }
    }

    public struct Performance: Equatable, Codable, Sendable {
        public let lower: Double?
        public let upper: Double?
        public var total: Double? {
            if lower == nil && upper == nil { return nil }
            return min(1, (lower ?? 0) + (upper ?? 0))
        }

        fileprivate var valid: Bool {
            [lower, upper].allSatisfy { value in value.map { (0...1).contains($0) } ?? true }
        }
    }

    public struct Result: Equatable, Codable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let count: Int
        public let missing: Int
        public let mean: Double
        public let distribution: CapabilityDistribution.Fit
        public let observed: Performance
        public let expected: Performance
        public let pp: Double?
        public let ppl: Double?
        public let ppu: Double?
        public var ppk: Double? { [ppl, ppu].compactMap { $0 }.min() }
        public var zLower: Double? {
            NonnormalCapability.z(expected.lower, limit: options.lower, lower: true, model: distribution)
        }
        public var zUpper: Double? {
            NonnormalCapability.z(expected.upper, limit: options.upper, lower: false, model: distribution)
        }
        public var zBench: Double? {
            guard let total = expected.total else { return nil }
            guard let left = expected.lower, let lower = options.lower else { return zUpper }
            guard let right = expected.upper, let upper = options.upper else { return zLower }
            if total < Double.leastNormalMagnitude,
               let a = distribution.logTail(lower, lower: true), let b = distribution.logTail(upper, lower: false) {
                let peak = max(a, b)
                guard peak.isFinite else { return nil }
                return Statistics.normalTailDistance(logArea: peak + log1p(exp(min(a, b) - peak)))
            }
            if total > 0.99 {
                // Both limits can lie on the same side of the fitted distribution.
                // Compute the in-spec area from the smaller complementary tails.
                let useCDF = right > left
                if let a = distribution.logTail(useCDF ? upper : lower, lower: useCDF),
                   let b = distribution.logTail(useCDF ? lower : upper, lower: useCDF), a > b {
                    let area = a + log(-expm1(b - a))
                    if area.isFinite { return -Statistics.normalTailDistance(logArea: area) }
                }
            }
            return total > 0 && total < 1 ? -Statistics.normalQuantile(total) : nil
        }
        public let bins: [HistogramBin]
        public let sixpack: Sixpack?
        public var probability: NonnormalProbabilityPlot?
        public internal(set) var histogramScale: CapabilityHistogramScale?

        public var indices: [Double?] { options.benchmark ? [zBench, zLower, zUpper] : [pp, ppl, ppu, ppk] }
        public var title: String { options.windowTitle ?? (sixpack == nil ? NonnormalCapability.title : NonnormalCapability.sixpackTitle) }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: sheet.name,
                        worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: inputs, metrics: [], nonnormalCapability: self)
        }

        func validate() throws {
            guard options.valid, (1...WorkbookReading.maxCells).contains(count),
                  (0...(WorkbookReading.maxCells - count)).contains(missing), !inputs.isEmpty,
                  distribution.valid, distribution.distribution == options.distribution, mean.isFinite,
                  probability.map({ options.showGraph && $0.valid(count: count) }) ?? true,
                  histogramScale.map({ options.showGraph && $0.valid }) ?? true,
                  observed.valid, expected.valid, [pp, ppl, ppu].allSatisfy({ $0?.isFinite ?? true }),
                  (1...30).contains(bins.count), bins.allSatisfy({
                      $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper && (0...count).contains($0.count)
                  }), bins.reduce(0, { $0 + $1.count }) == count, validSixpack else {
                throw SigmaError.invalid("Повреждён отчёт о пригодности для ненормального распределения.")
            }
        }

        private var validSixpack: Bool {
            guard let settings = options.sixpack else { return sixpack == nil }
            guard let sixpack, sixpack.probability.valid(count: count) else { return false }
            return CapabilitySixpack.valid(charts: sixpack.charts, recent: sixpack.recent, subgroups: 1,
                                           observations: count, betweenWithin: false, breakout: settings.charts.breakout,
                                           quantileLimits: true)
        }
    }

    public static func fit(_ columns: [Column], grouping: NormalCapability.Grouping? = nil,
                           options: Options, probabilityPlot: Bool = false,
                           cancellation: () throws -> Void = {}) throws -> Result {
        try fit(columns, grouping: grouping, options: options, probabilityPlot: probabilityPlot, fitted: nil,
                cancellation: cancellation)
    }

    static func fit(_ columns: [Column], grouping: NormalCapability.Grouping? = nil,
                    options: Options, probabilityPlot: Bool = false, fitted: CapabilityDistribution.Fit?,
                    cancellation: () throws -> Void) throws -> Result {
        guard options.valid else { throw SigmaError.invalid("Проверьте границы спецификации, допуск и параметры.") }
        guard !columns.isEmpty, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Выберите числовые столбцы измерений.")
        }
        let layout: NormalCapabilityDispersion.Layout?
        let data: [Double?]
        if options.sixpack != nil {
            let selected = grouping ?? (columns.count == 1 ? .size(1) : .acrossRows)
            let grouped = try NormalCapabilityDispersion.layout(columns, grouping: selected)
            layout = grouped
            data = grouped.data
        } else {
            layout = nil
            var observations: [Double?] = []
            for column in columns {
                try cancellation()
                guard column.dataRowCount <= WorkbookReading.maxCells - observations.count else { throw Statistics.rangeError }
                observations.append(contentsOf: column.sampleNumbers)
            }
            data = observations
        }
        let values = try Statistics.observations(data)
        let mean = try Statistics.center(values)
        let checked = try options.distribution.fit(values, fixed: options.fixed, threshold: options.threshold,
                                                   historical: options.historical, cancellation: cancellation)
        // ATCAPA supplies an already fitted model. The printed historical
        // parameters alone cannot reconstruct a narrow distribution.
        if let fitted {
            guard fitted.valid, fitted.distribution == checked.distribution,
                  options.distribution.parameters.allSatisfy({ fitted[$0] == checked[$0] }) else { throw Statistics.rangeError }
        }
        let model = fitted ?? checked
        let divisor = Double(values.count)
        let observed = Performance(lower: options.lower.map { x in Double(values.count(where: { $0 < x })) / divisor },
                                   upper: options.upper.map { x in Double(values.count(where: { $0 > x })) / divisor })
        let lower = options.lowerBoundary ? nil : options.lower
        let upper = options.upperBoundary ? nil : options.upper
        let expected = try Performance(lower: lower.map { try model.tails($0).lower },
                                       upper: upper.map { try model.tails($0).upper })
        let pp: Double?, ppl: Double?, ppu: Double?
        if options.method == .iso, let center = model.logCenter, let scale = model[.scale],
           scale * options.tolerance < 1 {
            // Keep the median and both percentile distances relative to the
            // same origin. On a tight scale the displayed endpoints may coincide.
            let shift = model.distribution.base == .lognormal ? scale * (options.tolerance / 2)
                : -scale * model.locationScore(erfc(options.tolerance / (2 * sqrt(2))) / 2)
            let x = center.origin
            let median = x.addingProduct(x, expm1(center.offset))
            let left = -median * expm1(-shift), right = median * expm1(shift)
            func fromMedian(_ value: Double) -> Double {
                let relative = (value - (model[.threshold] ?? 0)) - x
                return relative.addingProduct(-x, expm1(center.offset))
            }
            ppl = lower.flatMap { index(-fromMedian($0), left) }
            ppu = upper.flatMap { index(fromMedian($0), right) }
            pp = lower.flatMap { low in upper.flatMap { index($0 - low, left + right) } }
        } else if options.method == .iso, [.logistic, .smallestExtreme, .largestExtreme].contains(model.distribution),
                  let location = model[.location], let scale = model[.scale] {
            let tail = erfc(options.tolerance / (2 * sqrt(2))) / 2
            let mid = model.locationScore(0.5)
            let left = scale * (mid - model.locationScore(tail))
            let right = scale * (model.locationScore(1 - tail) - mid)
            func fromMedian(_ value: Double) -> Double {
                ((value - location) - (model.locationResidual ?? 0)).addingProduct(-scale, mid)
            }
            ppl = lower.flatMap { index(-fromMedian($0), left) }
            ppu = upper.flatMap { index(fromMedian($0), right) }
            pp = lower.flatMap { low in upper.flatMap { index($0 - low, left + right) } }
        } else if options.method == .iso {
            let tail = erfc(options.tolerance / (2 * sqrt(2))) / 2
            let lo = try model.quantile(tail), mid = try model.quantile(0.5), hi = try model.quantile(1 - tail)
            ppl = lower.flatMap { index(mid - $0, mid - lo) }
            ppu = upper.flatMap { index($0 - mid, hi - mid) }
            pp = lower.flatMap { low in upper.flatMap { index($0 - low, hi - lo) } }
        } else {
            let zl = z(expected.lower, limit: lower, lower: true, model: model)
            let zu = z(expected.upper, limit: upper, lower: false, model: model)
            ppl = zl.flatMap { index($0, options.tolerance / 2) }
            ppu = zu.flatMap { index($0, options.tolerance / 2) }
            pp = zl.flatMap { left in zu.flatMap { index(left + $0, options.tolerance) } }
        }
        let sixpack: Sixpack?
        if let layout, let settings = options.sixpack {
            var control = NormalCapability.Options()
            control.span = settings.span
            control.withinCorrection = settings.withinCorrection
            // Model quantiles are in worksheet units. Subgroup means need
            // the same local origin and residual as an ordinary X-bar chart.
            let (origin, center, residual) = layout.individuals
                ? (0.0, mean, ControlCharts.MeanResidual())
                : try ControlCharts.location(values, baseline: nil, historicalMean: nil)
            let charts = try CapabilitySixpack.controlCharts(layout: layout, groups: layout.groups, center: center,
                                                             origin: origin, centerResidual: residual,
                                                             transform: { $0 }, capability: control, options: settings.charts,
                                                             individualsModel: model, cancellation: cancellation)
            let recent = CapabilitySixpack.recentGroups(layout.groups, layout: layout, options: settings.charts)
            let probability = try NonnormalProbabilityPlot.fit(values, model: model, options: options, cancellation: cancellation)
            sixpack = Sixpack(charts: charts, recent: recent, probability: probability)
        } else {
            sixpack = nil
        }
        try cancellation()
        let probability = try probabilityPlot && options.showGraph
            ? NonnormalProbabilityPlot.fit(values, model: model, options: options, cancellation: cancellation) : nil
        return Result(options: options, inputs: columns.map(\.name), count: values.count, missing: data.count - values.count,
                      mean: mean, distribution: model, observed: observed, expected: expected, pp: pp, ppl: ppl, ppu: ppu,
                      bins: try Statistics.histogram(data), sixpack: sixpack, probability: probability)
    }

    private static func z(_ p: Double?, limit: Double?, lower: Bool, model: CapabilityDistribution.Fit) -> Double? {
        guard let p, let limit else { return nil }
        if p < Double.leastNormalMagnitude || p > 0.99,
           let area = model.logTail(limit, lower: p > 0.99 ? !lower : lower), area.isFinite {
            let distance = Statistics.normalTailDistance(logArea: area)
            return p > 0.99 ? -distance : distance
        }
        return p > 0 && p < 1 ? -Statistics.normalQuantile(p) : nil
    }

    private static func index(_ numerator: Double, _ denominator: Double) -> Double? {
        guard denominator > 0, denominator.isFinite else { return nil }
        let value = numerator / denominator
        return value.isFinite ? value : nil
    }

    public enum Output: String, CaseIterable, Sendable {
        case name = "NAME", lower = "LSL", upper = "USL", target = "STARGET", mean = "MEAN", count = "N"
        case shape = "SSHAPE", scale = "SSCALE", location = "SLOCATION", threshold = "STHRESHOLD"
        case pp = "PP", ppl = "PPL", ppu = "PPU", ppk = "PPK"
        case observedLower = "PPML", observedUpper = "PPMU", observedTotal = "PPMT"
        case expectedLower = "EPLO", expectedUpper = "EPUO", expectedTotal = "EPTO"

        public func column(for results: [Result]) -> Column {
            if self == .name {
                return Column(id: "", name: "Измерения", kind: .text,
                              values: results.map { .text($0.inputs.joined(separator: " · ")) })
            }
            return Column(id: "", name: rawValue, kind: .numeric, values: results.map { result in
                value(result).map(Cell.number) ?? .missing
            })
        }

        private func value(_ result: Result) -> Double? {
            let scale = result.options.multiplier
            return switch self {
            case .name: nil
            case .lower: result.options.lower
            case .upper: result.options.upper
            case .target: result.options.target
            case .mean: result.mean
            case .count: Double(result.count)
            case .shape: result.distribution[.shape]
            case .scale: result.distribution[.scale]
            case .location: result.distribution[.location]
            case .threshold: result.distribution[.threshold]
            case .pp: result.indices[0]
            case .ppl: result.indices[1]
            case .ppu: result.indices[2]
            case .ppk: result.options.benchmark ? nil : result.ppk
            case .observedLower: result.observed.lower.map { $0 * scale }
            case .observedUpper: result.observed.upper.map { $0 * scale }
            case .observedTotal: result.observed.total.map { $0 * scale }
            case .expectedLower: result.expected.lower.map { $0 * scale }
            case .expectedUpper: result.expected.upper.map { $0 * scale }
            case .expectedTotal: result.expected.total.map { $0 * scale }
            }
        }
    }
}

extension NonnormalCapability.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        var measurements: [(String, Double?)] = [
            ("Наблюдения", Double(count)), ("Пропуски", Double(missing)), ("Среднее", mean)
        ]
        measurements += options.distribution.parameters.map { ($0.rawValue, distribution[$0]) }
        measurements.append((options.lowerBoundary ? "LSL (граница)" : "LSL", options.lower))
        measurements.append((options.upperBoundary ? "USL (граница)" : "USL", options.upper))
        if sixpack == nil { measurements.append(("Цель", options.target)) }
        if !options.benchmark { measurements.append(("Допуск, σ", options.tolerance)) }
        let title = options.benchmark ? "Общая пригодность" : "Общая пригодность · " + options.method.rawValue
        func row(_ label: String, _ actual: Double?, _ fitted: Double?) -> [Cell] {
            [.text(label), number(actual.map { $0 * options.multiplier }), number(fitted.map { $0 * options.multiplier })]
        }
        var tables: [MinitabProjectTable] = [
            .init(section: nil, title: options.distribution.title, headers: ["Показатель", "Значение"],
                  rows: measurements.map { [.text($0.0), number($0.1)] }),
            .init(section: nil, title: title, headers: ["Индекс", "Оценка"],
                  rows: zip(options.indexLabels, indices).map { [.text($0.0), number($0.1)] }),
            .init(section: nil, title: "Изделия вне допуска · " + options.units,
                  headers: ["Группа", "Наблюдаемые", "Ожидаемые"],
                  rows: [row("Ниже LSL", observed.lower, expected.lower),
                         row("Выше USL", observed.upper, expected.upper), row("Всего", observed.total, expected.total)])
        ]
        if let plot = sixpack?.probability ?? probability {
            let p = plot.pBound.map { "p " + $0.rawValue } ?? "p"
            tables.append(.init(section: nil, title: "Вероятностный график", headers: ["AD", p],
                                rows: [[number(plot.statistic), number(plot.pValue)]]))
        }
        return tables
    }
}
