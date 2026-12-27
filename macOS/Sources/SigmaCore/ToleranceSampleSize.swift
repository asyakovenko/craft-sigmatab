import Foundation

public enum ToleranceSampleSize {
    public static let title = "Размер выборки для толерантных интервалов"
    public static let maximumSize = 2_147_000_000
    private static let maximumScenarios = WorkbookReading.maxCells / 6

    public enum Request: Sendable {
        case maximumCoverages([Double])
        case sampleSizes([Int])
    }

    public enum Section: String, CaseIterable, Codable, Sendable {
        case method = "TMETHOD", results = "TRESULTS"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var coverage = 0.95
        public var confidence = 0.95
        public var errorProbability = 0.05
        public var side = ToleranceIntervals.Side.both
        public var sections = Set(Section.allCases)
        public init() {}

        var valid: Bool {
            coverage > 0 && coverage < 1 && confidence > 0 && confidence < 1
                && errorProbability > 0 && errorProbability <= 0.5
        }
    }

    public struct Estimate: Codable, Equatable, Sendable {
        public let sampleSize: Int?
        public let maximumCoverage: Double?
    }

    public struct Row: Codable, Equatable, Sendable {
        public let input: Double
        public let normal: Estimate
        public let nonparametric: Estimate
        public let achievedConfidence: Double?
        public let achievedError: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let findsSampleSize: Bool
        public let options: Options
        public let rows: [Row]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: ToleranceSampleSize.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [], metrics: [], toleranceSampleSize: self)
        }

        var exportTables: [MinitabProjectTable] {
            var tables = [MinitabProjectTable]()
            if options.sections.contains(.method) {
                tables.append(.init(section: nil, title: "Метод", headers: ["Мин. покрытие, %", "Доверие, %", "Вероятность превышения, %", "Границы"],
                    rows: [[.number(options.coverage * 100), .number(options.confidence * 100), .number(options.errorProbability * 100), .text(options.side.title)]]))
            }
            if options.sections.contains(.results) {
                func percentage(_ value: Double?) -> Cell { value.map { .number(100 * $0) } ?? .missing }
                func estimate(_ value: Estimate) -> Cell {
                    if findsSampleSize { return value.sampleSize.map { .number(Double($0)) } ?? .missing }
                    return percentage(value.maximumCoverage)
                }
                let input = findsSampleSize ? "Макс. покрытие, %" : "Размер выборки"
                let unit = findsSampleSize ? "" : ", %"
                tables.append(.init(section: nil, title: "Результаты",
                    headers: [input, "Нормальный" + unit, "Непараметрический" + unit, "Достигнутое доверие, %", "Вероятность превышения, %"],
                    rows: rows.map { row in
                        [.number(findsSampleSize ? row.input * 100 : row.input), estimate(row.normal), estimate(row.nonparametric),
                         percentage(row.achievedConfidence), percentage(row.achievedError)]
                    }))
            }
            return tables
        }

        func validate() throws {
            guard options.valid, !rows.isEmpty, rows.count <= maximumScenarios,
                  rows.allSatisfy({ row in
                      let inputValid = findsSampleSize ? row.input > options.coverage && row.input < 1
                          : row.input >= 2 && row.input <= Double(maximumSize) && row.input == row.input.rounded(.towardZero)
                      return inputValid && [row.normal, row.nonparametric].allSatisfy { estimate in
                          (estimate.sampleSize.map { (2...maximumSize).contains($0) } ?? findsSampleSize)
                              && (estimate.maximumCoverage.map { (options.coverage...1).contains($0) } ?? !findsSampleSize)
                      } && [row.achievedConfidence, row.achievedError].allSatisfy { $0.map { (0...1).contains($0) } ?? true }
                  }) else {
                throw SigmaError.invalid("Повреждён отчёт расчёта размера выборки.")
            }
        }
    }

    public static func plan(_ request: Request, options: Options = .init(),
                            cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid else { throw SigmaError.invalid("Проверьте покрытие, доверие и вероятность превышения.") }
        let result: Result
        switch request {
        case .sampleSizes(let counts):
            guard !counts.isEmpty, counts.count <= maximumScenarios, counts.allSatisfy({ (2...maximumSize).contains($0) }) else {
                throw SigmaError.invalid("Укажите целые размеры выборки от 2 до \(maximumSize).")
            }
            let rows = try counts.map { n in
                try cancellation()
                return try bySize(n, options: options, cancellation: cancellation)
            }
            result = Result(findsSampleSize: false, options: options, rows: rows)
        case .maximumCoverages(let targets):
            guard !targets.isEmpty, targets.count <= maximumScenarios,
                  targets.allSatisfy({ options.coverage < $0 && $0 < 1 }) else {
                throw SigmaError.invalid("Максимальное покрытие должно быть больше минимального и меньше 100%.")
            }
            let rows = try targets.map { target in
                try cancellation()
                return try byCoverage(target, options: options, cancellation: cancellation)
            }
            result = Result(findsSampleSize: true, options: options, rows: rows)
        }
        try result.validate()
        return result
    }

    private static func bySize(_ n: Int, options: Options, cancellation: () throws -> Void) throws -> Row {
        let p = options.coverage, both = options.side == .both
        let factor = try ToleranceFactors.normal(count: n, coverage: p, confidence: options.confidence, both: both)
        let normal = try solveCoverage(minimum: p, error: options.errorProbability, cancellation: cancellation) { target in
            try ToleranceFactors.normalCoverageProbability(count: n, coverage: target, both: both)(factor)
        }
        let minimumTrim = both ? 1 : 0
        let achievedTrim = try firstTrue(minimumTrim, n) { trim in
            try rankedProbability(n, trim: trim, coverage: p) < options.confidence
        }
        let trim = max(minimumTrim, achievedTrim - 1)
        let confidence = try rankedProbability(n, trim: trim, coverage: p)
        let nonparametric = try solveCoverage(minimum: p, error: options.errorProbability, cancellation: cancellation) {
            try rankedProbability(n, trim: trim, coverage: $0)
        }
        return Row(input: Double(n), normal: Estimate(sampleSize: n, maximumCoverage: normal),
                   nonparametric: Estimate(sampleSize: n, maximumCoverage: nonparametric),
                   achievedConfidence: confidence,
                   achievedError: try rankedProbability(n, trim: trim, coverage: nonparametric))
    }

    private static func byCoverage(_ target: Double, options: Options, cancellation: () throws -> Void) throws -> Row {
        let both = options.side == .both
        let normal = try minimumCount(from: 2, limit: both ? maximumSize : 1_000_000) { n in
            try cancellation()
            let k = try ToleranceFactors.normal(count: n, coverage: options.coverage, confidence: options.confidence, both: both)
            return try ToleranceFactors.normalCoverageProbability(count: n, coverage: target, both: both)(k) <= options.errorProbability
        }
        let ranked = try rankedSize(target, options: options, cancellation: cancellation)
        return Row(input: target, normal: Estimate(sampleSize: normal, maximumCoverage: target),
                   nonparametric: Estimate(sampleSize: ranked?.size, maximumCoverage: target),
                   achievedConfidence: try ranked.map { try rankedProbability($0.size, trim: $0.trim, coverage: options.coverage) },
                   achievedError: try ranked.map { try rankedProbability($0.size, trim: $0.trim, coverage: target) })
    }

    private static func rankedSize(_ target: Double, options: Options,
                                   cancellation: () throws -> Void) throws -> (size: Int, trim: Int)? {
        let p = options.coverage, e = options.errorProbability
        func firstAllowedTrim(_ n: Int) throws -> Int {
            try firstTrue(0, n) { try rankedProbability(n, trim: $0, coverage: target) <= e }
        }
        // A randomized binomial test bounds attainable confidence at each size.
        // Its power is monotone, since observations can be ignored. The integer
        // ranks are searched separately because their achieved confidence jumps.
        guard var n = try minimumCount(from: 2, limit: maximumSize, meets: { n in
            try cancellation()
            let trim = try firstAllowedTrim(n)
            let targetTail = try rankedProbability(n, trim: trim, coverage: target)
            let targetMass = try rankedProbability(n, trim: trim - 1, coverage: target) - targetTail
            let power = try rankedProbability(n, trim: trim, coverage: p)
            if power >= options.confidence { return true }
            guard targetMass > 0 else { return false }
            let mass = try rankedProbability(n, trim: trim - 1, coverage: p) - power
            return power + (e - targetTail) / targetMass * mass >= options.confidence - 1e-10
        }) else { return nil }
        while n <= maximumSize {
            try cancellation()
            // The planning criterion uses the same minimum rank width for both tail types.
            let trim = try max(1, firstAllowedTrim(n))
            if try rankedProbability(n, trim: trim, coverage: p) >= options.confidence { return (n, trim) }
            // At this trim, every smaller size has insufficient confidence.
            guard n < maximumSize, let next = try minimumCount(from: n + 1, limit: maximumSize, meets: {
                try rankedProbability($0, trim: trim, coverage: p) >= options.confidence
            }) else { return nil }
            n = next
        }
        return nil
    }

    private static func rankedProbability(_ n: Int, trim: Int, coverage: Double) throws -> Double {
        if trim < 0 { return 1 }
        if trim >= n { return 0 }
        return try ToleranceFactors.betaProbability(1 - coverage, a: trim + 1, b: n - trim)
    }

    private static func solveCoverage(minimum: Double, error: Double, cancellation: () throws -> Void,
                                      tail: (Double) throws -> Double) throws -> Double {
        if try tail(minimum) <= error { return minimum }
        var low = minimum, high = 1.0
        for _ in 0..<48 {
            try cancellation()
            let mid = low + (high - low) / 2
            if mid == high || mid == low { break }
            if try tail(mid) > error { low = mid } else { high = mid }
        }
        return high
    }

    private static func minimumCount(from start: Int, limit: Int, meets: (Int) throws -> Bool) rethrows -> Int? {
        var lo = start, hi = start
        while try !meets(hi) {
            if hi == limit { return nil }
            lo = hi + 1
            hi = min(limit, hi * 2)
        }
        return try firstTrue(lo, hi, meets: meets)
    }

    private static func firstTrue(_ lower: Int, _ upper: Int, meets: (Int) throws -> Bool) rethrows -> Int {
        var lo = lower, hi = upper
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if try meets(mid) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    public static func expandList(_ expressions: [String], number: (String) throws -> Double) throws -> [Double] {
        let failure = SigmaError.invalid("Проверьте список значений и диапазоны вида 50:100/25.")
        var list: [Double] = []
        for expression in expressions {
            let parts = expression.split(separator: "/", omittingEmptySubsequences: false)
            guard let range = parts.first else { throw failure }
            let endpoints = range.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count <= 2, (1...2).contains(endpoints.count), parts.count == 1 || endpoints.count == 2 else { throw failure }
            let first = try number(String(endpoints[0]))
            let last = try number(String(endpoints[endpoints.count - 1]))
            let step = try parts.count == 1 ? 1 : number(String(parts[1]))
            guard first.isFinite, last.isFinite, step.isFinite, first <= last, step > 0 else { throw failure }
            let length = floor((last - first) / step + 1e-12) + 1
            guard length <= Double(maximumScenarios - list.count) else { throw failure }
            list += (0..<Int(length)).map { first + Double($0) * step }
        }
        guard !list.isEmpty else { throw failure }
        return list
    }
}
