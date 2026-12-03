import Foundation

public struct FactorialDesignReport: Codable, Equatable, Sendable {
    public let generators: [String]
    public let blockGenerators: [String]
    public let definingRelation: [String]
    public let aliases: [String]
    public let showMatrix: Bool
    public let matrix: [Column]?
    public var levelCounts: [Int]? = nil
    public var wholePlotGenerators: [String]? = nil
    public var wholePlotAliases: [String]? = nil

    func validate() throws {
        if let levelCounts {
            guard (2...15).contains(levelCounts.count), levelCounts.allSatisfy({ (2...100).contains($0) }),
                  matrix == nil || matrix?.count == levelCounts.count + 4 else {
                throw SigmaError.invalid("Повреждены уровни факторного плана.")
            }
        }
        guard let matrix else { return }
        guard showMatrix, (6...51).contains(matrix.count), let count = matrix.first?.values.count,
              count > 0, count <= WorkbookReading.maxCells / matrix.count,
              matrix.allSatisfy({ column in column.values.count == count && column.values.allSatisfy { cell in
                  switch cell {
                  case .number(let number): column.kind == .numeric && number.isFinite
                  case .text: column.kind == .text
                  case .missing: false
                  }
              } }) else { throw SigmaError.invalid("Повреждена матрица факторного плана.") }
    }
}

public enum GeneralFactorialDesign {
    public static let title = "Общий полный факторный план"

    public struct Factor: Sendable {
        public let name: String
        public let levels: [Cell]

        public init(_ name: String, levels: [Cell]) {
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.levels = levels
        }
    }

    public struct Options: Sendable {
        public let factors: [Factor]
        public var replicates = 1
        public var blockOnReplicates = false
        public var randomize = false
        public var seed: Int?

        public init(factors: [Factor]) { self.factors = factors }
    }

    public struct Plan: Sendable {
        public let columns: [Column]
        public let baseRuns: Int
        public let replicates: Int
        public let blockCount: Int
        public let levelCounts: [Int]

        public func store(in workbook: inout Workbook, worksheetID: Int, cancellation: () throws -> Void = {}) throws -> Int {
            let factors = columns.dropFirst(4)
            let layout = FactorialAnalysis.Layout(factors: factors.map(\.id), block: "C4", center: "C3",
                                                  runOrder: "C2", coded: false,
                                                  levels: Dictionary(uniqueKeysWithValues: factors.map { ($0.id, $0.levelOrder ?? []) }),
                                                  isGeneralFull: true, standardOrder: "C1")
            return try workbook.storeFactorialPlan(columns, layout: layout, title: GeneralFactorialDesign.title,
                                                   sourceID: worksheetID, cancellation: cancellation)
        }

        public func report(in sheet: Worksheet, brief: Int = 2, stored: Bool = false) -> AnalysisRun {
            let report = FactorialDesignReport(generators: [], blockGenerators: [], definingRelation: [], aliases: [],
                                               showMatrix: brief == 3, matrix: brief == 3 && !stored ? columns : nil,
                                               levelCounts: levelCounts)
            return AnalysisRun(title: GeneralFactorialDesign.title, worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: columns.dropFirst(4).map(\.name),
                               metrics: [AnalysisMetric("Факторы", Double(levelCounts.count)),
                                         AnalysisMetric("Опыты базового плана", Double(baseRuns)),
                                         AnalysisMetric("Всего опытов", Double(baseRuns * replicates)),
                                         AnalysisMetric("Повторы", Double(replicates)),
                                         AnalysisMetric("Блоки", Double(blockCount))],
                               generalFactorialDesign: report)
        }
    }

    public static func make(_ options: Options, cancellation: () throws -> Void = {}) throws -> Plan {
        try cancellation()
        let factors = options.factors
        let serviceNames = ["StdOrder", "RunOrder", "PtType", "Blocks"]
        let names = factors.map { $0.name.lowercased() }
        guard (2...15).contains(factors.count), (1...50).contains(options.replicates),
              !names.contains(""), Set(names + serviceNames.map { $0.lowercased() }).count == factors.count + 4 else {
            throw SigmaError.invalid("Укажите от 2 до 15 факторов с уникальными именами и от 1 до 50 повторов.")
        }
        let maxBase = min(100_000, WorkbookReading.maxCells / ((factors.count + 4) * options.replicates))
        var baseRuns = 1
        for factor in factors {
            let levels = factor.levels
            let numeric = levels.first?.number != nil
            guard (2...100).contains(levels.count), levels.allSatisfy({ value in
                if case .text(let text) = value { return !numeric && !text.isEmpty }
                return numeric && value.number?.isFinite == true
            }), Set(levels).count == levels.count else {
                throw SigmaError.invalid("Укажите от 2 до 100 различных уровней одного типа для «\(factor.name)».")
            }
            guard levels.count <= maxBase / baseRuns else { throw Statistics.rangeError }
            baseRuns *= levels.count
        }
        let total = baseRuns * options.replicates
        let blockCount = options.blockOnReplicates ? options.replicates : 1
        let rowsPerBlock = total / blockCount
        let indices: [Int]
        if options.randomize {
            let base = options.seed.map { Double($0.magnitude) } ?? 0
            var random = GageWorksheet.RandomKeys(base: base == 0 ? Double(Int.random(in: 1...1_000_000_000)) : base)
            let blocks = try random.permutation(blockCount, cancellation: cancellation)
            indices = try blocks.flatMap { block -> [Int] in
                var sorted = Array(repeating: 0, count: rowsPerBlock)
                let permutation = try random.permutation(rowsPerBlock, cancellation: cancellation)
                // Ranks assign run numbers to standard rows within each block.
                for (standardOffset, runOffset) in permutation.enumerated() {
                    sorted[runOffset] = block * rowsPerBlock + standardOffset
                }
                return sorted
            }
        } else {
            indices = Array(0..<total)
        }
        let metadata: [[Cell]] = [indices.map { .number(Double($0 + 1)) },
                                  (1...total).map { .number(Double($0)) },
                                  Array(repeating: .number(1), count: total),
                                  indices.map { .number(Double($0 / rowsPerBlock + 1)) }]
        var columns = zip(serviceNames, metadata).enumerated().map { index, pair in
            Column(id: "C\(index + 1)", name: pair.0, kind: .numeric, values: pair.1)
        }
        var stride = baseRuns
        for (index, factor) in factors.enumerated() {
            let levels = factor.levels
            stride /= levels.count
            let values = try indices.enumerated().map { row, standard -> Cell in
                if row.isMultiple(of: 4096) { try cancellation() }
                return levels[standard / stride % levels.count]
            }
            var column = Column(id: "C\(index + 5)", name: factor.name, kind: levels[0].number == nil ? .text : .numeric,
                                values: values)
            column.levelOrder = levels
            columns.append(column)
        }
        return Plan(columns: columns, baseRuns: baseRuns, replicates: options.replicates, blockCount: blockCount,
                    levelCounts: factors.map { $0.levels.count })
    }
}

extension Workbook {
    mutating func storeFactorialPlan(_ columns: [Column], layout: FactorialAnalysis.Layout? = nil,
                                     surface: ResponseSurfaceAnalysis.Layout? = nil, mixture: MixtureDesign.Layout? = nil,
                                     taguchi: TaguchiDesign.Layout? = nil, title: String, sourceID: Int,
                                     cancellation: () throws -> Void) throws -> Int {
        try cancellation()
        if sheets.count == 1, var sheet = sheets.first, sheet.id == sourceID,
           sheet.formulas?.isEmpty ?? true, sheet.columns.allSatisfy({ $0.dataRowCount == 0 }) {
            sheet.columns = columns
            sheet.rowCount = columns.first?.values.count ?? 0
            sheet.factorialLayout = layout
            sheet.responseSurfacePlan = surface
            sheet.mixturePlan = mixture
            sheet.taguchiPlan = taguchi
            try replaceSheet(sheet, cancellation: cancellation)
            return sheet.id
        }
        let existing = Set(sheets.map(\.name))
        var name = title, suffix = 2
        while existing.contains(name) {
            name = "\(title) (\(suffix))"
            suffix += 1
        }
        return try addSheet(name: name, columns: columns, factorialLayout: layout, responseSurfacePlan: surface,
                            mixturePlan: mixture, taguchiPlan: taguchi)
    }
}
