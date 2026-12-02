import Foundation

public enum EstimationParameter: String, CaseIterable {
    case mean = "NMEAN", deviation = "NSTDEV", variance = "NVARIANCE"
    case proportion = "BPROPORTION", rate = "PRATE", poissonMean = "PMEAN"

    public var label: String {
        switch self {
        case .mean: "Среднее (нормальное распределение)"
        case .deviation: "Стандартное отклонение (нормальное распределение)"
        case .variance: "Дисперсия (нормальное распределение)"
        case .proportion: "Доля (биномиальное распределение)"
        case .rate: "Интенсивность (распределение Пуассона)"
        case .poissonMean: "Среднее (распределение Пуассона)"
        }
    }

    public var planningLabel: String {
        switch self {
        case .mean, .deviation: "Стандартное отклонение"
        case .variance: "Дисперсия"
        case .proportion: "Доля"
        case .rate: "Интенсивность"
        case .poissonMean: "Среднее"
        }
    }
}

enum EstimationSampleSize {
    static func calculate(parameter: EstimationParameter, planning: Double, known: Bool, length: Double,
                          confidence: Double, side: Int, sampleSizes: Bool, inputs: [Double], sheet: Worksheet,
                          cancellation: () throws -> Void) throws -> (AnalysisRun, [Cell]) {
        let invalid = SigmaError.invalid("Проверьте плановое значение, доверительную вероятность и параметры расчёта SSCI.")
        guard planning.isFinite, planning > 0, parameter != .proportion || planning < 1,
              length > 0, length.isFinite, confidence > 0, confidence < 1, (-1...1).contains(side),
              !inputs.isEmpty else { throw invalid }
        let tail = (1 - confidence) / (side == 0 ? 2 : 1)
        let minimum = parameter == .variance || parameter == .deviation || (parameter == .mean && !known) ? 2 : 1
        let maximum = 10_000_000
        func margins(_ size: Int) throws -> (lower: Double, upper: Double) {
            try cancellation()
            let n = Double(size), df = n - 1
            let lower: Double, upper: Double
            switch parameter {
            case .mean:
                let critical = known ? -Statistics.normalQuantile(tail) : try StudentT.inverseSurvival(tail, df: df)
                let margin = critical * planning / sqrt(n)
                return (margin, margin)
            case .variance, .deviation:
                let lowerRatio = try df / ChiSquare.quantile(tail, df: df, upperTail: true)
                let upperRatio = try df / ChiSquare.quantile(tail, df: df)
                lower = planning * (parameter == .variance ? lowerRatio : sqrt(lowerRatio))
                upper = planning * (parameter == .variance ? upperRatio : sqrt(upperRatio))
            case .proportion:
                let events = n * planning, failures = n * (1 - planning)
                lower = try ContinuousDistribution.beta.calculate("INVCDF", x: tail, first: events, second: failures + 1, third: 0)
                let complement = try ContinuousDistribution.beta.calculate("INVCDF", x: tail, first: failures, second: events + 1, third: 0)
                upper = 1 - complement
            case .rate, .poissonMean:
                let exposure = n * length, events = planning * exposure
                lower = try ChiSquare.quantile(tail, df: 2 * events) / (2 * exposure)
                upper = try ChiSquare.quantile(tail, df: 2 * (events + 1), upperTail: true) / (2 * exposure)
            }
            guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
            return (planning - lower, upper - planning)
        }
        func limiting(_ bounds: (lower: Double, upper: Double)) -> Double {
            side < 0 ? bounds.lower : (side > 0 ? bounds.upper : max(bounds.lower, bounds.upper))
        }
        let asymmetric = parameter != .mean && side == 0
        var rows = [[Cell]](), estimates = [Cell]()
        for value in inputs {
            guard value.isFinite && value > 0 else { throw invalid }
            if sampleSizes {
                guard let size = Int(exactly: value), (minimum...maximum).contains(size) else { throw invalid }
                let bounds = try margins(size)
                let reported = limiting(bounds)
                rows.append(asymmetric ? [.number(value), .number(bounds.lower), .number(bounds.upper)] : [.number(value), .number(reported)])
                estimates.append(.number(reported))
            } else {
                var lo = minimum, hi = minimum
                while try limiting(margins(hi)) > value {
                    guard hi < maximum else { throw SigmaError.invalid("Требуемый объём выборки превышает 10 000 000.") }
                    lo = hi + 1
                    hi = min(maximum, 2 * hi)
                }
                while lo < hi {
                    let mid = lo + (hi - lo) / 2
                    if try limiting(margins(mid)) <= value { hi = mid } else { lo = mid + 1 }
                }
                let size = Cell.number(Double(lo))
                rows.append([.number(value), size])
                estimates.append(size)
            }
        }
        let headers = sampleSizes
            ? ["Объём выборки"] + (asymmetric ? ["Погрешность до нижней границы", "Погрешность до верхней границы"] : ["Погрешность"])
            : ["Погрешность", "Объём выборки"]
        let interval = side == 0 ? "Двусторонний" : (side < 0 ? "Нижняя граница" : "Верхняя граница")
        var details = [parameter.label, parameter.planningLabel + " = " + Cell.number(planning).text,
                       "Доверительная вероятность = " + Cell.number(100 * confidence).text + "%", interval]
        if parameter == .mean { details.append(known ? "σ известно" : "σ оценено по выборке") }
        if parameter == .rate { details.append("Период наблюдения = " + Cell.number(length).text) }
        var report = AnalysisRun(title: "Объём выборки для оценивания", worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [], parameters: details, metrics: [])
        report.minitabTables = [.init(section: nil, title: nil, headers: headers, rows: rows)]
        report.minitabSourceColumns = []
        return (report, estimates)
    }
}
