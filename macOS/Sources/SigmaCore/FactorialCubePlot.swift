import Foundation

/// A response or design-only cube, preserved as an output table.
public struct FactorialCubePlot {
    public static let title = "Кубический график"
    private static let responseSection = "FFCUBE · Вершины"
    private static let designSection = "FFCUBE · План"
    private static let fittedSection = "MFFCUBE · Вершины"

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == responseSection || table.section == designSection || table.section == fittedSection
    }
    private static let runHeader = "Опыты"
    private static let designHeader = "Сочетания"

    public struct Vertex {
        public let levels: [Cell]
        public let count: Int
        public let mean: Double?
        public var isPlotted: Bool { mean != nil || count > 0 }

        fileprivate init?(_ row: [Cell], width: Int, fitted: Bool) {
            guard row.count == width + 2,
                  row.last == .missing || row.last?.number?.isFinite == true else { return nil }
            let count = fitted && row[width] == .missing ? 0 : row[width].number.flatMap(Int.init(exactly:))
            guard let count, count >= 0 else { return nil }
            levels = Array(row.prefix(width))
            self.count = count
            mean = row.last?.number
        }
    }

    public let title: String
    public let factors: [String]
    public let levels: [[Cell]]
    public let response: String?
    public let fitted: Bool
    /// Corner indices follow standard order: the first factor changes fastest.
    public let vertices: [Vertex]
    public let center: Vertex?

    public init?(table: MinitabProjectTable) {
        let width = table.headers.count - 2
        guard Self.isPlotTable(table), (2...8).contains(width),
              table.headers[width] == Self.runHeader else { return nil }
        let count = 1 << width
        guard table.rows.count == count || (width <= 5 && table.rows.count == count + 1) else { return nil }
        let fitted = table.section == Self.fittedSection
        let entries = table.rows.compactMap { Vertex($0, width: width, fitted: fitted) }
        guard entries.count == table.rows.count else { return nil }
        let levels = (0..<width).map { [entries[0].levels[$0], entries[1 << $0].levels[$0]] }
        guard levels.allSatisfy({ $0[0] != $0[1] && !$0.contains(.missing) }),
              entries.prefix(count).enumerated().allSatisfy({ index, item in
                  item.levels.enumerated().allSatisfy { bit, level in levels[bit][(index >> bit) & 1] == level }
              }) else { return nil }
        self.title = table.title ?? Self.title
        factors = Array(table.headers.prefix(width))
        self.levels = levels
        self.fitted = fitted
        response = table.section == Self.designSection ? nil : table.headers[width + 1]
        vertices = Array(entries.prefix(count))
        center = entries.count > count ? entries.last : nil
    }

    static func report(in sheet: Worksheet, factors: [Column], responses: [Column], fittedMeans: [Column],
                       explicitLevels: [[Cell]]?,
                       coded: Bool, mixture: Bool, center: Column?, title: String?, cancellation: () throws -> Void) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Проверьте разные двухуровневые факторы, числовые отклики и столбец центральных точек.")
        let ids = factors.map(\.id)
        let inputs = factors + responses + fittedMeans + [center].compactMap { $0 }
        let limit = mixture || !fittedMeans.isEmpty ? 7 : 8
        let layout = sheet.factorialLayout
        let noCenterRole = center == nil && layout?.isGeneralFull != true
            && (layout.map { $0.center == nil && Set(ids).isSubset(of: Set($0.factors)) } ?? false)
        guard (2...limit).contains(factors.count), responses.count <= 25,
              Set(inputs.map(\.id)).count == inputs.count,
              factors.allSatisfy({ $0.kind != .dateSerial }), responses.allSatisfy({ $0.kind == .numeric }),
              mixture ? center == nil : center?.kind == .numeric || noCenterRole else { throw invalid }
        let cornerCount = 1 << factors.count
        guard fittedMeans.isEmpty || (fittedMeans.count == responses.count && fittedMeans.allSatisfy {
            $0.kind == .numeric && $0.dataRowCount == cornerCount + 1 &&
                $0.values[cornerCount].number?.isFinite == true
        }) else {
            throw SigmaError.invalid("Для FMEANS нужен столбец на каждый отклик со значениями вершин и общим средним в последней строке.")
        }
        let rows = factors.map(\.dataRowCount).max() ?? 0
        guard rows > 0, rows <= sheet.rowCount, factors.allSatisfy({ $0.values.count >= rows }),
              center.map({ $0.values.count >= rows }) ?? true else { throw invalid }
        if let mixturePlan = sheet.mixturePlan, mixture,
           !Set(ids).isSubset(of: Set(mixturePlan.process)) {
            throw SigmaError.invalid("Для кубического графика смеси выберите процессные переменные плана.")
        }

        var corners: [Int] = [], centers: [Int] = []
        for row in 0..<rows {
            if row.isMultiple(of: 512) { try cancellation() }
            guard factors.allSatisfy({ $0.values[row] != .missing }) else { continue }
            if let center {
                let flag = center.values[row]
                if flag == .missing { continue }
                guard let flag = flag.number, flag == 0 || flag == 1 else { throw invalid }
                if flag == 0 {
                    centers.append(row)
                    continue
                }
            }
            corners.append(row)
        }

        let factorsWithLevels = try factors.enumerated().map { index, factor -> (source: [Cell], display: [Cell]) in
            var seen = Set<Cell>(), observed: [Cell] = []
            for row in corners {
                if row.isMultiple(of: 512) { try cancellation() }
                if seen.insert(factor.values[row]).inserted { observed.append(factor.values[row]) }
                guard observed.count <= 2 else { throw invalid }
            }
            if factor.kind == .numeric { observed.sort(by: Cell.levelPrecedes) }
            let stored: [Cell]?
            if mixture, let plan = sheet.mixturePlan, let index = plan.process.firstIndex(of: factor.id),
               plan.processLevels.indices.contains(index) {
                stored = plan.processLevels[index]
            } else {
                stored = nil
            }
            let display = explicitLevels?[index] ?? stored ?? (coded && factor.kind == .numeric ? [.number(-1), .number(1)] : observed)
            guard display.count == 2,
                  MinitabFactorialDesignFormat.valid(display, isText: display[0].number == nil),
                  display[0] != display[1],
                  coded || (factor.kind == .numeric) == (display[0].number != nil) else { throw invalid }
            let source = coded && factor.kind == .numeric ? [.number(-1), .number(1)] : display
            return (source, display)
        }
        let source = factorsWithLevels.map(\.source)
        let levels = factorsWithLevels.map(\.display)
        var bins = Array(repeating: [Int](), count: cornerCount)
        for row in corners {
            if row.isMultiple(of: 512) { try cancellation() }
            var group = 0
            for index in factors.indices {
                let value = factors[index].values[row]
                guard let number = source[index].firstIndex(of: value) else {
                    throw SigmaError.invalid("Уровень «" + value.text + "» не задан для фактора «" + factors[index].name + "».")
                }
                group |= number << index
            }
            bins[group].append(row)
        }
        if factors.count <= 5 && !centers.isEmpty { bins.append(centers) }
        guard bins.contains(where: { !$0.isEmpty }) else { throw SigmaError.invalid("Для кубического графика нет опытов.") }

        let names = factors.map(\.name)
        let charts = responses.isEmpty ? [nil as Column?] : responses.map(Optional.some)
        var tables: [MinitabProjectTable] = []
        for (chartIndex, response) in charts.enumerated() {
            try cancellation()
            let values = try bins.enumerated().map { index, selection -> [Cell] in
                let labels = Self.labels(levels, index: index)
                guard let response else { return labels + [.number(Double(selection.count)), .missing] }
                if !fittedMeans.isEmpty {
                    let value = fittedMeans[chartIndex].values[index]
                    guard value == .missing || value.number?.isFinite == true else { throw invalid }
                    return labels + [.number(Double(selection.count)), value]
                }
                var mean = 0.0, count = 0
                for (position, row) in selection.enumerated() {
                    if position.isMultiple(of: 512) { try cancellation() }
                    guard response.values.indices.contains(row), let observation = response.values[row].number,
                          observation.isFinite else { continue }
                    count += 1
                    mean += (observation - mean) / Double(count)
                }
                guard mean.isFinite else { throw Statistics.rangeError }
                return labels + [.number(Double(count)), count > 0 ? .number(mean) : .missing]
            }
            let caption = title ?? (response.map { Self.title + " · " + $0.name } ?? Self.title)
            let section = response == nil ? designSection : fittedMeans.isEmpty ? responseSection : fittedSection
            tables.append(.init(section: section, title: caption,
                                headers: names + [runHeader, response?.name ?? designHeader], rows: values))
        }
        let resultTitle = title ?? (responses.count == 1 ? Self.title + " · " + responses[0].name : Self.title)
        var run = AnalysisRun(title: resultTitle, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: inputs.map(\.name), metrics: [])
        run.minitabSourceColumns = inputs.map(\.id)
        run.minitabTables = tables
        return run
    }

    private static func labels(_ levels: [[Cell]], index: Int) -> [Cell] {
        if index == 1 << levels.count {
            return levels.map { pair in
                guard let low = pair[0].number, let high = pair[1].number else { return .missing }
                return .number(low / 2 + high / 2)
            }
        }
        return levels.enumerated().map { bit, pair in pair[(index >> bit) & 1] }
    }

    public static func fittedModel(in run: AnalysisRun) -> PredictionFit? {
        guard run.definitiveScreening != true, run.responseSurface != true else { return nil }
        if let model = run.storedFactorialRegression ?? run.factorialAnalysis?.predictionModel {
            return .linear(model, errorDF: nil)
        }
        if let model = run.binaryFactorialAnalysis?.predictionModel { return .generalized(.binary(model)) }
        guard case .binary(let model) = run.generalizedFit,
              model.factorialProjection != nil || model.factorialInputCoding != nil
        else { return nil }
        return .generalized(.binary(model))
    }

    public static func fittedTerms(in model: PredictionFit) -> [[String]] {
        switch model {
        case .linear(let fit, _):
            return fit.modelTerms.map(\.predictorIDs)
        case .generalized(.binary(let fit)):
            return (fit.explicitTerms ?? (fit.predictors.map { RegressionTerm([$0.id]) } + fit.terms)).map(\.predictorIDs)
        case .generalized(.poisson):
            return []
        }
    }

    static func fittedReport(in sheet: Worksheet, response: Column, factors: [Column], source: AnalysisRun,
                             model: PredictionFit, title: String?, cancellation: () throws -> Void) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Для кубического графика выберите от 2 до 8 разных двухуровневых факторов сохранённой модели.")
        let ids = factors.map(\.id)
        let terms = fittedTerms(in: model)
        let members = Set(terms.joined())
        let layout = sheet.factorialLayout
        guard layout?.isGeneralFull != true, (2...8).contains(ids.count),
              Set(ids).count == ids.count, Set(ids).isSubset(of: members) else { throw invalid }
        var levels = layout?.levels ?? [:]
        let coding: [String: LinearRegressionModel.InputCoding]
        switch model {
        case .linear(let fit, _): coding = fit.surfaceCoding ?? [:]
        case .generalized(.binary(let fit)): coding = fit.factorialInputCoding ?? [:]
        case .generalized(.poisson): throw invalid
        }
        for predictor in model.predictors where levels[predictor.id] == nil {
            if let transform = coding[predictor.id] {
                levels[predictor.id] = [.number(transform.midpoint - transform.halfSpan),
                                        .number(transform.midpoint + transform.halfSpan)]
            } else if predictor.isCategorical {
                levels[predictor.id] = predictor.levels
            }
        }
        let selected = try ids.map { id in
            guard let pair = levels[id], pair.count == 2, pair[0] != pair[1], !pair.contains(.missing),
                  layout?.factors.contains(id) ?? true else { throw invalid }
            return pair
        }
        let evaluate: ([String: Cell], Bool) throws -> Double
        switch model {
        case .linear(let fit, _):
            evaluate = try fit.factorialMeanEvaluator(in: sheet, fitted: source.factorialAnalysis?.fit, levels: levels)
        case .generalized(.binary(let fit)):
            evaluate = try FactorialEffectsPlot.generalizedMean(predictors: fit.predictors, terms: terms.map { RegressionTerm($0) },
                centers: fit.centers, scales: fit.scales, estimates: fit.estimates, means: fit.factorialCovariateMeans ?? [:],
                levels: levels, coding: coding, projection: fit.factorialProjection) { fit.link.evaluate($0).probability }
        case .generalized(.poisson): throw invalid
        }
        let corners = 1 << ids.count
        let center = ids.count <= 5 && sheet.columns.contains {
            $0.id == layout?.center && $0.values.contains(.number(0))
        }
        let rows = try (0..<(corners + (center ? 1 : 0))).map { index -> [Cell] in
            try cancellation()
            let labels = Self.labels(selected, index: index)
            let settings = Dictionary(uniqueKeysWithValues: zip(ids, labels).filter { $0.1 != .missing })
            let value = try evaluate(settings, index == corners)
            guard value.isFinite else { throw Statistics.rangeError }
            return labels + [.missing, .number(value)]
        }
        let caption = title ?? Self.title + " · " + response.name
        let inputs = [response] + factors
        var run = AnalysisRun(title: caption, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: inputs.map(\.name), metrics: [])
        run.minitabSourceColumns = inputs.map(\.id)
        run.minitabTables = [.init(section: fittedSection, title: caption,
                                  headers: factors.map(\.name) + [runHeader, response.name], rows: rows)]
        return run
    }
}
