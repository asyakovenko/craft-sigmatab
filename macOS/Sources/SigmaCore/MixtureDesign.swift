import Foundation

public enum MixtureDesign {
    public static let title = "Создать план смеси"

    public enum Kind: Int, CaseIterable, Codable, Sendable {
        case centroid = 5, lattice = 6, extremeVertices = 8

        public var title: String {
            switch self {
            case .centroid: "Симплекс-центроидный"
            case .lattice: "Симплекс-решётчатый"
            case .extremeVertices: "Крайние вершины"
            }
        }
    }

    public enum Unit: String, CaseIterable, Codable, Sendable {
        case amount, proportion, pseudo
    }

    public struct Component: Sendable {
        public let name: String
        public let lower: Double
        public let upper: Double

        public init(_ name: String, lower: Double = 0, upper: Double = 1) {
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.lower = lower
            self.upper = upper
        }
    }

    public struct Constraint: Codable, Equatable, Sendable {
        public let lower: Double?
        public let coefficients: [Double]
        public let upper: Double?

        public init(lower: Double? = nil, coefficients: [Double], upper: Double? = nil) {
            self.lower = lower
            self.coefficients = coefficients
            self.upper = upper
        }
    }

    public struct ParameterColumns: Codable, Equatable, Sendable {
        public let totals: String
        public let lower: String
        public let upper: String
        public let linear: [String]
        public var ids: [String] { [totals, lower, upper] + linear }
    }

    public struct Layout: Codable, Equatable, Sendable {
        public let kind: Kind
        public let degree: Int
        public let components: [String]
        public let lower: [Double]
        public let upper: [Double]
        public let total: [Double]
        public internal(set) var unit: Unit
        public let constraints: [Constraint]
        public let process: [String]
        public internal(set) var processLevels: [[Cell]]
        public internal(set) var processCoded: Bool? = nil
        public let amount: String?
        public let standardOrder: String
        public let runOrder: String
        public let pointType: String
        public let block: String
        public internal(set) var parameterColumns: ParameterColumns? = nil

        var columnIDs: [String] {
            [standardOrder, runOrder, pointType, block] + components + process + [amount].compactMap { $0 }
        }
    }

    public struct Options: Sendable {
        public let kind: Kind
        public let components: [Component]
        public var degree = 2
        public var totals = [1.0]
        public var unit: Unit = .amount
        public var center = false
        public var axial = false
        public var replicates = 1
        public var pointReplicates: [Int: Int] = [:]
        public var constraints: [Constraint] = []
        public var process: [TwoLevelFactorial.Factor] = []
        public var processDenominator = 1
        public var processFraction: Int?
        public var randomize = false
        public var seed: UInt64?

        public init(kind: Kind, components: [Component]) {
            self.kind = kind
            self.components = components
        }
    }

    public struct Plan: Sendable {
        public let columns: [Column]
        public let layout: Layout

        public func store(in workbook: inout Workbook, worksheetID: Int, cancellation: () throws -> Void = {}) throws -> Int {
            try workbook.storeFactorialPlan(columns, mixture: layout, title: MixtureDesign.title,
                                            sourceID: worksheetID, cancellation: cancellation)
        }

        public func report(in sheet: Worksheet, brief: Int = 2, stored: Bool = false) -> AnalysisRun {
            let matrix = FactorialDesignReport(generators: [], blockGenerators: [], definingRelation: [],
                                               aliases: [], showMatrix: brief >= 3,
                                               matrix: brief >= 3 && !stored ? columns : nil)
            return AnalysisRun(title: layout.kind.title + " план смеси", worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: Array(columns.dropFirst(4).map(\.name)),
                               metrics: [.init("Компоненты", Double(layout.components.count)),
                                         .init("Процессные переменные", Double(layout.process.count)),
                                         .init("Всего опытов", Double(columns[0].dataRowCount))],
                               twoLevelFactorial: matrix)
        }
    }

    private struct Point {
        let values: [Double]
        let type: Int
    }

    private struct Halfspace {
        let coefficients: [Double]
        let bound: Double

        func distance(_ point: [Double]) -> Double {
            zip(coefficients, point).reduce(-bound) { $0 + $1.0 * $1.1 }
        }
    }

    private static let tolerance = 1e-10
    private static let orderNames = ["StdOrder", "RunOrder", "PtType", "Blocks"]
    private static let invalid = SigmaError.invalid("Проверьте компоненты, суммы и ограничения плана смеси.")

    public static func make(_ options: Options, cancellation: () throws -> Void = {}) throws -> Plan {
        let q = options.components.count
        let degree = options.kind == .centroid ? q : options.degree
        let minBounds = options.components.map(\.lower)
        let maxBounds = options.components.map(\.upper)
        let minTotal = minBounds.reduce(0, +)
        let names = orderNames + options.components.map(\.name) + options.process.map(\.name)
            + (options.totals.count > 1 ? ["Amount"] : [])
        let latticeMax = [20, 20, 17, 11, 8, 7, 6, 5, 5, 5]
        guard (2...20).contains(q), (1...10).contains(degree),
              options.kind != .centroid || q <= 7,
              options.kind != .lattice || q <= latticeMax[degree - 1],
              options.kind != .extremeVertices || (q <= 10 && degree <= q),
              (1...5).contains(options.totals.count), Set(options.totals).count == options.totals.count,
              options.totals.allSatisfy({ $0.isFinite && $0 > minTotal }),
              zip(minBounds, maxBounds).allSatisfy({ $0.isFinite && $1.isFinite && $0 >= 0 && $0 <= $1 }),
              names.allSatisfy({ !$0.isEmpty }), Set(names.map { $0.lowercased() }).count == names.count,
              (1...50).contains(options.replicates),
              options.pointReplicates.allSatisfy({ (-1...q).contains($0.key) && (0...50).contains($0.value) }),
              options.constraints.count <= 10, options.kind == .extremeVertices || options.constraints.isEmpty,
              options.constraints.allSatisfy({ constraint in
                  constraint.coefficients.count == q && constraint.coefficients.allSatisfy(\.isFinite)
                      && (constraint.lower != nil || constraint.upper != nil)
                      && (constraint.lower?.isFinite ?? true) && (constraint.upper?.isFinite ?? true)
                      && (constraint.lower ?? -.infinity) <= (constraint.upper ?? .infinity)
              }) else { throw invalid }
        let process = try processRows(options, cancellation: cancellation)
        let maxRows = min(100_000, WorkbookReading.maxCells / names.count)
        var settings: [[Cell]] = []
        for total in options.totals {
            try cancellation()
            let room = total - minTotal
            let lower = minBounds.map { $0 / total }
            let upper = maxBounds.map { $0 / total }
            let available = room / total
            let points: [Point]
            let vertices: [[Double]]
            if options.kind == .extremeVertices {
                (vertices, points) = try extreme(lower: lower, upper: upper, constraints: options.constraints,
                                                 total: total, degree: degree, cancellation: cancellation)
            } else {
                guard zip(lower, upper).allSatisfy({ $0 + available <= $1 + tolerance }) else { throw invalid }
                vertices = (0..<q).map { index in lower.indices.map { lower[$0] + ($0 == index ? available : 0) } }
                let coded = options.kind == .centroid ? centroid(q) : lattice(q, degree: degree)
                points = coded.map { point in
                    let type = point.allSatisfy { abs($0 - 1 / Double(q)) <= tolerance }
                        ? 0 : point.filter { $0 > 0 }.count
                    return Point(values: zip(point, lower).map { $0 * available + $1 }, type: type)
                }
            }
            let center = mean(vertices)
            var augmented = points
            if options.center || (options.kind == .extremeVertices && degree == q) { append(Point(values: center, type: 0), to: &augmented) }
            if options.axial {
                for vertex in vertices {
                    append(Point(values: zip(vertex, center).map { ($0 + $1) / 2 }, type: -1), to: &augmented)
                }
            }
            for processLevels in process {
                for point in augmented {
                    let repeats = options.pointReplicates[point.type] ?? options.replicates
                    guard settings.count + repeats <= maxRows else { throw Statistics.rangeError }
                    let components: [Double]
                    switch options.unit {
                    case .amount: components = point.values.map { $0 * total }
                    case .proportion: components = point.values
                    case .pseudo: components = zip(point.values, lower).map { max(0, ($0 - $1) / available) }
                    }
                    let amount: [Cell] = options.totals.count > 1 ? [.number(total)] : []
                    let row: [Cell] = [.number(Double(point.type)), .number(1)]
                        + components.map(Cell.number) + processLevels + amount
                    settings.append(contentsOf: repeatElement(row, count: repeats))
                }
            }
        }
        guard !settings.isEmpty else { throw invalid }
        let order: [Int]
        if options.randomize {
            var random = GageWorksheet.RandomKeys(base: Double(options.seed ?? UInt64.random(in: 1...1_000_000_000)))
            order = try random.permutation(settings.count, cancellation: cancellation)
        } else {
            order = Array(settings.indices)
        }
        let columns = names.enumerated().map { index, name in
            let values: [Cell] = order.enumerated().map { run, standard in
                switch index {
                case 0: .number(Double(standard + 1))
                case 1: .number(Double(run + 1))
                default: settings[standard][index - 2]
                }
            }
            return Column(id: "C\(index + 1)", name: name, kind: values[0].number == nil ? .text : .numeric, values: values)
        }
        let ids = columns.map(\.id)
        let layout = Layout(kind: options.kind, degree: degree, components: Array(ids[4..<(4 + q)]),
                            lower: minBounds, upper: maxBounds, total: options.totals, unit: options.unit,
                            constraints: options.constraints, process: Array(ids.dropFirst(4 + q).prefix(options.process.count)),
                            processLevels: options.process.map { [$0.low, $0.high] },
                            amount: options.totals.count > 1 ? ids.last : nil,
                            standardOrder: ids[0], runOrder: ids[1], pointType: ids[2], block: ids[3])
        return Plan(columns: columns, layout: layout)
    }

    private static func processRows(_ options: Options, cancellation: () throws -> Void) throws -> [[Cell]] {
        let count = options.process.count
        let denominator = options.processDenominator
        guard (0...7).contains(count), [1, 2, 4, 8, 16].contains(denominator) else { throw invalid }
        if count == 0 {
            guard denominator == 1, options.processFraction == nil else { throw invalid }
            return [[]]
        }
        if count == 1 {
            let factor = options.process[0]
            let levels = [factor.low, factor.high]
            guard denominator == 1, options.processFraction == nil,
                  MinitabFactorialDesignFormat.valid(levels, isText: factor.low.number == nil),
                  factor.low.number.map({ $0 < (factor.high.number ?? -.infinity) }) ?? true else { throw invalid }
            return levels.map { [$0] }
        }
        var process = TwoLevelFactorial.Options(factors: options.process, runs: (1 << count) / denominator)
        process.fraction = options.processFraction
        let design = try TwoLevelFactorial.make(process, cancellation: cancellation)
        return design.columns[0].values.indices.map { row in design.columns.dropFirst(4).map { $0.values[row] } }
    }

    private static func centroid(_ count: Int) -> [[Double]] {
        let masks = (1..<(1 << count)).sorted { left, right in
            let a = left.nonzeroBitCount, b = right.nonzeroBitCount
            return a == b ? left < right : a < b
        }
        return masks.map { mask in
            let proportion = 1.0 / Double(mask.nonzeroBitCount)
            return (0..<count).map { index in (mask & (1 << index)) == 0 ? 0.0 : proportion }
        }
    }

    private static func lattice(_ count: Int, degree: Int) -> [[Double]] {
        func compositions(_ remaining: Int, _ coordinates: Int) -> [[Int]] {
            guard coordinates > 1 else { return [[remaining]] }
            return stride(from: remaining, through: 0, by: -1).flatMap { value in
                compositions(remaining - value, coordinates - 1).map { [value] + $0 }
            }
        }
        return compositions(degree, count).sorted { a, b in
            let aType = a.filter { $0 > 0 }.count, bType = b.filter { $0 > 0 }.count
            return aType == bType ? b.lexicographicallyPrecedes(a) : aType < bType
        }.map { $0.map { Double($0) / Double(degree) } }
    }

    static func vertices(lower: [Double], upper: [Double], constraints: [Constraint],
                         cancellation: () throws -> Void) throws -> [[Double]] {
        try extreme(lower: lower, upper: upper, constraints: constraints, total: 1, degree: 1,
                    cancellation: cancellation).0
    }

    static func centroidOfVertices(lower: [Double], upper: [Double], constraints: [Constraint],
                                   cancellation: () throws -> Void) throws -> [Double] {
        try mean(vertices(lower: lower, upper: upper, constraints: constraints, cancellation: cancellation))
    }

    private static func extreme(lower: [Double], upper: [Double], constraints: [Constraint], total: Double,
                                degree: Int, cancellation: () throws -> Void) throws -> ([[Double]], [Point]) {
        let extra = 1 - lower.reduce(0, +)
        var vertices = lower.indices.map { index in lower.indices.map { lower[$0] + ($0 == index ? extra : 0) } }
        let basis = lower.indices.map { index in lower.indices.map { $0 == index ? 1.0 : 0.0 } }
        var facets = zip(basis, lower).map { Halfspace(coefficients: $0.map { -$0 }, bound: -$1) }
        var cuts = zip(basis, upper).map { Halfspace(coefficients: $0, bound: $1) }
        for constraint in constraints {
            let scale = constraint.coefficients.map(abs).max() ?? 0
            if scale == 0 {
                guard (constraint.lower ?? 0) <= 0, (constraint.upper ?? 0) >= 0 else { throw invalid }
                continue
            }
            let terms = constraint.coefficients.map { $0 / scale }
            if let high = constraint.upper { cuts.append(Halfspace(coefficients: terms, bound: high / total / scale)) }
            if let low = constraint.lower { cuts.append(Halfspace(coefficients: terms.map { -$0 }, bound: -low / total / scale)) }
        }
        for cut in cuts {
            try cancellation()
            let distances = vertices.map(cut.distance)
            let inside = vertices.indices.filter { distances[$0] <= tolerance }
            let outside = vertices.indices.filter { distances[$0] > tolerance }
            guard !inside.isEmpty else { throw invalid }
            if !outside.isEmpty {
                let active: [Set<Int>] = vertices.map { vertex in
                    Set(facets.indices.filter { abs(facets[$0].distance(vertex)) <= tolerance })
                }
                var clipped = inside.map { vertices[$0] }
                for a in inside where distances[a] < -tolerance {
                    try cancellation()
                    for b in outside {
                        // An edge is the smallest shared face with exactly these two vertices.
                        let shared = active[a].intersection(active[b])
                        guard !vertices.indices.contains(where: {
                            $0 != a && $0 != b && shared.isSubset(of: active[$0])
                        }) else { continue }
                        let weight = -distances[a] / (distances[b] - distances[a])
                        let intersection = zip(vertices[a], vertices[b]).map { $0 + weight * ($1 - $0) }
                        if !clipped.contains(where: { equal($0, intersection) }) { clipped.append(intersection) }
                    }
                }
                vertices = clipped
                guard vertices.count <= 100_000 else { throw Statistics.rangeError }
            }
            facets.append(cut)
        }
        vertices.sort { b, a in a.lexicographicallyPrecedes(b) }
        var points = vertices.map { Point(values: $0, type: 1) }
        if degree > 1 {
            let entire = Set(vertices.indices)
            let incidence = facets.map { facet in Set(vertices.indices.filter { abs(facet.distance(vertices[$0])) <= tolerance }) }
            var seen: Set<Set<Int>> = [entire]
            var faces = [entire]
            var index = 0
            while index < faces.count {
                try cancellation()
                let current = faces[index]
                index += 1
                for facet in incidence {
                    let face = current.intersection(facet)
                    if face.count > 1, seen.insert(face).inserted {
                        faces.append(face)
                        let ordered = face.sorted().map { vertices[$0] }
                        let rank = dimension(ordered)
                        if rank < degree { append(Point(values: mean(ordered), type: rank + 1), to: &points) }
                    }
                }
                guard faces.count <= 100_000 else { throw Statistics.rangeError }
            }
            points.sort {
                $0.type == $1.type ? $1.values.lexicographicallyPrecedes($0.values) : $0.type < $1.type
            }
        }
        return (vertices, points)
    }

    private static func dimension(_ points: [[Double]]) -> Int {
        var rows: [[Double]] = points.dropFirst().map { point in zip(point, points[0]).map(-) }
        var rank = 0
        for col in points[0].indices {
            guard let pivot = (rank..<rows.count).max(by: { abs(rows[$0][col]) < abs(rows[$1][col]) }),
                  abs(rows[pivot][col]) > tolerance else { continue }
            rows.swapAt(pivot, rank)
            for row in (rank + 1)..<rows.count {
                let ratio = rows[row][col] / rows[rank][col]
                for next in col..<points[0].count { rows[row][next] -= ratio * rows[rank][next] }
            }
            rank += 1
        }
        return rank
    }

    private static func mean(_ points: [[Double]]) -> [Double] {
        points[0].indices.map { index in points.reduce(0) { $0 + $1[index] } / Double(points.count) }
    }

    private static func equal(_ one: [Double], _ another: [Double]) -> Bool {
        zip(one, another).allSatisfy { abs($0 - $1) <= tolerance }
    }

    private static func append(_ point: Point, to list: inout [Point]) {
        if !list.contains(where: { equal($0.values, point.values) }) { list.append(point) }
    }
}
