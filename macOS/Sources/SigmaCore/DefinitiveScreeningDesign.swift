import Foundation

public enum DefinitiveScreeningDesign {
    public static let title = "Определяющий отсеивающий план"
    public static let factorNames: [String] = {
        let letters = "ABCDEFGHJKLMNOPQRSTUVWXYZ".map(String.init)
        return letters + letters.prefix(23).map { $0.lowercased() + $0.lowercased() }
    }()

    static func matrixOrder(for factors: Int) -> Int? {
        negativeEntries.keys.sorted().first { $0 >= max(6, factors) }
    }

    static func make(_ options: ResponseSurfaceDesign.Options,
                     cancellation: () throws -> Void) throws -> ResponseSurfaceDesign.Plan {
        let serviceNames = ["StdOrder", "RunOrder", "PtType", "Blocks"]
        let error = SigmaError.invalid("Укажите от 2 до 48 факторов и одинаковое число повторов в каждом блоке.")
        guard options.screeningCategoricalIndices.isSubset(of: Set(options.factors.indices)),
              options.categorical.allSatisfy({ $0.levels.count == 2 }) else { throw error }
        let factors = options.factors + options.categorical.map { TwoLevelFactorial.Factor($0.name, low: $0.levels[0], high: $0.levels[1]) }
        let categories = factors.indices.filter {
            options.screeningCategoricalIndices.contains($0) || $0 >= options.factors.count
                || factors[$0].low.number == nil || factors[$0].high.number == nil
        }
        let categorySet = Set(categories)
        let names = factors.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        let blocks = options.blockOnReplicates ? options.replicates : options.blocks
        guard (2...48).contains(factors.count), Set((names + serviceNames).map { $0.lowercased() }).count == names.count + 4,
              names.allSatisfy({ !$0.isEmpty }), options.fraction == nil,
              options.centerPoints == nil, options.axialCenterPoints == nil, options.alpha == nil, !options.inscribed,
              options.replicates > 0, blocks > 0, options.replicates.isMultiple(of: blocks),
              let matrixOrder = matrixOrder(for: factors.count),
              let matrix = negativeEntries[matrixOrder] else { throw error }

        let baseRuns = 2 * matrixOrder + (categories.isEmpty ? 1 : 2)
        let columnCount = 4 + factors.count
        guard options.replicates <= WorkbookReading.maxCells / columnCount / baseRuns else { throw Statistics.rangeError }
        let total = options.replicates * baseRuns
        let runsInBlock = total / blocks
        let settings = try factors.enumerated().map { index, factor -> [Cell] in
            if categorySet.contains(index) {
                let pair = [factor.low, factor.high]
                let isText = factor.low.number == nil
                guard MinitabFactorialDesignFormat.valid(pair, isText: isText) else { throw error }
                return [factor.low, .missing, factor.high]
            }
            guard let low = factor.low.number, let high = factor.high.number, low.isFinite, high.isFinite else { throw error }
            let middle = low / 2 + high / 2
            guard low < middle, middle < high else { throw error }
            return [.number(low), .number(middle), .number(high)]
        }
        let categoryMatrix = categories.map { row in
            categories.map { column in row == column ? 0 : (matrix[row] & (UInt64(1) << column) == 0 ? 1 : -1) }
        }
        let (diagonal, centerSigns) = try categoricalSigns(categoryMatrix, cancellation: cancellation)
        var diagonalByFactor = Array(repeating: 0, count: factors.count)
        var centerByFactor = diagonalByFactor
        for (index, factor) in categories.enumerated() {
            diagonalByFactor[factor] = diagonal[index]
            centerByFactor[factor] = centerSigns[index]
        }
        let continuousCount = factors.count - categories.count
        var order = Array(0..<total)
        if options.randomize {
            let base = options.seed.map { Double($0.magnitude) } ?? 0
            var random = GageWorksheet.RandomKeys(base: base == 0 ? Double(Int.random(in: 1...1_000_000_000)) : base)
            var randomized: [[Int]] = []
            for block in 0..<blocks {
                let original = Array((block * runsInBlock)..<((block + 1) * runsInBlock))
                let permutation = try random.permutation(runsInBlock, cancellation: cancellation)
                var sorted = original
                for (index, position) in permutation.enumerated() { sorted[position] = original[index] }
                randomized.append(sorted)
            }
            let blockOrder = blocks == 1 ? [0] : try random.permutation(blocks, cancellation: cancellation)
            order = blockOrder.flatMap { randomized[$0] }
        }

        var values = Array(repeating: [Cell](), count: columnCount)
        for (index, standard) in order.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let position = standard % baseRuns
            let pair = position / 2
            let fold = position.isMultiple(of: 2) ? 1 : -1
            let center = pair == matrixOrder
            let type: Int
            if center { type = continuousCount == 0 ? 1 : 0 }
            else if pair >= factors.count || categorySet.contains(pair) { type = 1 }
            else { type = continuousCount == 1 ? 0 : 2 }
            values[0].append(.number(Double(standard + 1)))
            values[1].append(.number(Double(index + 1)))
            values[2].append(.number(Double(type)))
            values[3].append(.number(Double(standard / runsInBlock + 1)))
            for factor in factors.indices {
                let coordinate: Int
                if center { coordinate = centerByFactor[factor] * fold }
                else if pair == factor { coordinate = diagonalByFactor[factor] * fold }
                else { coordinate = matrix[pair] & (UInt64(1) << factor) == 0 ? fold : -fold }
                values[factor + 4].append(settings[factor][coordinate + 1])
            }
        }

        let columns = (serviceNames + names).enumerated().map { index, name in
            let categorical = categorySet.contains(index - 4)
            let pair = categorical ? [factors[index - 4].low, factors[index - 4].high] : nil
            let isText = pair?.first?.number == nil && categorical
            var column = Column(id: "C\(index + 1)", name: name, kind: isText ? .text : .numeric, values: values[index])
            column.levelOrder = pair
            return column
        }
        let factorIDs = columns.dropFirst(4).map(\.id)
        let levels = Dictionary(uniqueKeysWithValues: zip(factorIDs, factors.map { [$0.low, $0.high] }))
        let roles = FactorialAnalysis.Layout(factors: factorIDs, block: "C4", center: "C3", runOrder: "C2",
                                             coded: false, levels: levels, standardOrder: "C1")
        let layout = ResponseSurfaceAnalysis.Layout(kind: .definitiveScreening, alpha: nil, columns: roles,
                                                    categorical: Set(categories.map { factorIDs[$0] }))
        return ResponseSurfaceDesign.Plan(columns: columns, layout: layout, baseRuns: baseRuns,
                                          blockCount: blocks, replicates: options.replicates)
    }

    private static func categoricalSigns(_ matrix: [[Int]], cancellation: () throws -> Void) throws -> ([Int], [Int]) {
        func assign(_ signs: [Int], at index: Int, value: Int) -> [Int]? {
            var signs = signs
            var pending = [(index, value)]
            while let (column, sign) = pending.popLast() {
                if signs[column] == sign { continue }
                guard signs[column] == 0 else { return nil }
                signs[column] = sign
                for other in matrix.indices where other != column && matrix[other][column] == sign {
                    pending.append((other, -matrix[column][other]))
                }
            }
            return signs
        }
        var diagonal = Array(repeating: 0, count: matrix.count)
        for index in matrix.indices where diagonal[index] == 0 {
            // Filling the diagonal and both pseudocenters with these signs limits each off-diagonal cross-product to ±2.
            guard let assigned = assign(diagonal, at: index, value: -1) ?? assign(diagonal, at: index, value: 1) else {
                return try optimizeCategoricalSigns(matrix, cancellation: cancellation)
            }
            diagonal = assigned
        }
        return (diagonal, diagonal)
    }

    private static func optimizeCategoricalSigns(_ matrix: [[Int]], cancellation: () throws -> Void) throws -> ([Int], [Int]) {
        var best = (score: Int.max, diagonal: [Int](), center: [Int]())
        for pivot in matrix.indices {
            try cancellation()
            var center = Array(repeating: 1, count: matrix.count)
            center[pivot] = -1
            var diagonal = matrix.indices.map { matrix[$0][pivot] + matrix[pivot][$0] == -2 ? -1 : 1 }
            while true {
                var change = Array(repeating: 0, count: matrix.count)
                for first in matrix.indices {
                    for second in (first + 1)..<matrix.count {
                        let orientation = center[first] * center[second]
                        let left = orientation * matrix[second][first] * diagonal[first]
                        let right = orientation * matrix[first][second] * diagonal[second]
                        if right == 1, first != pivot { change[first] -= left }
                        if left == 1, second != pivot { change[second] -= right }
                    }
                }
                guard let index = change.indices.min(by: { change[$0] < change[$1] }), change[index] < 0 else { break }
                diagonal[index] *= -1
            }
            // Minitab 22.6 ranks the optimized candidates by the cross-products with the second categorical factor.
            let score = matrix.indices.count { index in
                let product = matrix[1][index] * diagonal[index] + matrix[index][1] * diagonal[1]
                return product == 2 * center[index] * center[1]
            }
            if score < best.score { best = (score, diagonal, center) }
        }
        return (best.diagonal, best.center)
    }
}
