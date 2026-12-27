import Foundation

public enum AcceleratedTestPlan {
    public static let title = "План ускоренных испытаний"
    public typealias Distribution = EstimationTestPlan.Distribution
    public typealias Target = EstimationTestPlan.Target
    public typealias Bound = EstimationTestPlan.Bound
    public typealias Censoring = EstimationTestPlan.Censoring

    public enum Relationship: String, CaseIterable, Codable, Sendable {
        case arrhenius = "ARRHENIUS", power = "LOGE", linear = "LINEAR", inverseTemperature = "INVTEMP"

        public var title: String {
            switch self {
            case .arrhenius: "Аррениус"
            case .power: "Степенная"
            case .linear: "Линейная"
            case .inverseTemperature: "Обратная температура"
            }
        }

        func transform(_ stress: Double) throws -> Double {
            let result: Double
            switch self {
            case .arrhenius: result = stress > -273.15 ? 11605 / (273.15 + stress) : .nan
            case .power: result = log(stress)
            case .linear: result = stress
            case .inverseTemperature: result = stress > 0 ? 1 / stress : .nan
            }
            guard result.isFinite else { throw SigmaError.invalid("Недопустимый уровень нагрузки для выбранной зависимости.") }
            return result
        }
    }

    public struct Point: Codable, Equatable, Sendable {
        public let probability: Double
        public let time: Double
        public let stress: Double

        public init(probability: Double, time: Double, stress: Double) {
            self.probability = probability
            self.time = time
            self.stress = stress
        }
    }

    public struct Planning: Codable, Equatable, Sendable {
        public var intercept: Double?
        public var slope: Double?
        public var shapeOrScale: Double?
        public var knownShapeOrScale = false
        public var points: [Point] = []

        public init() {}
    }

    public struct Options: Codable, Equatable, Sendable {
        public var relationship: Relationship = .arrhenius
        public var distribution: Distribution = .weibull
        public var planning = Planning()
        public var confidence = 0.95
        public var twoSided = false

        public init() {}
    }

    public enum Calculation: Codable, Equatable, Sendable {
        case standardErrors([Int])
        case sampleSizes(precisions: [Double], bound: Bound)
    }

    public struct Design: Sendable {
        public let stresses: [Double]
        public let censoring: [Censoring]
        public let allocations: [Double]?

        public init(stresses: [Double], censoring: [Censoring] = [], allocations: [Double]? = nil) {
            self.stresses = stresses
            self.censoring = censoring
            self.allocations = allocations
        }
    }

    public struct Search: Sendable {
        public let step: Double
        public let bestCount: Int

        public init(step: Double = 0.05, bestCount: Int = 3) {
            self.step = step
            self.bestCount = bestCount
        }
    }

    public struct Level: Codable, Equatable, Sendable {
        public let stress: Double
        public let allocation: Double
        public let censoring: Censoring
        public let failureProbability: Double
        public let units: Int?
        public let expectedFailures: Int?
        public let inspections: [EstimationTestPlan.Inspection]
    }

    public struct Plan: Codable, Equatable, Sendable {
        public let optimized: Bool
        public let levels: [Level]
        public let sampleSize: Int?
        public let precision: Double?
        public let actualConfidence: Double?
        public let standardError: Double?
        public let unavailable: EstimationTestPlan.Unavailable?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let target: Target
        public let calculation: Calculation
        public let options: Options
        public let designStress: Double
        public let intercept: Double
        public let slope: Double
        public let shapeOrScale: Double?
        public let estimate: Double
        public let plans: [Plan]
        public let inputColumns: [String]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: AcceleratedTestPlan.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputColumns,
                        metrics: [], acceleratedTestPlan: self)
        }

        func validate() throws {
            guard (0..<1).contains(options.confidence), options.confidence > 0,
                  [designStress, intercept, slope, estimate].allSatisfy(\.isFinite),
                  shapeOrScale.map({ $0.isFinite && $0 > 0 }) ?? true,
                  !plans.isEmpty, plans.allSatisfy({ plan in
                      plan.levels.count >= 2 && abs(plan.levels.reduce(0) { $0 + $1.allocation } - 1) < 1e-7
                      && (plan.sampleSize.map { (1...EstimationTestPlan.maximumCount).contains($0) } ?? true)
                      && (plan.precision.map { $0 > 0 && $0.isFinite } ?? true)
                      && (plan.standardError.map { $0 >= 0 && $0.isFinite } ?? true)
                      && (plan.actualConfidence.map { (0...1).contains($0) } ?? true)
                      && plan.levels.allSatisfy { level in
                          level.stress.isFinite && (0...1).contains(level.failureProbability)
                          && (0...1).contains(level.allocation)
                          && (level.units.map { (0...(plan.sampleSize ?? 0)).contains($0) } ?? (plan.sampleSize == nil))
                          && (level.expectedFailures.map { (0...(level.units ?? 0)).contains($0) } ?? (level.units == nil))
                          && level.inspections.allSatisfy {
                              (0...1).contains($0.cumulativeFailures) && ($0.time?.isFinite ?? true)
                          }
                      }
                      && plan.levels.reduce(0, { $0 + Int64($1.units ?? 0) }) == Int64(plan.sampleSize ?? 0)
                  }) else { throw SigmaError.invalid("Повреждён план ускоренных испытаний.") }
        }
    }

    private struct Candidate {
        let levels: [PreparedLevel]
        let fractions: [Double]
        let optimized: Bool
        let variance: Double?
    }

    private struct PreparedLevel {
        let stress: Double
        let censoring: Censoring
        let probability: Double
        let inspections: [EstimationTestPlan.Inspection]
        let information: EstimationTestPlan.Information
        let x: Double
    }

    private static let badPlanning = SigmaError.invalid("Укажите два исходных значения для коэффициентов модели и допустимый параметр формы или масштаба.")
    private static let badDesign = SigmaError.invalid("Для каждого плана нужны разные нагрузки в порядке их усиления и согласованные значения цензурирования и долей.")

    public static func run(target: Target, calculation: Calculation, designStress: Double,
                           designs: [Design], search: Search? = nil, options: Options = Options(),
                           inputColumns: [String] = [], cancellation: () throws -> Void = {}) throws -> Result {
        try cancellation()
        guard options.confidence > 0, options.confidence < 1, !designs.isEmpty,
              designs.allSatisfy({ (2...50).contains($0.stresses.count) && ($0.allocations != nil || search != nil) }) else {
            throw badDesign
        }
        let values: [Double], sampleSizes: [Int]?
        var estimation = EstimationTestPlan.Options()
        estimation.confidence = options.confidence
        estimation.twoSided = options.twoSided
        switch calculation {
        case .standardErrors(let sizes):
            guard sizes.allSatisfy({ (1...EstimationTestPlan.maximumCount).contains($0) }) else {
                throw SigmaError.invalid("Укажите целые положительные объёмы выборок.")
            }
            sampleSizes = sizes
            values = sizes.map(Double.init)
        case .sampleSizes(let precisions, let bound):
            guard precisions.allSatisfy({ $0 > 0 && $0.isFinite }) else {
                throw SigmaError.invalid("Укажите положительную точность.")
            }
            sampleSizes = nil
            values = precisions
            estimation.bound = bound
        }
        guard !values.isEmpty, values.count <= WorkbookReading.maxCells / 8 / designs.count else { throw badDesign }
        if let search {
            guard (0.01...0.5).contains(search.step), (1...100).contains(search.bestCount) else {
                throw SigmaError.invalid("Шаг поиска должен быть от 0,01 до 0,5, количество планов — от 1 до 100.")
            }
        }

        let (intercept, slope, scale, known) = try coefficients(options)
        let family = EstimationTestPlan.Family(options.distribution)
        let logarithmic = options.distribution.usesRatio
        let designX = try options.relationship.transform(designStress)
        let designModel = EstimationTestPlan.Model(family: family, logarithmic: logarithmic,
            location: intercept + slope * designX, scale: scale, displayedLocation: 0,
            displayedShapeOrScale: nil, known: known)
        let z: Double, estimate: Double, derivative: Double
        switch target {
        case .percentile(let probability):
            guard probability > 0, probability < 1 else { throw badPlanning }
            z = family.quantile(probability)
            estimate = designModel.time(at: z)
            derivative = scale
        case .reliability(let time):
            guard time.isFinite, !logarithmic || time > 0 else { throw badPlanning }
            z = designModel.standardized(time)
            estimate = family.tails(z).survival
            derivative = family.density(z)
        }
        guard z.isFinite, estimate.isFinite, derivative.isFinite else { throw Statistics.rangeError }

        var fixed: [Candidate] = [], optimal: [Candidate] = []
        var visited = 0
        for design in designs {
            try cancellation()
            let prepared = try prepare(design, around: designX, designStress: designStress, options: options,
                                       model: designModel, intercept: intercept, slope: slope, cancellation: cancellation)
            let gradient = known ? [1.0, 0.0] : [1.0, 0.0, z]
            func evaluate(_ fractions: [Double], optimized: Bool) -> Candidate {
                Candidate(levels: prepared, fractions: fractions, optimized: optimized,
                          variance: variance(prepared, fractions: fractions, gradient: gradient))
            }
            if let fractions = design.allocations {
                let sum = fractions.reduce(0, +)
                guard fractions.count == prepared.count, fractions.allSatisfy({ (0...1).contains($0) }),
                      abs(sum - 1) <= 1e-8 else { throw badDesign }
                fixed.append(evaluate(fractions.map { $0 / sum }, optimized: false))
            }
            if let search {
                try searchGrid(count: prepared.count, step: search.step) { fractions in
                    visited += 1
                    if visited.isMultiple(of: 256) { try cancellation() }
                    guard visited <= 2_000_000 else {
                        throw SigmaError.invalid("Слишком много вариантов. Увеличьте шаг поиска или укажите доли.")
                    }
                    let candidate = evaluate(fractions, optimized: true)
                    let candidateVariance = candidate.variance ?? .infinity
                    let index = optimal.firstIndex { ($0.variance ?? .infinity) > candidateVariance }
                    if let index { optimal.insert(candidate, at: index) }
                    else if optimal.count < search.bestCount { optimal.append(candidate) }
                    if optimal.count > search.bestCount { optimal.removeLast() }
                }
            }
        }
        let candidates = fixed + optimal
        let levelCount = candidates.reduce(0) { $0 + $1.levels.count }
        guard levelCount > 0, levelCount <= WorkbookReading.maxCells / 8 / values.count else { throw badDesign }
        var plans: [Plan] = []
        for candidate in candidates {
            for (index, value) in values.enumerated() {
                try cancellation()
                let row = sampleSizes == nil
                    ? EstimationTestPlan.row(precision: value, variance: candidate.variance, z: z, estimate: estimate,
                                             target: target, model: designModel, options: estimation) : nil
                let size = sampleSizes?[index] ?? row?.sampleSize
                let standardError = candidate.variance.flatMap { variance in
                    size.map { derivative * sqrt(variance / Double($0)) }
                }.flatMap { $0.isFinite ? $0 : nil }
                let units = size.map { allocate($0, fractions: candidate.fractions) }
                let levels = candidate.levels.enumerated().map { index, level in
                    let unitsAtStress = units?[index]
                    let failures = unitsAtStress.map { Int((Double($0) * level.probability).rounded()) }
                    return Level(stress: level.stress, allocation: candidate.fractions[index], censoring: level.censoring,
                                 failureProbability: level.probability, units: unitsAtStress,
                                 expectedFailures: failures, inspections: level.inspections)
                }
                plans.append(Plan(optimized: candidate.optimized, levels: levels, sampleSize: size,
                                  precision: row?.precision, actualConfidence: row?.actualConfidence,
                                  standardError: standardError, unavailable: row?.unavailable
                                      ?? (standardError == nil && row == nil ? .noInformation : nil)))
            }
        }
        return Result(target: target, calculation: calculation, options: options, designStress: designStress,
                      intercept: intercept, slope: slope, shapeOrScale: options.planning.shapeOrScale,
                      estimate: estimate, plans: plans, inputColumns: inputColumns)
    }

    private static func coefficients(_ options: Options) throws -> (Double, Double, Double, Bool) {
        let p = options.planning
        let exponential = options.distribution == .exponential
        let known = exponential || p.knownShapeOrScale
        guard exponential ? p.shapeOrScale == nil && !p.knownShapeOrScale : p.shapeOrScale != nil,
              p.points.count + (p.intercept == nil ? 0 : 1) + (p.slope == nil ? 0 : 1) == 2 else { throw badPlanning }
        let shape = p.shapeOrScale ?? 1
        let scale = options.distribution == .weibull ? 1 / shape : shape
        guard scale > 0, scale.isFinite else { throw badPlanning }
        let family = EstimationTestPlan.Family(options.distribution)
        let logTime = options.distribution.usesRatio
        let points = try p.points.map { point in
            guard point.probability > 0, point.probability < 1, point.time.isFinite,
                  !logTime || point.time > 0 else { throw badPlanning }
            let x = try options.relationship.transform(point.stress)
            let y = (logTime ? log(point.time) : point.time) - scale * family.quantile(point.probability)
            return (x: x, y: y)
        }
        let intercept: Double, slope: Double
        switch (p.intercept, p.slope) {
        case (.some(let a), .some(let b)): (intercept, slope) = (a, b)
        case (.some(let a), nil): (intercept, slope) = (a, (points[0].y - a) / points[0].x)
        case (nil, .some(let b)): (intercept, slope) = (points[0].y - b * points[0].x, b)
        case (nil, nil):
            slope = (points[1].y - points[0].y) / (points[1].x - points[0].x)
            intercept = points[0].y - slope * points[0].x
        }
        guard intercept.isFinite, slope.isFinite else { throw badPlanning }
        return (intercept, slope, scale, known)
    }

    private static func prepare(_ design: Design, around designX: Double, designStress: Double, options: Options,
                                model: EstimationTestPlan.Model, intercept: Double, slope: Double,
                                cancellation: () throws -> Void) throws -> [PreparedLevel] {
        let stresses = design.stresses
        let direction = stresses[0] > designStress
        guard zip([designStress] + stresses.dropLast(), stresses).allSatisfy({
            direction ? $0 < $1 : $0 > $1
        }), design.censoring.isEmpty || design.censoring.count == stresses.count else { throw badDesign }
        let xs = try stresses.map { try options.relationship.transform($0) }
        let width = abs(xs[xs.count - 1] - xs[0])
        guard width > 0, width.isFinite else { throw badDesign }
        return try stresses.enumerated().map { index, stress in
            let x = xs[index]
            let standardizedX = (x - designX) / width
            let location = intercept + slope * x
            guard standardizedX.isFinite, location.isFinite else { throw badDesign }
            let local = EstimationTestPlan.Model(family: model.family, logarithmic: model.logarithmic, location: location,
                                                 scale: model.scale, displayedLocation: 0,
                                                 displayedShapeOrScale: nil, known: model.known)
            let scheme = design.censoring.isEmpty ? .none : design.censoring[index]
            let (matrix, failures, inspections) = try EstimationTestPlan.information(for: scheme, model: local,
                                                                                   cancellation: cancellation)
            return PreparedLevel(stress: stress, censoring: scheme, probability: failures,
                                 inspections: inspections, information: matrix, x: standardizedX)
        }
    }

    private static func variance(_ levels: [PreparedLevel], fractions: [Double], gradient: [Double]) -> Double? {
        let dimension = gradient.count
        var information = MixedMatrix(rows: dimension, columns: dimension)
        for (level, weight) in zip(levels, fractions) where weight > 0 {
            let (a, b, c) = (weight * level.information.location, weight * level.information.cross, weight * level.information.scale)
            let x = level.x
            information[0, 0] += a
            information[1, 0] += a * x
            information[1, 1] += a * x * x
            if dimension == 3 {
                information[2, 0] += b
                information[2, 1] += b * x
                information[2, 2] += c
            }
        }
        guard information.values.allSatisfy(\.isFinite),
              let inverse = information.inversePositiveDefinite(relativePivotTolerance: 1e-7)?.matrix else { return nil }
        let result = inverse.quadratic(gradient)
        return result.isFinite && result > 0 ? result : nil
    }

    private static func searchGrid(count: Int, step: Double, visit: ([Double]) throws -> Void) throws {
        let equal = 1 / Double(count)
        let first: ClosedRange<Double> = count == 2 ? (0.05...0.85) : (equal...(equal + 0.35))
        let rest: ClosedRange<Double> = count == 2 ? (0.075...0.5) : (((1 - equal - 0.35) * pow(0.5, Double(count)))...equal)
        var current = Array(repeating: 0.0, count: count)
        let tolerance = 1e-12
        func enumerate(_ index: Int, remaining: Double) throws {
            if index == count - 1 {
                guard remaining >= rest.lowerBound - tolerance, remaining <= rest.upperBound + tolerance else { return }
                current[index] = min(rest.upperBound, max(rest.lowerBound, remaining))
                try visit(current)
                return
            }
            let range = index == 0 ? first : rest
            let slotsAfter = Double(count - index - 1)
            let low = max(range.lowerBound, remaining - rest.upperBound * slotsAfter)
            let high = min(range.upperBound, remaining - rest.lowerBound * slotsAfter)
            let start = max(0, Int(ceil((low - range.lowerBound - tolerance) / step)))
            let end = Int(floor((high - range.lowerBound + tolerance) / step))
            guard start <= end else { return }
            for n in start...end {
                let share = range.lowerBound + Double(n) * step
                current[index] = share
                try enumerate(index + 1, remaining: remaining - share)
            }
        }
        try enumerate(0, remaining: 1)
    }

    private static func allocate(_ size: Int, fractions: [Double]) -> [Int] {
        let expected = fractions.map { $0 * Double(size) }
        var units = expected.map { Int(floor($0)) }
        let order = units.indices.sorted {
            let left = expected[$0] - Double(units[$0]), right = expected[$1] - Double(units[$1])
            return left == right ? $0 < $1 : left > right
        }
        let unallocated = size - units.reduce(0, +)
        for index in order.prefix(unallocated) { units[index] += 1 }
        return units
    }
}

extension AcceleratedTestPlan.Result {
    var exportTables: [MinitabProjectTable] {
        var settings: [[Cell]] = [
            [.text("Распределение"), .text(options.distribution.title)],
            [.text("Модель"), .text(options.relationship.title)],
            [.text("Константа"), .number(intercept)], [.text("Наклон"), .number(slope)],
            [.text("Рабочая нагрузка"), .number(designStress)]
        ]
        if let shapeOrScale {
            settings.append([.text(options.distribution == .weibull ? "Форма" : "Масштаб"), .number(shapeOrScale)])
            settings.append([.text("Параметр известен"), .text(options.planning.knownShapeOrScale ? "Да" : "Нет")])
        }
        settings += target.planningRows(estimate: estimate)
        if case .sampleSizes(_, let bound) = calculation {
            settings.append([.text("Целевое доверие, %"), .number(100 * options.confidence)])
            settings.append([.text("Интервал"), .text(options.twoSided ? "Двусторонний" : bound.title)])
        }
        var tables = [MinitabProjectTable(section: nil, title: "Условия испытаний", headers: ["Показатель", "Значение"], rows: settings)]
        let percent = target.isReliability
        let logError = !percent && options.distribution.usesRatio
        for (index, plan) in plans.enumerated() {
            let section = "План \(index + 1)" + (plan.optimized ? " · оптимизированный" : "")
            var headers = ["Объём выборки", logError ? "Стандартная ошибка в лог. шкале" : "Стандартная ошибка"]
            var summary = [plan.sampleSize.map { Cell.number(Double($0)) } ?? .missing,
                           plan.standardError.map(Cell.number) ?? .missing]
            if let precision = plan.precision {
                headers += [percent ? "Точность, %" : "Точность", "Достигнутое доверие, %"]
                summary += [.number(percent ? precision * 100 : precision), plan.actualConfidence.map { .number(100 * $0) } ?? .missing]
            }
            if let issue = plan.unavailable {
                headers.append("Примечание")
                summary.append(.text(issue.title))
            }
            tables.append(.init(section: section, title: "Оценка плана", headers: headers, rows: [summary]))
            var levels = [[Cell]]()
            var schedules = [MinitabProjectTable]()
            for (i, level) in plan.levels.enumerated() {
                let limit: Cell
                switch level.censoring {
                case .rightTime(let groups) where groups.count == 1: limit = .number(groups[0].value)
                case .rightFailures(let groups) where groups.count == 1: limit = .number(groups[0].value * 100)
                default:
                    limit = .missing
                    schedules += level.censoring.tables(section: section + " · уровень \(i + 1)", inspections: level.inspections)
                }
                levels.append([.number(Double(i + 1)), .number(level.stress), .text(level.censoring.title), limit,
                               .number(level.failureProbability * 100), .number(level.allocation * 100),
                               level.units.map { .number(Double($0)) } ?? .missing,
                               level.expectedFailures.map { .number(Double($0)) } ?? .missing])
            }
            let columns = ["Уровень", "Нагрузка", "Цензурирование", "Время или % отказов",
                           "Доля отказов, %", "Доля изделий, %", "Изделий", "Ожидается отказов"]
            tables.append(.init(section: section, title: "Распределение изделий", headers: columns, rows: levels))
            tables += schedules
        }
        return tables
    }
}
