import Foundation

public enum MinitabProjectWriting {
    public static func graphSummaryWarning(for project: SigmaProject) -> String? {
        var commands = Set<String>()
        var graphTables = Set<String>()
        var scatterTable = false
        for run in project.runs {
            let members = run.minitabGraphCommand?.members
            let hasGraph = members?.keys.contains { $0.hasSuffix("/graph.json") } == true
            if !hasGraph, run.title == GraphBuilder.Kind.scatter.rawValue {
                scatterTable = true
            }
            if let command = MinitabProjectOutput.GraphSummary.command(run) { graphTables.insert(command) }
            if !hasGraph {
                if let warranty = run.warrantyPrediction, warranty.options.plotFailures
                    || (warranty.options.unitCost != nil && warranty.options.plotCost) { commands.insert("WPREDICTIONS") }
                if let growth = run.repairableGrowth, growth.options.curvePlot || growth.options.differencePlot
                    || growth.options.eventPlot { commands.insert("NGROWTH") }
                if run.parametricGrowth != nil { commands.insert("PGROWTH") }
                if run.probit?.options.graphs.isEmpty == false { commands.insert("PROBIT") }
                if let life = run.lifeRegression, !life.graphs.isEmpty || life.accelerationPlots != nil {
                    commands.insert("LREGRESSION")
                }
                if let cox = run.coxRegression, cox.options.survivalPlot || cox.options.deviancePlot
                    || !cox.diagnosticPlots.isEmpty || !cox.andersen.isEmpty { commands.insert("COXREGRESSION") }
            }
            if run.gageRunChart != nil, !hasGraph {
                commands.insert("RNGAGE")
            }
            if run.demonstrationTestPlan?.options.showGraph == true, !hasGraph { commands.insert("DTESTPLAN") }
            if let plan = run.acceptanceSampling, !hasGraph, !plan.options.curves.isEmpty { commands.insert("AASA") }
            if let plan = run.variableAcceptanceSampling, !hasGraph,
               !plan.options.curves.isEmpty || plan.evaluations.contains(where: { !$0.region.isEmpty }) {
                commands.insert("VASAMPLING")
            }
            if let interval = run.toleranceIntervals, !hasGraph, !interval.histogram.isEmpty {
                let normal = interval.options.distribution == nil && !interval.options.distributionFreeOnly
                commands.insert(normal ? "TOLINTERVALS" : "NNTINTERVALS")
            }
            if run.typeOneGage != nil, !hasGraph { commands.insert("TOGAGE") }
            if let emp = run.emp, !hasGraph,
               !emp.sections.isDisjoint(with: [.variancePlot, .repeatability, .signal, .parallelism, .mainEffects, .operatorDispersion]) {
                commands.insert("WHEELER")
            }
            if let study = run.gageRR, !hasGraph { commands.insert(study.isNested ? "NTGAGE" : "GAGERR") }
            if run.adf?.plots.isEmpty == false, !hasGraph { commands.insert("ADF") }
            if run.boxCoxTimeSeries?.plot != nil, !hasGraph { commands.insert("TBOXCOX") }
            if let report = run.attributeCapability, report.options.showGraphs, !hasGraph { commands.insert(report.model.rawValue) }
            if run.nonparametricCapability?.options.showGraph == true, !hasGraph { commands.insert("NPCAPA") }
            if let report = run.nonnormalCapability, report.options.showGraph, !hasGraph {
                commands.insert(report.sixpack == nil ? "NNCAPA/MNCAPA" : "NNSIXPACK")
            }
            if run.johnson != nil, !hasGraph { commands.insert("JOHNSON") }
            if run.distributionIdentification != nil, !hasGraph { commands.insert("DCAPA") }
            if run.automatedCapability?.options.showGraph == true, !hasGraph { commands.insert("ATCAPA") }
            if run.surfacePlot != nil, !hasGraph { commands.insert("графиков поверхности отклика") }
            if let study = ResponseSurfaceAnalysis.Report(run), !hasGraph {
                commands.insert(study.design == .surface ? "RSREG" : "SCREEN")
            }
            if let binary = run.binaryFactorialAnalysis?.tabularFactorial, !hasGraph,
               !binary.graphs.isEmpty || binary.screeningEffects?.graphs.isEmpty == false {
                commands.insert(binary.factorialCommand)
            }
            if run.principalComponents != nil, !hasGraph { commands.insert("PCA") }
            if run.factorAnalysis != nil, !hasGraph { commands.insert("FACTOR") }
            if run.itemAnalysis?.observations != nil, !hasGraph { commands.insert("ITEMANALYSIS") }
            if run.correspondence?.display.maps.isEmpty == false, !hasGraph { commands.insert("CA") }
            if run.multipleCorrespondence?.display.columnPlot == true, !hasGraph { commands.insert("MCA") }
            if let study = run.clustering, study.display.dendrogram, !hasGraph {
                commands.insert(study.mode == .variables ? "CLUVARS" : "CLUOBS")
            }
            if run.attributeGage != nil, !hasGraph { commands.insert("LONGMETHOD") }
            if let study = run.expandedGage, !hasGraph, study.options.sections.contains(.variation)
                || !study.controlCharts.isEmpty || !study.mainFactors.isEmpty || !study.interactionFactors.isEmpty { commands.insert("MGAGE") }
            if run.trendAnalysis != nil { commands.insert("TREND") }
            if let report = run.seriesCorrelations, !hasGraph { commands.insert(report.method.rawValue) }
            if run.movingAverage != nil { commands.insert("MA") }
            if run.singleExponential != nil { commands.insert("SES") }
            if run.doubleExponential != nil { commands.insert("DES") }
        }
        var messages = [String]()
        if !graphTables.isEmpty {
            let names = graphTables.sorted().joined(separator: ", ")
            messages.append("Для \(names) Minitab покажет числовые таблицы. Craft восстановит графики при открытии MPX.")
        }
        if scatterTable {
            messages.append("В Minitab для PLOT будут видны таблицы координат и номеров строк.")
        }
        if !commands.isEmpty {
            let names = commands.sorted().joined(separator: ", ")
            messages.append("В Minitab для \(names) будут видны только числовые сводки.")
        }
        if project.runs.contains(where: { $0.title == RandomForestRegression.title && $0.minitabGraphs?.contains(where: { $0.bars == nil }) == true }) {
            messages.append("В новых отчётах RRFOREST Minitab показывает таблицы и диаграмму важности, если она выбрана. Остальные графики открываются в Craft. Старые MPX со связанными графиками могут не открыться в Minitab 22.6.")
        }
        guard !messages.isEmpty else { return nil }
        messages.append("Для работы с графиками сохраните проект .sigmatab.")
        return messages.joined(separator: " ")
    }

    public static func validateExport(_ project: SigmaProject) throws {
        _ = try savedCommandMetadata(projectForExport(project))
        for sheet in project.workbook.sheets { try MinitabWorksheetWriting.validateModels(sheet, runs: project.runs) }
    }

    private static func projectForExport(_ original: SigmaProject) throws -> SigmaProject {
        for report in original.reports where report.items.contains(where: {
            if case .output(_, .figure, _) = $0.content { return true }
            return false
        }) {
            throw SigmaError.invalid("Отдельный график в отчёте «\(report.title)» пока нельзя сохранить в MPX. Сохраните проект в формате Craft SigmaTab.")
        }
        var project = original
        for runIndex in project.runs.indices {
            let run = project.runs[runIndex]
            guard var tables = run.minitabTables else { continue }
            for index in tables.indices {
                guard let data = project.dialogSettings?[FittedHistogram.barsSettingKey(runID: run.id, index: index)],
                      let bars = try? JSONDecoder().decode(Bool.self, from: data),
                      let plot = FittedHistogram(table: tables[index]), bars != plot.showsBars else { continue }
                guard run.minitabGraphCommand == nil else {
                    throw SigmaError.invalid("Изменённый вид сохранённой гистограммы пока нельзя записать в MPX. Сохраните проект в формате Craft SigmaTab.")
                }
                let table = tables[index]
                let rows = table.rows.map { row in
                    var changed = row
                    changed[7] = .number(bars ? 1 : 0)
                    return changed
                }
                tables[index] = MinitabProjectTable(section: table.section, title: table.title, headers: table.headers, rows: rows)
                project.runs[runIndex].minitabTables = tables
            }
        }
        return project
    }

    private static func savedCommandMetadata(_ project: SigmaProject, legacyGraphLinks: Bool = false) throws
        -> (commands: [String: [String: Any]], registry: (listing: [String: Any], nativeRuns: Set<UUID>)?) {
        let unsupported = project.workbook.unhandled.filter { $0 == Workbook.unsupportedModels || $0 == Workbook.unsupportedReports }
        let losses = (project.workbook.mpxExportLosses ?? []) + unsupported
        if !losses.isEmpty {
            throw SigmaError.invalid("Экспорт MPX остановлен. При записи будут потеряны результаты: \(losses.joined(separator: ", ")).")
        }
        let sheets = project.workbook.sheets
        guard !sheets.isEmpty else { throw SigmaError.invalid("Добавьте хотя бы один лист для экспорта MPX.") }
        try sheets.forEach(MinitabWorksheetWriting.validateExport)
        let originalIDs = Set(sheets.compactMap { $0.minitabIdentity?.id })
        var commands: [String: [String: Any]] = [:]
        for run in project.runs {
            if run.isCARTClassification, run.nativeCARTClassification == nil { continue }
            guard let saved = run.minitabGraphCommand else {
                if let plot = run.timeSeriesPlot {
                    if !legacyGraphLinks, MinitabProjectOutput.GraphSummary.command(run) == "TSPLOT" {
                        try plot.validate()
                    } else {
                        try MinitabTimeSeriesWriting.validate(plot)
                    }
                }
                continue
            }
            try saved.validate()
            if project.isOutdated(run), run.minitabGraphs?.contains(where: {
                $0.marginalHistogram == true || $0.timeSeries != nil || $0.individualValuePlots?.isEmpty == false
            }) == true {
                throw SigmaError.invalid("Исходные данные импортированной диаграммы «\(run.title)» изменились. Сохраните проект в формате Craft SigmaTab: экспорт MPX пока не сохраняет исходный график безопасно.")
            }
            guard let info = try JSONSerialization.jsonObject(with: saved.metadata) as? [String: Any],
                  info["Uri"] as? String == "/" + saved.prefix + "/command"
                    || info["Uri"] as? String == saved.prefix + "/command" else { throw WorkbookReading.archiveError }
            let dependencies = (info["WorksheetDependencies"] as? [String] ?? [])
                + [info["InputWorksheet"] as? String, info["OutputWorksheet"] as? String].compactMap { $0 }
            // A detached or stale table remains a historical result with its original output formatting.
            if project.isOutdated(run), saved.tableGroupPath != nil || run.attributeAgreement != nil
                || run.gageLinearity != nil || run.gageRunChart != nil || run.trendAnalysis != nil || run.decomposition != nil
                || run.gageRR != nil || run.typeOneGage != nil || run.emp != nil || run.toleranceIntervals != nil
                || run.acceptanceSampling != nil || run.variableAcceptanceSampling != nil || run.acceptanceDecision != nil
                || run.doubleExponential != nil || run.movingAverage != nil || run.singleExponential != nil || run.holtWinters != nil || run.arima != nil
                || run.fittedMARS != nil || run.nativeMARS?.alternativeIndex != nil
                || run.normalCapability != nil || run.moodMedian != nil || run.oneSampleNonparametric != nil
                || run.rankTest != nil || run.friedman != nil
                || run.generalizedPrediction != nil || run.mixedPrediction != nil
                || MinitabProjectOutput.ReliabilitySnapshot(run)?.hasGeneratedTables == true
                || run.kMeans != nil || run.seriesCorrelations != nil || run.adf != nil || run.boxCoxTimeSeries != nil
                || run.attributeCapability != nil
                || run.nonparametricCapability != nil
                || run.nonnormalCapability != nil
                || run.johnson != nil || run.distributionIdentification != nil || run.automatedCapability != nil
                || run.attributeGage != nil || run.expandedGage != nil
                || MinitabProjectOutput.MultivariateSnapshot(run) != nil
                || run.surfacePlot != nil || ResponseSurfaceAnalysis.Report(run) != nil
                || run.factorialAnalysis != nil || run.binaryFactorialAnalysis != nil
                || run.oneWayANOVA != nil || run.responseOptimization != nil || run.predictiveOptimization != nil
                || run.mixedPredictionModel != nil { continue }
            guard dependencies.filter({ !$0.isEmpty }).allSatisfy({ originalIDs.contains($0) }) else {
                throw SigmaError.invalid("Восстановите исходные листы сохранённых результатов Minitab перед экспортом MPX.")
            }
            for sheet in sheets {
                guard let original = sheet.minitabIdentity, let id = original.id, dependencies.contains(id) else { continue }
                if let deleted = original.deletedColumns, !deleted.isEmpty {
                    let columns = info["DependentColumns"] as? [String]
                    let slots = (info["CommandLines"] as? [[String: Any]] ?? []).flatMap { $0["Slots"] as? [[String: Any]] ?? [] }
                    let references = Set(((columns ?? []) + slots.flatMap { $0["Variables"] as? [String] ?? [] }).map { $0.lowercased() })
                    if let missing = deleted.keys.sorted().first(where: { key in
                        columns == nil || deleted[key].map { references.contains($0.lowercased()) } == true
                    }) {
                        throw SigmaError.invalid("Для результата «\(run.title)» нужен удалённый исходный столбец \(missing) листа «\(sheet.name)». Отмените удаление для экспорта MPX.")
                    }
                }
                if !sheet.columns.map(\.id).starts(with: original.columnOrder) {
                    throw SigmaError.invalid("Для экспорта сохранённых результатов Minitab восстановите порядок исходных столбцов листа «\(sheet.name)».")
                }
            }
            guard commands.updateValue(info, forKey: saved.prefix) == nil else { throw WorkbookReading.archiveError }
        }
        let models = try project.workbook.minitabDOEModelRegistry?.validated(sheets: sheets, runs: project.runs)
        return (commands, models)
    }

    public static func encode(_ original: SigmaProject) throws -> Data {
        try fileContents(original).data
    }

    package static func fileContents(_ original: SigmaProject) throws -> (data: Data, compatibilityWarning: String?) {
        try WorkbookReading.withMinitabStack { try archiveContents(original, legacyGraphLinks: false) }
    }

    // Tests also generate historical linked-graph files to check import and migration.
    static func archiveContents(_ original: SigmaProject, legacyGraphLinks: Bool) throws -> (data: Data, compatibilityWarning: String?) {
        let project = try projectForExport(original)
        let savedMetadata = try savedCommandMetadata(project, legacyGraphLinks: legacyGraphLinks)
        let metadata = savedMetadata.commands
        let sheets = project.workbook.sheets
        try Workbook.checkDimensions(sheets)

        var documents: [(String, [String: Any])] = []
        let treeBudget = BoostingTreeArchive.Budget()
        var modelMembers = project.workbook.minitabDOEModelRegistry?.members ?? [:]
        var listing = savedMetadata.registry?.listing ?? ["Items": modelPlaceholders]
        var importedWorksheetModels = Set<UUID>()
        var nativeModels = Set<UUID>()
        var missingLinear = false
        var supplementalGeneralized = false
        var unsupportedFactorial = false
        var variability: [UUID: [String: Any]] = [:]
        var members: [(String, Data)] = []
        var graphBlobs: [String: Data] = [:]
        var links: [[String: Any]] = []
        var identifiers: [Int: String] = [:]
        var worksheetPaths: [Int: String] = [:]
        var sourceColumnIDs: [Int: [String: String]] = [:]
        let prefixes = Set(metadata.keys)
        let originalSheets = sheets.compactMap(\.minitabIdentity)
        let projectPaths = originalSheets.compactMap(\.uri)
        let originalPaths = Set(projectPaths)
        let originalIDs = Set(originalSheets.compactMap(\.id))
        guard originalPaths.count == projectPaths.count,
              originalIDs.count == originalSheets.compactMap(\.id).count else { throw WorkbookReading.archiveError }
        var allocatedPaths = originalPaths
        var nextSheet = max(0, project.workbook.nextSheetID ?? 0)
        for sheet in sheets {
            let original = sheet.minitabIdentity
            let uri: String
            if let projectPath = original?.uri {
                guard let path = projectPath.wholeMatch(of: #/\/sheets\/([0-9]+)\/sheet/#),
                      let index = Int(path.1), index < Int.max else { throw WorkbookReading.archiveError }
                nextSheet = max(nextSheet, index + 1)
                uri = projectPath
            } else {
                var index = max(0, sheet.id)
                while allocatedPaths.contains("/sheets/\(index)/sheet") {
                    guard index < Int.max else { throw WorkbookReading.archiveError }
                    index = max(index + 1, nextSheet)
                }
                guard index < Int.max else { throw WorkbookReading.archiveError }
                uri = "/sheets/\(index)/sheet"
                allocatedPaths.insert(uri)
                nextSheet = max(nextSheet, index + 1)
            }
            let identifier = original?.id ?? uuid()
            let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, original?.columns[$0.id] ?? uuid()) })
            sourceColumnIDs[sheet.id] = columns
            identifiers[sheet.id] = identifier
            worksheetPaths[sheet.id] = uri
            links.append(MinitabWorksheetWriting.metadataLink(sheet, uri: uri, identifier: identifier))
            documents.append((uri + ".json", try MinitabWorksheetWriting.document(sheet, identifier: identifier, uri: uri,
                                                                                   runs: project.runs,
                                                                                   columnIDs: columns, manualFormulas: project.workbook.usesManualFormulas,
                                                                                   linkedDOEModels: savedMetadata.registry?.nativeRuns ?? [],
                                                                                   onUnsupportedFactorial: { unsupportedFactorial = true }) { run, record in
                nativeModels.insert(run.id)
                if run.minitabLinearRegressionRecord != nil || run.minitabGeneralizedRecord != nil || run.minitabResponseSurfaceRecord != nil {
                    importedWorksheetModels.insert(run.id)
                }
                if run.factorialAnalysis?.isVariabilityAnalysis == true { variability[run.id] = record }
            }))
        }
        var commands: [[String: Any]] = []
        var omittedReports = 0
        var remaining = WorkbookReading.maxCells
        var index = 1
        let sheetsByName = Dictionary(grouping: sheets, by: \.name)
        let columnNames = Dictionary(uniqueKeysWithValues: sheets.map { sheet in
            let names = Dictionary(grouping: sheet.columns, by: { $0.name.uppercased() })
            return (sheet.id, names.compactMapValues { $0.count == 1 ? $0[0].id : nil })
        })
        for run in project.runs {
            // Registered models reappear as results when their worksheet models are read.
            if savedMetadata.registry?.nativeRuns.contains(run.id) == true || importedWorksheetModels.contains(run.id) { continue }
            let hasNativeModel = nativeModels.contains(run.id)
            if !hasNativeModel, run.regression != nil || run.storedLinearRegression != nil,
               run.automaticRegressionObjectID == nil, run.multipleRegressionObjectID == nil,
               ResponseSurfaceAnalysis.Report(run) == nil, !project.isOutdated(run) {
                missingLinear = true
            }
            let supplementalFit = hasNativeModel || run.automaticClassificationModel != nil
                ? nil : StoredGeneralizedModel.forReport(run)
            if supplementalFit != nil, !project.isOutdated(run) { supplementalGeneralized = true }
            let useSummary = !legacyGraphLinks && MinitabProjectOutput.GraphSummary.command(run) != nil
            let linked = run.minitabGraphCommand?.members.keys.contains { $0.hasSuffix("/graph.json") } == true
            if let saved = run.minitabGraphCommand, let info = metadata[saved.prefix], !(useSummary && linked) {
                guard treeBudget.reserve(saved.packedTreeBytes ?? 0) else {
                    throw SigmaError.invalid("Экспорт превышает общий предел сохранённых деревьев.")
                }
                commands.append(info)
                for path in saved.members.keys.sorted() {
                    let bytes = saved.members[path]!
                    let ordered = path == saved.tableGroupPath
                        ? try MinitabWorksheetWriting.orderedRecognizedTableGroup(bytes) ?? bytes : bytes
                    members.append(("/" + path, ordered))
                }
                for (path, bytes) in saved.blobs ?? [:] {
                    guard graphBlobs[path].map({ $0 == bytes }) != false else { throw WorkbookReading.archiveError }
                    graphBlobs[path] = bytes
                }
                continue
            }
            try run.normalCapability?.validate()
            try run.moodMedian?.validate()
            try run.factorialAnalysis?.validate()
            try run.oneWayANOVA?.validate()
            try run.responseOptimization?.validate()
            try run.predictiveOptimization?.validate()
            try run.mixedPredictionModel?.validateStored()
            let analysisTables = run.minitabTables ?? run.attributeAgreement?.exportTables ?? run.gageLinearity?.exportTables
                ?? run.normalCapability?.exportTables ?? run.moodMedian?.exportTables ?? run.factorialAnalysis?.exportTables
            try run.toleranceSampleSize?.validate()
            let reportTables = analysisTables ?? run.oneWayANOVA?.exportTables ?? run.toleranceSampleSize?.exportTables ?? run.responseOptimization?.exportTables
            let reliability = MinitabProjectOutput.ReliabilitySnapshot(run)
            try reliability?.validate()
            var tables = reportTables ?? reliability?.exportTables ?? []
            let summary = useSummary ? try MinitabProjectOutput.GraphSummary(run) : nil
            try summary?.appendTables(to: &tables)
            if let reliability, reliability.hasGeneratedTables, reportTables != nil {
                for table in reliability.exportTables where !tables.contains(table) { tables.append(table) }
            }
            if let study = run.gageRR {
                try study.validate()
                for table in study.exportTables where !tables.contains(table) { tables.append(table) }
            }
            if let report = run.kMeans {
                for table in try report.exportTables() where !tables.contains(table) { tables.append(table) }
            }
            if let report = run.seriesCorrelations {
                for table in try report.exportTables() where !tables.contains(table) { tables.append(table) }
            }
            func appendReport<T: TabularReport>(_ report: T?) throws {
                guard let report else { return }
                try report.validate()
                if let batch = report as? GeneralizedPredictionBatch, tables.contains(where: batch.matchesStabilityTable) { return }
                let item = MinitabProjectOutput.TableSnapshot(report: report, inputs: run.inputs, parameters: run.parameters)
                for table in item.tables where !tables.contains(table) { tables.append(table) }
            }
            try appendReport(run.oneSampleNonparametric)
            try appendReport(run.rankTest)
            try appendReport(run.friedman)
            try appendReport(supplementalFit)
            try appendReport(run.generalizedPrediction)
            try appendReport(run.mixedPrediction)
            try appendReport(run.typeOneGage)
            try appendReport(run.emp)
            try appendReport(run.adf)
            try appendReport(run.boxCoxTimeSeries)
            try appendReport(run.attributeCapability)
            try appendReport(run.nonparametricCapability)
            try appendReport(run.nonnormalCapability)
            try appendReport(run.johnson)
            try appendReport(run.distributionIdentification)
            try appendReport(run.automatedCapability)
            try appendReport(run.attributeGage)
            try appendReport(run.expandedGage)
            try appendReport(run.surfacePlot)
            try appendReport(ResponseSurfaceAnalysis.Report(run))
            try appendReport(run.binaryFactorialAnalysis?.tabularFactorial)
            try appendReport(MinitabProjectOutput.MultivariateSnapshot(run))
            try appendReport(run.toleranceIntervals)
            try appendReport(run.acceptanceSampling)
            try appendReport(run.variableAcceptanceSampling)
            try appendReport(run.acceptanceDecision)
            let arima = run.arima.map { MinitabProjectOutput.ARIMASnapshot(model: $0, selection: run.automaticARIMA) }
            if let arima {
                try arima.validate()
                for table in arima.exportTables where !tables.contains(table) { tables.append(table) }
            }
            if let chart = run.gageRunChart, !tables.contains(where: GageRunChart.isExportSummary) {
                tables.append(chart.exportSummary)
            }
            let rareEventCharts = run.controlCharts?.filter { $0.kind == .g || $0.kind == .t } ?? []
            let tSettings = TTestReport.exportSettings(run)
            let metricHeaders = ["Показатель", "Значение"]
            let chartSummary = run.controlCharts != nil && run.metrics.count >= 2
                && ControlChartTables.usesSummary(run.minitabCommandLines ?? [])
            let metricTitle = chartSummary ? ControlChartTables.summaryTitle : nil
            let needsMetricTable = chartSummary || tSettings != nil || rareEventCharts.contains { $0.kind == .t }
            if !run.metrics.isEmpty, reportTables == nil || (needsMetricTable && !tables.contains(where: {
                $0.section == nil && $0.title == metricTitle && $0.headers == metricHeaders
            })) {
                tables.append(.init(section: nil, title: metricTitle, headers: metricHeaders,
                                    rows: run.metrics.map { [.text($0.name), .number($0.value)] }))
            }
            if !rareEventCharts.isEmpty {
                tables.removeAll {
                    ControlChartTables.isRareEventPointTable($0) || ControlChartTables.isRareEventDisplayTable($0)
                        || ControlChartTables.isStageLabelTable($0) || ControlChartTables.isObservationLimitTable($0)
                        || ControlChartTables.isSplitTable($0)
                }
                tables += rareEventCharts.map(ControlChartTables.table)
                tables += rareEventCharts.compactMap(ControlChartTables.displayTable)
                tables += rareEventCharts.compactMap(ControlChartTables.stageLabelTable)
                tables += rareEventCharts.compactMap(ControlChartTables.observationLimitTable)
                tables += rareEventCharts.compactMap(ControlChartTables.splitTable)
            }
            if let settings = SeriesTransforms.lagSettings(run) { tables.append(settings) }
            if let settings = TwoProportions.exportSettings(run) { tables.append(settings) }
            if let settings = OneProportion.exportSettings(run) { tables.append(settings) }
            if let settings = OneVariance.exportSettings(run) { tables.append(settings) }
            if let settings = OneSampleZ.exportSettings(run) { tables.append(settings) }
            if let settings = TwoVariances.exportSettings(run) { tables.append(settings) }
            if let tSettings { tables.append(tSettings) }
            let stratifiedSeries = useSummary ? nil : run.timeSeriesPlot.flatMap { MinitabTimeSeriesWriting.usesSnapshot($0) ? $0 : nil }
            if let stratifiedSeries, stratifiedSeries.options.categoricalLinePlot != true,
               stratifiedSeries.options.area == nil, !MinitabTimeSeriesWriting.usesSubsetSnapshot(stratifiedSeries),
               run.minitabTables == nil {
                try stratifiedSeries.validate()
                tables.append(MinitabTimeSeriesWriting.strataTable(stratifiedSeries))
            }
            if let plots = run.tTestPlots {
                try plots.validate()
                tables.removeAll(where: TTestPlots.isPlotTable)
                tables += plots.tables
            }
            let sheetID = run.worksheetID ?? sheetsByName[run.worksheet].flatMap { $0.count == 1 ? $0[0].id : nil }
            if run.minitabTables == nil, run.title == LinearRegressionResult.title,
               let fit = run.regression, let sheet = sheets.first(where: { $0.id == sheetID }) {
                let output = try fit.glmTables(in: sheet, requested: fit.model.hasConstant ? ["TEQUATION"] : [],
                                               diagnostics: nil, tests: [], means: [])
                tables = output + tables
            }
            var columnIDs = sheetID.flatMap { sourceColumnIDs[$0] } ?? [:]
            if run.minitabGraphCommand?.tableGroupPath != nil, project.isOutdated(run),
               let deleted = sheets.first(where: { $0.id == sheetID })?.minitabIdentity?.deletedColumns {
                for column in deleted.keys { columnIDs.removeValue(forKey: column) }
            }
            let source = sheetID.flatMap { identifiers[$0] } ?? ""
            let function = run.minitabCommandLines?.first { $0.hasPrefix("FUNCTION ") }
            let responseID = function?.matches(of: #/\bC[0-9]+\b/#).first.flatMap { columnIDs[String($0.output)] }
            var graphs = run.minitabGraphs ?? []
            if let graph = run.gageLinearity?.exportGraph {
                graphs.removeAll(where: GageLinearity.isExportGraph)
                graphs.append(graph)
            }
            var graphNodes = try graphs.compactMap { graph -> [String: Any]? in
                if let bars = graph.bars {
                    guard bars.isValid, let bounds = bars.bounds else { throw WorkbookReading.archiveError }
                    return barChartNode(bars, title: graph.title, bounds: bounds, responseID: responseID)
                }
                guard let map = graph.heatmap else { return nil }
                guard map.isValid else { throw WorkbookReading.archiveError }
                return heatmapNode(map, title: graph.title)
            }
            let authoredGraphTitles = [TwoVariances.title, EqualVariances.title, IntervalPlot.title, DescriptiveStatistics.title,
                                       CategoryPlots.Kind.boxplot.title, CategoryPlots.Kind.individual.title]
                + ResamplingMethod.allCases.map(\.title)
                + [AssistantGraphicalAnalysis.Kind.histogram, .boxplot, .individual].map(\.reportTitle)
                + [AssistantHypothesis.Kind.twoSD, .manySD].map(\.reportTitle)
            let treeNetGraphs = (run.title == TreeNetRegression.title || run.title == TreeNetRegression.partialDependenceTitle
                || run.title == TreeNetClassification.title || run.title == TreeNetClassification.discoveryTitle
                || run.title == TreeNetRegression.tuningSection || run.title == TreeNetClassification.tuningTitle
                || run.title == RandomForestRegression.title || run.title == RandomForestClassification.title)
                ? run.minitabGraphs : nil
            let authoredGraphs = (authoredGraphTitles.contains(run.title) || treeNetGraphs != nil || run.fittedMARS != nil)
                ? run.minitabGraphs ?? []
                : graphs.filter { CARTRegression.regressionGraphTitles.contains($0.title) }
            let binary = run.binaryFactorialAnalysis
            let binarySnapshotKey: MinitabProjectOutput.ExtraKey? = binary?.responseSurface == true ? .binaryResponseSurface
                : binary?.isDefinitiveScreening == true ? .binaryDefinitiveScreening : nil
            guard !tables.isEmpty || !graphNodes.isEmpty || !run.histogram.isEmpty || !authoredGraphs.isEmpty
                    || run.timeSeriesPlot != nil || run.trendAnalysis != nil || run.decomposition != nil
                    || run.doubleExponential != nil || run.movingAverage != nil || run.singleExponential != nil || run.holtWinters != nil
                    || run.attributeAgreement != nil || run.mixedPredictionModel != nil || arima != nil || run.fittedMARS != nil
                    || run.nativeMARS?.alternativeIndex != nil || run.automaticRegressionObjectID != nil
                    || run.multipleRegressionObjectID != nil || run.automaticClassificationModel != nil
                    || binarySnapshotKey != nil || run.isCARTClassification || run.predictiveOptimization != nil
                    || run.storedTreeNetRegression != nil || run.storedTreeNetClassification != nil
                    || run.storedRandomForestRegression != nil || run.storedRandomForestClassification != nil else {
                omittedReports += 1
                continue
            }
            for table in tables {
                try table.validate()
                guard table.rows.count <= remaining / table.headers.count else { throw Statistics.rangeError }
                remaining -= table.rows.count * table.headers.count
            }
            while prefixes.contains("commands/\(index)") { index += 1 }
            let base = "/commands/\(index)"
            let command = base + "/command"
            let group = base + "/groups/\(index + 1)/group"
            let outdated = project.isOutdated(run)
            let title = outdated ? run.title + " · прежняя версия листа" : run.title
            var record = run
            if !rareEventCharts.isEmpty, record.minitabSourceColumns == nil, !outdated,
               let sheetID, let input = run.inputs.first,
               let columnID = columnNames[sheetID]?[input.uppercased()] {
                record.minitabSourceColumns = [columnID]
            }
            var graphDocuments: [MinitabGraphWriting.Documents] = []
            var individualPlotRows: [String: MinitabProjectGraph.IndividualValuePlot.SourceRows] = [:]
            if !useSummary, let plot = run.timeSeriesPlot, MinitabTimeSeriesWriting.writesGraph(plot) {
                let activeSource = outdated ? nil : sheets.first { $0.id == run.worksheetID }
                for series in plot.series {
                    var columnPath: String?
                    if let activeSource, let path = worksheetPaths[activeSource.id],
                       let offset = activeSource.columns.firstIndex(where: { $0.id == series.id }) {
                        let column = activeSource.columns[offset]
                        if column.kind == series.kind, column.dataRowCount == series.values.count,
                           column.values.prefix(series.values.count).elementsEqual(series.values) {
                            columnPath = path + "/Data/Columns/\(offset)"
                        }
                    }
                    graphDocuments.append(try MinitabTimeSeriesWriting.document(plot, series: series,
                        title: plot.series.count > 1 ? plot.options.title + " · " + series.name : plot.options.title,
                        base: base, index: index + graphDocuments.count, sheet: source, name: run.worksheet,
                        sourceColumnPath: columnPath))
                }
            }
            if !useSummary, !run.histogram.isEmpty {
                let input = run.inputs.first ?? "Значение"
                let sheet = sheets.first { identifiers[$0.id] == source }
                let sourceColumn = run.minitabSourceColumns?.first
                let matches = sheet?.columns.filter { column in
                    column.kind == .numeric && (sourceColumn.map { column.id == $0 } ?? (column.name == input || column.id == input))
                } ?? []
                let grouped = run.minitabCommandLines?.contains { $0.hasPrefix("SEPARATE ") } == true
                let cutpoints = [run.histogram[0].lower] + run.histogram.map(\.upper)
                let manual = run.minitabCommandLines?.contains { $0.hasPrefix("CUTPOINT ") } == true
                let match = manual ? Statistics.matchesCutpoint : HistogramAutomaticIntervals.matchesBoundary
                let observations: Column?
                if !grouped, !project.isOutdated(run), matches.count == 1, let candidate = matches.first,
                   (try? Statistics.histogram(candidate.sampleNumbers, cutpoints: cutpoints, matchingBoundary: match)) == run.histogram {
                    observations = candidate
                    if record.minitabSourceColumns == nil { record.minitabSourceColumns = [candidate.id] }
                    if record.minitabCommandLines == nil { record.minitabCommandLines = ["HIST \(candidate.id)."] }
                } else {
                    observations = nil
                }
                graphDocuments.append(try MinitabHistogramWriting.frequency(
                    bins: run.histogram, title: title, xAxis: input, base: base, index: index,
                    worksheetID: source, worksheetName: sheet?.name ?? run.worksheet, archivedSource: observations
                ))
            }
            if let plots = run.tTestPlots {
                for sample in plots.samples {
                    guard let bins = sample.bins else { continue }
                    let snapshot = Column(id: "C1", name: sample.label, kind: .numeric, values: sample.values.map(Cell.number))
                    graphDocuments.append(try MinitabHistogramWriting.frequency(
                        bins: bins, title: TTestPlots.Kind.histogram.title + " · " + sample.label, xAxis: sample.label,
                        base: base, index: index + graphDocuments.count, worksheetID: source,
                        worksheetName: run.worksheet, archivedSource: snapshot, annotations: MinitabTTestGraphAnnotations(plots)
                    ))
                }
                for (plotKind, archiveKind) in [(TTestPlots.Kind.individual, MinitabGraphWriting.Kind.individual), (.boxplot, .boxplot)]
                    where plots.kinds.contains(plotKind) {
                    graphDocuments.append(try MinitabCategoryPlotWriting.document(
                        kind: archiveKind, plots: plots, base: base, index: index + graphDocuments.count,
                        worksheetID: source, worksheetName: run.worksheet
                    ))
                }
            }
            if let summary = run.twoVarianceSummary {
                graphDocuments.append(try MinitabCategoryPlotWriting.intervalDocument(
                    summary.ratios, confidence: summary.confidence, reference: summary.reference,
                    title: "Доверительные интервалы отношения", categoryAxis: "Метод", valueAxis: "Отношение \(summary.statistic)",
                    base: base, index: index + graphDocuments.count, worksheetID: source, worksheetName: run.worksheet
                ))
                graphDocuments.append(try MinitabCategoryPlotWriting.intervalDocument(
                    summary.samples, confidence: summary.confidence, reference: nil,
                    title: "Доверительные интервалы выборок", categoryAxis: "Выборка", valueAxis: "Выборочное \(summary.statistic)",
                    base: base, index: index + graphDocuments.count, worksheetID: source, worksheetName: run.worksheet
                ))
            }
            if let agreement = run.attributeAgreement {
                for (title, plot) in agreement.exportPlots {
                    graphDocuments.append(try MinitabCategoryPlotWriting.intervalDocument(
                        plot, title: title, base: base, index: index + graphDocuments.count,
                        worksheetID: source, worksheetName: run.worksheet
                    ))
                }
            }
            for graph in authoredGraphs where !useSummary {
                for histogram in graph.histograms ?? [] {
                    graphDocuments.append(try MinitabHistogramWriting.document(
                        histogram, title: graph.title, base: base, index: index + graphDocuments.count,
                        worksheetID: source, worksheetName: run.worksheet
                    ))
                }
                for plot in graph.individualValuePlots ?? [] {
                    if plot.showsIndividualSymbols == false {
                        graphDocuments.append(try MinitabCategoryPlotWriting.intervalDocument(
                            plot, title: graph.title,
                            base: base, index: index + graphDocuments.count, worksheetID: source, worksheetName: run.worksheet
                        ))
                    } else {
                        let document = try MinitabCategoryPlotWriting.document(
                            plot, title: graph.title, base: base, index: index + graphDocuments.count,
                            worksheetID: source, worksheetName: run.worksheet
                        )
                        let rows = plot.panels.map { $0.groups.map(\.sourceRows) }
                        if !outdated, rows.contains(where: { $0.contains(where: { $0?.isEmpty == false }) }) {
                            let key = try WorkbookReading.archiveKey(document.figurePath + ".json")
                            individualPlotRows[key] = rows
                        }
                        graphDocuments.append(document)
                    }
                }
                // RRFOREST stores the full diagnostics below. The extra residual boxplot
                // link makes Minitab 22.6 reject the entire project.
                if run.title == RandomForestRegression.title, treeNetGraphs != nil { continue }
                for plot in graph.boxplots ?? [] {
                    graphDocuments.append(try MinitabCategoryPlotWriting.document(
                        plot, title: graph.title, base: base, index: index + graphDocuments.count,
                        worksheetID: source, worksheetName: run.worksheet
                    ))
                }
            }
            for (offset, native) in graphDocuments.enumerated() {
                documents.append((native.graphPath + ".json", native.graph))
                documents.append((native.figurePath + ".json", native.figure))
                graphNodes.append(linkedGraphNode(path: native.graphPath, index: index + offset, kind: native.kind))
            }
            var seenDependencies = Set<String>()
            let dependencies = (record.minitabSourceColumns ?? []).compactMap { columnIDs[$0] }
                .filter { seenDependencies.insert($0).inserted }
            commands.append(commandInfo(record, title: title, uri: command, group: group, source: source, historical: outdated,
                                        dependencies: dependencies, columnIDs: record.minitabSourceColumns == nil ? [:] : columnIDs,
                                        columnNames: outdated ? [:] : sheetID.flatMap { columnNames[$0] } ?? [:]))
            if let model = variability[run.id] {
                try MinitabDOEModelRegistry.writeVariability(model, run: run, worksheetID: source, columnIDs: columnIDs,
                                                            listing: &listing, members: &modelMembers)
            }
            documents.append((command + ".json", ["Cmnds": graphDocuments.flatMap(\.commandLinks)]))
            var output = try outputGroup(tables, graphNodes: graphNodes)
            let diagnosticSnapshots = treeNetGraphs ?? (graphs.contains { $0.title == CARTRegression.fitsPlotTitle && $0.xy != nil }
                ? graphs : nil)
            var snapshots = try reportSnapshots(run, outdated: outdated, individualPlotRows: individualPlotRows,
                                                arima: arima, stratifiedSeries: stratifiedSeries,
                                                binarySnapshotKey: binarySnapshotKey, diagnosticSnapshots: diagnosticSnapshots,
                                                reliability: reliability, supplementalFit: supplementalFit, treeBudget: treeBudget)
            if let summary {
                snapshots[MinitabProjectOutput.ExtraKey.graphSummary.rawValue] =
                    try MinitabProjectOutput.Snapshot(result: summary, historical: outdated).encodedText()
            }
            if !snapshots.isEmpty { output["ExtraInformation"] = snapshots }
            if snapshots.isEmpty, let saved = run.minitabGraphCommand,
               let path = saved.tableGroupPath, let bytes = saved.members[path] {
                let ordered = try MinitabWorksheetWriting.orderedRecognizedTableGroup(bytes) ?? bytes
                members.append((group + ".json", ordered))
            } else if graphNodes.isEmpty {
                documents.append((group + ".json", output))
            } else {
                let barsOnly = graphNodes.allSatisfy { ($0["Data"] as? [String: Any])?["Type"] as? String == "barchart" }
                let bytes = try barsOnly
                    ? MinitabWorksheetWriting.orderedBarChartGroup(output)
                    : JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .withoutEscapingSlashes])
                // Minitab stores automatic divergence centers as a numeric NaN.
                let native = NSMutableString(string: String(decoding: bytes, as: UTF8.self)
                    .replacingOccurrences(of: #""DivergingCenterValue":null"#, with: #""DivergingCenterValue":NaN"#))
                let matrices = try NSRegularExpression(pattern: #""data":\[(?:\[[0-9eE.+,nult\-]*\],?)*\]"#)
                let serialized = native as String
                for match in matrices.matches(in: serialized, range: NSRange(location: 0, length: native.length)).reversed() {
                    let matrix = native.substring(with: match.range)
                    native.replaceCharacters(in: match.range, with: matrix.replacingOccurrences(of: "null", with: "NaN"))
                }
                members.append((group + ".json", Data((native as String).utf8)))
            }
            index += 1
        }
        let history = (project.workbook.minitabHistory ?? []) + project.sessionHistory.map(\.text)
        var extraInformation: [String: Any] = [:]
        if let lastModel = project.workbook.lastMARSModelID {
            extraInformation["CraftSigmaTab.LastMARSModelID"] = lastModel
        }
        if let lastModel = project.workbook.lastAutomaticRegressionModelID {
            extraInformation["CraftSigmaTab.LastAutomaticRegressionModelID"] = lastModel
        }
        if let lastModel = project.workbook.lastMultipleRegressionModelID {
            extraInformation["CraftSigmaTab.LastMultipleRegressionModelID"] = lastModel
        }
        if let lastModel = project.workbook.lastAutomaticClassificationModelID {
            extraInformation["CraftSigmaTab.LastAutomaticClassificationModelID"] = lastModel
        }
        if let lastModel = project.workbook.lastLogisticClassificationModelID {
            extraInformation["CraftSigmaTab.LastLogisticClassificationModelID"] = lastModel
        }
        if let links = project.workbook.relatedDocuments, !links.isEmpty {
            extraInformation["related_documents"] = links.map {
                ["document_type": $0.kind.rawValue, "path": $0.path, "description": $0.description]
            }
        }
        var reportLinks: [[String: Any]] = []
        if !project.reports.isEmpty {
            let items = project.reports.flatMap(\.items)
            let sourceRuns = Set(items.compactMap { $0.content.analysisID })
            let selections = Set(items.compactMap { item -> UUID? in
                guard case .output(let id, _, _) = item.content else { return nil }
                return id
            })
            let outputIDs = try reportOutputs(project.runs.filter { sourceRuns.contains($0.id) }, selections: selections,
                                              commands: commands, documents: documents, members: members)
            let reports = try MinitabReportArchive.write(project.reports, outputs: outputIDs)
            reportLinks = reports.links
            documents += reports.documents
            if !reports.graphSelections.isEmpty {
                extraInformation["CraftSigmaTab.ReportGraphSelections"] = reports.graphSelections
            }
            if !reports.singleSelections.isEmpty {
                extraInformation["CraftSigmaTab.ReportSingleSelections"] = reports.singleSelections
            }
        }
        let root: [String: Any] = [
            "Version": MinitabWorksheetWriting.version,
            "Worksheets": ["Items": links, "ExtraInformation": [:]],
            "Commands": ["Items": commands, "ExtraInformation": [:], "PendingUpdates": [], "Class_Version": [2]],
            "History": history, "Creator": project.workbook.projectDescription?.creator ?? "",
            "Date": project.workbook.projectDescription?.date ?? "", "Comments": project.workbook.projectDescription?.comments ?? "",
            "Id": project.workbook.minitabProjectID?.uuidString.lowercased() ?? uuid(), "NextSheet": nextSheet,
            "ExtraInformation": extraInformation, "Models": listing,
            "Reports": ["Items": reportLinks], "Class_Version": [3]
        ]
        for (path, bytes) in graphBlobs {
            guard modelMembers[path].map({ $0 == bytes }) != false else { throw WorkbookReading.archiveError }
            modelMembers[path] = bytes
        }
        members += modelMembers.keys.sorted().compactMap { path in modelMembers[path].map { ("/" + path, $0) } }
        let data = try MinitabWorksheetWriting.archive([("/project_metadata_20.json", root)] + documents, preserving: members)
        let warning = omittedReports > 0
            ? "Результатов без отдельного отчёта в MPX — \(omittedReports). Чтобы сохранить все результаты, сохраните проект в формате .sigmatab."
            : nil
        let modelWarning = unsupportedFactorial
            ? "Последняя модель факторного плана с весами или оценкой MLE недоступна для прогноза в Minitab. В MPX может остаться прежняя модель из исходного отчёта. Для прогноза сохраните проект в .sigmatab."
            : nil
        let predictionWarning = supplementalGeneralized
            ? "Для части моделей логистической или пуассоновской регрессии прогноз из MPX доступен только в Craft SigmaTab. Для работы в Minitab повторите анализ."
            : nil
        let linearWarning = missingLinear
            ? "В MPX войдут не все линейные модели. Чтобы повторить прогноз по этим расчётам, сохраните проект в .sigmatab."
            : nil
        let warnings = [warning, modelWarning, predictionWarning, linearWarning,
                        MinitabWorksheetWriting.emptyTextWarning(for: sheets)].compactMap { $0 }
        return (data, warnings.isEmpty ? nil : warnings.joined(separator: " "))
    }

    private static func reportOutputs(_ sourceRuns: [AnalysisRun], selections: Set<UUID>, commands: [[String: Any]],
                                      documents: [(String, [String: Any])], members: [(String, Data)])
        throws -> [UUID: MinitabReportArchive.Outputs] {
        let runs = Dictionary(sourceRuns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let objects = Dictionary(documents, uniquingKeysWith: { existing, _ in existing })
        let data = Dictionary(members, uniquingKeysWith: { existing, _ in existing })
        func bytes(at path: String) throws -> Data? {
            let key = "/" + (try WorkbookReading.archiveKey(path))
            if let bytes = data[key] { return bytes }
            return try objects[key].map { try JSONSerialization.data(withJSONObject: $0) }
        }
        var result: [UUID: MinitabReportArchive.Outputs] = [:]
        for command in commands {
            guard let id = (command["Id"] as? String).flatMap(UUID.init(uuidString:)), let run = runs[id],
                  let uri = command["Uri"] as? String, uri.hasSuffix("/command"),
                  let groups = command["OutputGroups"] as? [[String: Any]] else { continue }
            let base = try WorkbookReading.archiveKey(String(uri.dropLast("/command".count)))
            var ids: [String] = []
            var reportObjects: [MinitabProjectOutput.ReportObject] = []
            var budget = WorkbookReading.maxCells
            for group in groups {
                guard let uri = group["Uri"] as? String, let archiveData = try bytes(at: uri + ".json") else { continue }
                let output = try MinitabProjectOutput.decode(archiveData)
                ids += output.reportOutputIDs
                if selections.contains(id) {
                    reportObjects += output.results(budget: &budget, collectReportObjects: true) { uri in
                        MinitabProjectOutput.linkedGraph(uri, in: base) { try? bytes(at: $0) }
                    }.reportObjects
                }
            }
            let outputs = MinitabReportArchive.Outputs(all: ids, objects: reportObjects, run: run)
            guard result.updateValue(outputs, forKey: id) == nil else { throw WorkbookReading.archiveError }
        }
        return result
    }

    private static var modelPlaceholders: [[String: Any]] {
        [
            "ClassificationTree", "RegressionTree", "ClassificationTreeNet", "RegressionTreeNet",
            "ClassificationRandomForest", "RegressionRandomForest", "ClassificationMultiModel", "RegressionMultiModel",
            "BinaryLogisticRegression", "MultipleRegression", "PoissonRegression", "VariabilityFactorial",
            "BinaryFractionalFactorial", "FractionalFactorial", "SplitPlotFactorial", "GeneralFactorial",
            "BinaryGeneralFactorial", "ResponseSurfaceRegression", "BinaryResponseSurfaceRegression",
            "ForecastWithBestArima", "MarsRegression"
        ].map { ["Type": $0, "Uri": "", "NextTreeId": 1, "Items": [], "Class_Version": [2]] }
    }

    private static func commandInfo(_ run: AnalysisRun, title: String, uri: String, group: String, source: String, historical: Bool,
                                    dependencies: [String], columnIDs: [String: String], columnNames: [String: String]) -> [String: Any] {
        let commandLines = run.minitabCommandLines ?? []
        let tTests: Set<String> = ["ONET", "PAIR", "TWOT", "TWOS", "TWOSAMPLE"]
        let isTTest = commandLines.first.map { tTests.contains($0.prefix { !$0.isWhitespace }.uppercased()) } ?? false
        let chartVerbs = ControlCharts.MeasurementMethod.allCases.map(\.rawValue) + ControlChartKind.attributeKinds.compactMap(\.attributeCommand)
        let mainVerb = commandLines.first?.split(whereSeparator: { $0.isWhitespace || $0 == ";" || $0 == "." }).first?.uppercased() ?? ""
        let seriesOutputs: [String]
        switch mainVerb {
        case "TREND", "TREN": seriesOutputs = TrendAnalysis.Output.allCases.map(\.rawValue)
        case "DECOMP", "DECO": seriesOutputs = SeasonalDecomposition.Output.allCases.map(\.rawValue)
        case "MA", "SES": seriesOutputs = MovingAverage.Output.allCases.map(\.rawValue)
        case "DES": seriesOutputs = MovingAverage.Output.allCases.map(\.rawValue) + DoubleExponential.Component.allCases.map(\.rawValue)
        case "TSWINT", "TSWI": seriesOutputs = MovingAverage.Output.allCases.map(\.rawValue) + HoltWinters.Component.allCases.map(\.rawValue)
        case "ARIMA": seriesOutputs = ["FORECAST"]
        case "ATARIMA", "ATAR": seriesOutputs = AutomaticARIMA.Output.allCases.map(\.rawValue)
        default: seriesOutputs = []
        }
        let isControlChart = chartVerbs.contains(mainVerb) || mainVerb.count >= 4 && chartVerbs.contains { $0.hasPrefix(mainVerb) }
        let chartInputs = ["STAMP", "HPROCESS", "OMIT", "ESTIMATE", "TEST", "MU", "SIGMA", "ZSIGMA", "P", "RSUB"]
        let lines: [[String: Any]] = commandLines.map {
            let original = $0
            let rawVerb = String(original.prefix { !$0.isWhitespace })
            let verb = rawVerb.uppercased()
            let storesTTest = isTTest && ["SPVA", "SPVALUE", "SCON", "SCONF"].contains(verb)
            let chartLine = isControlChart && (verb == mainVerb || chartInputs.contains { $0 == verb || $0.prefix(4) == verb })
            let gageRunColumn = mainVerb == "RNGAGE" && ["PARTS", "OPERS", "RESPONSE", "TRIAL", "TRIALS"]
                .contains { $0 == verb || $0.prefix(4) == verb }
            let seriesOutput = seriesOutputs.contains { $0 == verb || $0.prefix(4) == verb }
            let arimaInputs = ["ARIMA", "ATARIMA", "ATAR"].contains(mainVerb) ? ["STARTING", "GTSERIES"] : []
            let seriesColumn = !seriesOutputs.isEmpty && ([mainVerb, "STAMP", "GVARIABLE"] + arimaInputs)
                .contains { $0 == verb || $0.prefix(4) == verb }
            let nonlinearVariables = ["RESPONSE","CONTINUOUS","WEIGHT","GVARIABLE","EXPECTATION","PCONTINUOUS","PFITS","PSEFITS","CLIMITS","PLIMITS","FITS","RESIDUALS","SPARAMETERS","SSEPARAMETERS"]
            let ordinal = ["OLOGISTIC","OLOG","NLOGISTIC","NLOG"].contains(mainVerb)
            let ordinalStores = ["COEFFICIENTS","SECOEFFICIENTS","EPROBABILITY","CUMPROBABILITY","NTRIALS","NOCCUR"]
            let ordinalOutput = ordinal && ordinalStores.contains { $0 == verb || $0.prefix(4) == verb }
            let optimizationVariable = mainVerb == "MMOPT" && ["DSTORE", "DSTO", "DLEVELS", "DLEV"].contains(verb)
            let hasVariables = optimizationVariable || ["MOVERCONT","MOVE","RMCONTOUR","RMCO","MSURFACE","MSUR","MMOPT"].contains(verb) || ordinalOutput || (ordinal && ["OLOGISTIC","NLOGISTIC","FACTORS","FREQUENCY","START","ORDER","REFERENCE"].contains { $0 == verb || $0.prefix(4) == verb }) || (["NLINEAR","NLIN"].contains(mainVerb) && nonlinearVariables.contains { $0 == verb || $0.prefix(4) == verb }) || mainVerb == "PLS" || (mainVerb == "OREG" && (["OREG", "PREDICT", "PRED", "GVARIABLE", "GVAR"].contains(verb) || OrthogonalRegression.storageOptions.contains { $0 == verb || $0.prefix(4) == verb })) || (["MANOVA", "MANO"].contains(mainVerb) && ([mainVerb, "MANOVA", "MANO", "COVARIATES", "COVA", "WEIG", "WEIGHTS"].contains(verb) || GeneralMANOVA.storedSeries.contains { $0 == verb || $0.prefix(4) == verb })) || (["ANOVA", "ANOV"].contains(mainVerb) && [mainVerb, "MANOVA", "MANO", "RANDOM", "RAND", "MEANS", "MEAN", "FITS", "RESI", "RESIDUALS"].contains(verb)) || (mainVerb == "ANOM" && ["NORMAL", "NORM"].contains(verb)) || chartLine || storesTTest || tTests.contains(verb)
                || ["DESCRIBE", "DESC", "INFO", "HIST", "CUTPOINT", "SEPARATE", "HMAP", "NCHART", "PARETO", "RUNCHART", "CUSUM", "VMASK", "EWMACHART", "MACHART", "ZONE", "GENVAR", "TSQUARED", "TSGV", "MEWMA", "RSUB", "COUNTS", "BY", "FUNCTION",
                                "RVARIABLE", "CVARIABLE", "CLUSTER", "STACK", "FITLINE", "GVARIABLE", "ANOM", "MAIN", "INTERACT", "INTE", "FACPLOT", "FACTOR", "FACTORS",
                                "RESPONSE", "CONTINUOUS", "CATEGORICAL", "WEIGHT", "WEIGHTS"].contains(verb)
            let matches = hasVariables || gageRunColumn || seriesColumn || seriesOutput
                ? original.matches(of: #/"(?:[^"]|"")*"|'(?:[^']|'')*'|\b[Cc][0-9]+\b/#) : []
            let slots: [[String: Any]] = matches.enumerated().compactMap { index, match in
                let token = match.output
                let column: String?
                if token.first == "'" {
                    let namedInput = optimizationVariable || ["MOVERCONT","MOVE","RMCONTOUR","RMCO","MSURFACE","MSUR","MMOPT"].contains(verb) || ordinal || chartLine || ["MAIN", "INTERACT", "INTE", "ANOM", "ANOV", "ANOVA", "MANO", "MANOVA", "OREG", "PLS", "NLINEAR", "NLIN"].contains(mainVerb) || ["NCHART", "FUNCTION", "CLUSTER", "HMAP", "RVARIABLE", "CVARIABLE", "HIST", "SEPARATE"].contains(verb)
                    guard namedInput || gageRunColumn || seriesColumn || seriesOutput else { return nil }
                    let name = token.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
                    column = columnNames[name.uppercased()]
                } else {
                    column = token.uppercased()
                }
                guard let column, let identifier = columnIDs[column] else { return nil }
                let range = NSRange(match.range, in: original)
                return ["Begin": range.location, "Length": range.length, "Variables": [identifier],
                        "Output": storesTTest || ordinalOutput || seriesOutput || (mainVerb == "ARIMA" && verb == mainVerb && index > 0)
                            || (optimizationVariable && verb.hasPrefix("DSTO")),
                        "Class_Version": [2]]
            }
            return ["Original": original, "Expression": "", "Slots": slots, "TemplateExpression": "", "Class_Version": [2]]
        }
        return [
            "Id": run.id.uuidString.lowercased(), "Uri": uri, "Status": 0, "DependentColumns": dependencies,
            "CommandLines": lines, "Executed": "", "InputWorksheet": source, "OutputWorksheet": source,
            "StatGuideId": 0, "ExtraInformation": historical ? ["CraftSigmaTab.Historical.v1": "true"] : [:], "Tag": "", "MinVersion": 0,
            "WorksheetDependencies": source.isEmpty ? [] : [source], "Category": 0, "Context": 0,
            "OutputGroups": [["Title": title, "Uri": group]], "IsTrackingUpdates": false, "Module": "",
            "LiveLinkingIdMapping": [], "ParsedCommand": [:], "WorksheetVarsSnapshot": [],
            "LiveLinkingIdVersion": 2024.0703, "PostAnalysisData": [:], "Class_Version": [17]
        ]
    }

    private static func reportSnapshots(
        _ run: AnalysisRun, outdated: Bool,
        individualPlotRows: [String: MinitabProjectGraph.IndividualValuePlot.SourceRows],
        arima: MinitabProjectOutput.ARIMASnapshot?, stratifiedSeries: TimeSeriesPlot.Result?,
        binarySnapshotKey: MinitabProjectOutput.ExtraKey?, diagnosticSnapshots: [MinitabProjectGraph]?,
        reliability: MinitabProjectOutput.ReliabilitySnapshot?, supplementalFit: StoredGeneralizedModel?,
        treeBudget: BoostingTreeArchive.Budget
    ) throws -> [String: String] {
        // Keep the statistical snapshots alongside the standard Minitab output.
        var snapshots: [String: String] = [:]
        if !individualPlotRows.isEmpty {
            snapshots[MinitabProjectOutput.ExtraKey.individualPlotRows.rawValue] =
                try MinitabProjectOutput.Snapshot(result: individualPlotRows, historical: false).encodedText()
        }
        if let line = run.fittedLine {
            try line.validate()
            snapshots[MinitabProjectOutput.ExtraKey.fittedLine.rawValue] =
                try MinitabProjectOutput.Snapshot(result: line, historical: outdated).encodedText()
        }
        if let agreement = run.attributeAgreement {
            try agreement.validate()
            snapshots[MinitabProjectOutput.ExtraKey.attributeAgreement.rawValue] =
                try MinitabProjectOutput.Snapshot(result: agreement, historical: outdated).encodedText()
        }
        if let study = run.gageRR {
            let item = MinitabProjectOutput.GageSnapshot(study: study, metrics: run.metrics)
            snapshots[MinitabProjectOutput.ExtraKey.gageRR.rawValue] =
                try MinitabProjectOutput.Snapshot(result: item, historical: outdated).encodedText()
        }
        if let study = run.gageLinearity {
            try study.validate()
            snapshots[MinitabProjectOutput.ExtraKey.gageLinearity.rawValue] =
                try MinitabProjectOutput.Snapshot(result: study, historical: outdated).encodedText()
        }
        if let chart = run.gageRunChart {
            try chart.validate()
            snapshots[MinitabProjectOutput.ExtraKey.gageRunChart.rawValue] =
                try MinitabProjectOutput.Snapshot(result: chart, historical: outdated).encodedText()
        }
        if let trend = run.trendAnalysis {
            try trend.validate()
            snapshots[MinitabProjectOutput.ExtraKey.trendAnalysis.rawValue] =
                try MinitabProjectOutput.Snapshot(result: trend, historical: outdated).encodedText()
        }
        if let decomposition = run.decomposition {
            try decomposition.validate()
            snapshots[MinitabProjectOutput.ExtraKey.seasonalDecomposition.rawValue] =
                try MinitabProjectOutput.Snapshot(result: decomposition, historical: outdated).encodedText()
        }
        if let doubleExponential = run.doubleExponential {
            try doubleExponential.validate()
            snapshots[MinitabProjectOutput.ExtraKey.doubleExponential.rawValue] =
                try MinitabProjectOutput.Snapshot(result: doubleExponential, historical: outdated).encodedText()
        }
        if let kMeans = run.kMeans {
            snapshots[MinitabProjectOutput.ExtraKey.kMeans.rawValue] =
                try MinitabProjectOutput.Snapshot(result: kMeans, historical: outdated).encodedText()
        }
        if let correlations = run.seriesCorrelations {
            snapshots[MinitabProjectOutput.ExtraKey.correlations.rawValue] =
                try MinitabProjectOutput.Snapshot(result: correlations, historical: outdated).encodedText()
        }
        if let movingAverage = run.movingAverage {
            try movingAverage.validate()
            snapshots[MinitabProjectOutput.ExtraKey.movingAverage.rawValue] =
                try MinitabProjectOutput.Snapshot(result: movingAverage, historical: outdated).encodedText()
        }
        if let singleExponential = run.singleExponential {
            try singleExponential.validate()
            snapshots[MinitabProjectOutput.ExtraKey.singleExponential.rawValue] =
                try MinitabProjectOutput.Snapshot(result: singleExponential, historical: outdated).encodedText()
        }
        if let holtWinters = run.holtWinters {
            try holtWinters.validate()
            snapshots[MinitabProjectOutput.ExtraKey.holtWinters.rawValue] =
                try MinitabProjectOutput.Snapshot(result: holtWinters, historical: outdated).encodedText()
        }
        if let arima {
            snapshots[MinitabProjectOutput.ExtraKey.arima.rawValue] =
                try MinitabProjectOutput.Snapshot(result: arima, historical: outdated).encodedText()
        }
        if let mars = run.fittedMARS {
            try mars.validate()
            snapshots[MinitabProjectOutput.ExtraKey.marsRegression.rawValue] =
                try MinitabProjectOutput.Snapshot(result: mars, historical: outdated).encodedText()
        }
        if let objectID = run.automaticRegressionObjectID ?? run.multipleRegressionObjectID {
            let payload: AutomaticRegression.Archive.Payload? = run.regression.map { .linear($0) }
                ?? run.storedCARTRegression.map { .cart($0) }
            let archive = AutomaticRegression.Archive(objectID: objectID, payload: payload,
                                                      training: run.automaticRegressionTraining,
                                                      isLinearAlternative: run.multipleRegressionObjectID == nil ? nil : true)
            try archive.validate()
            snapshots[MinitabProjectOutput.ExtraKey.automaticRegression.rawValue] =
                try MinitabProjectOutput.Snapshot(result: archive, historical: outdated).encodedText()
        }
        if let model = run.automaticClassificationModel {
            let archive = AutomaticClassification.Archive(model: model, logistic: run.binaryLogistic)
            try archive.validate()
            _ = try AutomaticClassification.Forecast(run)
            snapshots[MinitabProjectOutput.ExtraKey.automaticClassification.rawValue] =
                try MinitabProjectOutput.Snapshot(result: archive, historical: outdated).encodedText()
        }
        if let model = run.nativeMARS, model.alternativeIndex != nil {
            let snapshot = MinitabProjectOutput.NativeMARSAlternative(model: model, graphs: run.minitabGraphs,
                                                                     parameters: run.parameters, metrics: run.metrics)
            try snapshot.validate()
            snapshots[MinitabProjectOutput.ExtraKey.nativeMARSAlternative.rawValue] =
                try MinitabProjectOutput.Snapshot(result: snapshot, historical: outdated).encodedText()
        }
        if let stratifiedSeries {
            snapshots[MinitabProjectOutput.ExtraKey.stratifiedTimeSeries.rawValue] =
                try MinitabProjectOutput.Snapshot(result: stratifiedSeries, historical: outdated).encodedText()
        }
        if let capability = run.normalCapability {
            snapshots[MinitabProjectOutput.ExtraKey.normalCapability.rawValue] =
                try MinitabProjectOutput.Snapshot(result: capability, historical: outdated).encodedText()
        }
        func storeReport<T: TabularReport>(_ report: T?, key: MinitabProjectOutput.ExtraKey) throws {
            guard let report else { return }
            let item = MinitabProjectOutput.TableSnapshot(report: report, inputs: run.inputs, parameters: run.parameters)
            snapshots[key.rawValue] =
                try MinitabProjectOutput.Snapshot(result: item, historical: outdated).encodedText()
        }
        try storeReport(run.oneSampleNonparametric, key: .oneSample)
        try storeReport(run.rankTest, key: .rankTest)
        try storeReport(run.friedman, key: .friedman)
        if !outdated { try storeReport(supplementalFit, key: .generalizedModel) }
        try storeReport(run.generalizedPrediction, key: .batchPrediction)
        try storeReport(run.mixedPrediction, key: .mixedPrediction)
        try storeReport(run.typeOneGage, key: .typeOneGage)
        try storeReport(run.emp, key: .emp)
        try storeReport(run.adf, key: .adf)
        try storeReport(run.boxCoxTimeSeries, key: .boxCoxTimeSeries)
        try storeReport(run.attributeCapability, key: .attributeCapability)
        try storeReport(run.nonparametricCapability, key: .nonparametricCapability)
        try storeReport(run.nonnormalCapability, key: .nonnormalCapability)
        try storeReport(run.johnson, key: .johnson)
        try storeReport(run.distributionIdentification, key: .distributionIdentification)
        try storeReport(run.automatedCapability, key: .automatedCapability)
        try storeReport(run.attributeGage, key: .attributeGage)
        try storeReport(run.expandedGage, key: .expandedGage)
        try storeReport(run.surfacePlot, key: .surfaceGrid)
        try storeReport(ResponseSurfaceAnalysis.Report(run), key: .surfaceAnalysis)
        try storeReport(run.binaryFactorialAnalysis?.tabularFactorial, key: .binaryFactorial)
        try storeReport(MinitabProjectOutput.MultivariateSnapshot(run), key: .multivariate)
        try storeReport(run.toleranceIntervals, key: .toleranceIntervals)
        try storeReport(run.acceptanceSampling, key: .acceptanceSampling)
        try storeReport(run.variableAcceptanceSampling, key: .variableAcceptanceSampling)
        try storeReport(run.acceptanceDecision, key: .acceptanceDecision)
        if let mood = run.moodMedian {
            snapshots[MinitabProjectOutput.ExtraKey.moodMedian.rawValue] =
                try MinitabProjectOutput.Snapshot(result: mood, historical: outdated).encodedText()
        }
        if let factorial = run.factorialAnalysis {
            snapshots[MinitabProjectOutput.ExtraKey.factorialAnalysis.rawValue] =
                try MinitabProjectOutput.Snapshot(result: factorial, historical: outdated).encodedText()
        }
        if let binary = run.binaryFactorialAnalysis, let binarySnapshotKey {
            try binary.validate()
            snapshots[binarySnapshotKey.rawValue] = try MinitabProjectOutput.Snapshot(result: binary, historical: outdated).encodedText()
        }
        if let anova = run.oneWayANOVA {
            snapshots[MinitabProjectOutput.ExtraKey.oneWayANOVA.rawValue] =
                try MinitabProjectOutput.Snapshot(result: anova, historical: outdated).encodedText()
        }
        if run.title == PredictiveModelDiagram.title {
            try PredictiveModelDiagram.validate(run.parameters)
            snapshots[MinitabProjectOutput.ExtraKey.predictiveModelDiagram.rawValue] =
                try MinitabProjectOutput.Snapshot(result: run.parameters, historical: outdated).encodedText()
        }
        if let profile = run.predictiveOptimization {
            snapshots[MinitabProjectOutput.ExtraKey.predictiveOptimization.rawValue] =
                try MinitabProjectOutput.Snapshot(result: profile, historical: outdated).encodedText()
        }
        if let optimization = run.responseOptimization {
            snapshots[MinitabProjectOutput.ExtraKey.responseOptimization.rawValue] =
                try MinitabProjectOutput.Snapshot(result: optimization, historical: outdated).encodedText()
        }
        if let mixed = run.mixedPredictionModel {
            snapshots[MinitabProjectOutput.ExtraKey.mixedEffectsModel.rawValue] =
                try MinitabProjectOutput.Snapshot(result: mixed, historical: outdated).encodedText()
        }
        if let diagnosticSnapshots, !diagnosticSnapshots.isEmpty {
            guard diagnosticSnapshots.allSatisfy(\.isValid),
                  diagnosticSnapshots.count <= TreeNetRegression.maximumGraphs else { throw WorkbookReading.archiveError }
            snapshots[MinitabProjectOutput.ExtraKey.treeNetGraphs.rawValue] =
                try MinitabProjectOutput.Snapshot(result: diagnosticSnapshots, historical: outdated).encodedText()
        }
        if let treeNet = run.storedTreeNetRegression {
            try treeNet.validate()
            snapshots[MinitabProjectOutput.ExtraKey.treeNetRegression.rawValue] =
                try MinitabProjectOutput.Snapshot(result: treeNet, historical: outdated).encodedText(treeBudget: treeBudget)
        }
        if let forest = run.storedRandomForestRegression {
            try RandomForestRegression.validate(forest)
            snapshots[MinitabProjectOutput.ExtraKey.randomForestRegression.rawValue] =
                try MinitabProjectOutput.Snapshot(result: forest, historical: outdated).encodedText(treeBudget: treeBudget)
        }
        if let forest = run.storedRandomForestClassification {
            try forest.validate()
            snapshots[MinitabProjectOutput.ExtraKey.randomForestClassification.rawValue] =
                try MinitabProjectOutput.Snapshot(result: forest, historical: outdated).encodedText(treeBudget: treeBudget)
        }
        if let treeNet = run.storedTreeNetClassification {
            try treeNet.validate()
            snapshots[MinitabProjectOutput.ExtraKey.treeNetClassification.rawValue] =
                try MinitabProjectOutput.Snapshot(result: treeNet, historical: outdated).encodedText()
        }
        if run.isCARTClassification, let cart = run.cartArchive {
            try cart.validateClassification()
            snapshots[MinitabProjectOutput.ExtraKey.cartClassification.rawValue] =
                try MinitabProjectOutput.Snapshot(result: cart, historical: outdated).encodedText()
        }
        if let reliability {
            snapshots[MinitabProjectOutput.ExtraKey.reliability.rawValue] =
                try MinitabProjectOutput.Snapshot(result: reliability, historical: outdated).encodedText()
        }
        return snapshots
    }

    private static func outputGroup(_ tables: [MinitabProjectTable], graphNodes: [[String: Any]]) throws -> [String: Any] {
        let outputs = try tables.map { table -> [String: Any] in
            var payload = commonOutput(classID: 406, version: [1, 5, 1, 3])
            let columns = try table.headers.enumerated().map { index, header in
                try tableColumn(header, cells: table.rows.map { $0[index] })
            }
            payload.merge([
                "Titles": table.title.map { [textOutput($0)] } ?? [], "Footnotes": [], "DefRowCountSet": false,
                "DefRowCount": 0, "RowNumber": 0, "ColNumber": 0, "MaxTotemPoleColumnLabel": 0,
                "RowBreakLines": [], "RowBreaks": [], "StringBreakLabels": [], "TableCol": columns,
                "IsConstrained": false, "IsGroupedToPreviousTable": false, "IsNextTableGrouped": false, "Interactive": false,
                "TableRowTree": [], "TableRowTreeClassMetadataCounts": [], "TableRowTreeClassMetadataValues": [],
                "TableRowTreeClassMetadataFormattedValues": [], "TableRowTreeClassMetadataSources": []
            ]) { _, new in new }
            let result = node(payload)
            guard let section = table.section else { return result }
            var parent = commonOutput(classID: 1365, version: [1, 3])
            var title = commonOutput(classID: 397, version: [1, 1, 1, 3])
            title["Base"] = section
            title["MakeSubstitutions"] = true
            title["SentenceValues"] = []
            parent["Title"] = title
            return node(parent, children: [result])
        }
        return ["Id": uuid(), "Note": "", "InputDecimalSeparator": ".", "OutputDecimalSeparator": ".",
                "GroupingSymbol": ",", "ListSeparator": ",", "ErrorText": "", "ErrorPosition": -1,
                "TitleOutput": NSNull(), "ExtraInformation": [:], "Outputs": outputs + graphNodes]
    }

    private static func linkedGraphNode(path: String, index: Int, kind: MinitabGraphWriting.Kind) -> [String: Any] {
        var payload = commonOutput(classID: 157, version: [1, 2, 1, 3])
        payload.merge(["IgnoreBriefZero": true, "Titles": [], "Footnotes": [], "StatGuideId": 0, "GraphId": -1,
                       "IsBuiltIn": true, "IsStandAloneGraph": false, "Title": "", "GraphDocLinkID": index]) { _, value in value }
        var link = node(payload)
        link["GraphDoc"] = path
        if kind == .histogram {
            link["EditingAttributes"] = ["igraph": true, "type": "histogram", "version": uuid(),
                                         "can_export": true, "width": "default", "height": "default"]
        }
        return link
    }

    private static func categoricalAxis(_ title: String, opposite: Bool = false) -> [String: Any] {
        ["ClassId": 1389, "Title": title, "CategoricalLevels": [], "Opposite": opposite, "Class_Version": [1, 3]]
    }

    private static func barChartNode(_ bars: MinitabProjectGraph.Bars, title: String, bounds: ClosedRange<Double>,
                                     responseID: String?) -> [String: Any] {
        let matrix = bars.values.map { row in row.map { $0.map { $0 as Any } ?? NSNull() } }
        let series: [String: Any] = ["ClassId": 1393, "data": matrix, "Labels": bars.labels, "Class_Version": [1, 1]]
        var extra: [String: Any] = ["stack": bars.stacked, "tickPlacement": "on",
            "categoricalVariables": ["xAxis": [["label": bars.categoryAxis, "levels": bars.categories] as [String: Any]]]]
        extra["overlayColumnLabel"] = bars.seriesAxis
        extra["inverted"] = bars.horizontal
        let formatting: [String: Any] = ["Type": 1, "DecimalPlace": 3, "ThousandsSep": true,
            "CurrencySymbol": "", "UseParenthesesForNegCurrency": false, "CurrencySymbolAtEnd": false,
            "ExtraSpaceWithCurrency": false]
        var yAxis = formatting
        yAxis.merge(["ClassId": 1387, "Title": bars.valueAxis,
                     "Range": ["Min": bounds.lowerBound, "Max": bounds.upperBound == 0 && bounds.lowerBound == 0 ? 1 : bounds.upperBound],
                     "TickPositions": [], "WriteZeroSpanRange": false, "Class_Version": [1, 2]]) { _, new in new }
        var legend = formatting
        legend.merge(["ClassId": 1391, "Title": bars.seriesAxis ?? "", "Type": 0, "Class_Version": [1, 1]]) { _, new in new }
        let liveID = responseID.map { "nbar_chart_" + $0 } ?? "nbar_chart"
        return chartNode(type: "barchart", title: title, liveID: liveID, xTitle: bars.categoryAxis,
                         yTitle: bars.valueAxis, fields: [
            "DisplayLegend": bars.seriesAxis != nil, "ExtraInfo": extra, "Series": series,
            "XAxis": categoricalAxis(bars.categoryAxis), "YAxis": yAxis, "Legend": legend, "ColorAxis": NSNull()
        ])
    }

    private static func heatmapNode(_ map: MinitabProjectGraph.Heatmap, title: String) -> [String: Any] {
        let tiles: [[String: Any]] = map.tiles.map { ["XMid": Double($0.x), "YMid": Double($0.y), "Statistic": $0.value] }
        let series: [String: Any] = ["ClassId": 1386, "XBins": ["Start": -0.5, "Interval": 1.0, "Count": map.columns.count],
            "YBins": ["Start": -0.5, "Interval": 1.0, "Count": map.rows.count], "BinStatistics": tiles, "Class_Version": [1, 4]]
        let variables = ["xAxis": [["label": map.columnAxis, "levels": map.columns] as [String: Any]],
                         "yAxis": [["label": map.rowAxis, "levels": map.rows] as [String: Any]]]
        let extra: [String: Any] = ["categoricalVariables": variables, "xBinCt": Double(map.columns.count),
            "yBinCt": Double(map.rows.count), "xBinNesting": 1.0, "yBinNesting": 1.0, "tooltipLabel": map.statistic]
        let formatting: [String: Any] = ["Type": 1, "DecimalPlace": 3, "ThousandsSep": true, "CurrencySymbol": "",
            "UseParenthesesForNegCurrency": false, "CurrencySymbolAtEnd": false, "ExtraSpaceWithCurrency": false]
        let center: Any = map.center.map { $0 as Any } ?? NSNull()
        let ticks = map.low == map.high ? [map.low] : [map.low, map.low * 0.5 + map.high * 0.5, map.high]
        var legend = formatting
        legend.merge(["ClassId": 1392, "Title": map.statistic, "Subtitle": "", "GradientType": 0,
                      "DivergingCenterValue": center, "TickPositions": ticks, "Class_Version": [1, 1]]) { _, new in new }
        let colorAxis: [String: Any] = ["ClassId": 1398, "GradientType": 0, "DivergingCenterValue": center,
            "Range": ["Min": map.low, "Max": map.high], "TickPositions": ticks, "Formatting": formatting, "Class_Version": [1, 1]]
        return chartNode(type: "heatmap", title: title, liveID: "heat_map", xTitle: map.columnAxis,
                         yTitle: map.rowAxis, fields: [
                    "DisplayLegend": true, "ExtraInfo": extra, "Series": series,
                    "XAxis": categoricalAxis(map.columnAxis, opposite: map.upperXAxis), "YAxis": categoricalAxis(map.rowAxis),
                    "Legend": legend, "ColorAxis": colorAxis])
    }

    private static func chartNode(type: String, title: String, liveID: String, xTitle: String, yTitle: String,
                                  fields: [String: Any]) -> [String: Any] {
        var data = commonOutput(classID: 1384, version: [1, 7, 3])
        data.merge(["LiveLinkingId": liveID, "Type": type, "Title": title,
                    "Subtitle": "", "Footnote": "", "BuiltIn": false, "Version": 4,
                    "ZAxis": NSNull()]) { _, new in new }
        data.merge(fields) { _, new in new }
        var result = node(data)
        result["EditingAttributes"] = ["type": type, "version": uuid(), "can_export": true,
            "width": "default", "height": "default", "graph_edits": [
                "title": ["text": title, "visible": !title.isEmpty] as [String: Any],
                "x_axis": ["text": xTitle, "visible": true] as [String: Any],
                "y_axis": ["text": yTitle, "visible": true] as [String: Any]
            ]] as [String: Any]
        return result
    }

    private static func tableColumn(_ header: String, cells: [Cell]) throws -> [String: Any] {
        let text = cells.contains { if case .text = $0 { return true }; return false }
        let mixed = text && cells.contains { $0.number != nil }
        let missing = WorkbookReading.minitabMissingNumber
        var payload = commonOutput(classID: mixed ? 411 : text ? 410 : 412, version: [1, 7, 3])
        let label: [String: Any] = ["ClassId": 396, "Umbrella": false, "ConvertedToString": false, "MaxWidth": 0,
                                    "SpanColumnCt": 0, "Label": header, "String": ["Key": 0],
                                    "SpanLabelAlignment": 2, "Class_Version": [2]]
        func formatBase(_ marker: String) -> [String: Any] {
            ["AutoFormat": true, "MissingValueLabel": marker, "PrevMissingValueLabel": marker, "StrToStr": [], "DataToStr": []]
        }
        func numericFormat(_ values: [Double]) -> [String: Any] {
            let numbers = values.lazy.filter { $0 != missing }
            let automatic = MinitabWorksheetWriting.automaticNumericFormat(values)
            return formatBase("*").merging([
                "ClassId": 17, "Numeric": automatic.numeric, "NumDecPlaces": automatic.decimals, "PlacesToLeft": automatic.left,
                "MinValue": numbers.min() ?? 0, "MaxValue": numbers.max() ?? 0, "Subtype": automatic.subtype,
                "ShowFullPrecision": false, "Class_Version": [3, 1]
            ]) { _, new in new }
        }
        func textFormat(_ width: Int) -> [String: Any] {
            formatBase("").merging(["ClassId": 18, "CharCt": width, "Class_Version": [1, 1]]) { _, new in new }
        }
        let format: [String: Any]
        if mixed {
            format = numericFormat(cells.compactMap(\.number))
            payload["Cells"] = try cells.map { cell -> [String: Any] in
                if case .text(let value) = cell {
                    return ["Key": 2, "Value": ["ClassId": 408, "Missing": "", "String": textOutput(value),
                        "Format": ["Key": 3, "Value": textFormat(value.utf16.count)]] as [String: Any]]
                }
                let value = cell.number ?? missing
                guard value.isFinite, cell == .missing || abs(value) != missing else { throw invalidTable }
                return ["Key": 1, "Value": ["ClassId": 407, "Value": value, "MissingNumeric": missing, "Missing": "*",
                    "Format": ["Key": 1, "Value": numericFormat([value])]] as [String: Any]]
            }
        } else if text {
            let values = try cells.prefix((cells.lastIndex { $0 != .missing } ?? -1) + 1).map { cell -> String in
                if cell == .missing { return "" }
                guard case .text(let value) = cell else { throw invalidTable }
                return value
            }
            format = textFormat(values.map { $0.utf16.count }.max() ?? 0)
            payload["StringValues"] = values.map(textOutput)
        } else {
            let values = try cells.map { cell -> Double in
                if cell == .missing { return missing }
                guard let value = cell.number, value.isFinite, value != missing else { throw invalidTable }
                return value
            }
            format = numericFormat(values)
            payload.merge(["SeparateAutoFormat": false, "SpecialText": [], "Values": values,
                           "SpecialValueStrings": [], "SeparateAutoFormat_DEP": false]) { _, new in new }
        }
        payload.merge([
            "Align": text ? 1 : 3, "Style": 0, "Truncate": false, "Blocking": false, "CanBreak": true,
            "Changed": false, "IsRowLabels": text && !mixed, "LabelChanged": true, "Umbrella": false, "LabelRowCount": 0,
            "LeftMargin": 0, "RightMargin": 2, "MaxColWidth": 24, "LeftDecoration": "", "RightDecoration": "",
            "FootnoteMarkers": [], "Format": ["Key": text && !mixed ? 3 : 1, "Value": format], "SpanningLabelExists": false,
            "Labels": [], "UnformattedLabels": [label], "LabelLevels": [], "WidthPercentage": 1,
            "UserEnteredDecimalPlaces": -1, "ValueTags": [], "WrapThreshold": Int32.max, "ClassInfoValues": [],
            "ClassInfoFormattedValues": [], "ClassInfoSources": [], "CellFormats": []
        ]) { _, new in new }
        return ["Key": mixed ? 31 : text ? 27 : 32, "Value": payload]
    }

    private static var invalidTable: SigmaError { .invalid("Таблица содержит значения, несовместимые с форматом MPX.") }

    private static func commonOutput(classID: Int, version: [Int]) -> [String: Any] {
        ["ClassId": classID, "NewGroup": true, "Important": true, "IgnoreBriefZero": false, "UniqueId": 0,
         "DecPt": "", "Tag": "", "Name": "", "GUID": uuid(), "LiveLinkingId": "", "Class_Version": version]
    }

    private static func textOutput(_ text: String) -> [String: Any] {
        var value = commonOutput(classID: 402, version: [1, 1, 3])
        value["Base"] = text
        return ["Key": 25, "Value": value]
    }

    private static func node(_ payload: [String: Any], children: [[String: Any]] = []) -> [String: Any] {
        ["Data": payload, "GraphDoc": "", "Outputs": children, "Visible": true, "Tag": "", "EditingAttributes": [:],
         "Class_Version": [4]]
    }

    private static func uuid() -> String { UUID().uuidString.lowercased() }
}
