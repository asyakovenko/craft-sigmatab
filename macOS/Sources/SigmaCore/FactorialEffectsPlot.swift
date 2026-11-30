import Foundation

public enum FactorialEffectsPlot {
    public static let title = "Графики факторного плана"
    private static let fittedSection = "FACPLOT · Подогнанные средние"

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == fittedSection && table.title != nil && table.headers.count == 3 && !table.rows.isEmpty
            && table.rows.allSatisfy { row in
                guard row.count == 3, case .text = row[0], case .text = row[1] else { return false }
                return row[2].number?.isFinite == true
            }
    }

    static func tables(response: Column, factors: [Column], sheet: Worksheet, model: LinearRegressionModel,
                       fit: LinearRegressionResult?, main: Bool, interactions: Bool,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        guard (1...15).contains(factors.count), !factors.contains(where: { $0.id == response.id }),
              Set(factors.map(\.id)).count == factors.count else {
            throw SigmaError.invalid("Укажите от одного до 15 разных факторов.")
        }
        var levels = sheet.factorialLayout?.levels ?? [:]
        for predictor in model.predictors where levels[predictor.id] == nil {
            if !predictor.levels.isEmpty {
                levels[predictor.id] = predictor.levels
            } else if let coding = model.surfaceCoding?[predictor.id],
                      let column = sheet.columns.first(where: { $0.id == predictor.id }) {
                let observed = Set(column.values.filter { $0.number?.isFinite == true })
                levels[predictor.id] = [coding.midpoint - coding.halfSpan, coding.midpoint + coding.halfSpan].compactMap { target in
                    observed.min { a, b in
                        let da = abs(a.number! - target), db = abs(b.number! - target)
                        return da == db ? Cell.levelPrecedes(a, b) : da < db
                    }
                }
            }
        }
        let modeled = Set(model.modelTerms.map { Set($0.predictorIDs) })
        var panels = main ? factors.map { [$0] } : []
        if interactions {
            for i in factors.indices {
                for j in factors.indices where i < j {
                    panels.append([factors[i], factors[j]])
                }
            }
        }
        panels = panels.filter { modeled.contains(Set($0.map(\.id))) }
        guard !panels.isEmpty else {
            throw SigmaError.invalid("В модели нет выбранных главных эффектов или парных взаимодействий.")
        }
        let activeIDs = Set(panels.joined().map(\.id))
        for factor in factors where activeIDs.contains(factor.id) {
            guard let values = levels[factor.id], (2...100).contains(values.count), Set(values).count == values.count else {
                throw SigmaError.invalid("Для «\(factor.name)» нужно от 2 до 100 разных уровней.")
            }
        }
        let predict = try model.factorialMeanEvaluator(in: sheet, fitted: fit, levels: levels)
        var rowBudget = WorkbookReading.maxCells / 3
        return try panels.map { panel in
            try cancellation()
            let axis = panel[0], legend = panel.dropFirst().first
            let axisLevels = levels[axis.id] ?? []
            let legendLevels = legend.flatMap { levels[$0.id] } ?? [.text("Среднее")]
            rowBudget -= axisLevels.count * legendLevels.count
            guard rowBudget >= 0 else { throw SigmaError.invalid("Слишком много комбинаций уровней для факторных графиков.") }
            let rows = try legendLevels.flatMap { series in
                try axisLevels.map { x -> [Cell] in
                    var settings = [axis.id: x]
                    if let legend { settings[legend.id] = series }
                    return [.text(x.text), .text(series.text), .number(try predict(settings))]
                }
            }
            return .init(section: fittedSection, title: panel.map(\.name).joined(separator: " × "),
                         headers: [axis.name, legend?.name ?? "", "Среднее"], rows: rows)
        }
    }
}
