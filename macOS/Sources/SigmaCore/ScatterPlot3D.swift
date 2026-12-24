import Foundation
import simd

public struct ScatterPlot3D: Sendable {
    public static let title = "Трёхмерная диаграмма рассеяния"
    public static let surfaceTitle = "Трёхмерная поверхность"
    private static let meshSection = "SURFACEPLOT · Сетка"

    public struct Axis: Codable, Sendable {
        public var label = ""
        public var minimum: Double?
        public var maximum: Double?
        public var ticks: [Double]?
        var tickCount: Int?
        public var references: [Double] = []
        public var grid = true

        var valid: Bool {
            guard let minimum, let maximum, minimum.isFinite, maximum.isFinite,
                  maximum > minimum, (maximum - minimum).isFinite else { return false }
            return (tickCount.map { (2...100).contains($0) } ?? true) && references.count <= 1024 && references.allSatisfy(\.isFinite) &&
                (ticks.map { !$0.isEmpty && $0.count <= 1024 && $0.allSatisfy(\.isFinite) } ?? true)
        }

        public func position(_ value: Double) -> Double {
            guard let minimum, let maximum else { return .nan }
            return (value - minimum) / (maximum - minimum)
        }

        public var displayedTicks: [Double] {
            guard let minimum, let maximum else { return [] }
            if let ticks { return ticks.filter { (minimum...maximum).contains($0) } }
            let divisions = (tickCount ?? 5) - 1
            var result = [minimum]
            for index in 1..<divisions {
                let tick = minimum + (maximum - minimum) * (Double(index) / Double(divisions))
                if tick > result.last!, tick < maximum { result.append(tick) }
            }
            result.append(maximum)
            return result
        }
    }

    public struct SurfaceStyle: Codable, Sendable {
        public struct Light: Codable, Sendable {
            public let position: SIMD3<Double>
            public var color: Int?
            public var visible = true
        }

        public var wireframe = false
        public var color: Int?
        public var edgeColor: Int?
        public var edgeWidth = 1.0
        public var brightness = 70
        public var lights: [Int: Light] = [:]

        var valid: Bool {
            (0...100).contains(brightness) && edgeWidth.isFinite && edgeWidth > 0 &&
                (color.map(BubblePlot.validColor) ?? true) && (edgeColor.map(BubblePlot.validColor) ?? true) &&
                lights.allSatisfy { key, light in
                    (1...3).contains(key) && (light.color.map(BubblePlot.validColor) ?? true) &&
                        [light.position.x, light.position.y, light.position.z].allSatisfy { abs($0) <= 1e100 }
                }
        }
    }

    public struct Settings: Codable, Sendable {
        public var axes = Array(repeating: Axis(), count: 3)
        public var symbols = true
        public var projects = false
        public var direction = 3
        var bases: [Double] = []
        public var legend = true
        public var box = 1
        public var aspect: SIMD3<Double>? = SIMD3(3, 3, 2)
        public var field = SIMD2<Double>(3.75, 3.75)
        public var position = SIMD3<Double>(1.5, -3.5, 1)
        public var up = SIMD3<Double>(0, 0, 1)
        public var jitter = SIMD3<Double>.zero
        public var jitterSeed: UInt64 = 1
        public var dataRegion: SIMD4<Double>?
        public var color: Int?
        public var symbol: Int?
        public var groupColors: [Int]?
        public var groupSymbols: [Int]?
        public var symbolSize: Double?
        public var projectionColor: Int?
        public var projectionWidth: Double?
        public var projectionType: Int?
        var omitMissing = false
        public var title: String?
        public var subtitle: String?
        public var footnote: String?
        var windowTitle: String?
        var surfacePlot: Bool?
        public var surfaceStyle: SurfaceStyle?
        public var modelPanel: Bool?

        var command: String { surfacePlot == true ? "SURFACEPLOT" : "PLTX" }
        var settingsSection: String { command + " · Настройки" }
        var pointsSection: String { command + " · Наблюдения" }

        var valid: Bool {
            guard axes.count == 3, axes.allSatisfy(\.valid), symbols || projects || surfaceStyle != nil,
                  surfaceStyle.map(\.valid) ?? true, surfaceStyle == nil || surfacePlot == true,
                  (1...3).contains(direction), (0...2).contains(box),
                  [field.x, field.y].allSatisfy({ (0.01...1000).contains($0) }),
                  [position.x, position.y, position.z, up.x, up.y, up.z].allSatisfy({ abs($0) <= 1e100 }),
                  simd_length_squared(simd_cross(position, up)) > 0,
                  [jitter.x, jitter.y, jitter.z].allSatisfy({ (0...1).contains($0) }),
                  color.map(BubblePlot.validColor) ?? true, projectionColor.map(BubblePlot.validColor) ?? true,
                  symbol.map({ (0...40).contains($0) }) ?? true,
                  groupColors.map({ !$0.isEmpty && $0.count <= 4096 && $0.allSatisfy(BubblePlot.validColor) }) ?? true,
                  groupSymbols.map({ !$0.isEmpty && $0.count <= 4096 && $0.allSatisfy { (0...40).contains($0) } }) ?? true,
                  symbolSize.map({ (0.01...100).contains($0) }) ?? true,
                  projectionWidth.map({ (0.01...100).contains($0) }) ?? true,
                  bases.count <= WorkbookReading.maxCells, bases.allSatisfy(\.isFinite) else { return false }
            if let dataRegion {
                guard [dataRegion.x, dataRegion.y, dataRegion.z, dataRegion.w].allSatisfy({ (0...1).contains($0) }),
                      dataRegion.x < dataRegion.y, dataRegion.z < dataRegion.w else { return false }
            }
            return aspect.map { [$0.x, $0.y, $0.z].allSatisfy { (1e-12...1e100).contains($0) } } ?? true
        }
    }

    public struct Point: Sendable {
        public let row: Int
        public let values: SIMD3<Double>
        public let group: [Cell]
        public let base: Double?
    }

    private struct Metadata: Codable, Sendable {
        let settings: Settings
        let groups: [String]
        let meshRegular: Bool?
    }

    public let settings: Settings
    public let groups: [String]
    public let points: [Point]
    public let mesh: FittedGraphMesh?
    public var tableCount: Int { mesh == nil || settings.modelPanel != nil ? 2 : 3 }
    public var plotTitle: String { settings.surfacePlot == true ? Self.surfaceTitle : Self.title }

    public var heading: String {
        settings.title ?? "\(settings.axes[2].label) · \(settings.axes[1].label) · \(settings.axes[0].label)"
    }

    private init(settings: Settings, groups: [String], points: [Point], mesh: FittedGraphMesh?) {
        self.settings = settings
        self.groups = groups
        self.points = points
        self.mesh = mesh
    }

    public static func plots(in tables: [MinitabProjectTable]) -> [(index: Int, plot: ScatterPlot3D)] {
        tables.indices.dropLast().compactMap { index in
            let grid = tables.indices.contains(index + 2) ? tables[index + 2] : nil
            return ScatterPlot3D(metadata: tables[index], observations: tables[index + 1], grid: grid).map { (index, $0) }
        }
    }

    private init?(metadata: MinitabProjectTable, observations: MinitabProjectTable, grid: MinitabProjectTable?) {
        guard ["PLTX · Настройки", "SURFACEPLOT · Настройки"].contains(metadata.section),
              metadata.rows.count == 1, metadata.rows[0].count == 1, case .text(let json) = metadata.rows[0][0],
              json.utf8.count <= 64 * 1024, let meta = try? JSONDecoder().decode(Metadata.self, from: Data(json.utf8)),
              metadata.section == meta.settings.settingsSection,
              meta.settings.bases.isEmpty, meta.settings.valid, meta.groups.count <= 3 else { return nil }
        if meta.settings.modelPanel != nil {
            guard meta.settings.surfaceStyle != nil, !meta.settings.symbols, !meta.settings.projects, meta.groups.isEmpty,
                  let isRegular = meta.meshRegular, observations.section == Self.meshSection,
                  let fitted = FittedGraphMesh(table: observations, isRegular: isRegular) else { return nil }
            self.init(settings: meta.settings, groups: [], points: [], mesh: fitted)
            return
        }
        guard observations.section == meta.settings.pointsSection else { return nil }
        let mesh: FittedGraphMesh?
        if let isRegular = meta.meshRegular {
            guard meta.settings.surfaceStyle != nil, let grid, grid.section == Self.meshSection,
                  let fitted = FittedGraphMesh(table: grid, isRegular: isRegular) else { return nil }
            mesh = fitted
        } else {
            guard meta.settings.surfaceStyle == nil else { return nil }
            mesh = nil
        }
        let width = 4 + meta.groups.count + (meta.settings.projects ? 1 : 0)
        guard observations.headers.count == width, !observations.rows.isEmpty,
              observations.rows.count <= WorkbookReading.maxCells / width else { return nil }
        let points = observations.rows.compactMap { row -> Point? in
            guard row.count == width, let ordinal = row[0].number.flatMap(Int.init(exactly:)),
                  (1...WorkbookReading.maxCells).contains(ordinal),
                  let x = row[1].number, let y = row[2].number, let z = row[3].number,
                  x.isFinite, y.isFinite, z.isFinite else { return nil }
            let base = meta.settings.projects ? row.last?.number : nil
            guard !meta.settings.projects || base?.isFinite == true else { return nil }
            let group = Array(row[4..<(4 + meta.groups.count)])
            guard group.allSatisfy({ $0.number?.isFinite ?? true }) else { return nil }
            return Point(row: ordinal, values: SIMD3(x, y, z), group: group, base: base)
        }
        guard points.count == observations.rows.count else { return nil }
        let groupCount = Set(points.map(\.group)).count
        guard meta.settings.groupColors.map({ $0.count == groupCount }) ?? true,
              meta.settings.groupSymbols.map({ $0.count == groupCount }) ?? true else { return nil }
        self.init(settings: meta.settings, groups: meta.groups, points: points, mesh: mesh)
    }

    static func make(columns: [Column], groups: [Column], selection: Set<Int>?, settings requested: Settings,
                     fit: ContourPlot.Settings? = nil, resolution: [Int?] = [nil, nil],
                     cancellation: () throws -> Void) throws -> ScatterPlot3D {
        let invalid = SigmaError.invalid("Проверьте оси, отображение и параметры \(requested.command).")
        let ids = (columns + groups).map(\.id)
        guard columns.count == 3, Set(ids).count == ids.count, groups.count <= 3,
              columns.allSatisfy({ $0.kind == .numeric }),
              requested.axes.count == 3,
              requested.bases.count <= 1 || requested.bases.count == columns.map(\.dataRowCount).max() else { throw invalid }
        let count = columns.map(\.dataRowCount).max() ?? 0
        var settings = requested
        let data = columns.map(\.values)
        let groupValues = groups.map(\.values)
        var samples: [Point] = []
        let width = 4 + groups.count + (settings.projects ? 1 : 0)
        for row in 0..<count {
            if row.isMultiple(of: 1024) { try cancellation() }
            guard selection?.contains(row + 1) ?? true,
                  let x = data[0].indices.contains(row) ? data[0][row].number : nil,
                  let y = data[1].indices.contains(row) ? data[1][row].number : nil,
                  let z = data[2].indices.contains(row) ? data[2][row].number : nil,
                  x.isFinite, y.isFinite, z.isFinite,
                  x != WorkbookReading.minitabMissingNumber, y != WorkbookReading.minitabMissingNumber,
                  z != WorkbookReading.minitabMissingNumber else { continue }
            let levels = groupValues.map { $0.indices.contains(row) ? $0[row] : .missing }
            if settings.omitMissing && levels.contains(.missing) { continue }
            guard samples.count < WorkbookReading.maxCells / width else { throw Statistics.rangeError }
            samples.append(Point(row: row + 1, values: SIMD3(x, y, z), group: levels, base: nil))
        }
        guard !samples.isEmpty else { throw SigmaError.invalid("Для \(requested.command) нужны числовые X, Y и Z.") }
        let groupCount = Set(samples.map(\.group)).count
        guard settings.groupColors.map({ $0.count == groupCount }) ?? true,
              settings.groupSymbols.map({ $0.count == groupCount }) ?? true else { throw invalid }
        let mesh: FittedGraphMesh?
        if let fit {
            let input = samples.map { ContourPlot.Sample(row: $0.row, x: $0.values.x, y: $0.values.y, z: $0.values.z) }
            mesh = try ContourPlot.fit(samples: input, settings: fit, resolution: resolution, cancellation: cancellation)
        } else { mesh = nil }
        for index in 0..<3 {
            if settings.axes[index].label.isEmpty { settings.axes[index].label = columns[index].name }
            var low = samples[0].values[index], high = low
            for sample in samples {
                low = min(low, sample.values[index])
                high = max(high, sample.values[index])
            }
            let axis = settings.axes[index]
            if low < high, axis.minimum == nil, axis.maximum == nil, axis.ticks == nil, axis.tickCount == nil,
               let scale = GScale.compute(minimum: low, maximum: high, options: .init(nMinimum: 3, nMaximum: 4)) {
                settings.axes[index].minimum = scale.sMinimum
                settings.axes[index].maximum = scale.sMaximum
                settings.axes[index].ticks = Self.niceTicks(low: scale.sMinimum, high: scale.sMaximum)
                continue
            }
            let pad = low == high ? max(0.5, abs(low) * 0.05) : (high - low) * 0.07
            settings.axes[index].minimum = settings.axes[index].minimum ?? (low - pad)
            settings.axes[index].maximum = settings.axes[index].maximum ?? (high + pad)
            if settings.axes[index].ticks == nil, settings.axes[index].tickCount == nil, low < high {
                settings.axes[index].ticks = Self.niceTicks(low: low, high: high)
            }
        }
        guard settings.valid else { throw invalid }
        if settings.projects {
            let minimum = settings.axes[settings.direction - 1].minimum
            let bases = settings.bases
            samples = samples.map {
                let base = bases.count > 1 ? bases[$0.row - 1] : bases.first ?? minimum
                return Point(row: $0.row, values: $0.values, group: $0.group, base: base)
            }
        }
        settings.bases = []
        return ScatterPlot3D(settings: settings, groups: groups.map(\.name), points: samples, mesh: mesh)
    }

    static func fitted(response: String, x: Column, y: Column, mesh: FittedGraphMesh, probability: Bool,
                       settings requested: Settings) throws -> ScatterPlot3D {
        var settings = requested
        let values = mesh.values.flatMap { $0 }
        let low = probability ? 0 : values.min()!
        let high = probability ? 1 : values.max()!
        let padding = low == high ? max(0.5, abs(low) * 0.05) : 0
        let bounds = [(mesh.xs[0], mesh.xs.last!), (mesh.ys[0], mesh.ys.last!), (low - padding, high + padding)]
        for (index, name) in [x.name, y.name, response].enumerated() {
            if settings.axes[index].label.isEmpty { settings.axes[index].label = name }
            settings.axes[index].minimum = settings.axes[index].minimum ?? bounds[index].0
            settings.axes[index].maximum = settings.axes[index].maximum ?? bounds[index].1
            if settings.axes[index].ticks == nil, settings.axes[index].tickCount == nil,
               let lower = settings.axes[index].minimum, let upper = settings.axes[index].maximum, lower < upper {
                settings.axes[index].ticks = Self.niceTicks(low: lower, high: upper)
            }
        }
        guard settings.valid else { throw SigmaError.invalid("Проверьте шкалы и оформление MSURFACE.") }
        return ScatterPlot3D(settings: settings, groups: [], points: [], mesh: mesh)
    }

    private static func niceTicks(low: Double, high: Double) -> [Double]? {
        let guess = (high - low) / 4
        guard guess.isFinite, guess > 0 else { return nil }
        let magnitude = pow(10, floor(log10(guess)))
        guard magnitude > 0 else { return nil }
        let unit = guess / magnitude
        let step = ([1.0, 2, 2.5, 5, 10].first { $0 >= unit } ?? 10) * magnitude
        var start = ceil(low / step) * step
        var ticks: [Double] = []
        while start <= high && ticks.count < 12 {
            ticks.append(start == 0 ? 0 : start)
            let next = start + step
            guard next > start else { return nil }
            start = next
        }
        return ticks.isEmpty ? nil : ticks
    }

    public struct Camera: Sendable {
        private let right: SIMD3<Double>
        private let top: SIMD3<Double>
        public let view: SIMD3<Double>
        public let eye: SIMD3<Double>
        private let scale: SIMD3<Double>
        public let field: SIMD2<Double>

        public init(settings: Settings, rotation: SIMD3<Double> = .zero) {
            let axisRanges = settings.axes.map { ($0.maximum ?? 1) - ($0.minimum ?? 0) }
            let aspect = settings.aspect ?? SIMD3(axisRanges[0], axisRanges[1], axisRanges[2])
            scale = aspect / max(aspect.x, aspect.y, aspect.z)
            let yaw = simd_quatd(angle: rotation.z, axis: SIMD3(0, 0, 1))
            let pitch = simd_quatd(angle: rotation.y, axis: SIMD3(0, 1, 0))
            let roll = simd_quatd(angle: rotation.x, axis: SIMD3(1, 0, 0))
            let transform = yaw * pitch * roll
            let eyePosition = transform.act(settings.position)
            eye = eyePosition
            view = simd_normalize(eyePosition)
            right = simd_normalize(simd_cross(transform.act(settings.up), view))
            top = simd_cross(view, right)
            field = settings.field
        }

        public func world(_ unit: SIMD3<Double>) -> SIMD3<Double> {
            (unit - SIMD3(repeating: 0.5)) * scale * 2
        }

        public func project(_ unit: SIMD3<Double>) -> SIMD3<Double> {
            let point = world(unit)
            return SIMD3(simd_dot(point, right), simd_dot(point, top), simd_dot(point, view))
        }
    }

    public func unit(_ values: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(settings.axes[0].position(values.x), settings.axes[1].position(values.y), settings.axes[2].position(values.z))
    }

    func report(in sheet: Worksheet, sources: [Column], command: String) throws -> AnalysisRun {
        let title = settings.windowTitle ?? settings.title ?? plotTitle + " · " + settings.axes[2].label
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), metrics: [])
        report.minitabTables = try tables()
        report.minitabSourceColumns = sources.map(\.id)
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        return report
    }

    func tables() throws -> [MinitabProjectTable] {
        let metadata = Metadata(settings: settings, groups: groups, meshRegular: mesh?.isRegular)
        let json = String(decoding: try JSONEncoder().encode(metadata), as: UTF8.self)
        let title = settings.windowTitle ?? settings.title ?? plotTitle + " · " + settings.axes[2].label
        var tables: [MinitabProjectTable] = [
            .init(section: settings.settingsSection, title: title, headers: ["Параметры"], rows: [[.text(json)]])
        ]
        var headers = ["Строка", "X", "Y", "Z"] + groups
        if settings.projects { headers.append("База") }
        let rows = points.map { point -> [Cell] in
            let coordinates: [Cell] = [.number(Double(point.row)), .number(point.values.x),
                                       .number(point.values.y), .number(point.values.z)]
            return coordinates + point.group + (point.base.map { [.number($0)] } ?? [])
        }
        if settings.modelPanel == nil {
            tables.append(.init(section: settings.pointsSection, title: heading, headers: headers, rows: rows))
        }
        if let mesh { tables.append(mesh.table(section: Self.meshSection, title: heading)) }
        return tables
    }
}
