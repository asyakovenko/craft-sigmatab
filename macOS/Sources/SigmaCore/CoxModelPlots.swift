import Foundation

extension CoxRegression {
    public enum DiagnosticPlotKind: String, Codable, Sendable {
        case arjas, martingale
    }

    public struct DiagnosticPlot: Codable, Equatable, Sendable {
        public let kind: DiagnosticPlotKind
        public let column: String
        public let series: [PlotSeries]
    }

    static func modelPlots(arjas: [Column], variables: [Column], rows: [Observation], evaluation: RiskSets.Evaluation,
                           influence: [RiskSets.Influence], cancellation: () throws -> Void) throws -> [DiagnosticPlot] {
        guard arjas.count + variables.count <= 32 else { throw invalid }
        let charts = try arjas.map { column in
            try cancellation()
            let levels = Array(Set(rows.compactMap { row in
                row.source < column.values.count ? column.values[row.source] : nil
            }.filter { $0 != .missing })).sorted(by: Cell.levelPrecedes)
            guard (1...100).contains(levels.count) else {
                throw SigmaError.invalid("Для графика Арьяса задайте категориальный столбец «\(column.name)» с числом уровней до 100.")
            }
            let codes = Dictionary(uniqueKeysWithValues: levels.enumerated().map { ($0.element, $0.offset) })
            let memberships = rows.map { $0.source < column.values.count ? codes[column.values[$0.source]] : nil }
            let times = Set(evaluation.traces.flatMap { $0.jumps.map(\.time) }).sorted()
            let timeIndex = Dictionary(uniqueKeysWithValues: times.enumerated().map { ($0.element, $0.offset) })
            guard times.count <= WorkbookReading.maxCells / levels.count else { throw Statistics.rangeError }
            let zeros = Array(repeating: 0.0, count: levels.count)
            var expected = Array(repeating: zeros, count: times.count)
            var observed = expected
            for trace in evaluation.traces {
                var mass = zeros, entering = 0, exiting = 0
                for (index, jump) in trace.jumps.enumerated() {
                    if index.isMultiple(of: 64) { try cancellation() }
                    while entering < trace.stratum.entries.count, rows[trace.stratum.entries[entering]].start < jump.time {
                        let row = trace.stratum.entries[entering]
                        if let level = memberships[row] { mass[level] += exp(evaluation.eta[row] - trace.offset) }
                        entering += 1
                    }
                    while exiting < trace.stratum.exits.count, rows[trace.stratum.exits[exiting]].end < jump.time {
                        let row = trace.stratum.exits[exiting]
                        if let level = memberships[row] { mass[level] -= exp(evaluation.eta[row] - trace.offset) }
                        exiting += 1
                    }
                    let t = timeIndex[jump.time]!
                    for level in levels.indices { expected[t][level] += max(0, mass[level]) * jump.baseline }
                    for row in trace.stratum.events[index].rows {
                        if let level = memberships[row] { observed[t][level] += 1 }
                    }
                }
            }
            let series = levels.indices.map { k in
                var x = 0.0, y = 0.0, points = [PlotPoint(x: 0, y: 0)]
                for t in times.indices {
                    x += observed[t][k]
                    y += expected[t][k]
                    if observed[t][k] > 0 || expected[t][k] > 0 { points.append(PlotPoint(x: x, y: y)) }
                }
                return PlotSeries(name: levels[k].text, points: points)
            }
            return DiagnosticPlot(kind: .arjas, column: column.name, series: series)
        }
        return charts + variables.map { column in
            let points = rows.enumerated().compactMap { i, row -> PlotPoint? in
                guard row.source < column.values.count, let value = column.values[row.source].number, value.isFinite else { return nil }
                return PlotPoint(x: value, y: Double(row.event ? 1 : 0) - influence[i].expected)
            }
            return DiagnosticPlot(kind: .martingale, column: column.name, series: [PlotSeries(name: column.name, points: points)])
        }
    }
}
