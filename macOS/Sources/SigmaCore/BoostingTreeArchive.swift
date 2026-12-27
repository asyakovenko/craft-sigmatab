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
        "Не удалось распаковать данные модели. Проверьте целостность и размер проекта."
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
        wrappedValue = try Self.decodePayload(from: decoder)
    }

    fileprivate static func decodePayload<T: Decodable>(from decoder: any Decoder) throws -> T {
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
            return try JSONDecoder().decode(T.self, from: raw)
        } else {
            return try container.decode(T.self)
        }
    }

    func encode(to encoder: any Encoder) throws {
        try Self.encodePayload(wrappedValue, to: encoder,
                               compress: wrappedValue.reduce(0, { $0 + $1.nodeCount }) >= 1_024)
    }

    fileprivate static func encodePayload<T: Encodable>(_ wrappedValue: T, to encoder: any Encoder,
                                                         compress: @autoclosure () -> Bool) throws {
        try Task.checkCancellation()
        var container = encoder.singleValueContainer()
        guard let budget = encoder.userInfo[Self.budgetKey] as? Budget, compress() else {
            try container.encode(wrappedValue)
            return
        }
        let payloadEncoder = JSONEncoder()
        payloadEncoder.outputFormatting = .sortedKeys
        let raw = try payloadEncoder.encode(wrappedValue)
        try Task.checkCancellation()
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

/// Preserve the original MPX bytes. Only use the packed form when base64 alone
/// would exceed the project limit, so previously writable files keep their format.
@propertyWrapper
struct ProjectCommandMembers: Codable, Equatable, Sendable {
    let wrappedValue: [String: Data]

    init(wrappedValue: [String: Data]) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: any Decoder) throws {
        wrappedValue = try BoostingTreeArchive.decodePayload(from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try BoostingTreeArchive.encodePayload(wrappedValue, to: encoder,
            compress: wrappedValue.values.reduce(0) { $0 + $1.count } >= WorkbookReading.maxFile * 3 / 4)
    }
}
