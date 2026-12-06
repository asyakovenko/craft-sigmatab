import Foundation

enum MARSPercentError {
    static let title = "Доля ошибки от крупнейших остатков"

    private struct Cutoff {
        let count: Int
        let weight: Double?
        let percent: Double?
    }

    static func table(_ samples: [MinitabProjectGraph.XY.Series], weights: [[Double]]?, percent: Double,
                      section: String = MARSRegression.title, cancellation: () throws -> Void) throws -> MinitabProjectTable {
        if let weights {
            guard weights.count == samples.count,
                  zip(weights, samples).allSatisfy({ $0.count == $1.points.count }) else { throw Statistics.rangeError }
        }
        let levels = ([1.0, 2, 2.5, 3, 4, 5, 7.5, 10, 15, 20] + (3...10).map { Double($0 * 10) })
            .filter { $0 < percent } + [percent]
        var rows = levels.map { [Cell.number($0)] }
        var headers = ["Крупнейшие остатки (%)"]
        for (index, sample) in samples.enumerated() {
            try cancellation()
            let sampleWeights = weights?[index] ?? Array(repeating: 1, count: sample.points.count)
            var metrics = ["N"]
            if weights != nil { metrics.append("Сумма весов") }
            metrics += ["% MSE", "% MAD", "% MAPE"]
            headers += metrics.map { samples.count > 1 ? "\(sample.label) · \($0)" : $0 }

            let absolute = sample.points.map { abs($0.x - $0.y) }
            let relative = zip(sample.points, absolute).map { point, error in
                point.x == 0 ? -1 : error / abs(point.x)
            }
            let mse = try shares(absolute.map { $0 * $0 }, weights: sampleWeights, levels: levels, cancellation: cancellation)
            let mad = try shares(absolute, weights: sampleWeights, levels: levels, cancellation: cancellation)
            let mape = try shares(relative, weights: sampleWeights, levels: levels, cancellation: cancellation)
            for row in rows.indices {
                rows[row].append(.number(Double(mse[row].count)))
                if weights != nil { rows[row].append(mse[row].weight.map(Cell.number) ?? .missing) }
                rows[row] += [mse[row].percent, mad[row].percent, mape[row].percent].map { $0.map(Cell.number) ?? .missing }
            }
        }
        return .init(section: section, title: title, headers: headers, rows: rows)
    }

    private static func shares(_ values: [Double], weights: [Double], levels: [Double], cancellation: () throws -> Void) throws -> [Cutoff] {
        let total = values.filter { $0 >= 0 }.reduce(0, +)
        let totalWeight = weights.reduce(0, +)
        let eligibleWeight = values.indices.reduce(0.0) { $0 + (values[$1] >= 0 ? weights[$1] : 0) }
        guard total.isFinite, totalWeight.isFinite, values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let order = try descendingOrder(values, cancellation: cancellation)
        var cursor = 0
        var weight = 0.0
        var contribution = 0.0
        return try levels.map { level in
            if level == 100 { return .init(count: values.count, weight: totalWeight, percent: 100) }
            guard total > 0, eligibleWeight > 0 else { return .init(count: 0, weight: nil, percent: nil) }
            while cursor < order.count, 100 * weight / eligibleWeight < level {
                if cursor.isMultiple(of: 4096) { try cancellation() }
                let index = order[cursor]
                guard values[index] >= 0 else { break }
                weight += weights[index]
                contribution += values[index]
                cursor += 1
            }
            return .init(count: cursor, weight: weight, percent: 100 * contribution / total)
        }
    }

    // Native PermutationSort partitions from both ends before reversing the result.
    // Its order within ties matters when cumulative case weights determine the cutoff.
    private static func descendingOrder(_ values: [Double], cancellation: () throws -> Void) throws -> [Int] {
        var order = Array(values.indices)
        var pending = [(0, order.count - 1)]
        while let (lower, upper) = pending.popLast() {
            guard lower < upper else { continue }
            try cancellation()
            if lower > 0, upper - lower < 11 {
                for index in (lower + 1)...upper {
                    let item = order[index]
                    var position = index
                    while position > 0, values[order[position - 1]] > values[item] {
                        order[position] = order[position - 1]
                        position -= 1
                    }
                    order[position] = item
                }
                continue
            }

            let middle = lower + (upper - lower) / 2
            if values[order[lower]] > values[order[middle]] { order.swapAt(lower, middle) }
            if values[order[middle]] > values[order[upper]] {
                order.swapAt(middle, upper)
                if values[order[lower]] > values[order[middle]] { order.swapAt(lower, middle) }
            }
            let pivot = values[order[middle]]
            var left = lower, right = upper
            while true {
                repeat { right -= 1 } while right > 0 && values[order[right]] > pivot
                repeat { left += 1 } while left < values.count - 1 && values[order[left]] < pivot
                if left > right { break }
                order.swapAt(left, right)
            }
            if right - lower > upper - left {
                pending.append((lower, right))
                pending.append((left, upper))
            } else {
                pending.append((left, upper))
                pending.append((lower, right))
            }
        }
        return order.reversed()
    }
}
