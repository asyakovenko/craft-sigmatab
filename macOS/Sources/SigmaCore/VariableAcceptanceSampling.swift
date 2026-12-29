import Foundation

public enum VariableAcceptanceSampling {
    public static let title = "Приёмочный контроль по количественному признаку"
    public static let decisionTitle = "Решение о приёмке партии"
    private static let maximumCount = Int(Int32.max)

    public struct Specifications: Codable, Equatable, Sendable {
        public var lower: Double?
        public var upper: Double?
        public var sigma: Double?
        public var wallis: Bool

        public init(lower: Double? = nil, upper: Double? = nil, sigma: Double? = nil, wallis: Bool = false) {
            self.lower = lower
            self.upper = upper
            self.sigma = sigma
            self.wallis = wallis
        }

        var width: Double? {
            guard let lower, let upper else { return nil }
            return upper - lower
        }

        fileprivate func accepts(_ plan: Plan, mean: Double, deviation: Double,
                                 lowerZ: Double?, upperZ: Double?, maximum: Double?) -> Bool {
            // With zero measured variation the mean must lie inside the specified limits.
            let lowerPassed = lowerZ.map { $0 >= plan.criticalDistance } ?? (lower.map { mean >= $0 } ?? true)
            let upperPassed = upperZ.map { $0 >= plan.criticalDistance } ?? (upper.map { mean <= $0 } ?? true)
            return lowerPassed && upperPassed && (maximum.map { deviation <= $0 } ?? true)
        }

        func validate() throws {
            guard lower != nil || upper != nil,
                  [lower, upper].compactMap({ $0 }).allSatisfy(\.isFinite),
                  width.map({ $0 > 0 && $0.isFinite }) ?? true,
                  sigma.map({ $0 > 0 && $0.isFinite }) ?? true else {
                throw SigmaError.invalid("Укажите одну или две упорядоченные границы допуска и положительную историческую сигму, если она известна.")
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var specifications = Specifications()
        public var unit = AcceptanceSampling.Unit.percent
        public var lotSize: Int?
        public var aql: Double?
        public var rql: Double?
        public var alpha = 0.05
        public var beta = 0.10
        public var additionalLevels: [Double] = []
        public var curves: Set<AcceptanceSampling.Curve> = [.oc]
        public var oneGraph = false
        public var acceptanceRegion = false

        public init() {}
    }

    public enum Request: Sendable {
        case create
        case compare(sampleSizes: [Int], criticalDistances: [Double])
    }

    public struct Plan: Codable, Equatable, Hashable, Sendable {
        public let sampleSize: Int
        public let criticalDistance: Double
    }

    public struct Point: Codable, Equatable, Sendable {
        public let quality: Double
        public let accepting: Double?
        public let outgoingQuality: Double?
        public let totalInspection: Double?
        public var rejecting: Double? { accepting.map { 1 - $0 } }
    }

    public struct RegionPoint: Codable, Equatable, Sendable {
        public let mean: Double
        public let deviation: Double
    }

    public struct Evaluation: Codable, Equatable, Sendable {
        public let plan: Plan
        public let maximumDeviation: Double?
        public let points: [Point]
        public let curve: [Point]
        public let maximumOutgoingQuality: Point?
        public let region: [RegionPoint]
        public let producerRisk: Double?
        public let consumerRisk: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let created: Bool
        public let evaluations: [Evaluation]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: VariableAcceptanceSampling.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [], metrics: [], variableAcceptanceSampling: self)
        }

        func validate() throws {
            try VariableAcceptanceSampling.validate(options, create: created)
            guard !evaluations.isEmpty, evaluations.allSatisfy({ evaluation in
                VariableAcceptanceSampling.valid(evaluation.plan, options)
                && evaluation.points.map(\.quality) == VariableAcceptanceSampling.levels(options)
                && evaluation.points.allSatisfy(validPoint) && evaluation.curve.allSatisfy(validPoint)
                && (evaluation.maximumOutgoingQuality.map(validPoint) ?? true)
                && (evaluation.maximumDeviation.map({ $0.isFinite && $0 > 0 }) ?? true)
                && evaluation.region.allSatisfy({ $0.mean.isFinite && $0.deviation.isFinite && $0.deviation >= 0 })
                && [evaluation.producerRisk, evaluation.consumerRisk].compactMap({ $0 }).allSatisfy({ (0...1).contains($0) })
            }) else { throw SigmaError.invalid("Повреждены результаты расчёта планов контроля.") }
        }

        private func validPoint(_ point: Point) -> Bool {
            point.quality.isFinite && point.quality >= 0
                && (point.accepting.map({ (0...1).contains($0) }) ?? true)
                && [point.outgoingQuality, point.totalInspection].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
        }
    }

    public struct Decision: Codable, Equatable, Sendable {
        public let input: String
        public let specifications: Specifications
        public let plan: Plan
        public let mean: Double
        public let deviation: Double
        public let lowerZ: Double?
        public let upperZ: Double?
        public let maximumDeviation: Double?
        public let accepted: Bool

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: VariableAcceptanceSampling.decisionTitle, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [input], metrics: [], acceptanceDecision: self)
        }

        func validate() throws {
            try specifications.validate()
            guard plan.sampleSize >= (specifications.sigma == nil ? 2 : 1), plan.sampleSize <= maximumCount,
                  plan.criticalDistance.isFinite, plan.criticalDistance > 0, mean.isFinite, deviation.isFinite, deviation >= 0,
                  specifications.sigma.map({ $0 == deviation }) ?? true,
                  (lowerZ != nil) == (specifications.lower != nil && deviation > 0),
                  (upperZ != nil) == (specifications.upper != nil && deviation > 0),
                  [lowerZ, upperZ].compactMap({ $0 }).allSatisfy(\.isFinite),
                  (maximumDeviation != nil) == (specifications.width != nil && specifications.sigma == nil
                      && (specifications.wallis || plan.sampleSize > 2)),
                  maximumDeviation.map({ $0.isFinite && $0 > 0 }) ?? true,
                  accepted == specifications.accepts(plan, mean: mean, deviation: deviation,
                                                      lowerZ: lowerZ, upperZ: upperZ, maximum: maximumDeviation) else {
                throw SigmaError.invalid("Повреждены результаты проверки партии.")
            }
        }
    }

    // Only used at a decision boundary. A common floating-point scale can
    // erase the small term that decides a tie. Each signed digit is smaller
    // than 2^28, so a product plus one digit fits in Int64, even across the
    // entire range of binary64 exponents. The highest nonzero digit sets the sign.
    private struct Exact {
        private static let base: Int64 = 1 << 28
        private var digits: [Int: Int64] = [:]
        var sign: Int64 { digits.keys.max().map { digits[$0]!.signum() } ?? 0 }

        init(_ value: Double = 0) {
            guard value != 0 else { return }
            let significand = Int64(value.significand * 0x1p52) * (value < 0 ? -1 : 1)
            let exponent = value.exponent - 52
            let shift = (exponent % 28 + 28) % 28
            let index = (exponent - shift) / 28
            add((significand % Self.base) << shift, at: index)
            add((significand / Self.base) << shift, at: index + 1)
        }

        private mutating func add(_ term: Int64, at index: Int) {
            var carry = term, i = index
            while carry != 0 {
                carry += digits[i] ?? 0
                let digit = carry % Self.base
                digits[i] = digit == 0 ? nil : digit
                carry /= Self.base
                i += 1
            }
        }

        static func += (lhs: inout Self, rhs: Self) {
            for (i, digit) in rhs.digits { lhs.add(digit, at: i) }
        }

        static func - (lhs: Self, rhs: Self) -> Self {
            var result = lhs
            for (i, digit) in rhs.digits { result.add(-digit, at: i) }
            return result
        }

        static func * (lhs: Self, rhs: Self) -> Self {
            var result = Self()
            for (i, a) in lhs.digits {
                for (j, b) in rhs.digits { result.add(a * b, at: i + j) }
            }
            return result
        }
    }

    public static func decide(_ column: Column, specifications: Specifications, criticalDistance: Double) throws -> Decision {
        try specifications.validate()
        guard column.kind == .numeric, criticalDistance.isFinite, criticalDistance > 0 else {
            throw SigmaError.invalid("Выберите числовой столбец и введите положительное критическое расстояние k.")
        }
        let values = try Statistics.observations(column.sampleNumbers)
        guard values.count >= (specifications.sigma == nil ? 2 : 1) else {
            throw SigmaError.invalid("Недостаточно измерений для проверки партии.")
        }
        let (mean, residual) = try Statistics.sampleCenter(values)
        let deviation = try specifications.sigma ?? Statistics.sampleDeviation(values, center: mean, residual: residual)
        let plan = Plan(sampleSize: values.count, criticalDistance: criticalDistance)
        let maximum = try maximumDeviation(plan, specifications)
        func distance(_ limit: Double, direction: Double) throws -> Double {
            let sum = Statistics.MeanResidual(values, mean: limit)
            let parts = sum.distance
            let signed = (parts.shift, direction * parts.high, direction * parts.low)
            let n = Double(values.count)
            var sigma = deviation, divisor = n
            if specifications.sigma == nil && deviation.isSubnormal {
                let scaled = values.map { $0 * 0x1p512 }
                let center = try Statistics.sampleCenter(scaled)
                sigma = try Statistics.sampleDeviation(scaled, center: center.mean, residual: center.residual)
                divisor *= 0x1p-512
            }
            let z = try NormalCapability.index(signed, sigma: sigma, divisor: divisor)
            let slack = max(64, n) * Double.ulpOfOne * criticalDistance
            guard abs(z - criticalDistance) <= slack else { return z }

            // D = Σ(x − limit) on the lower side. For an estimated σ compare
            // (n−1)D² against n k² (n Σx² − (Σx)²) before rounding the root.
            let count = Exact(n), k = Exact(criticalDistance)
            var total = Exact(), squares = Exact()
            for value in values {
                let x = Exact(value)
                total += x
                if specifications.sigma == nil { squares += x * x }
            }
            let bound = count * Exact(limit)
            let d = direction > 0 ? total - bound : bound - total
            let gap: Exact
            if specifications.sigma != nil {
                gap = d - count * k * Exact(deviation)
            } else {
                let dispersion = count * squares - total * total
                gap = Exact(n - 1) * d * d - count * k * k * dispersion
            }
            // Preserve the decision in the stored Z as well as in the live report.
            if gap.sign == 0 { return criticalDistance }
            return gap.sign > 0 ? max(z, criticalDistance) : min(z, criticalDistance.nextDown)
        }
        let lowerZ = deviation == 0 ? nil : try specifications.lower.map { try distance($0, direction: 1) }
        let upperZ = deviation == 0 ? nil : try specifications.upper.map { try distance($0, direction: -1) }
        guard [lowerZ, upperZ].compactMap({ $0 }).allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let accepted = specifications.accepts(plan, mean: mean, deviation: deviation,
                                               lowerZ: lowerZ, upperZ: upperZ, maximum: maximum)
        return Decision(input: column.name, specifications: specifications, plan: plan, mean: mean,
                        deviation: deviation, lowerZ: lowerZ, upperZ: upperZ, maximumDeviation: maximum,
                        accepted: accepted)
    }

    public static func run(_ request: Request, options: Options,
                           cancellation: () throws -> Void = {}) throws -> Result {
        let plans: [Plan], created: Bool
        switch request {
        case .create:
            created = true
            try validate(options, create: true)
            plans = [try create(options)]
        case .compare(let sizes, let distances):
            created = false
            try validate(options, create: false)
            guard !sizes.isEmpty, !distances.isEmpty,
                  sizes.count == 1 || distances.count == 1 || sizes.count == distances.count else {
                throw SigmaError.invalid("Задайте один размер, одно расстояние k или списки одинаковой длины.")
            }
            plans = (0..<max(sizes.count, distances.count)).map {
                Plan(sampleSize: sizes[sizes.count == 1 ? 0 : $0],
                     criticalDistance: distances[distances.count == 1 ? 0 : $0])
            }
        }
        guard plans.allSatisfy({ valid($0, options) }) else {
            throw SigmaError.invalid("Проверьте объём выборки и критическое расстояние. Выборка должна помещаться в партии.")
        }

        let specifications = options.specifications, scale = options.unit.scale
        let asQuality = levels(options)
        let start = minimumQuality(specifications)
        let end = plans.reduce(max(start, (asQuality.max() ?? 0) / scale)) { bound, plan in
            let k = plan.criticalDistance
            let deviationFactor = specifications.sigma == nil ? hypot(1, k / sqrt(2)) : 1
            let percentile = 4 * deviationFactor / sqrt(Double(plan.sampleSize)) - k
            return max(bound, normalCDF(percentile))
        }
        var evaluations: [Evaluation] = []
        for plan in plans {
            try cancellation()
            let result = try evaluate(plan, options: options, levels: asQuality, range: start...end)
            evaluations.append(result)
        }
        return Result(options: options, created: created, evaluations: evaluations)
    }

    private static func evaluate(_ plan: Plan, options: Options, levels: [Double],
                                 range: ClosedRange<Double>) throws -> Evaluation {
        let specs = options.specifications, scale = options.unit.scale
        let lot = options.lotSize.map { Double($0) }, n = Double(plan.sampleSize)
        func point(_ quality: Double) -> Point {
            let accepting = probability(quality: quality / scale, plan: plan, specifications: specs)
            var outgoing: Double?, total: Double?
            if let lot, let accepting {
                outgoing = quality * accepting * (lot - n) / lot
                total = n + (1 - accepting) * (lot - n)
            }
            return Point(quality: quality, accepting: accepting, outgoingQuality: outgoing, totalInspection: total)
        }

        let points = levels.map(point)
        let maximum = try maximumDeviation(plan, specs)
        let peak = options.lotSize.flatMap { _ in peakAOQ(range.lowerBound * scale, range.upperBound * scale, point: point) }
        var curve: [Point] = []
        if !options.curves.isEmpty {
            let width = range.upperBound - range.lowerBound
            let grid = (0...100).map { (range.lowerBound + width * Double($0) / 100) * scale }
            let peakLevel = peak.map { [$0.quality] } ?? []
            curve = Set(grid + levels + peakLevel).sorted().map(point)
        }
        let outline = options.acceptanceRegion ? try region(plan, specs, maximum: maximum) : []
        let alpha = options.aql.flatMap { quality in points.first { $0.quality == quality }?.rejecting }
        let beta = options.rql.flatMap { quality in points.first { $0.quality == quality }?.accepting }
        return Evaluation(plan: plan, maximumDeviation: maximum, points: points, curve: curve,
                          maximumOutgoingQuality: peak, region: outline, producerRisk: alpha, consumerRisk: beta)
    }

    private static func levels(_ options: Options) -> [Double] {
        [options.aql, options.rql].compactMap { $0 } + options.additionalLevels
    }

    private static func validate(_ options: Options, create: Bool) throws {
        try options.specifications.validate()
        guard levels(options).allSatisfy({ (0...options.unit.scale).contains($0) }),
              (options.aql ?? -.infinity) < (options.rql ?? .infinity),
              options.lotSize.map({ (1...maximumCount).contains($0) }) ?? true,
              options.lotSize != nil || options.curves.isDisjoint(with: [.aoq, .ati]) else {
            throw SigmaError.invalid("Проверьте уровни качества и размер партии. Для AOQ и ATI нужен размер партии.")
        }
        if create {
            guard let aql = options.aql, let rql = options.rql, aql > 0, rql < options.unit.scale,
                  options.alpha > 0, options.beta > 0, options.alpha + options.beta < 1 else {
                throw SigmaError.invalid("Задайте AQL и RQL между 0 и верхней границей шкалы и риски с суммой меньше 1.")
            }
        }
    }

    private static func valid(_ plan: Plan, _ options: Options) -> Bool {
        plan.sampleSize >= (options.specifications.sigma == nil ? 2 : 1)
            && plan.sampleSize <= (options.lotSize ?? maximumCount)
            && plan.criticalDistance.isFinite && plan.criticalDistance > 0
    }

    private static func create(_ options: Options) throws -> Plan {
        guard let aql = options.aql, let rql = options.rql else { throw Statistics.rangeError }
        let p1 = aql / options.unit.scale, p2 = rql / options.unit.scale
        let qa = -Statistics.normalQuantile(options.alpha), qb = -Statistics.normalQuantile(options.beta)
        let specifications = options.specifications
        let minimum = minimumQuality(specifications)
        guard minimum < p2 else {
            throw SigmaError.invalid("Даже при центрированном процессе ожидаемая доля несоответствий достигает RQL. Партия бракуется.")
        }
        guard minimum <= p1 else {
            throw SigmaError.invalid("Даже при центрированном процессе ожидаемая доля несоответствий выше AQL. Пересмотрите допуски или AQL.")
        }
        let z1 = -Statistics.normalQuantile(planningTail(p1, specifications: specifications))
        let z2 = -Statistics.normalQuantile(p2)
        let ratio = (qa + qb) / (z1 - z2)
        var distance = (qa * z2 + qb * z1) / (qa + qb)
        let known = specifications.sigma != nil
        let required = ceil(ratio * ratio * (known ? 1 : 1 + distance * distance / 2))
        guard required.isFinite, required <= Double(maximumCount) else { throw Statistics.rangeError }
        let n = max(known ? 1 : 2, Int(required))
        if known { distance = (z1 - qa / sqrt(Double(n)) + z2 + qb / sqrt(Double(n))) / 2 }
        return Plan(sampleSize: n, criticalDistance: distance)
    }

    private static func planningTail(_ aql: Double, specifications: Specifications) -> Double {
        guard let width = specifications.width, let sigma = specifications.sigma,
              minimumQuality(specifications) > aql / 2 else { return aql }
        let halfWidth = (width / sigma) / 2
        // The known-sigma planner brackets AQL on a grid in increments of sigma/100.
        var previous = 2 * normalCDF(-halfWidth)
        for step in 1...300 {
            let offset = Double(step) / 100
            let current = normalCDF(offset - halfWidth) + normalCDF(-offset - halfWidth)
            if current >= aql, current > previous {
                let interpolated = (Double(step - 1) + (aql - previous) / (current - previous)) / 100
                return normalCDF(interpolated - halfWidth)
            }
            previous = current
        }
        return aql
    }

    private static func normalCDF(_ x: Double) -> Double { erfc(-x / sqrt(2)) / 2 }

    private static func minimumQuality(_ specifications: Specifications) -> Double {
        guard let width = specifications.width, let sigma = specifications.sigma else { return 0 }
        return 2 * normalCDF(-(width / sigma) / 2)
    }

    // For two specifications and known sigma, invert total defectivity on one side of the midpoint.
    private static func dominantTail(_ quality: Double, specifications: Specifications) -> Double? {
        guard let width = specifications.width, let sigma = specifications.sigma else { return quality }
        let halfWidth = (width / sigma) / 2
        let minimum = 2 * normalCDF(-halfWidth)
        if quality < minimum { return nil }
        if quality == minimum { return quality / 2 }
        // If even the midpoint tail underflows, the farther limit cannot contribute.
        // Searching across the full width would lose the near limit at large width/sigma.
        if minimum == 0 || quality >= 0.5 + normalCDF(-2 * halfWidth) { return quality }
        var low = max(0, -Statistics.normalQuantile(quality)), high = halfWidth
        for _ in 0..<60 {
            let x = (low + high) / 2
            let total = normalCDF(-x) + normalCDF(x - 2 * halfWidth)
            if total > quality { low = x } else { high = x }
        }
        return normalCDF(-(low + high) / 2)
    }

    private static func probability(quality p: Double, plan: Plan, specifications: Specifications) -> Double? {
        let k = plan.criticalDistance, rootN = sqrt(Double(plan.sampleSize))
        if p >= 1 { return 0 }
        if specifications.sigma == nil {
            if p <= 0 { return 1 }
            let shift = rootN * Statistics.normalQuantile(p)
            return ToleranceFactors.normalChiMixtureCDF(count: plan.sampleSize, delta: shift)(-k)
        }
        guard let tail = dominantTail(p, specifications: specifications) else { return nil }
        if tail <= 0 { return 1 }
        let near = -Statistics.normalQuantile(tail)
        if let width = specifications.width, let sigma = specifications.sigma {
            let far = width / sigma - near
            if far + near < 2 * k { return 0 }
            return max(0, normalCDF(rootN * (far - k)) - normalCDF(rootN * (k - near)))
        }
        return normalCDF(rootN * (near - k))
    }

    private static func maximumDeviation(_ plan: Plan, _ specifications: Specifications) throws -> Double? {
        guard let width = specifications.width, specifications.sigma == nil else { return nil }
        let k = plan.criticalDistance
        if specifications.wallis {
            return width / (-2 * Statistics.normalQuantile(normalCDF(-k) / 2))
        }
        guard plan.sampleSize > 2 else { return nil }
        let n = Double(plan.sampleSize), scale = sqrt(n) / (n - 1)
        let v = max(0, (1 - k * scale) / 2), shape = (n - 2) / 2
        let p = try StudentT.regularizedBeta(v, a: shape, b: shape)
        let center = try betaQuantile(p / 2, shape: shape)
        return width * scale / (2 * (1 - 2 * center))
    }

    private static func betaQuantile(_ p: Double, shape: Double) throws -> Double {
        if p <= 0 { return 0 }
        var low = 0.0, high = 0.5
        for _ in 0..<55 {
            let x = (low + high) / 2
            if try StudentT.regularizedBeta(x, a: shape, b: shape) < p { low = x } else { high = x }
        }
        return (low + high) / 2
    }

    private static func region(_ plan: Plan, _ specifications: Specifications,
                               maximum: Double?) throws -> [RegionPoint] {
        guard let lower = specifications.lower, let upper = specifications.upper,
              let maximum, specifications.sigma == nil else { return [] }
        let width = upper - lower, k = plan.criticalDistance
        let n = Double(plan.sampleSize), scale = sqrt(n) / (n - 1), shape = (n - 2) / 2
        let cutoff = specifications.wallis ? normalCDF(-k)
            : try StudentT.regularizedBeta(max(0, (1 - k * scale) / 2), a: shape, b: shape)
        var outline = [RegionPoint(mean: lower, deviation: 0)]
        for index in 0...100 {
            let leftP = cutoff * Double(index) / 100, rightP = cutoff - leftP
            let left: Double, right: Double
            if specifications.wallis {
                guard leftP > 0, rightP > 0 else { continue }
                left = -Statistics.normalQuantile(leftP)
                right = -Statistics.normalQuantile(rightP)
            } else {
                left = (1 - 2 * (try betaQuantile(leftP, shape: shape))) / scale
                right = (1 - 2 * (try betaQuantile(rightP, shape: shape))) / scale
            }
            let fraction = left / (left + right)
            let mean = lower + width * fraction
            let deviation = min(maximum, width / (left + right), min(mean - lower, upper - mean) / k)
            outline.append(RegionPoint(mean: mean, deviation: deviation))
        }
        outline.append(RegionPoint(mean: upper, deviation: 0))
        return outline.sorted { $0.mean < $1.mean }
    }

    private static func peakAOQ(_ lower: Double, _ upper: Double, point: (Double) -> Point) -> Point? {
        var low = lower, high = upper
        for _ in 0..<65 {
            let left = low + (high - low) / 3, right = high - (high - low) / 3
            if (point(left).outgoingQuality ?? 0) < (point(right).outgoingQuality ?? 0) { low = left }
            else { high = right }
        }
        return [point(lower), point((low + high) / 2), point(upper)]
            .filter { $0.outgoingQuality != nil }.max { ($0.outgoingQuality ?? 0) < ($1.outgoingQuality ?? 0) }
    }
}

private extension VariableAcceptanceSampling.Specifications {
    var conditions: [[Cell]] {
        var rows = [[Cell]]()
        if let lower { rows.append([.text("Нижний допуск"), .number(lower)]) }
        if let upper { rows.append([.text("Верхний допуск"), .number(upper)]) }
        if let sigma { rows.append([.text("Историческая сигма"), .number(sigma)]) }
        if sigma == nil, width != nil {
            rows.append([.text("Метод Уоллиса"), .text(wallis ? "Да" : "Нет")])
        }
        return rows
    }
}

extension VariableAcceptanceSampling.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        let conditions = options.specifications.conditions + [[.text("Единица качества"), .text(options.unit.title(for: .binomial))]]
        var tables = AcceptanceSampling.Tables(conditions: conditions, lot: options.lotSize, aql: options.aql, rql: options.rql,
                                                hasMaximum: evaluations.contains { $0.maximumDeviation != nil })
        if created { tables.risks(alpha: options.alpha, beta: options.beta) }
        for item in evaluations {
            tables.plan(n: item.plan.sampleSize, criterion: item.plan.criticalDistance,
                        producer: item.producerRisk, consumer: item.consumerRisk, maximum: item.maximumDeviation,
                        aoql: item.maximumOutgoingQuality?.outgoingQuality, quality: item.maximumOutgoingQuality?.quality)
            for point in item.points {
                tables.point(quality: point.quality, accepting: point.accepting, aoq: point.outgoingQuality, ati: point.totalInspection)
            }
        }
        return tables.result(created: created, criterion: "Критическое расстояние k")
    }
}

extension VariableAcceptanceSampling.Decision: TabularReport {
    var exportTables: [MinitabProjectTable] {
        var rows = specifications.conditions
        rows.append([.text("Объём выборки"), .number(Double(plan.sampleSize))])
        rows.append([.text("Критическое расстояние k"), .number(plan.criticalDistance)])
        rows.append([.text("Среднее"), .number(mean)])
        if specifications.sigma == nil { rows.append([.text("Стандартное отклонение"), .number(deviation)]) }
        if let lowerZ { rows.append([.text("Z до нижнего допуска"), .number(lowerZ)]) }
        if let upperZ { rows.append([.text("Z до верхнего допуска"), .number(upperZ)]) }
        if let maximumDeviation { rows.append([.text("Макс. отклонение"), .number(maximumDeviation)]) }
        return [.init(section: nil, title: accepted ? "Партия принята" : "Партия отклонена",
                      headers: ["Показатель", "Значение"], rows: rows)]
    }
}
