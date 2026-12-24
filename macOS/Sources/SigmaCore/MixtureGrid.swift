import Foundation

public enum MixtureGrid {
    static let sampleSection = "MIXGRID · Точки плана"
    public static let dataSection = "MIXGRID · Точки"
    public static let boundarySection = "MIXGRID · Граница"
    public static let settingsSection = "MIXGRID · Настройки"

    public enum Kind: String, CaseIterable, Codable, Sendable {
        case contour = "MIXCONTOUR"
        case surface = "MIXSURFACE"
        case overlay = "MIXOVER"
        case simplex = "SIMPLEX"

        public var title: String {
            switch self {
            case .contour: "Контурный график смеси"
            case .surface: "Поверхность отклика смеси"
            case .overlay: "Наложенный контур смеси"
            case .simplex: "Диаграмма плана смеси"
            }
        }
    }

    enum Selection {
        case single([String])
        case matrix([String])
        case triplets
        case processPairs
    }

    struct Options {
        var selection: Selection?
        var designPoints = false
        var labelReplicates = false
        var labelID: String?
        var panel = false
        var allLevels = false
        var grid = [31, 31]
        var contourCount = 7
        var contourLevels: [Double]?
        var totals: [Double]?
        var lower: [Double]?
        var upper: [Double]?
        var constraints: [MixtureDesign.Constraint]?
        var pseudo = false
        var componentLevel = -1.0
        var componentHolds: [Double]?
        var componentMinima: [Double]?
        var processLevel = -1.0
        var processHolds: [Double]?
        var processMinima: [Double]?
        var processMaxima: [Double]?
        var amount: Double?
        var gridLines: Double?
        var wireframe = false
        var title: String?
    }

    public struct Point: Sendable {
        public let x: Double
        public let y: Double
        public let z: Double
        public let inside: Bool
        public var sample: DesignPoint? = nil
    }

    public struct DesignPoint: Sendable {
        public let type: Int?
        public let rows: [Int]
        public let label: String?
    }

    public struct Settings: Codable, Sendable {
        public let kind: Kind
        public let ternary: Bool
        public let names: [String]
        public let minima: [Double]
        public let maxima: [Double]
        public let response: String
        public let fixed: [String]
        public var levels: [Double]
        public var scale: [Double]? = nil
        public let gridLines: Double?
        public let wireframe: Bool
        public let pseudo: Bool
        public let title: String?
        let grid: [Int]

        fileprivate var rowLengths: [Int] {
            let rows = grid[1], columns = grid[0]
            guard ternary else { return Array(repeating: columns, count: rows) }
            if columns == rows { return (0..<rows).map { columns - $0 } }
            return Array(repeating: columns, count: rows - 1) + [1]
        }
    }

    public struct Plot: Sendable {
        public let settings: Settings
        public let points: [Point]
        public let boundary: [SIMD2<Double>]
        public let samples: [Point]
        public var zRange: ClosedRange<Double> {
            let values = points.map(\.z)
            return (values.min() ?? 0)...(values.max() ?? 0)
        }

        public var surfaceRange: ClosedRange<Double> {
            if let scale = settings.scale, scale.count == 2, scale[0] < scale[1] { return scale[0]...scale[1] }
            return zRange
        }

        public var triangles: [SIMD3<Int>] {
            guard settings.kind != .simplex else { return [] }
            let lengths = settings.rowLengths
            var faces: [SIMD3<Int>] = [], start = 0
            for row in 0..<(lengths.count - 1) {
                let current = lengths[row], next = lengths[row + 1]
                let after = start + current
                if next == 1 {
                    faces += (0..<(current - 1)).map { SIMD3(start + $0, start + $0 + 1, after) }
                } else {
                    for col in 0..<min(current - 1, next) {
                        faces.append(SIMD3(start + col, start + col + 1, after + col))
                        if col + 1 < next {
                            faces.append(SIMD3(start + col + 1, after + col + 1, after + col))
                        }
                    }
                }
                start = after
            }
            return faces
        }

        public func camera(rotatedBy rotation: SIMD3<Double>) -> ScatterPlot3D.Camera {
            ScatterPlot3D.Camera(settings: .init(), rotation: rotation)
        }

        public func project(x: Double, y: Double) -> SIMD2<Double> {
            if !settings.ternary { return SIMD2(x, y) }
            let z = max(0, 1 - x - y)
            return SIMD2(y + z / 2, z)
        }

        init(settings: Settings, points: [Point], boundary: [SIMD2<Double>], samples: [Point] = []) {
            self.settings = settings
            self.points = points
            self.boundary = boundary
            self.samples = samples
        }

        public func matchesOverlayGeometry(of other: Self) -> Bool {
            settings.kind == .overlay && other.settings.kind == .overlay
                && settings.ternary == other.settings.ternary && settings.names == other.settings.names
                && settings.minima == other.settings.minima && settings.maxima == other.settings.maxima
                && settings.fixed == other.settings.fixed && settings.grid == other.settings.grid
                && boundary == other.boundary && points.count == other.points.count
                && zip(points, other.points).allSatisfy { $0.x == $1.x && $0.y == $1.y && $0.inside == $1.inside }
        }

        public static func plots(in tables: [MinitabProjectTable]) -> [(index: Int, plot: Plot)] {
            guard tables.count >= 3 else { return [] }
            return tables.indices.dropLast(2).compactMap { i in
                guard tables[i].section == MixtureGrid.settingsSection,
                      tables[i+1].section == MixtureGrid.dataSection, tables[i+2].section == MixtureGrid.boundarySection,
                      tables[i].rows.count == 1, tables[i].rows[0].count == 1,
                      case .text(let json) = tables[i].rows[0][0], json.utf8.count <= 32_768,
                      let settings = try? JSONDecoder().decode(Settings.self, from: Data(json.utf8)),
                      settings.names.count == (settings.ternary ? 3 : 2),
                      settings.minima.count == settings.names.count, settings.maxima.count == settings.names.count,
                      zip(settings.minima, settings.maxima).allSatisfy({ $0.isFinite && $1.isFinite && $0 < $1 && ($1 - $0).isFinite }),
                      settings.fixed.count <= 29,
                      settings.scale.map({ $0.count == 2 && $0.allSatisfy(\.isFinite)
                          && $0[0] < $0[1] && ($0[1] - $0[0]).isFinite }) ?? true,
                      settings.gridLines.map({ $0.isFinite && $0 > 0 && $0 < 1 }) ?? true,
                      tables[i+2].rows.count <= 64 else { return nil }
                let simplex = settings.kind == .simplex
                if simplex {
                    guard settings.ternary, settings.levels.isEmpty, settings.grid.isEmpty,
                          tables[i+1].rows.count <= SimplexDesignPlot.maximumPlotPoints else { return nil }
                } else {
                    guard settings.grid.count == 2, settings.grid.allSatisfy({ (2...101).contains($0) }),
                          validLevels(settings.levels), settings.kind != .overlay || settings.levels.count == 2,
                          tables[i+1].rows.count == settings.rowLengths.reduce(0, +) else { return nil }
                }
                func decode(_ row: [Cell], simplex: Bool) -> Point? {
                    guard row.count == (simplex ? 6 : 4), let x = row[0].number, let y = row[1].number,
                          (0...1).contains(x), (0...1).contains(y),
                          !settings.ternary || x + y <= 1 + MixturePlotRegion.tolerance,
                          let flag = row[3].number, flag == 0 || flag == 1 else { return nil }
                    if simplex {
                        let raw = row[4].text
                        guard !raw.isEmpty, raw.utf8.count <= WorkbookReading.maxFile else { return nil }
                        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
                        let indices = parts.compactMap { Int($0) }
                        guard indices.count == parts.count, indices.allSatisfy({ $0 > 0 }) else { return nil }
                        if let type = row[2].number, Int(exactly: type) == nil { return nil }
                        let label = row[5] == .missing ? nil : row[5].text
                        return Point(x: x, y: y, z: 0, inside: flag == 1,
                                     sample: DesignPoint(type: row[2].number.flatMap(Int.init(exactly:)), rows: indices, label: label))
                    }
                    guard let z = row[2].number, z.isFinite else { return nil }
                    return Point(x: x, y: y, z: z, inside: flag == 1)
                }
                let points = tables[i+1].rows.compactMap { decode($0, simplex: simplex) }
                var samples: [Point] = []
                if i+3 < tables.count, tables[i+3].section == MixtureGrid.sampleSection {
                    let rows = tables[i+3].rows
                    guard settings.kind == .contour, settings.ternary, !rows.isEmpty,
                          rows.count <= SimplexDesignPlot.maximumPlotPoints else { return nil }
                    samples = rows.compactMap { decode($0, simplex: true) }
                    guard samples.count == rows.count else { return nil }
                }
                let border = tables[i+2].rows.compactMap { row -> SIMD2<Double>? in
                    guard row.count == 2, let x = row[0].number, let y = row[1].number,
                          (-1e-8...1.00000001).contains(x), (-1e-8...1.00000001).contains(y) else { return nil }
                    return SIMD2(x, y)
                }
                guard points.count == tables[i+1].rows.count, border.count == tables[i+2].rows.count else { return nil }
                return (i, Plot(settings: settings, points: points, boundary: border, samples: samples))
            }
        }

        func tables() throws -> [MinitabProjectTable] {
            let json = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
            let simplex = settings.kind == .simplex
            let headers = simplex ? ["X", "Y", "Тип точки", "В области", "Строки", "Подпись"] : ["X", "Y", "Отклик", "В области"]
            func encode(_ p: Point) -> [Cell] {
                let flag = Cell.number(p.inside ? 1 : 0)
                if let sample = p.sample {
                    return [.number(p.x), .number(p.y), sample.type.map { .number(Double($0)) } ?? .missing, flag,
                            .text(sample.rows.map(String.init).joined(separator: ",")), sample.label.map(Cell.text) ?? .missing]
                }
                return [.number(p.x), .number(p.y), .number(p.z), flag]
            }
            var tables: [MinitabProjectTable] = [
                .init(section: MixtureGrid.settingsSection, title: settings.title, headers: ["Параметры"], rows: [[.text(json)]]),
                .init(section: MixtureGrid.dataSection, title: settings.response, headers: headers, rows: points.map(encode)),
                .init(section: MixtureGrid.boundarySection, title: settings.response, headers: ["X", "Y"],
                      rows: boundary.map { [.number($0.x), .number($0.y)] })
            ]
            if !samples.isEmpty {
                tables.append(.init(section: MixtureGrid.sampleSection, title: settings.response,
                                    headers: ["X", "Y", "Тип точки", "В области", "Строки", "Подпись"],
                                    rows: samples.map(encode)))
            }
            return tables
        }
    }

    private static let invalid = SigmaError.invalid("Проверьте оси, пределы и фиксированные значения графика смеси.")
    private static let tolerance = MixturePlotRegion.tolerance

    static func reports(model: MixtureRegression.SavedModel, in sheet: Worksheet, kind: Kind, options: Options,
                        command: String, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let plots = try meshes(model: model, in: sheet, kind: kind, options: options, cancellation: cancellation)
        let extremes = plots.map(\.zRange)
        guard let low = extremes.map(\.lowerBound).min(), let high = extremes.map(\.upperBound).max()
        else { throw invalid }
        let range = high > low ? high - low : max(abs(low) / 10, 1)
        guard range.isFinite else { throw invalid }
        let levels = options.contourLevels ?? (1...options.contourCount).map { index in
            low + range * Double(index) / Double(options.contourCount + 1)
        }
        guard validLevels(levels) else { throw invalid }
        let resolved = plots.map { plot -> Plot in
            var settings = plot.settings
            settings.levels = levels
            settings.scale = high > low ? [low, high] : [low - range / 2, low + range / 2]
            return Plot(settings: settings, points: plot.points, boundary: plot.boundary, samples: plot.samples)
        }
        let groups = options.panel ? [resolved] : resolved.map { [$0] }
        return try groups.map { group in
            var run = try report(plots: group, models: [model], in: sheet, title: kind.title, command: command)
            if let id = options.labelID, run.minitabSourceColumns?.contains(id) == false { run.minitabSourceColumns?.append(id) }
            return run
        }
    }

    static func overlay(models: [MixtureRegression.SavedModel], in sheet: Worksheet, options: Options,
                        limits: [Double], command: String, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        guard let first = models.first, models.count <= 10, limits.count == 2 * models.count else { throw invalid }
        guard models.allSatisfy({ $0.design.sources == first.design.sources && $0.design.coding == first.design.coding
            && $0.design.lower == first.design.lower && $0.design.blocks == first.design.blocks }) else {
            throw SigmaError.invalid("Выберите отклики, рассчитанные для одного плана смеси.")
        }
        var selections = options
        if selections.selection == nil {
            if first.componentIDs.count >= 3 {
                selections.selection = .single(Array(first.componentIDs.prefix(3)))
            } else {
                let columns = sheet.columns.filter { $0.kind == .numeric && first.processIDs.contains($0.id) }
                selections.selection = .single(Array(columns.prefix(2).map(\.id)))
            }
        }
        var grouped: [[Plot]] = []
        for (i, model) in models.enumerated() {
            let levels = Array(limits[(2 * i)...(2 * i + 1)])
            guard validLevels(levels) else { throw invalid }
            let plots = try meshes(model: model, in: sheet, kind: .overlay, options: selections, cancellation: cancellation)
            if grouped.isEmpty { grouped = Array(repeating: [], count: plots.count) }
            guard grouped.count == plots.count else { throw invalid }
            for (index, plot) in plots.enumerated() {
                var settings = plot.settings
                settings.levels = levels
                grouped[index].append(Plot(settings: settings, points: plot.points, boundary: plot.boundary))
            }
        }
        return try grouped.map { group in
            try report(plots: group, models: models, in: sheet, title: Kind.overlay.title, command: command)
        }
    }

    private static func report(plots: [Plot], models: [MixtureRegression.SavedModel], in sheet: Worksheet,
                               title: String, command: String) throws -> AnalysisRun {
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: models.map(\.model.response), metrics: [])
        run.minitabCommandLines = command.components(separatedBy: .newlines)
        if let design = models.first?.design {
            run.minitabSourceColumns = design.sources + [design.blocks].compactMap { $0 } + models.compactMap(\.model.responseColumnID)
        }
        run.minitabTables = try plots.flatMap { try $0.tables() }
        return run
    }

    private static func meshes(model: MixtureRegression.SavedModel, in sheet: Worksheet, kind: Kind, options: Options,
                               cancellation: () throws -> Void) throws -> [Plot] {
        let componentIDs = model.componentIDs, processIDs = model.processIDs
        let byID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let numericProcesses = processIDs.filter { byID[$0]?.kind == .numeric }
        let q = componentIDs.count
        guard (2...20).contains(q), model.design.coding.count == processIDs.count + (model.amountID == nil ? 0 : 1),
              options.grid.count == 2, options.grid.allSatisfy({ (2...101).contains($0) }),
              (2...15).contains(options.contourCount), options.contourLevels.map(validLevels) ?? true,
              options.gridLines.map({ $0.isFinite && $0 > 0 && $0 < 1 }) ?? true,
              options.componentMinima.map({ $0.count == q }) ?? true,
              options.processMinima.map({ $0.count == processIDs.count }) ?? true,
              options.processMaxima.map({ $0.count == processIDs.count }) ?? true,
              (componentIDs + processIDs).allSatisfy({ byID[$0]?.values.count == sheet.rowCount }) else { throw invalid }
        let selection = options.selection ?? (q >= 3 ? .single(Array(componentIDs.prefix(3))) : .processPairs)
        let axes: [[String]]
        switch selection {
        case .single(let ids): axes = [ids]
        case .matrix(let ids):
            guard ids.count == 4, Set(ids).count == 4, ids.allSatisfy(componentIDs.contains) else { throw invalid }
            axes = choose(ids, count: 3)
        case .triplets:
            guard (3...5).contains(q) else { throw invalid }
            axes = choose(componentIDs, count: 3)
        case .processPairs: axes = choose(numericProcesses, count: 2)
        }
        guard !axes.isEmpty, axes.allSatisfy({ ids in
            Set(ids).count == ids.count && ((ids.count == 3 && ids.allSatisfy(componentIDs.contains)) ||
                                          (ids.count == 2 && ids.allSatisfy(numericProcesses.contains)))
        }) else { throw invalid }
        let layout = sheet.mixturePlan.flatMap { Set($0.components) == Set(componentIDs) ? $0 : nil }
        let amountLevels = model.amountID == nil ? [] : model.design.coding.last?.levels.compactMap(\.number) ?? []
        let totals = options.totals ?? [options.amount ?? amountLevels.first ?? layout?.total.first ?? 1]
        guard (1...5).contains(totals.count), Set(totals).count == totals.count,
              totals.allSatisfy({ $0.isFinite && $0 > 0 }), options.amount == nil || model.amountID != nil,
              model.amountID != nil || totals.count == 1 else { throw invalid }
        let process = options.processHolds ?? Array(repeating: options.processLevel, count: processIDs.count)
        guard process.count == processIDs.count, process.allSatisfy({ (-1...1).contains($0) }) else { throw invalid }
        var plots: [Plot] = []
        for total in totals {
            try cancellation()
            let amount = options.amount ?? total
            guard model.amountID == nil || abs(total - amount) <= tolerance * max(1, total) else { throw invalid }
            let initial = try model.plotHolds(levels: process, amount: amount, error: invalid)
            let region = try MixturePlotRegion(model: model, layout: layout, total: total, lower: options.lower,
                                              upper: options.upper, constraints: options.constraints, error: invalid)
            for ids in axes {
                let contexts = try holds(model: model, initial: initial, axes: ids, allLevels: options.allLevels)
                guard plots.count + contexts.count <= 160 else { throw Statistics.rangeError }
                for held in contexts {
                    try cancellation()
                    plots.append(try make(kind: kind, model: model, axes: ids, held: held, total: total,
                                          region: region, byID: byID, options: options, cancellation: cancellation))
                }
            }
        }
        return plots
    }

    static func choose(_ ids: [String], count: Int) -> [[String]] {
        if count == 0 { return [[]] }
        guard ids.count >= count else { return [] }
        return (0...(ids.count - count)).flatMap { i in
            choose(Array(ids.dropFirst(i + 1)), count: count - 1).map { [ids[i]] + $0 }
        }
    }

    private static func holds(model: MixtureRegression.SavedModel, initial: [String: Cell], axes: [String],
                              allLevels: Bool) throws -> [[String: Cell]] {
        guard allLevels else { return [initial] }
        var holds = [initial]
        for (index, id) in model.processIDs.enumerated() where !axes.contains(id) {
            let levels = model.design.coding[index].levels
            guard !levels.isEmpty, levels.count <= 160 / holds.count else { throw Statistics.rangeError }
            holds = holds.flatMap { base in
                levels.map { value in
                    var copy = base
                    copy[id] = value
                    return copy
                }
            }
        }
        return holds
    }

    private static func make(kind: Kind, model: MixtureRegression.SavedModel, axes: [String], held: [String: Cell],
                             total: Double, region: MixturePlotRegion, byID: [String: Column], options: Options,
                             cancellation: () throws -> Void) throws -> Plot {
        let ternary = axes.count == 3
        let componentIDs = model.componentIDs
        let moving = axes.compactMap { componentIDs.firstIndex(of: $0) }
        let fixedIndices = componentIDs.indices.filter { !moving.contains($0) }
        let span = 1 - region.lower.reduce(0, +)
        let names = axes.map { byID[$0]?.name ?? $0 }
        let evaluate = try model.plotEvaluator(total: total, held: held, extrapolating: true)
        var fixed: [Double]
        if let holds = options.componentHolds {
            guard holds.count == fixedIndices.count || holds.count == componentIDs.count else { throw invalid }
            fixed = [Double](repeating: 0, count: componentIDs.count)
            let indices = holds.count == componentIDs.count ? Array(componentIDs.indices) : fixedIndices
            for (index, value) in zip(indices, holds) {
                let fraction = options.pseudo ? region.lower[index] + span * value : value
                guard (region.lower[index] - tolerance...region.upper[index] + tolerance).contains(fraction) else { throw invalid }
                fixed[index] = fraction
            }
        } else if ternary {
            let fraction = (options.componentLevel + 1) / 2
            fixed = zip(region.lower, region.upper).map { $0 + ($1 - $0) * fraction }
        } else {
            fixed = try MixtureDesign.centroidOfVertices(lower: region.lower, upper: region.upper,
                                                         constraints: region.constraints, cancellation: cancellation)
        }
        guard (-1...1).contains(options.componentLevel),
              fixedIndices.allSatisfy({ (region.lower[$0] - tolerance...region.upper[$0] + tolerance).contains(fixed[$0]) })
        else { throw invalid }
        let fixedSum = fixedIndices.reduce(0) { $0 + fixed[$1] }
        let minima: [Double], maxima: [Double], corner: [Double], free: Double
        if ternary {
            if let minima = options.componentMinima {
                corner = moving.map { index in options.pseudo ? region.lower[index] + span * minima[index] : minima[index] }
            } else {
                corner = moving.map { region.lower[$0] }
            }
            free = 1 - fixedSum - corner.reduce(0, +)
            guard free > tolerance, corner.allSatisfy({ (0...1).contains($0) }) else { throw invalid }
            minima = moving.enumerated().map { i, index in options.pseudo ? (corner[i] - region.lower[index]) / span : corner[i] }
            maxima = minima.map { $0 + (options.pseudo ? free / span : free) }
        } else {
            guard abs(fixedSum - 1) <= tolerance else { throw invalid }
            let indices = axes.compactMap { model.processIDs.firstIndex(of: $0) }
            minima = try indices.map { i in
                guard let value = options.processMinima?[i] ?? model.design.coding[i].levels.first?.number else { throw invalid }
                return value
            }
            maxima = try indices.map { i in
                guard let value = options.processMaxima?[i] ?? model.design.coding[i].levels.last?.number else { throw invalid }
                return value
            }
            corner = []
            free = 0
        }
        guard zip(minima, maxima).allSatisfy({ $0.isFinite && $1.isFinite && $0 < $1 && ($1 - $0).isFinite }) else { throw invalid }
        func mix(_ x: Double, _ y: Double) -> [Double] {
            guard ternary else { return fixed }
            var values = fixed
            values[moving[0]] = corner[0] + free * x
            values[moving[1]] = corner[1] + free * y
            values[moving[2]] = corner[2] + free * max(0, 1 - x - y)
            return values
        }
        let halfSpaces = region.halfSpaces
        var fixedLabels = fixedIndices.map { index in
            "\(byID[componentIDs[index]]?.name ?? componentIDs[index]) = \(Cell.number(fixed[index]).text)"
        }
        fixedLabels += (model.processIDs + [model.amountID, model.design.blocks].compactMap { $0 }).compactMap { id in
            guard !axes.contains(id), let value = held[id] else { return nil }
            return "\(byID[id]?.name ?? id) = \(value.text)"
        }
        let settings = Settings(kind: kind, ternary: ternary, names: names, minima: minima, maxima: maxima,
                                response: model.model.response, fixed: fixedLabels, levels: [],
                                gridLines: options.gridLines, wireframe: options.wireframe, pseudo: options.pseudo,
                                title: options.title, grid: options.grid)
        var points: [Point] = []
        let lengths = settings.rowLengths
        for (row, count) in lengths.enumerated() {
            try cancellation()
            let v = Double(row) / Double(lengths.count - 1)
            for col in 0..<count {
                let u = count == 1 ? 0 : Double(col) / Double(count - 1)
                let x = ternary ? v : u, y = ternary ? (1 - v) * u : v
                let proportions = mix(x, y)
                let moving: [String: Cell]
                if ternary { moving = [:] }
                else {
                    let xValue = minima[0] + (maxima[0] - minima[0]) * x
                    let yValue = minima[1] + (maxima[1] - minima[1]) * y
                    moving = [axes[0]: .number(xValue), axes[1]: .number(yValue)]
                }
                let value = try evaluate(proportions, moving)
                let inside = halfSpaces.allSatisfy { LinearRegression.dot($0.coefficients, proportions) <= $0.upper + tolerance }
                points.append(Point(x: x, y: y, z: value, inside: inside))
            }
        }
        var boundary: [SIMD2<Double>] = ternary ? [.zero, SIMD2(1, 0), SIMD2(0, 1)]
            : [.zero, SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        for plane in halfSpaces {
            boundary = clip(boundary) { pt in LinearRegression.dot(plane.coefficients, mix(pt.x, pt.y)) - plane.upper }
        }
        var samples: [Point] = []
        if options.designPoints {
            let columns = try componentIDs.map { id -> Column in
                guard let column = byID[id] else { throw invalid }
                return column
            }
            let labels = options.labelID.flatMap { byID[$0] }
            guard ternary, let first = columns.first, options.labelID == nil || labels?.values.count == first.values.count,
                  model.processIDs.allSatisfy({ byID[$0]?.values.count == first.values.count }),
                  model.amountID.map({ byID[$0]?.values.count == first.values.count }) ?? true else { throw invalid }
            let conditions = model.processIDs + [model.amountID].compactMap { $0 }
            var groups: [SIMD2<Int>: Int] = [:]
            var coordinates: [SIMD2<Double>] = []
            var rows: [[Int]] = []
            for row in first.values.indices {
                if row % 256 == 0 { try cancellation() }
                guard conditions.allSatisfy({ id in
                    guard let actual = byID[id]?.values[row], let expected = held[id] else { return false }
                    if let a = actual.number, let b = expected.number { return abs(a-b) <= tolerance * max(1, abs(b)) }
                    return actual == expected
                }) else { continue }
                var blend = columns.compactMap { $0.values[row].number }
                guard blend.count == columns.count else { continue }
                if model.design.input == .amount {
                    let sum = blend.reduce(0, +)
                    guard sum > 0 else { continue }
                    blend = blend.map { $0 / sum }
                } else if model.design.input == .pseudo {
                    let lower = model.design.lowerAmounts?.map { $0 / total } ?? model.design.lower
                    let scale = 1 - lower.reduce(0, +)
                    blend = zip(blend, lower).map { $0 * scale + $1 }
                }
                guard fixedIndices.allSatisfy({ abs(blend[$0] - fixed[$0]) <= tolerance }),
                      halfSpaces.allSatisfy({ LinearRegression.dot($0.coefficients, blend) <= $0.upper + tolerance }) else { continue }
                let x = (blend[moving[0]] - corner[0]) / free
                let y = (blend[moving[1]] - corner[1]) / free
                guard x >= -tolerance, y >= -tolerance, x + y <= 1 + tolerance else { continue }
                let key = SIMD2(Int((x / tolerance).rounded()), Int((y / tolerance).rounded()))
                if let index = groups[key] {
                    rows[index].append(row + 1)
                } else {
                    guard rows.count < SimplexDesignPlot.maximumPlotPoints else { throw Statistics.rangeError }
                    groups[key] = rows.count
                    coordinates.append(SIMD2(max(0, min(1, x)), max(0, min(1 - max(0, x), y))))
                    rows.append([row + 1])
                }
            }
            samples = zip(coordinates, rows).map { point, indices in
                let label = options.labelReplicates ? (indices.count > 1 ? String(indices.count) : "")
                    : indices.compactMap { index -> String? in
                        guard let cell = labels?.values[index - 1], cell != .missing else { return nil }
                        return cell.text
                    }.joined(separator: ", ")
                return Point(x: point.x, y: point.y, z: 0, inside: true,
                             sample: DesignPoint(type: nil, rows: indices, label: label.isEmpty ? nil : label))
            }
        }
        return Plot(settings: settings, points: points, boundary: boundary, samples: samples)
    }

    static func clip(_ polygon: [SIMD2<Double>], distance: (SIMD2<Double>) -> Double) -> [SIMD2<Double>] {
        guard var previous = polygon.last else { return [] }
        var result: [SIMD2<Double>] = []
        func coincides(_ a: SIMD2<Double>?, _ b: SIMD2<Double>) -> Bool {
            guard let a else { return false }
            return abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance
        }
        var a = distance(previous)
        for point in polygon {
            let b = distance(point)
            if (a <= tolerance) != (b <= tolerance) {
                let t = min(1, max(0, a / (a - b)))
                let crossing = previous + (point - previous) * t
                if !coincides(result.last, crossing) { result.append(crossing) }
            }
            if b <= tolerance, !coincides(result.last, point) { result.append(point) }
            previous = point
            a = b
        }
        if result.count > 1, coincides(result.first, result[result.count - 1]) { result.removeLast() }
        return result
    }

    private static func validLevels(_ levels: [Double]) -> Bool {
        (2...15).contains(levels.count) && levels.allSatisfy(\.isFinite) && zip(levels, levels.dropFirst()).allSatisfy(<)
    }
}
