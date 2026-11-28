import Foundation

public struct RegressionSelection: Codable, Equatable, Sendable {
    public enum Method: String, CaseIterable, Codable, Sendable {
        case forward = "FORWARD", backward = "BACKWARD", stepwise = "STEPWISE", information = "FINFORMATION"
        case validation = "FVALIDATION"

        public var title: String {
            switch self {
            case .forward: "Прямой отбор"
            case .backward: "Обратное исключение"
            case .stepwise: "Пошаговый отбор"
            case .information: "Прямой отбор по информационному критерию"
            case .validation: "Прямой отбор с проверкой"
            }
        }
    }

    public enum Hierarchy: String, CaseIterable, Codable, Sendable {
        case always, atEnd, none
    }

    public var method: Method
    public var alphaEnter: Double?
    public var alphaRemove: Double?
    public var enter: [RegressionTerm] = []
    public var force: [RegressionTerm] = []
    public var hierarchy = Hierarchy.always
    public var categoricalOnly = false
    public var addTogether = false
    public var useBIC = false
    public var showDetails = false
    public var showValidationPlot: Bool?

    public init(method: Method) { self.method = method }

    var entering: Double { alphaEnter ?? (method == .forward ? 0.25 : 0.15) }
    var removal: Double { alphaRemove ?? (method == .backward ? 0.10 : 0.15) }
    var valid: Bool {
        (0..<1).contains(entering) && entering > 0 && (0..<1).contains(removal) && removal > 0
            && (method != .stepwise || entering <= removal)
            && ((method != .information && method != .validation) || hierarchy != .atEnd)
    }
}

extension LinearRegression {
    public typealias Selection = RegressionSelection

    public struct SelectionReport: Codable, Equatable, Sendable {
        public struct Coefficient: Codable, Equatable, Sendable {
            public let term: String
            public let estimate: Double
            public let p: Double?
        }

        public struct Step: Codable, Equatable, Sendable {
            public let terms: [String]
            public let change: String
            public let p: Double?
            public let s: Double
            public let rSquared: Double
            public let adjustedRSquared: Double
            public let aicc: Double?
            public let bic: Double?
            public let mallowsCP: Double?
            public let coefficients: [Coefficient]?
            public let validationRSquared: Double?
            public let validationS: Double?
        }

        public let settings: Selection
        public let steps: [Step]
        public let selectedStep: Int
        public let validation: ValidationSummary?
    }

    static func select(_ options: Selection, design: RegressionDesign, columns: [[Double]], rhs: [Double],
                       total: Double, weights: [Double]?, roots: [Double], validation: ValidationPartition?,
                       details: ([Int], [Int]?, Double, Int) throws -> [SelectionReport.Coefficient],
                       cancellation: () throws -> Void) throws
        -> (groups: [Int], columns: [Int], total: Double, report: SelectionReport) {
        var settings = options
        guard settings.valid, settings.method == .stepwise || settings.enter.isEmpty,
              (settings.method == .validation) == (validation != nil) else {
            throw SigmaError.invalid("Проверьте метод, пороги и начальные члены пошагового отбора.")
        }
        let terms = design.groups.map(\.predictors)
        let positions = Dictionary(uniqueKeysWithValues: zip(terms, terms.indices))
        let predictorIDs = design.predictors.map(\.id)
        let predictorPositions = Dictionary(uniqueKeysWithValues: zip(predictorIDs, predictorIDs.indices))
        let all = Set(terms.indices)
        func lookup(_ requested: [RegressionTerm]) throws -> Set<Int> {
            try Set(requested.map { term in
                let key = term.predictorIDs.compactMap { predictorPositions[$0] }.sorted()
                guard key.count == term.predictorIDs.count, let group = positions[key] else {
                    throw SigmaError.invalid("Начальные и обязательные члены должны входить в список членов модели.")
                }
                return group
            })
        }
        let forced = try lookup(settings.force)
        let entered = try lookup(settings.enter)
        var ancestors = Array<Set<Int>?>(repeating: nil, count: terms.count)
        for group in terms.indices.sorted(by: { terms[$0].count < terms[$1].count }) {
            try cancellation()
            var lower = Set<Int>()
            let term = terms[group]
            for i in term.indices where term.count > 1 && (i == 0 || term[i] != term[i - 1]) {
                var key = term
                key.remove(at: i)
                guard let parent = positions[key], let inherited = ancestors[parent] else { break }
                lower.insert(parent)
                lower.formUnion(inherited)
            }
            let immediateCount = Set(term).count
            if term.count == 1 || lower.filter({ terms[$0].count == term.count - 1 }).count == immediateCount {
                ancestors[group] = lower
            }
        }
        let hierarchical = Set(terms.indices.filter { group in
            !settings.categoricalOnly || terms[group].contains { design.predictors[$0].isCategorical }
        })
        if hierarchical.contains(where: { ancestors[$0] == nil }) { settings.hierarchy = .none }
        let required = terms.indices.map { group in
            hierarchical.contains(group) ? ancestors[group] ?? [] : []
        }
        func complete(_ groups: Set<Int>) -> Set<Int> {
            groups.reduce(into: groups) { $0.formUnion(required[$1]) }
        }
        let constant = design.includeConstant ? [0] : []
        typealias Fit = (indices: [Int], df: Int, sse: Double)
        typealias Entry = (groups: [Int], fit: Fit, change: String, p: Double?)
        typealias Path = (entries: [Entry], errors: [Double], selected: Int, total: Double, logWeights: Double)

        func squares(_ rows: [Int], centered: Bool) throws -> Double {
            let response = rows.map { rhs[$0] }
            if !centered { return dot(response, response) }
            let sampleRoots = rows.map { roots[$0] }
            let scale = sampleRoots.reduce(0.0, hypot)
            let vector = sampleRoots.map { $0 / scale }
            let factor = try qrFactor([vector], rhs: response, cancellation: cancellation)
            return factor.rhs.dropFirst().reduce(0) { $0 + $1 * $1 }
        }

        func criteria(_ fit: Fit, n: Int, logWeights: Double) -> (aicc: Double?, bic: Double) {
            let count = Double(fit.indices.count + 1)
            let likelihood = Double(n) * (log(2 * .pi) + 1 + log(fit.sse) - log(Double(n))) - logWeights
            let denominator = Double(n) - count - 1
            let aicc = denominator > 0 ? likelihood + 2 * count + 2 * count * (count + 1) / denominator : nil
            return (aicc, likelihood + count * log(Double(n)))
        }

        func probability(reduced: Fit, full: Fit) throws -> Double {
            let improvement = reduced.sse - full.sse
            guard improvement > 0 else { return 1 }
            if full.sse == 0 { return 0 }
            let df = Double(reduced.df - full.df)
            let statistic = (improvement / full.sse) * Double(full.df) / df
            return try Statistics.fSurvival(statistic, numeratorDF: df, denominatorDF: Double(full.df))
        }

        func name(_ groups: [Int]) -> [String] { groups.map { design.groups[$0].name } }

        func path(training: [Int]? = nil, testing: [Int]? = nil, limit: Int = .max,
                  patience: Int? = nil) throws -> Path {
            let x = training.map { rows in columns.map { column in rows.map { column[$0] } } } ?? columns
            let y = training.map { rows in rows.map { rhs[$0] } } ?? rhs
            let n = y.count
            let total = try training.map { try squares($0, centered: design.includeConstant) } ?? total
            let logWeights = weights.map { values in
                training?.reduce(0.0, { $0 + log(values[$1]) }) ?? values.reduce(0.0, { $0 + log($1) })
            } ?? 0
            guard total > 0, total.isFinite else {
                throw SigmaError.invalid("Значения отклика в обучающей выборке должны различаться.")
            }

            func fitted(_ groups: Set<Int>) throws -> Fit? {
                let indices = constant + groups.sorted().flatMap { design.groups[$0].range }
                let df = n - indices.count
                guard df > 0 else { return nil }
                try cancellation()
                let factor = try qrFactor(indices.map { x[$0] }, rhs: y, cancellation: cancellation)
                guard factor.rank == indices.count else { return nil }
                let sse = factor.rhs.dropFirst(indices.count).reduce(0.0) { $0 + $1 * $1 }
                guard sse.isFinite else { throw Statistics.rangeError }
                return (indices, df, sse)
            }

            func testError(_ fit: Fit, _ rows: [Int]) throws -> Double {
                let selected = fit.indices.map { x[$0] }
                let factor = try qrFactor(selected, rhs: y, cancellation: cancellation)
                var beta = Array(repeating: 0.0, count: selected.count)
                for i in beta.indices.reversed() {
                    let contribution = ((i + 1)..<beta.count).reduce(0.0) { $0 + factor.columns[$1][i] * beta[$1] }
                    beta[i] = (factor.rhs[i] - contribution) / factor.columns[i][i]
                }
                var sse = 0.0
                for (index, row) in rows.enumerated() {
                    if index.isMultiple(of: 256) { try cancellation() }
                    let prediction = zip(fit.indices, beta).reduce(0.0) { $0 + columns[$1.0][row] * $1.1 }
                    let error = rhs[row] - prediction
                    sse += error * error
                }
                guard sse.isFinite else { throw Statistics.rangeError }
                return sse
            }

            let information = settings.method == .information
            let unthresholded = information || settings.method == .validation
            var entries: [Entry] = [], errors: [Double] = []
            var bestIndex = 0, bestCost = Double.infinity, stale = 0
            func push(_ groups: Set<Int>, _ fit: Fit, _ change: String, _ p: Double? = nil) throws {
                entries.append((groups.sorted(), fit, change, p))
                let cost: Double
                if let testing {
                    cost = try testError(fit, testing)
                    errors.append(cost)
                } else if information {
                    let values = criteria(fit, n: n, logWeights: logWeights)
                    cost = (settings.useBIC ? values.bic : values.aicc) ?? .infinity
                } else {
                    bestIndex = entries.count - 1
                    return
                }
                if cost < bestCost {
                    bestIndex = entries.count - 1
                    bestCost = cost
                    stale = 0
                } else {
                    stale += 1
                }
            }

            var groups = settings.method == .backward ? all : forced.union(entered)
            if settings.hierarchy == .always { groups = complete(groups) }
            guard var current = try fitted(groups) else {
                throw SigmaError.invalid("Начальная модель для отбора должна иметь полный ранг и степени свободы для ошибки.")
            }
            try push(groups, current, "Начальная модель")
            var visited: Set<Set<Int>> = [groups]
            while entries.count - 1 < limit {
                try cancellation()
                if settings.method == .backward || settings.method == .stepwise {
                    var removal: (group: Int, fit: Fit, p: Double)?
                    for group in groups.subtracting(forced).sorted() {
                        let next = groups.subtracting([group])
                        guard settings.hierarchy != .always || complete(next) == next else { continue }
                        guard !visited.contains(next), let reduced = try fitted(next) else { continue }
                        let p = try probability(reduced: reduced, full: current)
                        if p > (removal?.p ?? settings.removal) { removal = (group, reduced, p) }
                    }
                    if let removal {
                        groups.remove(removal.group)
                        visited.insert(groups)
                        current = removal.fit
                        try push(groups, current, "− \(design.groups[removal.group].name)", removal.p)
                        continue
                    }
                    if settings.method == .backward { break }
                }
                var addition: (groups: Set<Int>, fit: Fit, p: Double)?
                for group in all.subtracting(groups).sorted() {
                    let proposed = groups.union([group])
                    let next = settings.hierarchy == .always ? complete(proposed) : proposed
                    guard settings.addTogether || next == proposed else { continue }
                    guard !visited.contains(next), let full = try fitted(next) else { continue }
                    let reduced: Fit
                    if next == proposed { reduced = current }
                    else if let fit = try fitted(next.subtracting([group])) { reduced = fit }
                    else { continue }
                    let p = try probability(reduced: reduced, full: full)
                    if p < (addition?.p ?? (unthresholded ? .infinity : settings.entering)) {
                        addition = (next, full, p)
                    }
                }
                guard let addition else { break }
                let added = name(addition.groups.subtracting(groups).sorted()).joined(separator: ", ")
                groups = addition.groups
                visited.insert(groups)
                current = addition.fit
                try push(groups, current, "+ \(added)", addition.p)
                if let patience, stale >= patience { break }
                if unthresholded, current.df == 1 { break }
                if information, stale >= 8, settings.hierarchy != .always || settings.addTogether { break }
            }

            if settings.hierarchy == .atEnd {
                let expanded = complete(groups)
                if expanded != groups {
                    guard let fitted = try fitted(expanded) else {
                        throw SigmaError.invalid("Для иерархической итоговой модели требуются полный ранг и степени свободы для ошибки.")
                    }
                    try push(expanded, fitted, "+ \(name(expanded.subtracting(groups).sorted()).joined(separator: ", "))")
                }
            }
            if information, bestCost == .infinity { throw SigmaError.invalid("Для AICc недостаточно наблюдений.") }
            return (entries, errors, bestIndex, total, logWeights)
        }

        let fitted: Path
        let selected: Int
        let training: [Int]?
        let validationTotal: Double?
        let validationErrors: [Double]
        let summary: ValidationSummary?
        let testCount: Int
        if let validation {
            let tests = validation.testing
            if validation.holdout {
                testCount = tests[0].count
                let sample = validation.training(excluding: tests[0], count: rhs.count)
                training = sample
                fitted = try path(training: sample, testing: tests[0], patience: 8)
                validationErrors = fitted.errors
                validationTotal = try squares(tests[0], centered: true)
                selected = fitted.selected
            } else {
                testCount = rhs.count
                training = nil
                var errors: [Double] = []
                for (index, test) in tests.enumerated() {
                    let train = validation.training(excluding: test, count: rhs.count)
                    let fold = try path(training: train, testing: test, limit: index == 0 ? .max : errors.count - 1,
                                        patience: 16)
                    errors = index == 0 ? fold.errors : zip(errors, fold.errors).map(+)
                }
                validationErrors = errors
                validationTotal = try squares(Array(rhs.indices), centered: true)
                guard let best = errors.indices.min(by: { errors[$0] < errors[$1] }) else {
                    throw SigmaError.invalid("Нет шага с результатами по всем блокам проверки.")
                }
                selected = best
                fitted = try path(limit: best + 8)
            }
            summary = ValidationSummary(holdout: validation.holdout, testRows: validation.holdout ? testCount : nil,
                                        foldCount: validation.holdout ? nil : tests.count, column: validation.column,
                                        seed: validation.seed, showPlot: settings.showValidationPlot ?? true)
        } else {
            fitted = try path()
            selected = fitted.selected
            training = nil
            validationTotal = nil
            validationErrors = []
            summary = nil
            testCount = 0
        }
        guard selected < fitted.entries.count, validationTotal?.isFinite != false else { throw Statistics.rangeError }
        let n = training?.count ?? rhs.count
        let mallowsMSE: Double?
        if settings.showDetails, columns.count < n {
            let fullColumns = training.map { rows in columns.map { column in rows.map { column[$0] } } } ?? columns
            let response = training.map { rows in rows.map { rhs[$0] } } ?? rhs
            let full = try qrFactor(fullColumns, rhs: response, cancellation: cancellation)
            mallowsMSE = full.rank == columns.count
                ? full.rhs.dropFirst(columns.count).reduce(0.0) { $0 + $1 * $1 } / Double(n - columns.count) : nil
        } else {
            mallowsMSE = nil
        }
        let steps = try fitted.entries.enumerated().map { index, entry in
            let fit = entry.fit
            let s = sqrt(fit.sse / Double(fit.df))
            let values = criteria(fit, n: n, logWeights: fitted.logWeights)
            let cp = mallowsMSE.flatMap { $0 > 0 ? fit.sse / $0 - Double(n - 2 * fit.indices.count) : nil }
            let validationError = index < validationErrors.count ? validationErrors[index] : nil
            let rawScore = validationTotal.flatMap { ss in
                validationError.flatMap { ss > 0 ? 1 - $0 / ss : nil }
            }
            let score = rawScore.map { summary?.holdout == true ? max(0, $0) : $0 }
            return try SelectionReport.Step(terms: name(entry.groups), change: entry.change, p: entry.p, s: s,
                                           rSquared: max(0, 1 - fit.sse / fitted.total),
                                           adjustedRSquared: max(0, 1 - (fit.sse / fitted.total) * Double(n - constant.count) / Double(fit.df)),
                                           aicc: values.aicc.flatMap { $0.isFinite ? $0 : nil },
                                           bic: values.bic.isFinite ? values.bic : nil,
                                           mallowsCP: cp.flatMap { $0.isFinite ? $0 : nil },
                                           coefficients: settings.showDetails ? details(fit.indices, training, s, fit.df) : nil,
                                           validationRSquared: score.flatMap { $0.isFinite ? $0 : nil },
                                           validationS: validationError.map { sqrt($0 / Double(testCount)) })
        }
        let model = fitted.entries[selected]
        return (model.groups, model.fit.indices, fitted.total,
                SelectionReport(settings: settings, steps: steps, selectedStep: selected, validation: summary))
    }
}
