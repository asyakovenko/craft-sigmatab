import Foundation

enum LegacyMinitabFormat {
    static let invalid = SigmaError.invalid("Повреждённый или неподдерживаемый файл Minitab старого формата.")
}

extension Data {
    func legacyInteger<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) throws -> T {
        guard offset >= 0, offset <= count - MemoryLayout<T>.size else { throw LegacyMinitabFormat.invalid }
        return withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }

    func legacyWord(_ offset: Int) throws -> Int { Int(try legacyInteger(UInt32.self, at: offset)) }

    func legacySlice(_ offset: Int, count length: Int) throws -> Data {
        guard offset >= 0, length >= 0, offset <= count - length else { throw LegacyMinitabFormat.invalid }
        return subdata(in: offset..<(offset + length))
    }
}

struct MinitabCompoundStorage {
    private struct Entry {
        let name: String
        let type: UInt8
        let left: Int
        let right: Int
        let child: Int
        let start: Int
        let size: Int
    }

    private static let end = Int(UInt32.max - 1)
    private static let absent = Int(UInt32.max)
    private static let maxDirectoryEntries = 8_192
    private let data: Data
    private let sectorSize: Int
    private let fat: [Int]
    private let miniFAT: [Int]
    private let miniStream: Data
    private let entries: [String: Entry]

    var paths: [String] { entries.keys.sorted() }

    init(_ data: Data) throws {
        let invalid = LegacyMinitabFormat.invalid
        let major = try data.legacyInteger(UInt16.self, at: 26)
        let shift = try data.legacyInteger(UInt16.self, at: 30)
        guard data.count <= WorkbookReading.maxInflated, data.starts(with: [208, 207, 17, 224, 161, 177, 26, 225]),
              try data.legacyInteger(UInt16.self, at: 28) == 0xfffe,
              (major == 3 && shift == 9) || (major == 4 && shift == 12),
              try data.legacyInteger(UInt16.self, at: 32) == 6, try data.legacyWord(56) == 4096 else { throw invalid }
        let sectorSize = 1 << shift
        guard data.count >= sectorSize else { throw invalid }
        let count = (data.count - 1) / sectorSize
        let fatCount = try data.legacyWord(44)
        let difatCount = try data.legacyWord(72)
        guard (1...count).contains(fatCount), difatCount <= count else { throw invalid }
        func sector(_ i: Int) throws -> Data {
            guard (0..<count).contains(i) else { throw invalid }
            let offset = (i + 1) * sectorSize
            return try data.legacySlice(offset, count: min(sectorSize, data.count - offset))
        }
        func words(_ bytes: Data) throws -> [Int] {
            guard bytes.count.isMultiple(of: sectorSize) else { throw invalid }
            return try stride(from: 0, to: bytes.count, by: 4).map { try bytes.legacyWord($0) }
        }
        var locations = try (0..<109).map { try data.legacyWord(76 + $0 * 4) }
        locations.removeAll { $0 == Self.absent }
        var extensionSector = try data.legacyWord(68)
        var extensions = Set<Int>()
        for _ in 0..<difatCount {
            guard extensions.insert(extensionSector).inserted else { throw invalid }
            let items = try words(sector(extensionSector))
            extensionSector = items.last!
            locations += items.dropLast().filter { $0 != Self.absent }
            guard locations.count <= fatCount else { throw invalid }
        }
        guard locations.count == fatCount, Set(locations).count == fatCount, locations.allSatisfy({ (0..<count).contains($0) }),
              difatCount == 0 || extensionSector == Self.end else { throw invalid }
        let entriesPerSector = sectorSize / 4
        let fat = try locations.prefix((count + entriesPerSector - 1) / entriesPerSector).flatMap { try words(sector($0)) }
        let directory = try Self.chain(start: data.legacyWord(48), table: fat, capacity: count,
                                       sectorSize: sectorSize, expectedSize: nil, read: sector)
        guard directory.count.isMultiple(of: 128), directory.count <= 128 * Self.maxDirectoryEntries else {
            throw invalid
        }
        var indexed: [Entry] = []
        for offset in stride(from: 0, to: directory.count, by: 128) {
            let type = directory[offset + 66]
            let length = Int(try directory.legacyInteger(UInt16.self, at: offset + 64))
            var name = ""
            if type != 0 {
                guard [1, 2, 5].contains(type), (2...64).contains(length), length.isMultiple(of: 2),
                      try directory.legacyInteger(UInt16.self, at: offset + length - 2) == 0,
                      let decoded = String(data: try directory.legacySlice(offset, count: length - 2), encoding: .utf16LittleEndian),
                      !decoded.isEmpty, !decoded.contains("/"), !decoded.contains("\0") else { throw invalid }
                name = decoded.lowercased()
            }
            let rawSize = try directory.legacyInteger(UInt64.self, at: offset + 120)
            let streamSize = major == 3 ? rawSize & 0xffffffff : rawSize
            guard streamSize <= WorkbookReading.maxInflated else { throw invalid }
            indexed.append(Entry(name: name, type: type, left: try directory.legacyWord(offset + 68),
                                 right: try directory.legacyWord(offset + 72), child: try directory.legacyWord(offset + 76),
                                 start: try directory.legacyWord(offset + 116), size: Int(streamSize)))
        }
        guard let root = indexed.first, root.type == 5 else { throw invalid }
        let miniCount = try data.legacyWord(64)
        guard miniCount <= count else { throw invalid }
        let miniTable = try Self.chain(start: data.legacyWord(60), table: fat, capacity: count,
                                       sectorSize: sectorSize, expectedSize: miniCount * sectorSize, read: sector)
        var entries: [String: Entry] = [:]
        var seen: Set<Int> = [0]
        var todo = [(root.child, "")]
        while let (index, parent) = todo.popLast() {
            if index == Self.absent { continue }
            guard indexed.indices.contains(index), seen.insert(index).inserted else { throw invalid }
            let entry = indexed[index]
            let path = parent + entry.name
            guard path.utf8.count <= 2048 else { throw invalid }
            if entry.type == 1 {
                todo.append((entry.child, path + "/"))
            } else {
                guard entry.type == 2, entries.updateValue(entry, forKey: path) == nil else { throw invalid }
            }
            todo.append((entry.left, parent))
            todo.append((entry.right, parent))
        }
        self.data = data
        self.sectorSize = sectorSize
        self.fat = fat
        self.miniFAT = try words(miniTable)
        self.miniStream = try Self.chain(start: root.start, table: fat, capacity: count, sectorSize: sectorSize,
                                         expectedSize: root.size, read: sector)
        self.entries = entries
    }

    func read(_ path: String) throws -> Data {
        guard let target = entries[path] else { throw LegacyMinitabFormat.invalid }
        if target.size < 4096 {
            return try Self.chain(start: target.start, table: miniFAT, capacity: miniStream.count / 64,
                                  sectorSize: 64, expectedSize: target.size) { try miniStream.legacySlice($0 * 64, count: 64) }
        }
        return try Self.chain(start: target.start, table: fat, capacity: (data.count - 1) / sectorSize,
                              sectorSize: sectorSize, expectedSize: target.size) {
            let offset = ($0 + 1) * sectorSize
            return try data.legacySlice(offset, count: min(sectorSize, data.count - offset))
        }
    }

    private static func chain(start: Int, table: [Int], capacity: Int, sectorSize: Int,
                              expectedSize: Int?, read: (Int) throws -> Data) throws -> Data {
        let invalid = LegacyMinitabFormat.invalid
        let maximum = expectedSize.map { ($0 + sectorSize - 1) / sectorSize } ?? capacity
        guard maximum <= capacity else { throw invalid }
        if maximum == 0 {
            guard start == end || start == absent else { throw invalid }
            return Data()
        }
        var sector = start
        var visited = Set<Int>()
        var output = Data()
        while sector != end {
            guard (0..<capacity).contains(sector), table.indices.contains(sector), visited.count < maximum,
                  visited.insert(sector).inserted else { throw invalid }
            output.append(try read(sector))
            sector = table[sector]
        }
        if let expectedSize {
            guard visited.count == maximum, output.count >= expectedSize else { throw invalid }
            output.removeLast(output.count - expectedSize)
        }
        return output
    }
}
