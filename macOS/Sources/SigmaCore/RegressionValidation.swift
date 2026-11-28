import Foundation

extension LinearRegression {
    public enum Validation: Sendable {
        case testColumn(Column, testLevel: Cell)
        case testRandom(fraction: Double, seed: Int? = nil)
        case foldsColumn(Column)
        case foldsRandom(count: Int, seed: Int? = nil)

        var column: Column? {
            switch self {
            case .testColumn(let column, _), .foldsColumn(let column): column
            case .testRandom, .foldsRandom: nil
            }
        }

        func partition(_ rows: [Int], cancellation: () throws -> Void) throws -> ValidationPartition {
            let invalid = SigmaError.invalid("Проверьте столбец разделения, долю тестовой выборки или число блоков.")
            func randomOrder(_ seed: Int?) throws -> (seed: Int, order: [Int]) {
                let base = seed ?? Int.random(in: 0...Int(Int32.max))
                guard (0...Int(Int32.max)).contains(base) else { throw invalid }
                var random = GageWorksheet.RandomKeys(base: Double(base))
                return try (base, random.permutation(rows.count, cancellation: cancellation))
            }
            switch self {
            case .testColumn(let column, let level):
                let levels = Set(rows.map { column.values[$0] })
                guard levels.count == 2, levels.contains(level) else { throw invalid }
                let testing = rows.indices.filter { column.values[rows[$0]] == level }
                return ValidationPartition(holdout: true, testing: [testing], column: column.name, seed: nil)
            case .testRandom(let fraction, let seed):
                guard fraction > 0, fraction < 1 else { throw invalid }
                let count = Int((fraction * Double(rows.count)).rounded())
                guard count > 0, count < rows.count else { throw invalid }
                let random = try randomOrder(seed)
                return ValidationPartition(holdout: true, testing: [random.order.prefix(count).sorted()],
                                           column: nil, seed: random.seed)
            case .foldsColumn(let column):
                var folds: [Cell: [Int]] = [:]
                for index in rows.indices {
                    if index.isMultiple(of: 4096) { try cancellation() }
                    folds[column.values[rows[index]], default: []].append(index)
                }
                guard folds.count > 1 else { throw invalid }
                let testing = folds.keys.sorted(by: Cell.levelPrecedes).compactMap { folds[$0] }
                return ValidationPartition(holdout: false, testing: testing, column: column.name, seed: nil)
            case .foldsRandom(let count, let seed):
                guard count > 1, count <= rows.count else { throw invalid }
                let random = try randomOrder(seed)
                var testing = Array(repeating: [Int](), count: count)
                for (index, row) in random.order.enumerated() {
                    testing[index % count].append(row)
                }
                return ValidationPartition(holdout: false, testing: testing.map { $0.sorted() },
                                           column: nil, seed: random.seed)
            }
        }
    }

    struct ValidationPartition {
        let holdout: Bool
        let testing: [[Int]]
        let column: String?
        let seed: Int?

        func training(excluding test: [Int], count: Int) -> [Int] {
            let excluded = Set(test)
            return (0..<count).filter { !excluded.contains($0) }
        }
    }

    public struct ValidationSummary: Codable, Equatable, Sendable {
        public let holdout: Bool
        public let testRows: Int?
        public let foldCount: Int?
        public let column: String?
        public let seed: Int?
        public let showPlot: Bool
    }
}
