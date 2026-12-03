import Foundation

public enum QuickDesigns {
    public enum Kind: String, CaseIterable, Sendable {
        case twoLevel, generalFactorial, responseSurface, screening, splitPlot, mixture, taguchi

        public var title: String {
            switch self {
            case .twoLevel: TwoLevelFactorial.title
            case .generalFactorial: GeneralFactorialDesign.title
            case .responseSurface: ResponseSurfaceDesign.title
            case .screening: DefinitiveScreeningDesign.title
            case .splitPlot: SplitPlotDesign.title
            case .mixture: "План смеси"
            case .taguchi: "План Тагути"
            }
        }

        public static func choices(factors: Int, continuous: Int) -> [Self] {
            if (7...48).contains(factors) { return [.screening] }
            guard (2...6).contains(factors), (0...factors).contains(continuous) else { return [] }
            if continuous == 0 { return [.twoLevel, .generalFactorial, .splitPlot, .mixture, .taguchi] }
            if continuous >= 2 { return [.twoLevel, .responseSurface, .splitPlot, .mixture] }
            return [.twoLevel, .splitPlot, .mixture]
        }
    }

    public struct Factor: Sendable {
        public let name: String
        public let levels: [Cell]
        public let continuous: Bool
        public let hardToChange: Bool

        public init(_ name: String, levels: [Cell], continuous: Bool, hardToChange: Bool = false) {
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.levels = levels
            self.continuous = continuous
            self.hardToChange = hardToChange
        }
    }

    public struct SplitPlotSettings: Sendable {
        public var profile: SplitPlotDesign.Profile?
        public var subplotReplicates = 1
        public var blockOnReplicates = false
        public var fraction: Int?

        public init() {}
    }

    public static func create(_ kind: Kind, factors: [Factor], response: String, replicates: Int = 1,
                              in workbook: Workbook, sourceID: Int, randomize: Bool = true,
                              splitPlot: SplitPlotSettings = .init(), taguchiRuns: Int? = nil,
                              cancellation: () throws -> Void = {}) throws -> (workbook: Workbook, report: AnalysisRun) {
        let continuous = factors.filter(\.continuous)
        guard workbook.sheets.contains(where: { $0.id == sourceID }),
              Kind.choices(factors: factors.count, continuous: continuous.count).contains(kind)
                || (kind == .splitPlot && factors.count == 7) else {
            throw SigmaError.invalid("Выберите план для заданного числа и типов факторов.")
        }
        let response = response.trimmingCharacters(in: .whitespacesAndNewlines)
        let reserved = factors.map(\.name) + ["StdOrder", "RunOrder", "CenterPt", "PtType", "Blocks"]
            + (kind == .splitPlot ? ["WholePlots"] : [])
        guard !response.isEmpty, !reserved.contains(where: { $0.caseInsensitiveCompare(response) == .orderedSame }) else {
            throw SigmaError.invalid("Укажите имя отклика, отличное от имён факторов и служебных столбцов.")
        }
        for factor in factors {
            if kind == .taguchi {
                let kind: Column.Kind = factor.levels.first?.number == nil ? .text : .numeric
                guard (2...3).contains(factor.levels.count), TaguchiDesign.validLevels(factor.levels, kind: kind) else {
                    throw SigmaError.invalid("Укажите два или три уровня для «\(factor.name)».")
                }
            } else if kind == .mixture {
                guard factor.levels.count == 2, let low = factor.levels[0].number, let high = factor.levels[1].number,
                      low.isFinite, high.isFinite, low >= 0, low <= high, high <= 1 else {
                    throw SigmaError.invalid("Укажите границы доли компонента «\(factor.name)» от 0 до 1.")
                }
            } else if factor.continuous {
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
        case .splitPlot:
            let hard = factors.filter(\.hardToChange)
            let ordered = hard + factors.filter { !$0.hardToChange }
            var request = SplitPlotDesign.Options(factors: ordered.map(pair), hardToChange: hard.count)
            request.wholePlots = splitPlot.profile?.wholePlots
            request.subplots = splitPlot.profile?.subplots
            request.wholeReplicates = replicates
            request.subplotReplicates = splitPlot.subplotReplicates
            request.blockOnReplicates = splitPlot.blockOnReplicates
            request.fraction = splitPlot.fraction
            request.randomize = randomize
            let plan = try SplitPlotDesign.make(request, cancellation: cancellation)
            id = try plan.store(in: &result, worksheetID: sourceID, cancellation: cancellation)
            report = { plan.report(in: $0, brief: 4, stored: true) }
        case .mixture:
            let components = factors.compactMap { factor -> MixtureDesign.Component? in
                guard let low = factor.levels[0].number, let high = factor.levels[1].number else { return nil }
                return .init(factor.name, lower: low, upper: high)
            }
            let remainder = 1 - components.map(\.lower).reduce(0, +)
            let bounded = components.contains { $0.upper + 1e-10 < $0.lower + remainder }
            var request = MixtureDesign.Options(kind: bounded ? .extremeVertices : .lattice, components: components)
            // The published three-component Quick Design has 15 runs at the default bounds.
            request.degree = bounded ? 2 : 4
            request.center = bounded
            request.axial = bounded
            request.replicates = replicates
            request.randomize = randomize
            let plan = try MixtureDesign.make(request, cancellation: cancellation)
            id = try plan.store(in: &result, worksheetID: sourceID, cancellation: cancellation)
            report = { plan.report(in: $0, brief: 3, stored: true) }
        case .taguchi:
            let ordered = factors.filter { $0.levels.count == 2 } + factors.filter { $0.levels.count == 3 }
            let choices = TaguchiDesign.profiles(for: ordered.map { $0.levels.count })
            guard let profile = choices.first(where: { taguchiRuns == nil || $0.runs == taguchiRuns }) else {
                throw SigmaError.invalid("Выберите число опытов для сочетания уровней плана Тагути.")
            }
            let settings = ordered.map { TaguchiDesign.Factor($0.name, levels: $0.levels) }
            let plan = try TaguchiDesign.make(.init(profile: profile, factors: settings), cancellation: cancellation)
            id = try plan.store(in: &result, worksheetID: sourceID, cancellation: cancellation)
            report = { plan.report(in: $0) }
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
