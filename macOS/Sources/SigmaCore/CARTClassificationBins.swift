import Foundation

enum CARTClassificationBins {
    static func assignments(for weights: [Double], maximumGroups: Int,
                            cancellation: () throws -> Void = {}) throws -> [Int] {
        guard weights.count > maximumGroups else { return Array(weights.indices) }
        let totalWeight = weights.reduce(0, +)
        let target = totalWeight / Double(maximumGroups)
        let (size, remainder) = weights.count.quotientAndRemainder(dividingBy: maximumGroups)
        let equalCounts = (0..<maximumGroups).flatMap { group in
            repeatElement(group, count: size + (group < remainder ? 1 : 0))
        }
        guard target.isFinite, target > 0 else { return equalCounts }

        func groupWeights(_ assignments: [Int]) -> [Double] {
            var result = Array(repeating: 0.0, count: maximumGroups)
            for (index, group) in assignments.enumerated() {
                result[group] += weights[index]
            }
            return result
        }

        func squaredError(_ sums: [Double]) -> Double {
            sums.reduce(0) { error, weight in
                let deviation = weight - target
                return error + deviation * deviation
            }
        }

        var groups = weightedStart(weights, totalWeight: totalWeight, target: target, limit: maximumGroups)
        var bestError = squaredError(groupWeights(groups))
        // Minitab uses weights from the equal-count seed for the first adjustment pass.
        var sums = groupWeights(equalCounts)
        if squaredError(sums) < bestError { groups = equalCounts }
        groups[groups.count - 1] = maximumGroups - 1
        let minimumWeight = 0.5 * min(0.5, weights.min() ?? 0.5)
        var nearTieAssignments = Set<[Int]>()

        func shiftSeries(_ positions: StrideTo<Int>, by offset: Int) throws -> Bool {
            var trial = groups
            let edge = offset < 0 ? 0 : maximumGroups - 1
            var started = false
            var changed = false
            for index in positions {
                if index.isMultiple(of: 4096) { try cancellation() }
                let source = trial[index]
                guard started || source != edge else { continue }
                started = true
                let destination = source + offset
                trial[index] = destination
                sums[source] -= weights[index]
                sums[destination] += weights[index]
                guard sums[source] > minimumWeight else { continue }
                let error = squaredError(sums)
                if error < bestError {
                    groups = trial
                    bestError = error
                    changed = true
                }
            }
            sums = groupWeights(groups)
            return changed
        }

        while true {
            try cancellation()
            let previousError = bestError
            var moved = false
            for index in 1..<(groups.count - 1) {
                if index.isMultiple(of: 4096) { try cancellation() }
                let source = groups[index]
                let destination: Int
                if groups[index - 1] == source, source < groups[index + 1] {
                    destination = source + 1
                } else if groups[index - 1] < source, source == groups[index + 1] {
                    destination = source - 1
                } else {
                    continue
                }
                sums[source] -= weights[index]
                sums[destination] += weights[index]
                let error = squaredError(sums)
                if error < bestError {
                    groups[index] = destination
                    bestError = error
                    moved = true
                } else {
                    sums[source] += weights[index]
                    sums[destination] -= weights[index]
                }
            }
            if !moved {
                moved = try shiftSeries(stride(from: 1, to: groups.count, by: 1), by: -1)
            }
            if !moved {
                moved = try shiftSeries(stride(from: groups.count - 2, to: 0, by: -1), by: 1)
            }
            guard moved else { break }
            // Repeated assignments at floating-point ties can leave Minitab alternating between two states.
            if previousError - bestError <= 8 * previousError.ulp {
                guard nearTieAssignments.insert(groups).inserted else { break }
            } else {
                nearTieAssignments.removeAll(keepingCapacity: true)
            }
        }

        var result = groups
        var group = 0
        for index in groups.indices.dropFirst() {
            if groups[index] > groups[index - 1] { group += 1 }
            result[index] = group
        }
        return result
    }

    private static func weightedStart(_ weights: [Double], totalWeight: Double, target: Double, limit: Int) -> [Int] {
        var remainingWeight = totalWeight
        var remainingGroups = limit
        for weight in weights where weight >= target {
            remainingWeight -= weight
            remainingGroups -= 1
        }
        let lightTarget = remainingWeight / Double(max(1, remainingGroups))
        var lightPrefix = 0.0
        var groupWeight = 0.0
        var group = 0
        var boundary = 1
        var assignments = Array(repeating: limit - 1, count: weights.count)
        for (index, weight) in weights.enumerated() {
            if weight >= target {
                if groupWeight > 0, group < limit - 1 { group += 1 }
                guard group < limit - 1 else { break }
                assignments[index] = group
                group += 1
                groupWeight = 0
                continue
            }

            var weightToAdd = weight
            var midpoint = lightPrefix + 0.5 * weight
            if midpoint > Double(boundary) * lightTarget, boundary < remainingGroups - 2 {
                guard group < limit - 1 else { break }
                if groupWeight == 0 {
                    assignments[index] = group
                    group += 1
                    lightPrefix += weight
                    midpoint = lightPrefix
                    weightToAdd = 0
                } else {
                    group += 1
                    assignments[index] = group
                }
                groupWeight = 0
                while midpoint > Double(boundary) * lightTarget, boundary < remainingGroups - 2 {
                    boundary += 1
                }
            } else {
                assignments[index] = group
            }
            lightPrefix += weightToAdd
            groupWeight += weightToAdd
        }
        return assignments
    }
}
