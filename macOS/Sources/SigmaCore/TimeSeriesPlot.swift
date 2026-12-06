import Foundation

public enum TimeSeriesPlot {
    public static let areaTitle = "Диаграмма с областями"

    public enum Layout: String, CaseIterable, Codable, Sendable {
        case separate, overlay, panels

        public var label: String {
            switch self {
            case .separate: "Отдельные графики"
            case .overlay: "На одном графике"
            case .panels: "Панели с общей осью времени"
            }
        }
    }

    public struct SecondaryAxis: Codable, Equatable, Sendable {
        public var columnIDs: [String]
        public var title: String?
        public var references: [Double]

        public init(columnIDs: [String], title: String? = nil, references: [Double] = []) {
            self.columnIDs = columnIDs
            self.title = title
            self.references = references
        }

        func valid(for seriesIDs: Set<String>) -> Bool {
            let selected = Set(columnIDs)
            return !selected.isEmpty && selected.count == columnIDs.count
                && selected.isStrictSubset(of: seriesIDs) && references.count <= 2_048
                && references.allSatisfy(\.isFinite)
        }
    }

    public struct Smoothing: Sendable {
        public let options: Lowess.Options
        public let grouping: [Column]

        public init(options: Lowess.Options = .init(), grouping: [Column] = []) {
            self.options = options
            self.grouping = grouping
        }
    }

    public struct Smoother: Codable, Equatable, Sendable {
        public let options: Lowess.Options
        public let grouping: [String]
        public let groupIDs: [Int]?
        public let values: [[Double?]]
        public let interpolated: Bool

        func valid(rowCount: Int, seriesCount: Int) -> Bool {
            options.valid && grouping.count <= 3 && values.count == seriesCount
                && values.allSatisfy { $0.count == rowCount && $0.allSatisfy { $0?.isFinite ?? true } }
                && (groupIDs == nil ? grouping.isEmpty
                    : !grouping.isEmpty && groupIDs?.count == rowCount
                        && (groupIDs?.allSatisfy { (0..<rowCount).contains($0) } ?? false))
        }
    }

    public enum SmoothOutput: String, Sendable {
        case fits = "FITS", residuals = "RESIDUALS"

        public var label: String { self == .fits ? "Сглаженные значения" : "Остатки" }
    }

    public struct AreaOptions: Codable, Equatable, Sendable {
        public var orderByVariation = false
        public var separatePanels = false
        public var lowerY: Double?
        public var upperY: Double?
        public var fillColors: [Int] = []
        public var edgeColors: [Int] = []
        public var edgeWidths: [Double] = []

        public init() {}

        fileprivate func isValid(seriesCount: Int) -> Bool {
            [fillColors.count, edgeColors.count, edgeWidths.count].allSatisfy { $0 <= seriesCount }
                && (fillColors + edgeColors).allSatisfy(BubblePlot.validColor)
                && edgeWidths.allSatisfy { $0.isFinite && $0 > 0 }
                && (lowerY?.isFinite ?? true) && (upperY?.isFinite ?? true)
                && (lowerY ?? -.infinity) < (upperY ?? .infinity)
        }
    }

    public struct AreaBand: Equatable, Sendable {
        public let base: Double
        public let total: Double
    }

    public struct Options: Codable, Equatable, Sendable {
        public var layout: Layout = .separate
        public var timeAxis = TimeSeriesAxis.Settings()
        public var connect = true
        public var symbols = true
        public var project = false
        public var preserveGaps = false
        public var omitMissingGroups = false
        public var commonY = false
        public var showLegend = true
        public var showFrame = true
        public var xGrid = false
        public var yGrid = true
        public var xReferences: [Double] = []
        public var yReferences: [Double] = []
        public var title = "График временного ряда"
        public var windowTitle: String?
        public var subtitle: String?
        public var footnote: String?
        public var xTitle: String?
        public var yTitle: String?
        public var secondaryY: SecondaryAxis?
        public var categoricalLinePlot: Bool?
        public var seriesLegendTitle: String?
        public var area: AreaOptions?

        public init() {}

        fileprivate var valid: Bool {
            xReferences.count <= 2_048 && yReferences.count <= 2_048
                && xReferences.allSatisfy(\.isFinite) && yReferences.allSatisfy(\.isFinite)
        }
    }

    public struct Facet: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let rows: [Int]
    }

    public struct Subset: Sendable {
        public let include: Bool
        public let rows: Set<Int>

        public init(include: Bool, rows: Set<Int>) {
            self.include = include
            self.rows = rows
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let rowCount: Int
        public let series: [Column]
        public let grouping: [String]
        public let groupNames: [String]
        public let groupIDs: [Int]?
        public let facets: [Facet]
        public let smoothers: [Smoother]?

        public var usesOriginalIndex: Bool {
            options.preserveGaps || facets.count > 1 || facets.first?.title.isEmpty == false
        }

        public var supportsBrushing: Bool {
            options.area == nil && options.categoricalLinePlot != true && (options.connect || options.symbols || options.project)
        }

        public func observedRows(in panels: [Facet], series indices: [Int]) -> IndexSet {
            guard supportsBrushing else { return [] }
            let values = indices.map { series[$0].values }
            var rows = IndexSet()
            for panel in panels {
                for row in panel.rows where values.contains(where: { row < $0.count && $0[row].number != nil }) {
                    rows.insert(row + 1)
                }
            }
            return rows
        }

        public func usesSecondaryScale(_ index: Int) -> Bool {
            options.secondaryY?.columnIDs.contains(series[index].id) ?? false
        }

        public func areaBands(at row: Int) -> [AreaBand?] {
            guard options.area != nil, (0..<rowCount).contains(row) else { return [] }
            var bands = Array<AreaBand?>(repeating: nil, count: series.count)
            var total = 0.0
            for index in series.indices.reversed() {
                let values = series[index].values
                guard values.indices.contains(row), let amount = values[row].number else { break }
                let base = total
                total += amount
                bands[index] = AreaBand(base: base, total: total)
            }
            return bands
        }

        public func yDomain(indices: [Int], facet: Facet, secondary: Bool) -> ClosedRange<Double>? {
            let selected = (options.commonY ? Array(series.indices) : indices)
                .filter { usesSecondaryScale($0) == secondary }
            guard !selected.isEmpty else { return nil }
            let rows = options.commonY ? facets.flatMap(\.rows) : facet.rows
            var lower = Double.infinity, upper = -Double.infinity
            func include(_ value: Double) {
                lower = min(lower, value)
                upper = max(upper, value)
            }
            if options.area != nil {
                for row in rows {
                    for band in areaBands(at: row).compactMap({ $0 }) {
                        include(band.base)
                        include(band.total)
                    }
                }
            } else {
                for index in selected {
                    let original = series[index].values
                    for row in rows {
                        if options.connect || options.symbols || options.project,
                           row < original.count, let value = original[row].number {
                            include(value)
                        }
                        for smoother in smoothers ?? [] {
                            if let value = smoother.values[index][row] { include(value) }
                        }
                    }
                }
            }
            guard lower.isFinite, upper.isFinite else { return nil }
            let references = secondary ? options.secondaryY?.references ?? [] : options.yReferences
            for value in references { include(value) }
            lower = options.area?.lowerY ?? lower
            upper = options.area?.upperY ?? upper
            guard lower <= upper else { return nil }
            return lower...upper
        }

        public func output(for smoother: Int, statistic: SmoothOutput) throws -> [Column] {
            guard let smoothers, smoothers.indices.contains(smoother) else {
                throw SigmaError.invalid("Выберите рассчитанное сглаживание LOWESS.")
            }
            return try series.enumerated().map { index, column in
                let fitted = smoothers[smoother].values[index]
                let cells = try fitted.enumerated().map { (row, value) -> Cell in
                    guard let value else { return .missing }
                    if statistic == .fits { return .number(value) }
                    guard row < column.values.count, let actual = column.values[row].number else { return .missing }
                    let residual = actual - value
                    guard residual.isFinite else { throw Statistics.rangeError }
                    return .number(residual)
                }
                return Column(id: statistic.rawValue + column.id, name: "\(column.name) · \(statistic.label)",
                              kind: statistic == .fits ? column.kind : .numeric,
                              values: cells, storedRowCount: column.values.count,
                              dateDisplay: statistic == .fits ? column.dateDisplay : nil)
            }
        }

        public func report(in sheet: Worksheet, sourceColumns: [String]? = nil) -> AnalysisRun {
            var parameters = grouping.isEmpty ? [] : ["Группировка · " + grouping.joined(separator: ", ")]
            if smoothers?.contains(where: \.interpolated) == true {
                parameters.append("LOWESS с интерполяцией между локальными оценками")
            }
            var run = AnalysisRun(title: options.windowTitle ?? options.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: series.map(\.name),
                                  parameters: parameters, metrics: [], timeSeriesPlot: self)
            run.minitabSourceColumns = sourceColumns
            return run
        }

        func validate() throws {
            let invalid = SigmaError.invalid("Повреждён график временного ряда.")
            let smootherCount = smoothers?.count ?? 0
            guard rowCount > 0, (1...2_048).contains(series.count), smootherCount <= 16,
                  rowCount <= WorkbookReading.maxCells / series.count / (smootherCount + 1),
                  options.valid, options.connect || options.symbols || options.project || smootherCount > 0 || options.area != nil,
                  (options.secondaryY == nil || options.layout == .overlay),
                  options.secondaryY?.valid(for: Set(series.map(\.id))) ?? true,
                  smoothers?.allSatisfy({ $0.valid(rowCount: rowCount, seriesCount: series.count) }) ?? true, options.timeAxis.isValid(observations: rowCount, through: rowCount),
                  Set(series.map(\.id)).count == series.count, series.allSatisfy({ column in
                      column.kind != .text && (column.dateDisplay == nil || column.kind == .dateSerial)
                          && column.values.count <= rowCount && column.values.contains(where: { $0.number != nil })
                          && column.values.allSatisfy({ $0 == .missing || ($0.number?.isFinite ?? false) })
                  }), grouping.count <= 3, groupNames.count <= rowCount, !facets.isEmpty else { throw invalid }
            if let groupIDs {
                guard !grouping.isEmpty, groupIDs.count == rowCount, groupIDs.allSatisfy({ groupNames.indices.contains($0) }) else { throw invalid }
            } else {
                guard grouping.isEmpty, groupNames.isEmpty else { throw invalid }
            }
            var seen = Set<Int>()
            for (id, facet) in facets.enumerated() {
                guard facet.id == id, !facet.rows.isEmpty else { throw invalid }
                var prior = -1
                for row in facet.rows {
                    guard row > prior, row < rowCount, seen.insert(row).inserted else { throw invalid }
                    prior = row
                }
            }
            try validateAreaStack()
        }

        fileprivate func validateAreaStack(cancellation: () throws -> Void = {}) throws {
            guard let area = options.area else { return }
            guard area.isValid(seriesCount: series.count), options.layout == .overlay, options.secondaryY == nil,
                  grouping.isEmpty, smoothers?.isEmpty != false, series.allSatisfy({ $0.values.count == rowCount }) else {
                throw SigmaError.invalid("Проверьте длины рядов, шкалу и параметры ARGRAPH.")
            }
            var found = false
            for facet in facets {
                for row in facet.rows {
                    if row.isMultiple(of: 256) { try cancellation() }
                    for band in areaBands(at: row).compactMap({ $0 }) {
                        guard band.total.isFinite, band.total != WorkbookReading.minitabMissingNumber else { throw Statistics.rangeError }
                        found = true
                    }
                }
            }
            guard found else { throw SigmaError.invalid("В выбранных строках ARGRAPH нет значений нижнего ряда.") }
        }
    }

    public static func build(_ columns: [Column], options settings: Options = .init(), grouping: [Column] = [],
                             panels: [Column] = [], subset: Subset? = nil, smoothing: [Smoothing] = [],
                             cancellation: () throws -> Void = {}) throws -> Result {
        let count = columns.map(\.dataRowCount).max() ?? 0
        let seriesIDs = Set(columns.map(\.id))
        guard count > 0, (1...2_048).contains(columns.count), smoothing.count <= 16,
              count <= WorkbookReading.maxCells / columns.count / (smoothing.count + 1),
              settings.valid, seriesIDs.count == columns.count,
              settings.connect || settings.symbols || settings.project || !smoothing.isEmpty || settings.area != nil else {
            throw SigmaError.invalid("Выберите ряды и параметры графика.")
        }
        if let secondary = settings.secondaryY {
            guard settings.layout == .overlay, secondary.valid(for: seriesIDs) else {
                throw SigmaError.invalid("Дополнительная шкала Y требует общего графика и хотя бы по одному ряду на каждой оси.")
            }
        }
        guard smoothing.allSatisfy({ $0.options.valid }) else {
            throw SigmaError.invalid("Для LOWESS укажите долю от 0 до 1 и число шагов от 0 до 10.")
        }
        let inputsValid = ([grouping, panels] + smoothing.map(\.grouping)).allSatisfy { list in
            list.count <= 3 && Set(list.map(\.id)).count == list.count
                && list.allSatisfy { column in
                    column.dataRowCount == count && column.values.count >= count
                        && column.values.prefix(count).allSatisfy { $0.number?.isFinite ?? true }
                }
        }
        guard inputsValid else { throw SigmaError.invalid("Выберите до трёх разных столбцов групп и панелей длиной с исходный ряд.") }
        if let subset, !subset.rows.allSatisfy({ (1...count).contains($0) }) {
            throw SigmaError.invalid("Указанные номера строк выходят за границы временного ряда.")
        }
        var options = settings
        options.timeAxis = try settings.timeAxis.snapshot(observations: count, through: count)
        if options.area != nil, options.yTitle == nil { options.yTitle = "Значение" }
        var series = try columns.map { column in
            try cancellation()
            guard column.kind != .text, column.dataRowCount <= column.values.count else {
                throw SigmaError.invalid("Для графика выберите числовые столбцы или столбцы дат и времени.")
            }
            let values = column.values.prefix(column.dataRowCount)
            guard values.contains(where: { $0.number != nil }),
                  values.allSatisfy({ $0 == .missing || ($0.number?.isFinite ?? false) }) else {
                throw SigmaError.invalid("Проверьте числовые значения в столбце «\(column.name)».")
            }
            return Column(id: column.id, name: column.name, kind: column.kind, values: Array(values),
                          storedRowCount: settings.categoricalLinePlot == true ? values.count : nil, dateDisplay: column.dateDisplay)
        }
        if settings.area?.orderByVariation == true {
            let deviations = try series.map { column -> Double in
                try cancellation()
                let values = column.values.compactMap(\.number)
                guard values.count > 1, let maximum = values.lazy.map(abs).max(), maximum > 0 else { return 0 }
                let scaled = values.map { $0 / maximum }
                let deviation = sqrt(try Statistics.sampleVariance(scaled, center: Statistics.center(scaled))) * maximum
                guard deviation.isFinite else { throw Statistics.rangeError }
                return deviation
            }
            series = series.indices.sorted { deviations[$0] == deviations[$1] ? $0 < $1 : deviations[$0] > deviations[$1] }
                .map { series[$0] }
        }

        var identities: [[Cell]: Int] = [:]
        var groupIDs: [Int]? = grouping.isEmpty ? nil : []
        var panelRows: [[Cell]: [Int]] = [:]
        for row in 0..<count {
            if row.isMultiple(of: 1024) { try cancellation() }
            let category = grouping.map { $0.values[row] }
            if groupIDs != nil {
                let id = identities[category] ?? identities.count
                identities[category] = id
                groupIDs?.append(id)
            }
            if let subset, subset.rows.contains(row + 1) != subset.include { continue }
            let key = panels.map { $0.values[row] }
            if options.omitMissingGroups, category.contains(.missing) || key.contains(.missing) { continue }
            panelRows[key, default: []].append(row)
        }
        guard !panelRows.isEmpty else { throw SigmaError.invalid("После отбора не осталось строк для графика.") }
        let orderedGroups = orderedKeys(identities.keys, by: grouping)
        if let assignments = groupIDs {
            var ranks = Array(repeating: 0, count: orderedGroups.count)
            for (rank, key) in orderedGroups.enumerated() { ranks[identities[key]!] = rank }
            groupIDs = assignments.map { ranks[$0] }
        }
        let groups = orderedGroups.map { label($0, in: grouping) }
        let facets = orderedKeys(panelRows.keys, by: panels).enumerated().map { index, key in
            Facet(id: index, title: label(key, in: panels), rows: panelRows[key]!)
        }
        let smoothers = try smoothing.map {
            try smooth($0, series: series, facets: facets, rowCount: count, options: options,
                       originalIndex: options.preserveGaps || !panels.isEmpty, cancellation: cancellation)
        }
        let result = Result(options: options, rowCount: count, series: series, grouping: grouping.map(\.name),
                            groupNames: groups, groupIDs: groupIDs, facets: facets,
                            smoothers: smoothers.isEmpty ? nil : smoothers)
        try result.validateAreaStack(cancellation: cancellation)
        return result
    }

    private static func orderedKeys(_ keys: some Collection<[Cell]>, by columns: [Column]) -> [[Cell]] {
        let ranks = columns.map {
            Dictionary(($0.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        }
        return keys.sorted { left, right in
            guard let index = left.indices.first(where: { left[$0] != right[$0] }) else { return false }
            let a = left[index], b = right[index]
            if a == .missing || b == .missing { return a != .missing }
            let first = ranks[index][a] ?? Int.max, second = ranks[index][b] ?? Int.max
            return first == second ? Cell.levelPrecedes(a, b) : first < second
        }
    }

    private static func smooth(_ spec: Smoothing, series: [Column], facets: [Facet], rowCount: Int, options: Options,
                               originalIndex: Bool,
                               cancellation: () throws -> Void) throws -> Smoother {
        var groups: [Int]?
        if !spec.grouping.isEmpty {
            var ids: [[Cell]: Int] = [:]
            var assignments: [Int] = []
            assignments.reserveCapacity(rowCount)
            for row in 0..<rowCount {
                if row.isMultiple(of: 1024) { try cancellation() }
                let key = spec.grouping.map { $0.values[row] }
                let id = ids[key] ?? ids.count
                ids[key] = id
                assignments.append(id)
            }
            groups = assignments
        }
        var interpolated = false
        let values = try series.map { column in
            var result = [Double?](repeating: nil, count: rowCount)
            for facet in facets {
                var buckets: [Int: [(row: Int, x: Int, y: Double)]] = [:]
                for (position, row) in facet.rows.enumerated() where row < column.values.count {
                    if position.isMultiple(of: 1024) { try cancellation() }
                    guard let value = column.values[row].number else { continue }
                    if options.omitMissingGroups, spec.grouping.contains(where: { $0.values[row] == .missing }) { continue }
                    buckets[groups?[row] ?? 0, default: []].append((row, originalIndex ? row : position, value))
                }
                for points in buckets.values {
                    try cancellation()
                    let fit = try Lowess.fit(points.map(\.y), positions: points.map(\.x), options: spec.options,
                                             cancellation: cancellation)
                    interpolated = interpolated || fit.interpolated
                    for (point, estimate) in zip(points, fit.values) { result[point.row] = estimate }
                }
            }
            return result
        }
        return Smoother(options: spec.options, grouping: spec.grouping.map(\.name), groupIDs: groups,
                        values: values, interpolated: interpolated)
    }

    private static func label(_ key: [Cell], in columns: [Column]) -> String {
        zip(columns, key).map { $0.displayText(for: $1) }.joined(separator: " / ")
    }
}
