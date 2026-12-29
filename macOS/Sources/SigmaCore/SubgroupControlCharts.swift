import Foundation

extension ControlCharts {
    enum SubgroupLayout {
        case rows
        case size(Int)
        case identifiers(Column)
    }

    static func subgroupReport(_ method: MeasurementMethod, dispersion: Dispersion, columns: [Column],
                               layout: SubgroupLayout, in sheet: Worksheet, settings: MeasurementSettings,
                               pooled: Bool, command: [String], title: String?,
                               monitoring: AssistantMonitoringCharts.Settings? = nil, cancellation: () throws -> Void) throws -> AnalysisRun {
        guard !columns.isEmpty, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Выберите числовые столбцы измерений.")
        }
        guard settings.means.count <= 1, settings.sigmas.count <= 1 else {
            throw SigmaError.invalid("Задайте по одному историческому среднему и σ.")
        }
        let count = columns.map(\.dataRowCount).max() ?? 0
        guard count <= WorkbookReading.maxCells / columns.count else { throw Statistics.rangeError }
        var subgroups: [Group]
        var sources = columns.map(\.id)
        let description: String
        switch layout {
        case .rows:
            guard columns.count >= 2 else { throw SigmaError.invalid("Для подгрупп по строкам нужны минимум два столбца.") }
            subgroups = try (0..<count).map { row in
                if row.isMultiple(of: 256) { try cancellation() }
                let values = columns.compactMap { $0.values.indices.contains(row) ? $0.values[row].number : nil }
                return Group(values: values, firstRow: row)
            }
            description = "Подгруппы по строкам"
        case .size(1) where method == .xbar:
            subgroups = columns[0].sampleNumbers.enumerated().map { row, value in
                Group(values: value.map { [$0] } ?? [], firstRow: row)
            }
            description = "По одному наблюдению в подгруппе"
        case .size(let size):
            subgroups = try groups(columns[0].sampleNumbers, by: .size(size))
            description = "До \(size) строк в подгруппе"
        case .identifiers(let identifier):
            let data = columns[0].sampleNumbers
            let labels = data.indices.map { identifier.values.indices.contains($0) ? identifier.values[$0] : .missing }
            subgroups = try groups(data, by: .identifiers(labels))
            sources.append(identifier.id)
            description = "Подгруппы по \(identifier.name)"
        }
        if let last = settings.estimation?.rows.max(), last > subgroups.count {
            throw SigmaError.invalid("Номер подгруппы для оценки превышает число подгрупп.")
        }
        let axisLabel = settings.stamps.isEmpty ? nil : settings.stamps.map(\.name).joined(separator: " · ")
        if axisLabel != nil {
            for index in subgroups.indices {
                if index.isMultiple(of: 256) { try cancellation() }
                subgroups[index].label = stampLabel(settings.stamps, row: subgroups[index].firstRow)
            }
        }
        var options = ControlChartOptions(orderedTests: settings.tests, limitWidth: settings.width,
                                          historicalMean: settings.means.first ?? nil, historicalSigma: settings.sigmas.first ?? nil)
        options.testLengths = settings.testLengths
        if monitoring != nil && options.tests.contains(7) {
            options.testLengths[7] = min(15, max(12, Int((Double(subgroups.count) * 0.33).rounded())))
        }
        let singletons: Bool
        switch layout {
        case .size(let size): singletons = size == 1
        case .identifiers: singletons = subgroups.allSatisfy { $0.values.count <= 1 }
        case .rows: singletons = false
        }
        let result: ControlChartResult
        if method == .xbar && singletons {
            try options.validate()
            let data = subgroups.map { $0.values.first }
            let observed = try Statistics.observations(data)
            guard !observed.isEmpty else { throw SigmaError.invalid("В столбце нет числовых наблюдений.") }
            let baseline = settings.estimation.map { selection in
                data.enumerated().map { selection.uses($0.offset + 1) ? $0.element : nil }
            } ?? data
            let (origin, center, residual) = try location(observed, baseline: Statistics.observations(baseline),
                                                historicalMean: options.historicalMean)
            let sigma = try options.historicalSigma ?? NormalCapabilityDispersion.movingEstimate(baseline,
                method: settings.singletonEstimate, span: settings.span, correction: settings.unbiasSigma, cancellation: cancellation).sigma
            let bounds = try limits(center, sigma, settings.width, origin: origin)
            let samples = subgroups.map { group in
                Sample(value: group.values.first.map { $0 - origin }, label: group.label, size: group.values.count,
                       limits: group.values.isEmpty ? nil : bounds, sd: sigma)
            }
            result = ControlChartResult(series: [series(.mean, samples, tests: settings.tests,
                                                       testLengths: settings.testLengths, origin: origin,
                                                       locationWidth: settings.width, centerResidual: residual)],
                                        observations: observed.count, missing: count - observed.count, sigma: sigma)
        } else {
            result = try self.subgroups(subgroups, cells: count * columns.count, dispersion: dispersion,
                                       options: options, pooled: pooled, unbiasSigma: settings.unbiasSigma, estimation: settings.estimation,
                                        fixedMeanLimits: monitoring?.limits.first)
        }
        try cancellation()
        let charts = result.series.filter { method.kinds.contains($0.kind) }.map { series in
            var chart = series
            chart.axisLabel = axisLabel
            return chart
        }
        var parameters = [description, "Границы \(settings.width.formatted())σ"]
        parameters += controlChartNotes(lines: command)
        if let axisLabel { parameters.append("Метки по \(axisLabel)") }
        if let mean = options.historicalMean { parameters.append("Историческое среднее \(mean.formatted())") }
        if let sigma = options.historicalSigma { parameters.append("Историческое σ \(sigma.formatted())") }
        else if method == .xbar && singletons {
            parameters.append("Оценка σ: " + settings.singletonEstimate.rawValue)
            if settings.singletonEstimate.usesMovingRange { parameters.append("Длина окна: " + String(settings.span)) }
        }
        else if pooled { parameters.append("Объединённая оценка σ") }
        if !settings.unbiasSigma { parameters.append("Без поправки на смещение σ") }
        var run = AnalysisRun(title: title ?? method.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name), parameters: parameters,
                              metrics: [.init("Наблюдения (N)", Double(result.observations)), .init("Пропуски", Double(result.missing)),
                                        .init("Стандартное отклонение процесса (σ)", result.sigma)], controlCharts: charts)
        run.minitabCommandLines = command
        var seen = Set<String>()
        run.minitabSourceColumns = (sources + settings.stamps.map(\.id) + [settings.testColumnID, settings.estimationColumnID].compactMap { $0 }).filter { seen.insert($0).inserted }
        run.minitabTables = charts.map(ControlChartTables.table)
        return run
    }
}
