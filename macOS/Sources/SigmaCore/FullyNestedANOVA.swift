import Foundation

public enum FullyNestedANOVA {
    public struct Row: Codable, Equatable, Sendable {
        public let source: String
        public let df: Int
        public let sumSquares: Double
        public let f: Double?
        public let p: Double?
        public let varianceComponent: Double
        public let share: Double?
        public let expectedMeanSquare: [Double]

        public var meanSquare: Double { sumSquares / Double(df) }
        public var standardDeviation: Double? { varianceComponent >= 0 ? sqrt(varianceComponent) : nil }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let rows: [Row]
        public let observations: Int
        public let missing: Int
        public let balanced: Bool
        public let totalSS: Double
        public let totalVariance: Double
    }

    public static let maximumFactors = 9
    public static let maximumResponses = 50

    public static func analysis(response: Column, factors: [Column], sheet: Worksheet,
                                cancellation: () throws -> Void) throws -> AnalysisRun {
        let result = try fit(response: response, factors: factors, cancellation: cancellation)
        let metrics = [AnalysisMetric("Использовано наблюдений", Double(result.observations)),
                       AnalysisMetric("Пропущено наблюдений", Double(result.missing))]
        let hierarchy = factors.map(\.name).joined(separator: " → ")
        return AnalysisRun(title: "Полностью вложенная ANOVA", worksheet: sheet.name, worksheetID: sheet.id,
                           worksheetRevision: sheet.dataRevision, inputs: ["\(response.name) ~ \(hierarchy)"],
                           metrics: metrics, fullyNestedANOVA: result)
    }

    public static func fit(response: Column, factors: [Column], cancellation: () throws -> Void = {}) throws -> Result {
        guard response.kind == .numeric, (1...maximumFactors).contains(factors.count),
              Set(factors.map(\.id)).count == factors.count,
              factors.allSatisfy({ $0.id != response.id && $0.values.count == response.values.count }) else {
            throw SigmaError.invalid("Укажите числовой отклик и до \(maximumFactors) разных факторов той же длины.")
        }

        let depthCount = factors.count
        var levels = [[Group(parent: 0)]] + Array(repeating: [Group](), count: depthCount)
        var positions = Array(repeating: [GroupKey: Int](), count: depthCount)
        var origin: Double?
        for row in response.values.indices {
            if row.isMultiple(of: 256) { try cancellation() }
            let value = response.values[row]
            let keys = factors.map { $0.values[row] }
            guard value != .missing, !keys.contains(.missing) else { continue }
            guard let y = value.number, y.isFinite, zip(factors, keys).allSatisfy({ factor, key in
                if factor.kind == .text, case .text = key { return true }
                return factor.kind != .text && key.number?.isFinite == true
            }) else { throw SigmaError.invalid("Проверьте типы отклика и факторов в строке \(row + 1).") }
            origin = origin ?? y
            let centered = y - (origin ?? y)
            levels[0][0].add(centered)
            var parent = 0
            for index in keys.indices {
                let key = GroupKey(parent: parent, level: keys[index])
                let depth = index + 1
                let position: Int
                if let existing = positions[index][key] {
                    position = existing
                } else {
                    position = levels[depth].count
                    positions[index][key] = position
                    levels[depth].append(Group(parent: parent))
                }
                levels[depth][position].add(centered)
                parent = position
            }
        }

        let root = levels[0][0]
        guard root.count >= 2 else { throw SigmaError.invalid("Для ANOVA нужны минимум две заполненные строки.") }
        var df: [Int] = []
        var sumSquares: [Double] = []
        var balanced = true
        for depth in 1...depthCount {
            let parents = levels[depth - 1]
            let children = levels[depth]
            let degrees = children.count - parents.count
            guard degrees > 0 else {
                throw SigmaError.invalid("Для фактора «\(factors[depth - 1].name)» нужна хотя бы одна группа с двумя уровнями.")
            }
            var childrenPerParent = Array(repeating: 0, count: parents.count)
            let squares = children.reduce(0.0) { total, child in
                childrenPerParent[child.parent] += 1
                let difference = child.mean - parents[child.parent].mean
                return total + Double(child.count) * difference * difference
            }
            if Set(childrenPerParent).count > 1 { balanced = false }
            df.append(degrees)
            sumSquares.append(squares)
        }
        let leaves = levels[depthCount]
        let errorDF = root.count - leaves.count
        if Set(leaves.map(\.count)).count > 1 { balanced = false }
        var sources = factors.map(\.name)
        if errorDF > 0 {
            sources.append("Ошибка")
            df.append(errorDF)
            sumSquares.append(leaves.reduce(0) { $0 + $1.sumSquares })
        }
        let totalSS = sumSquares.reduce(0, +)
        guard totalSS.isFinite else { throw Statistics.rangeError }
        let meanSquares = zip(sumSquares, df).map { $0 / Double($1) }
        let expected = expectedMeanSquares(levels: levels, df: df)
        var components = Array(repeating: 0.0, count: sources.count)
        for index in sources.indices.reversed() {
            try cancellation()
            let otherComponents = ((index + 1)..<sources.count).reduce(0.0) { sum, column in
                sum + expected[index][column] * components[column]
            }
            components[index] = (meanSquares[index] - otherComponents) / expected[index][index]
        }
        let totalVariance = components.reduce(0.0) { $0 + max(0, $1) }
        guard components.allSatisfy(\.isFinite), totalVariance.isFinite else { throw Statistics.rangeError }
        let rows = try sources.indices.map { index -> Row in
            var f: Double?, p: Double?
            if balanced, index + 1 < sources.count, meanSquares[index + 1] > 0 {
                let statistic = meanSquares[index] / meanSquares[index + 1]
                if statistic.isFinite {
                    f = statistic
                    p = try Statistics.fSurvival(statistic, numeratorDF: Double(df[index]), denominatorDF: Double(df[index + 1]))
                }
            }
            return Row(source: sources[index], df: df[index], sumSquares: sumSquares[index], f: f, p: p,
                       varianceComponent: components[index], share: totalVariance > 0 ? max(0, components[index]) / totalVariance : nil,
                       expectedMeanSquare: expected[index])
        }
        let rowCount = ([response] + factors).map(\.dataRowCount).max() ?? 0
        return Result(rows: rows, observations: root.count, missing: rowCount - root.count,
                      balanced: balanced, totalSS: totalSS, totalVariance: totalVariance)
    }

    private struct GroupKey: Hashable {
        let parent: Int
        let level: Cell
    }

    private struct Group {
        let parent: Int
        var count = 0
        var mean = 0.0
        var sumSquares = 0.0

        mutating func add(_ value: Double) {
            count += 1
            let difference = value - mean
            mean += difference / Double(count)
            sumSquares += difference * (value - mean)
        }
    }

    private static func expectedMeanSquares(levels: [[Group]], df: [Int]) -> [[Double]] {
        let sources = df.count
        var matrix = Array(repeating: Array(repeating: 0.0, count: sources), count: sources)
        for effectDepth in 1..<levels.count {
            var masses = levels[effectDepth].map { Double($0.count) * Double($0.count) }
            for depth in stride(from: effectDepth, through: 1, by: -1) {
                let children = levels[depth]
                let parents = levels[depth - 1]
                var parentMass = Array(repeating: 0.0, count: parents.count)
                var trace = 0.0
                // The projection for this stratum is the difference between two group-mean projections.
                for index in children.indices {
                    let child = children[index]
                    let childCount = Double(child.count)
                    let parentCount = Double(parents[child.parent].count)
                    trace += masses[index] * (parentCount - childCount) / (childCount * parentCount)
                    parentMass[child.parent] += masses[index]
                }
                matrix[depth - 1][effectDepth - 1] = trace / Double(df[depth - 1])
                masses = parentMass
            }
        }
        if sources == levels.count {
            for index in matrix.indices { matrix[index][sources - 1] = 1 }
        }
        return matrix
    }
}
