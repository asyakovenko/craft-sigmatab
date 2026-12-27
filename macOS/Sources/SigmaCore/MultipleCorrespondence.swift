import Foundation

public enum MultipleCorrespondence {
    public typealias AxisPair = CorrespondenceAnalysis.AxisPair
    public typealias Dimension = CorrespondenceAnalysis.Dimension
    public typealias Profile = CorrespondenceAnalysis.Profile

    public struct Display: Codable, Equatable, Sendable {
        public var indicatorTable = false
        public var burtTable = false
        public var columnPlot = false
        public var showSupplementary = false
        public var axes: [AxisPair] = []
        public init() {}
    }

    public struct Result: Codable, Equatable, Sendable {
        public let observations: Int
        public let variables: Int
        public let retained: Int
        public let spectrum: [Dimension]
        public let totalInertia: Double
        public let columns: [Profile]
        public let supplementary: [Profile]
        public let indicator: [[Int]]?
        public let burt: [[Int]]?
        public let display: Display

        public func report(in sheet: Worksheet, inputs: [String]) -> AnalysisRun {
            AnalysisRun(title: "Множественный анализ соответствий", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], multipleCorrespondence: self)
        }

        public func coordinates() -> [Column] {
            let profiles = columns + supplementary
            return (0..<retained).map { axis in
                Column(id: "", name: "Координата категории \(axis + 1)", kind: .numeric,
                       values: profiles.map { .number($0.principal[axis]) })
            }
        }

        func validate() throws {
            let width = columns.count
            let limit = WorkbookReading.maxCells
            func profile(_ item: Profile) -> Bool {
                item.mass.isFinite && item.mass > 0 && item.mass <= 1 && item.inertia.isFinite && item.inertia >= 0 &&
                    (0...1).contains(item.quality) && item.principal.count == retained &&
                    item.principal.allSatisfy(\.isFinite) && item.standard.count == retained &&
                    item.standard.allSatisfy({ $0?.isFinite ?? true }) && item.correlation.count == retained &&
                    item.correlation.allSatisfy({ (0...1).contains($0) }) && item.contribution.count == retained &&
                    item.contribution.allSatisfy({ $0.map { $0.isFinite && $0 >= 0 } ?? true })
            }
            guard width >= 2, width <= limit / width, observations >= 2, variables >= 1, variables < width,
                  observations <= limit / variables, retained >= 1, retained <= width - variables,
                  supplementary.count <= limit / width, spectrum.count == width - variables,
                  totalInertia.isFinite, totalInertia > 0, columns.allSatisfy(profile), supplementary.allSatisfy(profile),
                  spectrum.allSatisfy({ $0.inertia.isFinite && $0.inertia >= 0 &&
                      (0...1).contains($0.proportion) && (0...1).contains($0.cumulative) }),
                  !display.axes.isEmpty, display.axes.count <= 15, display.axes.allSatisfy({ $0.isValid(count: retained) }),
                  display.indicatorTable == (indicator != nil), display.burtTable == (burt != nil)
            else { throw invalidResult }
            if let indicator {
                guard indicator.count == observations, indicator.allSatisfy({ row in
                    row.count == variables && row.allSatisfy(columns.indices.contains) &&
                        zip(row, row.dropFirst()).allSatisfy { $0 < $1 }
                }) else { throw invalidResult }
            }
            if let burt {
                guard burt.count == width, burt.allSatisfy({ row in
                    row.count == width && row.allSatisfy { (0...observations).contains($0) }
                }) else { throw invalidResult }
            }
        }
    }

    private struct Indicators {
        let names: [String]
        let rows: [[Int]]
    }

    private static let invalidResult = SigmaError.invalid("Повреждён сохранённый множественный анализ соответствий.")

    public static func fit(_ columns: [Column], encoded: Bool = false, names: Column? = nil, components: Int? = nil,
                           supplementary: [Column] = [], supplementaryNames: Column? = nil, display: Display = Display(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let limit = WorkbookReading.maxCells
        guard columns.count >= 2, Set((columns + supplementary).map(\.id)).count == columns.count + supplementary.count else {
            throw SigmaError.invalid("Укажите хотя бы два отдельных столбца и непересекающиеся дополнительные данные.")
        }
        let active = try encode(columns, binary: encoded, names: names, cancellation: cancellation)
        let n = active.rows.count, width = active.names.count
        let variables = active.rows[0].count
        guard variables > 0, variables < width, active.rows.allSatisfy({ $0.count == variables }) else {
            throw SigmaError.invalid("Строки основной индикаторной таблицы должны содержать одинаковое положительное число единиц, меньшее числа категорий.")
        }
        guard width <= limit / width else { throw SigmaError.invalid("Таблица Бёрта превышает лимит размера.") }
        let maxDimensions = width - variables
        let retained = components ?? min(2, maxDimensions)
        guard (1...maxDimensions).contains(retained) else {
            throw SigmaError.invalid("Число компонент должно быть от 1 до \(maxDimensions).")
        }
        var presentation = display
        if presentation.axes.isEmpty { presentation.axes = [.init(x: 1, y: retained == 1 ? nil : 2)] }
        guard presentation.axes.count <= 15, presentation.axes.allSatisfy({ $0.isValid(count: retained) }) else {
            throw SigmaError.invalid("Укажите до 15 пар различных осей из выбранных компонент.")
        }
        let passive: Indicators?
        if supplementary.isEmpty, supplementaryNames == nil {
            passive = nil
        } else {
            let data = try encode(supplementary, binary: encoded, names: supplementaryNames, cancellation: cancellation)
            guard data.rows.count == n, data.names.count <= limit / width else {
                throw SigmaError.invalid("Дополнительные столбцы должны содержать столько же строк, сколько основные.")
            }
            passive = data
        }

        var cross = MixedMatrix(rows: width, columns: passive?.names.count ?? 0)
        var passiveCount = Array(repeating: 0.0, count: passive?.names.count ?? 0)
        var burt = MixedMatrix(rows: width, columns: width)
        for (index, row) in active.rows.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            for (offset, i) in row.enumerated() {
                for j in row[offset...] { burt[i, j] += 1 }
            }
            if let passive {
                for j in passive.rows[index] {
                    passiveCount[j] += 1
                    for i in row { cross[i, j] += 1 }
                }
            }
        }
        guard passiveCount.allSatisfy({ $0 > 0 }) else {
            throw SigmaError.invalid("У каждой дополнительной категории должно быть хотя бы одно наблюдение.")
        }
        let masses = (0..<width).map { j in burt[j, j] / Double(n) / Double(variables) }
        guard masses.allSatisfy({ $0 > 0 }) else {
            throw SigmaError.invalid("У каждой основной категории должно быть хотя бы одно наблюдение.")
        }
        let massRoots = masses.map(sqrt)
        let totalInertia = Double(width) / Double(variables) - 1
        let total = Double(n) * Double(variables)
        var gram = MixedMatrix(rows: width, columns: width)
        for j in 0..<width {
            for i in 0...j {
                let root = massRoots[i] * massRoots[j]
                let value = burt[i, j] / Double(variables) / total / root - root
                gram[i, j] = value
                gram[j, i] = value
            }
        }
        guard let eigen = gram.spectralDecomposition() else { throw Statistics.rangeError }
        try cancellation()
        let threshold = totalInertia * Double(width) * Double.ulpOfOne
        var cumulative = 0.0
        let spectrum = eigen.values.reversed().prefix(maxDimensions).map { raw in
            let inertia = raw > threshold ? raw : 0
            let proportion = min(1, inertia / totalInertia)
            cumulative = min(1, cumulative + proportion)
            return Dimension(inertia: inertia, proportion: proportion, cumulative: cumulative)
        }
        let axes = spectrum.prefix(retained).map(\.inertia)
        var basis = MixedMatrix(rows: width, columns: retained)
        for (axis, inertia) in axes.enumerated() where inertia > 0 {
            let index = width - 1 - axis
            let pivot = masses.indices.max { abs(eigen.vectors[$0, index]) < abs(eigen.vectors[$1, index]) } ?? 0
            let sign = eigen.vectors[pivot, index] < 0 ? -1.0 : 1.0
            for row in masses.indices { basis[row, axis] = sign * eigen.vectors[row, index] / massRoots[row] }
        }
        let profiles = masses.indices.map { j in
            let principal = axes.indices.map { basis[j, $0] * sqrt(axes[$0]) }
            return Profile.fitted(name: active.names[j], mass: masses[j], distance: max(0, 1 / (masses[j] * Double(variables)) - 1),
                                  principal: principal, axes: axes, totalInertia: totalInertia)
        }
        let projected = passiveCount.indices.map { j in
            let count = passiveCount[j]
            let principal = axes.indices.map { axis -> Double in
                guard axes[axis] > 0 else { return 0 }
                let average = masses.indices.reduce(0.0) { sum, i in
                    let delta = cross[i, j] / count / Double(variables) - masses[i]
                    return sum + delta * basis[i, axis]
                }
                return average / sqrt(axes[axis])
            }
            return Profile.fitted(name: passive?.names[j] ?? "", mass: count / total, distance: max(0, Double(n) / count - 1),
                                  principal: principal, axes: axes, totalInertia: totalInertia)
        }
        let burtTable = presentation.burtTable ? masses.indices.map { row in
            masses.indices.map { column in Int(burt[min(row, column), max(row, column)]) }
        } : nil
        let result = Result(observations: n, variables: variables, retained: retained, spectrum: spectrum,
                            totalInertia: totalInertia, columns: profiles, supplementary: projected,
                            indicator: presentation.indicatorTable ? active.rows : nil, burt: burtTable, display: presentation)
        try result.validate()
        return result
    }

    private static func encode(_ columns: [Column], binary: Bool, names: Column?,
                               cancellation: () throws -> Void) throws -> Indicators {
        let count = columns.first?.dataRowCount ?? 0
        guard !columns.isEmpty, count >= 2, count <= WorkbookReading.maxCells / columns.count,
              columns.allSatisfy({ $0.dataRowCount == count && $0.values.count >= count }) else {
            throw SigmaError.invalid("Исходные столбцы должны содержать одинаковое число наблюдений.")
        }
        var rows = Array(repeating: [Int](), count: count)
        var labels: [String] = []
        for column in columns {
            try cancellation()
            let values = column.values.prefix(count)
            if binary {
                guard column.kind == .numeric, values.allSatisfy({ $0.number == 0 || $0.number == 1 }) else {
                    throw SigmaError.invalid("Индикаторный столбец «\(column.name)» должен содержать нули и единицы без пропусков.")
                }
                for (row, value) in values.enumerated() where value.number == 1 { rows[row].append(labels.count) }
                labels.append(column.name)
            } else {
                guard values.allSatisfy({ $0 != .missing && $0.number?.isFinite != false }) else {
                    throw SigmaError.invalid("Удалите строки с пропусками перед множественным анализом соответствий.")
                }
                let levels = Set(values).sorted(by: Cell.levelPrecedes)
                let index = Dictionary(uniqueKeysWithValues: levels.enumerated().map { ($1, $0 + labels.count) })
                for (row, value) in values.enumerated() {
                    if let category = index[value] { rows[row].append(category) }
                }
                labels += levels.map { "\(column.name) · \(column.displayText(for: $0))" }
            }
        }
        return Indicators(names: try CorrespondenceAnalysis.labels(names, default: labels), rows: rows)
    }
}

extension MultipleCorrespondence.Result {
    func checkExportSize() throws {
        let width = columns.count
        let profiles = 9 * retained * (width + supplementary.count)
        let matrixRows = (indicator?.count ?? 0) + (burt?.count ?? 0)
        guard 5 + 4 * spectrum.count + profiles + matrixRows * (width + 1) <= WorkbookReading.maxCells else {
            if indicator != nil {
                throw SigmaError.invalid("Отчёт с таблицей индикаторов превышает 1 000 000 ячеек. Повторите MCA без ITABLE или сохраните проект .sigmatab.")
            }
            throw SigmaError.invalid("Таблицы MCA превышают 1 000 000 ячеек. Сократите число категорий или сохраните проект .sigmatab.")
        }
    }

    var exportTables: [MinitabProjectTable] {
        let names = columns.map(\.name)
        var tables: [MinitabProjectTable] = [
            .init(section: nil, title: "Множественные соответствия",
                  headers: ["Наблюдения", "Переменные", "Категории", "Компоненты", "Общая инерция"],
                  rows: [[.number(Double(observations)), .number(Double(variables)), .number(Double(columns.count)),
                          .number(Double(retained)), .number(totalInertia)]]),
            CorrespondenceAnalysis.spectrumTable(spectrum),
            CorrespondenceAnalysis.profileTable("Категории", columns)
        ]
        if !supplementary.isEmpty { tables.append(CorrespondenceAnalysis.profileTable("Дополнительные категории", supplementary)) }
        if let indicator {
            let rows = indicator.enumerated().map { index, selected in
                var row = Array(repeating: Cell.number(0), count: columns.count + 1)
                row[0] = .number(Double(index + 1))
                for i in selected { row[i + 1] = .number(1) }
                return row
            }
            tables.append(.init(section: nil, title: "Индикаторы", headers: ["Строка"] + names, rows: rows))
        }
        if let burt {
            tables.append(.init(section: nil, title: "Таблица Бёрта", headers: ["Категория"] + names,
                                rows: burt.indices.map { i in [Cell.text(names[i])] + burt[i].map { .number(Double($0)) } }))
        }
        return tables
    }
}
