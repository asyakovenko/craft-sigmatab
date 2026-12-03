import Foundation

/// An observed response or design-only cube, preserved as an output table.
public struct FactorialCubePlot {
    public static let title = "Кубический график"
    private static let responseSection = "FFCUBE · Вершины"
    private static let designSection = "FFCUBE · План"

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == responseSection || table.section == designSection
    }
    private static let runHeader = "Опыты"
    private static let designHeader = "Сочетания"

    public struct Vertex {
        public let levels: [Cell]
        public let count: Int
        public let mean: Double?

        fileprivate init?(_ row: [Cell], width: Int) {
            guard row.count == width + 2,
                  let count = row[width].number.flatMap(Int.init(exactly:)), count >= 0,
                  row.last == .missing || row.last?.number?.isFinite == true else { return nil }
            levels = Array(row.prefix(width))
            self.count = count
            mean = row.last?.number
        }
    }

    public let title: String
    public let factors: [String]
    public let levels: [[Cell]]
    public let response: String?
    /// Corner indices follow standard order: the first factor changes fastest.
    public let vertices: [Vertex]
    public let center: Vertex?

    public init?(table: MinitabProjectTable) {
        let width = table.headers.count - 2
        guard Self.isPlotTable(table), (2...8).contains(width),
              table.headers[width] == Self.runHeader else { return nil }
        let count = 1 << width
        guard table.rows.count == count || (width <= 5 && table.rows.count == count + 1) else { return nil }
        let entries = table.rows.compactMap { Vertex($0, width: width) }
        guard entries.count == table.rows.count else { return nil }
        let levels = (0..<width).map { [entries[0].levels[$0], entries[1 << $0].levels[$0]] }
        guard levels.allSatisfy({ $0[0] != $0[1] && !$0.contains(.missing) }),
              entries.prefix(count).enumerated().allSatisfy({ index, item in
                  item.levels.enumerated().allSatisfy { bit, level in levels[bit][(index >> bit) & 1] == level }
              }) else { return nil }
        self.title = table.title ?? Self.title
        factors = Array(table.headers.prefix(width))
        self.levels = levels
        response = table.section == Self.designSection ? nil : table.headers[width + 1]
        vertices = Array(entries.prefix(count))
        center = entries.count > count ? entries.last : nil
    }

    static func report(in sheet: Worksheet, factors: [Column], responses: [Column], explicitLevels: [[Cell]]?,
                       coded: Bool, mixture: Bool, center: Column?, title: String?, cancellation: () throws -> Void) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Проверьте разные двухуровневые факторы, числовые отклики и столбец центральных точек.")
        let ids = factors.map(\.id)
        let inputs = factors + responses + [center].compactMap { $0 }
        let limit = mixture ? 7 : 8
        guard (2...limit).contains(factors.count), responses.count <= 25,
              Set(inputs.map(\.id)).count == inputs.count,
              factors.allSatisfy({ $0.kind != .dateSerial }), responses.allSatisfy({ $0.kind == .numeric }),
              mixture ? center == nil : center?.kind == .numeric else { throw invalid }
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
        let cornerCount = 1 << factors.count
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
        for response in charts {
            try cancellation()
            let values = try bins.enumerated().map { index, selection -> [Cell] in
                let labels: [Cell] = if index == cornerCount {
                    levels.map { pair in
                        if let a = pair[0].number, let b = pair[1].number { return .number(a / 2 + b / 2) }
                        return .missing
                    }
                } else {
                    levels.enumerated().map { bit, pair in pair[(index >> bit) & 1] }
                }
                guard let response else { return labels + [.number(Double(selection.count)), .missing] }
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
            tables.append(.init(section: response == nil ? designSection : responseSection, title: caption,
                                headers: names + [runHeader, response?.name ?? designHeader], rows: values))
        }
        let resultTitle = title ?? (responses.count == 1 ? Self.title + " · " + responses[0].name : Self.title)
        var run = AnalysisRun(title: resultTitle, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: inputs.map(\.name), metrics: [])
        run.minitabSourceColumns = inputs.map(\.id)
        run.minitabTables = tables
        return run
    }
}
