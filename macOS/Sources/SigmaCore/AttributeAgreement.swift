import Foundation

public enum AttributeAgreement {
    public static let title = "Согласованность оценок экспертов"

    public enum Input: Sendable {
        case stacked(samples: Column, appraisers: Column, response: Column)
        case wide(responses: [Column], appraisers: Int, trials: Int, names: [Cell]?)
    }

    public struct Options: Codable, Equatable, Sendable {
        public var confidence = 0.95
        public var ordinal = false
        public var order: [Cell]?
        public var cohen = false
        public var disagreement = false
        public var withinGraph = true
        public var standardGraph = true
        public var together = true
        public var brief = 2
        public var notes: [String: String] = [:]

        public init() {}
    }

    public struct Agreement: Codable, Equatable, Sendable {
        public let matched: Int
        public let inspected: Int
        public let lower: Double
        public let upper: Double
        public var proportion: Double { Double(matched) / Double(inspected) }

        var valid: Bool {
            (1...WorkbookReading.maxCells).contains(inspected) && (0...inspected).contains(matched)
                && (0...proportion).contains(lower) && (proportion...1).contains(upper)
        }
    }

    public struct Kappa: Codable, Equatable, Sendable {
        public let category: Cell?
        public let estimate: Double?
        public let standardError: Double?
        public let z: Double?
        public let p: Double?
    }

    public struct Rank: Codable, Equatable, Sendable {
        public let estimate: Double
        public let statistic: Double
        public let degreesOfFreedom: Int?
        public let standardError: Double?
        public let p: Double
    }

    public struct Comparison: Codable, Equatable, Sendable {
        public let agreement: Agreement
        public let fleiss: [Kappa]
        public let cohen: [Kappa]
        public let rank: Rank?

        func valid(sampleCount: Int, levels: [Cell]) -> Bool {
            guard agreement.valid, agreement.inspected == sampleCount else { return false }
            for values in [fleiss, cohen] where !values.isEmpty {
                guard values.map(\.category) == levels.map(Optional.some) + [nil],
                      values.allSatisfy({ ($0.estimate.map { (-1...1).contains($0) } ?? true)
                          && ($0.standardError.map { $0.isFinite && $0 >= 0 } ?? true)
                          && ($0.z?.isFinite ?? true) && ($0.p.map { (0...1).contains($0) } ?? true) }) else { return false }
            }
            return rank.map {
                (-1...1).contains($0.estimate) && $0.statistic.isFinite && (0...1).contains($0.p)
                    && ($0.degreesOfFreedom.map { $0 == sampleCount - 1 } ?? true)
                    && ($0.standardError.map { $0.isFinite && $0 > 0 } ?? true)
            } ?? true
        }
    }

    public struct Disagreement: Codable, Equatable, Sendable {
        public let firstAsSecond: Int
        public let secondAsFirst: Int
        public let mixed: Int
        public let firstStandard: Int
        public let secondStandard: Int
    }

    public struct Appraiser: Codable, Equatable, Identifiable, Sendable {
        public let id: Cell
        public let within: Comparison?
        public let againstStandard: Comparison?
        public let disagreement: Disagreement?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let levels: [Cell]
        public let samples: Int
        public let trials: Int
        public let omittedRows: Int
        public let appraisers: [Appraiser]
        public let between: Comparison?
        public let allAgainstStandard: Comparison?

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: AttributeAgreement.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], attributeAgreement: self)
        }

        func validate() throws {
            guard (2...WorkbookReading.maxCells).contains(samples), trials > 0, omittedRows >= 0,
                  !appraisers.isEmpty, appraisers.count <= WorkbookReading.maxCells / samples / trials,
                  (1...WorkbookReading.maxCells).contains(levels.count), Set(levels).count == levels.count,
                  levels.allSatisfy(AttributeAgreement.validLabel), Set(appraisers.map(\.id)).count == appraisers.count,
                  appraisers.allSatisfy({ AttributeAgreement.validLabel($0.id) }),
                  (0...2).contains(options.brief), 0 < options.confidence, options.confidence < 1,
                  appraisers.allSatisfy({ ($0.within != nil) == (trials > 1)
                      && ($0.within?.valid(sampleCount: samples, levels: levels) ?? true)
                      && ($0.againstStandard?.valid(sampleCount: samples, levels: levels) ?? true) }),
                  (between != nil) == (appraisers.count > 1),
                  between?.valid(sampleCount: samples, levels: levels) ?? true,
                  allAgainstStandard?.valid(sampleCount: samples, levels: levels) ?? true else {
                throw SigmaError.invalid("Повреждён отчёт согласованности оценок.")
            }
        }
    }

    private struct Design {
        let names: [Cell]
        let columns: [Column]
        let ratings: [[[Cell]]]
        let standard: [Cell]?
        let inputs: [String]
        let omitted: Int
    }

    public static func fit(_ input: Input, standard: Column? = nil, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.confidence > 0, options.confidence < 1, (0...2).contains(options.brief) else {
            throw SigmaError.invalid("Укажите доверительный уровень между 0 и 100%.")
        }
        let design = try prepare(input, standard: standard, cancellation: cancellation)
        let reference = design.standard
        if options.disagreement, reference == nil {
            throw SigmaError.invalid("Для таблицы расхождений выберите столбец эталона.")
        }
        var distinct = Set(reference ?? [])
        for expert in design.ratings {
            try cancellation()
            for trial in expert { distinct.formUnion(trial) }
        }
        let ordered = distinct.sorted(by: Cell.levelPrecedes)
        let orders = options.ordinal ? design.columns.map { $0.levelOrder ?? [] } : []
        if options.order == nil, let first = orders.first, orders.contains(where: { $0 != first }) {
            throw SigmaError.invalid("Порядок категорий оценок и эталона должен совпадать.")
        }
        let preferred = options.ordinal ? (options.order ?? orders.first ?? []) : []
        let active = preferred.filter { distinct.contains($0) }
        let explicitlyOrdered = Set(active)
        guard explicitlyOrdered.count == active.count,
              !options.ordinal || options.order == nil || active.count == distinct.count else {
            throw SigmaError.invalid("Перечислите все категории оценок и эталона по одному разу.")
        }
        let levels = active + ordered.filter { !explicitlyOrdered.contains($0) }
        let indexes = Dictionary(uniqueKeysWithValues: levels.enumerated().map { ($1, $0) })
        let designRatings = design.ratings.map { $0.map { $0.compactMap { indexes[$0] } } }
        let expected = reference?.compactMap { indexes[$0] }
        let n = designRatings[0][0].count, trials = designRatings[0].count
        let stats = AttributeAgreementStatistics(levels: levels, options: options)
        let experts = try zip(design.names, designRatings).map { name, ratings in
            try cancellation()
            let within = trials > 1 ? try stats.compare(ratings, cancellation: cancellation) : nil
            let against = try expected.map { try stats.compare(ratings, standard: $0, cancellation: cancellation) }
            let disagreement = options.disagreement && levels.count == 2
                ? expected.map { stats.disagreement(ratings, standard: $0) } : nil
            return Appraiser(id: name, within: within, againstStandard: against, disagreement: disagreement)
        }
        let allRatings = designRatings.flatMap { $0 }
        let between = experts.count > 1 ? try stats.compare(allRatings, cancellation: cancellation) : nil
        let allAgainst = experts.count > 1
            ? try expected.map { try stats.compare(allRatings, standard: $0, cancellation: cancellation) } : nil
        let result = Result(options: options, inputs: design.inputs, levels: levels,
                            samples: n, trials: trials, omittedRows: design.omitted, appraisers: experts,
                            between: between, allAgainstStandard: allAgainst)
        try result.validate()
        return result
    }

    private static func prepare(_ input: Input, standard: Column?, cancellation: () throws -> Void) throws -> Design {
        let balanceError = SigmaError.invalid("Каждый эксперт должен оценить все образцы одинаковое число раз.")
        let responseError = SigmaError.invalid("Для каждого испытания нужна оценка, а для каждого образца — один эталон, если он задан.")
        switch input {
        case .stacked(let samples, let experts, let response):
            let columns = [samples, experts, response] + [standard].compactMap { $0 }
            let n = try rowCount(columns, ratings: [response], standard: standard)
            var byExpert: [Cell: [Cell: [Cell]]] = [:]
            var reference: [Cell: Cell] = [:], sampleIDs = Set<Cell>()
            var omitted = 0
            for row in 0..<n {
                if row.isMultiple(of: 4096) { try cancellation() }
                let sample = cell(samples, row), expert = cell(experts, row), rating = cell(response, row)
                if sample == .missing || expert == .missing { omitted += 1; continue }
                guard validLabel(sample), validLabel(expert), validLabel(rating) else { throw responseError }
                if let standard {
                    let target = cell(standard, row)
                    guard validLabel(target), reference[sample].map({ $0 == target }) ?? true else { throw responseError }
                    reference[sample] = target
                }
                byExpert[expert, default: [:]][sample, default: []].append(rating)
                sampleIDs.insert(sample)
            }
            let ordered = sampleIDs.sorted(by: Cell.levelPrecedes)
            let names = byExpert.keys.sorted(by: Cell.levelPrecedes)
            guard ordered.count >= 2, let first = names.first, let initial = ordered.first,
                  let trials = byExpert[first]?[initial]?.count, trials > 0 else { throw balanceError }
            let ratings = try names.map { name in
                try cancellation()
                var matrix = Array(repeating: [Cell](), count: trials)
                for id in ordered {
                    guard let rows = byExpert[name]?[id], rows.count == trials else { throw balanceError }
                    for index in rows.indices { matrix[index].append(rows[index]) }
                }
                return matrix
            }
            return Design(names: names, columns: [response] + [standard].compactMap { $0 }, ratings: ratings,
                          standard: standard.map { _ in ordered.compactMap { reference[$0] } }, inputs: columns.map(\.name),
                          omitted: omitted)
        case .wide(let responses, let expertCount, let trials, let supplied):
            guard expertCount > 0, trials > 0, responses.count.isMultiple(of: trials),
                  responses.count / trials == expertCount else {
                throw SigmaError.invalid("Число столбцов должно равняться числу экспертов, умноженному на число испытаний.")
            }
            let columns = responses + [standard].compactMap { $0 }
            let n = try rowCount(columns, ratings: responses, standard: standard)
            let names = supplied ?? (0..<expertCount).map {
                .text(trials == 1 ? responses[$0].name : "Эксперт \($0 + 1)")
            }
            guard names.count == expertCount, Set(names).count == names.count, names.allSatisfy(validLabel) else {
                throw SigmaError.invalid("Укажите одно уникальное имя для каждого эксперта.")
            }
            let ratings = try (0..<expertCount).map { index in
                try cancellation()
                return try responses[index * trials..<(index + 1) * trials].map { response in
                    let values = Array(response.values.prefix(n))
                    guard values.count == n, values.allSatisfy(validLabel) else { throw responseError }
                    return values
                }
            }
            let targets = try standard.map { column in
                let values = Array(column.values.prefix(n))
                guard values.count == n, values.allSatisfy(validLabel) else { throw responseError }
                return values
            }
            return Design(names: names, columns: columns, ratings: ratings, standard: targets,
                          inputs: columns.map(\.name), omitted: 0)
        }
    }

    private static func rowCount(_ columns: [Column], ratings: [Column], standard: Column?) throws -> Int {
        guard let first = ratings.first else { throw SigmaError.invalid("Выберите столбцы оценок.") }
        let n = first.dataRowCount
        guard n >= 2, n <= WorkbookReading.maxCells / columns.count,
              columns.allSatisfy({ $0.kind != .dateSerial && $0.dataRowCount == n }),
              ratings.allSatisfy({ $0.kind == first.kind }), standard.map({ $0.kind == first.kind }) ?? true,
              Set(columns.map(\.id)).count == columns.count else {
            throw SigmaError.invalid("Выберите разные столбцы одинаковой длины. Тип оценок и эталона должен совпадать.")
        }
        return n
    }

    private static func cell(_ column: Column, _ row: Int) -> Cell {
        column.values.indices.contains(row) ? column.values[row] : .missing
    }

    private static func validLabel(_ value: Cell) -> Bool {
        value != .missing && (value.number?.isFinite ?? true)
    }
}
