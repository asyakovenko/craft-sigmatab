import Accelerate
import Foundation

struct MixedMatrix {
    let rows: Int
    let columns: Int
    private(set) var values: [Double]

    init(rows: Int, columns: Int) {
        self.rows = rows
        self.columns = columns
        values = Array(repeating: 0, count: rows * columns)
    }

    init(column: [Double]) {
        rows = column.count
        columns = 1
        values = column
    }

    var packed: Data { values.withUnsafeBytes { Data($0) } }

    init?(rows: Int, columns: Int, packed: Data) {
        guard rows > 0, columns > 0, rows <= WorkbookReading.maxCells / columns,
              packed.count == rows * columns * MemoryLayout<Double>.stride else { return nil }
        self.init(rows: rows, columns: columns)
        _ = values.withUnsafeMutableBytes { packed.copyBytes(to: $0) }
        guard values.allSatisfy(\.isFinite) else { return nil }
    }

    static func identity(_ order: Int) -> Self {
        var matrix = MixedMatrix(rows: order, columns: order)
        for index in 0..<order { matrix[index, index] = 1 }
        return matrix
    }

    subscript(_ row: Int, _ column: Int) -> Double {
        get { values[column * rows + row] }
        set { values[column * rows + row] = newValue }
    }

    func multiply(_ other: Self, transpose: Bool = false, transposeOther: Bool = false) -> Self {
        let m = transpose ? columns : rows
        let n = transposeOther ? other.rows : other.columns
        let k = transpose ? rows : columns
        var output = MixedMatrix(rows: m, columns: n)
        cblas_dgemm(CblasColMajor, transpose ? CblasTrans : CblasNoTrans, transposeOther ? CblasTrans : CblasNoTrans,
                    Int32(m), Int32(n), Int32(k), 1, values, Int32(rows), other.values, Int32(other.rows), 0, &output.values, Int32(m))
        return output
    }

    func subtract(_ other: Self) -> Self {
        var result = self
        for index in values.indices { result.values[index] -= other.values[index] }
        return result
    }

    func squareBlock(_ range: Range<Int>) -> Self {
        var result = MixedMatrix(rows: range.count, columns: range.count)
        for (i, row) in range.enumerated() {
            for (j, column) in range.enumerated() { result[i, j] = self[row, column] }
        }
        return result
    }

    func choleskyLower() -> Self? {
        guard rows > 0, rows == columns else { return nil }
        var factor = self
        var lower = Int8(bitPattern: UInt8(ascii: "L"))
        var order = Int32(rows), leading = order, info: Int32 = 0
        dpotrf_(&lower, &order, &factor.values, &leading, &info)
        guard info == 0 else { return nil }
        return factor
    }

    func inversePositiveDefinite(relativePivotTolerance: Double = 0) -> (matrix: Self, logDeterminant: Double)? {
        var result = self
        var lower = Int8(bitPattern: UInt8(ascii: "L"))
        var order = Int32(rows), leading = Int32(rows), info: Int32 = 0
        dpotrf_(&lower, &order, &result.values, &leading, &info)
        guard info == 0 else { return nil }
        if relativePivotTolerance > 0 {
            guard (0..<rows).allSatisfy({ result[$0, $0] > relativePivotTolerance * sqrt(self[$0, $0]) }) else { return nil }
        }
        let logDeterminant = (0..<rows).reduce(0.0) { $0 + 2 * log(result[$1, $1]) }
        dpotri_(&lower, &order, &result.values, &leading, &info)
        guard info == 0, logDeterminant.isFinite else { return nil }
        for column in 0..<rows {
            for row in 0..<column { result[row, column] = result[column, row] }
        }
        return (result, logDeterminant)
    }

    func solve(_ rhs: [Double], rightHandSides: Int = 1) -> [Double]? {
        guard rows > 0, rows == columns, rightHandSides > 0, rhs.count / rows == rightHandSides, rhs.count % rows == 0 else { return nil }
        var factor = values
        var solution = rhs
        var pivots = Array(repeating: Int32(0), count: rows)
        var order = Int32(rows), count = Int32(rightHandSides), leading = Int32(rows), rhsLeading = Int32(rows), info = Int32(0)
        dgesv_(&order, &count, &factor, &leading, &pivots, &solution, &rhsLeading, &info)
        return info == 0 && solution.allSatisfy(\.isFinite) ? solution : nil
    }

    func spectralDecomposition() -> (values: [Double], vectors: Self)? {
        var vectors = self
        var eigenvalues = Array(repeating: 0.0, count: rows)
        var size = Int32(max(1, 3 * rows - 1)), order = Int32(rows), leading = Int32(rows), info: Int32 = 0
        var work = Array(repeating: 0.0, count: Int(size))
        var job = Int8(bitPattern: UInt8(ascii: "V")), lower = Int8(bitPattern: UInt8(ascii: "L"))
        dsyev_(&job, &lower, &order, &vectors.values, &leading, &eigenvalues, &work, &size, &info)
        guard info == 0 else { return nil }
        return (eigenvalues, vectors)
    }

    func traceProduct(_ other: Self) -> Double {
        var value = 0.0
        for column in 0..<columns {
            for row in 0..<rows { value += self[row, column] * other[column, row] }
        }
        return value
    }

    func quadratic(_ vector: [Double]) -> Double {
        let first = MixedMatrix(column: vector)
        return LinearRegression.dot(vector, multiply(first).values)
    }
}
