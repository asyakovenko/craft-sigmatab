import Foundation

public enum AssistantControlComparison {
    public static let title = "Контрольные карты до и после"

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case individuals = "I-MR"
        case meanRange = "X̄-R"
        case meanDeviation = "X̄-S"
        case proportion = "P"
        case defects = "U"

        public var id: Self { self }
        public var usesCounts: Bool { self == .proportion || self == .defects }
        public var needsSize: Bool { self != .individuals }

        var command: String {
            switch self {
            case .individuals: "XBIMRCHART"
            case .meanRange: "XBXRCHART"
            case .meanDeviation: "XBXSCHART"
            case .proportion: "XBPCHART"
            case .defects: "XBUCHART"
            }
        }

        var series: [ControlChartKind] {
            switch self {
            case .individuals: [.individuals, .movingRange]
            case .meanRange: [.mean, .range]
            case .meanDeviation: [.mean, .standardDeviation]
            case .proportion: [.p]
            case .defects: [.u]
            }
        }
    }

    public struct Sample: Sendable {
        let response: Column
        let size: AttributeCapability.Sizes?

        public init(_ response: Column, size: AttributeCapability.Sizes? = nil) {
            self.response = response
            self.size = size
        }
    }

    public enum Input: Sendable {
        case separate(before: Sample, after: Sample)
        case stacked(Sample, stage: Column)
    }

    private struct Result {
        let charts: [ControlChartSeries]
        let center: Double
        let count: Int
        let observations: [Double]
        var within: Double?
        var overall: Double?
        var events: Double?
        var exposure: Double?
        var smallGroups: Int?
    }

    public static func report(_ kind: Kind, input: Input, in sheet: Worksheet,
                              cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let phases: [(String, Sample)]
        let sources: [String]
        let command: [String]
        switch input {
        case .separate(let before, let after):
            guard before.response.id != after.response.id else {
                throw SigmaError.invalid("Выберите разные столбцы для этапов до и после.")
            }
            phases = [("До", before), ("После", after)]
            sources = columns(before) + columns(after)
            command = commandLines(kind, samples: [before, after], stage: nil)
        case .stacked(let sample, let stage):
            guard !columns(sample).contains(stage.id) else {
                throw SigmaError.invalid("Выберите отдельный столбец этапов.")
            }
            let ranges = try ControlCharts.stageRanges(sample.response.sampleNumbers, column: stage, starts: nil, cancellation: cancellation)
            guard ranges.count == 2, let first = ranges[0].label, let second = ranges[1].label, first != second else {
                throw SigmaError.invalid("Нужны два последовательных этапа. Каждое значение столбца этапов должно образовывать один блок.")
            }
            phases = zip([first, second], ranges).map { label, part in
                let size = sample.size.map { size in
                    guard case .column(let column) = size else { return size }
                    return AttributeCapability.Sizes.column(slice(column, range: part.range))
                }
                return (label, Sample(slice(sample.response, range: part.range), size: size))
            }
            sources = columns(sample) + [stage.id]
            command = commandLines(kind, samples: [sample], stage: stage)
        }
        let results = try phases.map { name, sample in
            try cancellation()
            do {
                return try kind.usesCounts ? counts(kind, sample: sample) : measurements(kind, sample: sample, cancellation: cancellation)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw SigmaError.invalid("Этап «\(name)». \(error.localizedDescription)")
            }
        }
        let titles = phases.map(\.0)
        let charts = ControlCharts.joinStages(zip(titles, results).map { ($0, $1.charts) })
        let byAttribute = kind.usesCounts
        let scale = kind == .proportion ? 100.0 : 1.0
        let center = kind == .proportion ? "% дефектных изделий" : kind == .defects ? "Дефекты на единицу" : "Среднее"
        let headings = byAttribute ? ["Этап", "Подгруппы", center, "Число дефектов", "Объём"]
            : ["Этап", "N", center, "σ внутри подгрупп", "Общее стандартное отклонение"]
        let summary = zip(titles, results).map { name, result in
            [Cell.text(name), .number(Double(result.count)), number(result.center * scale),
             number(result.events ?? result.within), number(result.exposure ?? result.overall)]
        }
        let diagnostics = zip(titles, results).map { title, result in
            [Cell.text(title), .number(Double(result.charts[0].signals.count)),
             number(result.charts.dropFirst().first.map { Double($0.signals.count) }),
             number(result.smallGroups.map(Double.init))]
        }
        var run = AnalysisRun(title: "Помощник · " + title + " · " + kind.rawValue, worksheet: sheet.name,
                              worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: Array(Set(sources)).sorted(), metrics: [], controlCharts: charts)
        var seen = Set<String>()
        run.minitabSourceColumns = sources.filter { seen.insert($0).inserted }
        run.minitabCommandLines = command
        let tests = try tests(kind, results: results, labels: titles, in: sheet, cancellation: cancellation)
        let diagnosticHeaders = byAttribute ? ["Этап", "Сигналы частоты", "Подгруппы с ожидаемым числом < 0,5"]
            : ["Этап", "Сигналы уровня", "Сигналы разброса"]
        run.minitabTables = [
            .init(section: nil, title: "Сравнение этапов", headers: headings, rows: summary),
            .init(section: nil, title: "Проверка изменений", headers: ["Гипотеза", "p"], rows: tests),
            .init(section: nil, title: "Карта проверки", headers: diagnosticHeaders,
                  rows: diagnostics.map { byAttribute ? [$0[0], $0[1], $0[3]] : Array($0.prefix(3)) })
        ] + charts.map(ControlChartTables.table)
        return run
    }

    private static func measurements(_ kind: Kind, sample: Sample, cancellation: () throws -> Void) throws -> Result {
        let grouping: NormalCapability.Grouping
        switch sample.size {
        case .none where kind == .individuals: grouping = .size(1)
        case .constant(let value):
            guard let size = Int(exactly: value), size >= 2 else {
                throw SigmaError.invalid("Размер подгруппы должен быть целым числом от двух.")
            }
            grouping = .size(size)
        case .column(let identifiers) where identifiers.id != sample.response.id: grouping = .identifiers(identifiers)
        default: throw SigmaError.invalid("Укажите размер подгруппы или отдельный столбец идентификаторов.")
        }
        let layout = try NormalCapabilityDispersion.layout([sample.response], grouping: grouping)
        guard layout.individuals == (kind == .individuals) else {
            throw SigmaError.invalid("Для карты X̄ нужны подгруппы с несколькими наблюдениями.")
        }
        let data = try Statistics.observations(layout.data)
        let center = try Statistics.center(data)
        let overall = sqrt(try Statistics.sampleVariance(data, center: center))
        var options = NormalCapability.Options()
        var charts = CapabilitySixpack.Options()
        charts.assistantStability = true
        if kind == .meanRange { charts.dispersion = .range }
        if kind == .meanDeviation { charts.dispersion = .standardDeviation }
        let estimator: NormalCapability.Estimator = kind == .individuals ? .averageMovingRange : kind == .meanRange ? .ranges : .deviations
        let within = try NormalCapabilityDispersion.estimate(layout, transform: { $0 }, method: estimator, options: options,
                                                             cancellation: cancellation).sigma
        options.historicalSigma = within
        let series = try CapabilitySixpack.controlCharts(layout: layout, groups: layout.groups, center: center, transform: { $0 },
                                                          capability: options, options: charts, cancellation: cancellation)
        return Result(charts: series, center: center, count: data.count, observations: data, within: within, overall: overall)
    }

    private static func counts(_ kind: Kind, sample: Sample) throws -> Result {
        guard sample.response.kind == .numeric else { throw SigmaError.invalid("Выберите числовой столбец счётчиков.") }
        let data = sample.response.sampleNumbers
        let sizes: [Double?]
        switch sample.size {
        case .constant(let value): sizes = Array(repeating: value, count: data.count)
        case .column(let column) where column.id != sample.response.id && column.kind == .numeric:
            sizes = data.indices.map { column.values.indices.contains($0) ? column.values[$0].number : nil }
        default: throw SigmaError.invalid("Укажите размер подгруппы или отдельный числовой столбец размеров.")
        }
        let result = try ControlCharts.attributes(kind == .proportion ? .p : .u, counts: data, sizes: sizes,
                                                  options: .init(tests: [1, 2]))
        let usable = result.series.points.filter { $0.value != nil }
        let events = usable.reduce(0) { $0 + (data[$1.index - 1] ?? 0) }
        let exposure = usable.reduce(0) { $0 + ($1.exposure ?? 0) }
        let small = usable.count { ($0.exposure ?? 0) * result.center < 0.5 }
        return Result(charts: [result.series], center: result.center, count: result.subgroups, observations: [],
                      events: events, exposure: exposure, smallGroups: small)
    }

    private static func tests(_ kind: Kind, results: [Result], labels: [String], in sheet: Worksheet,
                              cancellation: () throws -> Void) throws -> [[Cell]] {
        let first = results[0], second = results[1]
        if !kind.usesCounts {
            let mean = try? Statistics.twoSample(first.observations.map(Optional.some), second.observations.map(Optional.some))
            var options = TwoVariances.Options()
            options.standardDeviation = true
            options.hypothesis = .init(value: 1, usesStandardDeviation: true)
            options.tables = [.test]
            let samples = zip(labels, results).map { name, result in
                OneVariance.Sample(label: name, count: result.count, variance: pow(result.overall ?? 0, 2),
                                   observations: result.observations)
            }
            let variance = try? TwoVariances.report(samples[0], samples[1], options: options, sheet: sheet,
                                                    columns: [], valueAxis: "Измерение", command: [])
                .minitabTables?.first?.rows.first { $0.first == .text("Бонетт") }?.last?.number
            return [[.text("Изменение среднего (Уэлч)"), number(mean?.p)],
                    [.text("Изменение стандартного отклонения (Бонетт)"), number(variance)]]
        }
        guard let eventsA = first.events, let eventsB = second.events, let exposureA = first.exposure, let exposureB = second.exposure else {
            throw Statistics.rangeError
        }
        try cancellation()
        if kind == .proportion, exposureA + exposureB <= Double(Int32.max) {
            let a = TwoProportions.Sample(label: labels[0], trials: Int(exposureA), events: Int(eventsA))
            let b = TwoProportions.Sample(label: labels[1], trials: Int(exposureB), events: Int(eventsB))
            let p = try TwoProportions.test(.summary(a, b), cancellation: cancellation).fisherP
            return [[.text("Изменение доли (точный тест Фишера)"), number(p)]]
        }
        if kind == .defects, let a = Int(exactly: eventsA), let b = Int(exactly: eventsB) {
            var options = TwoPoissonRates.Options()
            options.lengths = [exposureA, exposureB]
            let samples = try zip(labels, [a, b]).map { try OnePoissonRate.Sample(label: $0, count: 1, events: $1) }
            let p = try TwoPoissonRates.report(samples[0], samples[1], options: options, sheet: sheet, columns: [], command: [])
                .minitabTables?.last?.rows.first?.last?.number
            return [[.text("Изменение интенсивности (точный условный тест)"), number(p)]]
        }
        let error: Double
        if kind == .proportion {
            let pooled = (eventsA + eventsB) / (exposureA + exposureB)
            error = sqrt(pooled * (1 - pooled) * (1 / exposureA + 1 / exposureB))
        } else {
            error = hypot(sqrt(eventsA) / exposureA, sqrt(eventsB) / exposureB)
        }
        let p = error > 0 ? erfc(abs(first.center - second.center) / (sqrt(2) * error)) : first.center == second.center ? 1 : nil
        return [[.text("Изменение частоты (нормальное приближение)"), number(p)]]
    }

    private static func number(_ value: Double?) -> Cell {
        guard let value, value.isFinite else { return .missing }
        return .number(value)
    }

    private static func commandLines(_ kind: Kind, samples: [Sample], stage: Column?) -> [String] {
        let sizes = samples.compactMap { sample -> String? in
            switch sample.size {
            case .constant(let value): String(value)
            case .column(let column): column.id
            case nil: nil
            }
        }
        var clauses = [kind.command + " " + samples.map(\.response.id).joined(separator: " ")]
        if !sizes.isEmpty { clauses.append("  Subgroups " + sizes.joined(separator: " ")) }
        if let stage { clauses.append("  Stages " + stage.id) }
        return clauses.enumerated().map { index, clause in clause + (index == clauses.count - 1 ? "." : ";") }
    }

    private static func columns(_ sample: Sample) -> [String] {
        guard case .column(let column) = sample.size else { return [sample.response.id] }
        return [sample.response.id, column.id]
    }

    private static func slice(_ column: Column, range: Range<Int>) -> Column {
        let cells = range.map { column.values.indices.contains($0) ? column.values[$0] : .missing }
        return Column(id: column.id, name: column.name, kind: column.kind, values: cells)
    }
}
