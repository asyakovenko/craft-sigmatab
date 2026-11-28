import Foundation

enum LegacyMinitabCompression {
    private struct Bits {
        let data: Data
        var cursor = 64

        mutating func read(_ width: Int) throws -> Int {
            guard width >= 0, width <= 16, cursor <= data.count * 8 - width else { throw LegacyMinitabFormat.invalid }
            var result = 0
            var rest = width
            while rest > 0 {
                let start = cursor % 8
                let count = min(rest, 8 - start)
                let part = Int(data[cursor / 8]) >> (8 - start - count) & ((1 << count) - 1)
                result = result << count | part
                cursor += count
                rest -= count
            }
            return result
        }
    }

    private struct Huffman {
        let constant: Int?
        let counts: [Int]
        let symbols: [Int]

        init(constant: Int) {
            self.constant = constant
            counts = []
            symbols = []
        }

        init(lengths: [Int]) throws {
            constant = nil
            var counts = Array(repeating: 0, count: 17)
            var groups = Array(repeating: [Int](), count: 17)
            for (symbol, length) in lengths.enumerated() where length > 0 {
                guard length <= 16 else { throw LegacyMinitabFormat.invalid }
                counts[length] += 1
                groups[length].append(symbol)
            }
            guard (1...16).reduce(0, { $0 + (counts[$1] << (16 - $1)) }) == 1 << 16 else {
                throw LegacyMinitabFormat.invalid
            }
            self.counts = counts
            symbols = groups.flatMap { $0 }
        }

        func decode(_ bits: inout Bits) throws -> Int {
            if let constant { return constant }
            var code = 0
            var first = 0
            var offset = 0
            for size in 1...16 {
                code = try (code << 1) | bits.read(1)
                let count = counts[size]
                if code >= first, code - first < count { return symbols[offset + code - first] }
                offset += count
                first = (first + count) << 1
            }
            throw LegacyMinitabFormat.invalid
        }
    }

    static func expand(_ bytes: Data) throws -> Data {
        let level = try bytes.legacyWord(0)
        let length = try bytes.legacyWord(4)
        guard length == bytes.count - 8 else { throw LegacyMinitabFormat.invalid }
        if level == Int(UInt32.max) { return try bytes.legacySlice(8, count: length) }
        guard (1...4).contains(level) else { throw LegacyMinitabFormat.invalid }
        let windowSize = 1 << (level + 10)
        var bits = Bits(data: bytes)
        var expanded: [UInt8] = []
        while expanded.count <= WorkbookReading.maxInflated {
            let count = try bits.read(16)
            guard count > 0 else { throw LegacyMinitabFormat.invalid }
            let lengths = try readPositions(&bits, limit: 19, skipAfter: 3)
            let literals = try readLiterals(&bits, lengths: lengths)
            let distances = try readPositions(&bits, limit: 15)
            for _ in 0..<count {
                let symbol = try literals.decode(&bits)
                if symbol == 510 { return Data(expanded) }
                if symbol < 256 {
                    guard expanded.count < WorkbookReading.maxInflated else { throw LegacyMinitabFormat.invalid }
                    expanded.append(UInt8(symbol))
                } else {
                    let category = try distances.decode(&bits)
                    let back = try category == 0 ? 1 : (1 << (category - 1)) + bits.read(category - 1) + 1
                    let copies = symbol - 253
                    guard back <= windowSize, copies <= WorkbookReading.maxInflated - expanded.count else {
                        throw LegacyMinitabFormat.invalid
                    }
                    for _ in 0..<copies {
                        expanded.append(back <= expanded.count ? expanded[expanded.count - back] : 0)
                    }
                }
            }
        }
        throw LegacyMinitabFormat.invalid
    }

    private static func readPositions(_ bits: inout Bits, limit: Int, skipAfter: Int? = nil) throws -> Huffman {
        let count = try bits.read(5)
        guard count <= limit else { throw LegacyMinitabFormat.invalid }
        if count == 0 {
            let symbol = try bits.read(5)
            guard symbol < limit else { throw LegacyMinitabFormat.invalid }
            return Huffman(constant: symbol)
        }
        var lengths: [Int] = []
        while lengths.count < count {
            var length = try bits.read(3)
            if length == 7 {
                while try bits.read(1) != 0 {
                    length += 1
                    guard length <= 16 else { throw LegacyMinitabFormat.invalid }
                }
            }
            lengths.append(length)
            if lengths.count == skipAfter {
                lengths += Array(repeating: 0, count: try bits.read(2))
            }
        }
        guard lengths.count <= limit else { throw LegacyMinitabFormat.invalid }
        return try Huffman(lengths: lengths)
    }

    private static func readLiterals(_ bits: inout Bits, lengths: Huffman) throws -> Huffman {
        let count = try bits.read(9)
        if count == 0 { return Huffman(constant: try bits.read(9)) }
        var values: [Int] = []
        while values.count < count {
            let code = try lengths.decode(&bits)
            switch code {
            case 0: values.append(0)
            case 1: values += Array(repeating: 0, count: try bits.read(4) + 3)
            case 2: values += Array(repeating: 0, count: try bits.read(9) + 20)
            default: values.append(code - 2)
            }
            guard values.count <= count else { throw LegacyMinitabFormat.invalid }
        }
        return try Huffman(lengths: values)
    }
}
