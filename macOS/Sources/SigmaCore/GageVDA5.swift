import Foundation

public enum GageVDA5 {
    public struct Options: Codable, Equatable, Sendable {
        public var resolution: Double?
        public var calibration: Double?
        public var linearity: Double?
        public var otherFactors: [Double] = []
        public var referenceRepeatability: Double?
        public var bias: Double?

        public init() {}

        var valid: Bool {
            otherFactors.count <= 100
                && ([resolution, calibration, linearity, referenceRepeatability, bias].compactMap { $0 }
                    + otherFactors).allSatisfy { $0.isFinite && $0 > 0 }
        }
    }

    public static func factors(in column: Column) throws -> [Double] {
        let values = (1...100).contains(column.dataRowCount) && column.kind == .numeric
            ? column.sampleNumbers.compactMap { $0 } : []
        guard !values.isEmpty, values.count == column.dataRowCount else {
            throw SigmaError.invalid("Для uREST нужен числовой столбец из 1–100 значений без пропусков.")
        }
        return values
    }

    public enum Source: String, Codable, Sendable {
        case calibration = "uCAL"
        case referenceRepeatability = "uEVR"
        case resolution = "uRE"
        case objectRepeatability = "uEVO"
        case bias = "uBI"
        case linearity = "uLIN"
        case other = "uREST"
        case operators = "uAV"
        case interaction = "uIA"
    }

    public struct Component: Codable, Equatable, Sendable {
        public let source: Source
        public let uncertainty: Double
        public let percentOfTotal: Double?
    }

    public struct StudyFactor: Codable, Equatable, Sendable {
        public let name: String
        public let uncertainty: Double
        public let percentOfTotal: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let components: [Component]
        public let processUncertainty: Double
        public let tolerancePercent: Double?
        public let studyFactors: [StudyFactor]?

        var valid: Bool {
            processUncertainty.isFinite && processUncertainty >= 0
                && (tolerancePercent.map { $0.isFinite && $0 >= 0 } ?? true)
                && Set(components.map(\.source)).count == components.count
                && (studyFactors ?? []).allSatisfy { factor in
                    factor.uncertainty.isFinite && factor.uncertainty >= 0
                        && (factor.percentOfTotal.map { $0.isFinite && $0 >= 0 } ?? true)
                }
                && components.contains { $0.source == .objectRepeatability || $0.source == .referenceRepeatability }
                && components.allSatisfy { component in
                    component.uncertainty.isFinite && component.uncertainty >= 0
                        && (component.percentOfTotal.map { $0.isFinite && $0 >= 0 } ?? true)
                }
        }
    }

    static func estimate(_ options: Options, repeatability: Double, operators: Double?, interaction: Double?,
                         tolerance: Double?, multiplier: Double,
                         studyFactors: [(name: String, sigma: Double)] = []) throws -> Result {
        let terms: [(Source, Double?)] = [
            (.calibration, options.calibration), (.referenceRepeatability, options.referenceRepeatability),
            (.resolution, options.resolution.map { $0 / sqrt(12) }), (.objectRepeatability, sqrt(repeatability)),
            (.bias, options.bias), (.linearity, options.linearity),
            (.other, options.otherFactors.isEmpty ? nil : options.otherFactors.reduce(0.0, hypot)),
            (.operators, operators.map(sqrt)), (.interaction, interaction.map(sqrt))
        ]
        return try combine(terms, alternatives: [.referenceRepeatability, .resolution, .objectRepeatability],
                           tolerance: tolerance, multiplier: multiplier, studyFactors: studyFactors)
    }

    static func combine(_ terms: [(Source, Double?)], alternatives: Set<Source>,
                        tolerance: Double?, multiplier: Double,
                        studyFactors: [(name: String, sigma: Double)] = []) throws -> Result {
        // The order in the table breaks ties between the estimates of repeatability.
        let maximum = terms.filter { alternatives.contains($0.0) }.compactMap { $0.1 }.max()
        let selected = terms.first { alternatives.contains($0.0) && $0.1 != nil && $0.1 == maximum }?.0
        let base = terms.reduce(0.0) { total, term in
            guard let value = term.1, !alternatives.contains(term.0) || term.0 == selected else {
                return total
            }
            return hypot(total, value)
        }
        let process = studyFactors.reduce(base) { hypot($0, $1.sigma) }
        let contributions = studyFactors.map { factor in
            let fraction = factor.sigma / process
            return StudyFactor(name: factor.name, uncertainty: factor.sigma,
                               percentOfTotal: process > 0 ? 100 * fraction * fraction : nil)
        }
        let percent = tolerance.map { 100 * (process / $0) * multiplier }
        let result = Result(components: terms.compactMap { source, uncertainty in
            guard let uncertainty else { return nil }
            let contributes = !alternatives.contains(source) || source == selected
            let fraction = uncertainty / process
            return Component(source: source, uncertainty: uncertainty,
                             percentOfTotal: process > 0 && contributes ? 100 * fraction * fraction : nil)
        }, processUncertainty: process, tolerancePercent: percent, studyFactors: contributions.isEmpty ? nil : contributions)
        guard result.valid else { throw Statistics.rangeError }
        return result
    }
}

extension GageVDA5.Result {
    func exportTables(section: String) -> [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        var rows = components.map { item -> [Cell] in
            [.text(item.source.rawValue), .number(item.uncertainty), number(item.percentOfTotal)]
        }
        for item in studyFactors ?? [] {
            rows.append([.text(item.name), .number(item.uncertainty), number(item.percentOfTotal)])
        }
        return [
            MinitabProjectTable(section: section, title: "Неопределённость измерений · VDA 5",
                                headers: ["Источник", "Неопределённость", "% от общей"], rows: rows),
            MinitabProjectTable(section: section, title: "Измерительный процесс · VDA 5",
                                headers: ["uMP", "Доля допуска %QMP"], rows: [[.number(processUncertainty), number(tolerancePercent)]])
        ]
    }
}
