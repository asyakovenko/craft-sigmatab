import Foundation

public struct ReliabilityDataDefinition: Codable, Equatable, Sendable {
    public typealias Distribution = ReliabilityDistributionID
    public typealias Overview = ReliabilityDistributionOverview

    public enum Procedure: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
        case identification, overview, parametric, nonparametric

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .identification: "Подбор распределения"
            case .overview: "Обзор распределения"
            case .parametric: "Параметрический анализ распределения"
            case .nonparametric: "Непараметрический анализ распределения"
            }
        }
    }

    public enum Censoring: String, Codable, CaseIterable, Sendable {
        case rightCensored, rightTime, rightFailure, uncensored, interval, warranty

        public var title: String {
            switch self {
            case .rightCensored: "Правое по столбцу состояния"
            case .rightTime: "Правое по времени"
            case .rightFailure: "Правое по числу отказов"
            case .uncensored: "Полные данные"
            case .interval: "Интервальные данные"
            case .warranty: "Гарантийные возвраты"
            }
        }

        public var usesIntervals: Bool { self == .interval || self == .warranty }
    }

    public enum Layout: String, Codable, CaseIterable, Sendable {
        case unstacked, stacked
    }

    public struct Row: Codable, Equatable, Sendable {
        public var sample: String?
        public var end: String?
        public var censoring: String?
        public var censorValue: Cell?
        public var frequency: String?
        public var cutoff: Double?
        public var failureMode: String?

        public init(sample: String? = nil, end: String? = nil, censoring: String? = nil, censorValue: Cell? = nil,
                    frequency: String? = nil, cutoff: Double? = nil, failureMode: String? = nil) {
            self.sample = sample
            self.end = end
            self.censoring = censoring
            self.censorValue = censorValue
            self.frequency = frequency
            self.cutoff = cutoff
            self.failureMode = failureMode
        }
    }

    public struct Named: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public internal(set) var name: String
        public internal(set) var definition: ReliabilityDataDefinition
        var invalidated: Bool? = nil

        public func validate(in sheet: Worksheet) throws {
            guard invalidated != true else {
                throw SigmaError.invalid("Один из столбцов определения был удалён. Выберите новый столбец и сохраните определение.")
            }
            try definition.validate(in: sheet)
        }
    }

    public struct Options: Sendable {
        public var fit = Distribution.Options()
        public var distribution = Distribution.Model.weibull
        public var nonparametricMode: Overview.Mode?
        public var times: [Double] = []
        public var failureProbability = false
        public var showCensored = false
        public var tables: Set<ReliabilityLifeTest.Table>?
        public var plots: Set<ReliabilityLifeTest.Plot>?
        public var failureModes = ReliabilityLifeTest.FailureModes()

        public init() {}
    }

    public var censoring = Censoring.rightCensored
    public var layout = Layout.unstacked
    public var rows = [Row()]
    public var group: String?
    public var sales: String?
    public var returns: [String] = []

    public init() {}

    var usedColumns: [String] {
        if censoring == .warranty { return (layout == .unstacked ? [sales].compactMap { $0 } : []) + returns }
        var ids = layout == .stacked ? [group].compactMap { $0 } : []
        ids += rows.flatMap { row in
            [row.sample, row.frequency, row.failureMode,
             censoring == .interval ? row.end : nil,
             censoring == .rightCensored ? row.censoring : nil].compactMap { $0 }
        }
        return ids
    }

    private enum Inputs {
        case right([Distribution.Input], Column?)
        case interval([IntervalReliability.Input], Column?)
    }

    private static let badInput = SigmaError.invalid("Проверьте столбцы и параметры определения данных надёжности.")

    private func inputs(in sheet: Worksheet, includingFailureModes: Bool = true) throws -> Inputs {
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        func column(_ id: String?, numeric: Bool = false) throws -> Column? {
            guard let id else { return nil }
            guard let result = columns[id], result.kind != .dateSerial, !numeric || result.kind == .numeric else {
                throw Self.badInput
            }
            return result
        }
        if censoring == .warranty {
            guard !returns.isEmpty, Set(usedColumns).count == usedColumns.count,
                  layout == .stacked || sales != nil else { throw Self.badInput }
            let selected = try usedColumns.map { id -> Column in
                guard let result = try column(id, numeric: true) else { throw Self.badInput }
                return result
            }
            return .interval([try IntervalReliability.warranty(selected, shipmentsInFirstRow: layout == .stacked)], nil)
        }
        guard (1...50).contains(rows.count),
              layout != .stacked || (rows.count == 1 && group != nil) else { throw Self.badInput }
        let grouping = try layout == .stacked ? column(group) : nil
        if censoring == .interval {
            let values = try rows.map { row -> IntervalReliability.Input in
                guard let lower = try column(row.sample, numeric: true), let upper = try column(row.end, numeric: true),
                      lower.id != upper.id else { throw Self.badInput }
                return .init(lower: lower, upper: upper, frequency: try column(row.frequency, numeric: true),
                             failureMode: includingFailureModes ? try column(row.failureMode) : nil)
            }
            return .interval(values, grouping)
        }
        let values = try rows.map { row -> Distribution.Input in
            guard let sample = try column(row.sample, numeric: true) else { throw Self.badInput }
            let mode: Distribution.Censoring
            switch censoring {
            case .rightCensored:
                guard let status = try column(row.censoring), status.id != sample.id else { throw Self.badInput }
                mode = .indicator(status, value: row.censorValue)
            case .rightTime:
                guard let value = row.cutoff, value.isFinite else { throw Self.badInput }
                mode = .time(value)
            case .rightFailure:
                guard let value = row.cutoff.flatMap(Int.init(exactly:)), value > 0 else { throw Self.badInput }
                mode = .failureRank(value)
            case .uncensored: mode = .none
            case .interval, .warranty: throw Self.badInput
            }
            return .init(time: sample, frequency: try column(row.frequency, numeric: true), censoring: mode,
                         failureMode: includingFailureModes ? try column(row.failureMode) : nil)
        }
        return .right(values, grouping)
    }

    public func validate(in sheet: Worksheet) throws {
        _ = try inputs(in: sheet)
    }

    public func run(_ procedure: Procedure, in sheet: Worksheet, options: Options = .init(),
                    cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let prepared = try inputs(in: sheet, includingFailureModes: procedure == .parametric || procedure == .nonparametric)
        let mode: Overview.Mode
        switch procedure {
        case .identification, .parametric: mode = .parametric(options.distribution)
        case .overview: mode = options.nonparametricMode ?? .parametric(options.distribution)
        case .nonparametric:
            mode = options.nonparametricMode ?? (censoring.usesIntervals ? .turnbull : .kaplanMeier)
            if case .parametric = mode { throw Self.badInput }
        }
        let report: AnalysisRun
        switch prepared {
        case .right(let values, let group):
            if values.contains(where: { $0.failureMode != nil }), procedure == .parametric {
                guard values.allSatisfy({ $0.failureMode != nil }) else { throw ReliabilityLifeTest.badFailureModes }
                let intervals = try Distribution.intervalsWithFailureModes(values, by: group, cancellation: cancellation)
                report = try runIntervals(intervals, group: nil, procedure: procedure, mode: mode, in: sheet,
                                          options: options, cancellation: cancellation)
            } else {
                switch procedure {
                case .identification:
                    report = try Distribution.run(values, by: group, options: options.fit, cancellation: cancellation).report(in: sheet)
                case .overview:
                    report = try Overview.run(values, by: group, mode: mode, options: options.fit,
                                              showCensored: options.showCensored, cancellation: cancellation).report(in: sheet)
                case .parametric, .nonparametric:
                    report = try ReliabilityLifeTest.run(values, by: group, mode: mode, options: options.fit,
                        times: options.times, failureProbability: options.failureProbability, tables: options.tables,
                        plots: options.plots, showCensored: options.showCensored, failureModes: options.failureModes,
                        cancellation: cancellation).report(in: sheet)
                }
            }
        case .interval(let values, let group):
            report = try runIntervals(values, group: group, procedure: procedure, mode: mode, in: sheet,
                                      options: options, cancellation: cancellation)
        }
        var linked = report
        var seen = Set<String>()
        linked.minitabSourceColumns = usedColumns.filter { seen.insert($0).inserted }
        return linked
    }

    private func runIntervals(_ values: [IntervalReliability.Input], group: Column?, procedure: Procedure,
                              mode: Overview.Mode, in sheet: Worksheet, options: Options,
                              cancellation: () throws -> Void) throws -> AnalysisRun {
        switch procedure {
        case .identification:
            return try IntervalReliability.run(values, by: group, options: options.fit, cancellation: cancellation).report(in: sheet)
        case .overview:
            return try Overview.runIntervals(values, by: group, mode: mode, options: options.fit,
                                             cancellation: cancellation).report(in: sheet)
        case .parametric, .nonparametric:
            return try ReliabilityLifeTest.runIntervals(values, by: group, mode: mode, options: options.fit, times: options.times,
                failureProbability: options.failureProbability, tables: options.tables, plots: options.plots,
                failureModes: options.failureModes, cancellation: cancellation).report(in: sheet)
        }
    }

    static func validateArchive(_ definitions: [Named]) throws {
        guard definitions.count <= 128, Set(definitions.map(\.id)).count == definitions.count,
              Set(definitions.map { $0.name.lowercased() }).count == definitions.count,
              definitions.allSatisfy({ entry in
                  (1...80).contains(entry.name.utf16.count) && !entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && (1...50).contains(entry.definition.rows.count) && entry.definition.returns.count <= 1024
                      && entry.definition.usedColumns.allSatisfy { id in id.first == "C" && (1...2048).contains(Int(id.dropFirst()) ?? 0) }
              }) else { throw SigmaError.invalid("Повреждены сохранённые определения данных надёжности.") }
    }
}

extension Worksheet {
    public var reliabilityDefinitions: [ReliabilityDataDefinition.Named] { storedReliabilityDefinitions ?? [] }

    @discardableResult
    public mutating func saveReliabilityDefinition(_ definition: ReliabilityDataDefinition, named name: String,
                                                   replacing id: UUID? = nil) throws -> UUID {
        try definition.validate(in: self)
        var draft = reliabilityDefinitions
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = id ?? UUID()
        let value = ReliabilityDataDefinition.Named(id: identifier, name: label, definition: definition)
        if let id {
            guard let index = draft.firstIndex(where: { $0.id == id }) else { throw WorkbookReading.archiveError }
            draft[index] = value
        } else { draft.append(value) }
        try ReliabilityDataDefinition.validateArchive(draft)
        storedReliabilityDefinitions = draft
        return identifier
    }

    public mutating func renameReliabilityDefinition(_ id: UUID, to name: String) throws {
        var draft = reliabilityDefinitions
        guard let index = draft.firstIndex(where: { $0.id == id }) else { throw WorkbookReading.archiveError }
        draft[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try ReliabilityDataDefinition.validateArchive(draft)
        storedReliabilityDefinitions = draft
    }

    mutating func invalidateReliabilityDefinitions(referencing column: String) {
        guard var definitions = storedReliabilityDefinitions else { return }
        for index in definitions.indices where definitions[index].definition.usedColumns.contains(column) {
            definitions[index].invalidated = true
        }
        storedReliabilityDefinitions = definitions
    }

    public mutating func deleteReliabilityDefinition(_ id: UUID) throws {
        let draft = reliabilityDefinitions.filter { $0.id != id }
        guard draft.count != reliabilityDefinitions.count else { throw WorkbookReading.archiveError }
        storedReliabilityDefinitions = draft.isEmpty ? nil : draft
    }
}
