import Foundation

/// One independently fitted process in a multiple-variable capability analysis.
public struct CapabilityCase: Sendable {
    public let column: Column
    public let label: String
    private let rows: [Int]?

    public func grouping(_ grouping: NormalCapability.Grouping) -> NormalCapability.Grouping {
        guard case .identifiers(let identifiers) = grouping else { return grouping }
        return .identifiers(companion(identifiers))
    }

    func companion(_ column: Column) -> Column {
        guard let rows else { return column }
        return Self.subset(column, rows: rows, name: column.name)
    }

    func sourceRow(at index: Int) -> Int { (rows?[index] ?? index) + 1 }

    public static func split(_ measurements: [Column], by keys: [Column] = [],
                             cancellation: () throws -> Void = {}) throws -> [Self] {
        guard !measurements.isEmpty, measurements.allSatisfy({ $0.kind == .numeric }),
              Set(measurements.map(\.id)).count == measurements.count else {
            throw SigmaError.invalid("Выберите разные числовые столбцы измерений.")
        }
        guard !keys.isEmpty else { return measurements.map { Self(column: $0, label: $0.name, rows: nil) } }
        guard measurements.count == 1, Set(keys.map(\.id)).count == keys.count,
              let measurement = measurements.first, keys.allSatisfy({ $0.id != measurement.id }) else {
            throw SigmaError.invalid("Для BY нужен один столбец измерений и отдельные столбцы группировки.")
        }
        var groups: [[Cell]: [Int]] = [:]
        for row in 0..<measurement.dataRowCount {
            if row.isMultiple(of: 8192) { try cancellation() }
            let levels = keys.map { row < $0.values.count ? $0.values[row] : .missing }
            if !levels.contains(.missing) { groups[levels, default: []].append(row) }
        }
        guard !groups.isEmpty else { throw SigmaError.invalid("В столбцах BY нет совпадающих строк с метками.") }
        let ranks = keys.map { column in
            Dictionary((column.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        }
        return try groups.sorted { first, second in
            let a = first.key, b = second.key
            guard let index = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
            let left = ranks[index][a[index]] ?? Int.max
            let right = ranks[index][b[index]] ?? Int.max
            return left == right ? Cell.levelPrecedes(a[index], b[index]) : left < right
        }.map { levels, rows in
            try cancellation()
            let name = levels.map(\.text).joined(separator: " · ")
            let label = zip(keys, levels).map { column, level in "\(column.name) = \(level.text)" }
                .joined(separator: " · ")
            return Self(column: subset(measurement, rows: rows, name: name), label: label, rows: rows)
        }
    }

    private static func subset(_ column: Column, rows: [Int], name: String) -> Column {
        Column(id: column.id, name: name, kind: column.kind,
               values: rows.map { $0 < column.values.count ? column.values[$0] : .missing },
               storedRowCount: rows.count, dateDisplay: column.dateDisplay)
    }
}

public struct CapabilityHistogramScale: Codable, Equatable, Sendable {
    public let minimum: Double
    public let maximum: Double
    public var range: ClosedRange<Double> { minimum...maximum }

    var ordered: Bool { minimum.isFinite && maximum.isFinite && minimum < maximum }
    var valid: Bool { ordered && (maximum - minimum).isFinite }

    public static func padded(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        let left = range.lowerBound, right = range.upperBound
        let span = right - left
        let padding = span.isFinite ? span * 0.04 : right * 0.04 - left * 0.04
        let low = left - padding, high = right + padding
        return (low.isFinite ? low : left)...(high.isFinite ? high : right)
    }

    init(bins: [HistogramBin], references: [Double?]) {
        minimum = min(bins[0].lower, references.compactMap { $0 }.min() ?? .infinity)
        maximum = max(bins[bins.count - 1].upper, references.compactMap { $0 }.max() ?? -.infinity)
    }

    private init(minimum: Double, maximum: Double) {
        self.minimum = minimum
        self.maximum = maximum
    }

    static func scales(for extents: [Self], independent: Bool, minimum: [Double?]?, maximum: [Double?]?,
                       supportsRescaling: Bool = false) throws -> [Self] {
        guard let low = extents.map(\.minimum).min(), let high = extents.map(\.maximum).max() else { return [] }
        func value(_ values: [Double?]?, _ index: Int) -> Double? {
            guard let values else { return nil }
            return values[values.count == 1 ? 0 : index]
        }
        return try extents.enumerated().map { index, local in
            let left = independent ? local.minimum : low
            let right = independent ? local.maximum : high
            let automatic = padded(left...right)
            let axis = Self(minimum: value(minimum, index) ?? automatic.lowerBound,
                            maximum: value(maximum, index) ?? automatic.upperBound)
            guard supportsRescaling ? axis.ordered : axis.valid else {
                throw SigmaError.invalid("Минимум шкалы гистограммы должен быть меньше максимума.")
            }
            return axis
        }
    }
}
