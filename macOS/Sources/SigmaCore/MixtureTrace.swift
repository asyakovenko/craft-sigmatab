import Foundation

public enum MixtureTrace {
    public static let title = "График отклика смеси"
    public static let curveSection = "TRACE · Кривые"
    public static let graphSection = "TRACE · Оси и линии"
    public static let referenceTitle = "Опорная смесь"

    enum Reference {
        case centroid
        case row(Int)
        case coordinates([Double])
    }

    struct Options {
        var piepel = false
        var reference: Reference = .centroid
        var totals: [Double]?
        var lower: [Double]?
        var upper: [Double]?
        var constraints: [MixtureDesign.Constraint]?
        var process: [Double]?
        var processLevel = -1.0
        var holdAmount: Double?
        var pseudoModel: Bool?
        var axisMinimum = [Double?](repeating: nil, count: 2)
        var axisMaximum = [Double?](repeating: nil, count: 2)
        var lineTypes: [Int] = []
        var colors: [Int] = []
        var chartTitle: String?
    }

    public struct Point: Sendable {
        public let x: Double
        public let y: Double
    }

    public struct Curve: Identifiable, Sendable {
        public let id: String
        public let points: [Point]
        public let line: Int
        public let color: Int?
    }

    public struct Plot: Sendable {
        public let curves: [Curve]
        public let title: String
        public let xLabel: String
        public let yLabel: String
        public let xDomain: ClosedRange<Double>
        public let yDomain: ClosedRange<Double>
        public let referenceY: Double

        public init?(tables: [MinitabProjectTable]) {
            guard let series = tables.first(where: { $0.section == MixtureTrace.curveSection }),
                  let settings = tables.first(where: { $0.section == MixtureTrace.graphSection && $0.headers.count == 7 }),
                  series.headers.count == 3, !series.rows.isEmpty,
                  series.rows.count <= 2_040, settings.rows.count <= 20,
                  let axis = settings.rows.first, axis.count == 7,
                  let referenceY = axis[6].number, referenceY.isFinite else { return nil }
            var points: [String: [Point]] = [:]
            for row in series.rows {
                guard row.count == 3, case .text(let name) = row[0],
                      let x = row[1].number, x.isFinite, let y = row[2].number, y.isFinite else { return nil }
                points[name, default: []].append(Point(x: x, y: y))
            }
            var seen = Set<String>()
            let curves = settings.rows.compactMap { row -> Curve? in
                guard row.count == 7, case .text(let name) = row[0], seen.insert(name).inserted,
                      let values = points[name], let line = row[1].number.flatMap(Int.init(exactly:)), (1...6).contains(line) else { return nil }
                return Curve(id: name, points: values, line: line, color: row[2].number.flatMap(Int.init(exactly:)))
            }
            let all = curves.flatMap(\.points)
            guard curves.count == points.count, let xDomain = MixtureTrace.domain(all.map(\.x), from: axis[3].number, to: axis[4].number, padding: 0.04),
                  let yTable = tables.first(where: { $0.section == MixtureTrace.graphSection && $0.headers.count == 2 }),
                  let y = yTable.rows.first, y.count == 2,
                  let yDomain = MixtureTrace.domain(all.map(\.y), from: y[0].number, to: y[1].number, padding: 0.07) else { return nil }
            self.curves = curves
            title = series.title ?? MixtureTrace.title
            xLabel = series.headers[1]
            yLabel = series.headers[2]
            self.xDomain = xDomain
            self.yDomain = yDomain
            self.referenceY = referenceY
        }
    }

    public static func available(in runs: [AnalysisRun], sheet: Worksheet) -> [MixtureRegression.SavedModel] {
        var seen = Set<String>()
        return runs.reversed().compactMap { run in
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let model = run.mixtureModel, let id = model.model.responseColumnID,
                  seen.insert(id).inserted else { return nil }
            return model
        }.reversed()
    }

    private static let invalid = SigmaError.invalid("Проверьте опорную смесь, границы компонентов и фиксированные уровни TRACE.")
    private static let epsilon = 1e-9

    static func reports(model saved: MixtureRegression.SavedModel, in sheet: Worksheet, options: Options,
                        command: String, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let design = saved.design
        let q = design.components, ids = saved.componentIDs
        let byID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let components = ids.compactMap { byID[$0] }
        let layout = sheet.mixturePlan.flatMap { Set($0.components) == Set(ids) ? $0 : nil }
        let layoutOrder = Dictionary(uniqueKeysWithValues: (layout?.components ?? []).enumerated().map { ($1, $0) })
        guard (2...20).contains(q), components.count == q, sheet.rowCount > 0, design.lower.count == q,
              design.coding.count == design.sources.count - q,
              options.lineTypes.isEmpty || [1, q].contains(options.lineTypes.count),
              options.colors.isEmpty || [1, q].contains(options.colors.count),
              options.lineTypes.allSatisfy({ (1...6).contains($0) }),
              options.colors.allSatisfy({ (1...100).contains($0) }) else { throw invalid }
        let amountLevels = saved.amountID == nil ? [] : (design.coding.last?.levels.compactMap(\.number) ?? [])
        let totals = options.totals ?? [options.holdAmount ?? amountLevels.first ?? layout?.total.first ?? 1]
        guard (1...5).contains(totals.count), Set(totals).count == totals.count,
              totals.allSatisfy({ $0.isFinite && $0 > 0 }),
              options.holdAmount == nil || !amountLevels.isEmpty else { throw invalid }
        let model = try MixtureRegression.refit(saved, in: sheet, pseudo: options.pseudoModel ?? saved.usesPseudo,
                                                cancellation: cancellation)
        let factors = saved.processIDs
        let process = options.process ?? Array(repeating: options.processLevel, count: factors.count)
        guard process.count == factors.count, process.allSatisfy({ (-1...1).contains($0) }) else { throw invalid }
        var hold = [String: Cell]()
        for (i, id) in factors.enumerated() {
            let levels = design.coding[i].levels
            if let low = levels.first?.number, let high = levels.last?.number {
                hold[id] = .number((low / 2 + high / 2) + process[i] * (high / 2 - low / 2))
            } else {
                guard levels.count == 2, abs(process[i]) == 1 else { throw invalid }
                hold[id] = process[i] < 0 ? levels.first : levels.last
            }
        }
        if let block = design.blocks {
            guard let predictor = model.model.predictors.first(where: { $0.id == block }),
                  let level = predictor.levels.first else { throw invalid }
            hold[block] = level
        }
        return try totals.map { total in
            try cancellation()
            let amount = options.holdAmount ?? total
            var held = hold
            if let amountID = model.amountID {
                guard let low = amountLevels.min(), let high = amountLevels.max(), (low...high).contains(amount),
                      abs(amount - total) <= epsilon * max(1, total) else { throw invalid }
                held[amountID] = .number(amount)
            }
            let lower = (options.lower ?? ids.enumerated().map { i, id in
                guard let index = layoutOrder[id], let bound = layout?.lower[safe: index] else { return design.lower[i] * total }
                return bound
            }).map { $0 / total }
            let upper = (options.upper ?? ids.map { id in
                guard let index = layoutOrder[id], let bound = layout?.upper[safe: index] else { return total }
                return min(bound, total)
            }).map { $0 / total }
            let limits: [MixtureDesign.Constraint]
            if let constraints = options.constraints { limits = constraints }
            else {
                limits = try (layout?.constraints ?? []).map { bound in
                    let coefficients = ids.compactMap { layoutOrder[$0].flatMap { bound.coefficients[safe: $0] } }
                    guard coefficients.count == q else { throw invalid }
                    return MixtureDesign.Constraint(lower: bound.lower, coefficients: coefficients, upper: bound.upper)
                }
            }
            let constraints = limits.map {
                MixtureDesign.Constraint(lower: $0.lower.map { $0 / total }, coefficients: $0.coefficients,
                                         upper: $0.upper.map { $0 / total })
            }
            guard lower.count == q, upper.count == q, lower.allSatisfy({ (0...1).contains($0) }),
                  upper.allSatisfy({ (0...1).contains($0) }), zip(lower, upper).allSatisfy(<=),
                  lower.reduce(0, +) < 1, upper.reduce(0, +) >= 1 - epsilon,
                  constraints.count <= 10, constraints.allSatisfy({ bound in
                      bound.coefficients.count == q && bound.coefficients.allSatisfy(\.isFinite)
                          && (bound.lower != nil || bound.upper != nil)
                          && (bound.lower?.isFinite ?? true) && (bound.upper?.isFinite ?? true)
                          && (bound.lower ?? -.infinity) <= (bound.upper ?? .infinity)
                  }) else { throw invalid }
            let reference: [Double]
            switch options.reference {
            case .centroid:
                reference = try MixtureDesign.centroidOfVertices(lower: lower, upper: upper, constraints: constraints,
                                                                cancellation: cancellation)
            case .row(let row):
                guard (1...sheet.rowCount).contains(row) else { throw invalid }
                let cells = components.compactMap { $0.values[safe: row - 1]?.number }
                guard cells.count == q else { throw invalid }
                switch design.input {
                case .amount:
                    let rowTotal = cells.reduce(0, +)
                    guard rowTotal > 0 else { throw invalid }
                    reference = cells.map { $0 / rowTotal }
                case .proportion: reference = cells
                case .pseudo:
                    let span = 1 - design.lower.reduce(0, +)
                    reference = zip(cells, design.lower).map { $0 * span + $1 }
                }
            case .coordinates(let values):
                reference = values.map { $0 / total }
            }
            guard reference.count == q, reference.allSatisfy(\.isFinite),
                  abs(reference.reduce(0, +) - 1) <= epsilon else { throw invalid }
            let names = components.map(\.name)
            func fit(_ point: [Double]) throws -> Double {
                let scaled: [Double]
                switch design.input {
                case .amount: scaled = point.map { max(0, $0) * amount }
                case .proportion: scaled = point.map { max(0, $0) }
                case .pseudo:
                    let span = 1 - design.lower.reduce(0, +)
                    scaled = zip(point, design.lower).map { ($0 - $1) / span }
                }
                var scenario = held
                for (id, value) in zip(ids, scaled) { scenario[id] = .number(value) }
                return try model.predict(scenario).value
            }
            let start = try fit(reference)
            let span = 1 - lower.reduce(0, +)
            var rows: [[Cell]] = [], styles: [[Cell]] = []
            for index in 0..<q {
                let vertex = (0..<q).map { j -> Double in
                    if options.piepel { return lower[j] + (index == j ? span : 0) }
                    return index == j ? 1 : 0
                }
                let direction = zip(vertex, reference).map(-)
                let range = try clip(reference: reference, direction: direction, lower: lower, upper: upper, constraints: constraints)
                let offsets: [Double]
                if abs(direction[index]) <= epsilon { offsets = [0] }
                else {
                    offsets = (0...100).map { range.lowerBound + (range.upperBound - range.lowerBound) * Double($0) / 100 }
                }
                let steps = Set(offsets + [0]).sorted()
                for step in steps {
                    try cancellation()
                    let point = zip(reference, direction).map { $0 + step * $1 }
                    let predicted = step == 0 ? start : try fit(point)
                    rows.append([.text(names[index]), .number(step * direction[index]), .number(predicted)])
                }
                let line = options.lineTypes.isEmpty ? 1 : options.lineTypes[options.lineTypes.count == 1 ? 0 : index]
                let color = options.colors.isEmpty ? nil : options.colors[options.colors.count == 1 ? 0 : index]
                styles.append([.text(names[index]), .number(Double(line)), color.map { .number(Double($0)) } ?? .missing,
                               options.axisMinimum[0].map(Cell.number) ?? .missing, options.axisMaximum[0].map(Cell.number) ?? .missing,
                               .number(total), .number(start)])
            }
            let method = options.piepel ? "Пипел" : "Кокс"
            var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: [model.model.response],
                                  parameters: [method], metrics: [])
            run.minitabCommandLines = command.components(separatedBy: .newlines)
            run.minitabSourceColumns = design.sources + [design.blocks, model.model.responseColumnID].compactMap { $0 }
            run.minitabTables = [
                .init(section: curveSection, title: options.chartTitle ?? "\(model.model.response) · \(method)",
                      headers: ["Компонент", "Изменение доли от опорной смеси", model.model.response], rows: rows),
                .init(section: graphSection, title: nil,
                      headers: ["Компонент", "Линия", "Цвет", "X min", "X max", "Количество", "Опорный отклик"], rows: styles),
                .init(section: graphSection, title: nil, headers: ["Y min", "Y max"],
                      rows: [[options.axisMinimum[1].map(Cell.number) ?? .missing, options.axisMaximum[1].map(Cell.number) ?? .missing]]),
                .init(section: nil, title: referenceTitle, headers: ["Компонент", "Доля"],
                      rows: zip(names, reference).map { [.text($0), .number($1)] })
            ]
            if !held.isEmpty {
                run.minitabTables?.append(.init(section: nil, title: "Фиксированные значения",
                    headers: ["Переменная", "Значение"],
                    rows: (factors + [model.amountID, design.blocks].compactMap { $0 }).compactMap { id in
                        held[id].map { [.text(byID[id]?.name ?? id), $0] }
                    }))
            }
            guard Plot(tables: run.minitabTables ?? []) != nil else { throw invalid }
            return run
        }
    }

    private static func clip(reference: [Double], direction: [Double], lower: [Double], upper: [Double],
                             constraints: [MixtureDesign.Constraint]) throws -> ClosedRange<Double> {
        var lo = -Double.infinity, hi = Double.infinity
        func restrict(_ value: Double, slope: Double, minimum: Double?, maximum: Double?) throws {
            guard value >= (minimum ?? -.infinity) - epsilon, value <= (maximum ?? .infinity) + epsilon else { throw invalid }
            guard abs(slope) > epsilon else { return }
            let a = ((minimum ?? -.infinity) - value) / slope
            let b = ((maximum ?? .infinity) - value) / slope
            lo = max(lo, min(a, b))
            hi = min(hi, max(a, b))
        }
        for i in reference.indices {
            try restrict(reference[i], slope: direction[i], minimum: lower[i], maximum: upper[i])
        }
        for bound in constraints {
            try restrict(LinearRegression.dot(reference, bound.coefficients),
                         slope: LinearRegression.dot(direction, bound.coefficients),
                         minimum: bound.lower, maximum: bound.upper)
        }
        if direction.allSatisfy({ abs($0) <= epsilon }) { return 0...0 }
        guard lo.isFinite, hi.isFinite, lo <= epsilon, hi >= -epsilon, lo <= hi + epsilon else { throw invalid }
        return min(lo, 0)...max(hi, 0)
    }

    private static func domain(_ values: [Double], from minimum: Double?, to maximum: Double?,
                               padding: Double) -> ClosedRange<Double>? {
        guard let low = values.min(), let high = values.max() else { return nil }
        let space = high == low ? max(abs(high) * padding, 0.01) : (high - low) * padding
        let a = minimum ?? low - space, b = maximum ?? high + space
        guard a.isFinite, b.isFinite, a < b else { return nil }
        return a...b
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
