import Foundation

public enum ResultTableExport {
    /// Converts one table already selected for display. It does not select tables from an analysis.
    public static func blocks(for table: MinitabProjectTable, missing: String = "—", hidesUpperTriangle: Bool = false, wrapsStemLeaves: Bool = false) throws -> [ResultRTF.Block] {
        try table.validate()
        var blocks: [ResultRTF.Block] = []
        if let section = table.section { blocks.append(.text(section)) }
        if let title = table.title { blocks.append(.text(title)) }
        blocks.append(.headedTable(headers: table.headers, rows: table.rows.enumerated().map { index, row in
            row.enumerated().map { column, cell in
                if hidesUpperTriangle && column > index + 1 { return "" }
                let value = cell == .missing ? missing : cell.text
                // Long unbroken leaves otherwise run off the page in HTML readers.
                guard wrapsStemLeaves, column == 2, value.utf8.count > 30,
                      value.utf8.allSatisfy({ (48...57).contains($0) }) else { return value }
                let bytes = Array(value.utf8)
                return stride(from: 0, to: bytes.count, by: 30).map {
                    String(decoding: bytes[$0..<min($0 + 30, bytes.count)], as: UTF8.self)
                }.joined(separator: "\u{200B}")
            }
        }))
        return blocks
    }
}
