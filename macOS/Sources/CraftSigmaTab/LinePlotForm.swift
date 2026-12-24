import Foundation
import SigmaCore

struct LinePlotForm {
    enum Layout: String, CaseIterable {
        case summary = "Показатель по категориям"
        case rows = "Ряд в каждой строке"
        case columns = "Ряд в каждом столбце"
    }

    enum Percent: String, CaseIterable {
        case none = "Исходные значения"
        case total = "Процент от общего"
        case category = "Процент внутри категории"
    }

    var layout = Layout.summary
    var responses = Set<String>()
    var x: String?
    var group: String?
    var panel: String?
    var frequency: String?
    var statistic = ColumnStatistic.mean.rawValue
    var first = ""
    var second = ""
    var connect = true
    var symbols = true
    var legend = true
    var overlay = false
    var omitMissing = false
    var omitEmpty = false
    var percent = Percent.none

    func candidates(in sheet: Worksheet) -> [Column] {
        let kinds = [ColumnStatistic.total.rawValue, ColumnStatistic.present.rawValue, ColumnStatistic.missing.rawValue, "PEQUAL"]
        return sheet.columns.filter { (layout == .summary && kinds.contains(statistic) || $0.kind != .text) && $0.id != x }
    }

    mutating func sanitize(for sheet: Worksheet) {
        let ids = Set(sheet.columns.map(\.id))
        if let x, !ids.contains(x) { self.x = nil }
        if let group, !ids.contains(group) { self.group = nil }
        if let panel, !ids.contains(panel) { self.panel = nil }
        if let frequency, !sheet.columns.contains(where: { $0.id == frequency && $0.kind == .numeric }) {
            self.frequency = nil
        }
        responses.formIntersection(candidates(in: sheet).map(\.id))
    }

    func command(in sheet: Worksheet) throws -> [String] {
        let columns = candidates(in: sheet).filter { responses.contains($0.id) }
        guard !columns.isEmpty, connect || symbols else {
            throw SigmaError.invalid("Выберите столбцы графика и включите линии или символы.")
        }
        let variables = columns.map(\.id).joined(separator: " ")
        var lines: [String]
        if layout == .summary {
            guard let x, sheet.columns.contains(where: { $0.id == x }) else {
                throw SigmaError.invalid("Выберите столбец категорий для оси X.")
            }
            lines = ["LPLOT \(statistic)(\(variables))*\(x)"]
            if let group { lines.append("GROUP \(group)") }
            if let frequency { lines.append("FREQUENCY \(frequency)") }
            if overlay, columns.count > 1 { lines.append("OVERLAY") }
            if omitEmpty { lines.append("NOEMPTY") }
            if percent != .none { lines.append("PERCENT") }
            if percent == .category { lines.append("SLEVEL 1") }
            func argument(_ text: String) throws -> Double {
                guard let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
                      value.isFinite else { throw SigmaError.invalid("Проверьте значения для показателя графика.") }
                return value
            }
            if statistic == "PERCENTILE" { lines.append("PTILE \(try argument(first))") }
            if statistic == "PBETWEEN" { lines.append("PBETWEEN \(try argument(first)) \(try argument(second))") }
            if statistic == "PEQUAL" {
                let values = try first.split(separator: ",").map { token in
                    let value = token.trimmingCharacters(in: .whitespaces)
                    if columns.allSatisfy({ $0.kind == .text }) {
                        return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
                    }
                    guard columns.allSatisfy({ $0.kind != .text }) else {
                        throw SigmaError.invalid("Выберите однотипные столбцы для сравнения со значениями.")
                    }
                    return String(try argument(value))
                }
                lines.append("PEQUAL " + values.joined(separator: " "))
            }
        } else if layout == .columns, let x {
            lines = ["LPLOT (\(variables))*\(x)", "SUMMARIZED"]
        } else {
            lines = ["LPLOT \(variables)"]
            if layout == .rows { lines.append("ROWSERIES") }
            if let x { lines.append("LABEL \(x)") }
        }
        if let panel { lines.append("PANEL \(panel)") }
        if !legend { lines.append("NOLEGEND") }
        if omitMissing { lines.append("NOMISS") }
        if connect { lines.append("CONNECT") }
        if symbols { lines.append("SYMBOL") }
        return lines
    }
}
