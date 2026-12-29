import Foundation

public enum GraphicalSummary {
    public static let title = "Графическая сводка"
    public static let boxTitle = "GSUMMARY BOX"
    public static let intervalSection = "Доверительные интервалы"

    struct Result {
        let report: AnalysisRun
        let medianBounds: [Double?]
        let deviationBounds: [Double?]
    }

    static func reports(sheet: Worksheet, responses: [Column], groups: [Column], confidence: Double,
                        command: String, cancellation: () throws -> Void) throws -> [Result] {
        let sources = responses + groups
        guard !responses.isEmpty, responses.allSatisfy({ $0.kind == .numeric }),
              Set(sources.map(\.id)).count == sources.count, confidence > 0, confidence < 1 else {
            throw SigmaError.invalid("Выберите числовые переменные, отдельные столбцы групп и уровень доверия между 0 и 100%.")
        }
        let medianInterval = MedianInterval.grouped(confidence: confidence)
        var results: [Result] = []
        for response in responses {
            var samples: [[Cell]: [Double]] = [:]
            for (index, value) in response.sampleNumbers.enumerated() {
                if index.isMultiple(of: 1024) { try cancellation() }
                guard let value else { continue }
                let key = groups.map { $0.values.indices.contains(index) ? $0.values[index] : .missing }
                guard !key.contains(.missing) else { continue }
                samples[key, default: []].append(value)
                guard samples.count + results.count <= WorkbookReading.maxArchiveEntries / 4 else { throw Statistics.rangeError }
            }
            guard !samples.isEmpty else { throw SigmaError.invalid("Нет наблюдений для графической сводки.") }
            let keys = samples.keys.sorted { a, b in
                guard let i = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
                let order = groups[i].levelOrder ?? []
                let x = order.firstIndex(of: a[i]) ?? order.count, y = order.firstIndex(of: b[i]) ?? order.count
                return x == y ? Cell.levelPrecedes(a[i], b[i]) : x < y
            }
            for key in keys {
                try cancellation()
                let labels = zip(groups, key).map { "\($0.name) = \($0.displayText(for: $1))" }
                let sorted = samples[key]!.sorted()
                let n = sorted.count
                guard let box = BoxPlotSummary.fit(sorted, whiskersAtObservations: true) else { throw Statistics.rangeError }
                let column = Column(id: response.id, name: response.name, kind: .numeric, values: sorted.map(Cell.number))
                let hist = try HistogramAnalysis.reports(in: sheet, columns: [column], normalFit: .init(), cancellation: cancellation)
                let sample = n > 1 ? try DistributionIdentification.describe(sorted, missing: 0) : nil
                let mean = sample?.mean ?? sorted[0]
                let deviation = sample?.sigma
                let variance = n > 1 ? try? Statistics.reportedVariance(sorted) : nil
                var meanCI: [Double?] = [nil, nil], deviationCI = meanCI, medianCI = meanCI
                if let deviation {
                    let median = try medianInterval(sorted)
                    medianCI = [median.lower, median.upper]
                    if deviation > 0 {
                        let test = try Statistics.oneSample((count: n, mean: mean, stdev: deviation), null: 0, confidence: confidence, alternative: .twoSided)
                        meanCI = [test.lower, test.upper]
                        let tail = (1 - confidence) / 2, df = Double(n - 1)
                        deviationCI = [deviation * sqrt(df / (try ChiSquare.quantile(tail, df: df, upperTail: true))),
                                       deviation * sqrt(df / (try ChiSquare.quantile(tail, df: df)))]
                    } else {
                        meanCI = [mean, mean]
                        deviationCI = [0, 0]
                    }
                }
                let ad = n >= 3 && sorted.first != sorted.last
                    ? try NormalProbabilityPlot.evaluate(sorted: sorted, cancellation: cancellation) : nil
                func cell(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
                let stats: [(String, Double?)] = [
                    ("N", Double(n)), ("Среднее", mean), ("Стандартное отклонение", deviation),
                    ("Дисперсия", variance), ("Асимметрия", sample?.skewness),
                    ("Эксцесс", sample?.kurtosis), ("Минимум", sorted.first), ("Первый квартиль", box.lowerQuartile),
                    ("Медиана", box.median), ("Третий квартиль", box.upperQuartile), ("Максимум", sorted.last),
                    ("Андерсон — Дарлинг (A²)", ad?.statistic)
                ]
                let pBound = ad.map { $0.pValue < 0.005 } ?? false
                let p: Cell = ad.map { .number(pBound ? 0.005 : $0.pValue) } ?? .missing
                let statsTable = MinitabProjectTable(section: nil, title: "Описательная статистика",
                    headers: ["Показатель", "Значение"], rows: stats.map { [.text($0.0), cell($0.1)] } + [[.text(pBound ? "p-value <" : "p-value"), p]])
                let intervals = MinitabProjectTable(section: intervalSection, title: "\((confidence * 100).formatted())%",
                    headers: ["Показатель", "Оценка", "Нижняя граница", "Верхняя граница"],
                    rows: [[.text("Среднее"), .number(mean)] + meanCI.map(cell),
                           [.text("Медиана"), .number(box.median)] + medianCI.map(cell),
                           [.text("Стандартное отклонение"), cell(deviation)] + deviationCI.map(cell)])
                let boxTable = MinitabProjectTable(section: boxTitle, title: response.name,
                    headers: ["Нижний ус", "Q1", "Медиана", "Q3", "Верхний ус", "Выброс"],
                    rows: [[box.low, box.lowerQuartile, box.median, box.upperQuartile, box.high].map(Cell.number) + [.missing]]
                        + box.outliers.map { [.missing, .missing, .missing, .missing, .missing, .number($0)] })
                var parameters = labels
                if n > 1 && variance == nil {
                    parameters.append("Дисперсия выходит за числовой диапазон. Расчёт выполнен по стандартному отклонению.")
                }
                var run = AnalysisRun(title: ([title, response.name] + labels).joined(separator: " · "), worksheet: sheet.name,
                                      worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                      inputs: [response.name], parameters: parameters, metrics: [])
                run.minitabTables = (hist.first?.minitabTables ?? []) + [boxTable, statsTable, intervals]
                run.minitabSourceColumns = [response.id] + groups.map(\.id)
                run.minitabCommandLines = command.components(separatedBy: .newlines)
                results.append(.init(report: run, medianBounds: medianCI, deviationBounds: deviationCI))
            }
        }
        return results
    }
}
