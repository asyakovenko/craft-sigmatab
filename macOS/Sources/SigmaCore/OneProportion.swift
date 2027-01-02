import Foundation

public enum OneProportion {
    public static let title = "Оценка и проверка одной доли"
    private static let settingsSection = "Craft SigmaTab · PONE"

    static func exportSettings(_ report: AnalysisRun) -> MinitabProjectTable? {
        guard report.title == title, !report.parameters.isEmpty else { return nil }
        return .init(section: settingsSection, title: "Параметры теста", headers: ["Параметр"],
                     rows: report.parameters.map { [.text($0)] })
    }

    static func savedDetails(in tables: [MinitabProjectTable]) -> (inputs: [String], parameters: [String], settings: MinitabProjectTable?)? {
        let estimates = tables.filter { $0.section == title && $0.title == "Оценка доли"
            && $0.headers == ["Выборка", "Событие", "Число событий", "N", "Доля", "Нижняя граница", "Верхняя граница"] }
        guard estimates.count == 1, (try? estimates[0].validate()) != nil, !estimates[0].rows.isEmpty else { return nil }
        let inputs = estimates[0].rows.compactMap { row -> String? in
            if case .text(let value) = row[0] { return value }; return nil
        }
        guard inputs.count == estimates[0].rows.count else { return nil }
        let matches = tables.filter { $0.section == settingsSection && $0.title == "Параметры теста" && $0.headers == ["Параметр"] }
        guard matches.count <= 1 else { return nil }
        let settings = matches.first
        guard settings.map({ (try? $0.validate()) != nil && !$0.rows.isEmpty && $0.rows.allSatisfy {
            if case .text = $0[0] { return true }; return false
        } }) ?? true else { return nil }
        let parameters = settings?.rows.compactMap { row -> String? in
            if case .text(let value) = row[0] { return value }; return nil
        } ?? []
        return (inputs, parameters, settings)
    }

    public enum Method: String, CaseIterable, Sendable {
        case blaker = "ABLAKER", clopperPearson = "CPEARSON"
        case wilson = "WILSON", agrestiCoull = "ACOULL", wald = "USEZ"

        public var title: String {
            switch self {
            case .blaker: "Скорректированный метод Блейкера"
            case .clopperPearson: "Точный метод Клоппера–Пирсона"
            case .wilson: "Метод Уилсона"
            case .agrestiCoull: "Метод Агрести–Коулла"
            case .wald: "Нормальное приближение (Вальд)"
            }
        }
    }

    struct Options {
        var method = Method.blaker
        var hypothesis: Double?
        var alternative = Alternative.twoSided
        var confidence = 0.95
        var continuityCorrection = false
        var usesLikelihoodRatio = false
        var tolerance = 1e-10
        var iterations = 100

        var effectiveMethod: Method {
            method == .blaker && alternative != .twoSided ? .clopperPearson : method
        }
    }

    struct Estimate {
        let sample: TwoProportions.Sample
        let lower: Double?
        let upper: Double?
        let z: Double?
        let p: Double?

        static func report(_ estimates: [Estimate], options: Options, sheet: Worksheet, columns: [String],
                           command: [String]) -> AnalysisRun {
            let method = options.effectiveMethod.title +
                (options.continuityCorrection ? " с поправкой на непрерывность" : "")
            var parameters = [method, "Доверие \(options.confidence.formatted(.percent))",
                              "Альтернатива: p \(options.alternative.symbol) p₀"]
            if options.effectiveMethod == .wald, estimates.contains(where: { $0.sample.hasSmallCount }) {
                parameters.append(TwoProportions.Sample.approximationNote)
            }
            if options.usesLikelihoodRatio { parameters.append("Точный тест отношения правдоподобия") }
            if let hypothesis = options.hypothesis {
                parameters.append(contentsOf: ["H₀ p = \(hypothesis)", "H₁ p \(options.alternative.symbol) \(hypothesis)"])
            }
            func numeric(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            let estimatesTable = MinitabProjectTable(
                section: title, title: "Оценка доли",
                headers: ["Выборка", "Событие", "Число событий", "N", "Доля", "Нижняя граница", "Верхняя граница"],
                rows: estimates.map { estimate in
                    let sample = estimate.sample
                    return [.text(sample.label), sample.event ?? .text("Событие"), .number(Double(sample.events)),
                            .number(Double(sample.trials)), .number(sample.proportion), numeric(estimate.lower), numeric(estimate.upper)]
                })
            var tables = [estimatesTable]
            if options.hypothesis != nil {
                tables.append(MinitabProjectTable(section: title, title: "Проверка гипотезы",
                                                  headers: ["Выборка", "Z", "p-value"], rows: estimates.map {
                    [.text($0.sample.label), numeric($0.z), numeric($0.p)]
                }))
            }
            var result = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: estimates.map(\.sample.label),
                                     parameters: parameters, metrics: [])
            result.minitabTables = tables
            result.minitabSourceColumns = columns
            result.minitabCommandLines = command
            return result
        }
    }

    static func sample(_ column: Column, event: Cell?) throws -> TwoProportions.Sample {
        let values = column.values.filter { $0 != .missing }
        let levels = Set(values)
        guard !values.isEmpty, levels.count <= 2,
              event.map(levels.contains) ?? (levels.count == 2) else {
            throw SigmaError.invalid("Укажите два значения в столбце «\(column.name)» или выберите наблюдаемое событие для одного значения.")
        }
        let order = (column.levelOrder ?? []).filter(levels.contains)
        let selected = event ?? (order + levels.subtracting(order).sorted(by: Cell.levelPrecedes)).last
        let events = values.count { $0 == selected }
        return .init(label: column.name, trials: values.count, events: events, event: selected)
    }

    static func estimate(_ sample: TwoProportions.Sample, options: Options,
                         cancellation: () throws -> Void) throws -> Estimate {
        guard (1...Int(Int32.max)).contains(sample.trials), (0...sample.trials).contains(sample.events) else {
            throw SigmaError.invalid("Укажите положительное число испытаний и число событий от нуля до числа испытаний.")
        }
        guard options.confidence > 0, options.confidence < 1,
              options.hypothesis.map({ (0...1).contains($0) }) ?? true else {
            throw SigmaError.invalid("Укажите уровень доверия между 0 и 100% и долю при H₀ от 0 до 1.")
        }
        try cancellation()
        let method = options.effectiveMethod
        let distribution = Binomial(n: sample.trials, x: sample.events)
        let alpha = (1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1)
        let approximate = method != .blaker && method != .clopperPearson
        let critical = approximate ? -Statistics.normalQuantile(alpha) : 0
        func lowerBound(_ binomial: Binomial) throws -> Double {
            switch method {
            case .blaker:
                return try binomial.blakerLower(alpha: alpha, options: options, cancellation: cancellation)
            case .clopperPearson:
                return try binomial.exactLower(tail: alpha)
            case .wald:
                let p = binomial.proportion
                return min(1, max(0, p - critical * sqrt(p * (1 - p) / Double(binomial.n))))
            case .wilson, .agrestiCoull:
                if binomial.x == 0 { return 0 }
                let bound = binomial.approximateLower(z: critical, method: method, correction: options.continuityCorrection)
                return min(1, max(0, bound))
            }
        }
        let lower = options.alternative == .less ? nil : try lowerBound(distribution)
        let upper = options.alternative == .greater ? nil : 1 - (try lowerBound(distribution.reflected))
        var p: Double?
        var z: Double?
        if let hypothesis = options.hypothesis {
            switch method {
            case .blaker:
                p = try distribution.blakerP(at: hypothesis, options: options, cancellation: cancellation)
            case .clopperPearson:
                let less = try distribution.cdf(distribution.x, at: hypothesis)
                let greater = try distribution.upperTail(at: hypothesis)
                switch options.alternative {
                case .twoSided:
                    p = options.usesLikelihoodRatio ? try distribution.likelihoodRatioP(at: hypothesis) : min(1, 2 * min(less, greater))
                case .less: p = less
                case .greater: p = greater
                }
            case .agrestiCoull:
                let useUpper = options.alternative == .less ||
                    (options.alternative == .twoSided && hypothesis > distribution.proportion)
                let binomial = useUpper ? distribution.reflected : distribution
                let target = useUpper ? 1 - hypothesis : hypothesis
                if target == 0 || target == 1 {
                    p = try binomial.upperTail(at: target)
                } else {
                    let score = bisect(-39, 39) { binomial.approximateLower(z: $0, method: method) <= target }
                    let tail: Alternative = options.alternative == .twoSided ? .twoSided : .greater
                    p = try Statistics.proportionTest(score, alternative: tail, confidence: options.confidence) {
                        binomial.agrestiScore(score, hypothesis: hypothesis, reflected: useUpper)
                    }.p
                }
            case .wald, .wilson:
                let n = Double(sample.trials)
                // Subtract in counts. A proportion near one loses low bits
                // before subtracting the null even with exactly integral counts.
                var events = Double(sample.events)
                if options.continuityCorrection {
                    switch options.alternative {
                    case .twoSided:
                        let gap = events.addingProduct(-n, hypothesis)
                        if abs(gap) <= 0.5 { return Estimate(sample: sample, lower: lower, upper: upper, z: nil, p: 1) }
                        events -= copysign(0.5, gap)
                    case .less: events += 0.5
                    case .greater: events -= 0.5
                    }
                }
                let difference = events.addingProduct(-n, hypothesis)
                let error = sqrt(n * hypothesis * (1 - hypothesis))
                let score = error > 0 ? difference / error : (difference == 0 ? 0 : copysign(.infinity, difference))
                let result = try Statistics.proportionTest(score, alternative: options.alternative,
                                                           confidence: options.confidence) {
                    guard error > 0 else { return 0 }
                    let trials = Decimal(sample.trials)
                    let target = EqualVariances.decimal(hypothesis)
                    let gap = EqualVariances.decimal(events) - trials * target
                    return gap / Statistics.decimalRoot(trials * target * (1 - target))
                }
                if !options.continuityCorrection, result.z.isFinite { z = result.z }
                p = result.p
            }
        }
        return Estimate(sample: sample, lower: lower, upper: upper, z: z, p: p)
    }

    private struct Binomial {
        let n: Int
        let x: Int
        var proportion: Double { Double(x) / Double(n) }
        var reflected: Binomial { .init(n: n, x: n - x) }

        func cdf(_ end: Int, at p: Double) throws -> Double {
            if end < 0 { return 0 }
            if end >= n { return 1 }
            return try StudentT.regularizedBeta(1 - p, a: Double(n - end), b: Double(end + 1))
        }

        func upperTail(at p: Double) throws -> Double {
            if x == 0 { return 1 }
            return try StudentT.regularizedBeta(p, a: Double(x), b: Double(n - x + 1))
        }

        // Minitab Assistant 1-Sample % Defective, Appendix B.
        func likelihoodRatioP(at p: Double) throws -> Double {
            if p == 0 || p == 1 { return proportion == p ? 1 : 0 }
            if proportion < p { return try reflected.likelihoodRatioP(at: 1 - p) }
            if proportion == p { return 1 }
            func logRatio(_ count: Int) -> Double {
                let q = Double(count) / Double(n)
                let observed = count == 0 ? 0 : Double(count) * log(q / p)
                let remaining = count == n ? 0 : Double(n - count) * log((1 - q) / (1 - p))
                return observed + remaining
            }
            let observed = logRatio(x)
            let tolerance = 64 * Double.ulpOfOne * max(1, abs(observed))
            var low = -1, high = min(x, Int(Double(n) * p) + 1)
            while high - low > 1 {
                let middle = low + (high - low) / 2
                if logRatio(middle) >= observed - tolerance { low = middle }
                else { high = middle }
            }
            return try min(1, cdf(low, at: p) + upperTail(at: p))
        }

        func exactLower(tail: Double) throws -> Double {
            if x == 0 { return 0 }
            return try bisect(0, 1) { try upperTail(at: $0) >= tail }
        }

        // At an Agresti–Coull limit the adjusted count satisfies
        // x + z²/2 - h(n + z²) = z√((n + z²) p̃(1 - p̃)).
        // Refine the inverse with the original null before rounding 1 - h.
        func agrestiScore(_ initial: Double, hypothesis: Double, reflected: Bool) -> Decimal {
            let null = EqualVariances.decimal(hypothesis)
            let h = reflected ? 1 - null : null
            var z = EqualVariances.decimal(initial)
            for _ in 0..<2 {
                let t = Decimal(n) + z*z
                let adjusted = Decimal(x) + z*z/2
                let center = adjusted/t
                let variance = center * (1 - center)
                let scale = Statistics.decimalRoot(t * variance)
                guard scale > 0 else { return .nan }
                let gap = adjusted - h*t - z*scale
                let slope = z*(1 - 2*h) - scale - z*z*(1 - 2*variance)/(2*scale)
                guard slope != 0 else { return .nan }
                z -= gap/slope
            }
            return z
        }

        func approximateLower(z: Double, method: Method, correction: Bool = false) -> Double {
            let n = Double(n)
            let adjustedX = Double(x) - (correction ? 0.5 : 0)
            let effectiveN = n + z * z
            let center = (adjustedX + z * z / 2) / effectiveN
            if method == .agrestiCoull {
                return center - z * sqrt(center * (1 - center) / effectiveN)
            }
            let p = adjustedX / n
            return center - z * sqrt(n * p * (1 - p) + z * z / 4) / effectiveN
        }

        // Klaschka and Reiczigel (2021), sections 3.3–3.4.
        // Reflection places both calculations on the increasing side of the adjusted p-value.
        func blakerP(at p: Double, options: Options, cancellation: () throws -> Void) throws -> Double {
            let left = p > proportion ? reflected : self
            let probability = p > proportion ? 1 - p : p
            let observed = try left.upperTail(at: probability)
            let cutoff = try left.oppositeCutoff(at: probability, tail: observed)
            let original = min(1, observed + (try left.cdf(cutoff, at: probability)))
            if cutoff < 0 || original == 1 { return original }
            var low = 0.0
            var high = probability
            var leftTail = 0.0
            var rightTail = observed
            for _ in 0..<options.iterations {
                try cancellation()
                if 2 * rightTail <= original || 2 * (rightTail - leftTail) <= options.tolerance {
                    return max(original, 2 * leftTail)
                }
                let mid = (low + high) / 2
                if mid == low || mid == high { return max(original, 2 * leftTail) }
                let tail = try left.upperTail(at: mid)
                if try left.cdf(cutoff, at: mid) >= tail {
                    low = mid
                    leftTail = tail
                } else {
                    high = mid
                    rightTail = tail
                }
            }
            throw Self.convergenceError
        }

        func blakerLower(alpha: Double, options: Options, cancellation: () throws -> Void) throws -> Double {
            if x == 0 { return 0 }
            var low = try exactLower(tail: alpha)
            var high = proportion
            if low >= high { return high }
            let next = try oppositeCutoff(at: low, tail: alpha) + 1
            for _ in 0..<options.iterations {
                try cancellation()
                let mid = (low + high) / 2
                if high - low <= options.tolerance || mid == low || mid == high { return mid }
                let observed = try upperTail(at: mid)
                let opposite = try cdf(next, at: mid)
                if try observed >= opposite || observed + cdf(next - 1, at: mid) >= 2 * alpha {
                    high = mid
                } else {
                    low = mid
                }
            }
            throw Self.convergenceError
        }

        private func oppositeCutoff(at p: Double, tail: Double) throws -> Int {
            var low = -1
            var high = x
            while high - low > 1 {
                let mid = low + (high - low) / 2
                // The reflected tail at n-x crosses the observed tail at exactly 1/2.
                // Comparing two rounded beta integrals can add an entire binomial mass.
                let include = try mid == n - x ? p >= 0.5 : cdf(mid, at: p) <= tail
                if include {
                    low = mid
                } else {
                    high = mid
                }
            }
            return low
        }

        private static var convergenceError: SigmaError {
            .invalid("Расчёт методом Блейкера не сошёлся. Увеличьте число итераций или допуск.")
        }
    }

    private static func bisect(_ start: Double, _ end: Double,
                               upper: (Double) throws -> Bool) rethrows -> Double {
        var low = start
        var high = end
        for _ in 0..<64 {
            let mid = (low + high) / 2
            if mid == low || mid == high { break }
            if try upper(mid) { high = mid } else { low = mid }
        }
        return (low + high) / 2
    }
}
