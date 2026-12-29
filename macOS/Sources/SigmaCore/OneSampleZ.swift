import Foundation

enum OneSampleZ {
    static let title = "Одновыборочный Z-тест"

    private static let settingsSection = "Craft SigmaTab · ONEZ"
    private static let estimateHeaders = ["N", "Среднее", "Стандартное отклонение выборки", "Стандартная ошибка",
                                          "Нижняя граница", "Верхняя граница"]

    static func exportSettings(_ report: AnalysisRun) -> MinitabProjectTable? {
        guard report.title == title, report.inputs.count == 1, [2, 4].contains(report.parameters.count)
        else { return nil }
        return .init(section: settingsSection, title: "Параметры теста", headers: ["Тип", "Описание"],
                     rows: [[.text("Вход"), .text(report.inputs[0])]]
                         + report.parameters.map { [.text("Параметр"), .text($0)] })
    }

    static func savedDetails(in tables: [MinitabProjectTable]) -> (inputs: [String], parameters: [String], settings: MinitabProjectTable?)? {
        let estimates = tables.filter { $0.section == title && $0.title == "Оценка среднего" && $0.headers == estimateHeaders }
        let tests = tables.filter { $0.section == title && $0.title == "Проверка гипотезы" && $0.headers == ["Z", "p-value"] }
        let candidates = tables.filter { $0.section == settingsSection }
        guard estimates.count == 1, tests.count <= 1,
              (estimates + tests).allSatisfy({ $0.rows.count == 1 && (try? $0.validate()) != nil }),
              candidates.count == 1, let settings = candidates.first, settings.title == "Параметры теста",
              settings.headers == ["Тип", "Описание"], settings.rows.count == (tests.isEmpty ? 3 : 5),
              (try? settings.validate()) != nil, settings.rows[0][0] == .text("Вход"),
              case .text(let label) = settings.rows[0][1] else { return nil }
        var parameters = [String]()
        for row in settings.rows.dropFirst() {
            guard row[0] == .text("Параметр"), case .text(let value) = row[1] else { return nil }
            parameters.append(value)
        }
        return ([label], parameters, settings)
    }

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
                headers: estimateHeaders,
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
        let critical = -Statistics.normalQuantile(tail)
        let lower = options.alternative == .less ? nil :
            Statistics.confidenceLimit(mean, residual: residual, multiple: -critical, se: se)
        let upper = options.alternative == .greater ? nil :
            Statistics.confidenceLimit(mean, residual: residual, multiple: critical, se: se)
        guard se.isFinite, se > 0, lower?.isFinite != false, upper?.isFinite != false else { throw Statistics.rangeError }
        let z = try options.hypothesis.map { try Statistics.testStatistic(mean, null: $0, residual: residual, se: se) }
        let p = z.map { score in
            switch options.alternative {
            case .twoSided: erfc(abs(score) / sqrt(2))
            case .less: erfc(-score / sqrt(2)) / 2
            case .greater: erfc(score / sqrt(2)) / 2
            }
        }
        return Result(count: count, mean: mean, stdev: stdev, standardError: se,
                      lower: lower, upper: upper, z: z, p: p)
    }
}
