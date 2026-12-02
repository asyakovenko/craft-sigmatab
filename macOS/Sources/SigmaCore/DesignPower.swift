import Foundation

public enum PowerDesign: String, CaseIterable {
    case factorial = "FFDESIGN"
    case plackettBurman = "PBDESIGN"

    public var title: String {
        self == .factorial ? "Мощность двухуровневого факторного плана" : "Мощность плана Плакетта — Бермана"
    }

    func report(factors: Int, corners: Int, options: [String: [Double]], sheet: Worksheet,
                cancellation: () throws -> Void) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Проверьте число факторов, угловых точек, параметры модели и списки для POWER.")
        func integers(_ key: String, min: Int) throws -> [Int] {
            try (options[key] ?? []).map {
                guard let i = Int(exactly: $0), (min...1_000_000).contains(i) else { throw invalid }
                return i
            }
        }
        let cornerChoices = self == .factorial ? TwoLevelFactorial.runChoices(factors: factors) : PlackettBurman.runChoices(factors: factors)
        guard cornerChoices.contains(corners),
              let sigma = options["SIGMA"]?.first, sigma > 0 else { throw invalid }
        let alpha = options["ALPHA"]?.first ?? 0.05
        let blocks = try integers("BLOCKS", min: 1).first ?? 1
        let omitted = try integers("OMIT", min: 0).first ?? 0
        let parameters = self == .factorial ? corners : factors + 1
        guard alpha > 0, alpha < 1, omitted < parameters - 1,
              self == .factorial || (blocks == 1 && options["FITB"] == nil) else { throw invalid }
        let reps = try integers("REPS", min: 1)
        var centers = try integers("CPBLOCK", min: 0)
        let effects = options["EFFECT"] ?? [], powers = options["POWER"] ?? []
        guard effects.allSatisfy({ $0 >= 0 }), powers.allSatisfy({ $0 > alpha && $0 < 1 }) else { throw invalid }
        if centers.isEmpty && [reps.isEmpty, effects.isEmpty, powers.isEmpty].contains(true) { centers = [0] }
        guard [reps.isEmpty, centers.isEmpty, effects.isEmpty, powers.isEmpty].filter({ $0 }).count == 1 else { throw invalid }
        var combinations = 1
        for count in [reps.count, centers.count, effects.count, powers.count] where count > 0 {
            guard count <= 1000 / combinations else { throw SigmaError.invalid("Укажите до 1000 сочетаний параметров.") }
            combinations *= count
        }
        let extraReps = try integers("NSIZE", min: 1), extraCenters = try integers("NCTRPT", min: 0)
        var critical = [Int: Double]()
        func probability(_ r: Int, _ c: Int, _ e: Double) throws -> Double? {
            try cancellation()
            var a = blocks, b = r
            while b != 0 { (a, b) = (b, a % b) }
            let fraction = blocks / a
            guard fraction.nonzeroBitCount == 1, corners % fraction == 0 else { return nil }
            let df = corners * r + blocks * c - parameters + omitted + fraction - 1
                - (options["FITB"] != nil ? blocks - 1 : 0) - (c > 0 && options["FITC"] != nil ? 1 : 0)
            guard df > 0 else { return nil }
            if e == 0 { return alpha }
            if critical[df] == nil {
                critical[df] = 1 / (try ContinuousDistribution.fisher.calculate("INVCDF", x: alpha, first: Double(df), second: 1, third: 0))
            }
            let lambda = Double(corners * r) * pow(e / (2 * sigma), 2)
            return try ContinuousDistribution.fisher.calculate("SF", x: critical[df]!, first: 1, second: Double(df), third: lambda)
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
                curves.append(MinitabProjectTable(section: TestPower.curveSection, title: "Повторы = \(r), центральные точки на блок = \(c)",
                                                  headers: ["Эффект","Мощность"], rows: points))
            }
        }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: [], parameters: ["Факторы = \(factors)", "Угловые точки = \(corners)", "Блоки = \(blocks)",
                                                         "σ = \(sigma)", "α = \(alpha)", "Исключено членов = \(omitted)"], metrics: [])
        report.minitabTables = [MinitabProjectTable(section: nil, title: nil, headers: ["Центральные точки на блок", "Эффект", "Повторы", "Опыты", "Целевая мощность", "Фактическая мощность"], rows: rows)] + curves
        report.minitabSourceColumns = []
        return report
    }
}
