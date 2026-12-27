import Foundation

enum OneSampleZ {
    static let title = "Одновыборочный Z-тест"

    struct Options {
        let sigma: Double
        let confidence: Double
        let alternative: Alternative
        let hypothesis: Double?
    }

    struct Result {
        let count: Int
        let mean: Double
        let stdev: Double?
        let standardError: Double
        let lower: Double?
        let upper: Double?
        let z: Double?
        let p: Double?

        func report(options: Options, sheet: Worksheet, column: String?, label: String,
                    command: [String], plots: TTestPlots?) -> AnalysisRun {
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            var parameters = ["Известное стандартное отклонение σ = \(options.sigma)",
                              "Доверие \(options.confidence.formatted(.percent))"]
            var tables = [MinitabProjectTable(
                section: title, title: "Оценка среднего",
                headers: ["N", "Среднее", "Стандартное отклонение выборки", "Стандартная ошибка",
                          "Нижняя граница", "Верхняя граница"],
                rows: [[.number(Double(count)), .number(mean), number(stdev), .number(standardError),
                        number(lower), number(upper)]])]
            if let reference = options.hypothesis {
                parameters += ["H₀ μ = \(reference)", "H₁ μ \(options.alternative.symbol) \(reference)"]
                tables.append(.init(section: title, title: "Проверка гипотезы", headers: ["Z", "p-value"],
                                    rows: [[number(z), number(p)]]))
            }
            var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: [label], parameters: parameters, metrics: [])
            run.minitabTables = tables
            run.minitabSourceColumns = column.map { [$0] } ?? []
            run.minitabCommandLines = command
            run.tTestPlots = plots
            return run
        }
    }

    static func estimate(count: Int, mean: Double, residual: Double = 0, stdev: Double?, options: Options) throws -> Result {
        guard count > 0, mean.isFinite else { throw SigmaError.invalid("Укажите положительный объём выборки и конечное среднее.") }
        let se = options.sigma / sqrt(Double(count))
        let alpha = 1 - options.confidence
        let tail = options.alternative == .twoSided ? alpha / 2 : alpha
        let margin = -Statistics.normalQuantile(tail) * se
        let lower = options.alternative == .less ? nil : mean + (residual - margin)
        let upper = options.alternative == .greater ? nil : mean + (residual + margin)
        guard se.isFinite, se > 0, lower?.isFinite != false, upper?.isFinite != false else { throw Statistics.rangeError }
        let z = options.hypothesis.map { ((mean - $0) + residual) / se }
        let p = z.map { score in
            switch options.alternative {
            case .twoSided: erfc(abs(score) / sqrt(2))
            case .less: erfc(-score / sqrt(2)) / 2
            case .greater: erfc(score / sqrt(2)) / 2
            }
        }
        return Result(count: count, mean: mean, stdev: stdev, standardError: se,
                      lower: lower, upper: upper, z: z?.isFinite == true ? z : nil, p: p)
    }
}
