import Foundation

extension AnalysisMetric {
    public var reportText: String {
        // Preserve distinct estimates, endpoints and adjacent p-values after a large shift.
        let precise = name == "Оценка" || name == "Нижняя граница ДИ" || name == "Верхняя граница ДИ" || name == "p-value"
        return Self.reportText(value, precise: precise)
    }

    public static func reportText(_ value: Double, precise: Bool) -> String {
        let scientific = value != 0 && (abs(value) < 0.001 || abs(value) >= 1e17)
        let digits = precise ? 17 : (scientific ? 8 : 10)
        let style = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...digits))
        return value.formatted(scientific ? style.notation(.scientific) : style)
    }
}

public enum ResultOutputExport {
    public static let tablesHeading = "Таблицы результата"

    public enum Source: Sendable { case current, changed, removed }
    public enum Part: Equatable, Sendable {
        case text(String)
        case preformatted(String)
        case graph(MinitabProjectGraph)
        case categoryGraph(MinitabProjectGraph)
        case histogramGraph(MinitabProjectGraph)
        case histogram([HistogramBin])
        case fittedHistogram(MinitabProjectTable)
        case dotFigure([MinitabProjectTable])
        case marginalPlot([MinitabProjectTable])
        case bubblePlot([MinitabProjectTable])
        case binnedScatter([MinitabProjectTable])
        case correlogram([MinitabProjectTable])
        case parallelCoordinates([MinitabProjectTable])
        case symmetryPlot(MinitabProjectTable, MinitabProjectTable)
        case variability([MinitabProjectTable])
        case twoVarianceSummary(TwoVarianceSummary)
        case fishbone([MinitabProjectTable])
        case areaGraph(TimeSeriesPlot.Result)
        case timeSeriesGraph(TimeSeriesPlot.Result)
        case ecdf([MinitabProjectTable])
        case correlationPlot([MinitabProjectTable])
        case table(MinitabProjectTable)
        case displayedTable(MinitabProjectTable)
        case triangularTable(MinitabProjectTable)
        case stemTable(MinitabProjectTable)
        case controlChart(ControlChartSeries)
        case normalityPlot(NormalityTest)
        case tTestPlots(TTestPlots)
        case metrics([AnalysisMetric])
    }

    public static func reportFigure(_ run: AnalysisRun) -> Part? {
        guard let parts = try? prepare(run, source: .current) else { return nil }
        let figures = parts.filter {
            switch $0 {
            case .ecdf, .marginalPlot, .binnedScatter, .twoVarianceSummary: true
            default: false
            }
        }
        return figures.count == 1 ? figures[0] : nil
    }

    /// Plain text for copying session output: one line per block or table row, cells separated by tabs.
    /// Graphic parts are omitted. Returns text without a trailing newline.
    public static func plainText(_ run: AnalysisRun, source: Source = .current) throws -> String {
        var lines: [String] = []
        func appendTable(_ table: MinitabProjectTable, missing: String = "—",
                         hidesUpperTriangle: Bool = false) throws {
            for block in try ResultTableExport.blocks(for: run.inferenceDisplayTable(table), missing: missing,
                                                      hidesUpperTriangle: hidesUpperTriangle) {
                switch block {
                case .text(let text), .preformatted(let text):
                    lines.append(text)
                case .table(let rows):
                    lines.append(contentsOf: rows.map { $0.joined(separator: "\t") })
                case .headedTable(let headers, let rows):
                    lines.append(headers.joined(separator: "\t"))
                    lines.append(contentsOf: rows.map { $0.joined(separator: "\t") })
                case .image:
                    break
                }
            }
        }
        for part in try prepare(run, source: source) {
            switch part {
            case .text(let text), .preformatted(let text):
                lines.append(text)
            case .table(let table):
                try appendTable(table)
            case .displayedTable(let table):
                try appendTable(table, missing: "*")
            case .triangularTable(let table):
                try appendTable(table, hidesUpperTriangle: true)
            case .stemTable(let table):
                try appendTable(table)
            case .metrics(let metrics):
                for metric in metrics {
                    lines.append([metric.name, metric.reportText].joined(separator: "\t"))
                }
            default:
                break
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func prepare(_ run: AnalysisRun, source: Source) throws -> [Part] {
        let verb = run.minitabCommandLines?.first?.prefix(while: { $0.isLetter }).uppercased() ?? ""
        if let charts = run.controlCharts, let lines = run.minitabCommandLines,
           ControlChartTables.isShortRun(lines) || ControlChartKind.attributeKind(command: verb) != nil ||
           ControlCharts.MeasurementMethod.allCases.contains(where: { verb.count >= 4 && $0.rawValue.hasPrefix(verb) }) ||
           TimeWeightedCharts.Method(rawValue: verb) != nil {
            let summaries = ["Границы по стадиям", "Стадии процесса", ControlChartTables.laneySigmaTitle]
            guard let tables = run.minitabTables, !charts.isEmpty, run.metrics.allSatisfy({ $0.value.isFinite }),
                  ControlChartTables.restore(tables: tables, lines: lines) == charts,
                  tables.filter({ !summaries.contains($0.title ?? "") }) == charts.map(ControlChartTables.table) else {
                throw SigmaError.invalid("Не удалось подтвердить соответствие контрольной карты и таблицы точек.")
            }
            var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                        worksheetRevision: run.worksheetRevision, inputs: run.inputs, parameters: run.parameters,
                                        metrics: run.metrics, controlCharts: charts)
            supported.id = run.id
            supported.minitabCommandLines = lines
            supported.minitabSourceColumns = run.minitabSourceColumns
            supported.minitabTables = tables
            guard supported == run else { throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.") }
            var parts = header(run, source: source)
            if !run.metrics.isEmpty { parts.append(.metrics(run.metrics)) }
            parts += charts.map(Part.controlChart)
            parts += tables.map(Part.table)
            return parts
        }
        if SeriesTransforms.lagSettings(run) != nil { return header(run, source: source, includeInputs: false) }
        if let text = run.minitabOutputText, !text.isEmpty,
           (run.title == "Примечание" && text.count == 1) || run.title.hasPrefix("Выполнение Exec — ") ||
           run.title == SessionCommands.writeTitle {
            var note = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                   worksheetRevision: run.worksheetRevision, inputs: [], metrics: [])
            note.id = run.id
            note.minitabOutputText = text
            if note == run {
                let heading = header(run, source: source, includeInputs: false)
                if run.title == SessionCommands.writeTitle {
                    return heading + [.preformatted(text.joined(separator: "\n"))]
                }
                return heading + text.map(Part.text)
            }
        }
        if run.title == DescriptiveStatistics.title, run.minitabCommandLines == nil, run.inputs.count == 1,
           run.parameters.isEmpty, !run.metrics.isEmpty, run.metrics.allSatisfy({ $0.value.isFinite }) {
            var displayed = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                        worksheetRevision: run.worksheetRevision, inputs: run.inputs, metrics: run.metrics)
            displayed.id = run.id
            if displayed == run { return header(run, source: source) + [.metrics(run.metrics)] }
        }
        if run.title == TwoVariances.title, verb.count >= 4, "TWOVARIANCES".hasPrefix(verb) {
            return try twoVariances(run, source: source)
        }
        if let area = run.timeSeriesPlot, area.options.area != nil {
            guard verb.count >= 4 && "ARGRAPH".hasPrefix(verb), run.parameters.isEmpty, run.metrics.isEmpty,
                  run.minitabTables?.isEmpty != false, run.minitabGraphs == nil, (try? area.validate()) != nil else {
                throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
            }
            var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                        worksheetRevision: run.worksheetRevision, inputs: run.inputs,
                                        parameters: run.parameters, metrics: [], timeSeriesPlot: area)
            supported.id = run.id
            supported.minitabCommandLines = run.minitabCommandLines
            supported.minitabSourceColumns = run.minitabSourceColumns
            supported.minitabTables = run.minitabTables
            supported.minitabGraphCommand = run.minitabGraphCommand
            guard supported == run else { throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.") }
            return header(run, source: source) + [.areaGraph(area)]
        }
        if let plot = run.timeSeriesPlot, plot.options.area == nil {
            var parameters = plot.grouping.isEmpty ? [] : ["Группировка · " + plot.grouping.joined(separator: ", ")]
            if plot.smoothers?.contains(where: \.interpolated) == true { parameters.append("LOWESS с интерполяцией между локальными оценками") }
            let command = plot.options.categoricalLinePlot == true ? "LPLOT" : "TSPLOT"
            guard (verb.isEmpty || (verb.count >= 4 && command.hasPrefix(verb))), run.parameters == parameters,
                  run.metrics.isEmpty, run.minitabTables?.isEmpty != false, run.minitabGraphs == nil, (try? plot.validate()) != nil else {
                throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
            }
            var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                        worksheetRevision: run.worksheetRevision, inputs: run.inputs,
                                        parameters: run.parameters, metrics: [], timeSeriesPlot: plot)
            supported.id = run.id
            supported.minitabCommandLines = run.minitabCommandLines
            supported.minitabSourceColumns = run.minitabSourceColumns
            supported.minitabTables = run.minitabTables
            supported.minitabGraphCommand = run.minitabGraphCommand
            guard supported == run else { throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.") }
            return header(run, source: source) + [.timeSeriesGraph(plot)]
        }
        if run.minitabTables?.isEmpty != false, !run.histogram.isEmpty {
            let bins = run.histogram
            let valid = bins.count <= 2_048 && bins.allSatisfy { bin in
                bin.lower.isFinite && bin.upper.isFinite && bin.lower < bin.upper && bin.count >= 0
                    && (bin.upper - bin.lower).isFinite
            } && zip(bins, bins.dropFirst()).allSatisfy { $0.upper == $1.lower }
                && bins.reduce(0) { $0 + min($1.count, WorkbookReading.maxCells + 1) } <= WorkbookReading.maxCells
                && run.metrics.allSatisfy { $0.value.isFinite }
            var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                        worksheetRevision: run.worksheetRevision, inputs: run.inputs,
                                        parameters: run.parameters, metrics: run.metrics, histogram: bins)
            supported.id = run.id
            supported.minitabCommandLines = run.minitabCommandLines
            supported.minitabSourceColumns = run.minitabSourceColumns
            supported.minitabTables = run.minitabTables
            supported.minitabGraphCommand = run.minitabGraphCommand
            guard valid && supported == run else {
                throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
            }
            var parts = header(run, source: source)
            parts.append(.histogram(bins))
            if !run.metrics.isEmpty { parts.append(.metrics(run.metrics)) }
            return parts
        }
        let surface = ResponseSurfaceAnalysis.Report(run)
        let reliability = MinitabProjectOutput.ReliabilitySnapshot(run)
        let study = reliability?.isStudy == true ? reliability : nil
        let reports: [any TabularReport] = [run.oneSampleNonparametric as (any TabularReport)?,
                                             run.rankTest, run.friedman, run.generalizedPrediction, run.mixedPrediction,
                                             run.adf, run.boxCoxTimeSeries, run.toleranceIntervals,
                                             run.attributeCapability,
                                             run.nonparametricCapability,
                                             run.nonnormalCapability,
                                             run.johnson, run.distributionIdentification, run.automatedCapability,
                                             run.attributeGage, run.expandedGage,
                                             study, surface, run.surfacePlot, run.binaryFactorialAnalysis?.tabularFactorial,
                                             MinitabProjectOutput.MultivariateSnapshot(run),
                                             run.acceptanceSampling, run.variableAcceptanceSampling, run.acceptanceDecision].compactMap { $0 }
        if !reports.isEmpty || run.seriesCorrelations != nil || run.kMeans != nil {
            var tables: [MinitabProjectTable]
            switch (reports.first, run.seriesCorrelations, run.kMeans) {
            case (let report?, nil, nil) where reports.count == 1:
                try report.validate()
                tables = report.exportTables
            case (nil, let report?, nil):
                tables = try report.exportTables()
            case (nil, nil, let report?):
                tables = try report.exportTables()
            default:
                throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
            }
            var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                        worksheetRevision: run.worksheetRevision, inputs: run.inputs,
                                        parameters: run.parameters, metrics: [], regression: surface?.fit, mixedPrediction: run.mixedPrediction,
                                        rankTest: run.rankTest, friedman: run.friedman,
                                        oneSampleNonparametric: run.oneSampleNonparametric,
                                        generalizedPrediction: run.generalizedPrediction,
                                        principalComponents: run.principalComponents,
                                        principalComponentsPlot: run.principalComponentsPlot,
                                        factorAnalysis: run.factorAnalysis, factorPlot: run.factorPlot,
                                        factorDetail: run.factorDetail, factorSorted: run.factorSorted,
                                        factorCutoff: run.factorCutoff, clustering: run.clustering,
                                        kMeans: run.kMeans, discriminant: run.discriminant,
                                        itemAnalysis: run.itemAnalysis,
                                        correspondence: run.correspondence,
                                        multipleCorrespondence: run.multipleCorrespondence,
                                        seriesCorrelations: run.seriesCorrelations,
                                        adf: run.adf, boxCoxTimeSeries: run.boxCoxTimeSeries,
                                        attributeCapability: run.attributeCapability,
                                        nonparametricCapability: run.nonparametricCapability,
                                        nonnormalCapability: run.nonnormalCapability,
                                        johnson: run.johnson,
                                        distributionIdentification: run.distributionIdentification,
                                        automatedCapability: run.automatedCapability,
                                        attributeGage: run.attributeGage,
                                        expandedGage: run.expandedGage,
                                        toleranceIntervals: run.toleranceIntervals,
                                        acceptanceSampling: run.acceptanceSampling, variableAcceptanceSampling: run.variableAcceptanceSampling,
                                        acceptanceDecision: run.acceptanceDecision,
                                        warrantyPrediction: study?.warranty, repairableGrowth: study?.repairable,
                                        parametricGrowth: study?.parametric, probit: study?.probit, lifeRegression: study?.life,
                                        coxRegression: study?.cox, binaryFactorialAnalysis: run.binaryFactorialAnalysis?.tabularFactorial)
            supported.surfacePlot = run.surfacePlot
            surface?.restoreDesign(in: &supported)
            supported.id = run.id
            supported.minitabCommandLines = run.minitabCommandLines
            supported.minitabSourceColumns = run.minitabSourceColumns
            supported.minitabGraphCommand = run.minitabGraphCommand
            if run.generalizedPrediction != nil || run.mixedPrediction != nil, let saved = run.minitabTables {
                try saved.forEach { try $0.validate() }
                supported.minitabTables = saved
                if let batch = run.generalizedPrediction, saved.contains(where: batch.matchesStabilityTable) {
                    tables = saved
                } else {
                    tables = saved + tables.filter { !saved.contains($0) }
                }
            }
            guard supported == run else { throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.") }
            return header(run, source: source) + tables.map(Part.table)
        }
        let standaloneTables = run.minitabTables ?? []
        let metricTable = standaloneTables.count == 1 && standaloneTables[0].section == nil && standaloneTables[0].title == nil
            && standaloneTables[0].headers == ["Показатель", "Значение"]
            && (try? standaloneTables[0].validate()) != nil
            && standaloneTables[0].rows.allSatisfy { row in
                if case .text = row[0] { return row[1].number?.isFinite == true }; return false
            }
        if (standaloneTables.isEmpty || metricTable), let graphs = run.minitabGraphs, !graphs.isEmpty {
            let supportedGraphs = graphs.allSatisfy { graph in
                if graph.marginalHistogram == true {
                    var expected = MinitabProjectGraph(title: graph.title)
                    expected.xy = graph.xy
                    expected.histograms = graph.histograms
                    expected.marginalHistogram = true
                    return !metricTable && graph.isValid && expected == graph && MarginalPlot(importedGraph: graph) != nil
                }
                var expected = MinitabProjectGraph(title: graph.title)
                expected.bars = graph.bars
                expected.heatmap = graph.heatmap
                expected.histograms = graph.histograms
                expected.boxplots = graph.boxplots
                expected.individualValuePlots = graph.individualValuePlots
                expected.probabilityPlots = graph.probabilityPlots
                expected.timeSeries = graph.timeSeries
                expected.ecdfTables = graph.ecdfTables
                expected.distributionPlot = graph.distributionPlot
                let shapes = [graph.bars != nil, graph.heatmap != nil, graph.histograms != nil,
                              graph.boxplots != nil, graph.individualValuePlots != nil, graph.timeSeries != nil,
                              graph.probabilityPlots != nil, graph.ecdfTables != nil, graph.distributionPlot != nil].filter { $0 }.count
                let single = (graph.histograms?.count ?? 1) == 1 && (graph.boxplots?.count ?? 1) == 1
                    && (graph.individualValuePlots?.count ?? 1) == 1 && (graph.probabilityPlots?.count ?? 1) == 1
                return graph.isValid && expected == graph && shapes == 1 && single
                    && (!metricTable || graph.histograms != nil)
            }
            var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                        worksheetRevision: run.worksheetRevision, inputs: run.inputs,
                                        parameters: run.parameters, metrics: [])
            supported.id = run.id
            supported.minitabCommandLines = run.minitabCommandLines
            supported.minitabSourceColumns = run.minitabSourceColumns
            supported.minitabTables = run.minitabTables
            supported.minitabGraphs = run.minitabGraphs
            supported.minitabGraphCommand = run.minitabGraphCommand
            if graphs.allSatisfy({ $0.timeSeries != nil || $0.ecdfTables != nil || $0.distributionPlot != nil }) {
                supported.minitabOutputText = run.minitabOutputText
            }
            if graphs.count == 1, standaloneTables.isEmpty, supported == run,
               let plot = importedScatter(graphs[0], verb: verb) {
                var parts = header(run, source: source)
                if !graphs[0].title.isEmpty && graphs[0].title != run.title { parts.append(.text(graphs[0].title)) }
                parts.append(plot)
                return parts
            }
            guard supportedGraphs && supported == run else {
                throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
            }
            var parts = header(run, source: source)
            parts.append(contentsOf: graphs.map { graph in
                if let tables = graph.ecdfTables { return .ecdf(tables) }
                if graph.marginalHistogram == true { return .graph(graph) }
                if graph.histograms != nil { return .histogramGraph(graph) }
                if graph.boxplots != nil || graph.individualValuePlots != nil { return .categoryGraph(graph) }
                return .graph(graph)
            })
            if metricTable {
                parts.append(.text(tablesHeading))
                parts.append(.table(standaloneTables[0]))
            }
            parts.append(contentsOf: (supported.minitabOutputText ?? []).map(Part.text))
            return parts
        }
        guard let tables = run.minitabTables, !tables.isEmpty else {
            throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
        }
        for table in tables { try table.validate() }
        let isDescribe = run.title == DescriptiveStatistics.title && verb.count >= 4 && "DESCRIBE".hasPrefix(verb)
            && tables.count == 1 && tables[0].section == nil && tables[0].title == nil
        let crossTabTitles = Set(CrossTabulation.Display.allCases.map(\.title) +
                                 ["Проверка гипотезы о независимости", "Малые ожидаемые частоты"])
        let isCrossTab = run.title == CrossTabulation.title && verb.count >= 4 && "XTABS".hasPrefix(verb)
            && run.parameters.isEmpty && run.minitabGraphs == nil
            && tables.allSatisfy { $0.section == CrossTabulation.title && $0.title.map(crossTabTitles.contains) == true }
        let tallyStatistics: Set<String> = ["Count", "Percent", "CumCnt", "CumPct"]
        let isTally = run.title == "Таблица частот" && verb.count >= 4 && "TALLY".hasPrefix(verb)
            && run.parameters.isEmpty && run.minitabGraphs == nil && tables.count == run.inputs.count
            && zip(tables, run.inputs).allSatisfy { table, input in
                let statistics = Array(table.headers.dropFirst())
                return table.section == nil && table.title == input && table.headers.first == input
                    && !statistics.isEmpty && Set(statistics).count == statistics.count
                    && Set(statistics).isSubset(of: tallyStatistics)
                    && !(table.title == PoissonGoodness.countsTitle && table.headers.count == 5)
            }
        let isOneProportion = run.title == OneProportion.title && verb == "PONE" && run.minitabGraphs == nil
            && !run.inputs.isEmpty && (1...2).contains(tables.count)
            && tables[0].section == OneProportion.title && tables[0].title == "Оценка доли"
            && tables[0].headers == ["Выборка", "Событие", "Число событий", "N", "Доля", "Нижняя граница", "Верхняя граница"]
            && tables[0].rows.count == run.inputs.count
            && zip(tables[0].rows, run.inputs).allSatisfy { row, input in
                row[0] == .text(input) && row[1] != .missing
                    && row[2...4].allSatisfy { $0.number?.isFinite == true }
                    && row[5...6].allSatisfy { $0 == .missing || $0.number?.isFinite == true }
            }
            && (tables.count == 1 || (tables[1].section == OneProportion.title && tables[1].title == "Проверка гипотезы"
                && tables[1].headers == ["Выборка", "Z", "p-value"] && tables[1].rows.count == run.inputs.count
                && zip(tables[1].rows, run.inputs).allSatisfy { row, input in
                    row[0] == .text(input) && row[1...2].allSatisfy { $0 == .missing || $0.number?.isFinite == true }
                }))
            && tables.flatMap(\.rows).allSatisfy { row in row.allSatisfy { cell in cell.number.map(\.isFinite) ?? true } }
        let isTwoProportions = run.title == TwoProportions.title && verb == "PTWO" && run.minitabGraphs == nil
            && run.inputs.count == 2 && tables.count == 3
            && tables[0].section == TwoProportions.title && tables[0].title == "Выборки"
            && tables[0].headers == ["Выборка", "Событие", "Число событий", "N", "Доля"] && tables[0].rows.count == 2
            && zip(tables[0].rows, run.inputs).allSatisfy { row, input in
                row[0] == .text(input) && row[1] != .missing && row[2...4].allSatisfy { $0.number?.isFinite == true }
            }
            && tables[1].section == TwoProportions.title && tables[1].title == "Оценка разности долей"
            && tables[1].headers == ["p₁ − p₂", "Нижняя граница", "Верхняя граница"] && tables[1].rows.count == 1
            && tables[1].rows[0][0].number?.isFinite == true
            && tables[1].rows[0][1...2].allSatisfy { $0 == .missing || $0.number?.isFinite == true }
            && tables[2].section == TwoProportions.title && tables[2].title == "Проверка гипотезы"
            && tables[2].headers == ["Метод", "Z", "p-value"] && (1...2).contains(tables[2].rows.count)
            && tables[2].rows.enumerated().allSatisfy { index, row in
                row[0] == .text(index == 0 ? "Нормальное приближение" : "Точный критерий Фишера")
                    && row[1...2].allSatisfy { $0 == .missing || $0.number?.isFinite == true }
            }
            && tables.flatMap(\.rows).allSatisfy { row in row.allSatisfy { cell in cell.number.map(\.isFinite) ?? true } }
        let isOneVariance: Bool = {
            guard run.title == OneVariance.title, verb == "ONEV", run.minitabGraphs == nil,
                  !run.inputs.isEmpty, (2...3).contains(tables.count),
                  tables[0].section == OneVariance.title, tables[0].title == "Описательная статистика",
                  tables[0].headers == ["Выборка", "N", "Стандартное отклонение", "Дисперсия"],
                  tables[0].rows.count == run.inputs.count,
                  zip(tables[0].rows, run.inputs).allSatisfy({ row, label in
                      row[0] == .text(label) && row[1...3].allSatisfy { $0.number?.isFinite == true }
                  }), tables[1].section == OneVariance.title,
                  tables[1].title.map({ $0.hasSuffix(" ДИ для σ") || $0.hasSuffix(" ДИ для σ²") }) == true,
                  tables[1].headers == ["Выборка", "Метод", "Нижняя граница", "Верхняя граница"] else { return false }
            let methods: [String]
            if tables[1].rows.count == run.inputs.count { methods = ["χ²"] }
            else if tables[1].rows.count == run.inputs.count * 2 { methods = ["Бонетт", "χ²"] }
            else { return false }
            let expected = run.inputs.flatMap { label in methods.map { (label, $0) } }
            func matches(_ rows: [[Cell]]) -> Bool {
                rows.count == expected.count && zip(rows, expected).allSatisfy { row, pair in
                    row[0] == .text(pair.0) && row[1] == .text(pair.1)
                        && row.dropFirst(2).allSatisfy { $0 == .missing || $0.number?.isFinite == true }
                }
            }
            guard matches(tables[1].rows) else { return false }
            return tables.count == 2 || (tables[2].section == OneVariance.title && tables[2].title == "Проверка гипотезы"
                && tables[2].headers == ["Выборка", "Метод", "Статистика", "DF", "p-value"] && matches(tables[2].rows))
        }()
        func isMatrixTitle(_ title: String?) -> Bool {
            guard let title else { return true }
            guard title.first == "M" else { return false }
            let rest = title.dropFirst()
            let digits = rest.prefix(while: \.isNumber)
            let suffix = rest.dropFirst(digits.count)
            return !digits.isEmpty && (suffix.isEmpty || suffix.hasPrefix(" · "))
        }
        let isPrint = run.title == "Отображение данных" && verb.count >= 4 && "PRINT".hasPrefix(verb)
            && run.parameters.isEmpty && run.minitabGraphs == nil
            && tables.allSatisfy { $0.section == nil && isMatrixTitle($0.title) }
        let count = run.inputs.count
        let covarianceTable = tables[0]
        let scalarCovariance = count == 2 && covarianceTable.headers == ["Ковариация"] && covarianceTable.rows.count == 1
        let matrixCovariance = count >= 3 && covarianceTable.headers == ["Переменная"] + run.inputs
            && covarianceTable.rows.count == count
            && covarianceTable.rows.enumerated().allSatisfy { index, row in
                row.first == .text(run.inputs[index]) && row.dropFirst(index + 2).allSatisfy { $0 == .missing }
            }
        let isCovariance = run.title == "Ковариация" && verb.count >= 4 && "COVARIANCE".hasPrefix(verb)
            && run.parameters.isEmpty && run.minitabGraphs == nil && tables.count == 1
            && covarianceTable.section == nil && covarianceTable.title == nil && (scalarCovariance || matrixCovariance)
        let plotTables = tables.filter(CorrelationMatrixPlot.isPlotTable)
        let correlationPlot = CorrelationMatrixPlot(tables: plotTables)
        let sections = tables.filter { !CorrelationMatrixPlot.isPlotTable($0) }
        let allowedSections: Set<String> = ["Метод", "Матрица корреляций", "Попарные корреляции"]
        let correlationMatrix = sections.first { $0.section == "Матрица корреляций" }
        let validCorrelationMatrix = correlationMatrix.map { table in
            table.headers == ["Переменная"] + Array(run.inputs.dropLast())
                && table.rows.count == count - 1
                && table.rows.enumerated().allSatisfy { index, row in
                    row.first == .text(run.inputs[index + 1]) && row.dropFirst(index + 2).allSatisfy { $0 == .missing }
                }
        } ?? true
        let isCorrelation = run.title == "Корреляция" && verb.count >= 4 && "CORRELATION".hasPrefix(verb)
            && count >= 2 && run.minitabGraphs == nil && validCorrelationMatrix
            && sections.allSatisfy { $0.title == nil && $0.section.map(allowedSections.contains) == true }
            && Set(sections.compactMap(\.section)).count == sections.count
            && (plotTables.isEmpty || (correlationPlot != nil && correlationPlot?.names == run.inputs))
        let isStem = run.title == StemAndLeaf.title && verb == "STEM"
            && !run.inputs.isEmpty && run.parameters.isEmpty && run.minitabGraphs == nil
            && tables.allSatisfy { table in
                table.headers == ["Глубина", "Стебель", "Листья"]
                    && table.title.map { $0.hasPrefix("N = ") && $0.contains(" · Единица листа = ") } == true
                    && table.section.map { section in
                        run.inputs.contains { section == $0 || section.hasPrefix($0 + " · ") }
                    } == true
            }
        func dotFigures() -> [[MinitabProjectTable]]? {
            var figures: [[MinitabProjectTable]] = []
            for table in tables {
                guard let plot = DotPlot(table: table) else { return nil }
                if plot.panelIndex == 0 { figures.append([]) }
                guard let last = figures.indices.last, figures[last].count == plot.panelIndex,
                      figures[last].first.flatMap(DotPlot.init(table:))?.panelLayout == plot.panelLayout || figures[last].isEmpty else { return nil }
                figures[last].append(table)
            }
            return figures.isEmpty ? nil : figures
        }
        let dots = dotFigures()
        let isDot = run.title == CategoryPlots.Kind.dot.title && verb.count >= 4 && "DOTPLOT".hasPrefix(verb)
            && run.parameters.isEmpty && run.minitabGraphs == nil && dots != nil
        let fitted = tables.count == 1 ? FittedHistogram(table: tables[0]) : nil
        let isFitted = verb.count >= 4 && "HISTOGRAM".hasPrefix(verb) && run.minitabGraphs == nil
            && fitted != nil && tables[0].title == run.title
            && tables[0].headers == ["Ряд", "Группа", fitted?.axis ?? "", "Верхняя граница", "Частота", "Среднее", "Ст. откл.", "Столбцы"]
        let isECDF = verb == "ECDF" && run.parameters.isEmpty && run.minitabGraphs == nil
            && EmpiricalCDF.safeForExport(tables)
        let isBubble = verb.count >= 4 && "BUBBLEPLOT".hasPrefix(verb) && run.parameters.isEmpty
            && run.minitabGraphs == nil && BubblePlot.safeForExport(tables)
        let isBinned = verb.count >= 4 && "NPLOT".hasPrefix(verb) && run.parameters.isEmpty && run.minitabGraphs == nil
            && BinnedScatterPlot.safeForExport(tables)
        let isCorrelogram = verb.count >= 4 && "GCORRELATION".hasPrefix(verb) && run.parameters.isEmpty
            && run.minitabGraphs == nil && !tables.isEmpty
            && tables.allSatisfy { (try? $0.validate()) != nil && Correlogram(table: $0) != nil }
        let isParallel = verb.count >= 4 && "PARPLOT".hasPrefix(verb) && run.parameters.isEmpty
            && run.minitabGraphs == nil && !tables.isEmpty
            && tables.allSatisfy { table in
                guard (try? table.validate()) != nil, let plot = ParallelCoordinates(table: table),
                      table.rows.prefix(2).allSatisfy({ $0.prefix(4).allSatisfy { $0 == .missing } }) else { return false }
                var byStyle: [Int: String] = [:]
                for profile in plot.profiles {
                    guard let style = profile.style, let key = profile.key else { continue }
                    guard byStyle[style] == nil || byStyle[style] == key else { return false }
                    byStyle[style] = key
                }
                return true
            }
        let isSymmetry = verb.count >= 4 && "SYMPLOT".hasPrefix(verb) && run.parameters.isEmpty
            && run.minitabGraphs == nil && run.inputs.count <= 1 && tables.count == 2
            && tables[0].section == SymmetryPlot.pointsSection && tables[1].section == SymmetryPlot.histogramSection
            && tables[0].title != nil && tables[0].title == tables[1].title
            && (run.inputs.isEmpty || tables[0].title == run.inputs[0])
            && tables.allSatisfy { (try? $0.validate()) != nil }
            && {
                let points = SymmetryPlot.points(in: tables[0])
                let linked = tables[0].headers.count == 4
                guard !points.isEmpty, points.count == tables[0].rows.count,
                      !linked || points.allSatisfy({ $0.sourceRows.count == 2 }),
                      tables[1].headers == ["От", "До", "Частота"],
                      (1...2048).contains(tables[1].rows.count) else { return false }
                let sourceRows = points.flatMap(\.sourceRows)
                guard Set(sourceRows).count == sourceRows.count else { return false }
                var count = 0
                var previous: Double?
                for row in tables[1].rows {
                    guard let low = row[0].number, let high = row[1].number, low.isFinite, high.isFinite,
                          low < high, (high - low).isFinite, previous == nil || previous == low,
                          let raw = row[2].number, let frequency = Int(exactly: raw),
                          (0...WorkbookReading.maxCells).contains(frequency),
                          count <= WorkbookReading.maxCells - frequency else { return false }
                    count += frequency
                    previous = high
                }
                return count / 2 == points.count
            }()
        let isVariability = ((verb.count >= 4 && "NMVARCHART".hasPrefix(verb)) || (verb.count >= 4 && "MVARCHART".hasPrefix(verb)))
            && run.parameters.isEmpty && run.minitabGraphs == nil && VariabilityChart.safeForExport(tables)
        let isFishbone = verb.count >= 4 && "FISHBONE".hasPrefix(verb) && run.parameters.isEmpty
            && run.minitabGraphs == nil && (1...2).contains(tables.count)
            && tables.filter(Fishbone.isTable).count == 1
            && tables.allSatisfy { (try? $0.validate()) != nil && (Fishbone.isTable($0) || Fishbone.Ellipse.isTable($0)) }
            && Fishbone(tables: tables) != nil
            && tables.filter(Fishbone.isTable).allSatisfy { table in
                table.rows.enumerated().allSatisfy { index, row in
                    guard row[2] == .missing || { if case .text = row[2] { return true }; return false }() else { return false }
                    if index == 0 || row[1].number == 0 { return row[3] == .missing }
                    return row[3] == .missing || row[2] == .missing
                }
            }
        let isMarginal = (verb == "PLOT" || (verb.count >= 4 && "MARGPLOT".hasPrefix(verb)))
            && run.parameters.isEmpty && run.minitabGraphs == nil && validScatterTables(tables)
        let categoryKind: CategoryPlots.Kind? = if run.title == CategoryPlots.Kind.boxplot.title && verb.count >= 4 && "BOXPLOT".hasPrefix(verb) {
            .boxplot
        } else if run.title == CategoryPlots.Kind.individual.title && verb.count >= 4 && "INDPLOT".hasPrefix(verb) {
            .individual
        } else { nil }
        let interval = run.title == IntervalPlot.title && verb.count >= 4 && "INTPLOT".hasPrefix(verb)
        let categoryGraphs = run.minitabGraphs ?? []
        let isCategory = (categoryKind != nil || interval) && run.parameters.isEmpty && !categoryGraphs.isEmpty
            && categoryGraphs.count == tables.count && zip(categoryGraphs, tables).allSatisfy { graph, table in
                var expected = MinitabProjectGraph(title: graph.title)
                if categoryKind == .boxplot { expected.boxplots = graph.boxplots }
                else { expected.individualValuePlots = graph.individualValuePlots }
                let validShape = categoryKind == .boxplot ? graph.boxplots?.count == 1 : graph.individualValuePlots?.count == 1
                let headers = interval ? ["Группа", "N", "Среднее", "Нижняя граница", "Верхняя граница"]
                    : ["Панель", "Группа", "N", "Среднее"] + (categoryKind == .boxplot ? ["Q1", "Медиана", "Q3", "Нижний ус", "Верхний ус", "Выбросы"] : [])
                let validHeaders = table.headers == headers || (interval && table.headers == ["Панель"] + headers)
                let validTitle = interval ? ["Доверительные интервалы · ", "Интервалы Бонферрони · ", "Стандартная ошибка × "].contains { table.title?.hasPrefix($0) == true }
                    : table.title == "Сводка по группам"
                return graph.isValid && graph == expected && validShape && table.section == graph.title && validHeaders && validTitle
            }
        let normality = NormalityTest.read(tables)
        let isNormality = verb.count >= 4 && "NORMTEST".hasPrefix(verb)
            && run.parameters.isEmpty && run.metrics.isEmpty
            && normality.map { $0.tables == tables && run.inputs == [$0.column] } == true
        let tTestVerbs = [(TTestReport.one.rawValue, "ONET"), (TTestReport.paired.rawValue, "PAIR"),
                          (TTestReport.independent.rawValue, "TWOT"), (TTestReport.independent.rawValue, "TWOSAMPLE")]
        let tTestTables = tables.filter { !TTestPlots.isPlotTable($0) }
        let plotData = tables.filter(TTestPlots.isPlotTable)
        let validPlot = run.tTestPlots.map { (try? $0.validate()) != nil } ?? true
        let commandTTest = tTestVerbs.contains { title, command in
            run.title == title && verb.count >= 4 && command.hasPrefix(verb)
        }
        let isTTest = (commandTTest || TTestReport.isInspectorResult(run, tables: tables))
            && !run.metrics.isEmpty && run.metrics.allSatisfy { $0.value.isFinite }
            && validPlot && (plotData.isEmpty || (run.tTestPlots != nil && TTestPlots.restore(tables: plotData) == run.tTestPlots))
            && tTestTables.allSatisfy { $0.section == nil && ["Описательная статистика", "Оценка парной разности"].contains($0.title ?? "") }
        let isSplitPlot = run.title == SplitPlotANOVA.title && (run.minitabCommandLines == nil || verb == "SPFACTORIAL" || verb == "SPFA")
            && run.inputs.count == 4 && run.parameters.isEmpty && run.minitabGraphs == nil
            && run.metrics.count == 4 && run.metrics.allSatisfy { $0.value.isFinite }
            && tables.count == 2 && tables[0].headers == ["Роль", "Столбец"] && tables[0].rows.count == 4
            && tables[1].headers == ["Источник", "DF", "Сумма квадратов", "Средний квадрат", "F", "p"]
            && tables[1].rows.count == 6
        guard run.metrics.isEmpty || isTTest || isSplitPlot else {
            throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
        }
        guard isSplitPlot || isDescribe || isCrossTab || isTally || isOneProportion || isTwoProportions || isOneVariance || isPrint || isCovariance || isCorrelation || isStem || isTTest || isNormality || isCategory || isDot || isMarginal || isBubble || isBinned || isCorrelogram || isParallel || isSymmetry || isVariability || isFishbone || isECDF || isFitted else {
            throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
        }

        // Reject additional result fields until their visible content has an exporter.
        var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                    worksheetRevision: run.worksheetRevision, inputs: run.inputs,
                                    parameters: run.parameters, metrics: (isTTest || isSplitPlot) ? run.metrics : [])
        supported.id = run.id
        supported.minitabCommandLines = run.minitabCommandLines
        supported.minitabSourceColumns = run.minitabSourceColumns
        supported.minitabTables = run.minitabTables
        supported.minitabGraphs = run.minitabGraphs
        if isTTest || isOneProportion || isTwoProportions || isOneVariance || isNormality || isCategory || isDot || isMarginal || isBubble || isBinned || isCorrelogram || isParallel || isSymmetry || isVariability || isFishbone || isECDF || isFitted { supported.minitabGraphCommand = run.minitabGraphCommand }
        if isTTest {
            supported.tTestPlots = run.tTestPlots
        }
        guard supported == run else {
            throw SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
        }

        var parts = header(run, source: source)
        if isNormality, let normality { parts.append(.normalityPlot(normality)) }
        if isCategory { parts.append(contentsOf: categoryGraphs.map(Part.categoryGraph)) }
        else {
            parts.append(contentsOf: (run.minitabGraphs ?? []).filter { graph in
                !isTTest || run.tTestPlots?.duplicates(graph) != true
            }.map(Part.graph))
        }
        if isDot, let dots { parts.append(contentsOf: dots.map(Part.dotFigure)) }
        if isMarginal { parts.append(.marginalPlot(tables)) }
        if isBubble { parts.append(.bubblePlot(tables)) }
        if isBinned { parts.append(.binnedScatter(tables)) }
        if isCorrelogram { parts.append(.correlogram(tables)) }
        if isParallel { parts.append(.parallelCoordinates(tables)) }
        if isSymmetry {
            if run.inputs.isEmpty, let title = tables[0].title { parts.append(.text(title)) }
            parts.append(.symmetryPlot(tables[0], tables[1]))
        }
        if isVariability { parts.append(.variability(tables)) }
        if isFishbone { parts.append(.fishbone(tables)) }
        if isECDF { parts.append(.ecdf(tables)) }
        if isFitted { parts.append(.fittedHistogram(tables[0])) }
        if isTTest, let plot = run.tTestPlots { parts.append(.tTestPlots(plot)) }
        if isCorrelation && !plotTables.isEmpty { parts.append(.correlationPlot(plotTables)) }
        if !isOneProportion && !isTwoProportions && !isOneVariance && !isPrint && !isCovariance && !isCorrelation && !isDot && !isMarginal && !isBubble && !isBinned && !isCorrelogram && !isParallel && !isSymmetry && !isVariability && !isFishbone && !isECDF && !isFitted { parts.append(.text(tablesHeading)) }
        if isNormality {
            parts.append(contentsOf: tables.filter { $0.title != NormalityTest.pointsTitle }.map(Part.table))
        } else if isSplitPlot {
            parts.append(.metrics(run.metrics))
            parts.append(contentsOf: tables.map(Part.table))
        } else if isTTest {
            parts.append(contentsOf: tTestTables.map(Part.table))
            parts.append(.metrics(run.metrics))
        } else if isCorrelation {
            parts.append(contentsOf: sections.map { $0.section == "Матрица корреляций" ? .triangularTable($0) : .table($0) })
        } else if isStem { parts.append(contentsOf: tables.map(Part.stemTable)) }
        else if isPrint { parts.append(contentsOf: tables.map(Part.displayedTable)) }
        else if isCovariance { parts.append(contentsOf: tables.map(Part.triangularTable)) }
        else if !isDot && !isMarginal && !isBubble && !isBinned && !isCorrelogram && !isParallel && !isSymmetry && !isVariability && !isFishbone && !isECDF && !isFitted { parts.append(contentsOf: tables.map(Part.table)) }
        return parts
    }

    private static func twoVariances(_ run: AnalysisRun, source: Source) throws -> [Part] {
        let invalid = SigmaError.invalid("Экспорт этого результата пока не поддерживается.")
        guard run.inputs.count == 2, run.parameters.isEmpty, run.metrics.isEmpty else { throw invalid }
        let tables = run.minitabTables ?? []
        for table in tables { try table.validate() }
        let plotTables = tables.filter(TwoVarianceSummary.isPlotTable)
        let summary = plotTables.isEmpty ? nil : TwoVarianceSummary(tables: tables)
        guard plotTables.isEmpty || (summary != nil && summary?.samples.map(\.label) == run.inputs
              && plotTables.allSatisfy({ table in table.rows.allSatisfy { row in
                  row.count == 8 && [2, 3, 4, 7].allSatisfy { row[$0] == .missing || row[$0].number?.isFinite == true }
              } })) else { throw invalid }
        let visible = tables.filter { !TwoVarianceSummary.isPlotTable($0) }
        var titles = Set<String>()
        for table in visible {
            guard table.section == TwoVariances.title, let title = table.title, titles.insert(title).inserted,
                  table.rows.flatMap({ $0 }).allSatisfy({ $0.number.map(\.isFinite) ?? true }) else { throw invalid }
            switch title {
            case "Выборки":
                guard table.headers.count == 6, Array(table.headers.prefix(4)) == ["Выборка", "N", "Стандартное отклонение", "Дисперсия"],
                      ["Нижняя граница для σ", "Нижняя граница для σ²"].contains(table.headers[4]),
                      table.headers[5] == table.headers[4].replacingOccurrences(of: "Нижняя", with: "Верхняя"),
                      table.rows.count == 2, zip(table.rows, run.inputs).allSatisfy({ row, label in
                          row[0] == .text(label) && row[1...3].allSatisfy { $0.number?.isFinite == true }
                              && row[4...5].allSatisfy { $0 == .missing || $0.number?.isFinite == true }
                      }) else { throw invalid }
            case "Доверительный интервал для отношения":
                guard table.headers.count == 4, table.headers[0] == "Метод",
                      ["Отношение σ", "Отношение σ²"].contains(table.headers[1]),
                      Array(table.headers.suffix(2)) == ["Нижняя граница", "Верхняя граница"],
                      (1...2).contains(table.rows.count), table.rows.allSatisfy({ row in
                          if case .text(let method) = row[0], ["F-тест", "Бонетт", "Левен"].contains(method) {
                              return row[1].number?.isFinite == true && row[2...3].allSatisfy { $0 == .missing || $0.number?.isFinite == true }
                          }; return false
                      }) else { throw invalid }
            case "Проверка гипотезы":
                guard table.headers == ["Метод", "Статистика", "DF1", "DF2", "p-value"],
                      (1...2).contains(table.rows.count), table.rows.allSatisfy({ row in
                          if case .text(let method) = row[0], ["F-тест", "Бонетт", "Левен"].contains(method) {
                              return row.dropFirst().allSatisfy { $0 == .missing || $0.number?.isFinite == true }
                          }; return false
                      }) else { throw invalid }
            case "Отношения выборочных оценок":
                guard table.headers == ["Отношение стандартных отклонений", "Отношение дисперсий"],
                      table.rows.count == 1, table.rows[0].allSatisfy({ $0 == .missing || $0.number?.isFinite == true }) else { throw invalid }
            case "Гипотезы и уровень значимости":
                guard table.headers == ["H₀", "H₁", "α"], table.rows.count == 1,
                      case .text = table.rows[0][0], case .text = table.rows[0][1],
                      table.rows[0][2].number?.isFinite == true else { throw invalid }
            default: throw invalid
            }
        }
        guard titles.contains("Выборки") == titles.contains("Отношения выборочных оценок") else { throw invalid }
        var supported = AnalysisRun(title: run.title, worksheet: run.worksheet, worksheetID: run.worksheetID,
                                    worksheetRevision: run.worksheetRevision, inputs: run.inputs,
                                    parameters: run.parameters, metrics: [])
        supported.id = run.id
        supported.minitabCommandLines = run.minitabCommandLines
        supported.minitabSourceColumns = run.minitabSourceColumns
        supported.minitabTables = run.minitabTables
        supported.minitabGraphs = run.minitabGraphs
        supported.minitabGraphCommand = run.minitabGraphCommand
        guard supported == run else { throw invalid }
        var parts = header(run, source: source)
        if let summary { parts.append(.twoVarianceSummary(summary)) }
        for graph in run.minitabGraphs ?? [] {
            var expected = MinitabProjectGraph(title: graph.title)
            expected.boxplots = graph.boxplots
            expected.histograms = graph.histograms
            expected.individualValuePlots = graph.individualValuePlots
            let kinds = [graph.boxplots != nil, graph.histograms != nil, graph.individualValuePlots != nil].filter { $0 }.count
            guard graph.isValid, graph == expected, kinds == 1,
                  (graph.boxplots?.count ?? 1) == 1, (graph.histograms?.count ?? 1) == 1,
                  (graph.individualValuePlots?.count ?? 1) == 1 else { throw invalid }
            if let summary, duplicatesVarianceSummary(graph, summary: summary) { continue }
            parts.append(graph.histograms != nil ? .histogramGraph(graph) : .categoryGraph(graph))
        }
        parts.append(contentsOf: visible.map(Part.table))
        return parts
    }

    private static func duplicatesVarianceSummary(_ graph: MinitabProjectGraph, summary: TwoVarianceSummary) -> Bool {
        let ratios = graph.title == "Доверительные интервалы отношения"
        guard ratios || graph.title == "Доверительные интервалы выборок",
              let plots = graph.individualValuePlots, plots.count == 1 else { return false }
        let plot = plots[0], rows = ratios ? summary.ratios : summary.samples
        guard plot.categoryAxis == (ratios ? "Метод" : "Выборка"),
              plot.valueAxis == (ratios ? "Отношение " : "Выборочное ") + summary.statistic,
              plot.panels.count == 1, plot.panels[0].label.isEmpty,
              plot.panels[0].groups.count == rows.count else { return false }
        var expected = MinitabProjectGraph.IndividualValuePlot(categoryAxis: plot.categoryAxis, valueAxis: plot.valueAxis, panels: plot.panels)
        expected.showsIndividualSymbols = false
        expected.reference = plot.reference
        guard plot == expected else { return false }
        func same(_ a: Double?, _ b: Double?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case let (a?, b?): return abs(a - b) <= 1e-12 * max(1, abs(a), abs(b))
            default: return false
            }
        }
        return same(plot.reference, ratios ? summary.reference : nil) && zip(plot.panels[0].groups, rows).allSatisfy { group, row in
            group.label == row.label && group.values.count == 1 && same(group.values[0], row.estimate)
                && same(group.mean, row.estimate) && group.series == nil && group.sourceRows == nil
                && same(group.confidenceInterval?.lower, row.lower) && same(group.confidenceInterval?.upper, row.upper)
                && (group.confidenceInterval == nil ? row.lower == nil && row.upper == nil : same(group.confidenceInterval?.level, summary.confidence))
        }
    }

    private static func validScatterTables(_ tables: [MinitabProjectTable]) -> Bool {
        let marginal = MarginalPlot(tables: tables)
        return marginal != nil
            && tables.allSatisfy { table in
                guard MarginalPlot.isPlotTable(table) else { return false }
                switch table.section {
                case "MARGPLOT · Наблюдения", "PLOT · Группы": return table.title != nil
                default: return table.title == nil
                }
            }
            && (!tables.contains { $0.section == "PLOT · Строки листа" } || marginal?.observationRows != nil)
    }

    private static func importedScatter(_ graph: MinitabProjectGraph, verb: String) -> Part? {
        guard let tables = graph.tables, !tables.isEmpty, graph.isValid else { return nil }
        var expected = MinitabProjectGraph(title: graph.title)
        expected.tables = tables
        guard graph == expected else { return nil }
        switch verb {
        case "PLOT" where validScatterTables(tables): return .marginalPlot(tables)
        case "BUBBLEPLOT" where BubblePlot.safeForExport(tables): return .bubblePlot(tables)
        case "MATRIXPLOT" where tables.count == 1 && CorrelationMatrixPlot(tables: tables) != nil:
            return .correlationPlot(tables)
        default: return nil
        }
    }

    private static func header(_ run: AnalysisRun, source: Source, includeInputs: Bool = true) -> [Part] {
        var parts: [Part] = [.text(run.worksheet)]
        switch source {
        case .current: break
        case .changed: parts.append(.text("Данные изменились после этого расчёта"))
        case .removed: parts.append(.text("Исходный лист удалён"))
        }
        parts.append(.text(run.title))
        if includeInputs { parts.append(.text(run.inputs.joined(separator: " · "))) }
        if !run.parameters.isEmpty { parts.append(.text(run.parameters.joined(separator: "   ·   "))) }
        return parts
    }
}
