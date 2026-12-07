import Compression
import Foundation
import os

/// Stores large tree lists without repeating the JSON keys of every node in the project file.
@propertyWrapper
struct BoostingTreeArchive: Codable, Equatable, Sendable {
    static let budgetKey = CodingUserInfoKey(rawValue: "CraftSigmaTab.BoostingTreeArchiveBudget")!

    final class Budget: Sendable {
        static let maximumBytes = 2 * WorkbookReading.maxInflated
        private let bytes = OSAllocatedUnfairLock(initialState: maximumBytes)

        var remaining: Int { bytes.withLock { $0 } }

        func reserve(_ count: Int) -> Bool {
            bytes.withLock { remaining in
                guard (0...remaining).contains(count) else { return false }
                remaining -= count
                return true
            }
        }
    }

    private static let invalidPacked = SigmaError.invalid(
        "Не удалось распаковать сохранённые деревья. Проверьте целостность и размер проекта."
    )

    private struct Packed: Codable {
        let expandedBytes: Int
        let lzfse: Data
    }

    var wrappedValue: [CARTRegression.StoredBoostingTree]

    init(wrappedValue: [CARTRegression.StoredBoostingTree]) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let packed = try? container.decode(Packed.self) {
            guard (1...WorkbookReading.maxInflated).contains(packed.expandedBytes),
                  !packed.lzfse.isEmpty, packed.lzfse.count < packed.expandedBytes,
                  let budget = decoder.userInfo[Self.budgetKey] as? Budget,
                  budget.reserve(packed.expandedBytes) else {
                throw Self.invalidPacked
            }
            // Provide one extra byte so expansion past the declared size is detectable.
            var raw = Data(count: packed.expandedBytes + 1)
            let decodedCount = raw.withUnsafeMutableBytes { output in
                packed.lzfse.withUnsafeBytes { input in
                    compression_decode_buffer(output.bindMemory(to: UInt8.self).baseAddress!, output.count,
                                              input.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                              nil, COMPRESSION_LZFSE)
                }
            }
            guard decodedCount == packed.expandedBytes else { throw Self.invalidPacked }
            raw.removeLast()
            wrappedValue = try JSONDecoder().decode([CARTRegression.StoredBoostingTree].self, from: raw)
        } else {
            wrappedValue = try container.decode([CARTRegression.StoredBoostingTree].self)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        guard let budget = encoder.userInfo[Self.budgetKey] as? Budget,
              wrappedValue.reduce(0, { $0 + $1.nodeCount }) >= 1_024 else {
            try container.encode(wrappedValue)
            return
        }
        let treeEncoder = JSONEncoder()
        treeEncoder.outputFormatting = .sortedKeys
        let raw = try treeEncoder.encode(wrappedValue)
        guard (256 * 1_024...WorkbookReading.maxInflated).contains(raw.count),
              raw.count <= budget.remaining else {
            try container.encode(wrappedValue)
            return
        }
        // JSON stores Data as base64. Reserve room for that overhead and the envelope.
        var compressed = Data(count: (raw.count - 128) * 3 / 4)
        let compressedCount = compressed.withUnsafeMutableBytes { output in
            raw.withUnsafeBytes { input in
                compression_encode_buffer(output.bindMemory(to: UInt8.self).baseAddress!, output.count,
                                          input.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_LZFSE)
            }
        }
        guard compressedCount > 0, budget.reserve(raw.count) else {
            try container.encode(wrappedValue)
            return
        }
        compressed.removeSubrange(compressedCount..<compressed.count)
        try container.encode(Packed(expandedBytes: raw.count, lzfse: compressed))
    }
}
