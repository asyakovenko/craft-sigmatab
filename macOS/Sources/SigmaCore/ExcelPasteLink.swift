import Foundation

/// A saved Excel for Mac source, recovered from copied cell metadata.
public struct ExcelPasteLink: Sendable {
    public let file: URL
    public let worksheet: String
    public let range: String

    private static let invalid = SigmaError.invalid("Скопируйте ячейки из сохранённой книги XLSX в Microsoft Excel для Mac.")

    public init(link: Data, source: Data, descriptor: Data) throws {
        guard link.count <= 32_768, source.count <= 131_072, descriptor.count <= 32_768 else {
            throw Self.invalid
        }
        let fields = link.split(separator: 0, omittingEmptySubsequences: false)
        guard fields.count >= 4, fields[0].elementsEqual("Excel".utf8), fields[1].contains(91),
              fields.dropFirst(3).allSatisfy(\.isEmpty),
              let range = String(data: Data(fields[2]), encoding: .ascii),
              range.wholeMatch(of: #/(?:R[1-9][0-9]*)?C[1-9][0-9]*(?::(?:R[1-9][0-9]*)?C[1-9][0-9]*)?/#) != nil,
              (try? ExternalDataTransfer.Selection(excelRange: range)) != nil,
              let name = Self.descriptorName(descriptor), let separator = name.lastIndex(of: "!"),
              separator != name.startIndex, name[name.index(after: separator)...] == range,
              let path = Self.nativePath(source), path.hasPrefix("/"), !path.contains("\0") else {
            throw Self.invalid
        }

        let file = URL(fileURLWithPath: path).standardizedFileURL
        guard file.pathExtension.lowercased() == "xlsx",
              file.resolvingSymlinksInPath().pathExtension.lowercased() == "xlsx" else { throw Self.invalid }
        self.file = file
        self.worksheet = String(name[..<separator])
        self.range = range
    }

    private static func descriptorName(_ data: Data) -> String? {
        // The final OBJECTDESCRIPTOR field is the byte offset of dwSrcOfCopy.
        guard let size = u32(data, at: 0), size <= data.count,
              let start = u32(data, at: 48), start >= 52, start.isMultiple(of: 2), start < size else { return nil }
        let bytes = Array(data)
        for end in stride(from: start, to: size - 1, by: 2) where bytes[end] == 0 && bytes[end + 1] == 0 {
            return String(data: Data(bytes[start..<end]), encoding: .utf16LittleEndian)
        }
        return nil
    }

    private static func nativePath(_ data: Data) -> String? {
        let compositeFilePrefix: [UInt8] = [
            9, 3, 0, 0, 0, 0, 0, 0, 192, 0, 0, 0, 0, 0, 0, 70, 2, 0, 0, 0,
            3, 3, 0, 0, 0, 0, 0, 0, 192, 0, 0, 0, 0, 0, 0, 70, 0, 0
        ]
        guard data.starts(with: compositeFilePrefix), let ansiLength = u32(data, at: 38),
              (1...32_767).contains(ansiLength) else { return nil }
        let headerEnd = 42 + ansiLength
        let unicode = headerEnd + 24
        let bytes = Array(data)
        guard unicode + 4 <= bytes.count, bytes[headerEnd - 1] == 0,
              bytes[headerEnd..<headerEnd + 4].elementsEqual([255, 255, 173, 222]),
              let capacity = u32(data, at: unicode), capacity <= data.count - unicode - 4 else { return nil }

        var offset = unicode + 4
        let end = offset + capacity
        var result: String?
        while offset < end {
            guard end - offset >= 6, let length = u32(data, at: offset), length > 0,
                  length.isMultiple(of: 2), length <= end - offset - 6 else { return nil }
            // Excel for Mac uses key 7 for its POSIX path after the optional Windows path.
            if bytes[offset + 4] == 7, bytes[offset + 5] == 0 {
                guard result == nil,
                      let path = String(data: Data(bytes[offset + 6..<offset + 6 + length]),
                                        encoding: .utf16LittleEndian) else { return nil }
                result = path
            }
            offset += 6 + length
        }
        return result
    }

    private static func u32(_ data: Data, at offset: Int) -> Int? {
        guard offset >= 0, offset <= data.count - 4 else { return nil }
        return data.withUnsafeBytes {
            Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
        }
    }
}
