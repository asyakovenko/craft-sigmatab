import Foundation

public enum ProcessRunChart {
    public enum Subgroups: Sendable {
        case blocks(Int)
        case identifiers(Column)
        case rows
    }

    public enum Summary: String, Codable, CaseIterable, Sendable {
        case mean, median
        public var label: String { self == .mean ? "Средние" : "Медианы" }
    }

    public struct Result: Codable, Equatable, Sendable {
        public struct Point: Codable, Equatable, Identifiable, Sendable {
            public let id: Int
            public let label: String?
            public let observations: [Double]
            public let value: Double?
        }
        public struct Test: Codable, Equatable, Sendable {
            public let observed: Int
            public let expected: Double
            public let longest: Int
            public let lowerP: Double?
            public let upperP: Double?
        }
        public let points: [Point]
        public let median: Double
        public let summary: Summary
        public let medianRuns: Test
        public let directionRuns: Test

        func validate() throws {
            guard !points.isEmpty, points.count <= WorkbookReading.maxCells, median.isFinite,
                  points.enumerated().allSatisfy({ offset, point in
                      point.id == offset + 1 && point.observations.allSatisfy(\.isFinite)
                          && (point.value.map(\.isFinite) ?? point.observations.isEmpty)
                  }),
                  points.contains(where: { $0.value != nil }), [medianRuns, directionRuns].allSatisfy({ test in
                      (0...points.count).contains(test.observed) && (0...points.count).contains(test.longest)
                          && test.expected.isFinite && test.expected >= 0
                          && [test.lowerP, test.upperP].allSatisfy { $0.map { (0...1).contains($0) } != false }
                  }) else { throw SigmaError.invalid("Сохранённая карта последовательности повреждена.") }
        }
    }

    public static let pointsTitle = "Точки карты последовательности"
    private static let pointsHeaders = ["Подгруппа", "Метка", "Наблюдение", "Показатель"]
    private static let testsHeaders = ["Проверка", "Серий", "Ожидалось", "Макс. длина", "p"]

    public static func report(in sheet: Worksheet, columns: [Column], subgroups: Subgroups,
                              summary: Summary = .mean, title: String? = nil,
                              cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        guard let first = columns.first, columns.allSatisfy({ $0.kind == .numeric }),
              (1...WorkbookReading.maxCells).contains(first.dataRowCount) else {
            throw SigmaError.invalid("Выберите числовые столбцы для карты последовательности.")
        }
        let groups: [ControlCharts.Group]
        let sourceIDs: [String]
        let command: [String]
        switch subgroups {
        case .blocks(let size):
            guard columns.count == 1, size >= 1 else { throw SigmaError.invalid("Укажите размер подгруппы и один столбец.") }
            let data = first.sampleNumbers
            groups = size == 1 ? data.map { .init(values: $0.map { [$0] } ?? []) }
                : try ControlCharts.groups(data, by: .size(size))
            sourceIDs = [first.id]
            command = ["RUNCHART \(first.id) \(size)"]
        case .identifiers(let ids):
            guard columns.count == 1, ids.values.count >= first.dataRowCount else {
                throw SigmaError.invalid("Для каждого измерения укажите идентификатор подгруппы.")
            }
            groups = try ControlCharts.groups(first.sampleNumbers, by: .identifiers(Array(ids.values.prefix(first.dataRowCount))))
            sourceIDs = [first.id, ids.id]
            command = ["RUNCHART \(first.id) \(ids.id)"]
        case .rows:
            let count = columns.map(\.dataRowCount).max() ?? 0
            guard columns.count <= WorkbookReading.maxCells, count <= WorkbookReading.maxCells / columns.count else {
                throw Statistics.rangeError
            }
            groups = try (0..<count).map { index in
                if index.isMultiple(of: 256) { try cancellation() }
                return .init(values: columns.compactMap { $0.values.indices.contains(index) ? $0.values[index].number : nil })
            }
            sourceIDs = columns.map(\.id)
            command = ["RUNCHART 1", "RSUB " + sourceIDs.joined(separator: " ")]
        }
        let points = try groups.enumerated().map { offset, group -> Result.Point in
            if offset.isMultiple(of: 256) { try cancellation() }
            guard group.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            let value: Double?
            if group.values.isEmpty { value = nil }
            else if summary == .median { value = RankTests.median(group.values.sorted()) }
            else { value = try Statistics.center(group.values) }
            return .init(id: offset + 1, label: group.label, observations: group.values, value: value)
        }
        let result = try analyze(points, summary: summary)
        let plotTitle = title ?? "Карта последовательности · " + first.name
        let inputs = columns.map(\.name) + sheet.columns.filter { sourceIDs.contains($0.id) && $0.id != first.id && columns.count == 1 }.map(\.name)
        var run = AnalysisRun(title: plotTitle, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [])
        run.processRunChart = result
        run.minitabSourceColumns = sourceIDs
        var lines = command
        if summary == .median { lines.append("MEDIANS") }
        if let title { lines.append("TITLE " + SessionSyntax.Token(value: title, quoted: true).text) }
        run.minitabCommandLines = lines.dropLast().map { $0 + ";\n" } + [lines.last! + ".\n"]
        let testRows: [[Cell]] = [
            ("Кластеризация", result.medianRuns, result.medianRuns.lowerP),
            ("Смеси", result.medianRuns, result.medianRuns.upperP),
            ("Тренд", result.directionRuns, result.directionRuns.lowerP),
            ("Колебания", result.directionRuns, result.directionRuns.upperP)
        ].map { name, test, p in
            [.text(name), .number(Double(test.observed)), .number(test.expected), .number(Double(test.longest)),
             p.map(Cell.number) ?? .missing]
        }
        let observations: [[Cell]] = points.flatMap { point in
            let values: [Cell] = point.observations.isEmpty ? [.missing] : point.observations.map(Cell.number)
            return values.map { [.number(Double(point.id)), point.label.map(Cell.text) ?? .missing, $0,
                                 point.value.map(Cell.number) ?? .missing] }
        }
        run.minitabTables = [
            .init(section: nil, title: "Тесты на неслучайность", headers: testsHeaders, rows: testRows),
            .init(section: nil, title: pointsTitle, headers: pointsHeaders, rows: observations)
        ]
        return run
    }

    static func restore(tables: [MinitabProjectTable], lines: [String]) -> Result? {
        guard lines.first?.uppercased().hasPrefix("RUNCHART ") == true,
              let table = tables.first(where: { $0.title == pointsTitle && $0.headers == pointsHeaders }),
              table.rows.count <= WorkbookReading.maxCells else { return nil }
        var points: [Result.Point] = []
        var group: [Double] = []
        var label: String?, value: Double?
        var index = 0
        for row in table.rows {
            guard row.count == 4, let number = row[0].number, let id = Int(exactly: number), id > 0 else { return nil }
            if id != index {
                guard id == index + 1 else { return nil }
                if index > 0 { points.append(.init(id: index, label: label, observations: group, value: value)) }
                index = id
                group = []
                label = row[1] == .missing ? nil : row[1].text
                value = row[3].number
            }
            if let observation = row[2].number { group.append(observation) }
        }
        if index > 0 { points.append(.init(id: index, label: label, observations: group, value: value)) }
        let medians = lines.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix("MEDIANS") }
        return try? analyze(points, summary: medians ? .median : .mean)
    }

    private static func analyze(_ points: [Result.Point], summary: Summary) throws -> Result {
        let values = points.compactMap(\.value)
        guard !values.isEmpty else { throw SigmaError.invalid("В подгруппах нет числовых наблюдений.") }
        let median = RankTests.median(values.sorted())
        let signs = values.map { $0 > median }
        let ascending = zip(values, values.dropFirst()).map { $0 < $1 }
        let n = Double(values.count)
        let above = Double(signs.filter { $0 }.count)
        let product = 2 * above * (n - above)
        let centered = 1 + product / n
        let centerVariance = n > 1 ? max(0, product * (product - n) / (n * n * (n - 1))) : 0
        let result = Result(points: points, median: median, summary: summary,
                            medianRuns: runs(signs, expected: centered, variance: centerVariance),
                            directionRuns: runs(ascending, expected: (2 * n - 1) / 3, variance: (16 * n - 29) / 90))
        try result.validate()
        return result
    }

    private static func runs(_ sequence: [Bool], expected: Double, variance: Double) -> Result.Test {
        var observed = 0, longest = 0, length = 0
        var previous: Bool?
        for direction in sequence {
            if previous == direction { length += 1 }
            else { observed += 1; length = 1; previous = direction }
            longest = max(longest, length)
        }
        let z = variance > 0 ? (Double(observed) - expected) / sqrt(2 * variance) : nil
        return .init(observed: observed, expected: expected, longest: longest,
                     lowerP: z.map { erfc(-$0) * 0.5 }, upperP: z.map { erfc($0) * 0.5 })
    }
}
