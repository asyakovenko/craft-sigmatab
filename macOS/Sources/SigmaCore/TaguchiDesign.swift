import Foundation

public enum TaguchiDesign {
    public static let title = "Создать план Тагути"

    public struct Profile: Equatable, Sendable {
        let matrix: [[Int]]
        public let levels: [Int]
        public var runs: Int { matrix.count }
        public var label: String {
            let counts = stride(from: 2, through: 8, by: 1).compactMap { level -> String? in
                let count = levels.filter { $0 == level }.count
                return count == 0 ? nil : "\(level)^\(count)"
            }
            return "L\(runs) (" + counts.joined(separator: " × ") + ")"
        }

        init(rows: String) {
            let data = rows.split(whereSeparator: \.isNewline).map { $0.compactMap(\.wholeNumberValue) }
            matrix = data
            levels = data[0].indices.map { column in data.map { $0[column] }.max()! }
        }

        func fits(_ counts: [Int]) -> Bool {
            let types = Set(counts)
            guard types.count <= 2,
                  types.allSatisfy({ level in counts.count(where: { $0 == level }) <= levels.count(where: { $0 == level }) }),
                  types == Set(levels) else { return false }
            let fullThirteen = runs == 36 && levels.count(where: { $0 == 3 }) == 13
            return !fullThirteen || counts.count(where: { $0 == 3 }) == 13
        }
    }

    public struct Factor: Sendable {
        public let name: String
        public let levels: [Cell]

        public init(_ name: String, levels: [Cell]) {
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.levels = levels
        }

        public static func parseLevels(_ line: String) throws -> [Cell] {
            let tokens = try SessionSyntax.read(Substring("LEVELS " + line), number: 1)
            guard tokens.ending == .newline else { throw TaguchiDesign.invalid }
            return tokens.tokens.dropFirst().map { token in
                token.number.map(Cell.number) ?? .text(token.value)
            }
        }
    }

    public struct Interaction: Codable, Hashable, Sendable {
        public let first: Int
        public let second: Int

        public init(_ first: Int, _ second: Int) {
            self.first = min(first, second)
            self.second = max(first, second)
        }
    }

    public struct Layout: Codable, Equatable, Sendable {
        public let runs: Int
        public let factors: [String]
        public internal(set) var levels: [[Cell]]
        public let arrayColumns: [Int]
        public let fullLevels: [Int]
        public internal(set) var signal: String?
        public internal(set) var signalLevels: [Double]
        public let interactions: [Interaction]
        // These fields retain whether the source identified a stock orthogonal array.
        let designType: Int
        let designTypeLevel: Int
        let designSelection: Int
        let isStock: Bool
        let isCustom: Bool
        var displayCoded: Bool

        var columnIDs: [String] { factors + [signal].compactMap { $0 } }
    }

    public struct Options: Sendable {
        public let profile: Profile
        public let factors: [Factor]
        public var columns: [Int]?
        public var interactions: [Interaction] = []
        public var signalName = "Signal"
        public var signalLevels: [Double] = []

        public init(profile: Profile, factors: [Factor]) {
            self.profile = profile
            self.factors = factors
        }
    }

    public struct Plan: Sendable {
        public let columns: [Column]
        public let layout: Layout
        let profile: Profile

        public func store(in workbook: inout Workbook, worksheetID: Int, cancellation: () throws -> Void = {}) throws -> Int {
            try workbook.storeFactorialPlan(columns, taguchi: layout, title: TaguchiDesign.title,
                                            sourceID: worksheetID, cancellation: cancellation)
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            let names = columns.map(\.name)
            let assignments = layout.arrayColumns.enumerated().map { index, column in
                [Cell.text(names[index]), .number(Double(layout.levels[index].count)), .number(Double(column))]
            }
            let rows = columns[0].values.indices.map { row in columns.map { $0.values[row] } }
            var report = AnalysisRun(title: "План Тагути", worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: names,
                                     parameters: [profile.label], metrics: [
                                         .init("Управляемые факторы", Double(layout.factors.count)),
                                         .init("Опыты", Double(rows.count))
                                     ])
            report.minitabTables = [
                .init(section: nil, title: "Распределение факторов", headers: ["Фактор", "Уровни", "Столбец массива"], rows: assignments),
                .init(section: nil, title: "Матрица плана", headers: names, rows: rows)
            ]
            return report
        }
    }

    private static let invalid = SigmaError.invalid("Проверьте уровни факторов, столбцы массива и взаимодействия плана Тагути.")

    public static func profiles(for levels: [Int]) -> [Profile] { catalogue.filter { $0.fits(levels) } }

    public static func factorLabel(_ index: Int) -> String {
        let alphabet = Array("ABCDEFGHJKLMNOPQRSTUVWXYZ")
        let label = alphabet[index % alphabet.count]
        guard index >= alphabet.count else { return String(label) }
        return String(repeating: label.lowercased(), count: 2)
    }

    static func validLevels(_ values: [Cell], kind: Column.Kind, maximum: Int = 8) -> Bool {
        (2...maximum).contains(values.count) && Set(values).count >= 2
            && MinitabFactorialDesignFormat.valid(Array(Set(values)), isText: kind == .text) && kind != .dateSerial
    }

    public static func make(_ options: Options, cancellation: () throws -> Void = {}) throws -> Plan {
        let profile = options.profile
        let factors = options.factors
        let counts = factors.map { $0.levels.count }
        let signalName = options.signalName.trimmingCharacters(in: .whitespacesAndNewlines)
        let dynamic = !options.signalLevels.isEmpty
        let names = factors.map(\.name) + (dynamic ? [signalName] : [])
        let available = profile.levels.indices
        let interactions = options.interactions
        guard !counts.isEmpty, profile.fits(counts),
              Set(names.map { $0.lowercased() }).count == names.count,
              names.allSatisfy({ !$0.isEmpty && !$0.contains("\0") }),
              factors.allSatisfy({ validLevels($0.levels, kind: $0.levels[0].number == nil ? .text : .numeric) }),
              !dynamic || (Set(options.signalLevels).count == options.signalLevels.count && options.signalLevels.count >= 2
                  && options.signalLevels.allSatisfy({ $0.isFinite && $0 != WorkbookReading.minitabMissingNumber })),
              Set(interactions).count == interactions.count,
              interactions.allSatisfy({ factors.indices.contains($0.first) && factors.indices.contains($0.second) && $0.first < $0.second })
        else { throw invalid }
        let countPerRun = max(1, options.signalLevels.count)
        guard countPerRun <= WorkbookReading.maxCells / profile.runs / names.count else { throw Statistics.rangeError }
        let defaults = defaultColumns(profile, counts: counts)
        let assigned: [Int]
        if let columns = options.columns {
            let validRange = 1...available.count
            if let invalidColumn = columns.first(where: { !validRange.contains($0) }) {
                throw SigmaError.invalid("Столбец массива Тагути \(invalidColumn) вне допустимого диапазона 1–\(available.count).")
            }
            guard interactions.isEmpty, columns.count == counts.count, Set(columns).count == counts.count,
                  zip(columns, counts).allSatisfy({ profile.levels[$0 - 1] == $1 }) else { throw invalid }
            assigned = columns.map { $0 - 1 }
        } else if interactions.isEmpty {
            assigned = defaults
        } else {
            guard let choice = try assign(profile, counts: counts, defaults: defaults, interactions: interactions,
                                          cancellation: cancellation) else {
                throw SigmaError.invalid("Массив не позволяет оценить указанные взаимодействия независимо.")
            }
            assigned = choice
        }
        var columns = try factors.enumerated().map { index, factor -> Column in
            try cancellation()
            let values = profile.matrix.flatMap { row in
                repeatElement(factor.levels[row[assigned[index]] - 1], count: countPerRun)
            }
            var column = Column(id: "C\(index + 1)", name: factor.name,
                                kind: values[0].number == nil ? .text : .numeric, values: values)
            var seen = Set<Cell>()
            column.levelOrder = factor.levels.filter { seen.insert($0).inserted }
            return column
        }
        let signalID = dynamic ? "C\(columns.count + 1)" : nil
        if let signalID {
            let oneRun = options.signalLevels.map(Cell.number)
            let values = (0..<profile.runs).flatMap { _ in oneRun }
            columns.append(Column(id: signalID, name: signalName, kind: .numeric, values: values))
        }
        let knownStock = profile.runs == 8 && profile.levels == Array(repeating: 2, count: 7)
        let layout = Layout(runs: profile.runs, factors: Array(columns.prefix(counts.count).map(\.id)),
                            levels: factors.map(\.levels), arrayColumns: assigned.map { $0 + 1 }, fullLevels: profile.levels,
                            signal: signalID, signalLevels: options.signalLevels, interactions: interactions,
                            designType: knownStock ? 2 : 0, designTypeLevel: 0, designSelection: 0,
                            isStock: knownStock, isCustom: !knownStock, displayCoded: false)
        return Plan(columns: columns, layout: layout, profile: profile)
    }

    private static func defaultColumns(_ profile: Profile, counts: [Int]) -> [Int] {
        if [8, 16, 32].contains(profile.runs), profile.levels.allSatisfy({ $0 == 2 }),
           (3...(profile.runs / 2)).contains(counts.count) {
            let order = (1..<profile.runs).filter { $0.nonzeroBitCount == 1 }
                + (1..<profile.runs).filter { $0.nonzeroBitCount > 1 && !$0.nonzeroBitCount.isMultiple(of: 2) }
            return order.prefix(counts.count).map { $0 - 1 }
        }
        var next: [Int: Int] = [:]
        return counts.map { level in
            let n = next[level, default: 0]
            next[level] = n + 1
            return profile.levels.indices.filter { profile.levels[$0] == level }[n]
        }
    }

    private static func assign(_ profile: Profile, counts: [Int], defaults: [Int], interactions: [Interaction],
                               cancellation: () throws -> Void) throws -> [Int]? {
        let degrees = counts.reduce(0) { $0 + $1 - 1 }
            + interactions.reduce(0) { $0 + (counts[$1.first] - 1) * (counts[$1.second] - 1) }
        guard degrees < profile.runs else { return nil }
        let contrasts = profile.levels.indices.map { col in
            (1..<profile.levels[col]).map { level in
                profile.matrix.map { $0[col] == level ? 1 : $0[col] == profile.levels[col] ? -1 : 0 }
            }
        }
        func orthogonal(_ one: [[Int]], _ another: [[Int]]) -> Bool {
            one.allSatisfy { a in another.allSatisfy { b in zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } == 0 } }
        }
        let involved = Set(interactions.flatMap { [$0.first, $0.second] })
        let order = counts.indices.filter(involved.contains) + counts.indices.filter { !involved.contains($0) }
        let preferred = defaults + profile.levels.indices.filter { !defaults.contains($0) }
        var assigned = Array(repeating: -1, count: counts.count)
        var visits = 0
        func visit(_ depth: Int, used: Set<Int>, effects: [[Int]]) throws -> Bool {
            if depth == order.count { return true }
            try cancellation()
            visits += 1
            // shortcut: bounded search for difficult assignments, use the native linear graphs when available.
            guard visits <= 100_000 else { throw SigmaError.invalid("Поиск распределения факторов достиг предела. Уточните набор взаимодействий.") }
            let factor = order[depth]
            let choices = [defaults[factor]] + preferred.filter { $0 != defaults[factor] }
            for col in choices where !used.contains(col) && profile.levels[col] == counts[factor] {
                guard orthogonal(contrasts[col], effects) else { continue }
                assigned[factor] = col
                var updated = effects
                var valid = true
                for pair in interactions where pair.first == factor || pair.second == factor {
                    let other = assigned[pair.first == factor ? pair.second : pair.first]
                    guard other >= 0 else { continue }
                    let products = contrasts[col].flatMap { a in contrasts[other].map { b in zip(a, b).map(*) } }
                    let main = used.union([col]).flatMap { contrasts[$0] }
                    guard orthogonal(products, main + updated) else { valid = false; break }
                    updated += products
                }
                if valid, try visit(depth + 1, used: used.union([col]), effects: updated) { return true }
                assigned[factor] = -1
            }
            return false
        }
        return try visit(0, used: [], effects: []) ? assigned : nil
    }
}
