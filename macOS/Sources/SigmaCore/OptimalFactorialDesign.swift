import Foundation

public enum OptimalFactorialDesign {
    public static let title = "Выбор оптимального факторного плана"
    public static let surfaceTitle = "Выбор оптимального плана поверхности отклика"

    struct Candidates {
        let inputs: [Column]
        let points: [[Double]]
        let labels: [String]
        var mixtureComponents: Int? = nil
    }

    static func candidates(in sheet: Worksheet, terms: [RegressionTerm], block: Column?,
                           columns: [Column], surface: Bool, coded: Bool?, categorical: Set<String>,
                           levels: [Cell]?, cancellation: () throws -> Void) throws -> Candidates {
        let layout = surface ? sheet.responseSurfacePlan?.columns : sheet.factorialLayout
        let distance = terms.isEmpty
        let ids = terms.flatMap(\.predictorIDs).reduce(into: [String]()) { ids, id in
            if !ids.contains(id) { ids.append(id) }
        }
        let available = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let factors = distance ? columns : ids.compactMap { available[$0] }
        let factorIDs = Set(factors.map(\.id))
        let inputs = factors + [block].compactMap { $0 }
        let runs = factors.first?.dataRowCount ?? 0
        let error = SigmaError.invalid("Проверьте члены модели и заполненные столбцы кандидатов одинаковой длины.")
        guard (distance ? 2...50 : 1...50).contains(factors.count), factorIDs.count == factors.count,
              runs > 0, runs <= sheet.rowCount, inputs.allSatisfy({ $0.dataRowCount == runs && $0.kind != .dateSerial }),
              distance ? factors.allSatisfy({ $0.kind == .numeric }) : factors.count == ids.count,
              block.map({ !factorIDs.contains($0.id) }) ?? true,
              categorical.isSubset(of: factorIDs) else { throw error }
        let storedCategories = surface ? sheet.responseSurfacePlan?.categorical.intersection(factorIDs) ?? [] : []
        let categories = categorical.union(storedCategories)
        let isCoded = coded ?? layout?.coded ?? false
        let continuous = factors.filter { $0.kind == .numeric && !categories.contains($0.id) }
        let supplied = levels ?? []
        if levels != nil, !surface || supplied.count != 2 * continuous.count {
            throw SigmaError.invalid("Укажите два уровня для каждого непрерывного фактора RESMODEL.")
        }
        var transformations: [String: LinearRegressionModel.InputCoding] = [:]
        if surface && !isCoded {
            for (index, factor) in continuous.enumerated() {
                let values = factor.values.prefix(runs).compactMap(\.number)
                let bounds = levels == nil ? layout?.levels[factor.id] ?? [values.min(), values.max()].compactMap { $0 }.map(Cell.number)
                    : Array(supplied[(2 * index)..<(2 * index + 2)])
                guard bounds.count == 2, let low = bounds[0].number, let high = bounds[1].number,
                      let transform = LinearRegressionModel.InputCoding(low: low, high: high) else { throw error }
                transformations[factor.id] = transform
            }
        }
        if distance {
            guard runs <= WorkbookReading.maxCells / factors.count else { throw Statistics.rangeError }
            let points = try (0..<runs).map { row in
                if row.isMultiple(of: 128) { try cancellation() }
                return try factors.map { column -> Double in
                    let value = column.values[row]
                    let input = try transformations[column.id]?.encode(value) ?? value
                    guard let number = input.number, number.isFinite else { throw error }
                    return number
                }
            }
            return Candidates(inputs: inputs, points: points, labels: [])
        }
        guard !surface || terms.allSatisfy({ $0.predictorIDs.count <= 2 }) else {
            throw SigmaError.invalid("Для поверхности отклика используйте линейные члены, квадраты и парные взаимодействия.")
        }
        var codedLabels: [String: [Cell]] = [:]
        let predictors = try inputs.map { column -> RegressionPredictor in
            let discrete = !surface || column.kind == .text || categories.contains(column.id) || column.id == block?.id
            if !discrete {
                return RegressionPredictor(id: column.id, name: column.name, levels: [], coding: nil, nested: nil)
            }
            let observed = Set(column.values.prefix(runs))
            let stored = column.id == block?.id ? nil : layout?.levels[column.id]
            let ordered = column.levelOrder?.filter(observed.contains)
            let defaults = ordered.flatMap { $0.count == observed.count ? $0 : nil } ?? observed.sorted(by: Cell.levelPrecedes)
            let levels: [Cell]
            if !surface, isCoded, layout?.isGeneralFull == true, column.kind == .numeric, let stored {
                levels = stored
                codedLabels[column.id] = stored
            } else {
                levels = stored.flatMap { observed.isSubset(of: Set($0)) ? $0 : nil } ?? defaults
            }
            guard !observed.contains(.missing), (2...(column.id == block?.id ? 64 : 100)).contains(levels.count),
                  MinitabFactorialDesignFormat.valid(levels, isText: levels.first?.number == nil) else { throw error }
            return RegressionPredictor(id: column.id, name: column.name, levels: levels, coding: .effects, nested: nil)
        }
        let modelTerms = [block.map { RegressionTerm([$0.id]) }].compactMap { $0 } + terms
        let design = try RegressionDesign(predictors: predictors, terms: [], limit: min(2_000, WorkbookReading.maxCells / runs),
                                          limitError: Statistics.rangeError, explicitTerms: modelTerms)
        let points = try (0..<runs).map { row in
            if row.isMultiple(of: 128) { try cancellation() }
            let values = try inputs.map { column -> Cell in
                let value = column.values[row]
                if let labels = codedLabels[column.id] {
                    guard let code = value.number.flatMap(Int.init(exactly:)), (1...labels.count).contains(code) else { throw error }
                    return labels[code - 1]
                }
                return try transformations[column.id]?.encode(value) ?? value
            }
            let point = try design.row(design.encode(values))
            guard point.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            return point
        }
        return Candidates(inputs: inputs, points: points, labels: design.names)
    }
}
