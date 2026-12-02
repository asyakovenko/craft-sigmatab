import Foundation

public enum TestPower {
    public enum Method: String, CaseIterable, Sendable {
        case oneZ = "ZONE", oneT = "TONE", oneProportion = "PONE"
        case oneRate = "ONERATE", twoRates = "TWORATE"
        case oneVariance = "ONEVARIANCE", twoVariances = "TWOVARIANCE"
        case oneWay = "ONEWAY"
        case independent = "TTWO", paired = "TPAIRED", proportions = "PTWO"

        public var title: String {
            switch self {
            case .oneWay: "Мощность однофакторного ANOVA"
            case .oneVariance: "Мощность теста одной дисперсии"
            case .twoVariances: "Мощность теста двух дисперсий"
            case .oneRate: "Мощность теста одной интенсивности Пуассона"
            case .twoRates: "Мощность теста двух интенсивностей Пуассона"
            case .oneZ: "Мощность одновыборочного Z-теста"
            case .oneProportion: "Мощность теста одной доли"
            case .oneT: "Мощность одновыборочного t-теста"
            case .independent: "Мощность двухвыборочного t-теста"
            case .paired: "Мощность парного t-теста"
            case .proportions: "Мощность теста двух долей"
            }
        }

        public var usesRatios: Bool { self == .oneVariance || self == .twoVariances }

        public var usesProportions: Bool { self == .oneProportion || self == .proportions }

        public var usesRates: Bool { self == .oneRate || self == .twoRates }

        public var effectKey: String {
            if self == .oneWay { return "MAXDIFFERENCE" }
            if usesRatios { return "RATIO" }
            if usesRates { return "RCOMPARE" }
            return usesProportions ? "PCOMPARE" : "DIFFERENCE"
        }

        public var referenceKey: String {
            switch self {
            case .oneRate: "RNULL"
            case .twoRates: "RBASELINE"
            case .oneProportion: "PNULL"
            case .proportions: "PBASELINE"
            default: "SIGMA"
            }
        }

        public var effectLabel: String {
            if self == .oneWay { return "Максимальная разность средних" }
            if usesRatios { return "Отношение" }
            if usesRates { return "Сравниваемая интенсивность" }
            return usesProportions ? "Сравниваемая доля" : "Разность"
        }

        public var sizeLabel: String {
            switch self {
            case .oneZ, .oneT, .oneProportion, .oneRate, .oneVariance: "Объём выборки"
            case .oneWay: "Наблюдений на уровень"
            case .paired: "Число пар"
            case .proportions, .independent, .twoRates, .twoVariances: "Наблюдений в группе"
            }
        }

        public var referenceLabel: String {
            switch self {
            case .oneZ, .oneT: "Стандартное отклонение"
            case .independent, .oneWay: "Общее стандартное отклонение"
            case .paired: "Стандартное отклонение парных разностей"
            case .oneVariance, .twoVariances: "Гипотетическое отношение"
            case .oneRate: "Гипотетическая интенсивность"
            case .twoRates: "Базовая интенсивность"
            case .oneProportion: "Гипотетическая доля"
            case .proportions: "Базовая доля"
            }
        }
    }

    struct Row {
        let effect: Double
        let size: Int
        let target: Double?
        let power: Double
    }

    public struct Curve {
        public let name: String
        public let effectLabel: String
        public let points: [Point]
    }

    public struct Point {
        public let effect: Double
        public let power: Double
    }

    struct Result {
        let method: Method
        let reference: Double
        let alpha: Double
        let alternative: Alternative
        let lengths: [Double]
        let variance: VarianceOptions
        let levels: Int
        let rows: [Row]
        let curves: [Curve]

        func report(in sheet: Worksheet) -> AnalysisRun {
            let parameter = method.referenceLabel + " = " + Cell.number(reference).text
            let sampling: String
            switch method {
            case .oneWay: sampling = "Число уровней = " + String(levels)
            case .paired: sampling = "Объём указан в парах"
            case .oneT, .oneZ, .oneProportion, .oneRate, .oneVariance: sampling = "Одна выборка"
            case .independent, .proportions, .twoRates, .twoVariances: sampling = "Объём указан для каждой группы"
            }
            let effectLabel = method.usesRatios ? variance.units : method.effectLabel
            let headers = [effectLabel, method.sizeLabel,
                           "Целевая мощность", "Фактическая мощность"]
            let values = rows.map { row -> [Cell] in
                [.number(row.effect), .number(Double(row.size)), row.target.map(Cell.number) ?? .missing, .number(row.power)]
            }
            let alternativeLabel: String
            switch alternative {
            case .twoSided: alternativeLabel = "Двусторонний тест"
            case .greater: alternativeLabel = "Односторонний тест · больше"
            case .less: alternativeLabel = "Односторонний тест · меньше"
            }
            var parameters = [parameter, "α = " + Cell.number(alpha).text]
            if method != .oneWay { parameters.append(alternativeLabel) }
            parameters.append(sampling)
            if method == .twoVariances { parameters.append(variance.testName) }
            if method.usesRates {
                parameters.append("Период наблюдения: " + lengths.map { Cell.number($0).text }.joined(separator: ", "))
                if (lengths.last ?? 1) != 1 {
                    parameters.append("Среднее при базовой интенсивности = " + Cell.number(reference * (lengths.last ?? 1)).text)
                }
            }
            var result = AnalysisRun(title: method.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [],
                                     parameters: parameters, metrics: [])
            var tables = [MinitabProjectTable(section: nil, title: nil, headers: headers, rows: values)]
            if let length = lengths.first, length != 1 {
                tables.append(MinitabProjectTable(section: nil, title: "Среднее число событий за период",
                    headers: [method.effectLabel, "Среднее число событий"],
                    rows: rows.map { [.number($0.effect), .number($0.effect * length)] }))
            }
            tables += curves.map { curve in
                MinitabProjectTable(section: TestPower.curveSection, title: curve.name, headers: [curve.effectLabel, "Мощность"],
                                    rows: curve.points.map { [.number($0.effect), .number($0.power)] })
            }
            result.minitabTables = tables
            result.minitabSourceColumns = []
            return result
        }
    }

    private static let curveSection = "POWER · Кривые мощности"
    private static let largestSample = 10_000_000

    public static func isCurveTable(_ table: MinitabProjectTable) -> Bool { table.section == curveSection }

    public static func curves(in tables: [MinitabProjectTable]) -> [Curve] {
        tables.filter(isCurveTable).prefix(16).compactMap { table in
            guard let name = table.title, table.headers.count == 2, table.headers[1] == "Мощность",
                  (2...512).contains(table.rows.count) else { return nil }
            let points = table.rows.compactMap { row -> Point? in
                guard row.count == 2, let effect = row[0].number, effect.isFinite,
                      let power = row[1].number, (0...1).contains(power) else { return nil }
                return .init(effect: effect, power: power)
            }
            guard points.count == table.rows.count, zip(points, points.dropFirst()).allSatisfy({ $0.effect < $1.effect }) else { return nil }
            return .init(name: name, effectLabel: table.headers[0], points: points)
        }
    }

    static func calculate(method: Method, reference: Double, alpha: Double, alternative: Alternative,
                          sizes: [Int], effects: [Double], targets: [Double], draw: Bool, additionalSizes: [Int], lengths: [Double], variance: VarianceOptions, levels: Int,
                          cancellation: () throws -> Void) throws -> Result {
        guard reference.isFinite, reference > 0, !method.usesProportions || reference < 1, alpha > 0, alpha < 1 else {
            throw SigmaError.invalid("Проверьте уровень значимости, стандартное отклонение или базовую долю.")
        }
        let t1 = lengths.first ?? 1, t2 = lengths.last ?? 1
        guard lengths.allSatisfy({ $0 > 0 && $0.isFinite }) else {
            throw SigmaError.invalid("Период наблюдения должен быть положительным.")
        }
        let comparison = method.usesProportions || method.usesRates || method.usesRatios
        let activeCounts = [sizes.count, effects.count, targets.count].filter { $0 > 0 }
        guard activeCounts.count == 2, activeCounts.reduce(1, *) <= 1_000 else {
            throw SigmaError.invalid("Укажите два из трёх параметров — объём, эффект, мощность — и до 1000 сочетаний.")
        }
        let minimum = method == .oneZ || method == .oneProportion || method.usesRates ? 1 : 2
        guard (sizes + additionalSizes).allSatisfy({ (minimum...largestSample).contains($0) }),
              targets.allSatisfy({ $0 > 0 && $0 < 1 }) else {
            throw SigmaError.invalid("Объём должен быть целым числом от \(minimum) до \(largestSample), мощность — между 0 и 1.")
        }
        let baseline = comparison ? reference : 0
        guard effects.allSatisfy({ effect in
            guard effect.isFinite, !(method.usesRates || method.usesRatios) || effect > 0, !method.usesProportions || (0...1).contains(effect) else { return false }
            switch alternative {
            case .greater: return effect > baseline
            case .less: return effect < baseline
            case .twoSided: return comparison ? effect != baseline : effect > baseline
            }
        }) else { throw SigmaError.invalid("Эффект должен отличаться от исходного значения в заданном направлении.") }

        let alphaTail = alternative == .twoSided ? alpha / 2 : alpha
        guard alphaTail > 0 else { throw Statistics.rangeError }
        let z = -Statistics.normalQuantile(alphaTail)
        var critical: [Int: Double] = [:]

        var varianceCritical: [Int: (Double, Double)] = [:]

        func power(_ size: Int, effect: Double) throws -> Double {
            try cancellation()
            if method.usesRatios {
                return try variance.power(oneSample: method == .oneVariance, size: size, ratio: effect, alphaTail: alphaTail,
                                          alternative: alternative, critical: &varianceCritical)
            }
            if effect == baseline { return alpha }
            if method == .oneWay {
                let numerator = Double(levels - 1)
                let denominator = Double(levels) * Double(size - 1)
                let cutoff: Double
                if let cached = critical[size] {
                    cutoff = cached
                } else {
                    let reciprocal = try ContinuousDistribution.fisher.calculate("INVCDF", x: alpha, first: denominator,
                                                                                 second: numerator, third: 0)
                    cutoff = 1 / reciprocal
                    critical[size] = cutoff
                }
                // Intermediate group means at the midpoint minimize the between-group sum of squares.
                let difference = effect / reference
                let lambda = Double(size) * difference * difference / 2
                return try ContinuousDistribution.fisher.calculate("SF", x: cutoff, first: numerator,
                                                                  second: denominator, third: lambda)
            }
            if comparison {
                let cutoff: Double
                let error: Double
                if method == .oneRate {
                    cutoff = z * sqrt(reference / t1)
                    error = sqrt(effect / t1)
                } else if method == .twoRates {
                    // Pooled null rate times (1/t1 + 1/t2) simplifies to the cross-weighted sum.
                    cutoff = z * sqrt(effect / t2 + reference / t1)
                    error = sqrt(effect / t1 + reference / t2)
                } else if method == .oneProportion {
                    cutoff = z * sqrt(reference * (1 - reference))
                    error = sqrt(effect * (1 - effect))
                } else {
                    let pooled = (effect + reference) / 2
                    cutoff = z * sqrt(2 * pooled * (1 - pooled))
                    error = sqrt(effect * (1 - effect) + reference * (1 - reference))
                }
                let signal = sqrt(Double(size)) * (effect - reference)
                guard cutoff.isFinite, error.isFinite, signal.isFinite else { throw Statistics.rangeError }
                func tail(_ distance: Double) -> Double {
                    if error == 0 { return distance < 0 ? 1 : (distance == 0 ? 0.5 : 0) }
                    return erfc(distance / error / sqrt(2)) / 2
                }
                let upper = tail(cutoff - signal)
                let lower = tail(cutoff + signal)
                return alternative == .less ? lower : (alternative == .greater ? upper : min(1, upper + lower))
            }

            if method == .oneZ {
                let shift = effect / reference * sqrt(Double(size))
                let upper = erfc((z - shift) / sqrt(2)) / 2
                let lower = erfc((z + shift) / sqrt(2)) / 2
                switch alternative {
                case .greater: return upper
                case .less: return lower
                case .twoSided: return min(1, upper + lower)
                }
            }

            let groups = method == .independent ? 2.0 : 1.0
            let df = groups * Double(size - 1)
            let cutoff: Double
            if let cached = critical[size] {
                cutoff = cached
            } else {
                cutoff = try StudentT.inverseSurvival(alphaTail, df: df)
                critical[size] = cutoff
            }
            let delta = effect / reference * sqrt(Double(size) / groups)
            if !delta.isFinite {
                return alternative == .twoSided || (alternative == .greater) == (delta > 0) ? 1 : 0
            }
            switch alternative {
            case .greater: return try StudentT.noncentralTail(cutoff, df: df, delta: delta, upper: true)
            case .less: return try StudentT.noncentralTail(-cutoff, df: df, delta: delta, upper: false)
            case .twoSided:
                let upper = try StudentT.noncentralTail(cutoff, df: df, delta: delta, upper: true)
                let lower = try StudentT.noncentralTail(-cutoff, df: df, delta: delta, upper: false)
                return min(1, upper + lower)
            }
        }

        func minimumSize(effect: Double, target: Double) throws -> Row {
            var lower = minimum, upper = minimum
            while try power(upper, effect: effect) < target {
                guard upper < largestSample else {
                    throw SigmaError.invalid("Заданная мощность недостижима при объёме до \(largestSample).")
                }
                lower = upper + 1
                upper = min(upper * 2, largestSample)
            }
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if try power(middle, effect: effect) >= target { upper = middle }
                else { lower = middle + 1 }
            }
            return .init(effect: effect, size: lower, target: target, power: try power(lower, effect: effect))
        }

        func detectableEffects(size: Int, target: Double) throws -> [Row] {
            guard target > alpha else {
                throw SigmaError.invalid("Для поиска эффекта задайте мощность выше уровня значимости.")
            }
            let directions: [Double]
            if alternative == .less { directions = [-1] }
            else { directions = comparison && alternative == .twoSided ? [1, -1] : [1] }
            let outcomes = try directions.compactMap { direction -> Row? in
                var lo = 0.0, hi = method.usesProportions ? (direction > 0 ? 1 - baseline : baseline) : reference
                func effect(_ distance: Double) -> Double { baseline + direction * distance }
                if method.usesProportions || ((method.usesRates || method.usesRatios) && direction < 0) {
                    guard try power(size, effect: effect(hi)) >= target else { return nil }
                } else {
                    if method == .twoVariances, case .levene = variance.test,
                       try power(size, effect: .infinity) <= target { return nil }
                    while try power(size, effect: effect(hi)) < target {
                        hi *= 2
                        guard hi.isFinite else { throw Statistics.rangeError }
                    }
                }
                for _ in 0..<64 {
                    let mid = lo + (hi - lo) / 2
                    if mid == lo || mid == hi { break }
                    if try power(size, effect: effect(mid)) >= target { hi = mid }
                    else { lo = mid }
                }
                let solved = effect(hi)
                return .init(effect: solved, size: size, target: target, power: try power(size, effect: solved))
            }
            guard !outcomes.isEmpty else {
                throw SigmaError.invalid("Для указанного объёма и направления нет эффекта с заданной мощностью.")
            }
            return outcomes
        }

        let rows: [Row]
        if sizes.isEmpty {
            rows = try effects.flatMap { effect in try targets.map { try minimumSize(effect: effect, target: $0) } }
        } else if effects.isEmpty {
            rows = try sizes.flatMap { size in try targets.flatMap { try detectableEffects(size: size, target: $0) } }
        } else {
            rows = try effects.flatMap { effect in
                try sizes.map { size in .init(effect: effect, size: size, target: nil, power: try power(size, effect: effect)) }
            }
        }

        var curves: [Curve] = []
        if draw {
            let sampleSizes = Set(rows.map(\.size) + additionalSizes).sorted()
            guard sampleSizes.count <= 16 else { throw SigmaError.invalid("На графике помещается до 16 кривых мощности.") }
            let lower = rows.map(\.effect).min() ?? baseline
            let upper = rows.map(\.effect).max() ?? baseline
            let halfWidth = max(abs(lower - baseline), abs(upper - baseline))
            let width = halfWidth < Double.greatestFiniteMagnitude / 2 ? halfWidth * 1.6 : halfWidth
            let left = alternative == .greater || (alternative == .twoSided && !comparison) ? baseline
                : (comparison ? max(0, baseline - width) : -width)
            let right = alternative == .less ? baseline : (method.usesProportions ? min(1, baseline + width) : baseline + width)
            let coordinates = Set((0...48).map { index in
                let fraction = Double(index) / 48
                return left * (1 - fraction) + right * fraction
            } + [baseline]).sorted()
            for size in sampleSizes {
                let values = Set(coordinates + rows.filter { $0.size == size }.map(\.effect)).sorted()
                guard values.count <= 512 else { throw Statistics.rangeError }
                let points = try values.map { Point(effect: $0, power: try power(size, effect: $0)) }
                curves.append(.init(name: "n = \(size)", effectLabel: method.usesRatios ? variance.units : method.effectLabel, points: points))
            }
        }
        return .init(method: method, reference: reference, alpha: alpha, alternative: alternative, lengths: lengths, variance: variance, levels: levels, rows: rows, curves: curves)
    }
}
