import Foundation

public enum NonparametricCapability {
    public enum Naming: String, CaseIterable, Codable, Sendable {
        case sixSigma = "Six Sigma"
        case performance = "AIAG/VDA · показатели процесса"
        case capability = "AIAG/VDA · пригодность процесса"
        case machine = "AIAG/VDA · показатели оборудования"

        public var indexNames: [String] {
            switch self {
            case .sixSigma: ["Cnp", "Cnpl", "Cnpu", "Cnpk"]
            case .performance: ["Pnp", "PnpL", "PnpU", "Pnpk"]
            case .capability: ["Cnp", "CnpL", "CnpU", "Cnpk"]
            case .machine: ["Pnm", "PnmL", "PnmU", "Pnmk"]
            }
        }
    }

    public enum ConfidenceInterval: String, CaseIterable, Codable, Sendable {
        case none = "Без интервала"
        case upper = "Верхняя граница"
        case twoSided = "Двусторонний интервал"
    }

    public struct Options: Equatable, Codable, Sendable {
        public var lower: Double?
        public var upper: Double?
        public var target: Double?
        public var tolerance: Double
        public var naming: Naming
        public var percent: Bool
        public var interval: ConfidenceInterval
        public var confidence: Double
        public var showGraph: Bool
        public var graphTitle: String?
        public var windowTitle: String?

        public init(lower: Double? = nil, upper: Double? = nil, target: Double? = nil,
                    tolerance: Double = 6, naming: Naming = .sixSigma, percent: Bool = false,
                    interval: ConfidenceInterval = .none, confidence: Double = 0.95,
                    showGraph: Bool = true, graphTitle: String? = nil, windowTitle: String? = nil) {
            self.lower = lower
            self.upper = upper
            self.target = target
            self.tolerance = tolerance
            self.naming = naming
            self.percent = percent
            self.interval = interval
            self.confidence = confidence
            self.showGraph = showGraph
            self.graphTitle = graphTitle
            self.windowTitle = windowTitle
        }

        public var performanceScale: Double { percent ? 100 : 1_000_000 }
        public var units: String { percent ? "%" : "PPM" }

        fileprivate var valid: Bool {
            guard lower != nil || upper != nil, [lower, upper, target].allSatisfy({ $0?.isFinite ?? true }),
                  tolerance.isFinite, tolerance > 0, confidence > 0, confidence < 1 else { return false }
            if let lower, let upper { return upper > lower && (upper - lower).isFinite }
            return true
        }
    }

    public struct Performance: Equatable, Codable, Sendable {
        public let count: Int
        public let proportion: Double
        public let lower: Double?
        public let upper: Double?

        fileprivate init(count: Int, n: Int, options: Options) {
            self.count = count
            let size = Double(n)
            let rate = Double(count) / size
            proportion = rate
            if options.interval == .none {
                lower = nil
                upper = nil
                return
            }
            let alpha = 1 - options.confidence
            let z = Statistics.normalQuantile(1 - (options.interval == .twoSided ? alpha / 2 : alpha))
            let squared = z * z
            let denominator = 2 * (size + squared)
            let center = 2 * Double(count) + squared
            let common = squared + 4 * size * rate * (1 - rate) - 1 / size
            if options.interval == .twoSided {
                lower = count == 0 ? 0
                    : max(0, (center - 1 - z * sqrt(max(0, common + 4 * rate - 2))) / denominator)
            } else {
                lower = nil
            }
            upper = count == n ? 1
                : min(1, (center + 1 + z * sqrt(max(0, common - 4 * rate + 2))) / denominator)
        }
    }

    public struct Result: Equatable, Codable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let count: Int
        public let missing: Int
        public let mean: Double
        public let median: Double
        public let stdev: Double
        public let lowerPercentile: Double
        public let upperPercentile: Double
        public let cnp: Double?
        public let cnpl: Double?
        public let cnpu: Double?
        public let cnpk: Double?
        public let below: Performance?
        public let above: Performance?
        public let outside: Performance
        public let bins: [HistogramBin]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: options.windowTitle ?? NonparametricCapability.title, worksheet: sheet.name,
                        worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: inputs,
                        metrics: [], nonparametricCapability: self)
        }

        func validate() throws {
            let error = SigmaError.invalid("Повреждён отчёт о непараметрической пригодности.")
            guard options.valid, (2...WorkbookReading.maxCells).contains(count),
                  (0...(WorkbookReading.maxCells - count)).contains(missing), !inputs.isEmpty,
                  inputs.count <= WorkbookReading.maxCells,
                  [mean, median, stdev, lowerPercentile, upperPercentile].allSatisfy(\.isFinite),
                  stdev >= 0, lowerPercentile <= median, median <= upperPercentile,
                  [cnp, cnpl, cnpu, cnpk].allSatisfy({ $0?.isFinite ?? true }),
                  (below != nil) == (options.lower != nil), (above != nil) == (options.upper != nil),
                  (1...30).contains(bins.count), bins.allSatisfy({
                      $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper && (0...count).contains($0.count)
                  }), bins.reduce(0, { $0 + $1.count }) == count else { throw error }
            for performance in [below, above, outside].compactMap({ $0 }) {
                guard (0...count).contains(performance.count), performance.proportion == Double(performance.count) / Double(count),
                      (performance.lower != nil) == (options.interval == .twoSided),
                      (performance.upper != nil) == (options.interval != .none),
                      [performance.lower, performance.upper].allSatisfy({ value in value.map { (0...1).contains($0) } ?? true }),
                      (performance.lower ?? 0) <= (performance.upper ?? 1) else { throw error }
            }
            guard outside.count == (below?.count ?? 0) + (above?.count ?? 0) else { throw error }
        }
    }

    public enum Output: String, CaseIterable, Sendable {
        case name = "NAME", lower = "LSL", upper = "USL", target = "STARGET"
        case mean = "MEAN", median = "MEDIAN", count = "N", stdev = "SDO"
        case cnp = "CNP", cnpl = "CNPL", cnpu = "CNPU", cnpk = "CNPK"
        case below = "PPML", above = "PPMU", outside = "PPMT"

        public var isPerformance: Bool { [.below, .above, .outside].contains(self) }

        public func columns(for result: Result) -> [Column] {
            let scale = result.options.performanceScale
            let names = result.options.naming.indexNames
            let specification = result.options
            switch self {
            case .name:
                return [Column(id: "", name: "Столбцы данных", kind: .text, values: result.inputs.map(Cell.text))]
            case .lower: return [Self.column("LSL", specification.lower)]
            case .upper: return [Self.column("USL", specification.upper)]
            case .target: return [Self.column("Цель", specification.target)]
            case .mean: return [Self.column("Среднее", result.mean)]
            case .median: return [Self.column("Медиана", result.median)]
            case .count: return [Self.column("N", Double(result.count))]
            case .stdev: return [Self.column("Станд. отклонение", result.stdev)]
            case .cnp: return [Self.column(names[0], result.cnp)]
            case .cnpl: return [Self.column(names[1], result.cnpl)]
            case .cnpu: return [Self.column(names[2], result.cnpu)]
            case .cnpk: return [Self.column(names[3], result.cnpk)]
            case .below, .above, .outside:
                let name = specification.units + (self == .below ? " < LSL" : self == .above ? " > USL" : " вне допуска")
                let value = self == .below ? result.below : self == .above ? result.above : result.outside
                var columns = [Self.column(name, value.map { $0.proportion * scale })]
                if specification.interval == .twoSided {
                    columns.append(Self.column("\(name) · нижняя граница", value?.lower.map { $0 * scale }))
                }
                if specification.interval != .none {
                    columns.append(Self.column("\(name) · верхняя граница", value?.upper.map { $0 * scale }))
                }
                return columns
            }
        }

        private static func column(_ name: String, _ value: Double?) -> Column {
            Column(id: "", name: name, kind: .numeric, values: [value.map(Cell.number) ?? .missing])
        }
    }

    public static let title = "Непараметрическая пригодность"

    public static func fit(_ columns: [Column], options: Options,
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid else {
            throw SigmaError.invalid("Укажите хотя бы одну границу спецификации. Проверьте границы, допуск и уровень доверия.")
        }
        guard !columns.isEmpty, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Выберите числовые столбцы измерений.")
        }
        var data: [Double?] = []
        for column in columns {
            try cancellation()
            guard column.dataRowCount <= WorkbookReading.maxCells - data.count else { throw Statistics.rangeError }
            data.append(contentsOf: column.sampleNumbers)
        }
        let sorted = try Statistics.observations(data).sorted()
        try cancellation()
        let count = sorted.count
        let (mean, residual) = try Statistics.sampleCenter(sorted)
        let stdev = try Statistics.sampleDeviation(sorted, center: mean, residual: residual)
        // (n+1)Φ(-tolerance/2) - 1 is the zero-based lower percentile rank.
        // Skip the series when both tails are safely clamped at the endpoints.
        let half = options.tolerance / 2
        let midpoint = Double(count + 1) / 2
        var position = Statistics.Expansion()
        if erfc(half / sqrt(2)) * midpoint >= 0.5 {
            let area = try MedianInterval.centralNormalArea(distance: half, n: 1)
            position.add(midpoint - 1)
            for part in area.parts { position.addProduct(-part, midpoint) }
        }
        var i = max(0, Int(position.leading))
        if position.leading <= 0 {
            position = Statistics.Expansion()
        } else {
            position.add(-Double(i))
            if position.leading < 0 { i -= 1; position.add(1) }
        }

        // Scale each interpolation locally. An unrelated large observation
        // must not round a subnormal percentile before the capability ratio.
        typealias Point = (sum: Statistics.MeanResidual, unit: Double)
        func quantile(_ a: Double, _ b: Double, _ weights: [Double]) -> Point {
            let magnitude = weights.isEmpty ? abs(a) : max(abs(a), abs(b))
            let unit = magnitude < 0x1p-512 ? 0x1p-512 : 1.0
            var sum = Statistics.MeanResidual()
            sum.add(a / unit, times: 2)
            for weight in weights {
                sum.add(a / unit, times: -2 * weight)
                sum.add(b / unit, times: 2 * weight)
            }
            return (sum, unit)
        }
        let median = quantile(sorted[(count - 1) / 2], sorted[count / 2], [0.5])
        let low = quantile(sorted[i], sorted[i + 1], position.parts)
        let high = quantile(sorted[count - 1 - i], sorted[count - 2 - i], position.parts)
        func difference(_ a: Point, _ b: Point) -> NormalCapability.Distance {
            let unit = max(a.unit, b.unit)
            var delta = Statistics.MeanResidual()
            delta.add(a.sum, times: a.unit / unit)
            delta.add(b.sum, times: -b.unit / unit)
            let result = delta.distance
            return (result.shift + unit.exponent, result.high, result.low)
        }
        let lower = options.lower.map { quantile($0, $0, []) }
        let upper = options.upper.map { quantile($0, $0, []) }
        let cnpl = lower.flatMap { index(difference(median, $0), difference(median, low)) }
        let cnpu = upper.flatMap { index(difference($0, median), difference(high, median)) }
        let cnp = lower.flatMap { a in upper.flatMap { index(difference($0, a), difference(high, low)) } }
        func measurement(_ q: Point) throws -> Double {
            try NormalCapability.index(q.sum.distance, sigma: 2, divisor: 1 / q.unit)
        }
        let cnpk = [cnpl, cnpu].compactMap { $0 }.min()
        let below = options.lower.map { limit in sorted.prefix(while: { $0 < limit }).count }
        let above = options.upper.map { limit in sorted.reversed().prefix(while: { $0 > limit }).count }
        let outside = (below ?? 0) + (above ?? 0)
        let bins = try Statistics.histogram(data)
        try cancellation()
        return Result(options: options, inputs: columns.map(\.name), count: count, missing: data.count - count,
                      mean: mean, median: try measurement(median), stdev: stdev,
                      lowerPercentile: try measurement(low), upperPercentile: try measurement(high),
                      cnp: cnp, cnpl: cnpl, cnpu: cnpu, cnpk: cnpk,
                      below: below.map { Performance(count: $0, n: count, options: options) },
                      above: above.map { Performance(count: $0, n: count, options: options) },
                      outside: Performance(count: outside, n: count, options: options), bins: bins)
    }

    private static func index(_ numerator: NormalCapability.Distance, _ spread: NormalCapability.Distance) -> Double? {
        guard spread.high > 0 else { return nil }
        if numerator.high == 0 { return 0 }
        let a = numerator.high.significand, b = spread.high.significand
        let q = a / b
        let low = (numerator.high < 0 ? -numerator.low : numerator.low) / numerator.high.binade
        let tail = spread.low / spread.high.binade
        let error = a.addingProduct(-q, b) + low - q * tail
        var rounded = q + error / b

        // The correction itself can round to half a step. Compare the
        // original numerator to the exact midpoint times the full divisor.
        var gap = Statistics.Expansion()
        gap.add(a)
        gap.add(low)
        gap.addProduct(-rounded, b)
        gap.addProduct(-rounded, tail)
        if gap.leading != 0 {
            let below = gap.leading < 0
            let neighbor = below ? rounded.nextDown : rounded.nextUp
            let halfStep = (neighbor - rounded) / 2
            gap.addProduct(-halfStep, b)
            gap.addProduct(-halfStep, tail)
            if gap.leading == 0 ? rounded.bitPattern & 1 == 1 : (gap.leading < 0) == below {
                rounded = neighbor
            }
        }
        let shift = numerator.high.exponent + numerator.shift - spread.high.exponent - spread.shift
        let value = Double(sign: numerator.high.sign, exponent: shift, significand: rounded)
        return value.isFinite ? value : nil
    }
}

extension NonparametricCapability.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        let measurements: [(String, Double?)] = [
            ("Наблюдения", Double(count)), ("Пропуски", Double(missing)), ("Среднее", mean), ("Медиана", median),
            ("Станд. отклонение", stdev), ("LSL", options.lower), ("USL", options.upper), ("Цель", options.target),
            ("Допуск, σ", options.tolerance), ("Нижний процентиль", lowerPercentile), ("Верхний процентиль", upperPercentile)
        ]
        let indices = zip(options.naming.indexNames, [cnp, cnpl, cnpu, cnpk])
        var headers = ["Группа", "Число", options.units]
        let level = String(format: "%.15g%%", options.confidence * 100)
        if options.interval == .twoSided { headers.append("Нижняя " + level) }
        if options.interval != .none { headers.append("Верхняя " + level) }
        let groups: [(String, NonparametricCapability.Performance?)] = [
            ("Ниже LSL", below), ("Выше USL", above), ("Всего", outside)
        ]
        let rows: [[Cell]] = groups.map { title, value in
            func scaled(_ rate: Double?) -> Cell { number(rate.map { $0 * options.performanceScale }) }
            var row: [Cell] = [.text(title), number(value.map { Double($0.count) }), scaled(value?.proportion)]
            if options.interval == .twoSided { row.append(scaled(value?.lower)) }
            if options.interval != .none { row.append(scaled(value?.upper)) }
            return row
        }
        return [.init(section: nil, title: "Данные процесса", headers: ["Показатель", "Значение"],
                      rows: measurements.map { [.text($0.0), number($0.1)] }),
                .init(section: nil, title: "Общая пригодность", headers: ["Индекс", "Оценка"],
                      rows: indices.map { [.text($0.0), number($0.1)] }),
                .init(section: nil, title: "Изделия вне допуска", headers: headers, rows: rows)]
    }
}
