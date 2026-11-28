import Foundation

public enum IntervalReliability {
    public static let title = "Подбор распределения с интервальным цензурированием"
    public typealias Analysis = ReliabilityDistributionID

    public struct Input: Sendable {
        public let lower: Column
        public let upper: Column
        public let frequency: Column?
        public var failureMode: Column?
        fileprivate let warrantySources: [String]?

        public init(lower: Column, upper: Column, frequency: Column? = nil, failureMode: Column? = nil) {
            self.init(lower: lower, upper: upper, frequency: frequency, failureMode: failureMode, warrantySources: nil)
        }

        fileprivate init(lower: Column, upper: Column, frequency: Column?, failureMode: Column? = nil, warrantySources: [String]?) {
            self.lower = lower
            self.upper = upper
            self.frequency = frequency
            self.failureMode = failureMode
            self.warrantySources = warrantySources
        }
    }

    public struct Counts: Codable, Equatable, Sendable {
        public let exact: Int
        public let right: Int
        public let left: Int
        public let interval: Int
    }

    struct Observation {
        let lower: Double
        let upper: Double
        let frequency: Int
        var failureMode: Cell? = nil
        var exact: Bool { lower == upper }
    }

    struct Prepared {
        let name: String
        let rows: [Observation]
        let missing: Int
        let counts: Counts
    }

    struct Mass {
        let lower: Double
        let upper: Double
        let probability: Double
        var standardError: Double? = nil
        var survivalError: Double? = nil
    }

    public static func run(_ inputs: [Input], by group: Column? = nil, options: Analysis.Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Analysis.Result {
        guard options.valid else { throw Statistics.rangeError }
        guard inputs.allSatisfy({ $0.failureMode == nil }) else { throw badInput }
        let (names, prepared) = try prepare(inputs, by: group, cancellation: cancellation)
        let samples = try prepared.map { try fit($0, options: options, cancellation: cancellation) }
        return Analysis.Result(options: options, inputs: names, samples: samples)
    }

    static func prepare(_ inputs: [Input], by group: Column?, cancellation: () throws -> Void)
        throws -> ([String], [Prepared]) {
        guard (1...50).contains(inputs.count), group == nil || inputs.count == 1, group?.kind != .dateSerial else { throw badInput }
        var names: [String] = [], samples: [Prepared] = []
        for input in inputs {
            let columns = [input.lower, input.upper] + [input.frequency].compactMap { $0 }
            guard columns.allSatisfy({ $0.kind == .numeric }), input.failureMode?.kind != .dateSerial else { throw badInput }
            let labels = input.warrantySources ?? (columns + [input.failureMode].compactMap { $0 }).map(\.name)
            for name in labels where !names.contains(name) { names.append(name) }
            let count = max(input.lower.dataRowCount, input.upper.dataRowCount)
            var strata: [Cell: [Observation]] = [:], missing: [Cell: Int] = [:]
            var total = 0
            for i in 0..<count {
                if i.isMultiple(of: 256) { try cancellation() }
                let key: Cell
                if let group {
                    guard i < group.dataRowCount, group.values[i] != .missing else { continue }
                    key = group.values[i]
                } else { key = .text(input.warrantySources == nil ? input.lower.name : "Гарантийные возвраты") }
                let lo = i < input.lower.dataRowCount ? input.lower.values[i].number : nil
                let hi = i < input.upper.dataRowCount ? input.upper.values[i].number : nil
                let frequency: Double?
                if let weights = input.frequency {
                    frequency = i < weights.dataRowCount ? weights.values[i].number : nil
                } else { frequency = 1 }
                guard let frequency, lo != nil || hi != nil else {
                    missing[key, default: 0] += 1
                    continue
                }
                guard let n = Int(exactly: frequency), n >= 0, n <= WorkbookReading.maxCells - total else { throw badInput }
                if n == 0 { missing[key, default: 0] += 1; continue }
                let lower = lo ?? -.infinity, upper = hi ?? .infinity
                guard (lo?.isFinite ?? true), (hi?.isFinite ?? true), lower <= upper else { throw badInput }
                var cause: Cell?
                if upper.isFinite, let source = input.failureMode {
                    guard i < source.dataRowCount, source.values[i] != .missing,
                          source.values[i].text != "" else {
                        missing[key, default: 0] += 1
                        continue
                    }
                    cause = source.values[i]
                }
                total += n
                strata[key, default: []].append(Observation(lower: lower, upper: upper, frequency: n, failureMode: cause))
            }
            guard !strata.isEmpty, strata.count <= 50 else { throw badInput }
            for key in strata.keys.sorted(by: Cell.levelPrecedes) {
                let rows = strata[key]!.sorted { ($0.upper, $0.lower) < ($1.upper, $1.lower) }
                let counts = Self.counts(rows)
                samples.append(Prepared(name: key.text, rows: rows, missing: missing[key, default: 0], counts: counts))
            }
        }
        if let group, !names.contains(group.name) { names.append(group.name) }
        return (names, samples)
    }

    static func counts(_ rows: [Observation]) -> Counts {
        var exact = 0, right = 0, left = 0, interval = 0
        for row in rows {
            if row.exact { exact += row.frequency }
            else if row.upper == .infinity { right += row.frequency }
            else if row.lower == -.infinity { left += row.frequency }
            else { interval += row.frequency }
        }
        return Counts(exact: exact, right: right, left: left, interval: interval)
    }

    static func fit(_ sample: Prepared, options: Analysis.Options, times: [Double]? = nil,
                    cancellation: () throws -> Void) throws -> Analysis.Sample {
        let counts = sample.counts
        let failures = counts.exact + counts.left + counts.interval
        guard failures > 0 else { throw SigmaError.invalid("В выборке «\(sample.name)» отсутствуют сведения об отказах.") }
        let masses = try turnbull(sample.rows, cancellation: cancellation)
        var cumulative = 0.0
        let points: [Analysis.Point] = masses.compactMap { mass in
            guard mass.upper.isFinite, mass.probability > 1e-12 else { return nil }
            cumulative += mass.probability
            return cumulative < 1 - 1e-12 ? Analysis.Point(time: mass.upper, probability: cumulative) : nil
        }
        let candidates = try options.models.map { model in
            try cancellation()
            do {
                return try Analysis.intervalCandidate(model, data: sample.rows, points: points, options: options,
                                                      times: times, cancellation: cancellation)
            } catch let error as SigmaError {
                return Analysis.Candidate(model: model, parameters: [], statistic: nil, correlation: nil, percentiles: [],
                                          meanTime: nil, line: [], issue: error.localizedDescription, inference: nil)
            }
        }
        return Analysis.Sample(name: sample.name, failures: failures, censored: counts.right, missing: sample.missing,
                               points: points, candidates: candidates, intervalCounts: counts)
    }

    static func turnbull(_ sorted: [Observation], uncertainty: Bool = false, tolerance: Double = 1e-11,
                         cancellation: () throws -> Void) throws -> [Mass] {
        // Every maximal intersection ends at an observed upper bound or at the open right tail.
        guard !sorted.isEmpty else { throw badInput }
        let starts = sorted.map(\.lower).sorted()
        var ends: [Double] = [], startIndex = 0
        for (i, row) in sorted.enumerated() {
            if i.isMultiple(of: 256) { try cancellation() }
            while startIndex < starts.count, starts[startIndex] < row.upper { startIndex += 1 }
            let lastStart = row.exact ? row.upper : (startIndex == 0 ? -.infinity : starts[startIndex - 1])
            if let previous = ends.last, row.upper == previous || lastStart < previous { continue }
            ends.append(row.upper)
        }
        func insertionIndex(_ boundary: Double, inclusive: Bool) -> Int {
            var low = 0, high = ends.count
            while low < high {
                let middle = low + (high - low) / 2
                if ends[middle] < boundary || (!inclusive && ends[middle] == boundary) { low = middle + 1 }
                else { high = middle }
            }
            return low
        }
        var lower = Array(repeating: -Double.infinity, count: ends.count)
        var observed = Array(repeating: 0.0, count: ends.count)
        var ranges: [(Range<Int>, Double)] = []
        var total = 0.0
        for (i, row) in sorted.enumerated() {
            if i.isMultiple(of: 256) { try cancellation() }
            let first = insertionIndex(row.lower, inclusive: row.exact)
            let last = insertionIndex(row.upper, inclusive: false)
            guard first < last else { throw badInput }
            lower[first] = max(lower[first], row.lower)
            let frequency = Double(row.frequency)
            total += frequency
            if last == first + 1 { observed[first] += frequency }
            else { ranges.append((first..<last, frequency)) }
        }
        var p = observed.map { $0 / total }
        if !ranges.isEmpty {
            p = Array(repeating: 1 / Double(ends.count), count: ends.count)
            var converged = false
            for _ in 0..<10_000 {
                try cancellation()
                var cumulative = [0.0]
                for value in p { cumulative.append(cumulative.last! + value) }
                var change = Array(repeating: 0.0, count: ends.count + 1)
                for (range, weight) in ranges {
                    let mass = cumulative[range.upperBound] - cumulative[range.lowerBound]
                    let count = weight / max(Double.leastNormalMagnitude, mass)
                    change[range.lowerBound] += count
                    change[range.upperBound] -= count
                }
                var active = 0.0, error = 0.0
                for i in p.indices {
                    active += change[i]
                    let next = (observed[i] + max(0, active) * p[i]) / total
                    error = max(error, abs(next - p[i]))
                    p[i] = next
                }
                if error < tolerance { converged = true; break }
            }
            guard converged, p.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw SigmaError.invalid("Оценки Тёрнбулла не сошлись.")
            }
        }
        var masses = ends.indices.map { Mass(lower: lower[$0], upper: ends[$0], probability: p[$0]) }
        if uncertainty {
            try assignUncertainty(&masses, probabilities: p, observed: observed, ranges: ranges, total: total,
                                  cancellation: cancellation)
        }
        return masses
    }

    private static func assignUncertainty(_ masses: inout [Mass], probabilities p: [Double], observed: [Double],
                                          ranges: [(Range<Int>, Double)], total: Double,
                                          cancellation: () throws -> Void) throws {
        if ranges.isEmpty {
            var cdf = 0.0
            for i in p.indices {
                cdf = min(1, cdf + p[i])
                masses[i].standardError = sqrt(max(0, p[i] * (1 - p[i])) / total)
                masses[i].survivalError = sqrt(cdf * (1 - cdf) / total)
            }
            return
        }
        var indices = [0], cumulative = [0.0]
        for mass in p {
            indices.append(indices.last! + (mass > 1e-12 ? 1 : 0))
            cumulative.append(cumulative.last! + mass)
        }
        let dimension = indices.last! - 1
        if dimension == 0 {
            for i in masses.indices { masses[i].standardError = 0; masses[i].survivalError = 0 }
            return
        }
        // shortcut: large overlapping samples retain probabilities, use sparse information inversion for their errors.
        guard dimension > 0, dimension <= WorkbookReading.maxCells / dimension else { return }
        var info = MixedMatrix(rows: dimension, columns: dimension)
        // The unknowns are cumulative probabilities. An observed interval contributes a difference of two CDF values.
        func add(_ range: Range<Int>, weight: Double) {
            let right = indices[range.upperBound] - 1
            let left = indices[range.lowerBound] - 1
            guard right > left else { return }
            let mass = cumulative[range.upperBound] - cumulative[range.lowerBound]
            let value = weight / mass / mass
            if right < dimension { info[right, right] += value }
            if left >= 0 {
                info[left, left] += value
                if right < dimension { info[right, left] -= value }
            }
        }
        for (i, weight) in observed.enumerated() where weight > 0 { add(i..<i + 1, weight: weight) }
        for (range, weight) in ranges { add(range, weight: weight) }
        try cancellation()
        guard info.values.allSatisfy(\.isFinite), let inverse = info.inversePositiveDefinite()?.matrix else { return }
        func covariance(_ row: Int, _ col: Int) -> Double {
            (0..<dimension).contains(row) && (0..<dimension).contains(col) ? inverse[row, col] : 0
        }
        for i in masses.indices {
            let left = indices[i] - 1, right = indices[i + 1] - 1
            let a = covariance(left, left), b = covariance(right, right), cross = covariance(right, left)
            if b.isFinite, b >= 0 { masses[i].survivalError = sqrt(b) }
            let variance = a + b - 2 * cross
            if variance.isFinite, variance >= 0 { masses[i].standardError = sqrt(variance) }
        }
    }

    public static func warranty(_ columns: [Column], shipmentsInFirstRow: Bool) throws -> Input {
        let cohorts = shipmentsInFirstRow ? columns.count : columns.count - 1
        guard (1...1_024).contains(cohorts), columns.allSatisfy({ $0.kind == .numeric }) else { throw badWarranty }
        var failures = Array<Int?>(repeating: nil, count: cohorts)
        var survivors = failures
        var total = 0
        func value(in column: Int, row: Int) -> Double? {
            let source = columns[column]
            return row < source.dataRowCount ? source.values[row].number : nil
        }
        for cohort in 0..<cohorts {
            let shipment = shipmentsInFirstRow ? value(in: cohort, row: 0) : value(in: 0, row: cohort)
            guard let shipment else { continue }
            guard let n = Int(exactly: shipment), n >= 0, n <= WorkbookReading.maxCells - total else { throw badWarranty }
            total += n
            var remaining = n
            let periods = cohorts - cohort
            for age in 1...periods {
                let raw = shipmentsInFirstRow ? value(in: cohort, row: age) : value(in: cohort + age, row: cohort)
                guard let returns = Int(exactly: raw ?? 0), (0...remaining).contains(returns) else { throw badWarranty }
                failures[age - 1] = (failures[age - 1] ?? 0) + returns
                remaining -= returns
            }
            survivors[periods - 1] = remaining
        }
        guard total > 0 else { throw badWarranty }
        let lower = (0..<cohorts).map { Cell.number(Double($0)) } + (1...cohorts).map { Cell.number(Double($0)) }
        let upper = (1...cohorts).map { Cell.number(Double($0)) } + Array(repeating: Cell.missing, count: cohorts)
        let frequency = (failures + survivors).map { $0.map { Cell.number(Double($0)) } ?? .missing }
        return Input(lower: Column(id: "", name: "Начало", kind: .numeric, values: lower),
                     upper: Column(id: "", name: "Конец", kind: .numeric, values: upper, storedRowCount: upper.count),
                     frequency: Column(id: "", name: "Частота", kind: .numeric, values: frequency, storedRowCount: frequency.count),
                     warrantySources: columns.map(\.name))
    }

    private static let badWarranty = SigmaError.invalid("Проверьте треугольник возвратов и число отгруженных изделий.")
    private static let badInput = SigmaError.invalid("Проверьте числовые столбцы начала, конца и частот и порядок границ интервалов.")
}
