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
            if let lower, let upper { return upper > lower && (upper - lower).isFinite }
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
        public var benchmark: Double? { expected.total.flatMap { (0 < $0 && $0 < 1) ? -Statistics.normalQuantile($0) : nil } }

        fileprivate var valid: Bool {
            sigma.isFinite && sigma > 0 && (degreesOfFreedom.map { $0.isFinite && $0 > 0 } ?? true)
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
                  histogramScale.map({ options.showGraph && $0.valid }) ?? true,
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

    public static func fit(_ columns: [Column], grouping: Grouping, options: Options, probabilityPlot: Bool = false,
                           cancellation: () throws -> Void = {}) throws -> Result {
        try cancellation()
        guard options.valid else { throw SigmaError.invalid("Проверьте спецификации, исторические параметры и настройки пригодности.") }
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
        let values = try Statistics.observations(data)
        let (estimated, residual) = try parameters == nil && lambda == nil ? originalCenter : Statistics.sampleCenter(values)
        let meanResidual = options.historicalMean == nil ? residual : 0
        let mean = options.historicalMean ?? estimated
        let n = Double(count)
        let transformedLower = options.lower.map(transform), transformedUpper = options.upper.map(transform)
        let transformedTarget = options.target.map(transform)
        guard parameters != nil || [transformedLower, transformedUpper, transformedTarget].allSatisfy({ $0?.isFinite ?? true })
        else { throw Statistics.rangeError }
        let lower = options.lowerBoundary ? nil : transformedLower
        let upper = options.upperBoundary ? nil : transformedUpper
        func model(sigma: Double, df: Double?, meanN: Double) throws -> Model {
            guard sigma > 0, sigma.isFinite else { throw SigmaError.invalid("Для расчёта пригодности требуется положительное σ.") }
            let zl = lower.map { ((mean - $0) + meanResidual) / sigma }
            let zu = upper.map { (($0 - mean) - meanResidual) / sigma }
            let expected = Performance(below: zl.map { erfc($0 / sqrt(2)) / 2 }, above: zu.map { erfc($0 / sqrt(2)) / 2 })
            let half = options.tolerance / 2
            if let parameters, lower?.isInfinite == true || upper?.isInfinite == true {
                let left = parameters.original(mean - half * sigma), center = parameters.original(mean)
                let right = parameters.original(mean + half * sigma)
                let l = lower == nil ? nil : options.lower, u = upper == nil ? nil : options.upper
                let lowerIndex = l.flatMap { finite((center - $0) / (center - left)) }
                let upperIndex = u.flatMap { finite(($0 - center) / (right - center)) }
                let width = l.flatMap { l in u.flatMap { finite(($0 - l) / (right - left)) } }
                return Model(sigma: sigma, degreesOfFreedom: df,
                             spread: width.map { Limits(estimate: $0, lower: nil, upper: nil) },
                             lower: lowerIndex, upper: upperIndex,
                             centered: [lowerIndex, upperIndex].compactMap { $0 }.min().map {
                                 Limits(estimate: $0, lower: nil, upper: nil)
                             }, expected: expected)
            }
            let left = zl.flatMap { finite($0 / half) }, right = zu.flatMap { finite($0 / half) }
            let width = lower.flatMap { l in upper.flatMap { finite(($0 - l) / sigma / options.tolerance) } }
            let centered = [left, right].compactMap { $0 }.min()
            let widthInterval = try width.map { try dispersionInterval($0, df: df, options: options) }
            let centeredInterval = centered.map { estimate -> Limits in
                let variance = 1 / (half * half * meanN) + (df.map { estimate * estimate / (2 * $0) } ?? 0)
                return meanInterval(estimate, variance: variance, options: options)
            }
            return Model(sigma: sigma, degreesOfFreedom: df, spread: widthInterval, lower: left,
                         upper: right, centered: centeredInterval, expected: expected)
        }
        let meanN = options.historicalMean == nil ? n : .infinity
        let within: Model?, overall: Model?
        let components: BetweenWithinCapability.Components?
        if options.scope == .overall {
            within = nil
            components = nil
        } else if let settings = options.betweenWithin {
            let detail = try BetweenWithinCapability.estimate(layout, transform: transform, withinMethod: method,
                                                              options: options, cancellation: cancellation)
            let estimatedBoth = options.historicalSigma == nil && settings.historicalBetween == nil
            let knownBoth = options.historicalSigma != nil && settings.historicalBetween != nil
            let df = estimatedBoth ? try BetweenWithinCapability.degreesOfFreedom(layout, transform: transform,
                                                                                 mean: estimated, residual: residual,
                                                                                 cancellation: cancellation) : nil
            within = try model(sigma: detail.combined, df: df, meanN: df != nil || knownBoth ? meanN : .nan)
            components = detail
        } else if let sigma = options.historicalSigma {
            within = try model(sigma: sigma, df: nil, meanN: meanN)
            components = nil
        } else {
            let fit = try NormalCapabilityDispersion.estimate(layout, transform: transform, method: method,
                                                              options: options, cancellation: cancellation)
            within = try model(sigma: fit.sigma, df: fit.df, meanN: meanN)
            components = nil
        }
        if options.scope == .within { overall = nil }
        else {
            let df = n - 1
            let sigma = sqrt(try Statistics.sampleVariance(values, center: estimated, residual: residual))
            overall = try model(sigma: options.overallCorrection ? sigma / Statistics.c4(degreesOfFreedom: df) : sigma,
                                df: df, meanN: meanN)
        }
        let observed = Performance(below: options.lower.map { l in Double(original.count(where: { $0 < l })) / n },
                                   above: options.upper.map { u in Double(original.count(where: { $0 > u })) / n })
        let cpm: Limits?
        let target = transformedTarget.flatMap(finite)
        if !options.usesJohnson, let target, let overall {
            let distance = [lower.map { target - $0 }, upper.map { $0 - target }].compactMap { $0 }.min()
            let rms = sqrt(values.reduce(0) { $0 + pow(($1 - target) / sqrt(n), 2) })
            guard rms.isFinite else { throw Statistics.rangeError }
            let offset = ((estimated - target) + residual) / overall.sigma
            let term = offset * offset
            let df = n * (1 + term * term / (1 + 2 * term))
            cpm = try distance.flatMap { finite($0 / rms / (options.tolerance / 2)) }.map {
                try dispersionInterval($0, df: df.isFinite ? df : nil, options: options, nonnegativeOnly: false)
            }
        } else { cpm = nil }
        let centered: Double?
        if target == nil, let lower, let upper {
            centered = upper / 2 - lower / 2
        } else {
            let aim = target ?? (options.betweenWithin == nil ? mean : estimated)
            let adjustment = target != nil ? 0 : (options.betweenWithin == nil ? meanResidual : residual)
            centered = [lower.map { (aim - $0) + adjustment }, upper.map { ($0 - aim) - adjustment }].compactMap { $0 }.min()
        }
        let corrected = within.flatMap { model in centered.flatMap { finite($0 / model.sigma / (options.tolerance / 2)) } }
        try cancellation()
        let bins = try HistogramAnalysis.automaticHistogram(data)
        let sixpack = try options.sixpack.map {
            try CapabilitySixpack.fit(layout: layout, transformed: values, transform: transform,
                                      capability: options, options: $0, cancellation: cancellation)
        }
        let probability = try probabilityPlot && options.showGraph
            ? NormalProbabilityPlot.fit(sorted: values.sorted(), medianRank: true, cancellation: cancellation) : nil
        let result = Result(options: options, inputs: columns.map(\.name), count: count,
                            missing: layout.data.count - count, subgroups: layout.groups.count(where: { !$0.isEmpty }),
                            sampleMean: originalCenter.mean, mean: mean, within: within, overall: overall,
                            observed: observed, cpm: cpm, ccpk: corrected, estimator: method, lambda: lambda, johnson: johnson,
                            components: components, sixpack: sixpack,
                            plotLower: transformedLower.flatMap(finite), plotUpper: transformedUpper.flatMap(finite),
                            plotTarget: target, bins: bins, probability: probability)
        try result.validate()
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
        let lowerTail = estimate >= 0 ? tail : 1 - tail
        let lower = estimate * sqrt(try ChiSquare.quantile(lowerTail, df: df) / df)
        let upper = options.confidence == .two ? estimate * sqrt(try ChiSquare.quantile(1 - lowerTail, df: df) / df) : nil
        return Limits(estimate: estimate, lower: lower, upper: upper)
    }

    private static func meanInterval(_ estimate: Double, variance: Double, options: Options) -> Limits {
        guard options.confidence != .none, variance.isFinite, variance > 0 else {
            return Limits(estimate: estimate, lower: nil, upper: nil)
        }
        let alpha = 1 - options.confidenceLevel
        let multiplier = -Statistics.normalQuantile(options.confidence == .two ? alpha / 2 : alpha)
        let margin = multiplier * sqrt(variance)
        return Limits(estimate: estimate, lower: finite(estimate - margin),
                      upper: options.confidence == .two ? finite(estimate + margin) : nil)
    }

    private static func finite(_ value: Double) -> Double? { value.isFinite ? value : nil }
}
