import Foundation

enum TwoPoissonRates {
    static let title = "Сравнение пуассоновских интенсивностей"

    struct Options {
        var lengths = [1.0]
        var confidence = 0.95
        var alternative = Alternative.twoSided
        var difference = 0.0
        var pooled = false
    }

    private struct Comparison {
        let difference: Double
        let lower: Double?
        let upper: Double?
        let z: Double?
        let normalP: Double?
        let exactP: Double?
    }

    static func report(_ first: OnePoissonRate.Sample, _ second: OnePoissonRate.Sample, options: Options,
                       sheet: Worksheet, columns: [String], command: [String]) throws -> AnalysisRun {
        guard (1...2).contains(options.lengths.count), options.lengths.allSatisfy({ $0 > 0 && $0.isFinite }),
              options.confidence > 0, options.confidence < 1, options.difference.isFinite else {
            throw SigmaError.invalid("Укажите положительные длительности, конечную разность при H₀ и уровень доверия между 0 и 100%.")
        }
        guard !options.pooled || options.difference == 0 else {
            throw SigmaError.invalid("Объединённая оценка доступна при нулевой разности в гипотезе.")
        }
        let firstLength = options.lengths[0]
        let secondLength = options.lengths.last ?? firstLength
        let n1 = Double(first.count), n2 = Double(second.count)
        let exposure1 = n1 * firstLength, exposure2 = n2 * secondLength
        let rate = try compare(first.events, second.events, exposure1, exposure2, null: options.difference, options: options)
        let showsMean = firstLength != 1 || secondLength != 1
        let meanNull = options.difference * firstLength
        let mean = showsMean
            ? try compare(first.events, second.events, n1, n2, null: meanNull, options: options)
            : nil

        func numeric(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        var headers = ["Выборка", "N", "Число событий", "Интенсивность"]
        if showsMean { headers += ["Среднее число событий", "Длительность наблюдения"] }
        let sampleRows: [[Cell]] = zip([first, second], [firstLength, secondLength]).map { sample, length in
            let count = Double(sample.count), events = Double(sample.events)
            var row: [Cell] = [.text(sample.label), .number(count), .number(events), .number(events / (count * length))]
            if showsMean { row += [.number(events / count), .number(length)] }
            return row
        }
        var differences: [[Cell]] = []
        var tests: [[Cell]] = []
        func add(_ comparison: Comparison, for label: String) {
            differences.append([.text(label), .number(comparison.difference), numeric(comparison.lower), numeric(comparison.upper)])
            if let p = comparison.exactP {
                tests.append([.text(label), .text("Точный условный"), .missing, .number(p)])
            }
            let method = options.pooled ? "Нормальное приближение с объединением" : "Нормальное приближение"
            tests.append([.text(label), .text(method), numeric(comparison.z), numeric(comparison.normalP)])
        }
        add(rate, for: "Интенсивность")
        if let mean { add(mean, for: "Среднее число событий") }
        let tables = [
            MinitabProjectTable(section: title, title: "Выборки", headers: headers, rows: sampleRows),
            MinitabProjectTable(section: title, title: "Оценка разности",
                                headers: ["Показатель", "Разность", "Нижняя граница", "Верхняя граница"], rows: differences),
            MinitabProjectTable(section: title, title: "Проверка гипотезы",
                                headers: ["Показатель", "Метод", "Z", "p-value"], rows: tests)
        ]
        var parameters = ["H₀ λ₁ − λ₂ = \(options.difference)",
                          "H₁ λ₁ − λ₂ \(options.alternative.symbol) \(options.difference)",
                          "Доверие \(options.confidence.formatted(.percent))"]
        if showsMean {
            parameters += ["H₀ μ₁ − μ₂ = \(meanNull)", "H₁ μ₁ − μ₂ \(options.alternative.symbol) \(meanNull)"]
        }
        var result = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [first.label, second.label],
                                 parameters: parameters, metrics: [])
        result.minitabTables = tables
        result.minitabSourceColumns = columns
        result.minitabCommandLines = command
        return result
    }

    private static func compare(_ first: Int, _ second: Int, _ exposure1: Double, _ exposure2: Double,
                                null: Double, options: Options) throws -> Comparison {
        guard exposure1 > 0, exposure2 > 0, exposure1.isFinite, exposure2.isFinite, null.isFinite else {
            throw Statistics.rangeError
        }
        let a = Double(first), b = Double(second)
        let estimate = a / exposure1 - b / exposure2
        let separateSE = hypot(sqrt(a) / exposure1, sqrt(b) / exposure2)
        // The pooled estimate (a + b) / (exposure1 + exposure2) simplifies in the standard error.
        let testSE = options.pooled ? sqrt(a + b) / sqrt(exposure1) / sqrt(exposure2) : separateSE
        let tail = (1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1)
        let margin = -Statistics.normalQuantile(tail) * separateSE
        let lower = options.alternative == .less ? nil : estimate - margin
        let upper = options.alternative == .greater ? nil : estimate + margin
        guard estimate.isFinite, testSE.isFinite, lower?.isFinite != false, upper?.isFinite != false else {
            throw Statistics.rangeError
        }
        let z = testSE > 0 ? (estimate - null) / testSE : nil
        let normalP = z.map { score in
            switch options.alternative {
            case .twoSided: erfc(abs(score) / sqrt(2))
            case .less: erfc(-score / sqrt(2)) / 2
            case .greater: erfc(score / sqrt(2)) / 2
            }
        }
        var exactP: Double?
        if options.difference == 0 {
            // Conditional on the total, the first count is binomial with exposure-weighted probability.
            let scale = max(exposure1, exposure2)
            let left = exposure1 / scale, right = exposure2 / scale
            let p = left / (left + right)
            let q = right / (left + right)
            let lowerP = second == 0 ? 1 : try StudentT.regularizedBeta(q, a: b, b: a + 1)
            let upperP = first == 0 ? 1 : try StudentT.regularizedBeta(p, a: a, b: b + 1)
            switch options.alternative {
            case .twoSided: exactP = min(1, 2 * min(lowerP, upperP))
            case .less: exactP = lowerP
            case .greater: exactP = upperP
            }
        }
        return Comparison(difference: estimate, lower: lower, upper: upper, z: z?.isFinite == true ? z : nil,
                          normalP: normalP, exactP: exactP)
    }
}
