import Foundation

public enum HistogramAnalysis {
    public enum Binning: Sendable {
        case automatic
        case boundaries([Double])
        case column(Column)
    }

    public struct NormalFit: Sendable {
        public var mean: Double?
        public var deviation: Double?
        public var showsBars: Bool

        public init(mean: Double? = nil, deviation: Double? = nil, showsBars: Bool = true) {
            self.mean = mean
            self.deviation = deviation
            self.showsBars = showsBars
        }
    }

    public static func reports(in sheet: Worksheet, columns: [Column], groups: [Column] = [],
                               binning: Binning = .automatic, omitMissingGroups: Bool = false, normalFit: NormalFit? = nil,
                               includeSummary: Bool = false, cancellation: () throws -> Void = {}) throws -> [AnalysisRun] {
        guard !columns.isEmpty, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Для гистограммы выберите один или несколько числовых столбцов.")
        }
        guard groups.count <= 3, Set(groups.map(\.id)).count == groups.count else {
            throw SigmaError.invalid("Для группировки выберите до трёх разных столбцов.")
        }
        guard normalFit?.mean?.isFinite != false,
              normalFit?.deviation.map({ $0.isFinite && $0 > 0 && (1 / $0).isFinite }) != false else {
            throw SigmaError.invalid("Введите конечное среднее и положительное стандартное отклонение.")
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
            let frequencies: ([Double?]) throws -> [HistogramBin]
            if let cutpoints {
                frequencies = { try Statistics.histogram($0, cutpoints: cutpoints, matchingBoundary: Statistics.matchesCutpoint) }
            } else if groups.isEmpty {
                frequencies = automaticHistogram
            } else {
                frequencies = try sharedFrequencies(observations.values.flatMap { $0.compactMap { $0 } })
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
            let groupArguments = groups.isEmpty ? "" : " " + groups.map(\.id).joined(separator: " ")
            if !groups.isEmpty, normalFit == nil { lines.append("SEPARATE" + groupArguments) }
            if omitMissingGroups { lines.append("NOMISS") }
            if let normalFit {
                lines.append("DENSITY")
                if normalFit.showsBars { lines.append("BAR" + groupArguments) }
                lines += ["DISTRIBUTION" + groupArguments, "NORMAL"]
                if normalFit.mean != nil || normalFit.deviation != nil {
                    let mean = normalFit.mean.map { String($0) } ?? "'*'"
                    let deviation = normalFit.deviation.map { String($0) } ?? "'*'"
                    lines.append("HPARAMETERS " + mean + " " + deviation)
                }
                var rows: [[Cell]] = []
                for (index, key) in order.enumerated() {
                    try cancellation()
                    let values = observations[key]!
                    let statistics = try Statistics.describe(values)
                    let bins = try frequencies(values)
                    guard bins.count + rows.count <= WorkbookReading.maxCells / 8 else { throw Statistics.rangeError }
                    let label = key.isEmpty ? source.name : zip(groups, key).map { $0.displayText(for: $1) }.joined(separator: " / ")
                    let mean = normalFit.mean ?? statistics.mean
                    let deviation = (normalFit.deviation ?? statistics.stdev).map(Cell.number) ?? .missing
                    rows += bins.map { bin in
                        [.number(Double(index)), .text(label), .number(bin.lower), .number(bin.upper), .number(Double(bin.count)),
                         .number(mean), deviation, .number(normalFit.showsBars ? 1 : 0)]
                    }
                }
                let title = "Гистограмма с нормальной кривой · " + source.name
                let table = MinitabProjectTable(section: FittedHistogram.section, title: title,
                    headers: ["Ряд", "Группа", source.name, "Верхняя граница", "Частота", "Среднее", "Ст. откл.", "Столбцы"], rows: rows)
                guard FittedHistogram(table: table) != nil else { throw Statistics.rangeError }
                var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                      inputs: [source.name], parameters: groups.map(\.name), metrics: [])
                run.minitabTables = [table]
                run.minitabSourceColumns = [source.id] + groups.map(\.id) + (cutpointColumn.map { [$0.id] } ?? [])
                run.minitabCommandLines = lines.dropLast().map { $0 + ";" } + [lines.last! + "."]
                reports.append(run)
                continue
            }
            let commandLines = lines.map { $0 + ";" } + ["YFREQUENCY."]
            for key in order {
                try cancellation()
                guard let sample = observations[key] else { continue }
                let bins = try frequencies(sample)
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

    // Shared panels must count on the same grid as the unsplit sample.
    // Only decimal ticks can stand for a neighbouring binary64 value.
    static func sharedFrequencies(_ values: [Double]) throws -> ([Double?]) throws -> [HistogramBin] {
        if let edges = HistogramAutomaticIntervals.cutpoints(for: values) {
            return { try Statistics.histogram($0, cutpoints: edges) }
        }
        let bins = try Statistics.histogram(values.map(Optional.some))
        let edges = [bins[0].lower] + bins.map(\.upper)
        return { try Statistics.histogram($0, cutpoints: edges, matchingBoundary: (==)) }
    }

    static func automaticHistogram(_ data: [Double?]) throws -> [HistogramBin] {
        let values = try Statistics.observations(data)
        if let cutpoints = HistogramAutomaticIntervals.cutpoints(for: values) {
            return try Statistics.histogram(data, cutpoints: cutpoints)
        }
        return try Statistics.histogram(data)
    }
}

public struct FittedHistogram {
    public static func barsSettingKey(runID: UUID, index: Int) -> String {
        "result-histogram-bars/\(runID.uuidString)/\(index)"
    }

    static let section = "HISTOGRAM · Нормальная плотность"

    public struct Group {
        public let label: String
        public let bins: [HistogramBin]
        public let mean: Double
        public let deviation: Double?
        public let count: Int

        public func density(in bin: HistogramBin) -> Double {
            (Double(bin.count) / Double(count)) / (bin.upper - bin.lower)
        }

        public func normalDensity(at x: Double) -> Double {
            guard let deviation, deviation > 0 else { return 0 }
            let z = (x - mean) / deviation
            return (exp(-0.5 * z * z) / sqrt(2 * .pi)) / deviation
        }
    }

    public let axis: String
    public let showsBars: Bool
    public let groups: [Group]
    public let range: ClosedRange<Double>

    public init?(table: MinitabProjectTable) {
        guard table.section == Self.section, table.headers.count == 8, !table.rows.isEmpty,
              table.rows.count <= WorkbookReading.maxCells / 8,
              let visible = table.rows.first?.last?.number, [0, 1].contains(visible) else { return nil }
        var fitted: [Group] = []
        var sharedEdges: [Double]?
        var start = table.rows.startIndex
        while start < table.rows.endIndex {
            let first = table.rows[start]
            guard first.count == 8, first[0].number == Double(fitted.count),
                  case .text(let label) = first[1], let mean = first[5].number, mean.isFinite else { return nil }
            let deviation = first[6].number
            guard first[6] == .missing || deviation.map({ $0 >= 0 && $0.isFinite && ($0 == 0 || (1 / $0).isFinite) }) == true else {
                return nil
            }
            var count = 0
            var bins: [HistogramBin] = []
            while start < table.rows.endIndex {
                let row = table.rows[start]
                guard row.count == 8 else { return nil }
                if row[0] != first[0] { break }
                guard bins.count < 1_000, row[1] == first[1], row[5] == first[5], row[6] == first[6], row[7].number == visible,
                      let low = row[2].number, let high = row[3].number, low < high, (high - low).isFinite,
                      (1 / (high - low)).isFinite, (bins.last?.upper ?? low) == low,
                      let frequency = row[4].number, let size = Int(exactly: frequency),
                      size >= 0, size <= WorkbookReading.maxCells - count else { return nil }
                bins.append(HistogramBin(lower: low, upper: high, count: size))
                count += size
                start += 1
            }
            guard let lower = bins.first?.lower, count > 0 else { return nil }
            let edges = [lower] + bins.map(\.upper)
            guard sharedEdges == nil || edges == sharedEdges else { return nil }
            sharedEdges = edges
            fitted.append(Group(label: label, bins: bins, mean: mean, deviation: deviation, count: count))
        }
        guard let first = sharedEdges?.first, let last = sharedEdges?.last, (last - first).isFinite else { return nil }
        axis = table.headers[2]
        showsBars = visible == 1
        groups = fitted
        range = first...last
    }
}
