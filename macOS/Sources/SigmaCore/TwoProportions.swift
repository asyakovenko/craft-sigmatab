import Foundation

public enum TwoProportions {
    public static let title = "Сравнение двух долей"
    private static let samplesTitle = "Выборки"
    private static let sampleHeaders = ["Выборка", "Событие", "Число событий", "N", "Доля"]
    private static let settingsTitle = "Параметры теста"

    static func exportSettings(_ report: AnalysisRun) -> MinitabProjectTable? {
        guard report.title == title, !report.parameters.isEmpty else { return nil }
        return MinitabProjectTable(section: title, title: settingsTitle, headers: ["Параметр"],
                                   rows: report.parameters.map { [.text($0)] })
    }

    static func savedDetails(in tables: [MinitabProjectTable])
    -> (inputs: [String], parameters: [String], settings: MinitabProjectTable?)? {
        let candidates = tables.filter {
            $0.section == title && $0.title == samplesTitle && $0.headers == sampleHeaders
        }
        guard candidates.count == 1, let samples = candidates.first,
              (try? samples.validate()) != nil, samples.rows.count == 2 else { return nil }
        let inputs = samples.rows.compactMap { row -> String? in
            if case .text(let label) = row.first { return label }
            return nil
        }
        guard inputs.count == 2 else { return nil }
        let matches = tables.filter { $0.section == title && $0.title == settingsTitle && $0.headers == ["Параметр"] }
        guard matches.count <= 1 else { return nil }
        let settings = matches.first
        guard settings.map({ (try? $0.validate()) != nil && !$0.rows.isEmpty && $0.rows.allSatisfy {
            if case .text = $0[0] { return true }; return false
        } }) ?? true else { return nil }
        let parameters = settings?.rows.compactMap { row -> String? in
            if case .text(let text) = row.first { return text }
            return nil
        } ?? []
        return (inputs, parameters, settings)
    }

    public struct Sample: Sendable {
        public let label: String
        public let trials: Int
        public let events: Int
        let event: Cell?
        var hasSmallCount: Bool { min(events, trials - events) < 5 }
        static let approximationNote = "Меньше пяти событий или исходов без события. Нормальное приближение может быть неточным."
        var proportion: Double { Double(events) / Double(trials) }
        var variance: Double { proportion * Double(trials - events) / Double(trials) / Double(trials) }

        public init(label: String, trials: Int, events: Int, event: Cell? = nil) {
            self.label = label
            self.trials = trials
            self.events = events
            self.event = event
        }
    }

    public enum Input: Sendable {
        case summary(Sample, Sample)
        case separate(Column, Column)
        case stacked(response: Column, groups: Column)

        var columnIDs: [String] {
            switch self {
            case .summary: []
            case .separate(let first, let second), .stacked(let first, let second): [first.id, second.id]
            }
        }
    }

    public struct Options: Sendable {
        public var confidence = 0.95
        public var difference = 0.0
        public var alternative = Alternative.twoSided
        public var pooled = false

        public init() {}
    }

    public struct Result: Sendable {
        public let first: Sample
        public let second: Sample
        public let estimate: Double
        public let lower: Double?
        public let upper: Double?
        public let z: Double?
        public let p: Double?
        public let fisherP: Double?
        let options: Options

        func report(sheet: Worksheet, columns: [String], command: [String]) -> AnalysisRun {
            let percent = options.confidence.formatted(.percent)
            var parameters = ["H₀ p₁ − p₂ = \(options.difference)", "H₁ p₁ − p₂ \(options.alternative.symbol) \(options.difference)",
                              "Доверие \(percent)", options.pooled ? "Общая оценка доли для Z" : "Раздельные оценки долей для Z"]
            if first.hasSmallCount || second.hasSmallCount {
                parameters.append(Sample.approximationNote)
            }
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            var tests: [[Cell]] = [[.text("Нормальное приближение"), number(z), number(p)]]
            if let fisherP { tests.append([.text("Точный критерий Фишера"), .missing, .number(fisherP)]) }
            let tables = [
                MinitabProjectTable(section: title, title: samplesTitle, headers: sampleHeaders,
                    rows: [first, second].map { [.text($0.label), $0.event ?? .text("Событие"), .number(Double($0.events)),
                                                 .number(Double($0.trials)), .number($0.proportion)] }),
                MinitabProjectTable(section: title, title: "Оценка разности долей", headers: ["p₁ − p₂", "Нижняя граница", "Верхняя граница"],
                                    rows: [[.number(estimate), number(lower), number(upper)]]),
                MinitabProjectTable(section: title, title: "Проверка гипотезы", headers: ["Метод", "Z", "p-value"], rows: tests)
            ]
            var record = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [first.label, second.label],
                                     parameters: parameters, metrics: [])
            record.minitabTables = tables
            record.minitabSourceColumns = columns
            record.minitabCommandLines = command
            return record
        }
    }

    public static func test(_ input: Input, options: Options = .init(),
                            cancellation: () throws -> Void = {}) throws -> Result {
        let samples = try samples(input)
        let first = samples.0
        let second = samples.1
        guard first.trials > 0, second.trials > 0, (0...first.trials).contains(first.events),
              (0...second.trials).contains(second.events),
              first.trials <= Int(Int32.max) - second.trials else {
            throw SigmaError.invalid("Укажите положительное число испытаний и число событий от нуля до числа испытаний.")
        }
        guard options.confidence > 0, options.confidence < 1, (-1...1).contains(options.difference) else {
            throw SigmaError.invalid("Укажите уровень доверия между 0 и 100% и проверяемую разность от −1 до 1.")
        }
        guard !options.pooled || options.difference == 0 else {
            throw SigmaError.invalid("Общая оценка доли доступна при нулевой разности в гипотезе.")
        }
        let estimate = first.proportion - second.proportion
        let confidenceVariance = first.variance + second.variance
        let events = first.events + second.events
        let total = first.trials + second.trials
        let rate = Double(events) / Double(total)
        let pooledVariance = rate * (Double(total - events) / Double(total)) * (1 / Double(first.trials) + 1 / Double(second.trials))
        let error = sqrt(options.pooled ? pooledVariance : confidenceVariance)
        let z = error > 0 ? (estimate - options.difference) / error : nil
        let test = try z.map { value in
            try Statistics.proportionTest(value, alternative: options.alternative, confidence: options.confidence) {
                let x = Decimal(first.events), n = Decimal(first.trials)
                let y = Decimal(second.events), m = Decimal(second.trials)
                let variance: Decimal
                if options.pooled {
                    let p = Decimal(events) / Decimal(total)
                    variance = p * (1 - p) * (1/n + 1/m)
                } else {
                    variance = x * (n-x) / (n*n*n) + y * (m-y) / (m*m*m)
                }
                let gap = (x*m - y*n) / (n*m) - EqualVariances.decimal(options.difference)
                return gap / Statistics.decimalRoot(variance)
            }
        }
        let tails = options.alternative == .twoSided ? 2.0 : 1.0
        let margin = -Statistics.normalQuantile((1 - options.confidence) / tails) * sqrt(confidenceVariance)
        let fisher = options.difference == 0 ? try fisherP(first: first, second: second, alternative: options.alternative,
                                                           cancellation: cancellation) : nil
        return Result(first: first, second: second, estimate: estimate,
                      lower: options.alternative == .less ? nil : min(1, max(-1, estimate - margin)),
                      upper: options.alternative == .greater ? nil : max(-1, min(1, estimate + margin)),
                      z: test?.z, p: test?.p, fisherP: fisher, options: options)
    }

    private static func samples(_ input: Input) throws -> (Sample, Sample) {
        func ordered(_ values: Set<Cell>, by column: Column) -> [Cell] {
            let specified = (column.levelOrder ?? []).filter { values.contains($0) }
            return specified + values.subtracting(specified).sorted(by: Cell.levelPrecedes)
        }
        func sample(_ data: [Cell], event: Cell, label: String) -> Sample {
            Sample(label: label, trials: data.count, events: data.count { $0 == event }, event: event)
        }
        let binaryError = SigmaError.invalid("В двоичных данных должны быть два значения, обозначающие событие и его отсутствие.")
        switch input {
        case .summary(let first, let second):
            return (first, second)
        case .separate(let first, let second):
            guard first.kind == second.kind, first.kind != .dateSerial else {
                throw SigmaError.invalid("Выберите два столбца одного типа, числовые или текстовые.")
            }
            let a = first.values.filter { $0 != .missing }
            let b = second.values.filter { $0 != .missing }
            let aLevels = Set(a), bLevels = Set(b)
            guard aLevels.count <= 2, bLevels.count <= 2 else { throw binaryError }
            let all = aLevels.union(bLevels)
            let firstLevels = aLevels.count == 2 ? aLevels : all
            let secondLevels = bLevels.count == 2 ? bLevels : all
            guard firstLevels.count == 2, secondLevels.count == 2,
                  let aEvent = ordered(firstLevels, by: first).last, let bEvent = ordered(secondLevels, by: second).last else {
                throw binaryError
            }
            return (sample(a, event: aEvent, label: first.name), sample(b, event: bEvent, label: second.name))
        case .stacked(let response, let grouping):
            let pairs = zip(response.values, grouping.values).filter { $0.0 != .missing && $0.1 != .missing }
            let values = Set(pairs.map(\.0))
            guard values.count == 2, let event = ordered(values, by: response).last else { throw binaryError }
            let levels = ordered(Set(pairs.map(\.1)), by: grouping)
            guard levels.count == 2 else { throw SigmaError.invalid("Укажите столбец с двумя группами.") }
            func grouped(_ level: Cell) -> Sample {
                sample(pairs.compactMap { $0.1 == level ? $0.0 : nil }, event: event, label: level.text)
            }
            return (grouped(levels[0]), grouped(levels[1]))
        }
    }

    private static func fisherP(first: Sample, second: Sample, alternative: Alternative,
                                cancellation: () throws -> Void) throws -> Double {
        let n = first.trials, m = second.trials, events = first.events + second.events
        let observed = first.events
        let lower = max(0, events - m), upper = min(n, events)
        let mode = min(upper, max(lower, (n + 1) * (events + 1) / (n + m + 2)))
        if alternative == .twoSided && observed == mode { return 1 }

        func included(_ x: Int, smaller: Bool) -> Bool {
            switch alternative {
            case .less: x <= observed
            case .greater: x >= observed
            case .twoSided:
                // Minitab includes the observed tail and uses strictly smaller masses in the opposite tail.
                (observed < mode ? x <= observed : x >= observed) || smaller
            }
        }

        // Keep small integer masses exact through the final division, including p == alpha.
        // Transposing the table can keep the denominator small for unequal samples.
        func choose(_ size: Int, _ count: Int) -> Int? {
            var value = 1
            for i in 0..<min(count, size - count) {
                let (product, overflow) = value.multipliedReportingOverflow(by: size - i)
                guard !overflow else { return nil }
                value = product / (i + 1)
                guard value <= 1 << 53 else { return nil }
            }
            return value
        }
        let size = n + m
        let (row, draws) = min(n, m) < min(events, size - events) ? (events, n) : (n, events)
        if let denominator = choose(size, draws) {
            func mass(_ x: Int) -> Int? {
                guard let a = choose(row, x), let b = choose(size - row, draws - x) else { return nil }
                return a * b
            }
            guard let cutoff = mass(observed) else { throw Statistics.rangeError }
            var sum = 0
            for x in lower...upper {
                guard let value = mass(x) else { throw Statistics.rangeError }
                if included(x, smaller: value < cutoff) { sum += value }
            }
            return Double(sum) / Double(denominator)
        }

        // Relative hypergeometric masses centered at the mode avoid subtracting large log-factorials.
        func step(from x: Int, to next: Int) -> Double {
            let left = min(x, next)
            let numerator = (n - left) * (events - left)
            let denominator = (left + 1) * (m - events + left + 1)
            let logRatio = log(Double(numerator) / Double(denominator))
            return x == left ? logRatio : -logRatio
        }
        var observedWeight = 0.0
        if alternative == .twoSided {
            let direction = observed < mode ? -1 : 1
            for x in stride(from: mode, to: observed, by: direction) {
                if x.isMultiple(of: 1024) { try cancellation() }
                observedWeight += step(from: x, to: x + direction)
                if observedWeight < -746 { return 0 }
            }
        }
        var total = 1.0
        var selected = included(mode, smaller: false) ? 1.0 : 0.0
        for (end, direction) in [(lower, -1), (upper, 1)] {
            var weight = 0.0
            for x in stride(from: mode, to: end, by: direction) {
                if x.isMultiple(of: 1024) { try cancellation() }
                let next = x + direction
                weight += step(from: x, to: next)
                let mass = exp(weight)
                if mass == 0 { break }
                total += mass
                if included(next, smaller: weight < observedWeight - 1e-12) { selected += mass }
            }
        }
        return min(1, selected / total)
    }
}
