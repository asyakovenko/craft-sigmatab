enum CARTClassificationFolds {
    static func assign(_ classes: [Double], count: Int, seed: Int, secondarySeed: UInt32 = 0,
                       cancellation: () throws -> Void) throws -> [[Int]] {
        if classes.count == count { return classes.indices.map { [$0] } }
        var order = try sortedRows(classes, cancellation: cancellation)
        var generator = Randomizer(seed: seed, secondarySeed: secondarySeed)
        let remainder = order.count % count
        if remainder > 0 {
            // Keep the complete groups balanced and assign the excess rows to the first folds.
            let middle = (order.count - remainder) / 2
            let range = middle..<(middle + remainder)
            var excess = Array(order[range])
            order.removeSubrange(range)
            generator.shuffle(&excess, in: excess.indices)
            order.append(contentsOf: excess.reversed())
        }
        for start in stride(from: 0, to: order.count - remainder, by: count) {
            try cancellation()
            generator.shuffle(&order, in: start..<(start + count))
        }
        var folds = Array(repeating: [Int](), count: count)
        for (position, row) in order.enumerated() {
            folds[position % count].append(row)
        }
        return folds
    }

    static func sortedRows<Value: Comparable>(_ values: [Value], cancellation: () throws -> Void) throws -> [Int] {
        var order = Array(values.indices)
        var pending = [(0, values.count - 1)]
        // The native permutation sort exchanges tied values during partitioning.
        while let (first, last) = pending.popLast() {
            guard first < last else { continue }
            try cancellation()
            if first > 0, last - first < 11 {
                for index in (first + 1)...last {
                    let row = order[index]
                    var position = index
                    while position > 0, values[order[position - 1]] > values[row] {
                        order[position] = order[position - 1]
                        position -= 1
                    }
                    order[position] = row
                }
                continue
            }
            let middle = (first + last) / 2
            if values[order[first]] > values[order[middle]] { order.swapAt(first, middle) }
            if values[order[middle]] > values[order[last]] {
                order.swapAt(middle, last)
                if values[order[first]] > values[order[middle]] { order.swapAt(first, middle) }
            }
            let pivot = values[order[middle]]
            var left = first, right = last
            while true {
                repeat { right -= 1 } while right > 0 && values[order[right]] > pivot
                repeat { left += 1 } while left < last && values[order[left]] < pivot
                if left > right { break }
                order.swapAt(left, right)
            }
            if right - first > last - left {
                pending.append((first, right))
                pending.append((left, last))
            } else {
                pending.append((left, last))
                pending.append((first, right))
            }
        }
        return order
    }

    private struct Randomizer {
        private var state: UInt32
        private var feedback: UInt32

        init(seed: Int, secondarySeed: UInt32) {
            state = UInt32(truncatingIfNeeded: seed) | 1
            feedback = secondarySeed == 0 ? 0 : (secondarySeed & 0x7ff) | 1
        }

        private mutating func draw() -> Float {
            state = state &* 69_069
            // TreeNet mixes in a second stream with lags of 15 and 17 bits.
            feedback ^= (feedback >> 15) & 0x1ffff
            feedback ^= (feedback & 0x7fff) << 17
            let bits = state ^ feedback
            // The native generator accumulates the base-64 digits in single precision.
            var result: Float = 0
            for shift in stride(from: 0, to: 30, by: 6) {
                result = (result + Float((bits >> shift) & 63)) / 64
            }
            return (result + Float(bits >> 30)) / 4
        }

        mutating func shuffle(_ rows: inout [Int], in range: Range<Int>) {
            // Even a singleton excess group consumes one draw.
            var size = range.count
            repeat {
                let index = Int(draw() * Float(size))
                rows.swapAt(range.lowerBound + size - 1, range.lowerBound + min(index, size - 1))
                size -= 1
            } while size > 1
        }
    }
}
