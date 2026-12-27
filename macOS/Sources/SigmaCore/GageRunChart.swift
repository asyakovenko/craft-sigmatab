import Foundation

public enum GageRunChart {
    public static let title = "График повторных измерений"
    private static let summarySection = "RNGAGE SUMMARY"

    public static func isExportSummary(_ table: MinitabProjectTable) -> Bool {
        table.section == summarySection
    }

    public struct Options: Codable, Equatable, Sendable {
        public var historicalMean: Double?
        public var graphTitle: String?
        public var notes: [String: String] = [:]

        public init() {}
    }

    public struct Point: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let trial: Double
        public let value: Double
    }

    public struct Series: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let points: [Point]
    }

    public struct Panel: Codable, Equatable, Identifiable, Sendable {
        public let id: Cell
        public let series: [Series]
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let operators: [Cell]
        public let panels: [Panel]
        public let count: Int
        public let omittedRows: Int
        public let maxTrials: Int
        public let center: Double
        public let minimum: Double
        public let maximum: Double
        public let explicitTrials: Bool

        public func report(in sheet: Worksheet, sourceColumns: [String]? = nil, command: String? = nil) -> AnalysisRun {
            var report = AnalysisRun(title: GageRunChart.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], gageRunChart: self)
            report.minitabSourceColumns = sourceColumns
            report.minitabCommandLines = command?.components(separatedBy: .newlines)
            return report
        }

        var exportSummary: MinitabProjectTable {
            MinitabProjectTable(section: GageRunChart.summarySection, title: options.graphTitle ?? GageRunChart.title,
                                headers: ["Показатель", "Значение"], rows: [
                [.text("Детали"), .number(Double(panels.count))],
                [.text("Операторы"), .number(Double(operators.count))],
                [.text("Измерения"), .number(Double(count))],
                [.text("Строки с пропусками"), .number(Double(omittedRows))],
                [.text("Опорная линия"), .number(center)],
                [.text("Минимум"), .number(minimum)],
                [.text("Максимум"), .number(maximum)]
            ])
        }

        func validate() throws {
            guard (1...WorkbookReading.maxCells).contains(count), (0...(WorkbookReading.maxCells - count)).contains(omittedRows),
                  inputs.count == (explicitTrials ? 4 : 3), (options.historicalMean?.isFinite ?? true),
                  !operators.isEmpty, !panels.isEmpty, operators.count <= count, panels.count <= count / operators.count,
                  Set(operators).count == operators.count, Set(panels.map(\.id)).count == panels.count,
                  operators.allSatisfy(GageRunChart.validLabel), panels.allSatisfy({ GageRunChart.validLabel($0.id) }),
                  [center, minimum, maximum].allSatisfy(\.isFinite), minimum <= maximum,
                  options.historicalMean.map({ $0 == center }) ?? (minimum...maximum).contains(center),
                  (1...count).contains(maxTrials) else {
                throw SigmaError.invalid("Повреждён график повторных измерений.")
            }
            var seen = Set<Int>()
            var longest = 0
            for panel in panels {
                guard panel.series.count == operators.count else { throw invalidPanel }
                for (index, series) in panel.series.enumerated() {
                    guard series.id == index, !series.points.isEmpty,
                          !explicitTrials || series.points.count == maxTrials,
                          Set(series.points.map(\.trial)).count == series.points.count else { throw invalidPanel }
                    longest = max(longest, series.points.count)
                    for point in series.points {
                        guard (1...count + omittedRows).contains(point.id), seen.insert(point.id).inserted,
                              point.trial.isFinite, (minimum...maximum).contains(point.value) else {
                            throw invalidPanel
                        }
                    }
                }
            }
            guard seen.count == count, longest == maxTrials else { throw invalidPanel }
        }

        private var invalidPanel: SigmaError { .invalid("Повреждены измерения на графике повторных измерений.") }
    }

    private struct Pair: Hashable {
        let part: Cell
        let operatorID: Cell
    }

    private static func validLabel(_ value: Cell) -> Bool {
        value != .missing && (value.number?.isFinite ?? true)
    }

    public static func fit(parts: Column, operators: Column, measurements: Column, trials: Column? = nil,
                           options: Options = .init(), cancellation: () throws -> Void = {}) throws -> Result {
        let columns = [parts, operators, measurements] + [trials].compactMap { $0 }
        let rowCount = measurements.dataRowCount
        guard measurements.kind == .numeric, trials.map({ $0.kind == .numeric }) ?? true,
              columns.allSatisfy({ $0.kind != .dateSerial && $0.dataRowCount == rowCount }),
              Set(columns.map(\.id)).count == columns.count, rowCount <= WorkbookReading.maxCells,
              options.historicalMean?.isFinite ?? true else {
            throw SigmaError.invalid("Укажите разные столбцы одинаковой длины. Измерения должны быть числами.")
        }
        var pairs: [Pair: [Point]] = [:]
        var partIDs = Set<Cell>(), operatorIDs = Set<Cell>()
        var count = 0, minimum = Double.infinity, maximum = -Double.infinity
        for row in 0..<rowCount {
            if row.isMultiple(of: 4096) { try cancellation() }
            guard parts.values.indices.contains(row), operators.values.indices.contains(row),
                  measurements.values.indices.contains(row), let value = measurements.values[row].number else { continue }
            let part = parts.values[row], operatorID = operators.values[row]
            guard part != .missing, operatorID != .missing else { continue }
            let pair = Pair(part: part, operatorID: operatorID)
            let trial: Double
            if let trials {
                guard trials.values.indices.contains(row), let label = trials.values[row].number else { continue }
                trial = label
            } else {
                trial = Double((pairs[pair]?.count ?? 0) + 1)
            }
            guard value.isFinite, validLabel(part), validLabel(operatorID), trial.isFinite else { throw Statistics.rangeError }
            pairs[pair, default: []].append(Point(id: row + 1, trial: trial, value: value))
            partIDs.insert(part)
            operatorIDs.insert(operatorID)
            count += 1
            minimum = min(minimum, value)
            maximum = max(maximum, value)
        }
        guard !operatorIDs.isEmpty, pairs.count / operatorIDs.count == partIDs.count,
              pairs.count.isMultiple(of: operatorIDs.count),
              let maxTrials = pairs.values.map(\.count).max() else {
            throw SigmaError.invalid("На графике нужна хотя бы одна запись для каждой пары «деталь — оператор».")
        }
        let names = operatorIDs.sorted(by: Cell.levelPrecedes)
        var means: [Double] = []
        var trialLabels: Set<Double>?
        let panels = try partIDs.sorted(by: Cell.levelPrecedes).map { part in
            try cancellation()
            let series = try names.enumerated().map { index, operatorID in
                let key = Pair(part: part, operatorID: operatorID)
                guard var points = pairs.removeValue(forKey: key) else {
                    throw SigmaError.invalid("На графике отсутствуют измерения пары «\(part.text) — \(operatorID.text)».")
                }
                if trials != nil {
                    let labels = Set(points.map(\.trial))
                    guard points.count == maxTrials, labels.count == points.count, trialLabels == nil || trialLabels == labels else {
                        throw SigmaError.invalid("Для каждой пары «деталь — оператор» укажите один и тот же набор номеров повторов. Внутри пары каждый номер должен встречаться один раз.")
                    }
                    trialLabels = labels
                    points.sort { $0.trial < $1.trial }
                }
                means.append(try Statistics.sampleCenter(points.map(\.value)).mean)
                return Series(id: index, points: points)
            }
            return Panel(id: part, series: series)
        }
        let center = try options.historicalMean ?? Statistics.sampleCenter(means).mean
        let result = Result(options: options, inputs: columns.map(\.name), operators: names, panels: panels,
                            count: count, omittedRows: rowCount - count, maxTrials: maxTrials,
                            center: center, minimum: minimum, maximum: maximum, explicitTrials: trials != nil)
        try result.validate()
        return result
    }
}
