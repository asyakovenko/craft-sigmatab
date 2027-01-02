import Foundation

public enum NormalCapability {
    public static let title = "Нормальная пригодность"
    public static func isExportTable(_ table: MinitabProjectTable) -> Bool { table.section == title }

    public enum Grouping: Sendable {
        case size(Int), identifiers(Column), acrossRows
    }

    public enum Estimator: String, CaseIterable, Codable, Sendable {
        case automatic = "Авто", pooled = "POOLED", ranges = "RBAR", deviations = "SBAR"
        case averageMovingRange = "AMR", medianMovingRange = "MMR", successive = "SRMSSD"

        var usesMovingRange: Bool { self == .averageMovingRange || self == .medianMovingRange }
    }

    public enum Scope: String, CaseIterable, Codable, Sendable {
        case both = "Общая и внутригрупповая", within = "Внутригрупповая", overall = "Общая"
    }

    public enum Confidence: String, CaseIterable, Codable, Sendable {
        case none = "Без интервалов", one = "Односторонние", two = "Двусторонние"
    }

    public struct Options: Equatable, Codable, Sendable {
        public var lower: Double?
        public var upper: Double?
        public var target: Double?
        public var lowerBoundary = false
        public var upperBoundary = false
        public var historicalMean: Double?
        public var historicalSigma: Double?
        public var estimator = Estimator.automatic
        public var span = 2
        public var withinCorrection = true
        public var overallCorrection = false
        public var tolerance = 6.0
        public var scope = Scope.both
        public var naming = NonparametricCapability.Naming.sixSigma
        public var method = NonnormalCapability.Method.zScore
        public var benchmark = false
        public var percent = false
        public var confidence = Confidence.none
        public var confidenceLevel = 0.95
        public var boxCox = false
        public var lambda: Double?
        public var johnsonCriterion: Double?
        public var johnsonParameters: JohnsonTransformation.Parameters?
        public var betweenWithin: BetweenWithinCapability.Options?
        public var sixpack: CapabilitySixpack.Options?
        public var showGraph = true
        public var graphTitle: String?
        public var windowTitle: String?

        public init(lower: Double? = nil, upper: Double? = nil, target: Double? = nil) {
            self.lower = lower
            self.upper = upper
            self.target = target
        }

        public var units: String { percent ? "%" : "PPM" }
        public var multiplier: Double { percent ? 100 : 1_000_000 }
        var usesJohnson: Bool { johnsonCriterion != nil || johnsonParameters != nil }

        fileprivate var valid: Bool {
            guard lower != nil || upper != nil, !lowerBoundary || lower != nil, !upperBoundary || upper != nil,
                  [lower, upper, target, historicalMean].allSatisfy({ $0?.isFinite ?? true }),
                  historicalSigma.map({ $0.isFinite && ($0 > 0 || (betweenWithin != nil && $0 == 0)) }) ?? true,
                  tolerance > 0, tolerance.isFinite,
                  confidenceLevel > 0, confidenceLevel < 1, (2...100).contains(span),
                  (!boxCox && !usesJohnson) || (historicalMean == nil && historicalSigma == nil),
                  !usesJohnson || (!boxCox && scope == .overall && estimator == .automatic),
                  johnsonCriterion.map({ $0 > 0 && $0 < 1 && johnsonParameters == nil }) ?? true,
                  johnsonParameters?.valid ?? true,
                  lambda.map({ boxCox && (-5...5).contains($0) }) ?? true else { return false }
            if let betweenWithin {
                guard betweenWithin.valid, !usesJohnson, !boxCox || betweenWithin.historicalBetween == nil,
                      [Estimator.automatic, .pooled, .ranges, .deviations].contains(estimator) else { return false }
            }
            if let sixpack {
                guard sixpack.valid, showGraph, scope == (usesJohnson ? .overall : .both),
                      betweenWithin == nil || (sixpack.breakout == nil && sixpack.dispersion == nil) else { return false }
            }
            if let lower, let upper { return upper > lower }
            return true
        }
    }

    public struct Limits: Codable, Equatable, Sendable {
        public let estimate: Double
        public let lower: Double?
        public let upper: Double?

        fileprivate var valid: Bool {
            estimate.isFinite && (lower?.isFinite ?? true) && (upper?.isFinite ?? true)
                && (lower ?? -.infinity) <= (upper ?? .infinity)
        }
    }

    public struct Performance: Codable, Equatable, Sendable {
        public let below: Double?
        public let above: Double?

        public var total: Double? {
            guard below != nil || above != nil else { return nil }
            return min(1, (below ?? 0) + (above ?? 0))
        }

        fileprivate var valid: Bool { [below, above].compactMap { $0 }.allSatisfy { (0...1).contains($0) } }
    }

    public struct Model: Codable, Equatable, Sendable {
        public let sigma: Double
        public let degreesOfFreedom: Double?
        public let spread: Limits?
        public let lower: Double?
        public let upper: Double?
        public let centered: Limits?
        public let expected: Performance
        // Older projects have only the rounded tail probabilities.
        fileprivate let tailBenchmark: Double?
        public var benchmark: Double? {
            tailBenchmark ?? expected.total.flatMap { (0 < $0 && $0 < 1) ? -Statistics.normalQuantile($0) : nil }
        }

        fileprivate var valid: Bool {
            if let tailBenchmark {
                guard tailBenchmark.isFinite, let total = expected.total,
                      abs(erfc(tailBenchmark / sqrt(2)) / 2 - total) <= max(1e-12 * total, 64 * Double.leastNonzeroMagnitude) else { return false }
            }
            return sigma.isFinite && sigma > 0 && (degreesOfFreedom.map { $0.isFinite && $0 > 0 } ?? true)
                && [spread, centered].compactMap { $0 }.allSatisfy(\.valid)
                && [lower, upper].allSatisfy({ $0?.isFinite ?? true }) && expected.valid
        }
    }

    public enum Output: String, CaseIterable, Sendable {
        case name = "NAME", lower = "LSL", upper = "USL", target = "STARGET", mean = "MEAN", count = "N"
        case withinSigma = "SDT", overallSigma = "SDO", cp = "CP", cpLow = "CPLC", cpHigh = "CPUC"
        case cpl = "CPL", cpu = "CPU", cpk = "CPK", cpkLow = "CPKL", cpkHigh = "CPKU", ccpk = "CCPK"
        case pp = "PP", ppLow = "PPLC", ppHigh = "PPUC"
        case ppl = "PPL", ppu = "PPU", ppk = "PPK", ppkLow = "PPKL", ppkHigh = "PPKU"
        case cpm = "CPM", cpmLow = "LCPM", cpmHigh = "UCPM"
        case obsLower = "PPML", obsUpper = "PPMU", obsTotal = "PPMT"
        case withinLower = "EPLW", withinUpper = "EPUW", withinTotal = "EPTW"
        case overallLower = "EPLO", overallUpper = "EPUO", overallTotal = "EPTO"
        case lambda = "SLAMBDA", plotLower = "TLSL", plotUpper = "TUSL", plotTarget = "TTARGET"
        case plotMean = "TMEA", plotWithin = "TSDT", plotOverall = "TSDO"
        case betweenSigma = "SDB", subgroupSigma = "SDW", plotBetweenSigma = "TSDB", plotSubgroupSigma = "TSDW"

        public var betweenWithinOnly: Bool {
            [.betweenSigma, .subgroupSigma, .plotBetweenSigma, .plotSubgroupSigma].contains(self)
        }

        public func column(for results: [Result]) -> Column {
            if self == .name {
                return Column(id: "", name: "Измерения", kind: .text,
                              values: results.map { .text($0.inputs.joined(separator: " · ")) })
            }
            return Column(id: "", name: rawValue, kind: .numeric, values: results.map { result in
                value(in: result).map(Cell.number) ?? .missing
            })
        }

        private func value(in result: Result) -> Double? {
            let w = result.within, o = result.overall
            let factor = result.options.multiplier, width = result.options.tolerance / 2
            let benchmark = result.options.benchmark
            return switch self {
            case .name: nil
            case .lower: result.options.lower
            case .upper: result.options.upper
            case .target: result.options.target
            case .mean: result.sampleMean
            case .count: Double(result.count)
            case .withinSigma: w?.sigma
            case .overallSigma: o?.sigma
            case .betweenSigma: result.components?.between
            case .subgroupSigma: result.components?.within
            case .plotBetweenSigma: result.isTransformed ? result.components?.between : nil
            case .plotSubgroupSigma: result.isTransformed ? result.components?.within : nil
            case .cp: benchmark ? w?.benchmark : w?.spread?.estimate
            case .cpLow: benchmark ? nil : w?.spread?.lower
            case .cpHigh: benchmark ? nil : w?.spread?.upper
            case .cpl: w?.lower.map { benchmark ? finite($0 * width) : $0 } ?? nil
            case .cpu: w?.upper.map { benchmark ? finite($0 * width) : $0 } ?? nil
            case .cpk: w?.centered?.estimate
            case .cpkLow: w?.centered?.lower
            case .cpkHigh: w?.centered?.upper
            case .ccpk: result.ccpk
            case .pp: benchmark ? o?.benchmark : o?.spread?.estimate
            case .ppLow: benchmark ? nil : o?.spread?.lower
            case .ppHigh: benchmark ? nil : o?.spread?.upper
            case .ppl: o?.lower.map { benchmark ? finite($0 * width) : $0 } ?? nil
            case .ppu: o?.upper.map { benchmark ? finite($0 * width) : $0 } ?? nil
            case .ppk: o?.centered?.estimate
            case .ppkLow: o?.centered?.lower
            case .ppkHigh: o?.centered?.upper
            case .cpm: result.cpm?.estimate
            case .cpmLow: result.cpm?.lower
            case .cpmHigh: result.cpm?.upper
            case .obsLower: result.observed.below.map { $0 * factor }
            case .obsUpper: result.observed.above.map { $0 * factor }
            case .obsTotal: result.observed.total.map { $0 * factor }
            case .withinLower: w?.expected.below.map { $0 * factor }
            case .withinUpper: w?.expected.above.map { $0 * factor }
            case .withinTotal: w?.expected.total.map { $0 * factor }
            case .overallLower: o?.expected.below.map { $0 * factor }
            case .overallUpper: o?.expected.above.map { $0 * factor }
            case .overallTotal: o?.expected.total.map { $0 * factor }
            case .lambda: result.lambda
            case .plotLower: result.isTransformed ? result.plotLower : nil
            case .plotUpper: result.isTransformed ? result.plotUpper : nil
            case .plotTarget: result.isTransformed ? result.plotTarget : nil
            case .plotMean: result.isTransformed ? result.mean : nil
            case .plotWithin: result.isTransformed ? w?.sigma : nil
            case .plotOverall: result.isTransformed ? o?.sigma : nil
            }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let count: Int
        public let missing: Int
        public let subgroups: Int
        public let sampleMean: Double
        public let mean: Double
        public let within: Model?
        public let overall: Model?
        public let observed: Performance
        public let cpm: Limits?
        public let ccpk: Double?
        public let estimator: Estimator
        public let lambda: Double?
        public let johnson: JohnsonTransformation.Selection?
        public let components: BetweenWithinCapability.Components?
        public let sixpack: CapabilitySixpack.Diagnostics?
        public let plotLower: Double?
        public let plotUpper: Double?
        public let plotTarget: Double?
        public let bins: [HistogramBin]
        public var probability: NormalProbabilityPlot?
        public internal(set) var histogramScale: CapabilityHistogramScale?

        public var johnsonParameters: JohnsonTransformation.Parameters? { johnson?.parameters ?? options.johnsonParameters }
        fileprivate var isTransformed: Bool { lambda != nil || johnsonParameters != nil }
        public var analysisTitle: String {
            if sixpack != nil { return options.betweenWithin == nil ? CapabilitySixpack.normalTitle : CapabilitySixpack.betweenWithinTitle }
            return options.betweenWithin == nil ? NormalCapability.title : BetweenWithinCapability.title
        }

        public func labels(within: Bool) -> [String] {
            if within {
                if options.benchmark {
                    let prefix = options.naming == .sixSigma ? "Z" : options.betweenWithin == nil ? "Zw" : "Zbw"
                    return ["Bench", "LSL", "USL"].map { "\(prefix).\($0)" }
                }
                if options.betweenWithin != nil, options.naming != .sixSigma { return ["Cbw", "CbwL", "CbwU", "Cbwk"] }
                return options.naming == .sixSigma ? ["Cp", "CPL", "CPU", "Cpk"] : ["Cw", "CwL", "CwU", "Cwk"]
            }
            var labels = NonnormalCapability.Options()
            labels.naming = options.naming
            labels.method = options.method
            labels.benchmark = options.benchmark
            return labels.indexLabels
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: options.windowTitle ?? analysisTitle, worksheet: sheet.name,
                        worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: inputs, metrics: [], normalCapability: self)
        }

        var exportTables: [MinitabProjectTable] {
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            func table(_ title: String, _ headers: [String], _ rows: [[Cell]]) -> MinitabProjectTable {
                .init(section: NormalCapability.title, title: title, headers: headers, rows: rows)
            }
            let measurements: [(String, Double?)] = [
                ("N", Double(count)), ("Подгруппы", Double(subgroups)), ("Пропуски", Double(missing)),
                ("Среднее выборки", sampleMean), ("Среднее модели", mean), ("LSL", options.lower), ("USL", options.upper),
                ("Цель", options.target), ("Внутригрупповое σ", within?.sigma), ("Общее σ", overall?.sigma)
            ]
            var tables = [table("Данные процесса", ["Показатель", "Значение"],
                                measurements.map { [.text($0.0), number($0.1)] })]
            for (model, isWithin) in [(within, true), (overall, false)] {
                guard let model else { continue }
                let names = labels(within: isWithin)
                let estimates: [Double?]
                if options.benchmark {
                    let width = options.tolerance / 2
                    estimates = [model.benchmark, model.lower.map { $0 * width }, model.upper.map { $0 * width }]
                } else {
                    estimates = [model.spread?.estimate, model.lower, model.upper, model.centered?.estimate]
                }
                var rows = zip(names, estimates).map { [Cell.text($0), number($1)] }
                if !isWithin, !options.benchmark, let cpm { rows.append([.text("Cpm"), .number(cpm.estimate)]) }
                let withinTitle = options.betweenWithin == nil ? "Внутригрупповая пригодность" : "Между и внутри подгрупп"
                tables.append(table(isWithin ? withinTitle : "Общая пригодность", ["Индекс", "Оценка"], rows))
            }
            var performanceHeaders = ["Доля вне допуска", "Наблюдаемая"]
            var rates = [observed]
            if let within {
                performanceHeaders.append("Ожидаемая внутригрупповая")
                rates.append(within.expected)
            }
            if let overall {
                performanceHeaders.append("Ожидаемая общая")
                rates.append(overall.expected)
            }
            let ratesByLimit: [(String, KeyPath<Performance, Double?>)] =
                [("Ниже LSL", \.below), ("Выше USL", \.above), ("Всего", \.total)]
            tables.append(table("Изделия вне допуска · " + options.units, performanceHeaders,
                                ratesByLimit.map { label, key in
                [.text(label)] + rates.map { number($0[keyPath: key].map { $0 * options.multiplier }) }
            }))
            return tables
        }

        func validate() throws {
            guard options.valid, !inputs.isEmpty, (1...WorkbookReading.maxCells).contains(count),
                  (0...(WorkbookReading.maxCells - count)).contains(missing), (1...count).contains(subgroups),
                  [mean, sampleMean].allSatisfy(\.isFinite), (lambda != nil) == options.boxCox,
                  johnson.map({ $0.valid && $0.test.pValue > (options.johnsonCriterion ?? 1) }) ?? true,
                  (components != nil) == (options.betweenWithin != nil && within != nil),
                  components.map({ $0.valid && $0.combined == within?.sigma && ($0.groupsUsedBetween ?? 0) <= subgroups }) ?? true,
                  probability.map({ options.showGraph && $0.valid && $0.points.allSatisfy { $0.id < count } }) ?? true,
                  histogramScale.map({ options.showGraph && $0.ordered }) ?? true,
                  (sixpack != nil) == (options.sixpack != nil),
                  sixpack?.valid(subgroups: subgroups, observations: count, betweenWithin: options.betweenWithin != nil,
                                 breakout: options.sixpack?.breakout) ?? true,
                  [lambda, plotLower, plotUpper, plotTarget, ccpk].allSatisfy({ $0?.isFinite ?? true }),
                  (within != nil) == (options.scope != .overall), (overall != nil) == (options.scope != .within),
                  (within?.valid ?? true), (overall?.valid ?? true), (cpm?.valid ?? true), observed.valid,
                  (1...1_000).contains(bins.count), bins.allSatisfy({
                      $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper && (0...count).contains($0.count)
                  }), zip(bins, bins.dropFirst()).allSatisfy({ $0.upper == $1.lower }),
                  bins.reduce(0, { $0 + $1.count }) == count else {
                throw SigmaError.invalid("Повреждён отчёт о нормальной пригодности.")
            }
        }
    }

    private static func transformedWidth(_ a: Double, _ b: Double, lower: Double, upper: Double,
                                         lambda: Double?, parameters: JohnsonTransformation.Parameters?) -> Distance {
        let raw = distance(upper, lower)
        // Preserve narrow intervals even when transformed endpoints round to the same value.
        let d = b - a
        let width: Double
        if let lambda {
            guard lambda != 1 else { return raw }
            let ratio = d / a < 1 ? log1p(d / a) : log(b) - log(a)
            if lambda != 0, abs(lambda * ratio) > 0.5 { return raw }
            width = lambda == 0 ? ratio : max(abs(lower), abs(upper)) * -expm1(-abs(lambda) * ratio)
        } else if let p = parameters {
            let x = a - p.epsilon, y = b - p.epsilon
            switch p.family {
            case .lognormal: width = p.eta * log1p(d / x)
            case .bounded:
                let end = p.epsilon + (p.lambda ?? 0)
                width = p.eta * (log1p(d / x) + log1p(d / (end - b)))
            case .unbounded:
                let scale = p.lambda ?? 1
                let ratio = (d / 2) / (hypot(x, scale) / 2 + hypot(y, scale) / 2)
                guard ratio < 0.5 else { return raw }
                width = p.eta * (2 * atanh(ratio))
            }
        } else { return raw }
        if width > 0, width.isFinite { return (0, width, 0) }
        return raw
    }

    // The test uses unrounded distances. DCAPA still displays and stores x^λ,
    // including the decreasing positive scale for negative powers.
    static func probabilitySample(_ sorted: [Double], lambda: Double? = nil,
                                  johnson: JohnsonTransformation.Parameters? = nil) throws -> (values: [Double], origin: Double) {
        guard !sorted.isEmpty else { throw Statistics.rangeError }
        let middle = sorted.count / 2
        let anchor = sorted[middle]
        var values = sorted.map { x in
            johnson?.transformed(x) ?? lambda.map { TimeSeriesBoxCox.transforms(x, lambda: $0) } ?? x
        }
        guard values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let center = values[middle]
        var origin = 0.0
        if lambda != 1 && (sorted.allSatisfy { abs($0 - anchor) < 0.125 * abs(anchor) } ||
                           values.allSatisfy { abs($0 - center) < 0.125 * abs(center) }) {
            origin = center
            for i in sorted.indices {
                let lo = min(i, middle), hi = max(i, middle)
                let delta = transformedWidth(sorted[lo], sorted[hi], lower: min(values[i], center),
                                             upper: max(values[i], center), lambda: lambda, parameters: johnson)
                values[i] = i < middle ? -delta.high : delta.high
            }
        }
        if let lambda, lambda < 0 { return (values.reversed().map(-), -origin) }
        return (values, origin)
    }

    public static func fit(_ columns: [Column], grouping: Grouping, options: Options, probabilityPlot: Bool = false,
                           cancellation: () throws -> Void = {}) throws -> Result {
        try cancellation()
        guard options.valid else {
            if let lower = options.lower, let upper = options.upper, lower >= upper {
                throw Statistics.specificationOrderError
            }
            throw SigmaError.invalid("Проверьте спецификации, исторические параметры и настройки пригодности.")
        }
        let layout = try NormalCapabilityDispersion.layout(columns, grouping: grouping)
        let original = try Statistics.observations(layout.data)
        let originalCenter = try Statistics.sampleCenter(original)
        let count = original.count
        let method = options.estimator == .automatic
            ? (layout.individuals && options.betweenWithin == nil ? .averageMovingRange : .pooled) : options.estimator
        var lambda: Double?
        if options.boxCox {
            guard original.allSatisfy({ $0 > 0 }), [options.lower, options.upper, options.target].allSatisfy({ $0.map { $0 > 0 } ?? true })
            else { throw SigmaError.invalid("Для Бокса — Кокса нужны положительные измерения, пределы и цель.") }
            lambda = try options.lambda ?? NormalCapabilityDispersion.boxCox(layout, method: method, options: options, cancellation: cancellation)
        }
        var johnson: JohnsonTransformation.Selection?
        if let criterion = options.johnsonCriterion {
            let search = try JohnsonTransformation.search(original.sorted(), criterion: criterion, cancellation: cancellation)
            guard search.best != nil || search.original.pValue >= criterion else {
                throw SigmaError.invalid("Преобразование Джонсона не достигло заданного порога p.")
            }
            johnson = search.best
        }
        let parameters = johnson?.parameters ?? options.johnsonParameters
        func transform(_ x: Double) -> Double {
            if let parameters { return parameters.transformed(x) }
            return lambda.map { TimeSeriesBoxCox.transforms(x, lambda: $0) } ?? x
        }
        let data = layout.data.map { $0.map(transform) }
        let plotted = try Statistics.observations(data)
        // Keep the displayed coordinates. For closely spaced data, estimate dispersion
        // and distances from a common origin before the transform loses low bits.
        let anchor = originalCenter.mean
        let center = transform(anchor)
        let close = original.allSatisfy { abs($0 - anchor) < 0.125 * abs(anchor) }
        // A binary logarithm retains exact octave distances. All indices
        // are dimensionless. Convert reported locations and scales back to ln.
        let binaryLog = lambda == 0 && !close
        let unit = binaryLog ? log(2.0) : 1.0
        let logOrigin: Double
        if binaryLog {
            let location = try Statistics.center(plotted)
            let nearest = plotted.indices.min { abs(plotted[$0] - location) < abs(plotted[$1] - location) }
            logOrigin = original[nearest ?? 0]
        } else { logOrigin = 1 }
        func logDifference(_ x: Double, _ y: Double) -> Double {
            if binaryLog {
                let exponent = x.exponent - y.exponent
                if x.significand == y.significand { return Double(exponent) }
                if abs(exponent) > 1 { return Double(exponent) + log2(x.significand / y.significand) }
            }
            return TwoSampleEquivalence.Sample.logRatio(x, y) / unit
        }
        // Subgroups and moving windows can be narrow even when the whole sample is wide.
        func transformedDifference(_ x: Double, _ y: Double) -> Double {
            if lambda == 0 { return logDifference(x, y) * unit }
            if x == y { return 0 }
            let a = min(x, y), b = max(x, y)
            let width = transformedWidth(a, b, lower: transform(a), upper: transform(b), lambda: lambda, parameters: parameters)
            guard width.shift == 0 else { return transform(x) - transform(y) }
            return x < y ? -width.high : width.high
        }
        let chartDifference: ((Double, Double) -> Double)? =
            parameters != nil || (lambda != nil && lambda != 1) ? transformedDifference : nil
        let difference: ((Double, Double) -> Double)? = binaryLog ? logDifference : chartDifference
        let offset = !binaryLog && (parameters != nil || (lambda != nil && lambda != 1)) && center.isFinite &&
            (close || plotted.allSatisfy { abs($0 - center) < 0.125 * abs(center) })
        func measured(_ x: Double) -> Double {
            if binaryLog { return logDifference(x, logOrigin) }
            let y = transform(x)
            guard offset, y.isFinite else { return y }
            return x < anchor ? -transformedWidth(x, anchor, lower: y, upper: center, lambda: lambda, parameters: parameters).high
                              : transformedWidth(anchor, x, lower: center, upper: y, lambda: lambda, parameters: parameters).high
        }
        let values = offset || binaryLog ? original.map(measured) : plotted
        let adjusted = offset ? transformedCenter(original, anchor: anchor, center: center,
                                                  power: lambda, johnson: parameters) : nil
        let (estimated, residual) = try parameters == nil && lambda == nil ? originalCenter
            : adjusted ?? Statistics.sampleCenter(values)
        let meanResidual = options.historicalMean == nil ? residual : 0
        let mean = options.historicalMean ?? estimated
        let n = Double(count)
        let transformedLower = options.lower.map(transform), transformedUpper = options.upper.map(transform)
        let transformedTarget = options.target.map(transform)
        guard parameters != nil || [transformedLower, transformedUpper, transformedTarget].allSatisfy({ $0?.isFinite ?? true })
        else { throw Statistics.rangeError }
        let displayedMean = offset ? center + mean : (binaryLog ? log(logOrigin) + mean * unit : mean)
        let lower = options.lowerBoundary ? nil : options.lower.map(measured)
        let upper = options.upperBoundary ? nil : options.upper.map(measured)
        let span: Distance? = try {
            guard lower != nil, upper != nil, let l = transformedLower, let u = transformedUpper, l.isFinite, u.isFinite,
                  let a = options.lower, let b = options.upper else { return nil }
            if binaryLog { return (0, logDifference(b, a), 0) }
            let width = transformedWidth(a, b, lower: l, upper: u, lambda: lambda, parameters: parameters)
            guard width.high > 0 else { throw Statistics.rangeError }
            return width
        }()
        func model(sigma: Double, df: Double?, meanN: Double, samples: [[Double]]? = nil,
                   corrected: Bool = false, estimator: Estimator = .pooled) throws -> Model {
            guard sigma > 0, sigma.isFinite else { throw SigmaError.invalid("Для расчёта пригодности требуется положительное σ.") }
            func z(_ a: Double, _ b: Double, _ correction: Double) -> Double {
                // A Johnson limit outside its domain deliberately maps to infinity.
                guard a.isFinite, b.isFinite else { return a - b }
                let parts = distance(a, b, correction)
                return (try? index(parts, sigma: sigma, divisor: 1)) ?? (parts.high < 0 ? -.infinity : .infinity)
            }
            let zl = lower.map { z(mean, $0, meanResidual) }
            let zu = upper.map { z($0, mean, -meanResidual) }
            let expected = Performance(below: zl.map { erfc($0 / sqrt(2)) / 2 }, above: zu.map { erfc($0 / sqrt(2)) / 2 })
            let stableZ = tailBenchmark(zl, zu, total: expected.total, span: span, sigma: sigma)
            let half = options.tolerance / 2
            if let parameters, lower?.isInfinite == true || upper?.isInfinite == true {
                let left = parameters.original(displayedMean - half * sigma), center = parameters.original(displayedMean)
                let right = parameters.original(displayedMean + half * sigma)
                let l = lower == nil ? nil : options.lower, u = upper == nil ? nil : options.upper
                let lowerIndex = l.flatMap { finite((center - $0) / (center - left)) }
                let upperIndex = u.flatMap { finite(($0 - center) / (right - center)) }
                let width = l.flatMap { l in u.flatMap { finite(($0 - l) / (right - left)) } }
                return Model(sigma: sigma, degreesOfFreedom: df,
                             spread: width.map { Limits(estimate: $0, lower: nil, upper: nil) },
                             lower: lowerIndex, upper: upperIndex,
                             centered: [lowerIndex, upperIndex].compactMap { $0 }.min().map {
                                 Limits(estimate: $0, lower: nil, upper: nil)
                             }, expected: expected, tailBenchmark: stableZ)
            }
            let groups = lambda == nil && parameters == nil ? samples : nil
            var scale = IndexScale(sigma: sigma, corrected: corrected, estimator: estimator)
            func estimate(_ gap: Distance, divisor: Double) throws -> Double {
                try scale.index(gap, divisor: divisor, groups: groups, cancellation: cancellation)
            }
            let left = try lower.map { try estimate(distance(mean, $0, meanResidual), divisor: half) }
            let right = try upper.map { try estimate(distance($0, mean, -meanResidual), divisor: half) }
            let width = try span.map { try estimate($0, divisor: options.tolerance) }
            let centered = [left, right].compactMap { $0 }.min()
            let widthInterval = try width.map { try dispersionInterval($0, df: df, options: options) }
            let centeredInterval = centered.map { estimate -> Limits in
                let standardError = hypot(1 / sqrt(meanN) / half, df.map { estimate / sqrt(2 * $0) } ?? 0)
                return meanInterval(estimate, standardError: standardError, options: options)
            }
            return Model(sigma: sigma, degreesOfFreedom: df, spread: widthInterval, lower: left,
                         upper: right, centered: centeredInterval, expected: expected, tailBenchmark: stableZ)
        }
        let subgroupSamples = [.pooled, .ranges, .deviations].contains(method)
            && options.betweenWithin == nil && options.historicalSigma == nil
            && lambda == nil && parameters == nil ? layout.groups : nil
        let meanN = options.historicalMean == nil ? n : .infinity
        let within: Model?, overall: Model?
        let components: BetweenWithinCapability.Components?
        if options.scope == .overall {
            within = nil
            components = nil
        } else if let settings = options.betweenWithin {
            let detail = try BetweenWithinCapability.estimate(layout, transform: measured, withinMethod: method,
                                                              options: options, difference: difference, cancellation: cancellation)
            let estimatedBoth = options.historicalSigma == nil && settings.historicalBetween == nil
            let knownBoth = options.historicalSigma != nil && settings.historicalBetween != nil
            let df = estimatedBoth ? try BetweenWithinCapability.degreesOfFreedom(layout, transform: measured,
                                                                                 mean: estimated, residual: residual,
                                                                                 cancellation: cancellation) : nil
            within = try model(sigma: detail.combined, df: df, meanN: df != nil || knownBoth ? meanN : .nan)
            components = binaryLog ? .init(within: detail.within * unit, between: detail.between * unit,
                                            commonSize: detail.commonSize, groupsUsedBetween: detail.groupsUsedBetween) : detail
        } else if let sigma = options.historicalSigma {
            within = try model(sigma: sigma, df: nil, meanN: meanN)
            components = nil
        } else {
            let fit = try NormalCapabilityDispersion.estimate(layout, transform: measured, method: method,
                                                              options: options, difference: difference, cancellation: cancellation)
            within = try model(sigma: fit.sigma, df: fit.df, meanN: meanN,
                               samples: subgroupSamples, corrected: options.withinCorrection, estimator: method)
            components = nil
        }
        if options.scope == .within { overall = nil }
        else {
            let df = n - 1
            let sigma = try Statistics.sampleDeviation(values, center: estimated, residual: residual)
            overall = try model(sigma: options.overallCorrection ? sigma / Statistics.c4(degreesOfFreedom: df) : sigma,
                                df: df, meanN: meanN, samples: [values], corrected: options.overallCorrection)
        }
        let observed = Performance(below: options.lower.map { l in Double(original.count(where: { $0 < l })) / n },
                                   above: options.upper.map { u in Double(original.count(where: { $0 > u })) / n })
        let cpm: Limits?
        let target = options.target.map(measured).flatMap(finite)
        if !options.usesJohnson, let target, let overall {
            let nearest = [lower.map { distance(target, $0) }, upper.map { distance($0, target) }]
                .compactMap { $0 }.min(by: <)
            let rms = NormalCapabilityDispersion.rootMeanSquare(values, around: target)
            guard rms.isFinite, rms > 0 else { throw Statistics.rangeError }
            let offset = ((estimated - target) + residual) / overall.sigma
            let term = offset * offset
            let adjustment = term < 1 ? term * term / (1 + 2 * term) : term / (2 + 1 / term)
            let df = n * (1 + adjustment)
            cpm = try nearest.map { try index($0, sigma: rms, divisor: options.tolerance / 2) }.map {
                try dispersionInterval($0, df: df, options: options, nonnegativeOnly: false)
            }
        } else { cpm = nil }
        let corrected = try within.flatMap { model -> Double? in
            if target == nil, span != nil { return model.spread?.estimate }
            let aim = target ?? (options.betweenWithin == nil ? mean : estimated)
            let adjustment = target != nil ? 0 : (options.betweenWithin == nil ? meanResidual : residual)
            let nearest = [lower.map { distance(aim, $0, adjustment) }, upper.map { distance($0, aim, -adjustment) }]
                .compactMap { $0 }.min(by: <)
            if target == nil && subgroupSamples != nil { return model.centered?.estimate }
            var scale = IndexScale(sigma: model.sigma, corrected: options.withinCorrection, estimator: method)
            return try nearest.map {
                try scale.index($0, divisor: options.tolerance / 2, groups: subgroupSamples, cancellation: cancellation)
            }
        }
        try cancellation()
        let bins = try HistogramAnalysis.automaticHistogram(data)
        // Keep close readings relative until after chart rules and the normality test.
        // The separate binary-log path measures in octaves, not in displayed ln units.
        let chartValues = offset ? values : plotted
        let sixpack = try options.sixpack.map {
            try CapabilitySixpack.fit(layout: layout, transformed: chartValues, transform: offset ? measured : transform,
                                      display: offset ? (center, transform) : nil, difference: chartDifference,
                                      capability: options, options: $0, cancellation: cancellation)
        }
        let probability = try probabilityPlot && options.showGraph
            ? NormalProbabilityPlot.fit(sorted: chartValues.sorted(), medianRank: true, displayOrigin: offset ? center : 0,
                                        cancellation: cancellation) : nil
        func reported(_ model: Model?, combined: Double? = nil) -> Model? {
            guard binaryLog, let m = model else { return model }
            return Model(sigma: combined ?? m.sigma * unit, degreesOfFreedom: m.degreesOfFreedom, spread: m.spread,
                         lower: m.lower, upper: m.upper, centered: m.centered, expected: m.expected,
                         tailBenchmark: m.tailBenchmark)
        }
        let result = Result(options: options, inputs: columns.map(\.name), count: count,
                            missing: layout.data.count - count, subgroups: layout.groups.count(where: { !$0.isEmpty }),
                            sampleMean: originalCenter.mean, mean: displayedMean, within: reported(within, combined: components?.combined), overall: reported(overall),
                            observed: observed, cpm: cpm, ccpk: corrected, estimator: method, lambda: lambda, johnson: johnson,
                            components: components, sixpack: sixpack,
                            plotLower: transformedLower.flatMap(finite), plotUpper: transformedUpper.flatMap(finite),
                            plotTarget: transformedTarget.flatMap(finite), bins: bins, probability: probability)
        try result.validate()
        return result
    }

    // Mean of transformed offsets about a. For very close measurements the
    // linear terms may cancel, so sum each power before applying its coefficient.
    private static func transformedCenter(_ data: [Double], anchor a: Double, center: Double,
                                          power: Double?, johnson: JohnsonTransformation.Parameters?)
        -> (Double, Double)? {
        let scale, factor: Double
        var coefficients = [1.0]
        if power == 2 {
            // (a+d)² - a² = 2ad + d². A binary scale preserves exact cancellation.
            scale = a.binade
            factor = scale * scale
            coefficients = [2 * a.significand, 1]
        } else if let power {
            scale = a
            factor = power == 0 ? 1 : abs(center) * abs(power)
            for k in 1...6 {
                coefficients.append(coefficients[k-1] * (power - Double(k)) / Double(k+1))
            }
        } else if let p = johnson {
            let x = a - p.epsilon
            factor = p.eta
            if p.family == .unbounded {
                // Integrate (1 + 2wt + t²)^(-1/2) using the Legendre recurrence.
                scale = hypot(x, p.lambda ?? 1)
                let w = x / scale
                var previous = 0.0, current = 1.0
                for i in 1...6 {
                    let k = Double(i)
                    (previous, current) = (current, (-(2*k-1)*w*current - (k-1)*previous)/k)
                    coefficients.append(current / (k+1))
                }
            } else {
                // log(1 + d/x), minus log(1 - d/y) for the bounded family.
                let y = p.family == .bounded ? p.epsilon + (p.lambda ?? 0) - a : Double.infinity
                scale = min(x, y)
                coefficients = []
                var left = -1.0, right = 1.0
                for k in 1...7 {
                    left *= -scale/x
                    right *= scale/y
                    coefficients.append((left + right) / Double(k))
                }
            }
        } else { return nil }
        guard scale > 0, scale.isFinite, factor.isNormal,
              data.allSatisfy({ abs($0 - a) <= 1e-5 * scale }) else { return nil }

        // Divide by a power of two before averaging. A half-ulp displacement
        // can be too small to represent in the original measurement units.
        let unit = scale.binade
        var moments = Array(repeating: Statistics.Expansion(), count: coefficients.count)
        for x in data {
            let t = (x - a) / unit
            var term = 1.0
            for i in coefficients.indices {
                if coefficients[i] != 0 { moments[i].addProduct(term, t) }
                term *= t
            }
        }
        var sum = Statistics.Expansion()
        var normalization = 1.0
        for i in coefficients.indices {
            normalization *= unit / scale
            let weight = coefficients[i] * normalization
            for part in moments[i].parts { sum.addProduct(part, weight) }
        }
        let mean = (sum.parts.reduce(0, +) / Double(data.count)) * factor
        guard mean.isFinite else { return nil }
        return (mean, 0)
    }

    // Z.Bench = Φ⁻¹(P(in spec)). Use the nearer endpoint directly for a single limit.
    // With two limits only replace the ordinary quantile if a tail loses precision.
    private static func tailBenchmark(_ left: Double?, _ right: Double?, total: Double?,
                                      span: Distance?, sigma: Double) -> Double? {
        guard let left, let right, let total else { return (left ?? right).flatMap(finite) }
        let near = min(left, right), far = max(left, right)
        guard near.isFinite else { return nil }
        if !far.isFinite { return near }
        if abs(total - 0.5) < 1e-5 {
            // Invert the centered area without first adding a small tail to 1/2.
            // Next term is 7 t^5 / 120 and |t| < 2.51e-5 here.
            let t = sqrt(Double.pi / 2) * (erf(near / sqrt(2)) - erfc(far / sqrt(2)))
            return t + t * t * t / 6
        }
        let outside = total < Double.leastNormalMagnitude
        guard outside || total > 0.99 else { return nil }
        let logArea: Double
        if outside {
            let first = Statistics.logNormalCDF(-near)
            logArea = first + log1p(exp(Statistics.logNormalCDF(-far) - first))
        } else {
            // Difference of two CDFs. For very narrow intervals integrate the
            // density about the midpoint through the quadratic term.
            guard let span else { return nil }
            let width = span.high / sigma * (span.shift == 0 ? 1 : 4)
            if width * max(1, abs(near)) < 0.001 {
                let mid = width / 2 - near
                let logWidth = log(span.high) - log(sigma) + Double(abs(span.shift)) * log(2.0)
                let delta = mid * width
                logArea = logWidth - mid * mid / 2 - log(2 * Double.pi) / 2
                    + log1p((delta * delta - width * width) / 24)
            } else {
                let first = Statistics.logNormalCDF(near)
                // The two standardized endpoints can each lose more than the interval width.
                let opposite = near < 0 && width.isFinite ? near - width : -far
                logArea = first + log(-expm1(Statistics.logNormalCDF(opposite) - first))
            }
        }
        guard logArea.isFinite else { return near }
        if !outside, logArea >= log(Double.leastNormalMagnitude) { return Statistics.normalQuantile(exp(logArea)) }
        let distance = Statistics.normalTailDistance(logArea: logArea)
        return outside ? distance : -distance
    }

    // Keep the low part of a limit difference, including any correction to the mean.
    // A signed shift orders overflowing differences outside the finite range,
    // so the nearest specification can still be selected by tuple comparison.
    typealias Distance = (shift: Int, high: Double, low: Double)

    static func distance(_ a: Double, _ b: Double, _ correction: Double = 0) -> Distance {
        let (high, low) = Statistics.sumParts([a, -b, correction])
        let (value, tail) = Statistics.sumParts([high, low])
        if value.isFinite { return (0, value, tail) }
        let (scaled, remainder) = Statistics.sumParts([a / 4, -b / 4, correction / 4])
        let (part, extra) = Statistics.sumParts([scaled, remainder])
        return (part < 0 ? -2 : 2, part, extra)
    }

    // Share an unrounded estimate across both specification limits and their width.
    struct IndexScale {
        let sigma: Double
        let corrected: Bool
        var estimator: Estimator = .pooled
        private(set) var refined: Decimal?

        mutating func index(_ parts: Distance, divisor: Double, groups: (some Sequence<[Double]>)?,
                            cancellation: () throws -> Void = {}) throws -> Double {
            let estimate = try NormalCapability.index(parts, sigma: sigma, divisor: divisor)
            // Around a specification threshold keep the unrounded root through
            // the final division. The guard changes the precision, never the limit.
            guard let groups, min(abs(estimate - 1), abs(estimate - 1.33)) <= 1e-8 else { return estimate }
            if refined == nil, estimator == .ranges || estimator == .deviations {
                refined = try NormalCapabilityDispersion.refinedSpread(groups, scale: sigma.binade, method: estimator,
                                                                       corrected: corrected, cancellation: cancellation)
            }
            if refined == nil {
                var total = Decimal(0), df = 0
                for group in groups where group.count > 1 {
                    df += group.count - 1
                    total += try EqualVariances.sumOfSquares(group, scale: sigma.binade, cancellation: cancellation)
                }
                guard df > 0 else { throw Statistics.subgroupError }
                let variance = total / Decimal(df) / (corrected ? Statistics.c4Squared(df) : 1)
                var root = EqualVariances.decimal(sigma.significand)
                for _ in 0..<2 { root = (root + variance / root) / 2 }
                refined = root
            }
            guard let refined, !refined.isNaN, refined > 0 else { throw Statistics.rangeError }
            let shift = parts.high.exponent + abs(parts.shift) - sigma.exponent - divisor.exponent
            let distance = EqualVariances.decimal(parts.high.significand)
                + EqualVariances.decimal(parts.low / parts.high.binade)
            let ratio = EqualVariances.scaled(distance, by: shift) / refined / EqualVariances.decimal(divisor.significand)
            guard let value = Double(ratio.description), value.isFinite else { throw Statistics.rangeError }
            return value
        }
    }

    // Normalize before multiplying so an intermediate product cannot overflow.
    // Keep its low part when dividing: (0.03 / 0.01) / 3 rounds to 1 instead of 1.nextDown.
    static func index(_ parts: Distance, sigma: Double, divisor: Double) throws -> Double {
        let (shift, distance, tail) = parts
        guard distance.isFinite, sigma.isFinite, sigma > 0, divisor.isFinite, divisor > 0 else {
            throw Statistics.rangeError
        }
        if distance == 0 { return distance }
        let denominator = sigma.significand * divisor.significand
        let low = (-denominator).addingProduct(sigma.significand, divisor.significand)
        let quotient = distance.significand / denominator
        let correction = tail / distance.binade
        let remainder = distance.significand.addingProduct(-quotient, denominator) - quotient * low + correction
        let exponent = distance.exponent + abs(shift) - sigma.exponent - divisor.exponent
        let rounded = quotient + remainder / denominator
        if exponent + rounded.exponent < Double.leastNormalMagnitude.exponent {
            // A second rounding to the subnormal grid can land on a false midpoint.
            let units = Double(sign: .plus, exponent: exponent - Double.leastNonzeroMagnitude.exponent,
                               significand: rounded)
            let residual = distance.significand.addingProduct(-rounded, denominator) - rounded * low + correction
            let halfway = units - units.rounded(.down) == 0.5
            let rule: FloatingPointRoundingRule = halfway && residual != 0
                ? (residual < 0 ? .down : .up) : .toNearestOrEven
            let magnitude = units.rounded(rule) * Double.leastNonzeroMagnitude
            return distance.sign == .minus ? -magnitude : magnitude
        }
        let result = Double(sign: distance.sign, exponent: exponent, significand: rounded)
        guard result.isFinite else { throw Statistics.rangeError }
        return result
    }

    private static func dispersionInterval(
        _ estimate: Double, df: Double?, options: Options, nonnegativeOnly: Bool = true
    ) throws -> Limits {
        guard options.confidence != .none, let df, df > 0, !nonnegativeOnly || estimate >= 0 else {
            return Limits(estimate: estimate, lower: nil, upper: nil)
        }
        let alpha = 1 - options.confidenceLevel
        let tail = options.confidence == .two ? alpha / 2 : alpha
        // For an unrepresentably large Cpm df, both quantile ratios round to 1.
        if df == .infinity {
            return Limits(estimate: estimate, lower: estimate, upper: options.confidence == .two ? estimate : nil)
        }
        let lower = estimate * sqrt(try ChiSquare.quantile(tail, df: df, upperTail: estimate < 0) / df)
        let upper = options.confidence == .two
            ? estimate * sqrt(try ChiSquare.quantile(tail, df: df, upperTail: estimate >= 0) / df) : nil
        return Limits(estimate: estimate, lower: lower, upper: upper)
    }

    private static func meanInterval(_ estimate: Double, standardError: Double, options: Options) -> Limits {
        guard options.confidence != .none, standardError.isFinite, standardError > 0 else {
            return Limits(estimate: estimate, lower: nil, upper: nil)
        }
        let alpha = 1 - options.confidenceLevel
        let multiplier = -Statistics.normalQuantile(options.confidence == .two ? alpha / 2 : alpha)
        let margin = multiplier * standardError
        return Limits(estimate: estimate, lower: finite(estimate - margin),
                      upper: options.confidence == .two ? finite(estimate + margin) : nil)
    }

    private static func finite(_ value: Double) -> Double? { value.isFinite ? value : nil }
}
