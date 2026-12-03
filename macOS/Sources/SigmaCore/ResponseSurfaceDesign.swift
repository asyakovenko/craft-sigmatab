import Foundation

public enum ResponseSurfaceDesign {
    public static let title = "Создание плана поверхности отклика"
    public static let boxBehnkenCounts = [3, 4, 5, 6, 7, 9, 10]

    public struct Options: Sendable {
        public let kind: ResponseSurfaceAnalysis.Kind
        public var factors: [TwoLevelFactorial.Factor]
        public var categorical: [GeneralFactorialDesign.Factor] = []
        public var screeningCategoricalIndices: Set<Int> = []
        public var blocks = 1
        public var fraction: Int?
        public var centerPoints: Int?
        public var axialCenterPoints: Int?
        public var alpha: Double?
        public var inscribed = false
        public var replicates = 1
        public var blockOnReplicates = false
        public var randomize = false
        public var seed: Int?

        public init(kind: ResponseSurfaceAnalysis.Kind, factors: [TwoLevelFactorial.Factor]) {
            self.kind = kind
            self.factors = factors
        }
    }

    public struct Plan: Sendable {
        public let columns: [Column]
        public let layout: ResponseSurfaceAnalysis.Layout
        public let baseRuns: Int
        public let blockCount: Int
        public let replicates: Int

        public var title: String {
            switch layout.kind {
            case .boxBehnken: "План Бокса — Бенкена"
            case .centralComposite: "Центральный композиционный план"
            case .definitiveScreening: DefinitiveScreeningDesign.title
            }
        }

        public func store(in workbook: inout Workbook, worksheetID: Int, cancellation: () throws -> Void = {}) throws -> Int {
            try workbook.storeFactorialPlan(columns, surface: layout, title: title, sourceID: worksheetID, cancellation: cancellation)
        }

        public func report(in sheet: Worksheet, brief: Int = 3, stored: Bool = true) -> AnalysisRun {
            let result = FactorialDesignReport(generators: [], blockGenerators: [], definingRelation: [], aliases: [],
                                               showMatrix: brief == 3, matrix: brief == 3 && !stored ? columns : nil)
            let points = columns[2].sampleNumbers.compactMap { $0 }
            var metrics = [AnalysisMetric("Факторы", Double(columns.count - 4)),
                           AnalysisMetric("Опыты базового плана", Double(baseRuns)),
                           AnalysisMetric("Всего опытов", Double(points.count)),
                           AnalysisMetric("Повторы", Double(replicates)),
                           AnalysisMetric("Блоки", Double(blockCount)),
                           AnalysisMetric("Центральные точки", Double(points.count { $0 == 0 }))]
            if let alpha = layout.alpha {
                metrics.append(AnalysisMetric("α", alpha))
                metrics.append(AnalysisMetric("Осевые точки", Double(points.count { $0 == -1 })))
            }
            return AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                               inputs: columns.dropFirst(4).map(\.name), metrics: metrics, generalFactorialDesign: result)
        }
    }

    private struct Point {
        let levels: [Double]
        let type: Int
    }

    private struct Composite {
        let centers: Int
        let blockedCenters: Int
        let axialCenters: Int
        let blocks: [Int]

        init(_ centers: Int, _ blockedCenters: Int, _ axialCenters: Int, _ blocks: [Int]) {
            self.centers = centers
            self.blockedCenters = blockedCenters
            self.axialCenters = axialCenters
            self.blocks = blocks
        }
    }

    // Minitab's catalogue. The key is the number of continuous factors, then the fraction denominator.
    private static let composite: [Int: [Int: Composite]] = [
        2: [1: Composite(5, 3, 3, [1, 2])],
        3: [1: Composite(6, 4, 2, [1, 2, 3])],
        4: [1: Composite(7, 4, 2, [1, 2, 3])],
        5: [1: Composite(10, 8, 4, [1, 2, 3]), 2: Composite(6, 6, 1, [1, 2])],
        6: [1: Composite(14, 8, 6, [1, 2, 3, 5]), 2: Composite(9, 8, 2, [1, 2, 3])],
        7: [1: Composite(10, 8, 10, [1, 2, 3, 5]), 2: Composite(10, 8, 4, [1, 2, 3, 5])],
        8: [2: Composite(10, 8, 8, [1, 2, 3, 5]), 4: Composite(10, 8, 2, [1, 2, 3, 5])],
        9: [4: Composite(10, 8, 6, [1, 2, 3, 5])],
        10: [8: Composite(10, 8, 4, [1, 2, 3, 5])]
    ]

    // Active factors of the elementary factorials in Box and Behnken (1960), Table 4.
    private static let boxGroups: [Int: [[String]]] = [
        3: [["AB", "AC", "BC"]],
        4: [["AB", "CD"], ["AD", "BC"], ["AC", "BD"]],
        5: [["AB", "CD", "BE", "AC", "DE"], ["BC", "AD", "CE", "AE", "BD"]],
        6: [["ABD", "BCE", "CDF", "ADE", "BEF", "ACF"]],
        7: [["DEF", "AFG", "BEG", "ABD", "CDG", "ACE", "BCF"]],
        9: [["ADG", "BEH", "CFJ"], ["ABC", "DEF", "GHJ"], ["AEJ", "CDH", "BFG"],
            ["AFH", "BDJ", "CEG"], ["ADG", "BEH", "CFJ"]],
        10: [["BFGK", "ABEK", "BCGH", "BDFJ", "AHJK", "CDEK", "ADGH", "CEGJ", "ACFJ", "DEFH"]]
    ]

    static func axialCenterCount(factors: Int, corners: Int) -> Int {
        let profiles = composite[factors] ?? [:]
        if let fraction = profiles.keys.sorted().first(where: { (1 << factors) / $0 == corners }) {
            return profiles[fraction]?.axialCenters ?? 0
        }
        return profiles[profiles.keys.min() ?? 1]?.axialCenters ?? 0
    }

    public static func fractions(for count: Int) -> [Int] {
        (composite[count]?.keys).map { $0.sorted() } ?? []
    }

    public static func blockChoices(kind: ResponseSurfaceAnalysis.Kind, count: Int, fraction: Int? = nil) -> [Int] {
        if kind == .definitiveScreening { return [] }
        if kind == .centralComposite {
            return composite[count]?[fraction ?? fractions(for: count).first ?? 1]?.blocks ?? []
        }
        switch count {
        case 3: return [1]
        case 4: return [1, 3]
        case 5, 6, 7, 10: return [1, 2]
        case 9: return [1, 5, 10]
        default: return []
        }
    }

    public static func make(_ options: Options, cancellation: () throws -> Void = {}) throws -> Plan {
        try cancellation()
        if options.kind == .definitiveScreening {
            return try DefinitiveScreeningDesign.make(options, cancellation: cancellation)
        }
        let count = options.factors.count
        let blockCount = options.blocks
        let serviceNames = ["StdOrder", "RunOrder", "PtType", "Blocks"]
        let names = (options.factors.map(\.name) + options.categorical.map(\.name))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let invalid = SigmaError.invalid("Проверьте число факторов, блоков, повторов и уровни плана поверхности отклика.")
        guard blockChoices(kind: options.kind, count: count, fraction: options.fraction).contains(blockCount),
              names.count <= 15, !names.contains(""),
              Set((names + serviceNames).map { $0.lowercased() }).count == names.count + 4,
              (1...50).contains(options.replicates),
              [options.centerPoints, options.axialCenterPoints].compactMap({ $0 }).allSatisfy({ (0...50).contains($0) }) else { throw invalid }
        let center = Point(levels: Array(repeating: 0, count: count), type: 0)
        var blocks: [[Point]]
        var alpha: Double?
        switch options.kind {
        case .definitiveScreening:
            throw invalid
        case .boxBehnken:
            guard options.fraction == nil, options.alpha == nil, options.axialCenterPoints == nil, !options.inscribed else { throw invalid }
            let centers = options.centerPoints ?? (count <= 4 ? 3 : count < 9 ? 6 : 10)
            blocks = boxPoints(count: count, blocks: blockCount)
            for index in blocks.indices {
                blocks[index] += Array(repeating: center, count: centers / blockCount + (index < centers % blockCount ? 1 : 0))
            }
        case .centralComposite:
            let fraction = options.fraction ?? fractions(for: count)[0]
            guard let profile = composite[count]?[fraction],
                  blockCount > 1 || (options.axialCenterPoints ?? 0) == 0 else { throw invalid }
            let corners = (1 << count) / fraction
            let cubeCenters = options.centerPoints ?? (blockCount == 1 ? profile.centers : profile.blockedCenters)
            let axialCenters = blockCount == 1 ? 0 : options.axialCenterPoints ?? profile.axialCenters
            let distance = options.alpha ?? (blockCount == 1 ? pow(Double(corners), 0.25)
                : sqrt(Double(corners) * Double(2 * count + profile.axialCenters) / (2 * Double(corners + profile.blockedCenters))))
            guard distance.isFinite, distance > 0 else { throw invalid }
            alpha = distance
            var axial: [Point] = []
            for factor in 0..<count {
                for sign in [-distance, distance] {
                    var levels = center.levels
                    levels[factor] = sign
                    axial.append(Point(levels: levels, type: -1))
                }
            }
            let cubeBlocks = max(1, blockCount - 1)
            let template = TwoLevelFactorial.letters.prefix(count).map { TwoLevelFactorial.Factor($0) }
            var cube = TwoLevelFactorial.Options(factors: template, runs: corners)
            cube.blockCount = cubeBlocks
            let factorial = try TwoLevelFactorial.make(cube, cancellation: cancellation)
            blocks = Array(repeating: [], count: cubeBlocks)
            for row in 0..<corners {
                let block = Int(factorial.columns[3].values[row].number ?? 1) - 1
                let levels = factorial.columns.dropFirst(4).map { $0.values[row].number ?? 0 }
                blocks[block].append(Point(levels: levels, type: 1))
            }
            if blockCount == 1 {
                blocks[0] += axial
            } else {
                blocks.append(axial + Array(repeating: center, count: axialCenters))
            }
            for index in 0..<cubeBlocks {
                blocks[index] += Array(repeating: center, count: cubeCenters / cubeBlocks + (index < cubeCenters % cubeBlocks ? 1 : 0))
            }
        }

        let ranges = try options.factors.map { factor -> (low: Double, high: Double, mid: Double, span: Double) in
            guard let low = factor.low.number, let high = factor.high.number, low.isFinite, high.isFinite, low < high else { throw invalid }
            let mid = low / 2 + high / 2
            let originalSpan = high / 2 - low / 2
            let span = options.inscribed ? originalSpan / (alpha ?? 1) : originalSpan
            guard span.isFinite, span > 0, (mid - span) < (mid + span) else { throw invalid }
            return options.inscribed ? (mid - span, mid + span, mid, span) : (low, high, mid, span)
        }
        let numberOfColumns = names.count + 4
        let coreRuns = blocks.reduce(0) { $0 + $1.count }
        let capacity = WorkbookReading.maxCells / (numberOfColumns * options.replicates * coreRuns)
        var combinations: [[Cell]] = [[]]
        for factor in options.categorical {
            let levels = factor.levels
            let numeric = levels.first?.number != nil
            guard (2...100).contains(levels.count), Set(levels).count == levels.count,
                  levels.allSatisfy({ cell in
                      if case .text(let value) = cell { return !numeric && !value.isEmpty }
                      return numeric && cell.number?.isFinite == true
                  }) else { throw invalid }
            guard combinations.count <= capacity / levels.count else { throw Statistics.rangeError }
            combinations = combinations.flatMap { choice in levels.map { choice + [$0] } }
        }
        let baseRuns = coreRuns * combinations.count
        let totalBlocks = blockCount * (options.blockOnReplicates ? options.replicates : 1)
        var standard: [(point: Point, combination: Int, block: Int)] = []
        var byBlock = Array(repeating: [Int](), count: totalBlocks)
        let repeatsInBlock = options.blockOnReplicates ? 1 : options.replicates
        for block in byBlock.indices {
            let points = blocks[block % blockCount]
            for _ in 0..<repeatsInBlock {
                for combination in combinations.indices {
                    try cancellation()
                    for point in points {
                        byBlock[block].append(standard.count)
                        standard.append((point, combination, block))
                    }
                }
            }
        }
        var order = Array(standard.indices)
        if options.randomize {
            let seed = options.seed.map { Double($0.magnitude) } ?? 0
            var random = GageWorksheet.RandomKeys(base: seed == 0 ? Double(Int.random(in: 1...1_000_000_000)) : seed)
            let orderOfBlocks = totalBlocks == 1 ? [0] : try random.permutation(totalBlocks, cancellation: cancellation)
            var randomized: [Int] = []
            for block in orderOfBlocks {
                let rows = byBlock[block]
                let permutation = try random.permutation(rows.count, cancellation: cancellation)
                var sorted = rows
                for (index, run) in permutation.enumerated() { sorted[run] = rows[index] }
                randomized += sorted
            }
            order = randomized
        }

        var values = Array(repeating: [Cell](), count: numberOfColumns)
        for (index, standardIndex) in order.enumerated() {
            if index.isMultiple(of: 512) { try cancellation() }
            let row = standard[standardIndex]
            values[0].append(.number(Double(standardIndex + 1)))
            values[1].append(.number(Double(index + 1)))
            let code = row.point.type
            values[2].append(.number(Double(code)))
            values[3].append(.number(Double(row.block + 1)))
            for (factor, coordinate) in row.point.levels.enumerated() {
                let range = ranges[factor]
                let value: Double
                switch coordinate {
                case -1: value = range.low
                case 1: value = range.high
                default: value = range.mid.addingProduct(coordinate, range.span)
                }
                guard value.isFinite else { throw Statistics.rangeError }
                values[factor + 4].append(.number(value))
            }
            for (index, value) in combinations[row.combination].enumerated() { values[index + count + 4].append(value) }
        }
        let columns = (serviceNames + names).enumerated().map { index, name in
            var column = Column(id: "C\(index + 1)", name: name,
                                kind: values[index][0].number == nil ? .text : .numeric, values: values[index])
            if index >= count + 4 { column.levelOrder = options.categorical[index - count - 4].levels }
            return column
        }
        var levels = Dictionary(uniqueKeysWithValues: ranges.enumerated().map { index, range in
            (columns[index + 4].id, [Cell.number(range.low), Cell.number(range.high)])
        })
        for column in columns.dropFirst(count + 4) { levels[column.id] = column.levelOrder }
        let roles = FactorialAnalysis.Layout(factors: columns.dropFirst(4).map(\.id), block: "C4", center: "C3",
                                             runOrder: "C2", coded: false, levels: levels, standardOrder: "C1")
        let layout = ResponseSurfaceAnalysis.Layout(kind: options.kind, alpha: alpha, columns: roles,
                                                    categorical: Set(columns.dropFirst(count + 4).map(\.id)))
        return Plan(columns: columns, layout: layout, baseRuns: baseRuns, blockCount: totalBlocks, replicates: options.replicates)
    }

    private static func boxPoints(count: Int, blocks: Int) -> [[Point]] {
        let groups = boxGroups[count] ?? []
        var rows = Array(repeating: [Point](), count: blocks)
        let split = blocks > groups.count
        for (group, words) in groups.enumerated() {
            for word in words {
                let active = word.compactMap { letter in TwoLevelFactorial.letters.firstIndex(of: String(letter)) }
                for signs in 0..<(1 << active.count) {
                    var levels = Array(repeating: 0.0, count: count)
                    for (bit, factor) in active.enumerated() { levels[factor] = signs & (1 << bit) == 0 ? -1 : 1 }
                    // Splitting by the product of the signs preserves all main effects and two-factor interactions.
                    let block = split ? group * 2 + signs.nonzeroBitCount % 2 : group % blocks
                    rows[block].append(Point(levels: levels, type: active.count))
                }
            }
        }
        return rows
    }
}
