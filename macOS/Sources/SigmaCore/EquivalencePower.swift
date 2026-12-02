import Foundation

public enum EquivalencePowerDesign: String, CaseIterable {
    case one, two, paired, crossover

    public var label: String {
        switch self {
        case .one: "Одна выборка"
        case .two: "Две независимые выборки"
        case .paired: "Парные наблюдения"
        case .crossover: "Перекрёстный план 2 × 2"
        }
    }

    public var command: String {
        switch self {
        case .one: "TOST 1"
        case .two, .crossover: "TOST 2"
        case .paired: "TOST 0"
        }
    }

    public func scaleLabel(ratio: Bool) -> String {
        if ratio && self == .two { return "Коэффициент вариации" }
        if ratio && self == .crossover { return "Внутрииндивидуальный коэффициент вариации" }
        switch self {
        case .paired: return ratio ? "Стандартное отклонение разностей логарифмов" : "Стандартное отклонение парных разностей"
        case .crossover: return "Внутрииндивидуальное стандартное отклонение"
        default: return "Стандартное отклонение"
        }
    }

    public var sizeLabel: String {
        switch self {
        case .one: "Объём выборки"
        case .two: "Объём каждой группы"
        case .paired: "Число пар"
        case .crossover: "Участников на последовательность"
        }
    }

    func report(options: [String: [Double]], sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Проверьте границы эквивалентности и задайте два из трёх параметров: объём, разность (отношение) и мощность.")
        let ratio = options["RATIO"] != nil
        let alpha = options["ALPHA"]?.first ?? 0.05
        guard let scale = options["SIGMA"]?.first, scale > 0, (0..<0.5).contains(alpha), alpha > 0,
              !ratio || self != .one else { throw invalid }
        let sigma = ratio && (self == .two || self == .crossover) ? sqrt(log1p(scale * scale)) : scale
        func transformed(_ raw: Double) throws -> Double {
            guard raw.isFinite, !ratio || raw > 0 else { throw invalid }
            return ratio ? log(raw) : raw
        }
        let lower = try options["LLIMIT"]?.first.map(transformed)
        let upper = try options["ULIMIT"]?.first.map(transformed)
        guard lower != nil || upper != nil, lower ?? -.infinity < upper ?? .infinity, sigma.isFinite && sigma > 0 else { throw invalid }
        let differences = try (options["DIFFERENCE"] ?? []).map(transformed)
        guard differences.allSatisfy({ $0 > (lower ?? -.infinity) && $0 < (upper ?? .infinity) }) else { throw invalid }
        let targets = options["POWER"] ?? []
        func integers(_ key: String) throws -> [Int] {
            try (options[key] ?? []).map {
                guard let n = Int(exactly: $0), (2...10_000_000).contains(n) else { throw invalid }
                return n
            }
        }
        let sizes = try integers("SAMPLE"), extras = try integers("NSIZE")
        let counts = [sizes.count, differences.count, targets.count].filter { $0 > 0 }
        guard counts.count == 2, counts[0] <= 1000 / counts[1], targets.allSatisfy({ $0 > 0 && $0 < 1 }) else { throw invalid }
        var critical = [Int: Double]()
        func power(_ n: Int, _ effect: Double) throws -> Double {
            try cancellation()
            let df = Double((self == .one || self == .paired ? 1 : 2) * (n - 1))
            if critical[n] == nil { critical[n] = try StudentT.inverseSurvival(alpha, df: df) }
            let se = sigma * sqrt((self == .two ? 2.0 : 1.0) / Double(n))
            func pass(_ distance: Double) throws -> Double {
                try StudentT.noncentralTail(critical[n]!, df: df, delta: distance / se, upper: true)
            }
            let left = try lower.map { try pass(effect - $0) } ?? 1
            let right = try upper.map { try pass($0 - effect) } ?? 1
            return max(0, min(1, left + right - 1))
        }
        var rows = [[Cell]](), calculatedSizes = Set<Int>(), graphEffects = [Double]()
        func append(_ n: Int, _ d: Double, _ target: Double?) throws {
            let raw = ratio ? exp(d) : d
            guard raw.isFinite else { throw invalid }
            rows.append([.number(raw), .number(Double(n)), target.map(Cell.number) ?? .missing, .number(try power(n,d))])
            calculatedSizes.insert(n)
            graphEffects.append(d)
        }
        if sizes.isEmpty {
            for d in differences {
                for target in targets {
                    var lo = 2, hi = 2
                    while try power(hi,d) < target {
                        guard hi < 10_000_000 else { throw SigmaError.invalid("Требуемый объём превышает предел расчёта.") }
                        lo = hi + 1
                        hi = min(hi * 2, 10_000_000)
                    }
                    while lo < hi {
                        let mid = (lo + hi) / 2
                        if try power(mid,d) >= target { hi = mid } else { lo = mid + 1 }
                    }
                    try append(lo,d,target)
                }
            }
        } else if differences.isEmpty {
            for n in sizes {
                for target in targets {
                    var peak: Double
                    if let lower, let upper { peak = lower / 2 + upper / 2 }
                    else {
                        let boundary = lower ?? upper!
                        var step = sigma / sqrt(Double(n))
                        repeat {
                            peak = boundary + (lower == nil ? -step : step)
                            step *= 2
                            guard peak.isFinite && step.isFinite && step > 0 else { throw invalid }
                        } while try power(n,peak) < target
                    }
                    guard try power(n,peak) >= target else {
                        throw SigmaError.invalid("При этом объёме выборки заданная мощность недостижима.")
                    }
                    for boundary in [lower, upper].compactMap({ $0 }) {
                        var outside = boundary, inside = peak
                        if try power(n,boundary) >= target { inside = boundary }
                        else {
                            for _ in 0..<56 {
                                let mid = outside / 2 + inside / 2
                                if try power(n,mid) >= target { inside = mid } else { outside = mid }
                            }
                        }
                        try append(n,inside,target)
                    }
                }
            }
        } else {
            for d in differences { for n in sizes { try append(n,d,nil) } }
        }
        let effectLabel = ratio ? "Отношение" : "Разность"
        var tables = [MinitabProjectTable(section: nil, title: nil, headers: [effectLabel, sizeLabel, "Целевая мощность", "Фактическая мощность"], rows: rows)]
        if options["GPCURVE"] != nil || !extras.isEmpty {
            let curves = calculatedSizes.union(extras).sorted()
            guard curves.count <= 16 else { throw SigmaError.invalid("На графике помещается до 16 кривых мощности.") }
            let width = 4 * sigma / sqrt(Double(curves[0]))
            let start = lower ?? min(graphEffects.min()!, upper! - width)
            let end = upper ?? max(graphEffects.max()!, lower! + width)
            for n in curves {
                let grid = (0...48).map { start + (end - start) * Double($0) / 48 }
                let points = try Set(grid + graphEffects).sorted().map { d -> [Cell] in
                    [.number(ratio ? exp(d) : d), .number(try power(n,d))]
                }
                tables.append(.init(section: TestPower.curveSection, title: sizeLabel + " = " + String(n), headers: [effectLabel, "Мощность"], rows: points))
            }
        }
        var details = [label, scaleLabel(ratio: ratio) + " = " + Cell.number(scale).text, "α = " + Cell.number(alpha).text]
        for (key, title) in [("LLIMIT","Нижняя граница"),("ULIMIT","Верхняя граница")] {
            if let value = options[key]?.first { details.append(title + " = " + Cell.number(value).text) }
        }
        var report = AnalysisRun(title: "Мощность теста эквивалентности · " + label, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [], parameters: details, metrics: [])
        report.minitabSourceColumns = []
        report.minitabTables = tables
        return report
    }
}
