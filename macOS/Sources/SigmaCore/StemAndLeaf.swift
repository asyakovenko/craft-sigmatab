import Foundation

enum StemAndLeaf {
    static let title = "Стебель и листья"

    private struct Scale {
        let unit: Double
        let stride: Int

        init(increment: Double?, values: [Double]) throws {
            let step: Double
            if let increment {
                step = increment
            } else {
                let span = values.last! - values.first!
                let target = span > 0 ? span / (2 * sqrt(Double(values.count))) : max(1, abs(values[0]) / 10)
                guard target.isFinite, target > 0 else { throw Statistics.rangeError }
                let decade = pow(10.0, floor(log10(target)))
                let relative = target / decade
                let multiplier: Double = relative < 1.5 ? 1 : relative < 3.5 ? 2 : relative < 7.5 ? 5 : 10
                step = decade * multiplier
            }
            guard step > 0, step.isFinite else { throw Statistics.rangeError }
            let exponent = round(log10(step))
            let power = pow(10.0, exponent)
            if abs(step - power) <= step.ulp * 4 {
                unit = power / 10
                stride = 10
            } else {
                unit = pow(10.0, floor(log10(step)))
                let ratio = step / unit
                guard let width = Int(exactly: ratio.rounded()), [2, 5].contains(width),
                      abs(ratio - Double(width)) <= ratio.ulp * 4 else {
                    throw SigmaError.invalid("Для шага выберите 1, 2 или 5, умноженное на степень десяти.")
                }
                stride = width
            }
            guard unit.isFinite, unit > 0 else { throw Statistics.rangeError }
        }

        func position(_ value: Double) throws -> (row: Int, digit: UInt8) {
            let scaled = abs(value) / unit
            let nearest = scaled.rounded()
            let corrected = abs(scaled - nearest) <= scaled.ulp ? nearest : scaled
            guard let magnitude = Int(exactly: corrected.rounded(.down)), magnitude < Int.max else {
                throw Statistics.rangeError
            }
            let line = magnitude / stride
            return (value < 0 ? -line - 1 : line, UInt8(magnitude % 10) + 48)
        }
    }

    static func tables(column: Column, by: Column?, trim: Bool, increment: Double?,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        var groups: [Int: [Double]] = [:]
        for (index, cell) in column.values.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            guard let value = cell.number else { continue }
            var key = 0
            if let by {
                guard by.values.indices.contains(index), let number = by.values[index].number else { continue }
                guard let level = Int(exactly: number), (-10_000...10_000).contains(level) else {
                    throw SigmaError.invalid("Столбец BY должен содержать целые числа от −10000 до 10000.")
                }
                key = level
            }
            groups[key, default: []].append(value)
        }
        guard !groups.isEmpty else { throw SigmaError.invalid("Нет наблюдений для диаграммы «Стебель и листья».") }
        let all = groups.values.flatMap { $0 }.sorted()
        let box = trim ? BoxPlotSummary.fit(all, whiskersAtObservations: true) : nil
        let central = box.map { box in all.filter { (box.low...box.high).contains($0) } } ?? all
        let scale = try Scale(increment: increment, values: central)
        var rowBudget = WorkbookReading.maxCells / 3
        return try groups.keys.sorted().map { key in
            try cancellation()
            let values = groups[key]!.sorted()
            var leaves: [Int: [UInt8]] = [:], low: [String] = [], high: [String] = []
            for (index, value) in values.enumerated() {
                if index.isMultiple(of: 1024) { try cancellation() }
                if let box, value < box.low { low.append(String(value)); continue }
                if let box, value > box.high { high.append(String(value)); continue }
                let position = try scale.position(value)
                leaves[position.row, default: []].append(position.digit)
            }
            guard let start = leaves.keys.min(), let end = leaves.keys.max(),
                  Double(end) - Double(start) + 3 <= Double(rowBudget) else {
                throw SigmaError.invalid("Слишком много строк диаграммы. Увеличьте шаг.")
            }
            var rows: [[Cell]] = []
            if !low.isEmpty { rows.append([.missing, .text("LO"), .text(low.joined(separator: " "))]) }
            var below = low.count
            for line in start...end {
                if line.isMultiple(of: 1024) { try cancellation() }
                let digits = leaves[line] ?? []
                let above = values.count - below - digits.count
                let depth: Cell
                if below + digits.count <= values.count / 2 { depth = .text(String(below + digits.count)) }
                else if above + digits.count <= values.count / 2 { depth = .text(String(above + digits.count)) }
                else { depth = .text("(\(digits.count))") }
                let stem = (line < 0 ? -(line + 1) : line) / (10 / scale.stride)
                rows.append([depth, .text((line < 0 ? "-" : "") + String(stem)),
                             digits.isEmpty ? .missing : .text(String(decoding: digits, as: UTF8.self))])
                below += digits.count
            }
            if !high.isEmpty { rows.append([.missing, .text("HI"), .text(high.joined(separator: " "))]) }
            rowBudget -= rows.count
            let section = column.name + (by.map { " · " + $0.name + " = " + String(key) } ?? "")
            return .init(section: section, title: "N = \(values.count) · Единица листа = \(scale.unit)",
                         headers: ["Глубина", "Стебель", "Листья"], rows: rows)
        }
    }
}
