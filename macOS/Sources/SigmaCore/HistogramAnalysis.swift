import Foundation

public enum HistogramAnalysis {
    public enum Binning: Sendable {
        case automatic
        case boundaries([Double])
        case column(Column)
    }

    public static func reports(in sheet: Worksheet, columns: [Column], groups: [Column] = [],
                               binning: Binning = .automatic, omitMissingGroups: Bool = false,
                               includeSummary: Bool = false, cancellation: () throws -> Void = {}) throws -> [AnalysisRun] {
        guard !columns.isEmpty, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Для гистограммы выберите один или несколько числовых столбцов.")
        }
        guard groups.count <= 3, Set(groups.map(\.id)).count == groups.count else {
            throw SigmaError.invalid("Для группировки выберите до трёх разных столбцов.")
        }
        let cutpoints: [Double]?
        let cutpointColumn: Column?
        switch binning {
        case .automatic:
            cutpoints = nil
            cutpointColumn = nil
        case .boundaries(let values):
            cutpoints = values
            cutpointColumn = nil
        case .column(let source):
            guard source.kind == .numeric else { throw SigmaError.invalid("Выберите числовой столбец границ.") }
            cutpoints = try Statistics.observations(source.sampleNumbers)
            cutpointColumn = source
        }
        var reports: [AnalysisRun] = []
        for source in columns {
            let summary = includeSummary && groups.isEmpty ? try Statistics.describe(source.numbers).metrics : []
            let sample = source.sampleNumbers
            var observations: [[Cell]: [Double?]] = [:]
            for (row, number) in sample.enumerated() {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard let number else { continue }
                let levels = groups.map { row < $0.values.count ? $0.values[row] : .missing }
                if omitMissingGroups && levels.contains(.missing) { continue }
                observations[levels, default: []].append(number)
                guard observations.count + reports.count <= WorkbookReading.maxArchiveEntries / 4 else {
                    throw Statistics.rangeError
                }
            }
            guard !observations.isEmpty else {
                throw SigmaError.invalid("Для гистограммы нет числовых наблюдений.")
            }
            // With SEPARATE every graph uses the same cutpoints for its response column.
            var edges = cutpoints
            if edges == nil, !groups.isEmpty {
                let bins = try automaticHistogram(observations.values.flatMap { $0 })
                edges = [bins[0].lower] + bins.map(\.upper)
            }
            let order = observations.keys.sorted { first, second in
                guard let differing = first.indices.first(where: { first[$0] != second[$0] }) else { return false }
                if first[differing] == .missing { return false }
                if second[differing] == .missing { return true }
                let group = groups[differing]
                let recorded = group.levelOrder ?? []
                let a = recorded.firstIndex(of: first[differing]) ?? recorded.count
                let b = recorded.firstIndex(of: second[differing]) ?? recorded.count
                return a == b ? Cell.levelPrecedes(first[differing], second[differing]) : a < b
            }
            var lines = ["HIST \(source.id)"]
            if let edges = cutpoints {
                let specification = cutpointColumn?.id ?? edges.map { String($0) }.joined(separator: " ")
                lines.append("CUTPOINT " + specification)
            }
            if !groups.isEmpty { lines.append("SEPARATE " + groups.map(\.id).joined(separator: " ")) }
            if omitMissingGroups { lines.append("NOMISS") }
            let commandLines = lines.map { $0 + ";" } + ["YFREQUENCY."]
            for key in order {
                try cancellation()
                guard let sample = observations[key] else { continue }
                let bins = try edges.map { try Statistics.histogram(sample, cutpoints: $0) } ?? automaticHistogram(sample)
                let labels = zip(groups, key).map { "\($0.name) = \($1.text)" }
                let title = (["Гистограмма", source.name] + labels).joined(separator: " · ")
                var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                         worksheetRevision: sheet.dataRevision, inputs: [source.name],
                                         parameters: labels, metrics: summary, histogram: bins)
                let boundaryID = cutpointColumn.map { [$0.id] } ?? []
                report.minitabSourceColumns = [source.id] + groups.map(\.id) + boundaryID
                report.minitabCommandLines = commandLines
                reports.append(report)
            }
        }
        return reports
    }

    private static func automaticHistogram(_ data: [Double?]) throws -> [HistogramBin] {
        let values = try Statistics.observations(data)
        if let cutpoints = HistogramAutomaticIntervals.cutpoints(for: values) {
            return try Statistics.histogram(data, cutpoints: cutpoints)
        }
        return try Statistics.histogram(data)
    }
}
