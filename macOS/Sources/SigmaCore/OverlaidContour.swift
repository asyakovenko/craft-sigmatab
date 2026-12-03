import Foundation

public struct OverlaidContour: Sendable {
    public static let title = "Наложенная контурная диаграмма"
    public static let limitsSection = "MOVERCONT · Границы"
    public static let gridSection = "MOVERCONT · Поверхность"
    public static let holdSection = "MOVERCONT · Фиксированные значения"
    public static let maximumResponses = 25
    public enum Family: String {
        case linear, generalLinear, binary, poisson
    }

    public static func model(in run: AnalysisRun) -> PredictionFit? {
        if let model = run.linearRegressionForFactorialPlot { return .linear(model,errorDF:nil) }
        guard run.binaryFactorialAnalysis == nil else { return nil }
        return run.generalizedFit.map(PredictionFit.generalized)
    }
    public static func family(of model: PredictionFit, from run: AnalysisRun? = nil) -> Family {
        switch model {
        case .linear: run?.isGeneralLinearModel == true ? .generalLinear : .linear
        case .generalized(.binary): .binary
        case .generalized(.poisson): .poisson
        }
    }

    public static func defaultHoldingValues(for model: PredictionFit, in sheet: Worksheet) -> [String: Cell] {
        let fittedMeans: [String: Double]?
        if case .linear(let fit, _) = model { fittedMeans = fit.comparisonCovariateMeans }
        else { fittedMeans = nil }
        var defaults: [String: Cell] = [:]
        for predictor in model.predictors {
            if predictor.isCategorical {
                defaults[predictor.id] = predictor.levels.min(by: Cell.levelPrecedes)
            } else if let mean = fittedMeans?[predictor.id], mean.isFinite {
                defaults[predictor.id] = .number(mean)
            } else if let column = sheet.columns.first(where: { $0.id == predictor.id }),
                      let mean = try? Statistics.center(column.values.prefix(column.dataRowCount).compactMap(\.number)) {
                defaults[predictor.id] = .number(mean)
            }
        }
        return defaults
    }

    public struct Layer: Sendable {
        public let response: String
        public let limits: ClosedRange<Double>
        public let mesh: FittedGraphMesh
    }
    public let title: String
    public let x: String
    public let y: String
    public let layers: [Layer]
    public let fixed: [String]

    public init?(tables: [MinitabProjectTable]) {
        guard let meta = tables.first(where:{ $0.section == Self.limitsSection }), meta.headers.count == 3,
              let title = meta.title, !meta.rows.isEmpty else { return nil }
        let grids = tables.filter { $0.section == Self.gridSection }
        guard meta.rows.count == grids.count else { return nil }
        var layers = [Layer]()
        for (row,table) in zip(meta.rows,grids) {
            guard row.count == 3, table.title == row[0].text, let low = row[1].number, let high = row[2].number,
                  low.isFinite, high.isFinite, low < high, let mesh = FittedGraphMesh(table:table,isRegular:false),
                  layers.first.map({ $0.mesh.xs == mesh.xs && $0.mesh.ys == mesh.ys }) ?? true else { return nil }
            layers.append(.init(response:row[0].text,limits:low...high,mesh:mesh))
        }
        self.title = title
        x = meta.headers[1]
        y = meta.headers[2]
        self.layers = layers
        fixed = tables.first(where:{ $0.section == Self.holdSection })?.rows.compactMap { row in
            row.count == 2 ? row[0].text + " = " + row[1].text : nil
        } ?? []
    }

    static func coordinates(_ column: Column) throws -> [Double] {
        let values = column.values.prefix(column.dataRowCount).compactMap(\.number)
        guard let low = values.min(), let high = values.max(), high > low else { throw Statistics.rangeError }
        let axis = FittedGraphMesh.axis(from: low, to: high, count: 41)
        guard FittedGraphMesh.validAxis(axis) else { throw Statistics.rangeError }
        return axis
    }

    static func grid(model: PredictionFit, x: Column, y: Column, fixed: [String:Cell],
                     xs: [Double], ys: [Double], cancellation: () throws -> Void) throws -> FittedGraphMesh {
        let evaluate: ([Cell]) throws -> Double
        switch model {
        case .linear(let fitted,_): evaluate = try fitted.responseEvaluator()
        case .generalized(let fitted):
            let prediction = try fitted.estimateEvaluator(confidence:nil,interval:fitted.intervalKind)
            evaluate = { try prediction($0).fit }
        }
        var values = model.predictors.map { fixed[$0.id] ?? .missing }
        let xi = model.predictors.firstIndex { $0.id == x.id }, yi = model.predictors.firstIndex { $0.id == y.id }
        let rows = try ys.map { vertical in
            try cancellation()
            if let yi { values[yi] = .number(vertical) }
            return try xs.map { horizontal in
                if let xi { values[xi] = .number(horizontal) }
                return try evaluate(values)
            }
        }
        return FittedGraphMesh(xs:xs,ys:ys,values:rows,isRegular:false)
    }
}
