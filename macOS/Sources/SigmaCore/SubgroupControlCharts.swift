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
                               cancellation: () throws -> Void) throws -> AnalysisRun {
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
        let axisLabel = settings.stamps.isEmpty ? nil : settings.stamps.map(\.name).joined(separator: " · ")
        if axisLabel != nil {
            for index in subgroups.indices {
                if index.isMultiple(of: 256) { try cancellation() }
                subgroups[index].label = stampLabel(settings.stamps, row: subgroups[index].firstRow)
            }
        }
        let options = ControlChartOptions(tests: settings.tests, limitWidth: settings.width,
                                          historicalMean: settings.means.first ?? nil, historicalSigma: settings.sigmas.first ?? nil)
        let result = try self.subgroups(subgroups, cells: count * columns.count, dispersion: dispersion,
                                        options: options, pooled: pooled)
        try cancellation()
        let charts = result.series.filter { method.kinds.contains($0.kind) }.map { series in
            var chart = series
            chart.axisLabel = axisLabel
            return chart
        }
        var parameters = [description, "Границы \(settings.width.formatted())σ"]
        if let axisLabel { parameters.append("Метки по \(axisLabel)") }
        if let mean = options.historicalMean { parameters.append("Историческое среднее \(mean.formatted())") }
        if let sigma = options.historicalSigma { parameters.append("Историческое σ \(sigma.formatted())") }
        else if pooled { parameters.append("Объединённая оценка σ") }
        var run = AnalysisRun(title: title ?? method.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name), parameters: parameters,
                              metrics: [.init("Наблюдения (N)", Double(result.observations)), .init("Пропуски", Double(result.missing)),
                                        .init("Стандартное отклонение процесса (σ)", result.sigma)], controlCharts: charts)
        run.minitabCommandLines = command
        var seen = Set<String>()
        run.minitabSourceColumns = (sources + settings.stamps.map(\.id)).filter { seen.insert($0).inserted }
        run.minitabTables = charts.map(ControlChartTables.table)
        return run
    }
}
