import Foundation

extension FactorialAnalysis.Result {
    public func fittedVarianceWeights(in sheet: Worksheet, cancellation: () throws -> Void = {}) throws -> [Cell] {
        try checkWeightsSource(sheet)
        let logFits = values(for: .fits)
        var weights = try logFits.enumerated().map { row, cell -> Cell in
            if row.isMultiple(of: 256) { try cancellation() }
            guard let estimate = cell.number else { return .missing }
            return .number(try Self.reciprocalVariance(logVariance: 2 * estimate))
        }
        if let response = fit.model.responseColumnID, sheet.variabilityInputs?[response]?.replicated == true {
            let design = try VariabilityPreprocessing.design(in: sheet)
            let groups = try VariabilityPreprocessing.groups(by: design, rowCount: sourceRowCount, cancellation: cancellation)
            for (index, group) in groups.enumerated() {
                if index.isMultiple(of: 256) { try cancellation() }
                let fitted = group.compactMap { weights[$0].number }
                if fitted.count == 1, let value = fitted.first {
                    for row in group { weights[row] = .number(value) }
                }
            }
        }
        return weights
    }

    public func adjustedVarianceWeights(in sheet: Worksheet, rowMeans: Column? = nil, covariates: [Column] = [],
                                        cancellation: () throws -> Void = {}) throws -> [Cell] {
        try adjustedVarianceWeights(in: sheet, rowMeans: rowMeans, covariates: covariates, grouping: nil,
                                    cancellation: cancellation)
    }

    func adjustedVarianceWeights(in sheet: Worksheet, rowMeans: Column?, covariates: [Column], grouping: [Column]?,
                                 cancellation: () throws -> Void) throws -> [Cell] {
        try checkWeightsSource(sheet)
        let binding = fit.model.responseColumnID.flatMap { sheet.variabilityInputs?[$0] }
        let location = rowMeans ?? binding?.location.flatMap { id in sheet.columns.first { $0.id == id } }
        let countColumn = fit.model.variabilityCountsColumnID.flatMap { id in sheet.columns.first { $0.id == id } }
        let error = SigmaError.invalid("Для скорректированных весов нужны средние повторов, число измерений и повторные опыты с одинаковыми настройками.")
        guard binding?.replicated != true, let location, location.kind == .numeric,
              countColumn != nil || variabilityFixedCount != nil,
              covariates.count <= 50, Set(covariates.map(\.id)).count == covariates.count,
              ([location] + covariates).allSatisfy({ $0.kind == .numeric && $0.values.count == sourceRowCount }),
              !covariates.contains(where: { $0.id == location.id }) else { throw error }

        let design = try grouping ?? VariabilityPreprocessing.design(in: sheet)
        let groups = try VariabilityPreprocessing.groups(by: design, rowCount: sourceRowCount, cancellation: cancellation)
        let fitted = values(for: .fits)
        var within = Array<Double?>(repeating: nil, count: sourceRowCount)
        for row in fitted.indices {
            if row.isMultiple(of: 256) { try cancellation() }
            let count = countColumn?.values[row].number ?? variabilityFixedCount.map(Double.init)
            guard let estimate = fitted[row].number, let count, count >= 2,
                  location.values[row].number != nil, covariates.allSatisfy({ $0.values[row].number != nil }) else { continue }
            let variance = exp(2 * estimate - log(count))
            guard variance.isFinite, variance > 0 else { throw Statistics.rangeError }
            within[row] = variance
        }
        let eligible = groups.map { $0.filter { within[$0] != nil } }.filter { !$0.isEmpty }
        let independentDF = eligible.reduce(0) { $0 + $1.count - 1 } - covariates.count
        guard independentDF > 0 else { throw error }

        let residualFit = covariates.isEmpty ? nil
            : try VariabilityPreprocessing.withinGroupFit(location, in: eligible, covariates: covariates, cancellation: cancellation)
        var residualSquares = 0.0
        var withinContribution = 0.0
        var offset = 0
        for group in eligible {
            try cancellation()
            let values = group.compactMap { location.values[$0].number }
            let mean = residualFit == nil ? try Statistics.center(values) : 0
            let groupLeverage = 1 / Double(group.count)
            for (index, row) in group.enumerated() {
                let observation = residualFit?.observations[offset + index]
                let residual = observation?.residual ?? (values[index] - mean)
                residualSquares += residual * residual
                // Trace of the within-group residual projection times the diagonal sampling variances.
                withinContribution += max(0, 1 - groupLeverage - (observation?.leverage ?? 0)) * (within[row] ?? 0)
            }
            offset += group.count
        }
        guard residualSquares.isFinite, withinContribution.isFinite else { throw Statistics.rangeError }
        let between = max(0, (residualSquares - withinContribution) / Double(independentDF))
        var weights = Array(repeating: Cell.missing, count: sourceRowCount)
        for row in eligible.joined() {
            guard let variance = within[row] else { continue }
            weights[row] = .number(try Self.reciprocalVariance(logVariance: log(between + variance)))
        }
        return weights
    }

    private func checkWeightsSource(_ sheet: Worksheet) throws {
        guard isVariabilityAnalysis, sourceRowCount == sheet.rowCount else {
            throw SigmaError.invalid("Для весов нужна рассчитанная модель разброса и её исходный лист.")
        }
    }

    private static func reciprocalVariance(logVariance: Double) throws -> Double {
        let weight = exp(-logVariance)
        guard weight.isFinite, weight > 0 else { throw Statistics.rangeError }
        return weight
    }
}
