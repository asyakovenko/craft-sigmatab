import Foundation

public struct ContourPlot: Sendable {
    public static let title = "Контурный график"
    private static let metadataSection = "CONTOURPLOT · Настройки"
    private static let meshSection = "CONTOURPLOT · Сетка"
    private static let pointsSection = "CONTOURPLOT · Наблюдения"

    public struct Axis: Codable, Sendable {
        public var label: String?
        public var minimum: Double?
        public var maximum: Double?
        public var logBase: Double?
        public var references: [Double] = []
        public var grid = false

        public func position(_ value: Double) -> Double {
            guard let minimum, let maximum else { return .nan }
            let low = coordinate(minimum)
            return (coordinate(value) - low) / (coordinate(maximum) - low)
        }

        public func value(at position: Double) -> Double {
            guard let minimum, let maximum else { return .nan }
            let mapped = (1 - position) * coordinate(minimum) + position * coordinate(maximum)
            return logBase.map { pow($0, mapped) } ?? mapped
        }

        private func coordinate(_ value: Double) -> Double {
            logBase.map { log(value) / log($0) } ?? value
        }

        fileprivate var valid: Bool {
            guard let low = minimum, let high = maximum, low.isFinite, high.isFinite, low < high,
                  references.count <= 2048, references.allSatisfy(\.isFinite) else { return false }
            if let logBase {
                guard logBase == exp(1) || (2...10).contains(logBase), low > 0 else { return false }
            }
            let width = coordinate(high) - coordinate(low)
            return width > 0 && width.isFinite
        }
    }

    public struct Settings: Codable, Sendable {
        public var levels: [Double]? = nil
        var levelCount: Int?
        var xMesh = 15, yMesh = 15
        var distancePower = 2
        var standardize = true
        var polynomial = false
        var boundary: Double?
        public var showsArea = true
        public var showsLines = false
        public var showsSymbols = false
        public var showsLegend = true
        public var showsFrame = true
        public var x = Axis(), y = Axis()
        public var title: String?
        var windowTitle: String?
        public var subtitle: String?
        public var footnote: String?
        public var colors: [Int] = []
        public var modelPanel: Bool?

        public init() {}
    }

    public struct Sample: Sendable {
        public let row: Int
        public let x: Double
        public let y: Double
        public let z: Double
    }

    private struct Metadata: Codable, Sendable {
        let response: String
        let regular: Bool
        let settings: Settings
    }

    private struct Coordinate: Hashable {
        let x: Double
        let y: Double
    }

    public let response: String
    public let fitted: FittedGraphMesh
    private let tangents: [[Tangent]]?
    public let samples: [Sample]
    public var xs: [Double] { fitted.xs }
    public var ys: [Double] { fitted.ys }
    public var mesh: [[Double]] { fitted.values }
    public var isRegular: Bool { fitted.isRegular }
    public let settings: Settings
    public var levels: [Double] { settings.levels ?? [] }
    public var tableCount: Int { settings.modelPanel == nil || settings.showsSymbols ? 3 : 2 }

    public static func plots(in tables: [MinitabProjectTable]) -> [(index: Int, plot: ContourPlot)] {
        tables.indices.dropLast().compactMap { index in
            let points = tables.indices.contains(index + 2) ? tables[index + 2] : nil
            return ContourPlot(metadata: tables[index], mesh: tables[index + 1], points: points).map { (index, $0) }
        }
    }

    private init?(metadata table: MinitabProjectTable, mesh grid: MinitabProjectTable, points: MinitabProjectTable?) {
        guard table.section == Self.metadataSection, grid.section == Self.meshSection,
              table.rows.count == 1, table.rows[0].count == 1, case .text(let json) = table.rows[0][0],
              json.utf8.count <= 64 * 1024, let meta = try? JSONDecoder().decode(Metadata.self, from: Data(json.utf8)),
              meta.settings.x.valid, meta.settings.y.valid,
              meta.settings.levels.map(Self.validLevels) == true,
              meta.settings.colors.count <= 12, meta.settings.colors.allSatisfy(BubblePlot.validColor),
              let fitted = FittedGraphMesh(table: grid, isRegular: meta.regular),
              meta.settings.x.logBase == nil || fitted.xs[0] > 0,
              meta.settings.y.logBase == nil || fitted.ys[0] > 0 else { return nil }
        if meta.settings.modelPanel != nil && !meta.settings.showsSymbols {
            self.init(response: meta.response, fitted: fitted, samples: [], settings: meta.settings)
            return
        }
        guard let points, points.section == Self.pointsSection, points.rows.count <= WorkbookReading.maxCells / 4 else { return nil }
        let samples = points.rows.compactMap { row -> Sample? in
            guard row.count == 4, let ordinal = row[0].number.flatMap(Int.init(exactly:)),
                  (1...WorkbookReading.maxCells).contains(ordinal),
                  let x = row[1].number, let y = row[2].number, let z = row[3].number,
                  [x, y, z].allSatisfy(\.isFinite) else { return nil }
            return Sample(row: ordinal, x: x, y: y, z: z)
        }
        guard samples.count == points.rows.count, !samples.isEmpty || meta.settings.modelPanel != nil else { return nil }
        self.init(response: meta.response, fitted: fitted, samples: samples, settings: meta.settings)
    }

    private init(response: String, fitted: FittedGraphMesh, samples: [Sample], settings: Settings) {
        self.response = response
        self.fitted = fitted
        tangents = settings.polynomial && !fitted.isRegular && settings.modelPanel == nil
            && (3...200).contains(fitted.xs.count) && (3...200).contains(fitted.ys.count)
            ? Self.akimaTangents(fitted.values) : nil
        self.samples = samples
        self.settings = settings
    }

    func tables() throws -> [MinitabProjectTable] {
        let meta = Metadata(response: response, regular: isRegular, settings: settings)
        let json = String(decoding: try JSONEncoder().encode(meta), as: UTF8.self)
        var tables: [MinitabProjectTable] = [
            .init(section: Self.metadataSection, title: response, headers: ["Параметры"], rows: [[.text(json)]]),
            fitted.table(section: Self.meshSection, title: response)
        ]
        if tableCount == 3 {
            tables.append(.init(section: Self.pointsSection, title: response, headers: ["Строка", "X", "Y", "Z"],
                                rows: samples.map { [.number(Double($0.row)), .number($0.x), .number($0.y), .number($0.z)] }))
        }
        return tables
    }

    // The APOLYNOMIAL grid is uniform. Derivatives here are in grid steps,
    // independent of the units of the original two predictors.
    private struct Tangent: Sendable {
        let x, y, xy: Double
    }

    private static func akimaTangents(_ grid: [[Double]]) -> [[Tangent]] {
        func slopes(_ i: Int, _ count: Int, _ value: (Int) -> Double) -> (Double, Double) {
            func delta(_ k: Int) -> Double { value(k + 1) - value(k) }
            let last = count - 2
            func slope(_ k: Int) -> Double {
                if k < 0 { return delta(0) + Double(k) * (delta(1) - delta(0)) }
                if k > last { return delta(last) + Double(k - last) * (delta(last) - delta(last - 1)) }
                return delta(k)
            }
            let left = slope(i - 1), right = slope(i)
            let a = abs(slope(i + 1) - right), b = abs(left - slope(i - 2))
            let weight = a + b > 0 ? a / (a + b) : 0.5
            return (weight * left + (1 - weight) * right, weight)
        }
        return grid.indices.map { r in
            grid[r].indices.map { c in
                let (dx, wx) = slopes(c, grid[r].count) { grid[r][$0] }
                let (dy, wy) = slopes(r, grid.count) { grid[$0][c] }
                // Use the same node weights in both directions for the mixed derivative.
                func derivative(_ row: Int) -> Double {
                    let line = grid[row]
                    let i = max(0, min(c - 1, line.count - 3))
                    let first = line[i + 1] - line[i], second = line[i + 2] - line[i + 1]
                    return first + (Double(c - i) - wx) * (second - first)
                }
                let j = max(0, min(r - 1, grid.count - 3))
                let middle = derivative(j + 1)
                let first = middle - derivative(j), second = derivative(j + 2) - middle
                return Tangent(x: dx, y: dy, xy: first + (Double(r - j) - wy) * (second - first))
            }
        }
    }

    public func value(x: Double, y: Double) -> Double? {
        guard let tangents else { return fitted.value(x: x, y: y) }
        guard let (c, r, tx, ty) = fitted.cell(x: x, y: y) else { return nil }
        func cubic(_ a: Double, _ b: Double, _ da: Double, _ db: Double, _ t: Double) -> Double {
            if t == 0 { return a }
            if t == 1 { return b }
            let step = b - a
            return a + t * step + t * (1 - t) * ((da - step) * (1 - t) + (step - db) * t)
        }
        func along(_ row: Int) -> (Double, Double) {
            let a = tangents[row][c], b = tangents[row][c + 1]
            return (cubic(mesh[row][c], mesh[row][c + 1], a.x, b.x, tx), cubic(a.y, b.y, a.xy, b.xy, tx))
        }
        let lower = along(r), upper = along(r + 1)
        let z = cubic(lower.0, upper.0, lower.1, upper.1, ty)
        return z.isFinite ? z : fitted.value(x: x, y: y)
    }

    private static func validLevels(_ values: [Double]) -> Bool {
        (2...11).contains(values.count) && values.allSatisfy(\.isFinite) && zip(values, values.dropFirst()).allSatisfy(<)
    }

    private static func contourLevels(_ values: [Double], requested: Int?) throws -> [Double] {
        let count = requested ?? 5
        guard (2...11).contains(count), let low = values.min(), let high = values.max() else {
            throw Statistics.rangeError
        }
        let range = high - low
        guard range.isFinite else { throw Statistics.rangeError }
        if low == high {
            let span = max(abs(low) * 0.05, 1)
            return (0..<count).map { low + span * (Double($0) / Double(count - 1) - 0.5) }
        }
        if requested == nil {
            let target = range / Double(count)
            let decade = pow(10, floor(log10(target)))
            if let step = [1.0, 2, 2.5, 5, 10].map({ $0 * decade }).first(where: { $0 >= target }), step > 0 {
                let start = ceil(low / step) * step
                let ticks = (0...10).map { start + Double($0) * step }.filter { $0 <= high }
                if ticks.count >= 4 && validLevels(ticks) { return ticks }
                if ticks.count == 3 {
                    let padded = [start - step] + ticks + [ticks.last! + step]
                    if validLevels(padded) { return padded }
                }
            }
        }
        return (1...count).map { index in low + range * (Double(index) / Double(count + 1)) }
    }

    static func fitted(response: String, x: Column, y: Column, mesh: FittedGraphMesh,
                       probability: Bool, settings: Settings, designPoints: [Sample] = []) throws -> ContourPlot {
        guard FittedGraphMesh.validAxis(mesh.xs), FittedGraphMesh.validAxis(mesh.ys),
              mesh.ys.count <= WorkbookReading.maxCells / mesh.xs.count,
              mesh.values.count == mesh.ys.count,
              mesh.values.allSatisfy({ $0.count == mesh.xs.count && $0.allSatisfy(\.isFinite) }) else {
            throw Statistics.rangeError
        }
        var options = settings
        if options.levels == nil {
            let values = mesh.values.flatMap { $0 }
            let low = values.min()!, high = values.max()!
            if options.levelCount == nil, probability, low < 0.1, high > 0.9 {
                options.levels = [0.1, 0.3, 0.5, 0.7, 0.9]
            } else if options.levelCount == nil, high > low {
                let target = (high - low) / 7
                let decade = pow(10, floor(log10(target)))
                if let step = [1.0, 2, 2.5, 5, 10].map({ $0 * decade }).first(where: { $0 >= target }), step > 0 {
                    let first = ceil(low / step) * step
                    let ticks = (0...7).map { first + Double($0) * step }.filter { $0 < high }
                    if (4...7).contains(ticks.count), validLevels(ticks) { options.levels = ticks }
                }
            }
            if options.levels == nil {
                options.levels = try contourLevels(values, requested: options.levelCount)
            }
        }
        options.x.label = x.name
        options.y.label = y.name
        options.x.minimum = mesh.xs.first
        options.x.maximum = mesh.xs.last
        options.y.minimum = mesh.ys.first
        options.y.maximum = mesh.ys.last
        guard options.levels.map(validLevels) == true, options.x.valid, options.y.valid else { throw Statistics.rangeError }
        return ContourPlot(response: response, fitted: mesh, samples: designPoints, settings: options)
    }

    static func designPoints(x: Column, y: Column, mesh: FittedGraphMesh, sheetCoded: Bool, coded: Bool,
                             xCoding: LinearRegressionModel.InputCoding?, yCoding: LinearRegressionModel.InputCoding?,
                             cancellation: () throws -> Void) throws -> [Sample] {
        func display(_ value: Double, _ coding: LinearRegressionModel.InputCoding?) -> Double {
            guard coded != sheetCoded, let coding else { return value }
            return coded ? (value - coding.midpoint) / coding.halfSpan : coding.midpoint + value * coding.halfSpan
        }
        var samples: [Sample] = [], seen = Set<Coordinate>()
        for (row, pair) in zip(x.values.prefix(x.dataRowCount), y.values.prefix(y.dataRowCount)).enumerated() {
            if row.isMultiple(of: 256) { try cancellation() }
            guard let x = pair.0.number, let y = pair.1.number, x.isFinite, y.isFinite else { continue }
            let horizontal = display(x, xCoding), vertical = display(y, yCoding)
            guard let value = mesh.value(x: horizontal, y: vertical),
                  seen.insert(Coordinate(x: horizontal, y: vertical)).inserted else { continue }
            guard samples.count < WorkbookReading.maxCells / 4 else { throw Statistics.rangeError }
            samples.append(.init(row: row + 1, x: horizontal, y: vertical, z: value))
        }
        return samples
    }

    static func make(x: Column, y: Column, z: Column, selection: Set<Int>? = nil, settings: Settings = .init(),
                     cancellation: () throws -> Void = {}) throws -> ContourPlot {
        let invalid = SigmaError.invalid("Для CONTOURPLOT выберите разные числовые столбцы X, Y и Z одинаковой длины.")
        let columns = [x, y, z]
        let rows = x.dataRowCount
        guard Set(columns.map(\.id)).count == 3, rows > 0, rows <= WorkbookReading.maxCells / 4,
              columns.allSatisfy({ $0.kind == .numeric && $0.dataRowCount == rows && $0.values.count >= rows }) else { throw invalid }
        var samples: [Sample] = []
        for index in 0..<rows {
            if index.isMultiple(of: 256) { try cancellation() }
            if let selection, !selection.contains(index + 1) { continue }
            guard let xv = x.values[index].number, let yv = y.values[index].number, let zv = z.values[index].number else { continue }
            guard [xv, yv, zv].allSatisfy({ $0.isFinite && $0 != WorkbookReading.minitabMissingNumber }) else { throw Statistics.rangeError }
            samples.append(Sample(row: index + 1, x: xv, y: yv, z: zv))
        }
        guard !samples.isEmpty else { throw invalid }
        var options = settings
        if settings.levels == nil {
            let values = samples.map(\.z)
            if settings.levelCount == nil, let low = values.min(), let high = values.max(),
               let levels = GraphTickSelection.contourLevels(in: low...high), validLevels(levels) {
                options.levels = levels
            } else {
                options.levels = try contourLevels(values, requested: settings.levelCount)
            }
        }
        guard options.levels.map(validLevels) == true, (2...200).contains(options.xMesh), (2...200).contains(options.yMesh),
              (1...12).contains(options.distancePower), options.colors.count <= 12, options.colors.allSatisfy(BubblePlot.validColor),
              options.showsArea || options.showsLines || options.showsSymbols else {
            throw SigmaError.invalid("Проверьте уровни, размер сетки и отображение CONTOURPLOT.")
        }
        let fitted = try fit(samples: samples, settings: options, cancellation: cancellation)
        options.x.label = options.x.label ?? x.name
        options.y.label = options.y.label ?? y.name
        options.x.minimum = options.x.minimum ?? fitted.xs[0]
        options.x.maximum = options.x.maximum ?? fitted.xs.last
        options.y.minimum = options.y.minimum ?? fitted.ys[0]
        options.y.maximum = options.y.maximum ?? fitted.ys.last
        guard options.x.valid, options.y.valid, options.x.logBase == nil || fitted.xs[0] > 0,
              options.y.logBase == nil || fitted.ys[0] > 0 else {
            throw SigmaError.invalid("Проверьте границы шкал CONTOURPLOT.")
        }
        return ContourPlot(response: z.name, fitted: fitted, samples: samples, settings: options)
    }

    static func fit(samples: [Sample], settings options: Settings, resolution: [Int?] = [nil, nil],
                    cancellation: () throws -> Void) throws -> FittedGraphMesh {
        guard (2...200).contains(options.xMesh), (2...200).contains(options.yMesh),
              (1...12).contains(options.distancePower) else { throw Statistics.rangeError }
        var points: [Coordinate: (mean: Double, count: Int)] = [:]
        for (index, sample) in samples.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let key = Coordinate(x: sample.x, y: sample.y)
            if let prior = points[key] {
                let weight = 1 / Double(prior.count + 1)
                points[key] = (prior.mean * (1 - weight) + sample.z * weight, prior.count + 1)
            } else { points[key] = (sample.z, 1) }
        }
        var xs = Set(samples.map(\.x)).sorted(), ys = Set(samples.map(\.y)).sorted()
        guard points.count >= 3, FittedGraphMesh.validAxis(xs), FittedGraphMesh.validAxis(ys) else {
            throw SigmaError.invalid("Для сетки нужны три разные пары X и Y и хотя бы два уровня каждой оси.")
        }
        // Minitab keeps a complete rectangular grid of up to 101 levels per axis, even with unequal spacing.
        let regular = xs.count <= 101 && ys.count <= 101 && points.count == xs.count * ys.count
        let grid: [[Double]]
        if regular {
            grid = ys.map { y in xs.map { points[Coordinate(x: $0, y: y)]!.mean } }
        } else {
            guard points.count <= 50_000_000 / options.xMesh / options.yMesh else {
                throw SigmaError.invalid("Уменьшите размер сетки NMESH для выбранной выборки.")
            }
            xs = FittedGraphMesh.axis(from: xs[0], to: xs.last!, count: options.xMesh)
            ys = FittedGraphMesh.axis(from: ys[0], to: ys.last!, count: options.yMesh)
            guard FittedGraphMesh.validAxis(xs), FittedGraphMesh.validAxis(ys) else { throw Statistics.rangeError }
            if options.polynomial {
                let ordered = points.keys.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
                let values = ordered.map { points[$0]!.mean }
                grid = try AkimaMesh.interpolate(points: ordered.map { .init($0.x, $0.y) }, z: values, xs: xs, ys: ys,
                                                 outside: options.boundary ?? values.min()!, cancellation: cancellation)
            } else {
                grid = try distanceMesh(xs: xs, ys: ys, points: points, options: options, cancellation: cancellation)
            }
        }
        let fitted = FittedGraphMesh(xs: xs, ys: ys, values: grid, isRegular: regular)
        let output = regular ? try fitted.resampled(x: resolution[0], y: resolution[1], cancellation: cancellation) : fitted
        guard (output.xs.count + 1) * (output.ys.count + 1) <= WorkbookReading.maxCells - samples.count * 4 else {
            throw Statistics.rangeError
        }
        return output
    }

    private static func distanceMesh(xs: [Double], ys: [Double], points: [Coordinate: (mean: Double, count: Int)],
                                     options: Settings, cancellation: () throws -> Void) throws -> [[Double]] {
        let ordered = points.keys.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        let spanX = xs.last! - xs[0], spanY = ys.last! - ys[0]
        // Scaling both axes from [0, 1] to Minitab's [-1, 1] cancels in the distance weights.
        let dx = options.standardize ? spanX : max(spanX, spanY)
        let dy = options.standardize ? spanY : max(spanX, spanY)
        let power = Double(options.distancePower)
        let samples = ordered.map { point in
            (x: (point.x - xs[0]) / dx, y: (point.y - ys[0]) / dy, z: points[point]!.mean)
        }
        return try ys.map { y in
            try cancellation()
            return try xs.map { x in
                try cancellation()
                if let observed = points[Coordinate(x: x, y: y)]?.mean { return observed }
                let px = (x - xs[0]) / dx, py = (y - ys[0]) / dy
                var distance = Double.infinity, weight = 0.0, average = 0.0
                for sample in samples {
                    let radius = hypot(sample.x - px, sample.y - py)
                    if radius == 0 { return sample.z }
                    if radius < distance {
                        weight *= pow(radius / distance, power)
                        distance = radius
                    }
                    let amount = pow(distance / radius, power)
                    if amount == 0 { continue }
                    let fraction = amount / (weight + amount)
                    average = average * (1 - fraction) + sample.z * fraction
                    weight += amount
                }
                guard weight > 0, average.isFinite, average != WorkbookReading.minitabMissingNumber else { throw Statistics.rangeError }
                return average
            }
        }
    }

    func report(in sheet: Worksheet, sourceColumns: [Column], command: String) throws -> AnalysisRun {
        let title = settings.windowTitle ?? settings.title ?? Self.title + " · " + response
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: sourceColumns.map(\.name), metrics: [])
        report.minitabTables = try tables()
        report.minitabSourceColumns = sourceColumns.map(\.id)
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        return report
    }
}
