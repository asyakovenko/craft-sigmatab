import Foundation

public struct OverlaidContour: Sendable {
    public static let title = "Наложенная контурная диаграмма"
    public static let limitsSection = "MOVERCONT · Границы"
    public static let gridSection = "MOVERCONT · Поверхность"
    public static let holdSection = "MOVERCONT · Фиксированные значения"
    public static let maximumResponses = 25
    public enum Family: String {
        case linear, generalLinear, binary, poisson, factorial, responseSurface, definitiveScreening

        public var isResponseDesign: Bool { self == .responseSurface || self == .definitiveScreening }
        public var hasDesignUnits: Bool { self == .factorial || isResponseDesign }

        public func isCodedWorksheet(_ sheet: Worksheet) -> Bool {
            switch self {
            case .factorial: sheet.factorialLayout?.coded == true
            case .responseSurface: ResponseSurfaceAnalysis.designColumns(for: sheet, screening: false)?.coded == true
            case .definitiveScreening: ResponseSurfaceAnalysis.designColumns(for: sheet, screening: true)?.coded == true
            default: false
            }
        }
    }

    public static func model(in run: AnalysisRun) -> PredictionFit? {
        if let model = run.linearRegressionForFactorialPlot { return .linear(model,errorDF:nil) }
        guard run.binaryFactorialAnalysis == nil else { return nil }
        return run.generalizedFit.map(PredictionFit.generalized)
    }
    public static func responseDesignModel(in run: AnalysisRun, sheet: Worksheet,
                                           family: FactorialEffectsPlot.RegressionFamily) -> PredictionFit? {
        guard family.isResponseDesign, let model = family.model(in: run) else { return nil }
        guard let layout = ResponseSurfaceAnalysis.designColumns(for: sheet, screening: family == .definitiveScreening), layout.coded,
              case .linear(var fit, let errorDF) = model else { return model }
        // A fitted model can store coded coefficients without the natural-unit transform.
        var coding = fit.surfaceCoding ?? [:]
        for factor in layout.factors where coding[factor] == nil {
            guard fit.predictors.contains(where: { $0.id == factor && !$0.isCategorical }),
                  let levels = layout.levels[factor], levels.count == 2,
                  let low = levels[0].number, let high = levels[1].number else { continue }
            coding[factor] = .init(low: low, high: high)
        }
        fit.surfaceCoding = coding
        return .linear(fit, errorDF: errorDF)
    }

    public static func family(of model: PredictionFit, from run: AnalysisRun? = nil) -> Family {
        switch model {
        case .linear: run?.isGeneralLinearModel == true ? .generalLinear : .linear
        case .generalized(.binary): .binary
        case .generalized(.poisson): .poisson
        }
    }

    static func factorialCoding(for model: PredictionFit) -> [String: LinearRegressionModel.InputCoding] {
        switch model {
        case .linear(let fit, _): fit.surfaceCoding ?? [:]
        case .generalized(.binary(let fit)): fit.factorialInputCoding ?? [:]
        case .generalized(.poisson): [:]
        }
    }

    public static func factorialAxes(for model: PredictionFit, in sheet: Worksheet) -> [RegressionPredictor] {
        let ids = sheet.factorialLayout.map { Set($0.factors) } ?? Set(factorialCoding(for: model).keys)
        return model.predictors.filter { !$0.isCategorical && ids.contains($0.id) }
    }

    public static func factorialAxes(for models: [PredictionFit], in sheet: Worksheet) -> [RegressionPredictor] {
        var seen = Set<String>()
        return models.flatMap { factorialAxes(for: $0, in: sheet) }.filter { seen.insert($0.id).inserted }
    }

    public static func screeningAxes(for model: PredictionFit, in sheet: Worksheet) -> [RegressionPredictor] {
        let plan = ResponseSurfaceAnalysis.designColumns(for: sheet, screening: true)
        let ids = plan.map { Set($0.factors) } ?? Set(factorialCoding(for: model).keys)
        return model.predictors.filter { !$0.isCategorical && ids.contains($0.id) }
    }

    public static func screeningAxes(for models: [PredictionFit], in sheet: Worksheet) -> [RegressionPredictor] {
        var seen = Set<String>()
        return models.flatMap { screeningAxes(for: $0, in: sheet) }.filter { seen.insert($0.id).inserted }
    }

    public static func commonLevels(for predictor: RegressionPredictor, in models: [PredictionFit]) -> [Cell] {
        let others = models.flatMap(\.predictors).filter { $0.id == predictor.id }
        return predictor.levels.filter { level in others.allSatisfy { $0.levels.contains(level) } }
    }

    public static func defaultHoldingValues(for model: PredictionFit, in sheet: Worksheet,
                                            family: Family = .linear) -> [String: Cell] {
        let fittedMeans: [String: Double]?
        switch model {
        case .linear(let fit, _): fittedMeans = fit.comparisonCovariateMeans
        case .generalized(.binary(let fit)) where family.hasDesignUnits: fittedMeans = fit.factorialCovariateMeans
        default: fittedMeans = nil
        }
        let coding = family.isCodedWorksheet(sheet) ? factorialCoding(for: model) : [:]
        var defaults: [String: Cell] = [:]
        for predictor in model.predictors {
            if predictor.isCategorical {
                defaults[predictor.id] = predictor.levels.min(by: Cell.levelPrecedes)
            } else if let mean = fittedMeans?[predictor.id], mean.isFinite {
                defaults[predictor.id] = .number(mean)
            } else if let column = sheet.columns.first(where: { $0.id == predictor.id }),
                      let mean = try? Statistics.center(column.values.prefix(column.dataRowCount).compactMap(\.number)) {
                let natural = coding[predictor.id].map { $0.midpoint + mean * $0.halfSpan } ?? mean
                if natural.isFinite { defaults[predictor.id] = .number(natural) }
            }
        }
        return defaults
    }

    public struct Layer: Sendable {
        public let response: String
        public let limits: ClosedRange<Double>
        public let mesh: FittedGraphMesh

        public func valueForContour(_ value: Double) -> Double {
            let low = limits.lowerBound, high = limits.upperBound
            // A fitted value on the contour can round a few ULPs beyond the limit.
            if value < low, low - value <= 4 * low.ulp { return low }
            if value > high, value - high <= 4 * high.ulp { return high }
            return value
        }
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

    static func coordinates(_ column: Column, design: LinearRegressionModel.InputCoding? = nil,
                            coded: Bool = false) throws -> [Double] {
        let low: Double, high: Double
        if let design {
            low = coded ? -1 : design.midpoint - abs(design.halfSpan)
            high = coded ? 1 : design.midpoint + abs(design.halfSpan)
        } else {
            let values = column.values.prefix(column.dataRowCount).compactMap(\.number)
            guard let minimum = values.min(), let maximum = values.max(), maximum > minimum else {
                throw Statistics.rangeError
            }
            low = minimum
            high = maximum
        }
        let axis = FittedGraphMesh.axis(from: low, to: high, count: 41)
        guard FittedGraphMesh.validAxis(axis) else { throw Statistics.rangeError }
        return axis
    }

    static func grid(model: PredictionFit, x: Column, y: Column, fixed: [String:Cell],
                     xs: [Double], ys: [Double], xUnits: LinearRegressionModel.InputCoding? = nil,
                     yUnits: LinearRegressionModel.InputCoding? = nil, cancellation: () throws -> Void) throws -> FittedGraphMesh {
        let evaluate: ([Cell]) throws -> Double
        switch model {
        case .linear(let fitted,_): evaluate = try fitted.responseEvaluator()
        case .generalized(let fitted):
            let prediction = try fitted.estimateEvaluator(confidence:nil,interval:fitted.intervalKind)
            evaluate = { try prediction($0).fit }
        }
        var values = model.predictors.map { fixed[$0.id] ?? .missing }
        let xi = model.predictors.firstIndex { $0.id == x.id }, yi = model.predictors.firstIndex { $0.id == y.id }
        let inputs = xs.map { coordinate in xUnits.map { $0.midpoint + coordinate * $0.halfSpan } ?? coordinate }
        let rows = try ys.map { vertical in
            try cancellation()
            if let yi {
                values[yi] = .number(yUnits.map { $0.midpoint + vertical * $0.halfSpan } ?? vertical)
            }
            return try inputs.map { horizontal in
                if let xi { values[xi] = .number(horizontal) }
                return try evaluate(values)
            }
        }
        return FittedGraphMesh(xs:xs,ys:ys,values:rows,isRegular:false)
    }
}
