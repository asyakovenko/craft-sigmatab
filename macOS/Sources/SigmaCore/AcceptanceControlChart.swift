import Foundation

public enum AcceptanceControlChart {
    public static let section = "ACCEPTANCE CONTROL CHART"

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case xbarR = "AXRCHART", xbarS = "AXSCHART", imr = "AIMRCHART", xbar = "AXBARCHART", individuals = "AICHART"
        public var id: Self { self }
        public var label: String {
            switch self {
            case .xbarR: "Xbar-R"
            case .xbarS: "Xbar-S"
            case .imr: "I-MR"
            case .xbar: "Xbar"
            case .individuals: "Индивидуальные значения"
            }
        }
        public var individual: Bool { self == .individuals || self == .imr }
        public var title: String { "Приёмочная карта " + label }
    }

    static func report(_ kind: Kind, columns: [Column], grouping: NormalCapability.Grouping, in sheet: Worksheet,
                       lower: Double?, upper: Double?, percent: Double, probability: Double, span: Int,
                       options: ControlChartOptions, pooled: Bool, ranges: Bool, unbiased: Bool,
                       command: String, sources: [String], cancellation: () throws -> Void) throws -> AnalysisRun {
        guard lower != nil || upper != nil, lower.map({ l in upper.map { l < $0 } ?? true }) ?? true,
              percent > 0, percent < 100, probability > 0, probability < 1,
              columns.allSatisfy({ $0.kind == .numeric }), let first = columns.first else {
            throw SigmaError.invalid("Проверьте границы допуска, допустимый процент и вероятность вмешательства.")
        }
        let baseline: ControlChartResult
        if kind.individual {
            baseline = try ControlCharts.individuals(first.sampleNumbers, span: span, options: options)
        } else {
            let layout = try NormalCapabilityDispersion.layout(columns, grouping: grouping)
            let groups = zip(layout.groups, layout.labels).map { ControlCharts.Group(label: $1, values: $0) }
            baseline = try ControlCharts.subgroups(groups, cells: layout.data.count, dispersion: ranges ? .range : .standardDeviation,
                                                   options: options, pooled: pooled, unbiasSigma: unbiased)
        }
        let q = -Statistics.normalQuantile(percent / 100)
        let intervention = Statistics.normalQuantile(probability)
        let individualFactor = q - Statistics.normalQuantile(exp(log1p(-probability) / Double(span)))
        let names = columns.map(\.name)
        var tables: [MinitabProjectTable] = []
        let count = [.xbar, .individuals].contains(kind) ? 1 : 2
        for (i, series) in baseline.series.prefix(count).enumerated() {
            let rows: [[Cell]] = try series.points.map { point in
                if point.index.isMultiple(of: 1024) { try cancellation() }
                var l = point.limits?.lower, u = point.limits?.upper
                var rules = point.tests
                if i == 0 {
                    rules = []
                    if let value = point.value {
                        let k = kind.individual ? individualFactor : q + intervention / sqrt(Double(point.size))
                        l = lower.map { $0 + k * baseline.sigma }; u = upper.map { $0 - k * baseline.sigma }
                        guard l?.isFinite != false, u?.isFinite != false else { throw Statistics.rangeError }
                        if options.tests.contains(1), l.map({ value < $0 }) == true || u.map({ value > $0 }) == true {
                            rules = [1]
                        }
                    }
                }
                return [.number(Double(point.index)), point.value.map(Cell.number) ?? .missing,
                        l.map(Cell.number) ?? .missing, point.limits.map { .number($0.center) } ?? .missing,
                        u.map(Cell.number) ?? .missing, rules.isEmpty ? .missing : .text(rules.map(String.init).joined(separator: " ")),
                        point.label.map(Cell.text) ?? .missing]
            }
            let title = i == 0 ? (kind.individual ? "Индивидуальные значения" : "Средние подгрупп")
                                : (kind == .imr ? "Скользящий размах" : (kind == .xbarR ? "Размах подгрупп" : "Стандартное отклонение подгрупп"))
            tables.append(.init(section: section, title: title, headers: ["Номер","Значение","LCL","CL","UCL","Тесты","Метка"], rows: rows))
        }
        var report = AnalysisRun(title: kind.title + " · " + names.joined(separator: ", "), worksheet: sheet.name,
                                 worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: names, metrics: [])
        report.minitabTables = tables
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        report.minitabSourceColumns = columns.map(\.id) + sources
        return report
    }
}
