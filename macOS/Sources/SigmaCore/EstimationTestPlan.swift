import Foundation

public enum EstimationTestPlan {
    public static let title = "План испытаний для оценки надёжности"
    public typealias Distribution = DemonstrationTestPlan.Distribution

    public enum Target: Codable, Equatable, Sendable {
        case percentile(Double)
        case reliability(time: Double)
    }

    public enum Bound: String, CaseIterable, Codable, Sendable {
        case lower, upper
        public var title: String { self == .lower ? "Нижняя граница" : "Верхняя граница" }
    }

    public struct Percentile: Codable, Equatable, Sendable {
        public let probability: Double
        public let time: Double

        public init(probability: Double, time: Double) {
            self.probability = probability
            self.time = time
        }
    }

    public struct Planning: Codable, Equatable, Sendable {
        public var location: Double?
        public var shapeOrScale: Double?
        public var knownShapeOrScale = false
        public var percentiles: [Percentile] = []

        public init() {}
    }

    public struct Group: Codable, Equatable, Sendable {
        public let value: Double
        public let fraction: Double

        public init(value: Double, fraction: Double) {
            self.value = value
            self.fraction = fraction
        }
    }

    public enum Censoring: Codable, Equatable, Sendable {
        case none
        case rightTime([Group])
        case rightFailures([Group])
        case equalTime(count: Int, last: Double)
        case equalLogTime(count: Int, first: Double, last: Double)
        case equalFailures(count: Int, total: Double)

        public var title: String {
            switch self {
            case .none: "Без цензурирования"
            case .rightTime: "По времени"
            case .rightFailures: "По доле отказов"
            case .equalTime: "Равные интервалы времени"
            case .equalLogTime: "Равные интервалы логарифма времени"
            case .equalFailures: "Равные доли отказов между инспекциями"
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var distribution: Distribution = .weibull
        public var planning = Planning()
        public var bound: Bound = .lower
        public var confidence = 0.95
        public var twoSided = false

        public init() {}
    }

    public struct Inspection: Codable, Equatable, Sendable {
        public let time: Double?
        public let cumulativeFailures: Double
    }

    public enum Unavailable: String, Codable, Equatable, Sendable {
        case noInformation, precisionOutsideSupport, sampleSizeOutOfRange

        public var title: String {
            switch self {
            case .noInformation: "Недостаточно информации для оценки"
            case .precisionOutsideSupport: "Граница вне области допустимых значений"
            case .sampleSizeOutOfRange: "Размер выборки вне диапазона расчёта"
            }
        }
    }

    public struct Row: Codable, Equatable, Sendable {
        public let precision: Double
        public let sampleSize: Int?
        public let actualConfidence: Double?
        public let unavailable: Unavailable?
    }

    public struct Scenario: Codable, Equatable, Sendable {
        public let censoring: Censoring
        public let expectedFailures: Double
        public let inspections: [Inspection]
        public let rows: [Row]
    }

    public struct Result: Codable, Equatable, Sendable {
        public let target: Target
        public let options: Options
        public let planningLocation: Double
        public let planningShapeOrScale: Double?
        public let planningEstimate: Double
        public let scenarios: [Scenario]
        public let inputColumns: [String]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: EstimationTestPlan.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputColumns,
                        metrics: [], estimationTestPlan: self)
        }

        func validate() throws {
            guard (0..<1).contains(options.confidence), options.confidence > 0,
                  planningLocation.isFinite, planningEstimate.isFinite,
                  planningShapeOrScale.map({ $0 > 0 && $0.isFinite }) ?? true,
                  !scenarios.isEmpty, scenarios.allSatisfy({ scenario in
                      (0...1).contains(scenario.expectedFailures)
                      && !scenario.rows.isEmpty && scenario.inspections.allSatisfy {
                          (0...1).contains($0.cumulativeFailures) && ($0.time?.isFinite ?? true)
                      }
                      && scenario.rows.allSatisfy {
                          $0.precision > 0 && $0.precision.isFinite
                          && ($0.sampleSize.map { (1...maximumCount).contains($0) } ?? true)
                          && ($0.actualConfidence.map { (0...1).contains($0) } ?? true)
                          && (($0.sampleSize != nil && $0.actualConfidence != nil) == ($0.unavailable == nil))
                      }
                  }) else { throw SigmaError.invalid("Повреждён план оценки надёжности.") }
        }
    }

    static let maximumCount = Int(Int32.max)
    private static let badPlanning = SigmaError.invalid("Проверьте исходные параметры и порядок процентилей.")
    private static let badCensoring = SigmaError.invalid("Проверьте значения цензурирования и доли групп.")

    // Work in standard coordinates for each of the three location-scale families.
    enum Family {
        case extreme, normal, logistic

        init(_ distribution: Distribution) {
            switch distribution {
            case .weibull, .exponential, .smallestExtreme: self = .extreme
            case .normal, .lognormal: self = .normal
            case .logistic, .loglogistic: self = .logistic
            }
        }

        func tails(_ z: Double) -> (failure: Double, survival: Double) {
            switch self {
            case .extreme:
                let hazard = exp(z)
                return (-expm1(-hazard), exp(-hazard))
            case .normal:
                return (erfc(-z / sqrt(2)) / 2, erfc(z / sqrt(2)) / 2)
            case .logistic:
                return (1 / (1 + exp(-z)), 1 / (1 + exp(z)))
            }
        }

        func quantile(failure: Double, survival: Double) -> Double {
            if failure == 0 { return -.infinity }
            if survival == 0 { return .infinity }
            switch self {
            case .extreme: return log(failure <= 0.5 ? -log1p(-failure) : -log(survival))
            case .normal:
                if failure == survival { return 0 }
                return failure < 0.5 ? Statistics.normalQuantile(failure) : -Statistics.normalQuantile(survival)
            case .logistic: return log(failure) - log(survival)
            }
        }

        func quantile(_ probability: Double) -> Double {
            quantile(failure: probability, survival: 1 - probability)
        }

        func density(_ z: Double) -> Double {
            guard z.isFinite else { return 0 }
            switch self {
            case .extreme: return exp(z - exp(z))
            case .normal: return exp(-z * z / 2) / sqrt(2 * Double.pi)
            case .logistic:
                let probability = tails(z)
                return probability.failure * probability.survival
            }
        }

        func locationScore(_ z: Double) -> Double {
            switch self {
            case .extreme: return expm1(z)
            case .normal: return z
            case .logistic: return tanh(z / 2)
            }
        }

        var integrationRange: ClosedRange<Double> {
            switch self {
            case .extreme: -70...5
            case .normal: -14...14
            case .logistic: -65...65
            }
        }
    }

    struct Model {
        let family: Family
        let logarithmic: Bool
        let location: Double
        let scale: Double
        let displayedLocation: Double
        let displayedShapeOrScale: Double?
        let known: Bool

        func standardized(_ time: Double) -> Double {
            (logarithmic ? log(time) - location : time - location) / scale
        }

        func time(at z: Double) -> Double {
            let transformed = location + scale * z
            return logarithmic ? exp(transformed) : transformed
        }
    }

    struct Information {
        var location = 0.0
        var cross = 0.0
        var scale = 0.0

        mutating func add(location a: Double, scale b: Double, mass: Double) {
            location += mass * a * a
            cross += mass * a * b
            scale += mass * b * b
        }

        mutating func merge(_ info: Information, fraction: Double) {
            location += fraction * info.location
            cross += fraction * info.cross
            scale += fraction * info.scale
        }

        func variance(at z: Double, known: Bool) -> Double? {
            guard location > 0, location.isFinite else { return nil }
            if known { return 1 / location }
            guard scale > 0, scale.isFinite, cross.isFinite else { return nil }
            // Scale the normal equations and use the Cholesky factor to avoid subtracting close variances.
            let a = sqrt(location), b = sqrt(scale)
            let correlation = cross / a / b
            let determinant = (1 - correlation) * (1 + correlation)
            guard determinant > 1e-14 else { return nil }
            let residual = z / b - correlation / a
            let result = 1 / location + residual * residual / determinant
            return result.isFinite ? result : nil
        }
    }

    public static func run(target: Target, precisions: [Double], censoring: [Censoring] = [.none],
                           options: Options = Options(), inputColumns: [String] = [],
                           cancellation: () throws -> Void = {}) throws -> Result {
        try cancellation()
        let model = try model(options)
        guard !censoring.isEmpty, !precisions.isEmpty,
              precisions.count <= WorkbookReading.maxCells / 8 / censoring.count,
              precisions.allSatisfy({ $0 > 0 && $0.isFinite }),
              (0..<1).contains(options.confidence), options.confidence > 0 else {
            throw SigmaError.invalid("Укажите положительную точность и уровень доверия между 0 и 1.")
        }
        let z: Double, estimate: Double
        switch target {
        case .percentile(let p):
            guard p > 0, p < 1 else { throw SigmaError.invalid("Процентиль должен быть между 0 и 100%.") }
            z = model.family.quantile(p)
            estimate = model.time(at: z)
        case .reliability(let time):
            guard time.isFinite, !model.logarithmic || time > 0 else { throw badPlanning }
            z = model.standardized(time)
            estimate = model.family.tails(z).survival
        }
        guard z.isFinite, estimate.isFinite else { throw Statistics.rangeError }

        var scenarios: [Scenario] = []
        for scheme in censoring {
            try cancellation()
            let (information, failed, inspections) = try information(for: scheme, model: model, cancellation: cancellation)
            let variance = information.variance(at: z, known: model.known)
            let rows = precisions.map { precision in
                row(precision: precision, variance: variance, z: z, estimate: estimate,
                    target: target, model: model, options: options)
            }
            scenarios.append(Scenario(censoring: scheme, expectedFailures: failed, inspections: inspections, rows: rows))
        }
        return Result(target: target, options: options, planningLocation: model.displayedLocation,
                      planningShapeOrScale: model.displayedShapeOrScale, planningEstimate: estimate,
                      scenarios: scenarios, inputColumns: inputColumns)
    }

    public static func rightCensoring(values: [Column], percentages: [Column], byTime: Bool) throws -> [Censoring] {
        guard !values.isEmpty, percentages.isEmpty || percentages.count == values.count else { throw badCensoring }
        return try values.enumerated().map { index, column in
            let observations = column.sampleNumbers
            guard column.kind == .numeric, !observations.isEmpty, observations.allSatisfy({ $0 != nil }) else {
                throw SigmaError.invalid("Столбец цензурирования должен содержать числовые значения без пропусков.")
            }
            let counts = observations.compactMap { $0 }
            let weights: [Double]
            if percentages.isEmpty {
                weights = Array(repeating: 1 / Double(counts.count), count: counts.count)
            } else {
                let weightColumn = percentages[index]
                weights = weightColumn.sampleNumbers.compactMap { $0.map { $0 / 100 } }
                guard weightColumn.kind == .numeric, weights.count == counts.count,
                      weights.count == weightColumn.sampleNumbers.count else { throw badCensoring }
            }
            let groups = zip(counts, weights).map { value, fraction in
                Group(value: byTime ? value : value / 100, fraction: fraction)
            }
            return byTime ? .rightTime(groups) : .rightFailures(groups)
        }
    }

    private static func model(_ options: Options) throws -> Model {
        let distribution = options.distribution, planning = options.planning, family = Family(distribution)
        let naturalScale = distribution == .weibull || distribution == .exponential
        let logarithmic = distribution.usesRatio
        let inherentScale = distribution == .exponential
        let known = inherentScale || planning.knownShapeOrScale
        guard !planning.knownShapeOrScale || planning.shapeOrScale != nil,
              !inherentScale || planning.shapeOrScale == nil,
              [planning.location, planning.shapeOrScale].compactMap({ $0 }).allSatisfy(\.isFinite),
              planning.location.map({ !naturalScale || $0 > 0 }) ?? true,
              planning.shapeOrScale.map({ $0 > 0 }) ?? true,
              planning.percentiles.allSatisfy({ 0 < $0.probability && $0.probability < 1 && $0.time.isFinite
                  && (!logarithmic || $0.time > 0) }) else { throw badPlanning }

        let count = planning.percentiles.count + (planning.location == nil ? 0 : 1) + (planning.shapeOrScale == nil ? 0 : 1)
        guard count == (inherentScale ? 1 : 2) else { throw badPlanning }
        var location = planning.location.map { naturalScale ? log($0) : $0 }
        var scale = inherentScale ? 1 : planning.shapeOrScale.map { distribution == .weibull ? 1 / $0 : $0 }
        let points = planning.percentiles.map { point in
            (z: family.quantile(point.probability), y: logarithmic ? log(point.time) : point.time)
        }
        if points.count == 2 {
            let a = points[0], b = points[1]
            let fitted = (b.y - a.y) / (b.z - a.z)
            scale = fitted
            location = a.y - fitted * a.z
        } else if let point = points.first {
            if let scale { location = point.y - scale * point.z }
            else if let location, point.z != 0 { scale = (point.y - location) / point.z }
        }
        guard let location, let scale, location.isFinite, scale.isFinite, scale > 0 else { throw badPlanning }
        let displayed = naturalScale ? exp(location) : location
        let shapeOrScale = inherentScale ? nil : distribution == .weibull ? 1 / scale : scale
        guard displayed.isFinite, !naturalScale || displayed > 0,
              shapeOrScale?.isFinite ?? true else { throw Statistics.rangeError }
        return Model(family: family, logarithmic: logarithmic, location: location, scale: scale,
                     displayedLocation: displayed, displayedShapeOrScale: shapeOrScale, known: known)
    }

    static func row(precision: Double, variance: Double?, z: Double, estimate: Double,
                            target: Target, model: Model, options: Options) -> Row {
        func unavailable(_ cause: Unavailable) -> Row {
            Row(precision: precision, sampleSize: nil, actualConfidence: nil, unavailable: cause)
        }
        guard let variance else { return unavailable(.noInformation) }
        let distance: Double, normalizedVariance: Double
        switch target {
        case .percentile:
            if model.logarithmic {
                let relative = precision / estimate
                if options.bound == .lower, relative >= 1 { return unavailable(.precisionOutsideSupport) }
                distance = options.bound == .lower ? -log1p(-relative) : log1p(relative)
            } else { distance = precision }
            normalizedVariance = variance * model.scale * model.scale
        case .reliability:
            let tails = model.family.tails(z)
            let sign = options.bound == .lower ? 1.0 : -1.0
            let failure = tails.failure + sign * precision, survival = tails.survival - sign * precision
            guard failure > 0, survival > 0 else { return unavailable(.precisionOutsideSupport) }
            distance = abs(model.family.quantile(failure: failure, survival: survival) - z)
            normalizedVariance = variance
        }
        let tail = (1 - options.confidence) / (options.twoSided ? 2 : 1)
        let critical = -Statistics.normalQuantile(tail)
        let ratio = critical * sqrt(normalizedVariance) / distance
        let required = ratio * ratio
        guard required.isFinite, distance > 0, required <= Double(maximumCount) else {
            return unavailable(.sampleSizeOutOfRange)
        }
        let n = max(1, Int(ceil(required - 8 * required.ulp)))
        let achieved = distance * sqrt(Double(n) / normalizedVariance)
        let p = erfc(achieved / sqrt(2)) / 2
        return Row(precision: precision, sampleSize: n, actualConfidence: 1 - (options.twoSided ? 2 : 1) * p, unavailable: nil)
    }

    static func information(for scheme: Censoring, model: Model,
                                    cancellation: () throws -> Void) throws -> (Information, Double, [Inspection]) {
        let family = model.family
        switch scheme {
        case .none:
            return (rightInformation(cutoff: .infinity, family: family), 1, [])
        case .rightTime(let groups), .rightFailures(let groups):
            let usesTime: Bool = if case .rightTime = scheme { true } else { false }
            let sum = groups.reduce(0) { $0 + $1.fraction }
            guard !groups.isEmpty, abs(sum - 1) <= 1e-8 else { throw badCensoring }
            var matrix = Information(), expected = 0.0
            for group in groups {
                try cancellation()
                guard (0...1).contains(group.fraction), group.value.isFinite else { throw badCensoring }
                let z: Double
                if usesTime {
                    guard group.value > 0 else { throw badCensoring }
                    z = model.standardized(group.value)
                } else {
                    guard group.value > 0, group.value <= 1 else { throw badCensoring }
                    z = family.quantile(group.value)
                }
                guard group.fraction > 0 else { continue }
                let weight = group.fraction / sum
                matrix.merge(rightInformation(cutoff: z, family: family), fraction: weight)
                expected += weight * family.tails(z).failure
            }
            return (matrix, min(1, expected), [])
        default:
            let schedule = try inspectionSchedule(scheme, model: model)
            var previous = Bucket(failure: 0, survival: 1, density: 0, weightedDensity: 0)
            var matrix = Information(), inspections: [Inspection] = []
            for z in schedule {
                try cancellation()
                let current = bucket(z, family: family)
                addInterval(from: previous, to: current, matrix: &matrix)
                let time = model.time(at: z)
                inspections.append(Inspection(time: time.isFinite ? time : nil, cumulativeFailures: current.failure))
                previous = current
            }
            let terminal = Bucket(failure: 1, survival: 0, density: 0, weightedDensity: 0)
            addInterval(from: previous, to: terminal, matrix: &matrix)
            return (matrix, previous.failure, inspections)
        }
    }

    private static func inspectionSchedule(_ scheme: Censoring, model: Model) throws -> [Double] {
        switch scheme {
        case .equalTime(let count, let last):
            guard (1...WorkbookReading.maxCells / 4).contains(count), last > 0, last.isFinite else { throw badCensoring }
            return (1...count).map { model.standardized(last * (Double($0) / Double(count))) }
        case .equalLogTime(let count, let first, let last):
            guard (2...WorkbookReading.maxCells / 4).contains(count), first > 0, last > first, last.isFinite else {
                throw badCensoring
            }
            let low = log(first), width = log(last) - low
            return (0..<count).map { model.standardized(exp(low + width * (Double($0) / Double(count - 1)))) }
        case .equalFailures(let count, let total):
            guard (1...WorkbookReading.maxCells / 4).contains(count), total > 0, total <= 1 else { throw badCensoring }
            return (1...count).map { model.family.quantile(total * (Double($0) / Double(count))) }
        default:
            throw badCensoring
        }
    }

    private struct Bucket {
        let failure: Double
        let survival: Double
        let density: Double
        let weightedDensity: Double
    }

    private static func bucket(_ z: Double, family: Family) -> Bucket {
        let tails = family.tails(z)
        let density = family.density(z)
        return Bucket(failure: tails.failure, survival: tails.survival, density: density,
                      weightedDensity: density > 0 ? z * density : 0)
    }

    private static func addInterval(from lower: Bucket, to upper: Bucket, matrix: inout Information) {
        let mass = lower.failure < 0.5 ? upper.failure - lower.failure : lower.survival - upper.survival
        guard mass > 0 else { return }
        let a = (upper.density - lower.density) / sqrt(mass)
        let b = (upper.weightedDensity - lower.weightedDensity) / sqrt(mass)
        matrix.add(location: a, scale: b, mass: 1)
    }

    private static func rightInformation(cutoff: Double, family: Family) -> Information {
        var matrix = Information()
        let range = family.integrationRange
        // Align short panels with the density and preserve a panel for unusually early censoring.
        let high = min(range.upperBound, cutoff)
        if high.isFinite {
            let low = min(range.lowerBound, high - 32)
            let panels = Int(ceil((high - low) / 5))
            for panel in 0..<panels {
                let left = low + Double(panel) * 5, right = min(high, left + 5)
                for (x, weight) in ToleranceFactors.nodes(left, right) {
                    let mass = weight * family.density(x)
                    guard mass > 0 else { continue }
                    let a = family.locationScore(x)
                    matrix.add(location: a, scale: x * a - 1, mass: mass)
                }
            }
        }
        let end = bucket(cutoff, family: family)
        if end.survival > 0, end.density > 0 {
            let denominator = sqrt(end.survival)
            matrix.add(location: end.density / denominator, scale: end.weightedDensity / denominator, mass: 1)
        }
        return matrix
    }
}

extension EstimationTestPlan.Target {
    var isReliability: Bool {
        if case .reliability = self { return true }
        return false
    }

    func planningRows(estimate: Double) -> [[Cell]] {
        switch self {
        case .percentile(let p):
            return [[.text("Процентиль, %"), .number(100 * p)], [.text("Оценка времени"), .number(estimate)]]
        case .reliability(let time):
            return [[.text("Время"), .number(time)], [.text("Надёжность, %"), .number(100 * estimate)]]
        }
    }
}

extension EstimationTestPlan.Censoring {
    func tables(section: String, inspections: [EstimationTestPlan.Inspection]) -> [MinitabProjectTable] {
        let groups: [EstimationTestPlan.Group]
        let time: Bool
        switch self {
        case .rightTime(let items): groups = items; time = true
        case .rightFailures(let items): groups = items; time = false
        default:
            guard !inspections.isEmpty else { return [] }
            return [.init(section: section, title: title, headers: ["Инспекция", "Время", "Накопленная доля отказов, %"],
                          rows: inspections.enumerated().map { index, step in
                [.number(Double(index + 1)), step.time.map(Cell.number) ?? .missing, .number(step.cumulativeFailures * 100)]
            })]
        }
        return [.init(section: section, title: title,
                      headers: ["Группа", time ? "Время" : "Доля отказов, %", "Доля изделий, %"],
                      rows: groups.enumerated().map { index, group in
            [.number(Double(index + 1)), .number(time ? group.value : group.value * 100), .number(group.fraction * 100)]
        })]
    }
}

extension EstimationTestPlan.Result {
    var exportTables: [MinitabProjectTable] {
        var settings: [[Cell]] = [
            [.text("Распределение"), .text(options.distribution.title)],
            [.text(options.distribution.parameterTitle), .number(planningLocation)],
            [.text("Целевое доверие, %"), .number(100 * options.confidence)],
            [.text("Интервал"), .text(options.twoSided ? "Двусторонний" : options.bound.title)]
        ]
        if let shape = planningShapeOrScale {
            settings.append([.text(options.distribution == .weibull ? "Форма" : "Масштаб"), .number(shape)])
            settings.append([.text("Параметр известен"), .text(options.planning.knownShapeOrScale ? "Да" : "Нет")])
        }
        settings += target.planningRows(estimate: planningEstimate)
        var tables = [MinitabProjectTable(section: nil, title: "Условия испытаний", headers: ["Показатель", "Значение"], rows: settings)]
        let percent = target.isReliability
        for (index, scenario) in scenarios.enumerated() {
            let section = "Сценарий \(index + 1)"
            let headers = [percent ? "Точность, %" : "Точность", "Объём выборки", "Достигнутое доверие, %",
                           "Ожидается отказов, %", "Примечание"]
            let rows = scenario.rows.map { row -> [Cell] in
                [.number(percent ? row.precision * 100 : row.precision), row.sampleSize.map { .number(Double($0)) } ?? .missing,
                 row.actualConfidence.map { .number(100 * $0) } ?? .missing, .number(100 * scenario.expectedFailures),
                 row.unavailable.map { .text($0.title) } ?? .missing]
            }
            tables.append(.init(section: section, title: scenario.censoring.title, headers: headers, rows: rows))
            tables += scenario.censoring.tables(section: section, inspections: scenario.inspections)
        }
        return tables
    }
}
