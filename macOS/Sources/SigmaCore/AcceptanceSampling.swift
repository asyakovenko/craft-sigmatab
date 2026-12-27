import Foundation

public enum AcceptanceSampling {
    public static let title = "Приёмочный контроль по альтернативному признаку"
    private static let maximumCount = Int(Int32.max)

    public enum Model: String, Codable, CaseIterable, Sendable {
        case binomial, hypergeometric, poisson

        public var title: String {
            switch self {
            case .binomial: "Биномиальное"
            case .hypergeometric: "Гипергеометрическое"
            case .poisson: "Пуассона"
            }
        }
    }

    public enum Unit: String, Codable, CaseIterable, Sendable {
        case proportion = "PROPORTION", percent = "PERCENT", ppm = "PPM"

        public var scale: Double {
            switch self {
            case .proportion: 1
            case .percent: 100
            case .ppm: 1_000_000
            }
        }

        public func title(for model: Model) -> String {
            switch (self, model) {
            case (.proportion, .poisson): "Дефектов на изделие"
            case (.percent, .poisson): "Дефектов на 100 изделий"
            case (.ppm, .poisson): "Дефектов на миллион изделий"
            case (.proportion, _): "Доля несоответствующих"
            case (.percent, _): "% несоответствующих"
            case (.ppm, _): "Несоответствующих на миллион"
            }
        }
    }

    public enum Curve: String, Codable, CaseIterable, Sendable {
        case oc = "GOC", aoq = "GAOQ", ati = "GATI"

        public var title: String {
            switch self {
            case .oc: "Операционная характеристика (OC)"
            case .aoq: "Среднее выходное качество (AOQ)"
            case .ati: "Средний объём контроля (ATI)"
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var model: Model = .binomial
        public var unit: Unit = .percent
        public var lotSize: Int?
        // Quality levels are in the selected unit. Risks are probabilities.
        public var aql: Double?
        public var rql: Double?
        public var alpha = 0.05
        public var beta = 0.10
        public var upperAlpha: Double?
        public var upperBeta: Double?
        public var additionalLevels: [Double] = []
        public var curves: Set<Curve> = [.oc]
        public var oneGraph = false

        public init() {}
    }

    public enum Request: Sendable {
        case create
        case compare(sampleSizes: [Int], acceptanceNumbers: [Int])
    }

    public struct Plan: Codable, Equatable, Hashable, Sendable {
        public let sampleSize: Int
        public let acceptanceNumber: Int
    }

    public struct Point: Codable, Equatable, Sendable {
        public let quality: Double
        public let accepting: Double
        public let outgoingQuality: Double?
        public let totalInspection: Double?

        public var rejecting: Double { 1 - accepting }
    }

    public struct Evaluation: Codable, Equatable, Sendable {
        public let plan: Plan
        public let points: [Point]
        public let curve: [Point]
        public let maximumOutgoingQuality: Point?
        public let producerRisk: Double?
        public let consumerRisk: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let created: Bool
        public let evaluations: [Evaluation]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: AcceptanceSampling.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [], metrics: [], acceptanceSampling: self)
        }

        func validate() throws {
            try AcceptanceSampling.validate(options, create: created)
            let levels = AcceptanceSampling.levels(options)
            guard !evaluations.isEmpty, evaluations.allSatisfy({ evaluation in
                AcceptanceSampling.validPlan(evaluation.plan, options)
                && evaluation.points.map(\.quality) == levels
                && evaluation.points.allSatisfy(validPoint)
                && evaluation.curve.allSatisfy(validPoint)
                && (evaluation.maximumOutgoingQuality.map(validPoint) ?? true)
                && [evaluation.producerRisk, evaluation.consumerRisk].compactMap { $0 }.allSatisfy { (0...1).contains($0) }
            }) else { throw SigmaError.invalid("Повреждены результаты приёмочного контроля.") }
        }

        private func validPoint(_ point: Point) -> Bool {
            point.quality.isFinite && point.quality >= 0 && (0...1).contains(point.accepting)
                && [point.outgoingQuality, point.totalInspection].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
        }
    }

    public static func run(_ request: Request, options: Options = Options(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let created: Bool
        let plans: [Plan]
        switch request {
        case .create:
            created = true
            try validate(options, create: true)
            plans = try createPlans(options, cancellation: cancellation)
        case .compare(let sizes, let counts):
            created = false
            try validate(options, create: false)
            guard !sizes.isEmpty, !counts.isEmpty, sizes.count == 1 || counts.count == 1 || sizes.count == counts.count else {
                throw SigmaError.invalid("Задайте один размер выборки, одно приёмочное число или пары одинаковой длины.")
            }
            plans = (0..<max(sizes.count, counts.count)).map {
                Plan(sampleSize: sizes[sizes.count == 1 ? 0 : $0], acceptanceNumber: counts[counts.count == 1 ? 0 : $0])
            }
        }
        guard plans.allSatisfy({ validPlan($0, options) }) else {
            throw SigmaError.invalid("Проверьте размеры выборок и приёмочные числа. Выборка должна помещаться в партии.")
        }
        let evaluatedLevels = levels(options)
        let qualityScale = options.unit.scale
        // Use one horizontal scale across all compared plans.
        let curveEnd = plans.reduce(max(0, evaluatedLevels.max() ?? 0) / qualityScale) { maximum, plan in
            let c = Double(plan.acceptanceNumber), n = Double(plan.sampleSize)
            return max(maximum, (c + 8 * sqrt(c + 1) + 8) / n * 1.15)
        }
        let maximumQuality = options.model == .poisson ? curveEnd : min(1, curveEnd)
        let evaluations = try plans.map { plan in
            try cancellation()
            func point(_ quality: Double) throws -> Point {
                let pa = try acceptance(plan, quality: quality / qualityScale, options)
                let n = Double(plan.sampleSize), lot = options.lotSize.map(Double.init)
                return Point(quality: quality, accepting: pa,
                             outgoingQuality: lot.map { quality * pa * (($0 - n) / $0) },
                             totalInspection: lot.map { n + ($0 - n) * (1 - pa) })
            }
            let points = try evaluatedLevels.map(point)
            let peak = try options.lotSize.map { _ in
                try maximumAOQ(plan, options, point: point)
            }
            var curve: [Point] = []
            if !options.curves.isEmpty {
                let grid = (0...100).map { maximumQuality * qualityScale * Double($0) / 100 }
                let peakLevel = peak.map { [$0.quality] } ?? []
                let knots = Set(grid + evaluatedLevels + peakLevel)
                curve = try knots.sorted().map(point)
            }
            return Evaluation(plan: plan, points: points, curve: curve, maximumOutgoingQuality: peak,
                              producerRisk: options.aql.flatMap { level in points.first { $0.quality == level }?.rejecting },
                              consumerRisk: options.rql.flatMap { level in points.first { $0.quality == level }?.accepting })
        }
        return Result(options: options, created: created, evaluations: evaluations)
    }

    private static func levels(_ options: Options) -> [Double] {
        [options.aql, options.rql].compactMap { $0 } + options.additionalLevels
    }

    private static func validate(_ options: Options, create: Bool) throws {
        let limit = (options.model == .poisson ? Double(maximumCount) : 1) * options.unit.scale
        guard levels(options).allSatisfy({ (0...limit).contains($0) }),
              (options.aql ?? -.infinity) < (options.rql ?? .infinity),
              options.lotSize.map({ (1...maximumCount).contains($0) }) ?? true,
              options.lotSize != nil || (options.model != .hypergeometric && options.curves.isDisjoint(with: [.aoq, .ati]))
        else { throw SigmaError.invalid("Проверьте уровни качества и размер партии. Для AOQ, ATI и гипергеометрической модели нужен размер партии.") }

        if create {
            guard options.aql != nil, options.rql != nil else {
                throw SigmaError.invalid("Для расчёта плана задайте AQL и RQL.")
            }
            let upperAlpha = options.upperAlpha ?? options.alpha
            let upperBeta = options.upperBeta ?? options.beta
            guard [options.alpha, options.beta, upperAlpha, upperBeta].allSatisfy({ $0 > 0 && $0 < 1 }),
                  options.alpha <= upperAlpha, options.beta <= upperBeta else {
                throw SigmaError.invalid("Риски должны быть между 0 и 1. Верхний предел не может быть меньше исходного риска.")
            }
        }
    }

    private static func validPlan(_ plan: Plan, _ options: Options) -> Bool {
        (1...(options.lotSize ?? maximumCount)).contains(plan.sampleSize)
            && (0...maximumCount).contains(plan.acceptanceNumber)
            && (options.model == .poisson || plan.acceptanceNumber <= plan.sampleSize)
    }

    private static func createPlans(_ options: Options, cancellation: () throws -> Void) throws -> [Plan] {
        guard let aql = options.aql.map({ $0 / options.unit.scale }),
              let rql = options.rql.map({ $0 / options.unit.scale }) else {
            throw SigmaError.invalid("Для расчёта плана задайте AQL и RQL.")
        }
        let limit = options.lotSize ?? maximumCount
        func passes(_ n: Int, _ c: Int, quality: Double) throws -> Double {
            try acceptance(Plan(sampleSize: n, acceptanceNumber: c), quality: quality, options)
        }
        func solve(alpha: Double, beta: Double) throws -> Plan? {
            var c = 0, n = 1
            while c <= maximumCount {
                try cancellation()
                var high = n
                while try passes(high, c, quality: rql) > beta {
                    if high == limit { return nil }
                    high = min(limit, high * 2)
                }
                n = try firstInteger(n, high) { try passes($0, c, quality: rql) <= beta }
                if try passes(n, c, quality: aql) >= 1 - alpha {
                    return Plan(sampleSize: n, acceptanceNumber: c)
                }
                // At larger sample sizes the same or a smaller threshold cannot recover producer risk.
                let threshold = options.model == .poisson ? maximumCount : n
                guard c < threshold, try passes(n, threshold, quality: aql) >= 1 - alpha else { return nil }
                c = try firstInteger(c + 1, threshold) { try passes(n, $0, quality: aql) >= 1 - alpha }
            }
            return nil
        }

        let alpha = options.upperAlpha ?? options.alpha
        let beta = options.upperBeta ?? options.beta
        guard let loosest = try solve(alpha: alpha, beta: beta) else {
            throw SigmaError.invalid("При заданных уровнях качества, рисках и размере партии подходящего плана нет.")
        }
        guard alpha != options.alpha || beta != options.beta,
              let strict = try solve(alpha: options.alpha, beta: options.beta) else { return [loosest] }
        let counts = min(loosest.acceptanceNumber, strict.acceptanceNumber)...max(loosest.acceptanceNumber, strict.acceptanceNumber)
        var alternatives: [Plan] = []
        for n in loosest.sampleSize...strict.sampleSize {
            try cancellation()
            let minimum = try firstInteger(counts.lowerBound, counts.upperBound + 1) {
                try $0 > counts.upperBound || passes(n, $0, quality: aql) >= 1 - alpha
            }
            let firstTooLarge = try firstInteger(minimum, counts.upperBound + 1) {
                try $0 > counts.upperBound || passes(n, $0, quality: rql) > beta
            }
            for c in minimum..<firstTooLarge {
                alternatives.append(Plan(sampleSize: n, acceptanceNumber: c))
            }
        }
        return alternatives
    }

    private static func firstInteger(_ lower: Int, _ upper: Int, passes: (Int) throws -> Bool) rethrows -> Int {
        var lo = lower, hi = upper
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if try passes(mid) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    private static func acceptance(_ plan: Plan, quality p: Double, _ options: Options) throws -> Double {
        let n = plan.sampleSize, c = plan.acceptanceNumber
        switch options.model {
        case .binomial:
            if c >= n || p <= 0 { return 1 }
            if p >= 1 { return 0 }
            if c == 0 { return exp(Double(n) * log1p(-p)) }
            if p <= Double(c + 1) / Double(n + 1) {
                return 1 - (try ToleranceFactors.betaProbability(p, a: c + 1, b: n - c))
            }
            return try ToleranceFactors.betaProbability(1 - p, a: n - c, b: c + 1)
        case .poisson:
            let mean = Double(n) * p
            if c == 0 { return exp(-mean) }
            return try ChiSquare.gammaTails(mean, shape: Double(c) + 1).upper
        case .hypergeometric:
            guard let lot = options.lotSize else { throw Statistics.rangeError }
            // A fractional implied defect count is linearly interpolated between adjacent lots.
            let defects = Double(lot) * p
            let k = Int(defects)
            let lower = hypergeometricProbability(n: n, c: c, population: lot, defects: k)
            let fraction = defects - Double(k)
            if fraction == 0 { return lower }
            let upper = hypergeometricProbability(n: n, c: c, population: lot, defects: k + 1)
            return lower + (upper - lower) * fraction
        }
    }

    static func hypergeometricProbability(n: Int, c: Int, population: Int, defects: Int, exact: Bool = false) -> Double {
        let low = max(0, n - (population - defects)), high = min(n, defects)
        if c < low { return 0 }
        if c > high { return exact ? 0 : 1 }
        if c == high && !exact { return 1 }
        let mode = min(high, max(low, Int(((Double(n) + 1) / (Double(population) + 2)) * (Double(defects) + 1))))
        func included(_ k: Int) -> Bool { exact ? k == c : k <= c }
        // Sum from the mode in both directions using relative probabilities, avoiding factorials.
        var sum = 1.0, accepted = included(mode) ? 1.0 : 0.0
        var k = mode, weight = 1.0
        while k > low {
            weight *= Double(k) * Double(population - defects - n + k)
                / (Double(defects - k + 1) * Double(n - k + 1))
            k -= 1
            sum += weight
            if included(k) { accepted += weight }
            if weight == 0 { break }
        }
        k = mode
        weight = 1
        while k < high {
            weight *= Double(defects - k) * Double(n - k)
                / (Double(k + 1) * Double(population - defects - n + k + 1))
            k += 1
            sum += weight
            if included(k) { accepted += weight }
            if weight == 0 { break }
        }
        return accepted / sum
    }

    private static func maximumAOQ(_ plan: Plan, _ options: Options,
                                   point: (Double) throws -> Point) throws -> Point {
        let c = Double(plan.acceptanceNumber), n = Double(plan.sampleSize)
        let scale = options.unit.scale
        var low = 0.0
        var high = options.model == .poisson ? (c + 8 * sqrt(c + 1) + 8) / n : min(1, (c + 8 * sqrt(c + 1) + 8) / n)
        let ratio = (sqrt(5.0) - 1) / 2
        if options.lotSize == plan.sampleSize { return try point(0) }
        var x = high - ratio * (high - low), y = low + ratio * (high - low)
        var left = try point(x * scale), right = try point(y * scale)
        for _ in 0..<72 {
            if (left.outgoingQuality ?? 0) < (right.outgoingQuality ?? 0) {
                (low, x, left) = (x, y, right)
                y = low + ratio * (high - low)
                right = try point(y * scale)
            } else {
                (high, y, right) = (y, x, left)
                x = high - ratio * (high - low)
                left = try point(x * scale)
            }
        }
        let peak = try point((low + high) / 2 * scale)
        let end = try point(scale)
        if options.model != .poisson, (end.outgoingQuality ?? 0) > (peak.outgoingQuality ?? 0) { return end }
        return peak
    }
}

extension AcceptanceSampling {
    struct Tables {
        var conditions: [[Cell]]
        let hasLot: Bool
        let hasMaximum: Bool
        private var plans = [[Cell]]()
        private var points = [[Cell]]()

        init(conditions: [[Cell]], lot: Int?, aql: Double?, rql: Double?, hasMaximum: Bool = false) {
            self.conditions = conditions
            self.hasMaximum = hasMaximum
            hasLot = lot != nil
            if let lot { self.conditions.append([.text("Объём партии"), .number(Double(lot))]) }
            if let aql { self.conditions.append([.text("AQL"), .number(aql)]) }
            if let rql { self.conditions.append([.text("RQL"), .number(rql)]) }
        }

        private func percent(_ value: Double?) -> Cell { value.map { .number($0 * 100) } ?? .missing }

        mutating func risks(alpha: Double, beta: Double, upperAlpha: Double? = nil, upperBeta: Double? = nil) {
            conditions.append([.text("Заданный риск поставщика, %"), percent(alpha)])
            conditions.append([.text("Заданный риск потребителя, %"), percent(beta)])
            if let upperAlpha { conditions.append([.text("Верхний предел риска поставщика, %"), percent(upperAlpha)]) }
            if let upperBeta { conditions.append([.text("Верхний предел риска потребителя, %"), percent(upperBeta)]) }
        }

        mutating func plan(n: Int, criterion: Double, producer: Double?, consumer: Double?,
                           maximum: Double? = nil, aoql: Double?, quality: Double?) {
            var row: [Cell] = [.number(Double(plans.count + 1)), .number(Double(n)), .number(criterion),
                               percent(producer), percent(consumer)]
            if hasMaximum { row.append(maximum.map(Cell.number) ?? .missing) }
            if hasLot { row += [aoql.map(Cell.number) ?? .missing, quality.map(Cell.number) ?? .missing] }
            plans.append(row)
        }

        mutating func point(quality: Double, accepting: Double?, aoq: Double?, ati: Double?) {
            var row: [Cell] = [.number(Double(plans.count)), .number(quality), percent(accepting), percent(accepting.map { 1 - $0 })]
            if hasLot { row += [aoq.map(Cell.number) ?? .missing, ati.map(Cell.number) ?? .missing] }
            points.append(row)
        }

        func result(created: Bool, criterion: String) -> [MinitabProjectTable] {
            var headers = ["План", "Объём выборки", criterion, "Риск поставщика, %", "Риск потребителя, %"]
            if hasMaximum { headers.append("Макс. отклонение") }
            if hasLot { headers += ["AOQL", "Входное качество при AOQL"] }
            var tables = [
                MinitabProjectTable(section: nil, title: "Условия контроля", headers: ["Показатель", "Значение"], rows: conditions),
                MinitabProjectTable(section: nil, title: created ? "Рассчитанный план" : "Сравнение планов",
                                     headers: headers, rows: plans)
            ]
            if !points.isEmpty {
                let columns = ["План", "Входное качество", "Приёмка, %", "Отклонение, %"] + (hasLot ? ["AOQ", "ATI"] : [])
                tables.append(.init(section: nil, title: "Вероятности приёмки и отклонения", headers: columns, rows: points))
            }
            return tables
        }
    }
}

extension AcceptanceSampling.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        let conditions: [[Cell]] = [
            [.text("Распределение"), .text(options.model.title)],
            [.text("Единица качества"), .text(options.unit.title(for: options.model))]
        ]
        var tables = AcceptanceSampling.Tables(conditions: conditions, lot: options.lotSize, aql: options.aql, rql: options.rql)
        if created {
            tables.risks(alpha: options.alpha, beta: options.beta, upperAlpha: options.upperAlpha, upperBeta: options.upperBeta)
        }
        for item in evaluations {
            tables.plan(n: item.plan.sampleSize, criterion: Double(item.plan.acceptanceNumber),
                        producer: item.producerRisk, consumer: item.consumerRisk,
                        aoql: item.maximumOutgoingQuality?.outgoingQuality, quality: item.maximumOutgoingQuality?.quality)
            for point in item.points {
                tables.point(quality: point.quality, accepting: point.accepting, aoq: point.outgoingQuality, ati: point.totalInspection)
            }
        }
        return tables.result(created: created, criterion: "Приёмочное число")
    }
}
