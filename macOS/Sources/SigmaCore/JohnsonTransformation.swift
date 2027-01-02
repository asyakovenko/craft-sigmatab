import Foundation

public enum JohnsonTransformation {
    public static let title = "Преобразование Джонсона"
    public static let defaultCriterion = 0.10

    public enum Family: String, Codable, Sendable {
        case bounded = "SB", lognormal = "SL", unbounded = "SU"
    }

    public struct Parameters: Codable, Equatable, Sendable {
        public let family: Family
        public let gamma: Double
        public let eta: Double
        public let epsilon: Double
        public let lambda: Double?

        var valid: Bool {
            gamma.isFinite && eta.isFinite && eta > 0 && epsilon.isFinite
                && (family == .lognormal ? lambda == nil : (lambda.map { $0.isFinite && $0 > 0 } ?? false))
                && (family != .bounded || (upperBound.isFinite && upperBound > epsilon))
        }

        private var upperBound: Double { epsilon + (lambda ?? 0) }

        func transformed(_ x: Double) -> Double {
            if family != .unbounded, x <= epsilon { return -.infinity }
            let distance = x - epsilon
            let term: Double
            switch family {
            case .bounded:
                if x >= upperBound { return .infinity }
                term = log(distance) - log(upperBound - x)
            case .lognormal: term = log(distance)
            case .unbounded: term = asinh(distance / (lambda ?? 1))
            }
            return gamma + eta * term
        }

        func original(_ z: Double) -> Double {
            let term = (z - gamma) / eta
            switch family {
            case .bounded:
                let probability = term >= 0 ? 1 / (1 + exp(-term)) : exp(term) / (1 + exp(term))
                return epsilon + (lambda ?? 0) * probability
            case .lognormal: return epsilon + exp(term)
            case .unbounded: return epsilon + (lambda ?? 1) * sinh(term)
            }
        }
    }

    public typealias Test = NormalProbabilityPlot.Test
    public typealias Point = NormalProbabilityPlot.Point
    public typealias ProbabilityPlot = NormalProbabilityPlot

    public struct Candidate: Codable, Equatable, Identifiable, Sendable {
        public let z: Double
        public let family: Family
        public let pValue: Double
        public var id: Double { z }
    }

    public struct Selection: Codable, Equatable, Sendable {
        public let z: Double
        public let parameters: Parameters
        public let test: Test

        var valid: Bool { (0.25...1.25).contains(z) && parameters.valid && test.valid }

        public var parameterColumn: Column {
            let values = [parameters.gamma, parameters.eta, parameters.epsilon, parameters.lambda]
            return Column(id: "", name: "Параметры Джонсона", kind: .text,
                          values: [.text(parameters.family.rawValue)] + values.map { $0.map { .text(String($0)) } ?? .missing })
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let inputs: [String]
        fileprivate let inputIDs: [String]
        public let count: Int
        public let missing: Int
        public let criterion: Double
        public let original: ProbabilityPlot
        public let transformed: ProbabilityPlot?
        public let best: Selection?
        public let candidates: [Candidate]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: JohnsonTransformation.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], johnson: self)
        }

        public func columns(from input: [Column]) throws -> [Column] {
            guard let best, input.map(\.id) == inputIDs else { return [] }
            return try input.map { column in
                let values = try column.sampleNumbers.map { value -> Cell in
                    guard let value else { return .missing }
                    let transformed = best.parameters.transformed(value)
                    guard transformed.isFinite else { throw Statistics.rangeError }
                    return .number(transformed)
                }
                return Column(id: "", name: "\(column.name) · Джонсон", kind: .numeric, values: values)
            }
        }

        public func columns(from sheet: Worksheet) throws -> [Column] {
            let columns = inputIDs.compactMap { id in sheet.columns.first { $0.id == id } }
            return try self.columns(from: columns)
        }

        func validate() throws {
            guard !inputs.isEmpty, inputs.count == inputIDs.count, (4...WorkbookReading.maxCells).contains(count),
                  (0...(WorkbookReading.maxCells - count)).contains(missing), criterion > 0, criterion < 1,
                  original.valid, transformed?.valid ?? true, best?.valid ?? true,
                  best?.test == transformed?.test, candidates.count <= 101,
                  Set(candidates.map(\.id)).count == candidates.count,
                  candidates.allSatisfy({ (0.25...1.25).contains($0.z) && (0...1).contains($0.pValue) }) else {
                throw SigmaError.invalid("Повреждён отчёт преобразования Джонсона.")
            }
        }
    }

    public static func fit(_ columns: [Column], criterion: Double = defaultCriterion,
                           cancellation: () throws -> Void = {}) throws -> Result {
        let layout = try NormalCapabilityDispersion.layout(columns, grouping: .acrossRows)
        let sorted = try Statistics.observations(layout.data).sorted()
        let search = try search(sorted, criterion: criterion, cancellation: cancellation)
        let transformed = try search.best.map { best in
            let sample = try NormalCapability.probabilitySample(sorted, johnson: best.parameters)
            return try NormalProbabilityPlot.fit(sorted: sample.values, test: best.test, displayOrigin: sample.origin,
                                                 cancellation: cancellation)
        }
        let result = Result(inputs: columns.map(\.name), inputIDs: columns.map(\.id),
                            count: sorted.count, missing: layout.data.count - sorted.count,
                            criterion: criterion, original: try NormalProbabilityPlot.fit(sorted: sorted, test: search.original),
                            transformed: transformed, best: search.best, candidates: search.candidates)
        try result.validate()
        return result
    }

    static func search(_ sorted: [Double], criterion: Double, compareTransformation: Bool = false, cancellation: () throws -> Void)
        throws -> (original: Test, best: Selection?, candidates: [Candidate]) {
        try cancellation()
        guard criterion > 0, criterion < 1 else { throw SigmaError.invalid("Укажите порог p между 0 и 1.") }
        guard zip(sorted, sorted.dropFirst()).lazy.filter({ $0.0 < $0.1 }).prefix(3).count == 3 else {
            throw SigmaError.invalid("Для Джонсона нужны как минимум четыре различных измерения.")
        }
        let original = try NormalProbabilityPlot.evaluate(sorted: sorted, cancellation: cancellation)
        if !compareTransformation && original.pValue >= criterion { return (original, nil, []) }
        var candidates: [Candidate] = [], best: Selection?
        for hundredth in 25...125 {
            try cancellation()
            let z = Double(hundredth) / 100
            guard let parameters = parameters(for: z, sorted: sorted),
                  parameters.transformed(sorted[0]).isFinite, parameters.transformed(sorted[sorted.count - 1]).isFinite
            else { continue }
            let sample = try NormalCapability.probabilitySample(sorted, johnson: parameters)
            let test = try NormalProbabilityPlot.evaluate(sorted: sample.values, cancellation: cancellation)
            candidates.append(Candidate(z: z, family: parameters.family, pValue: test.pValue))
            if test.pValue > criterion, test.pValue > (best?.test.pValue ?? 0) {
                best = Selection(z: z, parameters: parameters, test: test)
            }
        }
        return (original, best, candidates)
    }

    private static func parameters(for z: Double, sorted: [Double]) -> Parameters? {
        func quantile(_ score: Double) -> Double {
            let rank = min(Double(sorted.count - 1), max(0, Double(sorted.count) * erfc(-score / sqrt(2)) / 2 - 0.5))
            let lower = Int(rank), fraction = rank - Double(lower)
            return sorted[lower] + fraction * (sorted[min(lower + 1, sorted.count - 1)] - sorted[lower])
        }
        let a = quantile(-3 * z), b = quantile(-z), c = quantile(z), d = quantile(3 * z)
        let p = c - b, n = (b - a) / p, m = (d - c) / p
        guard p.isFinite, p > 0, n.isFinite, m.isFinite, n > 0, m > 0 else { return nil }
        let ratio = n * m
        let result: Parameters
        if abs(ratio - 1) < 1e-4 {
            guard m > 1 else { return nil }
            let epsilon = b - p / (m - 1)
            let eta = 2 * z / log(m)
            result = Parameters(family: .lognormal, gamma: -z - eta * log(b - epsilon), eta: eta,
                                epsilon: epsilon, lambda: nil)
        } else if ratio < 1 {
            let crossRatio = (1 + 1/n) * (1 + 1/m)
            let step = acosh((crossRatio - 2) / 2), k = exp(step)
            let odds = (k * n - 1) / (k * (k - n))
            guard odds > 0 else { return nil }
            let fraction = odds / (1 + odds), next = k * odds / (1 + k * odds)
            let lambda = (b - a) / (next - fraction)
            let eta = 2 * z / step
            result = Parameters(family: .bounded, gamma: -3 * z - eta * log(odds), eta: eta,
                                epsilon: a - lambda * fraction, lambda: lambda)
        } else {
            let halfSum = (m + n) / 2, eta = 2 * z / acosh(halfSum)
            let lambda = p * sqrt(ratio - 1) / ((halfSum - 1) * sqrt(m + n + 2))
            let epsilon = b + p / 2 + p * (n - m) / (4 * (halfSum - 1))
            result = Parameters(family: .unbounded, gamma: -z - eta * asinh((b - epsilon) / lambda), eta: eta,
                                epsilon: epsilon, lambda: lambda)
        }
        return result.valid ? result : nil
    }

}

extension JohnsonTransformation.Selection {
    var parameterTable: MinitabProjectTable {
        .init(section: nil, title: "Параметры Джонсона", headers: ["Семейство", "Z", "γ", "η", "ε", "λ"],
              rows: [[.text(parameters.family.rawValue), .number(z), .number(parameters.gamma), .number(parameters.eta),
                      .number(parameters.epsilon), parameters.lambda.map(Cell.number) ?? .missing]])
    }
}

extension JohnsonTransformation.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func row(_ label: String, _ test: JohnsonTransformation.Test) -> [Cell] {
            [.text(label), .number(Double(count)), .number(Double(missing)), .number(test.statistic),
             .number(test.pValue), .number(criterion)]
        }
        var rows = [row("Исходные данные", original.test)]
        if let transformed { rows.append(row("После преобразования", transformed.test)) }
        let title = best != nil ? "Проверка нормальности" : original.test.pValue >= criterion
            ? "Исходные данные прошли проверку нормальности" : "Подходящее преобразование не найдено"
        var tables = [MinitabProjectTable(section: nil, title: title,
                                           headers: ["Выборка", "N", "Пропуски", "AD", "p", "Порог p"], rows: rows)]
        if let best { tables.append(best.parameterTable) }
        return tables
    }
}
