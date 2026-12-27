import Foundation

enum CorrelationAnalysis {
    struct Pair {
        let count: Int
        var coefficient: Double?
        var lower: Double?
        var upper: Double?
        var probability: Double?
    }

    static func calculate(_ first: Column, _ second: Column, spearman: Bool, quantile: Double?, rows: [Int]? = nil,
                          cancellation: () throws -> Void) throws -> Pair {
        var x: [Double] = []
        var y: [Double] = []
        let limit = min(first.dataRowCount, second.dataRowCount, first.values.count, second.values.count)
        for offset in 0..<(rows?.count ?? limit) {
            if offset.isMultiple(of: 1024) { try cancellation() }
            let index = rows?[offset] ?? offset
            guard index < limit else { continue }
            if let a = first.values[index].number, let b = second.values[index].number {
                x.append(a)
                y.append(b)
            }
        }
        var result = Pair(count: x.count)
        guard x.count >= 2 else { return result }
        if spearman {
            x = try ranks(x, cancellation: cancellation)
            y = try ranks(y, cancellation: cancellation)
        }
        let a = try centered(x)
        let b = try centered(y)
        var xx = 0.0, yy = 0.0, xy = 0.0
        for index in a.indices {
            if index.isMultiple(of: 1024) { try cancellation() }
            xx += a[index] * a[index]
            yy += b[index] * b[index]
            xy += a[index] * b[index]
        }
        guard xx > 0, yy > 0 else { return result }
        let r = max(-1, min(1, xy / (sqrt(xx) * sqrt(yy))))
        result.coefficient = r
        guard let quantile else { return result }
        if x.count > 2 {
            let df = Double(x.count - 2)
            result.probability = abs(r) == 1 ? 0 : min(1, 2 * (try StudentT.survival(abs(r) * sqrt(df / (1 - r * r)), df: df)))
        }
        if x.count > 3 {
            if abs(r) == 1 {
                result.lower = r
                result.upper = r
            } else {
                let adjustment = spearman ? 1 + r * r / 2 : 1
                let margin = quantile * sqrt(adjustment / Double(x.count - 3))
                result.lower = tanh(atanh(r) - margin)
                result.upper = tanh(atanh(r) + margin)
            }
        }
        return result
    }

    private static func ranks(_ values: [Double], cancellation: () throws -> Void) throws -> [Double] {
        try RankTests.rank(values.enumerated().map { (value: $0.element, group: $0.offset) },
                           groupCount: values.count, cancellation: cancellation).sums
    }

    // Subtract a sample value before scaling. The raw mean can round to a
    // data point even when the small differences between points are exact.
    static func centered(_ values: [Double]) throws -> [Double] {
        let anchor = values[0]
        var differences = values.map { $0 - anchor }
        if differences.contains(where: { !$0.isFinite }) {
            differences = values.map { $0 / 2 - anchor / 2 }
        }
        let scale = differences.lazy.map(abs).max() ?? 0
        guard scale > 0 else { return differences }
        let normalized = differences.map { $0 / scale }
        let mean = try Statistics.center(normalized)
        return normalized.map { $0 - mean }
    }
}
