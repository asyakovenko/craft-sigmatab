import Foundation

public enum ControlBoxCox {
    public static let title = "Преобразование Бокса — Кокса"
    public static let section = "BOXCOX PROFILE"
    public static let summarySection = "BOXCOX SUMMARY"

    static func fit(_ columns: [Column], grouping: NormalCapability.Grouping, fixed: Double?,
                    storing: Bool, sheet: Worksheet, command: String, cancellation: () throws -> Void)
        throws -> (AnalysisRun?, [Column]) {
        let layout = try NormalCapabilityDispersion.layout(columns, grouping: grouping)
        let data = try Statistics.observations(layout.data)
        guard !data.isEmpty, data.allSatisfy({ $0 > 0 }) else {
            throw SigmaError.invalid("Для преобразования нужны положительные наблюдения.")
        }
        let lambda: Double
        var report: AnalysisRun?
        if let fixed {
            guard (-5...5).contains(fixed), storing else { throw SigmaError.invalid("Укажите λ от −5 до 5 и столбец для сохранения.") }
            lambda = fixed
        } else {
            let center = try Statistics.center(data.map(log))
            let geometric = exp(center)
            var profile = [Double: Double]()
            func sigma(_ l: Double) throws -> Double {
                if let value = profile[l] { return value }
                let estimate = try NormalCapabilityDispersion.estimate(layout, transform: {
                    let v = log($0) - center
                    return l == 0 ? v : expm1(l * v) / l
                }, method: layout.individuals ? .averageMovingRange : .pooled, options: .init(), cancellation: cancellation)
                // The chart uses the full-precision d2 for a moving range of two.
                let scale = layout.individuals ? NormalCapabilityDispersion.rangeConstants(2).d2 * sqrt(.pi) / 2 : 1
                let value = estimate.sigma * geometric * scale
                guard value.isFinite, value > 0 else { throw Statistics.rangeError }
                profile[l] = value
                return value
            }
            var lo = -5.0, hi = 5.0
            _ = try sigma(lo)
            _ = try sigma(hi)
            let ratio = (sqrt(5.0) - 1) / 2
            var a = hi - ratio * (hi - lo), b = lo + ratio * (hi - lo)
            while hi - lo > 1e-7 {
                if try sigma(a) <= sigma(b) {
                    hi = b; b = a; a = hi - ratio * (hi - lo)
                } else {
                    lo = a; a = b; b = lo + ratio * (hi - lo)
                }
            }
            let points = profile.sorted { $0.key < $1.key }
            guard let best = points.min(by: { $0.value < $1.value }) else { throw Statistics.rangeError }
            let limit = best.value * exp(3.841458820694124 / (2 * Double(data.count)))
            guard limit.isFinite else { throw Statistics.rangeError }
            var lower: Double?, upper: Double?
            for (left, right) in zip(points, points.dropFirst()) where (left.value > limit) != (right.value > limit) {
                let cross = left.key + (right.key - left.key) * ((limit - left.value) / (right.value - left.value))
                if cross < best.key { lower = cross } else { upper = cross }
            }
            let rounded = TimeSeriesBoxCox.rounded(best.key)
            let canRound = ((lower ?? -5)...(upper ?? 5)).contains(rounded)
            lambda = canRound ? rounded : best.key
            var metrics = [AnalysisMetric("Оценка λ", best.key), AnalysisMetric("Предел σ", limit)]
            if let lower { metrics.append(.init("Нижняя граница 95%", lower)) }
            if let upper { metrics.append(.init("Верхняя граница 95%", upper)) }
            if canRound { metrics.append(.init("Округлённое λ", rounded)) }
            let names = columns.map(\.name)
            var run = AnalysisRun(title: title + " · " + names.joined(separator: ", "), worksheet: sheet.name,
                                  worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: names, metrics: [])
            run.minitabTables = [.init(section: section, title: title, headers: ["λ","σ"],
                                       rows: points.map { [.number($0.key), .number($0.value)] }),
                                 .init(section: summarySection, title: "Оценка параметра", headers: ["Показатель","Значение"],
                                       rows: metrics.map { [.text($0.name), .number($0.value)] })]
            run.minitabSourceColumns = columns.map(\.id)
            if case .identifiers(let id) = grouping { run.minitabSourceColumns?.append(id.id) }
            run.minitabCommandLines = command.components(separatedBy: .newlines)
            report = run
        }
        let output: [Column] = try storing ? columns.map { source in
            let cells: [Cell] = try source.sampleNumbers.enumerated().map { i, x in
                if i.isMultiple(of: 1024) { try cancellation() }
                guard let x else { return .missing }
                let y = lambda == 0 ? log(x) : pow(x, lambda)
                guard y.isFinite else { throw Statistics.rangeError }
                return .number(y)
            }
            return Column(id: source.id, name: source.name, kind: .numeric, values: cells)
        } : []
        return (report, output)
    }
}
