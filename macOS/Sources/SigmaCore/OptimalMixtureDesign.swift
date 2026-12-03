import Foundation

public enum OptimalMixtureDesign {
    public static let title = "Выбор оптимального плана смеси"

    enum Improvement: Equatable {
        case exchange(Int), fedorov, none
    }

    struct Generation {
        let percent: Int
        let trials: Int
        let seed: UInt64
    }

    struct Metrics {
        let condition: Double?
        let determinant: Double
        let a: Double
        let g: Double
        let v: Double
        let maxLeverage: Double
    }

    struct Selection {
        let rows: [Int]
        let initial: [Int]
        var distances: (minimum: Double, maximum: Double)?
        var optimality: Metrics?
        var initialOptimality: Metrics?
    }

    static func distance(_ points: [[Double]], components: Int?, count: Int, initial: [Int],
                         cancellation: () throws -> Void) throws -> Selection {
        func squaredDistance(_ x: [Double], _ y: [Double]) -> Double {
            zip(x, y).reduce(0) { sum, values in
                let difference = values.0 - values.1
                return sum + difference * difference
            }
        }
        var represented = Set(initial.map { points[$0] })
        var candidates = points.indices.filter { represented.insert(points[$0]).inserted }
        guard count > initial.count, count <= initial.count + candidates.count else {
            throw SigmaError.invalid("Укажите число опытов больше исходного плана и в пределах числа различных кандидатов.")
        }
        var rows = initial
        if rows.isEmpty {
            var first = candidates[0], smallest = Double.infinity
            for index in candidates {
                try cancellation()
                let value = points[index]
                let score: Double
                if let components {
                    let prefix = value.prefix(components)
                    let scale = prefix.reduce(0, +)
                    let proportions = prefix.map { $0 / scale }
                    score = LinearRegression.dot(proportions, proportions) + 1 - 2 * (proportions.max() ?? 0)
                } else {
                    score = -value.reduce(0, hypot)
                }
                if score < smallest - 1e-14 { first = index; smallest = score }
            }
            rows.append(first)
            candidates.removeAll { $0 == first }
        }
        var nearest = Array(repeating: Double.infinity, count: points.count)
        var start = 0
        while rows.count < count {
            try cancellation()
            var best = candidates[0]
            for (offset, index) in candidates.enumerated() {
                if offset.isMultiple(of: 512) { try cancellation() }
                for selected in rows[start...] {
                    nearest[index] = min(nearest[index], squaredDistance(points[index], points[selected]))
                }
                if nearest[index] > nearest[best] + 1e-14 { best = index }
            }
            start = rows.count
            rows.append(best)
            candidates.removeAll { $0 == best }
        }
        var minimum = Double.infinity, maximum = 0.0
        for (position, index) in rows.enumerated() {
            try cancellation()
            for other in rows[..<position] {
                let distance = squaredDistance(points[index], points[other])
                minimum = min(minimum, distance)
                maximum = max(maximum, distance)
            }
        }
        guard maximum.isFinite else { throw Statistics.rangeError }
        return Selection(rows: rows, initial: initial, distances: rows.count > 1 ? (sqrt(minimum), sqrt(maximum)) : nil)
    }

    static func dOptimal(_ points: [[Double]], count: Int, starting: [Int], locked: [Int],
                         evaluate: Bool, improve: Improvement, generate: Generation?, determinantLimit: Int,
                         hasIntercept: Bool = false,
                         cancellation: () throws -> Void) throws -> Selection {
        let terms = points[0].count
        let total = evaluate || count == 0 ? starting.count : count
        guard total >= terms, total >= starting.count,
              total <= WorkbookReading.maxCells / max(1, terms),
              terms <= WorkbookReading.maxCells / max(1, terms) else {
            throw SigmaError.invalid("Для оценки модели нужно не меньше опытов, чем членов модели.")
        }
        var fixed = Array(repeating: 0, count: points.count)
        for row in locked { fixed[row] += 1 }

        func information(_ rows: [Int]) -> MixedMatrix {
            var matrix = MixedMatrix(rows: terms, columns: terms)
            for row in rows {
                for i in 0..<terms {
                    for j in i..<terms {
                        matrix[j, i] += points[row][i] * points[row][j]
                    }
                }
            }
            for i in 0..<terms {
                for j in i..<terms { matrix[i, j] = matrix[j, i] }
            }
            return matrix
        }
        func factor(_ rows: [Int]) -> (matrix: MixedMatrix, logDeterminant: Double)? {
            information(rows).inversePositiveDefinite(relativePivotTolerance: 1e-10)
        }
        func metrics(_ rows: [Int], _ factor: (matrix: MixedMatrix, logDeterminant: Double)?) throws -> Metrics? {
            guard let factor, factor.logDeterminant >= -Double(determinantLimit) * log(10) else { return nil }
            let leverage = rows.map { factor.matrix.quadratic(points[$0]) }
            guard let maximum = leverage.max(), maximum > 0 else { return nil }
            let mean = leverage.reduce(0, +) / Double(rows.count)
            let condition: Double?
            if hasIntercept {
                condition = try correlationCondition(points, selected: rows, cancellation: cancellation)
            } else {
                guard let eigen = information(rows).spectralDecomposition()?.values,
                      let smallest = eigen.first, let largest = eigen.last, smallest > 0 else { return nil }
                condition = sqrt(largest / smallest)
            }
            let determinant = exp(factor.logDeterminant)
            let a = (0..<terms).reduce(0) { $0 + factor.matrix[$1, $1] }
            guard [mean, determinant, a, maximum].allSatisfy(\.isFinite),
                  condition?.isFinite ?? true else { return nil }
            return Metrics(condition: condition, determinant: determinant, a: a,
                           g: mean / maximum, v: mean, maxLeverage: maximum)
        }
        if evaluate {
            guard let values = try metrics(starting, factor(starting)) else { throw rankError }
            return Selection(rows: starting, initial: [], optimality: values)
        }

        func residual(_ row: [Double], against basis: [[Double]]) -> [Double] {
            var output = row
            for _ in 0..<2 {
                for vector in basis {
                    let dot = LinearRegression.dot(output, vector)
                    for index in output.indices { output[index] -= dot * vector[index] }
                }
            }
            return output
        }

        func complete(_ seed: [Int], preferUnselected: Bool) throws -> [Int]? {
            var rows = seed, basis: [[Double]] = [], used = Set(seed)
            let scale = points.map { $0.reduce(0, hypot) }.max() ?? 0
            func addBasis(_ value: [Double]) {
                let length = value.reduce(0, hypot)
                if length > scale * 1e-11 { basis.append(value.map { $0 / length }) }
            }
            for index in seed where basis.count < terms {
                try cancellation()
                addBasis(residual(points[index], against: basis))
            }
            while rows.count < total && basis.count < terms {
                try cancellation()
                var best: Int?, bestNorm = scale * 1e-11, direction: [Double] = []
                for index in points.indices where !used.contains(index) {
                    if index.isMultiple(of: 128) { try cancellation() }
                    let candidate = residual(points[index], against: basis)
                    let length = candidate.reduce(0, hypot)
                    if length > bestNorm * (1 + 1e-12) {
                        best = index
                        bestNorm = length
                        direction = candidate
                    }
                }
                guard let best else { return nil }
                rows.append(best)
                used.insert(best)
                addBasis(direction)
            }
            guard basis.count == terms else { return nil }
            while rows.count < total {
                try cancellation()
                guard let inverse = factor(rows)?.matrix else { return nil }
                var best: Int?, score = -Double.infinity
                let useAll = !preferUnselected || used.count == points.count
                for index in points.indices where useAll || !used.contains(index) {
                    if index.isMultiple(of: 128) { try cancellation() }
                    let value = inverse.quadratic(points[index])
                    if value > score + 1e-12 { score = value; best = index }
                }
                guard let best else { return nil }
                rows.append(best)
                used.insert(best)
            }
            return rows
        }

        func improveRows(_ rows: [Int]) throws -> [Int] {
            var current = rows
            while improve != .none {
                try cancellation()
                guard let before = factor(current) else { throw rankError }
                var multiplicities = Array(repeating: 0, count: points.count)
                for index in current { multiplicities[index] += 1 }
                var next = current
                switch improve {
                case .none: break
                case .exchange(let size):
                    let free = current.count - locked.count
                    let exchanges = min(size, free)
                    for _ in 0..<exchanges {
                        try cancellation()
                        guard let inverse = factor(next)?.matrix else { throw rankError }
                        var best = 0, bestScore = -Double.infinity
                        for index in points.indices {
                            if index.isMultiple(of: 128) { try cancellation() }
                            let value = inverse.quadratic(points[index])
                            if value > bestScore + 1e-12 { best = index; bestScore = value }
                        }
                        next.append(best)
                        multiplicities[best] += 1
                    }
                    for _ in 0..<exchanges {
                        try cancellation()
                        guard let inverse = factor(next)?.matrix else { throw rankError }
                        var worst: Int?, worstScore = Double.infinity
                        for (position, index) in next.enumerated() where multiplicities[index] > fixed[index] {
                            let value = inverse.quadratic(points[index])
                            if value < worstScore - 1e-12 { worst = position; worstScore = value }
                        }
                        guard let worst else { break }
                        multiplicities[next.remove(at: worst)] -= 1
                    }
                case .fedorov:
                    let inverse = before.matrix
                    let leverage = points.map { inverse.quadratic($0) }
                    var best: (position: Int, row: Int)?, bestRatio = 1 + 1e-10
                    var examined = Set<Int>()
                    for (position, removed) in current.enumerated()
                        where multiplicities[removed] > fixed[removed] && examined.insert(removed).inserted {
                        try cancellation()
                        let transformed = inverse.multiply(MixedMatrix(column: points[removed])).values
                        for added in points.indices where added != removed {
                            if added.isMultiple(of: 256) { try cancellation() }
                            let cross = LinearRegression.dot(points[added], transformed)
                            let ratio = (1 + leverage[added]) * (1 - leverage[removed]) + cross * cross
                            if ratio > bestRatio + 1e-12 {
                                best = (position, added)
                                bestRatio = ratio
                            }
                        }
                    }
                    if let best { next[best.position] = best.row }
                }
                guard next != current, let after = factor(next), after.logDeterminant > before.logDeterminant + 1e-10 else { break }
                current = next
            }
            return current
        }

        var best: Selection?, bestLog = -Double.infinity
        var generator = SeededRandom(seed: generate?.seed ?? 0)
        for _ in 0..<(generate?.trials ?? 1) {
            try cancellation()
            var seed = starting
            if let generate {
                let random = min(points.count, total * generate.percent / 100)
                seed = Array(points.indices.shuffled(using: &generator).prefix(random))
            }
            guard let initial = try complete(seed, preferUnselected: starting.isEmpty), factor(initial) != nil else { continue }
            let rows = try improveRows(initial)
            guard let solution = factor(rows), solution.logDeterminant > bestLog + 1e-10,
                  let values = try metrics(rows, solution) else { continue }
            bestLog = solution.logDeterminant
            best = Selection(rows: rows, initial: initial, optimality: values,
                             initialOptimality: try metrics(initial, factor(initial)))
        }
        guard let best else { throw rankError }
        return best
    }

    private static func correlationCondition(_ points: [[Double]], selected: [Int],
                                             cancellation: () throws -> Void) throws -> Double? {
        // Factorial and response surface designs exclude the intercept from the correlation matrix.
        let count = points[0].count - 1
        var columns: [[Double]] = []
        for column in 1...count {
            try cancellation()
            let values = selected.map { points[$0][column] }
            guard let average = try? Statistics.center(values) else { return nil }
            let centered = values.map { $0 - average }
            let norm = centered.reduce(0, hypot)
            guard norm.isFinite, norm > 0 else { return nil }
            columns.append(centered.map { $0 / norm })
        }
        var correlation = MixedMatrix(rows: count, columns: count)
        for i in columns.indices {
            try cancellation()
            correlation[i, i] = 1
            for j in 0..<i { correlation[i, j] = LinearRegression.dot(columns[i], columns[j]) }
        }
        guard let eigen = correlation.spectralDecomposition()?.values, let smallest = eigen.first,
              let largest = eigen.last, smallest > 0 else { return nil }
        return largest / smallest
    }

    private static var rankError: SigmaError {
        .invalid("План вырожден для указанных членов модели. Измените члены модели или набор опытов.")
    }

    private struct SeededRandom: RandomNumberGenerator {
        var seed: UInt64

        mutating func next() -> UInt64 {
            seed &+= 0x9e3779b97f4a7c15
            var mixed = seed
            mixed = (mixed ^ (mixed >> 30)) &* 0xbf58476d1ce4e5b9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94d049bb133111eb
            return mixed ^ (mixed >> 31)
        }
    }
}

extension OptimalMixtureDesign {
    static func report(_ selection: Selection, in sheet: Worksheet, candidateCount: Int, inputs: [Column],
                       labels: [String], points: [[Double]], brief: Int, command: String,
                       title: String = OptimalMixtureDesign.title) -> AnalysisRun {
        func metrics(_ value: Metrics, title: String) -> MinitabProjectTable {
            MinitabProjectTable(section: nil, title: title, headers: ["Показатель", "Значение"], rows: [
                [.text("Число обусловленности"), value.condition.map(Cell.number) ?? .missing],
                [.text("D-оптимальность"), .number(value.determinant)],
                [.text("A-оптимальность"), .number(value.a)],
                [.text("G-оптимальность"), .number(value.g)],
                [.text("V-оптимальность"), .number(value.v)],
                [.text("Максимальный рычаг"), .number(value.maxLeverage)]
            ])
        }
        var tables: [MinitabProjectTable] = []
        if brief >= 2, let initial = selection.initialOptimality {
            tables.append(metrics(initial, title: "Исходный план"))
        }
        if let final = selection.optimality {
            tables.append(metrics(final, title: "Показатели оптимальности"))
        }
        if let distances = selection.distances {
            tables.append(.init(section: nil, title: "Расстояния между выбранными опытами",
                                headers: ["Показатель", "Значение"], rows: [
                                    [.text("Минимальное расстояние"), .number(distances.minimum)],
                                    [.text("Максимальное расстояние"), .number(distances.maximum)]
                                ]))
        }
        let headers = ["Порядок", "Строка кандидата"]
        let rows = selection.rows.enumerated().map { index, row in
            [.number(Double(index + 1)), .number(Double(row + 1))] as [Cell]
        }
        tables.append(.init(section: nil, title: "Выбранные опыты", headers: headers, rows: rows))
        if brief == 3, points[0].count + headers.count <= 2_048,
           rows.count <= WorkbookReading.maxCells / (points[0].count + headers.count) {
            let termLabels = labels.isEmpty ? inputs.map(\.name) : labels
            let remaining = points[0].count - termLabels.count
            let blocks = (0..<remaining).map { "Блок \($0 + 1)" }
            let matrix = zip(rows, selection.rows).map { $0 + points[$1].map(Cell.number) }
            tables.append(.init(section: nil, title: "Матрица плана", headers: headers + termLabels + blocks, rows: matrix))
        }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: inputs.map(\.name),
                                 parameters: labels.isEmpty ? ["Критерий расстояния"] : ["D-критерий", labels.joined(separator: ", ")],
                                 metrics: [.init("Кандидаты", Double(candidateCount)), .init("Опыты в плане", Double(rows.count))])
        report.minitabTables = tables
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        report.minitabSourceColumns = inputs.map(\.id)
        return report
    }
}
