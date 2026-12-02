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
    public let xs: [Double]
    public let ys: [Double]
    public let mesh: [[Double]]
    public let samples: [Sample]
    public let isRegular: Bool
    public let settings: Settings
    public var levels: [Double] { settings.levels ?? [] }

    public static func plots(in tables: [MinitabProjectTable]) -> [(index: Int, plot: ContourPlot)] {
        tables.indices.dropLast(2).compactMap { index in
            ContourPlot(metadata: tables[index], mesh: tables[index + 1], points: tables[index + 2])
                .map { (index, $0) }
        }
    }

    private init?(metadata table: MinitabProjectTable, mesh grid: MinitabProjectTable, points: MinitabProjectTable) {
        guard table.section == Self.metadataSection, grid.section == Self.meshSection, points.section == Self.pointsSection,
              table.rows.count == 1, table.rows[0].count == 1, case .text(let json) = table.rows[0][0],
              json.utf8.count <= 64 * 1024, let meta = try? JSONDecoder().decode(Metadata.self, from: Data(json.utf8)),
              meta.settings.x.valid, meta.settings.y.valid,
              meta.settings.levels.map(Self.validLevels) == true,
              meta.settings.colors.count <= 12, meta.settings.colors.allSatisfy(BubblePlot.validColor),
              (3...2048).contains(grid.headers.count), (3...2048).contains(grid.rows.count),
              grid.rows.count <= WorkbookReading.maxCells / grid.headers.count,
              grid.rows.allSatisfy({ $0.count == grid.headers.count }),
              points.rows.count <= WorkbookReading.maxCells / 4 else { return nil }
        let xs = grid.rows[0].dropFirst().compactMap(\.number)
        let ys = grid.rows.dropFirst().compactMap { $0[0].number }
        guard xs.count == grid.headers.count - 1, ys.count == grid.rows.count - 1,
              Self.validAxis(xs), Self.validAxis(ys),
              meta.settings.x.logBase == nil || xs[0] > 0, meta.settings.y.logBase == nil || ys[0] > 0 else { return nil }
        let values = grid.rows.dropFirst().map { $0.dropFirst().compactMap(\.number) }
        guard values.allSatisfy({ $0.count == xs.count && $0.allSatisfy(\.isFinite) }) else { return nil }
        let samples = points.rows.compactMap { row -> Sample? in
            guard row.count == 4, let ordinal = row[0].number.flatMap(Int.init(exactly:)),
                  (1...WorkbookReading.maxCells).contains(ordinal),
                  let x = row[1].number, let y = row[2].number, let z = row[3].number,
                  [x, y, z].allSatisfy(\.isFinite) else { return nil }
            return Sample(row: ordinal, x: x, y: y, z: z)
        }
        guard samples.count == points.rows.count, !samples.isEmpty else { return nil }
        self.init(response: meta.response, xs: xs, ys: ys, mesh: values, samples: samples,
                  isRegular: meta.regular, settings: meta.settings)
    }

    private init(response: String, xs: [Double], ys: [Double], mesh: [[Double]],
                 samples: [Sample], isRegular: Bool, settings: Settings) {
        self.response = response
        self.xs = xs
        self.ys = ys
        self.mesh = mesh
        self.samples = samples
        self.isRegular = isRegular
        self.settings = settings
    }

    private func tables() throws -> [MinitabProjectTable] {
        let meta = Metadata(response: response, regular: isRegular, settings: settings)
        let json = String(decoding: try JSONEncoder().encode(meta), as: UTF8.self)
        let rows: [[Cell]] = [[.missing] + xs.map(Cell.number)] + zip(ys, mesh).map { y, values in
            [.number(y)] + values.map(Cell.number)
        }
        return [
            .init(section: Self.metadataSection, title: response, headers: ["Параметры"], rows: [[.text(json)]]),
            .init(section: Self.meshSection, title: response,
                  headers: ["Y / X"] + xs.map { Cell.number($0).text }, rows: rows),
            .init(section: Self.pointsSection, title: response, headers: ["Строка", "X", "Y", "Z"],
                  rows: samples.map { [.number(Double($0.row)), .number($0.x), .number($0.y), .number($0.z)] })
        ]
    }

    public func value(x: Double, y: Double) -> Double? {
        guard x.isFinite, y.isFinite, x >= xs[0], x <= xs[xs.count - 1],
              y >= ys[0], y <= ys[ys.count - 1] else { return nil }
        let c = Self.interval(x, axis: xs), r = Self.interval(y, axis: ys)
        let tx = (x - xs[c]) / (xs[c + 1] - xs[c])
        let ty = (y - ys[r]) / (ys[r + 1] - ys[r])
        func along(_ row: Int) -> Double {
            interpolate(mesh[row], at: c, fraction: tx, cubic: isRegular)
        }
        let estimate = interpolate(count: ys.count, at: r, fraction: ty, cubic: isRegular, along)
        return estimate.isFinite ? estimate : nil
    }

    private static func interval(_ value: Double, axis: [Double]) -> Int {
        var lo = 0, hi = axis.count - 1
        while hi - lo > 1 {
            let index = (hi + lo) / 2
            if value < axis[index] { hi = index } else { lo = index }
        }
        return lo
    }

    private func interpolate(_ row: [Double], at index: Int, fraction t: Double, cubic: Bool) -> Double {
        interpolate(count: row.count, at: index, fraction: t, cubic: cubic) { row[$0] }
    }

    private func interpolate(count: Int, at index: Int, fraction t: Double,
                             cubic: Bool, _ value: (Int) -> Double) -> Double {
        let a = value(index), b = value(index + 1)
        if t == 0 { return a }
        if t == 1 { return b }
        let linear = a * (1 - t) + b * t
        guard cubic, count > 2 else { return linear }
        let step = b - a
        let first = index > 0 ? (b - value(index - 1)) / 2 : step + (step - (value(index + 2) - b)) / 2
        let last = index + 2 < count ? (value(index + 2) - a) / 2 : step + (step - (a - value(index - 1))) / 2
        let smooth = linear + t * (1 - t) * ((first - step) * (1 - t) + (step - last) * t)
        return smooth.isFinite ? smooth : linear
    }

    private static func validAxis(_ values: [Double]) -> Bool {
        values.count >= 2 && values.allSatisfy(\.isFinite)
            && zip(values, values.dropFirst()).allSatisfy(<) && (values.last! - values[0]).isFinite
    }

    private static func even(_ values: [Double]) -> Bool {
        let step = (values.last! - values[0]) / Double(values.count - 1)
        return values.indices.allSatisfy { index in
            let expected = values[0] + step * Double(index)
            return abs(expected - values[index]) <= max(expected.ulp * 16, step * 1e-8)
        }
    }

    private static func validLevels(_ values: [Double]) -> Bool {
        (2...11).contains(values.count) && values.allSatisfy(\.isFinite) && zip(values, values.dropFirst()).allSatisfy(<)
    }

    private static func contourLevels(_ values: [Double], requested: Int?) throws -> [Double] {
        let low = values.min()!, high = values.max()!
        let range = high - low
        guard range.isFinite else { throw Statistics.rangeError }
        let count = requested ?? 5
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

    static func make(x: Column, y: Column, z: Column, selection: Set<Int>? = nil, settings: Settings = .init(),
                     cancellation: () throws -> Void = {}) throws -> ContourPlot {
        let invalid = SigmaError.invalid("Для CONTOURPLOT выберите разные числовые столбцы X, Y и Z одинаковой длины.")
        let columns = [x, y, z]
        let rows = x.dataRowCount
        guard Set(columns.map(\.id)).count == 3, rows > 0, rows <= WorkbookReading.maxCells / 4,
              columns.allSatisfy({ $0.kind == .numeric && $0.dataRowCount == rows && $0.values.count >= rows }) else { throw invalid }
        var samples: [Sample] = []
        var points: [Coordinate: (mean: Double, count: Int)] = [:]
        for index in 0..<rows {
            if index.isMultiple(of: 256) { try cancellation() }
            if let selection, !selection.contains(index + 1) { continue }
            guard let xv = x.values[index].number, let yv = y.values[index].number, let zv = z.values[index].number else { continue }
            guard [xv, yv, zv].allSatisfy({ $0.isFinite && $0 != WorkbookReading.minitabMissingNumber }) else { throw Statistics.rangeError }
            samples.append(Sample(row: index + 1, x: xv, y: yv, z: zv))
            let key = Coordinate(x: xv, y: yv)
            if let prior = points[key] {
                let weight = 1 / Double(prior.count + 1)
                points[key] = (prior.mean * (1 - weight) + zv * weight, prior.count + 1)
            } else { points[key] = (zv, 1) }
        }
        var xs = Set(samples.map(\.x)).sorted(), ys = Set(samples.map(\.y)).sorted()
        guard points.count >= 3, validAxis(xs), validAxis(ys) else { throw invalid }
        let regular = points.count == xs.count * ys.count && even(xs) && even(ys)
        var options = settings
        if settings.levels == nil { options.levels = try contourLevels(samples.map(\.z), requested: settings.levelCount) }
        guard options.levels.map(validLevels) == true, (2...200).contains(options.xMesh), (2...200).contains(options.yMesh),
              (1...12).contains(options.distancePower), options.colors.count <= 12, options.colors.allSatisfy(BubblePlot.validColor),
              options.showsArea || options.showsLines || options.showsSymbols else {
            throw SigmaError.invalid("Проверьте уровни, размер сетки и отображение CONTOURPLOT.")
        }
        options.x.label = options.x.label ?? x.name
        options.y.label = options.y.label ?? y.name
        options.x.minimum = options.x.minimum ?? xs[0]
        options.x.maximum = options.x.maximum ?? xs.last
        options.y.minimum = options.y.minimum ?? ys[0]
        options.y.maximum = options.y.maximum ?? ys.last
        guard options.x.valid, options.y.valid, options.x.logBase == nil || xs[0] > 0,
              options.y.logBase == nil || ys[0] > 0 else { throw SigmaError.invalid("Проверьте границы шкал CONTOURPLOT.") }
        let grid: [[Double]]
        if regular {
            guard xs.count < 2048, ys.count < 2048 else { throw Statistics.rangeError }
            grid = ys.map { y in xs.map { points[Coordinate(x: $0, y: y)]!.mean } }
        } else {
            guard !settings.polynomial else { throw SigmaError.invalid("Метод Акимы для нерегулярной сетки пока недоступен.") }
            guard points.count <= 50_000_000 / options.xMesh / options.yMesh else {
                throw SigmaError.invalid("Уменьшите размер сетки NMESH для выбранной выборки.")
            }
            func meshAxis(_ values: [Double], count: Int) -> [Double] {
                let low = values[0], high = values.last!
                return (0..<count).map {
                    let fraction = Double($0) / Double(count - 1)
                    return low * (1 - fraction) + high * fraction
                }
            }
            xs = meshAxis(xs, count: options.xMesh)
            ys = meshAxis(ys, count: options.yMesh)
            guard validAxis(xs), validAxis(ys) else { throw Statistics.rangeError }
            grid = try distanceMesh(xs: xs, ys: ys, points: points, options: options, cancellation: cancellation)
        }
        guard (xs.count + 1) * (ys.count + 1) <= WorkbookReading.maxCells - samples.count * 4 else { throw Statistics.rangeError }
        return ContourPlot(response: z.name, xs: xs, ys: ys, mesh: grid, samples: samples, isRegular: regular, settings: options)
    }

    private static func distanceMesh(xs: [Double], ys: [Double], points: [Coordinate: (mean: Double, count: Int)],
                                     options: Settings, cancellation: () throws -> Void) throws -> [[Double]] {
        let ordered = points.keys.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        let spanX = xs.last! - xs[0], spanY = ys.last! - ys[0]
        func deviation(_ values: [Double], span: Double, start: Double) throws -> Double {
            let scaled = values.map { ($0 - start) / span }
            return max(sqrt(try Statistics.sampleVariance(scaled, center: Statistics.center(scaled))) * span,
                       Double.leastNormalMagnitude)
        }
        let dx = try options.standardize ? deviation(ordered.map(\.x), span: spanX, start: xs[0]) : max(spanX, spanY)
        let dy = try options.standardize ? deviation(ordered.map(\.y), span: spanY, start: ys[0]) : max(spanX, spanY)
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
