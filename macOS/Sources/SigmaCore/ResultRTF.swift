import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ResultRTF {
    public enum Block: Sendable {
        case text(String)
        case preformatted(String)
        case table([[String]])
        case headedTable(headers: [String], rows: [[String]])
        case image(Data)
    }

    public static func encode(_ blocks: [Block]) throws -> Data {
        var remaining = 32 * 1024 * 1024
        func claim(_ count: Int) throws {
            guard count <= remaining else { throw SigmaError.invalid("Результат слишком велик для экспорта в RTF.") }
            remaining -= count
        }
        func claimText(_ text: String) throws {
            for unit in text.utf16 {
                let length: Int
                switch unit {
                case 0x5c, 0x7b, 0x7d: length = 2
                case 0x09: length = 5
                case 0x0a, 0x0d: length = 6
                case 0x20...0x7e: length = 1
                default: length = 3 + String(Int16(bitPattern: unit)).utf8.count
                }
                try claim(length)
            }
        }
        try claim(192)
        for block in blocks {
            switch block {
            case .text(let text), .preformatted(let text):
                try claim(24); try claimText(text)
            case .table(let rows), .headedTable(_, let rows):
                let headers: [String]?
                if case .headedTable(let values, _) = block { headers = values } else { headers = nil }
                guard let width = headers?.count ?? rows.first?.count, (1...9360).contains(width),
                      rows.allSatisfy({ $0.count == width }) else {
                    throw SigmaError.invalid("Таблица результата должна быть прямоугольной и непустой.")
                }
                let parts = bands(width: width, rows: rows)
                for (index, columns) in parts.enumerated() {
                    try claim(32)
                    if parts.count > 1 {
                        try claimText(bandLabel(index: index, count: parts.count, columns: columns))
                    }
                    if headers != nil || parts.count > 1 {
                        try claim(32 + (columns.count + 1) * 32)
                        if parts.count > 1 { try claimText("№ строки") }
                        for column in columns { try claimText(headers?[column] ?? "Столбец \(column + 1)") }
                    }
                    for (rowIndex, row) in rows.enumerated() {
                        try claim(32 + (columns.count + (parts.count > 1 ? 1 : 0)) * 32)
                        if parts.count > 1 { try claimText("Строка \(rowIndex + 1)") }
                        for column in columns { try claimText(row[column]) }
                    }
                }
            case .image(let data):
                guard data.count <= 16 * 1024 * 1024 else { throw SigmaError.invalid("PNG графика слишком велик.") }
                try claim(200 + data.count * 2)
            }
        }
        // Letter with one-inch margins leaves 9360 × 12960 twips for tables and graphs.
        var document = "{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Helvetica;}{\\f1\\fmodern Courier;}}\\paperw12240\\paperh15840\\margl1440\\margr1440\\margt1440\\margb1440\\uc1\\f0\\fs20\n"
        var remainingPixels = 32_000_000
        for block in blocks {
            switch block {
            case .preformatted(let text):
                document += "{\\pard\\f1 " + escape(text) + "\\par}\n"
            case .text(let text):
                document += "\\pard " + escape(text) + "\\par\n"
            case .table(let rows), .headedTable(_, let rows):
                let headers: [String]?
                if case .headedTable(let values, _) = block { headers = values } else { headers = nil }
                guard let width = headers?.count ?? rows.first?.count, (1...9360).contains(width),
                      rows.allSatisfy({ $0.count == width }) else {
                    throw SigmaError.invalid("Таблица результата должна быть прямоугольной и непустой.")
                }
                let parts = bands(width: width, rows: rows)
                for (index, columns) in parts.enumerated() {
                    if index > 0 { document += "\\page\n" }
                    if parts.count > 1 {
                        document += "\\pard " + escape(bandLabel(index: index, count: parts.count, columns: columns)) + "\\par\n"
                    }
                    // Share the printable width by content, keeping the same stops for every row.
                    var weights = columns.map { column in
                        // In split tables, short counts must leave room for full-precision estimates.
                        let heading = headers?[column].prefix(20).count ?? 0
                        var length = parts.count > 1 ? max(4, heading + 2) : max(7, heading)
                        for row in rows {
                            length = max(length, row[column].prefix(20).count)
                            if length == 20 { break }
                        }
                        return length
                    }
                    if parts.count > 1 { weights.insert(8 + String(rows.count).count, at: 0) }
                    let total = weights.reduce(0, +)
                    var offset = 0
                    var stops = ""
                    for weight in weights {
                        offset += weight
                        stops += "\\cellx\(offset * 9360 / total)"
                    }
                    if headers != nil || parts.count > 1 {
                        document += "\\trowd\\trhdr\\trgaph30"
                        document += stops
                        document += "\n"
                        if parts.count > 1 { document += "\\intbl " + escape("№ строки") + "\\cell " }
                        for column in columns { document += "\\intbl " + escape(headers?[column] ?? "Столбец \(column + 1)") + "\\cell " }
                        document += "\\row\n"
                    }
                    for (rowIndex, row) in rows.enumerated() {
                        document += "\\trowd\\trgaph30"
                        document += stops
                        document += "\n"
                        if parts.count > 1 { document += "\\intbl " + escape("Строка \(rowIndex + 1)") + "\\cell " }
                        for column in columns { document += "\\intbl " + escape(row[column]) + "\\cell " }
                        document += "\\row\n"
                    }
                    document += "\\pard\\par\n"
                }
            case .image(let data):
                guard data.count <= 16 * 1024 * 1024,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetType(source) == UTType.png.identifier as CFString,
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int,
                      width > 0, height > 0, width <= 16_000_000 / height,
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                    throw SigmaError.invalid("Не удалось прочитать PNG графика.")
                }
                guard width <= remainingPixels / height else { throw SigmaError.invalid("Общий размер графиков слишком велик для RTF.") }
                guard CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw SigmaError.invalid("Не удалось прочитать PNG графика.") }
                remainingPixels -= width * height
                let scale = min(15.0, 9360.0 / Double(width), 12960.0 / Double(height))
                let goalWidth = max(1, Int((Double(width) * scale).rounded()))
                let goalHeight = max(1, Int((Double(height) * scale).rounded()))
                document += "{\\pict\\pngblip\\picw\(width)\\pich\(height)\\picwgoal\(goalWidth)\\pichgoal\(goalHeight) "
                let digits = Array("0123456789abcdef".utf8)
                var hex = [UInt8](); hex.reserveCapacity(data.count * 2)
                for byte in data { hex.append(digits[Int(byte >> 4)]); hex.append(digits[Int(byte & 15)]) }
                document += String(decoding: hex, as: UTF8.self) + "}\\par\n"
            }
        }
        document += "}"
        return Data(document.utf8)
    }

    private static func bands(width: Int, rows: [[String]]) -> [[Int]] {
        let longValues = width > 7 && rows.contains { row in row.contains { $0.prefix(13).count == 13 } }
        let step = longValues ? 5 : 7
        if width <= step + 1 { return [Array(0..<width)] }
        return stride(from: 1, to: width, by: step).map { first in
            [0] + Array(first..<min(first + step, width))
        }
    }

    private static func bandLabel(index: Int, count: Int, columns: [Int]) -> String {
        "Часть \(index + 1) из \(count) · столбец 1 и столбцы \(columns[1] + 1)–\(columns.last! + 1)"
    }

    private static func escape(_ text: String) -> String {
        var result = ""
        for unit in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").utf16 {
            switch unit {
            case 0x5c, 0x7b, 0x7d: result += "\\" + String(UnicodeScalar(unit)!)
            case 0x09: result += "\\tab "
            case 0x0a: result += "\\line "
            case 0x20...0x7e: result += String(UnicodeScalar(unit)!)
            default: result += "\\u\(Int16(bitPattern: unit))?"
            }
        }
        return result
    }
}
