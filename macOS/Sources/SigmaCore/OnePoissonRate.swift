import Foundation

enum OnePoissonRate {
    static let title = "Интенсивность событий по Пуассону"

    struct Options {
        var confidence = 0.95
        var hypothesis: Double?
        var alternative = Alternative.twoSided
        var normalApproximation = false
    }

    struct Sample {
        let label: String
        let count: Int
        let events: Int

        // Worksheet values and report counts are stored as Doubles.
        private static let maximumCount = 9_007_199_254_740_991

        init(label: String, count: Int, events: Int) throws {
            guard (1...Self.maximumCount).contains(count), (0...Self.maximumCount).contains(events) else {
                throw SigmaError.invalid("Укажите положительный объём выборки и неотрицательное целое число событий.")
            }
            self.label = label
            self.count = count
            self.events = events
        }

        init(_ column: Column, frequency: Column?, group: (column: Column, level: Cell)? = nil,
             cancellation: () throws -> Void) throws {
            guard column.kind == .numeric, frequency.map({ $0.kind == .numeric }) ?? true else {
                throw SigmaError.invalid("Столбцы подсчётов и частот должны быть числовыми.")
            }
            var count = 0
            var total = 0
            for (index, value) in column.values.enumerated() {
                if index.isMultiple(of: 1024) { try cancellation() }
                if let group, index >= group.column.values.count || group.column.values[index] != group.level { continue }
                guard let value = value.number else { continue }
                let weight: Double
                if let frequency {
                    guard index < frequency.values.count, let observedWeight = frequency.values[index].number else { continue }
                    weight = observedWeight
                } else {
                    weight = 1
                }
                guard let events = Int(exactly: value), let repetitions = Int(exactly: weight),
                      (0...Self.maximumCount).contains(events), (0...Self.maximumCount).contains(repetitions) else {
                    throw SigmaError.invalid("События и частоты должны быть неотрицательными целыми числами.")
                }
                let (weighted, overflow) = events.multipliedReportingOverflow(by: repetitions)
                guard !overflow, repetitions <= Self.maximumCount - count, weighted <= Self.maximumCount - total else {
                    throw Statistics.rangeError
                }
                count += repetitions
                total += weighted
            }
            try self.init(label: group?.level.text ?? column.name, count: count, events: total)
        }
    }

    struct Estimate {
        let rate: Double
        let lower: Double?
        let upper: Double?
        let z: Double?
        let p: Double?
    }

    static func report(_ samples: [Sample], lengths: [Double], options: Options,
                       sheet: Worksheet, columns: [String], command: [String],
                       cancellation: () throws -> Void) throws -> AnalysisRun {
        guard lengths.count == 1 || lengths.count == samples.count,
              lengths.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw SigmaError.invalid("Укажите одну длительность или по одной положительной длительности для каждой выборки.")
        }
        guard options.confidence > 0, options.confidence < 1 else {
            throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.")
        }
        if let hypothesis = options.hypothesis, !hypothesis.isFinite || hypothesis <= 0 {
            throw SigmaError.invalid("Укажите положительную интенсивность при H₀.")
        }
        let showsMean = lengths.contains { $0 != 1 }
        var descriptiveRows: [[Cell]] = []
        var testRows: [[Cell]] = []
        func numeric(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        for (index, sample) in samples.enumerated() {
            try cancellation()
            let length = lengths.count == 1 ? lengths[0] : lengths[index]
            let result = try estimate(sample, length: length, options: options)
            var row: [Cell] = [.text(sample.label), .number(Double(sample.count)), .number(Double(sample.events)),
                               .number(result.rate), numeric(result.lower), numeric(result.upper)]
            if showsMean {
                row += [.number(Double(sample.events) / Double(sample.count)),
                        numeric(result.lower.map { $0 * length }), numeric(result.upper.map { $0 * length }),
                        .number(length)]
            }
            descriptiveRows.append(row)
            if options.hypothesis != nil {
                testRows.append([.text(sample.label), numeric(result.z), numeric(result.p)])
            }
        }
        var headers = ["Выборка", "N", "Число событий", "Интенсивность", "Нижняя граница для λ", "Верхняя граница для λ"]
        if showsMean {
            headers += ["Среднее число событий", "Нижняя граница для μ", "Верхняя граница для μ", "Длительность наблюдения"]
        }
        var tables = [
            MinitabProjectTable(section: title, title: "Оценки и доверительные границы",
                                headers: headers, rows: descriptiveRows)
        ]
        var parameters = [options.normalApproximation ? "Нормальное приближение" : "Точный критерий",
                          "Доверие \(options.confidence.formatted(.percent))"]
        if options.normalApproximation && samples.contains(where: { $0.events <= 10 }) {
            parameters.append("Нормальное приближение требует более 10 событий в выборке.")
        }
        if let hypothesis = options.hypothesis {
            parameters += ["H₀ λ = \(hypothesis)", "H₁ λ \(options.alternative.symbol) \(hypothesis)"]
            tables.append(MinitabProjectTable(section: title, title: "Проверка гипотезы",
                                              headers: ["Выборка", "Z", "p-value"], rows: testRows))
        }
        var record = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: samples.map(\.label),
                                 parameters: parameters, metrics: [])
        record.minitabTables = tables
        record.minitabSourceColumns = columns
        record.minitabCommandLines = command
        return record
    }

    private static func estimate(_ sample: Sample, length: Double, options: Options) throws -> Estimate {
        let exposure = Double(sample.count) * length
        guard exposure.isFinite, exposure > 0 else { throw Statistics.rangeError }
        let events = Double(sample.events)
        let rate = events / exposure
        let tail = (1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1)
        let lower: Double?
        let upper: Double?
        if options.normalApproximation {
            let margin = -Statistics.normalQuantile(tail) * (sqrt(events) / exposure)
            lower = options.alternative == .less ? nil : rate - margin
            upper = options.alternative == .greater ? nil : rate + margin
        } else {
            lower = options.alternative == .less ? nil
                : sample.events == 0 ? 0 : try ChiSquare.quantile(tail, df: 2 * events) / 2 / exposure
            upper = options.alternative == .greater ? nil
                : try ChiSquare.quantile(tail, df: 2 * (events + 1), upperTail: true) / 2 / exposure
        }
        guard rate.isFinite, lower?.isFinite != false, upper?.isFinite != false,
              (lower.map { $0 * length }?.isFinite ?? true), (upper.map { $0 * length }?.isFinite ?? true) else {
            throw Statistics.rangeError
        }
        var statistic: Double?
        var p: Double?
        if let hypothesis = options.hypothesis {
            let expected = exposure * hypothesis
            guard expected.isFinite, expected > 0 else { throw Statistics.rangeError }
            if options.normalApproximation {
                let z = (events - expected) / sqrt(expected)
                if z.isFinite { statistic = z }
                switch options.alternative {
                case .twoSided: p = erfc(abs(z) / sqrt(2))
                case .less: p = erfc(-z / sqrt(2)) / 2
                case .greater: p = erfc(z / sqrt(2)) / 2
                }
            } else {
                p = try exactP(events: sample.events, expected: expected, alternative: options.alternative)
            }
        }
        return Estimate(rate: rate, lower: lower, upper: upper, z: statistic, p: p)
    }

    private static func exactP(events: Int, expected: Double, alternative: Alternative) throws -> Double {
        func lowerTail(_ cutoff: Int) throws -> Double {
            try ChiSquare.gammaTails(expected, shape: Double(cutoff) + 1).upper
        }
        func upperTail(_ cutoff: Int) throws -> Double {
            if cutoff == 0 { return 1 }
            return try ChiSquare.gammaTails(expected, shape: Double(cutoff)).lower
        }
        switch alternative {
        case .less: return try lowerTail(events)
        case .greater: return try upperTail(events)
        case .twoSided: break
        }

        let observed = Double(events)
        if observed == expected { return 1 }

        // Compare integer outcomes by log likelihood ratio, including ties in the opposite tail.
        func deviance(_ count: Double) -> Double {
            if count == 0 { return expected }
            let delta = count - expected
            let ratio = delta / expected
            if abs(ratio) < 0.001 {
                return delta * ratio * (0.5 + ratio * (-1.0 / 6 + ratio * (1.0 / 12 - ratio / 20)))
            }
            let logRatio = abs(ratio) <= 0.5 ? log1p(ratio) : log(count) - log(expected)
            return count * logRatio - delta
        }
        let observedDeviance = deviance(observed)
        let threshold = observedDeviance * (1 - 2e-12)
        if observed < expected {
            guard let start = Int(exactly: ceil(expected)), let limit = Int(exactly: ceil(exp(1) * expected)) else {
                throw Statistics.rangeError
            }
            var low = start
            var high = limit
            while low < high {
                let mid = low + (high - low) / 2
                if deviance(Double(mid)) >= threshold { high = mid } else { low = mid + 1 }
            }
            return min(1, try lowerTail(events) + upperTail(low))
        }
        let right = try upperTail(events)
        if expected < threshold { return right }
        var low = 0
        var high = Int(expected)
        while low < high {
            let mid = low + (high - low + 1) / 2
            if deviance(Double(mid)) >= threshold { low = mid } else { high = mid - 1 }
        }
        return min(1, try right + lowerTail(low))
    }
}
