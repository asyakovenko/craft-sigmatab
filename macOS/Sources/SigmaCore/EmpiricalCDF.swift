import Foundation

public struct EmpiricalCDF {
    public enum Scale: String { case percent = "PERCENT", probability = "PROBABILITY" }

    public struct Point {
        public let x: Double
        public let probability: Double
        public let sourceRows: [Int]

        public init(x: Double, probability: Double, sourceRows: [Int] = []) {
            self.x = x
            self.probability = probability
            self.sourceRows = sourceRows
        }
    }

    public enum ReferenceLabels: Int { case hidden, both, value, probability }

    public struct Reference {
        public let point: Point
        public let labels: ReferenceLabels
    }

    struct ReferenceRequest {
        let values: [Double]
        var dataValues = false
        var labels = ReferenceLabels.both
    }

    public struct Summary {
        public let count: Int
        public let mean: Double
        public let standardDeviation: Double
    }

    public struct Series {
        public let name: String
        public let points: [Point]
        public let fit: [Point]
        public let references: [Reference]
        public let summary: Summary?
        public internal(set) var stepDomain: ClosedRange<Double>? = nil

        public func hasCompleteSourceRows(maxRow: Int? = nil) -> Bool {
            var seen = Set<Int>()
            for point in points {
                guard !point.sourceRows.isEmpty else { return false }
                for row in point.sourceRows {
                    guard row > 0, maxRow.map({ row <= $0 }) ?? true, seen.insert(row).inserted else { return false }
                }
            }
            return true
        }
    }

    static func automaticXDomain(_ series: [Series]) -> ClosedRange<Double> {
        let low = series.flatMap { [$0.points.first?.x, $0.fit.first?.x].compactMap { $0 } }.min() ?? 0
        let high = series.flatMap { [$0.points.last?.x, $0.fit.last?.x].compactMap { $0 } }.max() ?? 0
        let padding = high > low ? (high / 25 - low / 25) : max(abs(low) / 25, 0.04)
        let lower = (low - padding).isFinite ? low - padding : low
        let upper = (high + padding).isFinite ? high + padding : high
        return lower...upper
    }

    enum Fit {
        case normal, other(CapabilityDistribution)
    }

    private struct Observation {
        var weight = 0
        var rows: [Int] = []
    }

    private struct SeriesOrigin {
        let column: String
        let groups: [(id: String, value: Cell)]
        let frequency: String?
    }

    private let seriesOrigins: [SeriesOrigin]?
    public let sourceMetadataValid: Bool

    public let scale: Scale
    public let series: [Series]
    public let graphTitle: String?
    public let subtitles: [String]
    public let footnotes: [String]
    public let xAxisLabel: String?
    public let yAxisLabel: String?
    public let xDateDisplay: Column.DateDisplay?
    private let xDateFormat: [UInt32]?

    public func dateText(_ value: Double) -> String? {
        guard let display = xDateDisplay else { return nil }
        if display == .date, let words = xDateFormat,
           let text = WorksheetDates.calendarDate(value, format: words) { return text }
        if display == .dateTime, let words = xDateFormat,
           let text = WorksheetDates.importedDateTime(value, format: words) { return text }
        if display == .time, let words = xDateFormat,
           let text = WorksheetDates.importedClock(value, format: words) { return text }
        if let words = xDateFormat,
           let text = WorksheetDates.importedDuration(value, display: display, format: words) { return text }
        return Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: display).displayText(for: .number(value))
    }
    public let xReferenceLines: [Double]
    public let yReferenceLines: [Double]
    public let majorGrid: Bool
    public let noFrame: Bool
    public let xDomain: ClosedRange<Double>
    public let yDomain: ClosedRange<Double>
    public let xTicks: [Double]?
    public let yTicks: [Double]?
    public let xMajorTickCount: Int?
    public let yMajorTickCount: Int?
    public let xMinorTickCount: Int?
    public let yMinorTickCount: Int?
    public let xMinorGrid: Bool
    public let yMinorGrid: Bool
    public let xLowDisplay: MarginalPlot.AxisDisplay?
    public let xHighDisplay: MarginalPlot.AxisDisplay?
    public let yLowDisplay: MarginalPlot.AxisDisplay?
    public let yHighDisplay: MarginalPlot.AxisDisplay?

    public func matchesSourceValues(run: AnalysisRun, sheet: Worksheet) -> Bool? {
        guard sourceMetadataValid else { return false }
        guard run.worksheetID == nil || run.worksheetID == sheet.id else { return false }
        func includes(_ frequency: Column?, at index: Int) -> Bool {
            guard let frequency else { return true }
            guard frequency.values.indices.contains(index), let value = frequency.values[index].number,
                  let integer = Int(exactly: value) else { return false }
            return (1...9_007_199_254_740_991).contains(integer)
        }
        if let origins = seriesOrigins {
            var archivedFrequency: Column?
            if origins.first?.frequency == nil {
                guard let lines = run.minitabCommandLines else { return nil }
                switch SessionCommands.archivedECDFFrequency(lines, sheet: sheet, sourceColumns: run.minitabSourceColumns) {
                case .none: break
                case .column(let column, _): archivedFrequency = column
                case .unresolved: return nil
                }
            }
            var seen: [String: Set<Int>] = [:]
            for (series, origin) in zip(series, origins) {
                guard let column = sheet.columns.first(where: { $0.id == origin.column }) else { return false }
                let frequency = origin.frequency.flatMap { id in sheet.columns.first { $0.id == id } } ?? archivedFrequency
                guard origin.frequency == nil || frequency != nil else { return false }
                let groups = origin.groups.compactMap { group -> (Column, Cell)? in
                    sheet.columns.first(where: { $0.id == group.id }).map { ($0, group.value) }
                }
                guard groups.count == origin.groups.count else { return false }
                for point in series.points {
                    for row in point.sourceRows {
                        let index = row - 1
                        guard seen[origin.column, default: []].insert(row).inserted,
                              column.values.indices.contains(index), column.values[index].number == point.x,
                              includes(frequency, at: index),
                              groups.allSatisfy({ column, value in
                                  (column.values.indices.contains(index) ? column.values[index] : .missing) == value
                              }) else { return false }
                    }
                }
            }
            return true
        }
        guard !run.inputs.isEmpty, let ids = run.minitabSourceColumns, ids.count >= run.inputs.count else { return nil }
        let columns = ids.prefix(run.inputs.count).compactMap { id in sheet.columns.first { $0.id == id } }
        guard columns.count == run.inputs.count else { return false }
        guard let lines = run.minitabCommandLines else { return nil }
        let frequency: Column?
        let grouped: Bool
        switch SessionCommands.archivedECDFFrequency(lines, sheet: sheet, sourceColumns: ids) {
        case .none(let value): frequency = nil; grouped = value
        case .column(let column, let value): frequency = column; grouped = value
        case .unresolved: return nil
        }
        let matches = series.allSatisfy { series in
            columns.contains { column in
                series.points.allSatisfy { point in
                    point.sourceRows.allSatisfy { row in
                        let index = row - 1
                        return column.values.indices.contains(index) && column.values[index].number == point.x
                            && includes(frequency, at: index)
                    }
                }
            }
        }
        guard matches else { return false }
        return grouped ? nil : true
    }

    private static let pointColumns = ["Значение", "Накопленная вероятность"]
    private static let linkedPointColumns = pointColumns + ["Строки листа"]
    private static let prefix = "Эмпирическая функция распределения"
    private static let fitSection = "Теоретическая функция распределения"
    private static let referenceSection = "Процентильные линии ECDF"
    private static let summarySection = "Параметры нормальной кривой ECDF"
    private static let stepDomainSection = "Границы ступеней ECDF"
    private static let axisLabelSection = "Подписи ECDF"
    private static let annotationSection = "Дополнительные подписи ECDF"
    private static let referenceLineSection = "Опорные линии ECDF"
    private static let gridSection = "Сетка ECDF"
    private static let frameSection = "Рамка ECDF"
    private static let scaleSection = "Шкалы ECDF"
    private static let tickSections = ["Деления X ECDF", "Деления Y ECDF"]
    private static let tickCountSection = "Число делений ECDF"
    private static let minorSection = "Дополнительная сетка ECDF"
    private static let displaySection = "Стороны шкал ECDF"
    private static let originSection = "Источники рядов ECDF"
    private static let dateSection = "Формат даты X ECDF"
    private static let panelSection = "Панель ECDF"
    private static let panelHeaders = ["Номер", "Строки", "Столбцы", "Отступ"]
    private static let originHeaders = ["Ряд", "Столбец", "Группа 1", "Уровень 1", "Группа 2", "Уровень 2", "Группа 3", "Уровень 3"]
    private static let panelOriginHeaders = originHeaders + ["Группа 4", "Уровень 4", "Группа 5", "Уровень 5", "Группа 6", "Уровень 6"]
    private static let summaryHeaders = ["N", "Среднее", "Стандартное отклонение"]
    private static let referenceHeaders = pointColumns + ["Подписи"]

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == fitSection || table.section == referenceSection || table.section == summarySection || table.section == stepDomainSection || table.section == axisLabelSection || table.section == annotationSection || table.section == referenceLineSection || table.section == gridSection || table.section == frameSection || table.section == scaleSection || table.section == tickCountSection || table.section == minorSection || table.section == displaySection || table.section == originSection || table.section == dateSection || table.section == panelSection || tickSections.contains(table.section ?? "")
            || Scale.allSections.contains(table.section ?? "")
    }

    public struct Panel {
        public let range: Range<Int>
        public let name: String
        public let layout: MinitabProjectGraph.IndividualValuePlot.PanelLayout
        public let plot: EmpiricalCDF
    }

    public static func isPanelTable(_ table: MinitabProjectTable) -> Bool { table.section == panelSection }

    public static func panels(in tables: [MinitabProjectTable]) -> [Panel] {
        let starts = tables.indices.filter { isPanelTable(tables[$0]) }
        guard starts.first == 0, (1...1024).contains(starts.count) else { return [] }
        var result: [Panel] = []
        for (index, bounds) in zip(starts, Array(starts.dropFirst()) + [tables.count]).enumerated() {
            let (start, end) = bounds
            let marker = tables[start]
            guard let name = marker.title, marker.headers == panelHeaders, marker.rows.count == 1,
                  let row = marker.rows.first, row.count == 4, row[0].number == Double(index),
                  let plot = Self(tables: Array(tables[(start + 1)..<end])) else { return [] }
            let rows = row[1].number.flatMap(Int.init(exactly:)), columns = row[2].number.flatMap(Int.init(exactly:))
            guard (row[1] == .missing || rows != nil), (row[2] == .missing || columns != nil),
                  row[3] == .missing || row[3].number?.isFinite == true else { return [] }
            let layout = MinitabProjectGraph.IndividualValuePlot.PanelLayout(rows: rows, columns: columns, margin: row[3].number)
            guard layout.isValid(for: starts.count), result.first.map({
                $0.layout == layout && $0.plot.graphTitle == plot.graphTitle
                    && $0.plot.subtitles == plot.subtitles && $0.plot.footnotes == plot.footnotes
            }) ?? true else { return [] }
            result.append(.init(range: start..<end, name: name, layout: layout, plot: plot))
        }
        return result
    }

    static func panelMarker(index: Int, name: String, layout: MinitabProjectGraph.IndividualValuePlot.PanelLayout) -> MinitabProjectTable {
        .init(section: panelSection, title: name, headers: panelHeaders,
              rows: [[.number(Double(index)), layout.rows.map { .number(Double($0)) } ?? .missing,
                      layout.columns.map { .number(Double($0)) } ?? .missing, layout.margin.map(Cell.number) ?? .missing]])
    }

    static func settingScaleLimits(_ limits: [Double?], in tables: [MinitabProjectTable]) throws -> [MinitabProjectTable] {
        guard limits.count == 4, EmpiricalCDF(tables: tables) != nil else { throw Statistics.rangeError }
        var output = tables.filter { $0.section != scaleSection }
        if limits.contains(where: { $0 != nil }) {
            output.append(.init(section: scaleSection, title: nil, headers: ["X от", "X до", "Y от", "Y до"],
                                rows: [limits.map { $0.map(Cell.number) ?? .missing }]))
        }
        guard EmpiricalCDF(tables: output) != nil else { throw SigmaError.invalid("Проверьте общие границы шкал ECDF.") }
        return output
    }

    private static func origins(_ table: MinitabProjectTable, count: Int) -> [SeriesOrigin]? {
        let hasFrequency = table.headers.last == "Частота"
        let headers = hasFrequency ? Array(table.headers.dropLast()) : table.headers
        guard table.title == nil, (headers == originHeaders || headers == panelOriginHeaders), table.rows.count == count else { return nil }
        var result: [SeriesOrigin] = [], combinations = Set<[Cell]>()
        for (index, row) in table.rows.enumerated() {
            guard row.count == table.headers.count, row[0].number == Double(index), case .text(let source) = row[1], !source.isEmpty else { return nil }
            var groups: [(id: String, value: Cell)] = [], ended = false
            for offset in stride(from: 2, to: headers.count, by: 2) {
                if row[offset] == .missing {
                    guard row[offset + 1] == .missing else { return nil }
                    ended = true
                } else {
                    guard !ended, case .text(let id) = row[offset], !id.isEmpty,
                          !groups.contains(where: { $0.id == id }), row[offset + 1].number?.isFinite ?? true else { return nil }
                    groups.append((id, row[offset + 1]))
                }
            }
            let frequency: String?
            if hasFrequency {
                guard case .text(let id) = row[row.count - 1], !id.isEmpty else { return nil }
                frequency = id
            } else { frequency = nil }
            guard result.first.map({ $0.groups.map(\.id) == groups.map(\.id) && $0.frequency == frequency }) ?? true,
                  combinations.insert([.text(source)] + groups.map(\.value)).inserted else { return nil }
            result.append(.init(column: source, groups: groups, frequency: frequency))
        }
        return result
    }

    public init?(tables: [MinitabProjectTable]) {
        let empirical = tables.filter { Scale.allSections.contains($0.section ?? "") }
        guard let first = empirical.first, let section = first.section,
              let scale = Scale(rawValue: String(section.split(separator: " ").last ?? "")),
              empirical.allSatisfy({ $0.section == section }), empirical.count <= 64 else { return nil }
        let fitted = tables.filter { $0.section == Self.fitSection }
        let referenceTables = tables.filter { $0.section == Self.referenceSection }
        let summaryTables = tables.filter { $0.section == Self.summarySection }
        let stepDomains = tables.filter { $0.section == Self.stepDomainSection }
        guard stepDomains.count <= empirical.count else { return nil }
        let axisTables = tables.filter { $0.section == Self.axisLabelSection }
        let annotationTables = tables.filter { $0.section == Self.annotationSection }
        let lineTables = tables.filter { $0.section == Self.referenceLineSection }
        let gridTables = tables.filter { $0.section == Self.gridSection }
        let frameTables = tables.filter { $0.section == Self.frameSection }
        let scaleTables = tables.filter { $0.section == Self.scaleSection }
        let tickCounts = tables.filter { $0.section == Self.tickCountSection }
        let minorTables = tables.filter { $0.section == Self.minorSection }
        let displayTables = tables.filter { $0.section == Self.displaySection }
        let originTables = tables.filter { $0.section == Self.originSection }
        let dateTables = tables.filter { $0.section == Self.dateSection }
        guard dateTables.count <= 1 else { return nil }
        if let table = dateTables.first {
            let expandedHeaders = ["Формат"] + (1...5).map { "Слово \($0)" }
            guard table.title == nil, (table.headers == ["Формат"] || table.headers == expandedHeaders), table.rows.count == 1,
                  table.rows[0].count == table.headers.count, case .text(let format) = table.rows[0][0],
                  let date = Column.DateDisplay(rawValue: format) else { return nil }
            xDateDisplay = date
            if table.headers == expandedHeaders {
                let words = table.rows[0].dropFirst().compactMap { $0.number.flatMap(UInt32.init(exactly:)) }
                guard words.count == 5 else { return nil }
                xDateFormat = words
            } else { xDateFormat = nil }
        } else { xDateDisplay = nil; xDateFormat = nil }
        let origins = originTables.count == 1 ? Self.origins(originTables[0], count: empirical.count) : nil
        seriesOrigins = origins
        sourceMetadataValid = originTables.isEmpty || origins != nil
        guard axisTables.count <= 1, annotationTables.count <= 1, lineTables.count <= 1, gridTables.count <= 1, frameTables.count <= 1, scaleTables.count <= 1, tickCounts.count <= 1, minorTables.count <= 1, displayTables.count <= 1 else { return nil }
        if let table = frameTables.first {
            guard table.title == nil, table.headers == ["Скрыть"], table.rows == [[.number(1)]] else { return nil }
        }
        var displays: [MarginalPlot.AxisDisplay?] = Array(repeating: nil, count: 4)
        if let table = displayTables.first {
            guard table.title == nil, table.headers == ["Ось", "Сторона", "Линия", "Отметки", "Подписи", "Мелкие"],
                  (1...4).contains(table.rows.count) else { return nil }
            for row in table.rows {
                guard row.count == 6, let rawAxis = row[0].number, let axis = Int(exactly: rawAxis), (1...2).contains(axis),
                      let rawSide = row[1].number, let side = Int(exactly: rawSide), (0...1).contains(side),
                      row.dropFirst(2).allSatisfy({ $0.number == 0 || $0.number == 1 }) else { return nil }
                let index = (axis - 1) * 2 + side
                guard displays[index] == nil else { return nil }
                displays[index] = MarginalPlot.AxisDisplay(row.dropFirst(2))
            }
        }
        var counts: [Int?] = [nil, nil], ticks: [[Double]?] = [nil, nil]
        if let table = tickCounts.first {
            guard table.title == nil, table.headers == ["X", "Y"], table.rows.count == 1,
                  table.rows[0].count == 2, table.rows[0].contains(where: { $0 != .missing }) else { return nil }
            for (index, cell) in table.rows[0].enumerated() {
                if cell == .missing { continue }
                guard let raw = cell.number, let count = Int(exactly: raw), (2...2048).contains(count) else { return nil }
                counts[index] = count
            }
        }
        for (index, section) in Self.tickSections.enumerated() {
            let matches = tables.filter { $0.section == section }
            guard matches.count <= 1 else { return nil }
            if let table = matches.first {
                guard counts[index] == nil, table.title == nil, table.headers == ["Значение"],
                      (1...2048).contains(table.rows.count) else { return nil }
                let values = table.rows.compactMap { row -> Double? in
                    guard row.count == 1, let value = row[0].number, value.isFinite else { return nil }
                    return value
                }
                guard values.count == table.rows.count else { return nil }
                ticks[index] = values
            }
        }
        var minorCounts: [Int?] = [nil, nil], minorGrid = [false, false]
        if let table = minorTables.first {
            guard table.title == nil, table.headers == ["X число", "Y число", "X сетка", "Y сетка"],
                  table.rows.count == 1, table.rows[0].count == 4 else { return nil }
            for index in 0...1 {
                let cell = table.rows[0][index]
                if cell != .missing {
                    guard let raw = cell.number, let value = Int(exactly: raw), (0...WorkbookReading.maxCells).contains(value) else { return nil }
                    minorCounts[index] = value
                }
                guard let raw = table.rows[0][index + 2].number, raw == 0 || raw == 1 else { return nil }
                minorGrid[index] = raw == 1
                // shortcut: максимум 32 000 дополнительных линий на ось; расширять после проверки производительности.
                if minorGrid[index] || displays[index * 2]?.minorTicks == true || displays[index * 2 + 1]?.minorTicks == true {
                    let major = ticks[index]?.count ?? counts[index] ?? 16
                    let layers = (minorGrid[index] ? 1 : 0) + (displays[index * 2]?.minorTicks == true ? 1 : 0)
                        + (displays[index * 2 + 1]?.minorTicks == true ? 1 : 0)
                    guard (minorCounts[index] ?? 1) <= 32_000 / max(1, major - 1) / layers else { return nil }
                }
            }
            guard minorCounts.contains(where: { $0 != nil }) || minorGrid.contains(true) else { return nil }
        }
        var limits: [Double?] = [nil, nil, nil, nil]
        if let table = scaleTables.first {
            guard table.title == nil, table.headers == ["X от", "X до", "Y от", "Y до"], table.rows.count == 1,
                  table.rows[0].count == 4, table.rows[0].contains(where: { $0 != .missing }) else { return nil }
            for (index, cell) in table.rows[0].enumerated() {
                if cell == .missing { continue }
                guard let value = cell.number, value.isFinite else { return nil }
                limits[index] = value
            }
        }
        var grid = true
        if let table = gridTables.first {
            guard table.title == nil, table.headers == ["Основная"], table.rows.count == 1,
                  table.rows[0].count == 1, let raw = table.rows[0][0].number, raw == 0 || raw == 1 else { return nil }
            grid = raw == 1
        }
        var xLines: [Double] = [], yLines: [Double] = []
        if let lines = lineTables.first {
            guard lines.title == nil, lines.headers == ["Ось", "Значение"], (1...4096).contains(lines.rows.count) else { return nil }
            for row in lines.rows {
                guard row.count == 2, let axis = row[0].number, let value = row[1].number, value.isFinite else { return nil }
                if axis == 1 { xLines.append(value) }
                else if axis == 2 { yLines.append(value) }
                else { return nil }
            }
            guard xLines.count <= 2048, yLines.count <= 2048 else { return nil }
        }
        var subtitleValues: [String] = [], footnoteValues: [String] = []
        if let annotations = annotationTables.first {
            guard annotations.title == nil, annotations.headers == ["Тип", "Текст"],
                  !annotations.rows.isEmpty, annotations.rows.count <= WorkbookReading.maxCells / 2 else { return nil }
            for row in annotations.rows {
                guard row.count == 2, case .text(let kind) = row[0], case .text(let value) = row[1] else { return nil }
                switch kind {
                case "SUBTITLE": subtitleValues.append(value)
                case "FOOTNOTE": footnoteValues.append(value)
                default: return nil
                }
            }
        }
        var title: String?, xLabel: String?, yLabel: String?
        if let axes = axisTables.first {
            guard axes.title == nil, axes.headers == ["Заголовок", "X", "Y"], axes.rows.count == 1,
                  let row = axes.rows.first, row.count == 3, row.contains(where: { $0 != .missing }) else { return nil }
            for (index, cell) in row.enumerated() {
                switch cell {
                case .missing: break
                case .text(let value):
                    if index == 0 { title = value } else if index == 1 { xLabel = value } else { yLabel = value }
                case .number: return nil
                }
            }
        }
        let summaryIndices = summaryTables.compactMap { table -> Int? in
            guard let title = table.title, let index = Int(title), title == String(index), empirical.indices.contains(index) else { return nil }
            return index
        }
        guard summaryIndices.count == summaryTables.count, Set(summaryIndices).count == summaryIndices.count else { return nil }
        var result: [Series] = []
        for (index, table) in empirical.enumerated() {
            guard let name = table.title, let points = Self.points(table, allowsSourceRows: true), points.last?.probability == 1,
                  zip(points, points.dropFirst()).allSatisfy({ $0.x < $1.x && $0.probability < $1.probability }) else { return nil }
            let fitTable = fitted.first { $0.title == String(index) }
            let fit = fitTable.flatMap { Self.points($0) }
            guard fitTable == nil || fit != nil else { return nil }
            var references: [Reference] = []
            if let table = referenceTables.first(where: { $0.title == String(index) }) {
                guard fitTable != nil, table.headers == Self.referenceHeaders, table.rows.count <= 50 else { return nil }
                references = table.rows.compactMap { row in
                    guard row.count == 3, let x = row[0].number, x.isFinite,
                          let probability = row[1].number, (0...1).contains(probability),
                          let raw = row[2].number, let mode = Int(exactly: raw),
                          let labels = ReferenceLabels(rawValue: mode) else { return nil }
                    return .init(point: .init(x: x, probability: probability), labels: labels)
                }
                guard references.count == table.rows.count else { return nil }
            }
            var summary: Summary?
            if let table = summaryTables.first(where: { $0.title == String(index) }) {
                guard fitTable != nil, table.headers == Self.summaryHeaders, table.rows.count == 1,
                      let row = table.rows.first, row.count == 3,
                      let rawCount = row[0].number, let count = Int(exactly: rawCount),
                      (1...9_007_199_254_740_991).contains(count),
                      let mean = row[1].number, mean.isFinite, abs(mean) != WorkbookReading.minitabMissingNumber,
                      let deviation = row[2].number, deviation.isFinite, deviation > 0,
                      deviation != WorkbookReading.minitabMissingNumber,
                      count >= points.reduce(0, { $0 + $1.sourceRows.count }), let fit,
                      fit.allSatisfy({ point in
                          let z = ContinuousDistribution.standardize(point.x, location: mean, scale: deviation)
                          let expected = erfc(-z / sqrt(2)) / 2
                          return expected.isFinite && abs(expected - point.probability) <= 1e-10
                      }) else { return nil }
                summary = .init(count: count, mean: mean, standardDeviation: deviation)
            }
            let domains = stepDomains.filter { $0.title == String(index) }
            var stepDomain: ClosedRange<Double>?
            if !domains.isEmpty {
                guard domains.count == 1, domains[0].headers == ["X от", "X до"],
                      domains[0].rows.count == 1, let row = domains[0].rows.first, row.count == 2,
                      let low = row[0].number, let high = row[1].number, low.isFinite, high.isFinite,
                      let first = points.first, let last = points.last, low <= first.x, high >= last.x else { return nil }
                stepDomain = low...high
            }
            result.append(.init(name: name, points: points, fit: fit ?? [], references: references, summary: summary,
                                stepDomain: stepDomain))
        }
        guard result.count(where: { $0.stepDomain != nil }) == stepDomains.count else { return nil }
        let automatic = Self.automaticXDomain(result)
        let xLow = limits[0] ?? automatic.lowerBound, xHigh = limits[1] ?? automatic.upperBound
        let yLow = limits[2] ?? 0, yHigh = limits[3] ?? (scale == .percent ? 100 : 1)
        guard xLow <= xHigh, yLow <= yHigh else { return nil }
        if !scaleTables.isEmpty {
            guard xLow < xHigh, yLow < yHigh, (yHigh - yLow).isFinite else { return nil }
        }
        self.scale = scale
        series = result
        graphTitle = title
        subtitles = subtitleValues
        footnotes = footnoteValues
        xAxisLabel = xLabel
        yAxisLabel = yLabel
        xReferenceLines = xLines
        yReferenceLines = yLines
        majorGrid = grid
        noFrame = !frameTables.isEmpty
        xDomain = xLow...xHigh
        yDomain = yLow...yHigh
        xTicks = ticks[0]
        yTicks = ticks[1]
        xMajorTickCount = counts[0]
        yMajorTickCount = counts[1]
        xMinorTickCount = minorCounts[0]
        yMinorTickCount = minorCounts[1]
        xMinorGrid = minorGrid[0]
        yMinorGrid = minorGrid[1]
        xLowDisplay = displays[0]
        xHighDisplay = displays[1]
        yLowDisplay = displays[2]
        yHighDisplay = displays[3]
    }

    public static func safeForExport(_ tables: [MinitabProjectTable]) -> Bool {
        if tables.contains(where: isPanelTable) {
            let panels = panels(in: tables)
            return !panels.isEmpty && panels.allSatisfy { safeSingleForExport(Array(tables[($0.range.lowerBound + 1)..<$0.range.upperBound])) }
        }
        return safeSingleForExport(tables)
    }

    private static func safeSingleForExport(_ tables: [MinitabProjectTable]) -> Bool {
        guard tables.allSatisfy(isPlotTable), let plot = Self(tables: tables), plot.sourceMetadataValid else { return false }
        let empirical = tables.filter { $0.section == section(for: plot.scale) }
        guard empirical.count == plot.series.count else { return false }
        for (table, series) in zip(empirical, plot.series) where table.headers == linkedPointColumns {
            guard series.hasCompleteSourceRows() else { return false }
        }
        func indices(_ section: String) -> Set<Int>? {
            let matches = tables.filter { $0.section == section }
            let values = matches.compactMap { table -> Int? in
                guard let title = table.title, let index = Int(title), title == String(index),
                      plot.series.indices.contains(index) else { return nil }
                return index
            }
            guard values.count == matches.count, Set(values).count == values.count else { return nil }
            return Set(values)
        }
        guard let fits = indices(fitSection), let references = indices(referenceSection),
              let summaries = indices(summarySection) else { return false }
        return references.isSubset(of: fits) && summaries.isSubset(of: fits)
    }

    private static func points(_ table: MinitabProjectTable, allowsSourceRows: Bool = false) -> [Point]? {
        let linked = allowsSourceRows && table.headers == linkedPointColumns
        guard (linked || table.headers == pointColumns), !table.rows.isEmpty else { return nil }
        var remaining = WorkbookReading.maxCells
        let values = table.rows.compactMap { row -> Point? in
            guard row.count == table.headers.count, let x = row[0].number, x.isFinite,
                  let p = row[1].number, (0...1).contains(p) else { return nil }
            var sourceRows: [Int] = []
            if linked, case .text(let text) = row[2], text.utf8.count <= remaining * 12 {
                let parts = text.split(separator: " ", maxSplits: remaining)
                let numbers = parts.compactMap { Int($0) }
                if numbers.count == parts.count, numbers.count <= remaining,
                   numbers.allSatisfy({ (1...WorkbookReading.maxCells).contains($0) }),
                   zip(numbers, numbers.dropFirst()).allSatisfy(<) {
                    sourceRows = numbers
                    remaining -= numbers.count
                }
            }
            return .init(x: x, probability: p, sourceRows: sourceRows)
        }
        return values.count == table.rows.count ? values : nil
    }

    static func section(for scale: Scale) -> String { prefix + " " + scale.rawValue }

    static func importedTables(series: [Series], title: String, xLabel: String, yLabel: String,
                               xDomain: ClosedRange<Double>, yDomain: ClosedRange<Double>,
                               xTicks: [Double], yTicks: [Double], subtitles: [String],
                               footnotes: [String]) -> [MinitabProjectTable]? {
        var tables: [MinitabProjectTable] = []
        for (index, curve) in series.enumerated() {
            let points = curve.points.map { point in
                [Cell.number(point.x), .number(point.probability), .text(point.sourceRows.map(String.init).joined(separator: " "))]
            }
            tables.append(.init(section: section(for: .percent), title: curve.name, headers: linkedPointColumns, rows: points))
            tables.append(.init(section: fitSection, title: String(index), headers: pointColumns,
                                rows: curve.fit.map { [.number($0.x), .number($0.probability)] }))
            if let summary = curve.summary {
                tables.append(.init(section: summarySection, title: String(index), headers: summaryHeaders,
                                    rows: [[.number(Double(summary.count)), .number(summary.mean), .number(summary.standardDeviation)]]))
            }
            if let domain = curve.stepDomain {
                tables.append(.init(section: stepDomainSection, title: String(index), headers: ["X от", "X до"],
                                    rows: [[.number(domain.lowerBound), .number(domain.upperBound)]]))
            }
        }
        tables.append(.init(section: axisLabelSection, title: nil, headers: ["Заголовок", "X", "Y"],
                            rows: [[.text(title), .text(xLabel), .text(yLabel)]]))
        for (section, ticks) in zip(tickSections, [xTicks, yTicks]) {
            tables.append(.init(section: section, title: nil, headers: ["Значение"], rows: ticks.map { [.number($0)] }))
        }
        let annotations = subtitles.map { [Cell.text("SUBTITLE"), .text($0)] }
            + footnotes.map { [Cell.text("FOOTNOTE"), .text($0)] }
        if !annotations.isEmpty {
            tables.append(.init(section: annotationSection, title: nil, headers: ["Тип", "Текст"], rows: annotations))
        }
        tables.append(.init(section: scaleSection, title: nil, headers: ["X от", "X до", "Y от", "Y до"],
                            rows: [[.number(xDomain.lowerBound), .number(xDomain.upperBound),
                                    .number(yDomain.lowerBound), .number(yDomain.upperBound)]]))
        return safeForExport(tables) ? tables : nil
    }

    static func tables(columns: [Column], groups: [Column], frequency: Column?, scale: Scale, fit requestedFit: Fit?,
                       automaticNormalFit: Bool,
                       parameters: [Double?]?, omitMissing: Bool, selectedRows: IndexSet?, referenceRequests: [ReferenceRequest] = [],
                       graphTitle: String? = nil, xAxisLabel: String? = nil, yAxisLabel: String? = nil,
                       subtitles: [String] = [], footnotes: [String] = [], xReferenceLines: [Double] = [], yReferenceLines: [Double] = [], majorGrid: Bool = true, noFrame: Bool = false,
                       scaleLimits: [Double?] = [nil, nil, nil, nil],
                       tickPositions: [[Double]?] = [nil, nil], tickCounts: [Int?] = [nil, nil],
                       minorTickCounts: [Int?] = [nil, nil], minorGrids: [Bool] = [false, false],
                       axisDisplays: [MarginalPlot.AxisDisplay?] = [nil, nil, nil, nil],
                       panelSourceGroups: [(Column, Cell)] = [],
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let fit = automaticNormalFit ? .normal : requestedFit
        guard groups.count <= 3, panelSourceGroups.count <= 3,
              Set((groups + panelSourceGroups.map(\.0)).map(\.id)).count == groups.count + panelSourceGroups.count else { throw Statistics.rangeError }
        let formats = Set(columns.map { $0.kind == .dateSerial ? ($0.dateDisplay ?? .dateTime).rawValue : "" })
        let dateWords = columns.first.flatMap { column in
            column.kind == .dateSerial ? column.importedDateFormat?.modern : nil
        }
        guard formats.count <= 1 else {
            throw SigmaError.invalid("Для совмещённой ECDF выберите столбцы одного формата даты и времени или только числовые столбцы.")
        }
        var samples: [(String, [Double: Observation], String, [Cell])] = []
        for column in columns {
            var grouped: [[Cell]: [Double: Observation]] = [:]
            let limit = min(column.values.count, column.dataRowCount)
            let rows = selectedRows ?? IndexSet(integersIn: 0..<limit)
            for (offset, row) in rows.enumerated() {
                if offset.isMultiple(of: 1024) { try cancellation() }
                guard row < limit, let x = column.values[row].number else { continue }
                let keys = groups.map { $0.values.indices.contains(row) ? $0.values[row] : .missing }
                if omitMissing, keys.contains(.missing) { continue }
                let weight: Int
                if let frequency {
                    guard frequency.values.indices.contains(row), let value = frequency.values[row].number else { continue }
                    guard let integer = Int(exactly: value), (0...9_007_199_254_740_991).contains(integer) else {
                        throw SigmaError.invalid("Частоты ECDF должны быть целыми неотрицательными числами.")
                    }
                    if integer == 0 { continue }
                    weight = integer
                } else {
                    weight = 1
                }
                let updated = (grouped[keys]?[x]?.weight ?? 0).addingReportingOverflow(weight)
                guard !updated.overflow else { throw Statistics.rangeError }
                grouped[keys, default: [:]][x, default: Observation()].weight = updated.partialValue
                grouped[keys, default: [:]][x, default: Observation()].rows.append(row + 1)
                guard samples.count + grouped.count <= 64 else { throw SigmaError.invalid("На графике ECDF допускается до 64 рядов.") }
            }
            let order = grouped.keys.sorted { a, b in
                guard let slot = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
                if a[slot] == .missing { return false }
                if b[slot] == .missing { return true }
                let levels = groups[slot].levelOrder ?? []
                let first = levels.firstIndex(of: a[slot]) ?? levels.count
                let second = levels.firstIndex(of: b[slot]) ?? levels.count
                return first == second ? Cell.levelPrecedes(a[slot], b[slot]) : first < second
            }
            for key in order {
                let label = zip(groups, key).map { $0.name + " = " + $1.text }.joined(separator: ", ")
                let name = columns.count == 1 && !label.isEmpty ? label : ([column.name] + (label.isEmpty ? [] : [label])).joined(separator: " · ")
                samples.append((name, grouped[key] ?? [:], column.id, key))
            }
        }
        guard !samples.isEmpty else { throw SigmaError.invalid("Для ECDF нет наблюдений.") }

        var samplingProbabilities: [Double] = (1...99).map { Double($0) / 100 }
        for value in 1...9 {
            samplingProbabilities.append(Double(value) / 1000)
            samplingProbabilities.append(1 - Double(value) / 1000)
        }
        for denominator in [10_000.0, 100_000, 1_000_000, 10_000_000, 100_000_000] {
            for value in 1...9 {
                let tail = Double(value) / denominator
                samplingProbabilities.append(tail)
                samplingProbabilities.append(1 - tail)
            }
        }
        var extendedModels: [String: (model: (Double) throws -> Double, quantile: (Double) throws -> Double)] = [:]
        var series = try samples.enumerated().flatMap { index, sample -> [MinitabProjectTable] in
            try cancellation()
            let xs = sample.1.keys.sorted()
            var cumulative = 0
            var counts: [Int] = []
            for x in xs {
                let updated = cumulative.addingReportingOverflow(sample.1[x]?.weight ?? 0)
                guard !updated.overflow, updated.partialValue <= 9_007_199_254_740_991 else { throw Statistics.rangeError }
                cumulative = updated.partialValue
                counts.append(cumulative)
            }
            let total = Double(cumulative)
            let rows = zip(xs, counts).map { x, count in
                let sourceRows = sample.1[x]?.rows.map(String.init).joined(separator: " ") ?? ""
                return [Cell.number(x), .number(Double(count) / total), .text(sourceRows)]
            }
            let empirical = MinitabProjectTable(section: section(for: scale), title: sample.0, headers: linkedPointColumns, rows: rows)
            guard let fit, let first = xs.first, let last = xs.last else { return [empirical] }
            if first == last, parameters == nil {
                guard referenceRequests.isEmpty else {
                    throw SigmaError.invalid("Для процентильных линий нужна подгонка. В ряду «\(sample.0)» все значения равны.")
                }
                return [empirical]
            }
            let model: (Double) throws -> Double
            let quantile: (Double) throws -> Double
            var summary: Summary?
            switch fit {
            case .normal:
                let anchored = first + xs.reduce(0) { $0 + ($1 - first) * (Double(sample.1[$1]?.weight ?? 0) / total) }
                let center = parameters?[0] ?? (anchored.isFinite ? anchored : xs.reduce(0) {
                    $0 + $1 * (Double(sample.1[$1]?.weight ?? 0) / total)
                })
                let s = parameters?[1] ?? xs.reduce(0) { sum, x in
                    let weight = sqrt(Double(sample.1[x]?.weight ?? 0) / (total - 1))
                    let difference = x - center
                    let scaled = difference.isFinite ? difference * weight : x * weight - center * weight
                    return hypot(sum, scaled)
                }
                guard center.isFinite, s.isFinite, s > 0 else {
                    if automaticNormalFit { return [empirical] }
                    throw Statistics.rangeError
                }
                summary = .init(count: cumulative, mean: center, standardDeviation: s)
                model = { erfc(-ContinuousDistribution.standardize($0, location: center, scale: s) / sqrt(2)) / 2 }
                quantile = { center.addingProduct(s, Statistics.normalQuantile($0)) }
            case .other(let family):
                let estimatesParameters = parameters == nil || parameters?.contains(where: { $0 == nil }) == true
                guard !estimatesParameters || cumulative <= WorkbookReading.maxCells else { throw Statistics.rangeError }
                let values = estimatesParameters ? xs.flatMap { Array(repeating: $0, count: sample.1[$0]?.weight ?? 0) } : xs
                let options: NonnormalCapability.Options
                if let parameters, parameters.contains(where: { $0 == nil }),
                   let distribution = GroupedProbabilityPlot.Distribution(rawValue: family.rawValue) {
                    options = try distribution.historicalOptions(parameters)
                } else {
                    var full = NonnormalCapability.Options()
                    full.historical = parameters?.compactMap { $0 }
                    options = full
                }
                var estimated = try family.fit(values, fixed: options.fixed, threshold: options.threshold,
                                               historical: options.historical, cancellation: cancellation)
                if family == .lognormal, options.fixed == nil, options.historical == nil,
                   let location = estimated[.location], let scale = estimated[.scale] {
                    // ECDF uses the sample deviation of logs; the shared fit uses maximum likelihood.
                    let adjusted = scale * sqrt(total / (total - 1))
                    guard adjusted.isFinite, adjusted > 0 else { throw Statistics.rangeError }
                    estimated = .init(family, [location, adjusted])
                }
                model = { try estimated.tails($0).lower }
                quantile = { try estimated.quantile($0) }
            }
            let references = try referenceRequests.flatMap { request in
                try request.values.map { value -> Reference in
                    let x = request.dataValues ? value : try quantile(value / 100)
                    let probability = request.dataValues ? try model(value) : value / 100
                    guard x.isFinite, (0...1).contains(probability) else { throw Statistics.rangeError }
                    return .init(point: .init(x: x, probability: probability), labels: request.labels)
                }
            }
            var minimum = min(first, references.map(\.point.x).min() ?? first)
            var maximum = max(last, references.map(\.point.x).max() ?? last)
            if case .other(let family) = fit, family == .exponential || family == .weibull || family == .lognormal {
                minimum = min(minimum, try quantile(0.01))
                maximum = max(maximum, try quantile(0.99))
                extendedModels[String(index)] = (model, quantile)
            }
            let grid = (0...120).map { offset -> Double in
                let part = Double(offset) / 120
                return minimum * (1 - part) + maximum * part
            }
            let additional: [Double]
            if case .other = fit, extendedModels[String(index)] == nil {
                // shortcut: skip unavailable sampling quantiles; improve extreme-tail inversion when supported.
                additional = samplingProbabilities.compactMap { try? quantile($0) }
                    .filter { $0.isFinite && (minimum...maximum).contains($0) }
            } else {
                additional = []
            }
            let fitted = try Set(grid + references.map(\.point.x) + additional).sorted().map { x in
                [Cell.number(x), .number(try model(x))]
            }
            var tables = [empirical, .init(section: fitSection, title: String(index), headers: pointColumns, rows: fitted)]
            if let summary {
                tables.append(.init(section: summarySection, title: String(index), headers: summaryHeaders,
                                    rows: [[.number(Double(summary.count)), .number(summary.mean), .number(summary.standardDeviation)]]))
            }
            if !references.isEmpty {
                let positions = references.map { [Cell.number($0.point.x), .number($0.point.probability), .number(Double($0.labels.rawValue))] }
                tables.append(.init(section: referenceSection, title: String(index), headers: referenceHeaders, rows: positions))
            }
            return tables
        }
        if !extendedModels.isEmpty {
            let endpoints = series.filter { $0.section == fitSection || $0.section == section(for: scale) }
                .flatMap { [$0.rows.first?.first?.number, $0.rows.last?.first?.number].compactMap { $0 } }
            if let minimum = endpoints.min(), let maximum = endpoints.max() {
                let grid = (0...120).map { offset in
                    let part = Double(offset) / 120
                    return minimum * (1 - part) + maximum * part
                }
                for index in series.indices where series[index].section == fitSection {
                    try cancellation()
                    let table = series[index]
                    guard let title = table.title, let distribution = extendedModels[title] else { continue }
                    let referenceX = series.first(where: { $0.section == referenceSection && $0.title == table.title })?
                        .rows.compactMap { $0.first?.number } ?? []
                    let quantiles = samplingProbabilities.compactMap { try? distribution.quantile($0) }
                        .filter { $0.isFinite && (minimum...maximum).contains($0) }
                    let points = try Set(grid + referenceX + quantiles).sorted().map { x in
                        [Cell.number(x), .number(try distribution.model(x))]
                    }
                    series[index] = .init(section: table.section, title: table.title, headers: table.headers, rows: points)
                }
            }
        }
        if case .normal? = fit {
            let summaries = series.filter { $0.section == summarySection }
            let endpoints = series.filter { $0.section == fitSection || $0.section == section(for: scale) }
                .flatMap { [$0.rows.first?.first?.number, $0.rows.last?.first?.number].compactMap { $0 } }
            let quantiles = summaries.flatMap { table -> [Double] in
                guard let row = table.rows.first, row.count >= 3,
                      let mean = row[1].number, let deviation = row[2].number else { return [] }
                return [0.01, 0.99].map { mean.addingProduct(deviation, Statistics.normalQuantile($0)) }
                    .filter(\.isFinite)
            }
            if let minimum = (endpoints + quantiles).min(), let maximum = (endpoints + quantiles).max() {
                let grid = (0...120).map { offset in
                    let part = Double(offset) / 120
                    return minimum * (1 - part) + maximum * part
                }
                for index in series.indices where series[index].section == fitSection {
                    try cancellation()
                    let table = series[index]
                    guard let summary = summaries.first(where: { $0.title == table.title }),
                          let row = summary.rows.first, row.count >= 3,
                          let mean = row[1].number, let deviation = row[2].number else { continue }
                    let referenceX = series.first(where: { $0.section == referenceSection && $0.title == table.title })?
                        .rows.compactMap { $0.first?.number } ?? []
                    let quantiles = samplingProbabilities.map { mean.addingProduct(deviation, Statistics.normalQuantile($0)) }
                        .filter { $0.isFinite && (minimum...maximum).contains($0) }
                    let points = Set(grid + referenceX + quantiles).sorted().map { x in
                        [Cell.number(x), .number(erfc(-ContinuousDistribution.standardize(x, location: mean, scale: deviation) / sqrt(2)) / 2)]
                    }
                    series[index] = .init(section: table.section, title: table.title, headers: table.headers, rows: points)
                }
            }
        }
        let originRows: [[Cell]] = samples.enumerated().map { index, sample in
            var row: [Cell] = [.number(Double(index)), .text(sample.2)]
            for (group, value) in zip(groups, sample.3) { row += [.text(group.id), value] }
            for (group, value) in panelSourceGroups { row += [.text(group.id), value] }
            let size = panelSourceGroups.isEmpty ? Self.originHeaders.count : Self.panelOriginHeaders.count
            while row.count < size { row.append(.missing) }
            if let frequency { row.append(.text(frequency.id)) }
            return row
        }
        series.append(.init(section: originSection, title: nil,
                            headers: (panelSourceGroups.isEmpty ? originHeaders : panelOriginHeaders) + (frequency == nil ? [] : ["Частота"]), rows: originRows))
        if let format = formats.first, !format.isEmpty {
            let words = dateWords
            guard words == nil || words?.count == 5 else { throw Statistics.rangeError }
            let headers = ["Формат"] + (words == nil ? [] : (1...5).map { "Слово \($0)" })
            let values: [Cell] = [.text(format)] + (words?.map { .number(Double($0)) } ?? [])
            series.append(.init(section: dateSection, title: nil, headers: headers, rows: [values]))
        }
        let sourceName = columns.first.flatMap { $0.name.isEmpty ? nil : $0.name }
        let savedXLabel = xAxisLabel ?? ((formats.first?.isEmpty == false && columns.count == 1) ? sourceName : nil)
        if graphTitle != nil || savedXLabel != nil || yAxisLabel != nil {
            series.append(.init(section: axisLabelSection, title: nil, headers: ["Заголовок", "X", "Y"],
                                rows: [[graphTitle.map(Cell.text) ?? .missing,
                                        savedXLabel.map(Cell.text) ?? .missing, yAxisLabel.map(Cell.text) ?? .missing]]))
        }
        if !subtitles.isEmpty || !footnotes.isEmpty {
            let annotations = subtitles.map { [Cell.text("SUBTITLE"), .text($0)] }
                + footnotes.map { [Cell.text("FOOTNOTE"), .text($0)] }
            series.append(.init(section: annotationSection, title: nil, headers: ["Тип", "Текст"], rows: annotations))
        }
        if !xReferenceLines.isEmpty || !yReferenceLines.isEmpty {
            let lines = xReferenceLines.map { [Cell.number(1), .number($0)] } + yReferenceLines.map { [Cell.number(2), .number($0)] }
            series.append(.init(section: referenceLineSection, title: nil, headers: ["Ось", "Значение"], rows: lines))
        }
        if !majorGrid {
            series.append(.init(section: gridSection, title: nil, headers: ["Основная"], rows: [[.number(0)]]))
        }
        if noFrame {
            series.append(.init(section: frameSection, title: nil, headers: ["Скрыть"], rows: [[.number(1)]]))
        }
        if scaleLimits.contains(where: { $0 != nil }) {
            guard scaleLimits.count == 4 else { throw Statistics.rangeError }
            series.append(.init(section: scaleSection, title: nil, headers: ["X от", "X до", "Y от", "Y до"],
                                rows: [scaleLimits.map { $0.map(Cell.number) ?? .missing }]))
            guard EmpiricalCDF(tables: series) != nil else { throw SigmaError.invalid("Проверьте границы шкал ECDF.") }
        }
        guard tickPositions.count == 2, tickCounts.count == 2 else { throw Statistics.rangeError }
        for index in 0...1 {
            if let values = tickPositions[index] {
                guard tickCounts[index] == nil, (1...2048).contains(values.count), values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                series.append(.init(section: tickSections[index], title: nil, headers: ["Значение"], rows: values.map { [.number($0)] }))
            }
        }
        if tickCounts.contains(where: { $0 != nil }) {
            guard tickCounts.allSatisfy({ $0.map { (2...2048).contains($0) } ?? true }) else { throw Statistics.rangeError }
            series.append(.init(section: tickCountSection, title: nil, headers: ["X", "Y"],
                                rows: [tickCounts.map { $0.map { .number(Double($0)) } ?? .missing }]))
        }
        guard minorTickCounts.count == 2, minorGrids.count == 2 else { throw Statistics.rangeError }
        if minorTickCounts.contains(where: { $0 != nil }) || minorGrids.contains(true) {
            let row: [Cell] = minorTickCounts.map { $0.map { .number(Double($0)) } ?? .missing }
                + minorGrids.map { .number($0 ? 1 : 0) }
            series.append(.init(section: minorSection, title: nil, headers: ["X число", "Y число", "X сетка", "Y сетка"], rows: [row]))
        }
        guard axisDisplays.count == 4 else { throw Statistics.rangeError }
        let displayRows: [[Cell]] = axisDisplays.enumerated().compactMap { index, display in
            display.map { [.number(Double(index / 2 + 1)), .number(Double(index % 2))] + $0.cells }
        }
        if !displayRows.isEmpty {
            series.append(.init(section: displaySection, title: nil,
                                headers: ["Ось", "Сторона", "Линия", "Отметки", "Подписи", "Мелкие"], rows: displayRows))
        }
        if !displayRows.isEmpty || minorTickCounts.contains(where: { $0 != nil }) || minorGrids.contains(true) {
            guard EmpiricalCDF(tables: series) != nil else { throw SigmaError.invalid("Проверьте количество дополнительных линий ECDF.") }
        }
        guard series.reduce(0, { $0 + $1.rows.count * $1.headers.count }) <= WorkbookReading.maxCells else {
            throw Statistics.rangeError
        }
        guard EmpiricalCDF(tables: series) != nil else { throw Statistics.rangeError }
        return series
    }
}

private extension EmpiricalCDF.Scale {
    static let allSections = [Self.percent, .probability].map(EmpiricalCDF.section)
}
