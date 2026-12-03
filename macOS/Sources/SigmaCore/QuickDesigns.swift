import Foundation

public enum QuickDesigns {
    public enum Kind: String, CaseIterable, Sendable {
        case twoLevel, generalFactorial, responseSurface, screening

        public var title: String {
            switch self {
            case .twoLevel: TwoLevelFactorial.title
            case .generalFactorial: GeneralFactorialDesign.title
            case .responseSurface: ResponseSurfaceDesign.title
            case .screening: DefinitiveScreeningDesign.title
            }
        }

        public static func choices(factors: Int, continuous: Int) -> [Self] {
            if (7...48).contains(factors) { return [.screening] }
            guard (2...6).contains(factors), (0...factors).contains(continuous) else { return [] }
            if continuous == 0 { return [.twoLevel, .generalFactorial] }
            if continuous >= 2 { return [.twoLevel, .responseSurface] }
            return [.twoLevel]
        }
    }

    public struct Factor: Sendable {
        public let name: String
        public let levels: [Cell]
        public let continuous: Bool

        public init(_ name: String, levels: [Cell], continuous: Bool) {
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.levels = levels
            self.continuous = continuous
        }
    }

    public static func create(_ kind: Kind, factors: [Factor], response: String, replicates: Int = 1,
                              in workbook: Workbook, sourceID: Int, randomize: Bool = true,
                              cancellation: () throws -> Void = {}) throws -> (workbook: Workbook, report: AnalysisRun) {
        let continuous = factors.filter(\.continuous)
        guard workbook.sheets.contains(where: { $0.id == sourceID }),
              Kind.choices(factors: factors.count, continuous: continuous.count).contains(kind) else {
            throw SigmaError.invalid("Выберите план для заданного числа и типов факторов.")
        }
        let response = response.trimmingCharacters(in: .whitespacesAndNewlines)
        let reserved = factors.map(\.name) + ["StdOrder", "RunOrder", "CenterPt", "PtType", "Blocks"]
        guard !response.isEmpty, !reserved.contains(where: { $0.caseInsensitiveCompare(response) == .orderedSame }) else {
            throw SigmaError.invalid("Укажите имя отклика, отличное от имён факторов и служебных столбцов.")
        }
        for factor in factors {
            if factor.continuous {
                guard factor.levels.count == 2, let low = factor.levels[0].number, let high = factor.levels[1].number,
                      low.isFinite, high.isFinite, low < high else {
                    throw SigmaError.invalid("Укажите возрастающие числовые уровни для «\(factor.name)».")
                }
            } else {
                let validCount = kind == .generalFactorial ? (2...100).contains(factor.levels.count) : factor.levels.count == 2
                guard validCount, factor.levels.allSatisfy({ $0 != .missing && !$0.text.isEmpty }),
                      Set(factor.levels.map(\.text)).count == factor.levels.count else {
                    throw SigmaError.invalid("Укажите разные уровни для «\(factor.name)».")
                }
            }
        }

        func pair(_ factor: Factor) -> TwoLevelFactorial.Factor {
            let levels = factor.continuous ? factor.levels : factor.levels.map { .text($0.text) }
            return .init(factor.name, low: levels[0], high: levels[1])
        }
        func labels(_ factor: Factor) -> GeneralFactorialDesign.Factor {
            .init(factor.name, levels: factor.levels.map { .text($0.text) })
        }

        var result = workbook
        let id: Int
        let report: (Worksheet) -> AnalysisRun
        switch kind {
        case .twoLevel:
            // The published six-factor Quick Design uses a half fraction.
            var request = TwoLevelFactorial.Options(factors: factors.map(pair), runs: min(1 << factors.count, 32))
            request.centerPoints = continuous.isEmpty ? 0 : 3
            request.replicates = replicates
            request.randomize = randomize
            let plan = try TwoLevelFactorial.make(request, cancellation: cancellation)
            id = try plan.store(in: &result, worksheetID: sourceID, cancellation: cancellation)
            report = { plan.report(in: $0, brief: 4, stored: true) }
        case .generalFactorial:
            guard factors.contains(where: { $0.levels.count > 2 }) else {
                throw SigmaError.invalid("Укажите минимум три уровня хотя бы у одного фактора.")
            }
            var request = GeneralFactorialDesign.Options(factors: factors.map(labels))
            request.replicates = replicates
            request.randomize = randomize
            let plan = try GeneralFactorialDesign.make(request, cancellation: cancellation)
            id = try plan.store(in: &result, worksheetID: sourceID, cancellation: cancellation)
            report = { plan.report(in: $0, brief: 3, stored: true) }
        case .responseSurface, .screening:
            let screening = kind == .screening
            var request = ResponseSurfaceDesign.Options(kind: screening ? .definitiveScreening : .centralComposite,
                                                        factors: (screening ? factors : continuous).map(pair))
            if screening {
                request.screeningCategoricalIndices = Set(factors.indices.filter { !factors[$0].continuous })
            } else {
                request.categorical = factors.filter { !$0.continuous }.map(labels)
            }
            request.replicates = replicates
            request.randomize = randomize
            let plan = try ResponseSurfaceDesign.make(request, cancellation: cancellation)
            id = try plan.store(in: &result, worksheetID: sourceID, cancellation: cancellation)
            report = { plan.report(in: $0) }
        }
        try cancellation()
        guard var sheet = result.sheets.first(where: { $0.id == id }) else { throw Statistics.rangeError }
        try sheet.addColumn(name: response, kind: .numeric)
        try result.replaceSheet(sheet, cancellation: cancellation)
        return (result, report(sheet))
    }
}
