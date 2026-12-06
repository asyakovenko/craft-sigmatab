enum CARTHoldout {
    static func testRows(count: Int, fraction: Double, seed: Int, cancellation: () throws -> Void) throws -> [Int] {
        let testFraction = fraction / ((1 - fraction) + fraction)
        let trainCount = max(1, Int(Double(count) * (1 - testFraction) + 0.5))
        let testCount = min(count - trainCount, Int(Double(count) * testFraction + 0.5))
        guard testCount > 0 else {
            throw SigmaError.invalid("Увеличьте долю тестовой выборки CART, чтобы в неё вошла хотя бы одна строка.")
        }
        var order = Array(0..<count)
        var generator = MersenneTwister(seed: seed)
        for end in stride(from: count - 1, through: 1, by: -1) {
            if end.isMultiple(of: 4096) { try cancellation() }
            let index = Int(generator.next() % UInt32(end + 1))
            order.swapAt(end, index)
        }
        try cancellation()
        return order[trainCount..<(trainCount + testCount)].sorted()
    }

    static func legacyTestRows(count: Int, fraction: Double, seed: Int, cancellation: () throws -> Void) throws -> [Int] {
        // TreeNet and MARS seed only the legacy sampler's first component.
        var state = seed > 30_000 ? seed % 30_000 : seed
        let trainingFraction = 1 - fraction / ((1 - fraction) + fraction)
        var testRows: [Int] = []
        for row in 0..<count {
            if row.isMultiple(of: 4096) { try cancellation() }
            state = state * 171 % 30_269
            let draw = Float(state) / 30_269
            if Double(draw) > trainingFraction { testRows.append(row) }
        }
        try cancellation()
        return testRows
    }

    struct MersenneTwister {
        private static let size = 624
        private var state: [UInt32]
        private var position = Self.size

        init(seed: Int) {
            let seed = UInt32(truncatingIfNeeded: seed)
            var values = [seed == 0 ? 5_489 : seed]
            values.reserveCapacity(Self.size)
            for index in 1..<Self.size {
                let previous = values[index - 1]
                values.append(1_812_433_253 &* (previous ^ (previous >> 30)) &+ UInt32(index))
            }
            state = values
        }

        mutating func unitInterval() -> Double {
            let low = UInt64(next() >> 11)
            let high = UInt64(next()) << 21
            return Double(high + low) / 9_007_199_254_740_992
        }

        mutating func next() -> UInt32 {
            if position == Self.size {
                for index in state.indices {
                    let merged = (state[index] & 0x8000_0000) | (state[(index + 1) % Self.size] & 0x7fff_ffff)
                    let correction: UInt32 = merged & 1 == 0 ? 0 : 0x9908_b0df
                    state[index] = state[(index + 397) % Self.size] ^ (merged >> 1) ^ correction
                }
                position = 0
            }
            var value = state[position]
            position += 1
            value ^= value >> 11
            value ^= (value << 7) & 0x9d2c_5680
            value ^= (value << 15) & 0xefc6_0000
            return value ^ (value >> 18)
        }
    }
}
