import Foundation

public enum TwoLevelFactorial {
    public static let title = "Двухуровневый факторный план"
    public static let letters = Array("ABCDEFGHJKLMNOP").map(String.init)

    public struct Factor: Equatable, Sendable {
        public var name: String
        public var low: Cell
        public var high: Cell

        public init(_ name: String, low: Cell = .number(-1), high: Cell = .number(1)) {
            self.name = name
            self.low = low
            self.high = high
        }

        var isText: Bool { low.number == nil }
        var middle: Cell { .number((low.number ?? 0) / 2 + (high.number ?? 0) / 2) }
    }

    public struct Options: Sendable {
        public var factors: [Factor]
        public var runs: Int?
        public var replicates = 1
        public var blockCount = 1
        public var blockGenerators: [String] = []
        public var centerPoints = 0
        public var extraGenerators: [String] = []
        public var fraction: Int?
        public var fold: [String]?
        public var randomize = false
        public var seed: UInt64?
        public var aliasOrder: Int?
        public var plackettBurman = false

        public init(factors: [Factor], runs: Int? = nil) {
            self.factors = factors
            self.runs = runs
        }
    }

    public struct Plan: Sendable {
        public let columns: [Column]
        public let generators: [String]
        public let blockGenerators: [String]
        public let blockCount: Int
        public let baseRuns: Int
        public let replicates: Int
        public let centerPoints: Int
        public let resolution: Int?
        public let relation: [String]
        public let aliases: [String]
        let factorLevels: [String: [Cell]]
        var plackettBurmanRuns: Int? = nil

        public var title: String { plackettBurmanRuns == nil ? TwoLevelFactorial.title : PlackettBurman.title }

        public var rowCount: Int { columns.first?.values.count ?? 0 }

        public func store(in workbook: inout Workbook, worksheetID: Int, cancellation: () throws -> Void = {}) throws -> Int {
            let layout = FactorialAnalysis.Layout(factors: columns.dropFirst(4).map(\.id),
                                                  block: "C4", center: "C3", runOrder: "C2", coded: false, levels: factorLevels,
                                                  standardOrder: "C1", plackettBurmanRuns: plackettBurmanRuns)
            return try workbook.storeFactorialPlan(columns, layout: layout, title: title,
                                                   sourceID: worksheetID, cancellation: cancellation)
        }

        public func report(in sheet: Worksheet, brief: Int = 2, stored: Bool = false) -> AnalysisRun {
            let output = Report(generators: generators, blockGenerators: blockGenerators,
                                definingRelation: brief >= 4 && relation.count > 1 ? relation : [],
                                aliases: brief >= 2 ? aliases : [], showMatrix: brief >= 3,
                                matrix: brief >= 3 && !stored ? columns : nil)
            return AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: columns.dropFirst(4).map(\.name),
                               metrics: [
                                   AnalysisMetric("Факторы", Double(columns.count - 4)),
                                   AnalysisMetric("Опыты базового плана", Double(baseRuns)),
                                   AnalysisMetric("Повторы", Double(replicates)),
                                   AnalysisMetric("Блоки", Double(blockCount)),
                                   AnalysisMetric("Центральные точки", Double(centerPoints)),
                                   AnalysisMetric("Всего опытов", Double(rowCount))
                               ] + (resolution.map { [AnalysisMetric("Разрешение", Double($0))] } ?? []),
                               twoLevelFactorial: output)
        }
    }

    public typealias Report = FactorialDesignReport

    // Bits describe the factors varying in a column. The sign is its value when
    // every independent coordinate is high, including the fold coordinate.
    private struct Word: Hashable {
        let mask: Int
        let sign: Int
        func times(_ other: Word) -> Word {
            Word(mask: mask ^ other.mask, sign: sign * other.sign)
        }

        func at(low: Int) -> Int {
            (mask & low).nonzeroBitCount.isMultiple(of: 2) ? sign : -sign
        }
    }

    struct Stock: Sendable {
        let generators: [String]
        let blocks: [Int: [String]]
        var alternatives: [Int: [String]] = [:]
    }

    public static func runChoices(factors: Int) -> [Int] {
        guard (2...letters.count).contains(factors) else { return [] }
        return stock[factors]?.keys.sorted() ?? []
    }

    public static func additionalGenerators(_ input: String, baseFactors: Int) throws -> [String] {
        guard (2...letters.count).contains(baseFactors) else {
            throw SigmaError.invalid("Укажите число факторов базового плана от 2 до 15.")
        }
        let terms = input.uppercased().replacingOccurrences(of: "\\s*=\\s*", with: "=", options: .regularExpression)
            .replacingOccurrences(of: "−", with: "-")
        return try terms.split(whereSeparator: \.isWhitespace).enumerated().map { offset, pair in
            let pieces = pair.split(separator: "=", omittingEmptySubsequences: false)
            let factor = baseFactors + offset
            guard pieces.count == 2, letters.indices.contains(factor),
                  pieces[0] == letters[factor], !pieces[1].isEmpty else {
                throw SigmaError.invalid("Перечислите дополнительные факторы по порядку с генераторами, например E=ABC F=ABD.")
            }
            return String(pieces[1])
        }
    }

    public static func blockChoices(factors: Int, runs: Int, replicates: Int) -> [Int] {
        guard (1...50).contains(replicates), let design = stock[factors]?[runs] else { return [] }
        return (1...min(99, runs * replicates)).filter { choice in
            (runs * replicates).isMultiple(of: choice)
                && ([1] + design.blocks.keys.sorted()).contains {
                    choice.isMultiple(of: $0) && replicates.isMultiple(of: choice / $0)
                }
        }
    }

    public static func make(_ options: Options, cancellation: () throws -> Void = {}) throws -> Plan {
        try cancellation()
        if options.plackettBurman { return try PlackettBurman.make(options, cancellation: cancellation) }
        let factors = options.factors
        let n = factors.count, added = options.extraGenerators.count, baseCount = n - added
        let names = factors.map(\.name)
        guard (2...letters.count).contains(n), (2...n).contains(baseCount),
              (1...50).contains(options.replicates), options.centerPoints >= 0,
              (1...99).contains(options.blockCount),
              (options.aliasOrder.map { (1...n).contains($0) } ?? true) else {
            throw SigmaError.invalid("Проверьте число факторов, повторы и центральные точки.")
        }
        try validate(factors)
        let runs = options.runs ?? (baseCount <= 7 ? 1 << baseCount : 0)
        guard let catalog = stock[baseCount]?[runs] else {
            throw SigmaError.invalid("Выберите число опытов из каталога двухуровневых планов.")
        }
        let independent = runs.trailingZeroBitCount
        let blockTerms: [String]
        let blocksByReplicate: Int
        if !options.blockGenerators.isEmpty {
            guard options.blockCount == 1, options.blockGenerators.count <= 6 else { throw invalidBlock }
            blockTerms = options.blockGenerators
            blocksByReplicate = 1
        } else {
            let requested = options.blockCount
            guard requested == 1 || added == 0 else { throw invalidBlock }
            guard let base = ([1] + catalog.blocks.keys.sorted()).first(where: {
                requested.isMultiple(of: $0) && options.replicates.isMultiple(of: requested / $0)
            }) else { throw invalidBlock }
            blockTerms = catalog.blocks[base] ?? []
            blocksByReplicate = requested / base
        }
        let baseBlockCount = 1 << blockTerms.count
        let blockCount = baseBlockCount * blocksByReplicate
        let requestedBlocks = options.blockCount, reps = options.replicates
        let useEightBlockFraction = requestedBlocks / reps == 8
            || (requestedBlocks == 8 && [3, 5, 7, 9].contains(reps))
            || (requestedBlocks == 16 && [6, 10].contains(reps))
            || (requestedBlocks == 24 && reps == 9)
        let stockGenerators = (useEightBlockFraction ? catalog.alternatives[8] : nil) ?? catalog.generators
        let generators = stockGenerators + options.extraGenerators
        guard generators.count == n - independent else { throw SigmaError.invalid("Неверное число генераторов плана.") }
        let fractions = 1 << generators.count
        if let fraction = options.fraction {
            guard fractions > 1, (1...fractions).contains(fraction),
                  generators.allSatisfy({ !$0.hasPrefix("-") }) else {
                throw SigmaError.invalid("Укажите допустимый номер фракции без отрицательных генераторов.")
            }
        }
        let fraction = (options.fraction ?? fractions) - 1
        var design = (0..<independent).map { Word(mask: 1 << $0, sign: 1) }
        var generatorNotes: [String] = []
        var definition: [Int] = []
        for (offset, generator) in generators.enumerated() {
            let text = generator.hasPrefix("-") ? String(generator.dropFirst()) : generator
            let sign = generator.hasPrefix("-") || fraction & (1 << offset) == 0 ? -1 : 1
            let indices = try indices(of: text, limit: design.count)
            let word = indices.reduce(Word(mask: 0, sign: sign)) { $0.times(design[$1]) }
            guard word.mask != 0 else { throw SigmaError.invalid("Генератор «\(generator)» даёт постоянный уровень.") }
            generatorNotes.append("\(letters[independent + offset]) = \(sign < 0 ? "−" : "")\(text)")
            definition.append(indices.reduce(1 << design.count) { $0 | (1 << $1) })
            design.append(word)
        }
        let unfolded = design
        if let fold = options.fold {
            let ids = fold.isEmpty ? Array(0..<n) : try indices(of: fold.joined(), limit: n)
            for id in ids {
                let word = design[id]
                design[id] = Word(mask: word.mask | (1 << independent), sign: word.sign)
            }
            guard (1..<(1 << n)).contains(where: { term in
                      termWord(term, unfolded).mask == 0 && termWord(term, design).mask != 0
                  }) else { throw SigmaError.invalid("Свёртка не устраняет ни одного смешения эффектов.") }
        }
        let blocks = try blockTerms.map { text -> Word in
            try indices(of: text, limit: n).reduce(Word(mask: 0, sign: 1)) { $0.times(design[$1]) }
        }
        let blockWords = (1..<baseBlockCount).map { termWord($0, blocks) }
        let blockSet = Set(blockWords.map(\.mask))
        guard !blockSet.contains(0), baseBlockCount <= runs, blockCount <= 99 else { throw invalidBlock }

        let textIDs = factors.indices.filter { factors[$0].isText }
        guard options.centerPoints == 0 || textIDs.count < n else {
            throw SigmaError.invalid("Для центральных точек нужен хотя бы один числовой фактор.")
        }
        let foldCount = options.fold == nil ? 1 : 2
        let factorialRows = runs * options.replicates * foldCount
        let centerCombinations = 1 << textIDs.count
        let maxRows = WorkbookReading.maxCells / (n + 4)
        guard factorialRows <= maxRows,
              options.centerPoints <= (maxRows - factorialRows) / (blockCount * centerCombinations)
        else { throw Statistics.rangeError }
        let perBlock = options.centerPoints * centerCombinations
        let total = factorialRows + blockCount * perBlock

        struct Point {
            var order: Int
            let coded: [Int]
            let center: Bool
        }
        var rows = Array(repeating: [Point](), count: blockCount)
        for replica in 0..<options.replicates {
            let replicateBlock = replica * blocksByReplicate / options.replicates
            for run in 0..<(runs * foldCount) {
                if run.isMultiple(of: 512) { try cancellation() }
                let low = (runs - 1) ^ (run % runs) | (run >= runs ? 1 << independent : 0)
                let block = blocks.enumerated().reduce(0) { $1.element.at(low: low) > 0 ? $0 | (1 << $1.offset) : $0 }
                rows[replicateBlock * baseBlockCount + block].append(
                    Point(order: 0, coded: design.map { $0.at(low: low) }, center: false))
            }
        }
        if perBlock > 0 {
            let centers = (0..<centerCombinations).map { combination in
                var levels = Array(repeating: 0, count: n)
                for (offset, id) in textIDs.enumerated() { levels[id] = combination & (1 << offset) == 0 ? -1 : 1 }
                return Point(order: 0, coded: levels, center: true)
            }
            for block in rows.indices {
                try cancellation()
                for _ in 0..<options.centerPoints {
                    rows[block].append(contentsOf: centers)
                }
            }
        }

        var standardOrder = 0
        for block in rows.indices {
            for index in rows[block].indices {
                standardOrder += 1
                rows[block][index].order = standardOrder
            }
        }
        var blockOrder = Array(rows.indices)
        let canonical = rows.enumerated().flatMap { block, points in points.map { (block: block, point: $0) } }
        var runIndices = Array(canonical.indices)
        if options.randomize {
            var random = GageWorksheet.RandomKeys(base: Double(options.seed ?? UInt64.random(in: 1...1_000_000_000)))
            if rows.count > 1 {
                let permutation = try random.permutation(rows.count, cancellation: cancellation)
                blockOrder = permutation.map { blockOrder[$0] }
            }
            for block in blockOrder {
                let permutation = try random.permutation(rows[block].count, cancellation: cancellation)
                rows[block] = permutation.map { rows[block][$0] }
            }
            // The permutation assigns run numbers to standard rows.
            // Store the rows in run order by inverting that assignment.
            for (index, point) in blockOrder.flatMap({ rows[$0] }).enumerated() {
                runIndices[point.order - 1] = index
            }
        }
        var values = Array(repeating: [Cell](), count: n + 4)
        for index in values.indices { values[index].reserveCapacity(total) }
        for (runOrder, index) in runIndices.enumerated() {
            if runOrder.isMultiple(of: 512) { try cancellation() }
            let (block, row) = canonical[index]
            values[0].append(.number(Double(row.order)))
            values[1].append(.number(Double(runOrder + 1)))
            values[2].append(.number(row.center ? 0 : 1))
            values[3].append(.number(Double(block + 1)))
            for id in factors.indices {
                let factor = factors[id], sign = row.coded[id]
                values[id + 4].append(sign == 0 ? factor.middle : sign < 0 ? factor.low : factor.high)
            }
        }
        let columns = (["StdOrder", "RunOrder", "CenterPt", "Blocks"] + names).enumerated().map { id, name in
            var column = Column(id: "C\(id + 1)", name: name, kind: id >= 4 && factors[id - 4].isText ? .text : .numeric,
                                values: values[id])
            if id >= 4, factors[id - 4].isText { column.levelOrder = [factors[id - 4].low, factors[id - 4].high] }
            return column
        }

        let byOrder: (Int, Int) -> Bool = {
            if $0.nonzeroBitCount != $1.nonzeroBitCount { return $0.nonzeroBitCount < $1.nonzeroBitCount }
            let firstDifference = ($0 ^ $1).trailingZeroBitCount
            return $0 & (1 << firstDifference) != 0
        }
        let words = (1..<(1 << n)).sorted(by: byOrder)
        let groups = Dictionary(grouping: words) { termWord($0, design).mask }
        let relation = groups[0] ?? []
        var resolution = relation.first?.nonzeroBitCount
        if let shortest = words.first(where: { term in
            blockSet.contains(termWord(term, design).mask)
        }) {
            resolution = min(resolution ?? Int.max, shortest.nonzeroBitCount + 1)
        }
        let aliasOrder = options.aliasOrder ?? (n <= 6 ? n : n <= 10 ? 3 : 2)
        func visible(_ terms: [Int]) -> [Int] { terms.prefix(while: { $0.nonzeroBitCount <= aliasOrder }).map { $0 } }
        func signedWord(_ term: Int, sign: Int) -> String {
            "\(termWord(term, design).sign == sign ? "+" : "−") \(wordName(term))"
        }
        var aliases = [(["I"] + visible(relation).map { signedWord($0, sign: 1) }).joined(separator: " ")]
        for (index, block) in blockWords.enumerated() {
            let terms = visible(groups[block.mask] ?? [])
            if let first = terms.first {
                let prefix = termWord(first, design).sign == block.sign ? "" : "−"
                let others = terms.dropFirst().map { signedWord($0, sign: block.sign) }
                aliases.append((["Blk\(index + 1) = \(prefix)\(wordName(first))"] + others).joined(separator: " "))
            }
        }
        var printed: Set<Int> = []
        for term in visible(words) {
            let word = termWord(term, design)
            guard word.mask != 0, !blockSet.contains(word.mask), printed.insert(word.mask).inserted,
                  let group = groups[word.mask] else { continue }
            let others = visible(group).dropFirst().map { signedWord($0, sign: word.sign) }
            aliases.append(([wordName(term)] + others).joined(separator: " "))
        }
        let definingRelation = (1..<fractions).sorted(by: byOrder).compactMap { subset -> String? in
            let term = definition.indices.reduce(0) { subset & (1 << $1) == 0 ? $0 : $0 ^ definition[$1] }
            guard termWord(term, design).mask == 0 else { return nil }
            return signedWord(term, sign: 1)
        }
        let factorLevels = Dictionary(uniqueKeysWithValues: zip(columns.dropFirst(4), factors).map { column, factor in
            (column.id, [factor.low, factor.high])
        })
        return Plan(columns: columns, generators: generatorNotes, blockGenerators: blockTerms,
                    blockCount: blockCount, baseRuns: runs, replicates: options.replicates,
                    centerPoints: perBlock * blockCount, resolution: resolution,
                    relation: ["I"] + definingRelation, aliases: aliases, factorLevels: factorLevels)
    }

    static func validate(_ factors: [Factor]) throws {
        let names = factors.map(\.name)
        let reserved = Set(["stdorder", "runorder", "centerpt", "blocks"])
        guard names.allSatisfy({
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !reserved.contains($0.lowercased())
        }), Set(names.map { $0.lowercased() }).count == factors.count else {
            throw SigmaError.invalid("Укажите уникальное имя для каждого фактора.")
        }
        for factor in factors {
            switch (factor.low, factor.high) {
            case let (.number(low), .number(high)) where low.isFinite && high.isFinite && low < high:
                break
            case let (.text(low), .text(high)) where !low.isEmpty && !high.isEmpty && low != high:
                break
            default:
                throw SigmaError.invalid("Укажите два различных уровня одного типа для «\(factor.name)».")
            }
        }
    }

    private static func termWord(_ term: Int, _ design: [Word]) -> Word {
        var value = Word(mask: 0, sign: 1)
        var bits = term
        while bits != 0 {
            value = value.times(design[bits.trailingZeroBitCount])
            bits &= bits - 1
        }
        return value
    }

    private static func wordName(_ word: Int) -> String {
        letters.indices.filter { word & (1 << $0) != 0 }.map { letters[$0] }.joined()
    }

    private static func indices(of text: String, limit: Int) throws -> [Int] {
        let ids = text.map { letters.firstIndex(of: String($0)) }
        let positions = ids.compactMap { $0 }
        guard !text.isEmpty, positions.count == ids.count, Set(positions).count == positions.count,
              positions.allSatisfy({ $0 < limit }) else {
            throw SigmaError.invalid("Проверьте обозначения факторов в «\(text)».")
        }
        return positions
    }

    private static let invalidBlock = SigmaError.invalid("Для этого плана и числа повторов выберите допустимые блоки или независимые генераторы блоков.")
}
