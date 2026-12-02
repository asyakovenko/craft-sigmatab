import Foundation

public enum PowerDesign: String, CaseIterable {
    case factorial = "FFDESIGN"
    case plackettBurman = "PBDESIGN"

    case general = "FDESIGN"

    public var title: String {
        switch self {
        case .factorial: "Мощность двухуровневого факторного плана"
        case .plackettBurman: "Мощность плана Плакетта — Бермана"
        case .general: "Мощность общего полного факторного плана"
        }
    }

    func report(counts: [Int], options: [String: [Double]], sheet: Worksheet,
                cancellation: () throws -> Void) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Проверьте число факторов, угловых точек, параметры модели и списки для POWER.")
        func integers(_ key: String, min: Int) throws -> [Int] {
            try (options[key] ?? []).map {
                guard let i = Int(exactly: $0), (min...1_000_000).contains(i) else { throw invalid }
                return i
            }
        }
        let levels = try integers("NLEVELS", min: 2)
        let factors: Int, corners: Int, parameters: Int
        let order = try integers("TORDER", min: 1).first ?? levels.count
        if self == .general {
            factors = levels.count
            guard (2...15).contains(factors), (1...factors).contains(order) else { throw invalid }
            var runs = 1
            var coefficients = [1] + Array(repeating: 0, count: order)
            for level in levels {
                guard runs <= Int.max / 1_000_000 / level else { throw invalid }
                runs *= level
                // Coefficient j of the product of (1 + (levels - 1)x) gives the df for order j.
                for j in stride(from: order, through: 1, by: -1) {
                    coefficients[j] += coefficients[j-1] * (level - 1)
                }
            }
            corners = runs
            parameters = coefficients.reduce(0, +)
        } else {
            guard counts.count == 2 else { throw invalid }
            factors = counts[0]
            corners = counts[1]
            let choices = self == .factorial ? TwoLevelFactorial.runChoices(factors: factors) : PlackettBurman.runChoices(factors: factors)
            guard choices.contains(corners) else { throw invalid }
            parameters = self == .factorial ? corners : factors + 1
        }
        guard let sigma = options["SIGMA"]?.first, sigma > 0 else { throw invalid }
        let alpha = options["ALPHA"]?.first ?? 0.05
        let blocks = try integers("BLOCKS", min: 1).first ?? 1
        let omitted = try integers("OMIT", min: 0).first ?? 0

        guard alpha > 0, alpha < 1, omitted < parameters - 1,
              self != .plackettBurman || (blocks == 1 && options["FITB"] == nil) else { throw invalid }
        let reps = try integers("REPS", min: 1)
        var centers = self == .general ? [0] : try integers("CPBLOCK", min: 0)
        let effects = options[self == .general ? "MAXDIFFERENCE" : "EFFECT"] ?? [], powers = options["POWER"] ?? []
        guard effects.allSatisfy({ $0 >= 0 }), powers.allSatisfy({ $0 > alpha && $0 < 1 }) else { throw invalid }
        if centers.isEmpty && [reps.isEmpty, effects.isEmpty, powers.isEmpty].contains(true) { centers = [0] }
        guard [reps.isEmpty, centers.isEmpty, effects.isEmpty, powers.isEmpty].filter({ $0 }).count == 1 else { throw invalid }
        var combinations = 1
        for count in [reps.count, centers.count, effects.count, powers.count] where count > 0 {
            guard count <= 1000 / combinations else { throw SigmaError.invalid("Укажите до 1000 сочетаний параметров.") }
            combinations *= count
        }
        let extraReps = try integers("NSIZE", min: 1), extraCenters = try integers("NCTRPT", min: 0)
        let largestLevel = levels.max() ?? 2
        let numerator = Double(largestLevel - 1)
        var critical = [Int: Double]()
        func probability(_ r: Int, _ c: Int, _ e: Double) throws -> Double? {
            try cancellation()
            var a = blocks, b = r
            while b != 0 { (a, b) = (b, a % b) }
            let fraction = blocks / a
            guard fraction.nonzeroBitCount == 1, corners % fraction == 0 else { return nil }
            let fittedBlocks = self == .general ? r : blocks
            let df = corners * r + blocks * c - parameters + omitted + fraction - 1
                - (options["FITB"] != nil ? fittedBlocks - 1 : 0) - (c > 0 && options["FITC"] != nil ? 1 : 0)
            guard df > 0 else { return nil }
            if e == 0 { return alpha }
            if critical[df] == nil {
                critical[df] = 1 / (try ContinuousDistribution.fisher.calculate("INVCDF", x: alpha, first: Double(df), second: numerator, third: 0))
            }
            let lambda = (Double(corners * r) / Double(largestLevel)) * pow(e / sigma, 2) / 2
            return try ContinuousDistribution.fisher.calculate("SF", x: critical[df]!, first: numerator, second: Double(df), third: lambda)
        }
        var rows = [[Cell]](), curves = [MinitabProjectTable]()
        var designs = [(Int, Int)](), maximumEffect = 0.0
        func remember(_ r: Int, _ c: Int) throws {
            guard !designs.contains(where: { $0 == (r,c) }) else { return }
            guard designs.count < 16 else { throw SigmaError.invalid("На графике помещается до 16 кривых мощности.") }
            designs.append((r,c))
        }
        let draw = options["GPCURVE"] != nil || !extraReps.isEmpty || !extraCenters.isEmpty
        for r in reps.isEmpty ? [0] : reps {
            if self == .general && r == 1 && parameters == corners { continue }
            for c in centers.isEmpty ? [0] : centers {
                for e in effects.isEmpty ? [0] : effects {
                    for target in powers.isEmpty ? [0] : powers {
                        var n = r, cp = c, effect = e
                        if effects.isEmpty {
                            var lo = 0.0, hi = sigma / sqrt(Double(corners * r))
                            guard try probability(r, c, 0) != nil else { throw invalid }
                            while try (probability(r, c, hi) ?? 0) < target {
                                hi *= 2
                                guard hi.isFinite && hi > 0 else { throw invalid }
                            }
                            for _ in 0..<55 {
                                let mid = lo + (hi - lo) / 2
                                if try (probability(r,c,mid) ?? 0) >= target { hi = mid } else { lo = mid }
                            }
                            effect = hi
                        } else if reps.isEmpty || centers.isEmpty {
                            guard effect > 0 else { throw invalid }
                            // Each block needs an equal integer number of corner runs.
                            let sharedPowerOfTwo = min(blocks.trailingZeroBitCount, corners.trailingZeroBitCount)
                            let step = reps.isEmpty ? blocks / (1 << sharedPowerOfTwo) : 1
                            func reaches(_ i: Int) throws -> Bool {
                                try (probability(reps.isEmpty ? step * i : r, centers.isEmpty ? i : c, effect) ?? 0) >= target
                            }
                            var lo = reps.isEmpty ? 1 : 0, hi = max(1,lo)
                            while try !reaches(hi) {
                                guard hi < 1_000_000 / step else { throw SigmaError.invalid("Целевая мощность недостижима в пределах расчёта.") }
                                hi = min(hi * 2, 1_000_000 / step)
                            }
                            while lo < hi {
                                let mid = (lo + hi) / 2
                                if try reaches(mid) { hi = mid } else { lo = mid + 1 }
                            }
                            if reps.isEmpty { n = step * hi } else { cp = hi }
                        }
                        guard let actual = try probability(n, cp, effect) else { throw invalid }
                        rows.append([.number(Double(cp)), .number(effect), .number(Double(n)), .number(Double(corners*n + cp*blocks)),
                                     powers.isEmpty ? .missing : .number(target), .number(actual)])
                        maximumEffect = max(maximumEffect, effect)
                        if draw { try remember(n,cp) }
                    }
                }
            }
        }
        guard !rows.isEmpty else { throw SigmaError.invalid("Недостаточно степеней свободы ошибки. Увеличьте число повторов или уменьшите порядок взаимодействий.") }
        let effectLabel = self == .general ? "Максимальная разность" : "Эффект"
        if draw {
            for (r,c) in designs {
                for rr in [r] + extraReps { for cc in [c] + extraCenters { try remember(rr,cc) } }
            }
            let endpoint = maximumEffect > 0 ? maximumEffect * 1.5 : sigma
            for (r,c) in designs {
                let points: [[Cell]] = try (0...48).map { i in
                    let e = endpoint * Double(i) / 48
                    guard let p = try probability(r,c,e) else { throw invalid }
                    return [.number(e), .number(p)]
                }
                curves.append(MinitabProjectTable(section: TestPower.curveSection, title: self == .general ? "Повторы = \(r)" : "Повторы = \(r), центральные точки на блок = \(c)",
                                                  headers: [effectLabel,"Мощность"], rows: points))
            }
        }
        let details = self == .general
            ? ["Уровни факторов = " + levels.map(String.init).joined(separator: ", "), "Порядок модели = \(order)",
               options["FITB"] == nil ? "Без блокирования" : "Блокирование по повторам"]
            : ["Факторы = \(factors)", "Угловые точки = \(corners)", "Блоки = \(blocks)", "Исключено членов = \(omitted)"]
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: [], parameters: details + ["σ = \(sigma)", "α = \(alpha)"], metrics: [])
        var headers = ["Центральные точки на блок", effectLabel, "Повторы", "Опыты", "Целевая мощность", "Фактическая мощность"]
        if self == .general {
            let indices = effects.isEmpty ? [2,3,5,1] : (powers.isEmpty ? [1,2,3,5] : [1,2,3,4,5])
            headers = indices.map { headers[$0] }
            rows = rows.map { row in indices.map { row[$0] } }
        }
        report.minitabTables = [MinitabProjectTable(section: nil, title: nil, headers: headers, rows: rows)] + curves
        report.minitabSourceColumns = []
        return report
    }
}
