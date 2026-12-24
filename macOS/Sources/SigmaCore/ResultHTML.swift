import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ResultHTML {
    public typealias Block = ResultRTF.Block

    static func escapedUTF8Length(_ value: String, limit: Int) throws -> Int {
        var length = 0
        for byte in value.utf8 {
            let amount: Int
            switch byte {
            case 38: amount = 5
            case 60, 62: amount = 4
            case 34: amount = 6
            case 39: amount = 5
            default: amount = 1
            }
            guard length <= limit, amount <= limit - length else {
                throw SigmaError.invalid("Результат слишком велик для экспорта в HTML.")
            }
            length += amount
        }
        return length
    }

    public static func encode(_ blocks: [Block]) throws -> Data {
        let limit = 32 * 1024 * 1024
        var output = Data()
        var remainingPixels = 32_000_000
        func append(_ text: String) throws {
            guard text.utf8.count <= limit - output.count else {
                throw SigmaError.invalid("Результат слишком велик для экспорта в HTML.")
            }
            output.append(contentsOf: text.utf8)
        }
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
        }
        func appendEscaped(_ value: String) throws {
            _ = try escapedUTF8Length(value, limit: limit - output.count)
            try append(escape(value))
        }
        try append("<!doctype html><html lang=\"ru\"><head><meta charset=\"utf-8\"><title>Результат</title></head><body>\n")
        for block in blocks {
            switch block {
            case .preformatted(let value):
                try append("<pre style=\"overflow-x:auto\"><span>")
                try appendEscaped(value)
                try append("</span></pre>\n")
            case .text(let value):
                try append("<p style=\"white-space:pre-wrap\">")
                try appendEscaped(value)
                try append("</p>\n")
            case .table(let rows), .headedTable(_, let rows):
                let headers: [String]?
                if case .headedTable(let values, _) = block { headers = values } else { headers = nil }
                guard let width = headers?.count ?? rows.first?.count, width > 0, width <= 9360,
                      rows.allSatisfy({ $0.count == width }) else {
                    throw SigmaError.invalid("Таблица результата должна быть прямоугольной и непустой.")
                }
                let bands: [[Int]] = width <= 4 ? [Array(0..<width)] :
                    stride(from: 1, to: width, by: 3).map { [0] + Array($0..<min($0 + 3, width)) }
                for (index, columns) in bands.enumerated() {
                    let wide = bands.count > 1
                    if wide {
                        try append("<p>Часть \(index + 1) из \(bands.count) · столбец 1 и столбцы \(columns[1] + 1)–\(columns.last! + 1)</p>\n")
                    }
                    try append("<table>\n")
                    if headers != nil || wide {
                        try append("<thead><tr>")
                        if wide { try append("<th scope=\"col\" style=\"white-space:pre-wrap\">№ строки</th>") }
                        for column in columns {
                            try append("<th scope=\"col\" style=\"white-space:pre-wrap\">")
                            try appendEscaped(headers?[column] ?? "Столбец \(column + 1)")
                            try append("</th>")
                        }
                        try append("</tr></thead>\n")
                    }
                    for (rowIndex, row) in rows.enumerated() {
                        try append("<tr>")
                        if wide { try append("<td style=\"white-space:pre-wrap\">Строка \(rowIndex + 1)</td>") }
                        for column in columns {
                            try append("<td style=\"white-space:pre-wrap\">")
                            try appendEscaped(row[column])
                            try append("</td>")
                        }
                        try append("</tr>\n")
                    }
                    try append("</table>\n")
                }
            case .image(let data):
                guard data.count <= 16 * 1024 * 1024,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetType(source) == UTType.png.identifier as CFString,
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int,
                      width > 0, height > 0, width <= 16_000_000 / height,
                      width <= remainingPixels / height,
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
                      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
                    throw SigmaError.invalid("Не удалось прочитать PNG графика.")
                }
                remainingPixels -= width * height
                // Writer ignores max-width. Match the 6.5-inch RTF print area at 96 dpi.
                let layout = "width:auto;max-width:100%;height:auto;aspect-ratio:\(width)/\(height)"
                try append("<img alt=\"График\" width=\"\(min(width, 624))\" style=\"\(layout)\" src=\"data:image/png;base64," + data.base64EncodedString() + "\">\n")
            }
        }
        try append("</body></html>\n")
        return output
    }
}
