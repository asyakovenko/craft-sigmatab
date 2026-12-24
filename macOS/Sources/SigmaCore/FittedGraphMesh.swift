import Foundation

public struct FittedGraphMesh: Sendable {
    public let xs: [Double]
    public let ys: [Double]
    public let values: [[Double]]
    public let isRegular: Bool

    init(xs: [Double], ys: [Double], values: [[Double]], isRegular: Bool) {
        self.xs = xs
        self.ys = ys
        self.values = values
        self.isRegular = isRegular
    }

    init?(table: MinitabProjectTable, isRegular: Bool) {
        guard (3...2048).contains(table.headers.count), (3...2048).contains(table.rows.count),
              table.rows.count <= WorkbookReading.maxCells / table.headers.count,
              table.rows.allSatisfy({ $0.count == table.headers.count }) else { return nil }
        let xs = table.rows[0].dropFirst().compactMap(\.number)
        let ys = table.rows.dropFirst().compactMap { $0[0].number }
        let values = table.rows.dropFirst().map { $0.dropFirst().compactMap(\.number) }
        guard xs.count == table.headers.count - 1, ys.count == table.rows.count - 1,
              Self.validAxis(xs), Self.validAxis(ys),
              values.allSatisfy({ $0.count == xs.count && $0.allSatisfy(\.isFinite) }) else { return nil }
        self.init(xs: xs, ys: ys, values: values, isRegular: isRegular)
    }

    func table(section: String, title: String) -> MinitabProjectTable {
        let rows: [[Cell]] = [[.missing] + xs.map(Cell.number)] + zip(ys, values).map { y, row in
            [.number(y)] + row.map(Cell.number)
        }
        return .init(section: section, title: title, headers: ["Y / X"] + xs.map { Cell.number($0).text }, rows: rows)
    }

    static func axis(from low: Double, to high: Double, count: Int) -> [Double] {
        (0..<count).map {
            let fraction = Double($0) / Double(count - 1)
            return low * (1 - fraction) + high * fraction
        }
    }

    func resampled(x: Int?, y: Int?, cancellation: () throws -> Void) throws -> Self {
        guard x != nil || y != nil else { return self }
        let columns = x ?? xs.count, rowCount = y ?? ys.count
        guard columns >= 2, rowCount >= 2, rowCount <= WorkbookReading.maxCells / columns,
              Self.validAxis(xs), Self.validAxis(ys),
              values.count == ys.count, values.allSatisfy({ $0.count == xs.count }) else {
            throw Statistics.rangeError
        }
        let newX = x.map { Self.axis(from: xs[0], to: xs.last!, count: $0) } ?? xs
        let newY = y.map { Self.axis(from: ys[0], to: ys.last!, count: $0) } ?? ys
        guard Self.validAxis(newX), Self.validAxis(newY) else {
            throw Statistics.rangeError
        }
        let rows = try newY.map { y in
            try cancellation()
            return try newX.map { x in
                guard let value = value(x: x, y: y) else { throw Statistics.rangeError }
                return value
            }
        }
        return Self(xs: newX, ys: newY, values: rows, isRegular: isRegular)
    }

    func cell(x: Double, y: Double) -> (Int, Int, Double, Double)? {
        guard x.isFinite, y.isFinite, x >= xs[0], x <= xs[xs.count - 1],
              y >= ys[0], y <= ys[ys.count - 1] else { return nil }
        let c = Self.interval(x, axis: xs), r = Self.interval(y, axis: ys)
        let tx = (x - xs[c]) / (xs[c + 1] - xs[c])
        let ty = (y - ys[r]) / (ys[r + 1] - ys[r])
        return (c, r, tx, ty)
    }

    public func value(x: Double, y: Double) -> Double? {
        guard let (c, r, tx, ty) = cell(x: x, y: y) else { return nil }
        func along(_ row: Int) -> Double {
            interpolate(values[row], at: c, fraction: tx, cubic: isRegular)
        }
        let estimate = interpolate(axis: ys, at: r, fraction: ty, cubic: isRegular, along)
        return estimate.isFinite ? estimate : nil
    }

    private static func interval(_ value: Double, axis: [Double]) -> Int {
        var lo = 0, hi = axis.count - 1
        while hi - lo > 1 {
            let index = (hi + lo) / 2
            if value < axis[index] { hi = index } else { lo = index }
        }
        return lo
    }

    private func interpolate(_ row: [Double], at index: Int, fraction t: Double, cubic: Bool) -> Double {
        interpolate(axis: xs, at: index, fraction: t, cubic: cubic) { row[$0] }
    }

    private func interpolate(axis: [Double], at index: Int, fraction t: Double,
                             cubic: Bool, _ value: (Int) -> Double) -> Double {
        let a = value(index), b = value(index + 1)
        if t == 0 { return a }
        if t == 1 { return b }
        let linear = a == b ? a : a * (1 - t) + b * t
        guard cubic, axis.count > 2 else { return linear }
        let step = b - a
        // Express each centered slope in units of the current interval.
        let width = axis[index + 1] - axis[index]
        func tangent(at node: Int) -> Double {
            let span = axis[node + 1] - axis[node - 1]
            return (value(node + 1) - value(node - 1)) * (width / span)
        }
        let first = index > 0 ? tangent(at: index) : 2 * step - tangent(at: 1)
        let last = index + 2 < axis.count ? tangent(at: index + 1) : 2 * step - tangent(at: index)
        let smooth = linear + t * (1 - t) * ((first - step) * (1 - t) + (step - last) * t)
        return smooth.isFinite ? smooth : linear
    }

    static func validAxis(_ values: [Double]) -> Bool {
        values.count >= 2 && values.allSatisfy(\.isFinite)
            && zip(values, values.dropFirst()).allSatisfy(<) && (values.last! - values[0]).isFinite
    }

}
