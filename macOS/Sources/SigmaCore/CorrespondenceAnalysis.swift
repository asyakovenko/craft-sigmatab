import Foundation

public enum CorrespondenceAnalysis {
    public enum TableKind: String, CaseIterable, Codable, Identifiable, Sendable {
        case observed = "Частоты"
        case rowProfiles = "Профили строк"
        case columnProfiles = "Профили столбцов"
        case expected = "Ожидаемые частоты"
        case differences = "Разности"
        case chiSquare = "Вклады в χ²"
        case inertia = "Относительные инерции"
        public var id: Self { self }
    }

    public enum Map: String, CaseIterable, Codable, Identifiable, Sendable {
        case rows = "Строки"
        case columns = "Столбцы"
        case symmetric = "Совместная карта"
        case asymmetricRows = "Асимметричная карта строк"
        case asymmetricColumns = "Асимметричная карта столбцов"
        public var id: Self { self }
    }

    public enum Output: String, CaseIterable, Identifiable, Sendable {
        case contingency = "Таблица сопряжённости"
        case rowPrincipal = "Главные координаты строк"
        case rowStandard = "Стандартные координаты строк"
        case columnPrincipal = "Главные координаты столбцов"
        case columnStandard = "Стандартные координаты столбцов"
        public var id: Self { self }
    }

    public struct AxisPair: Codable, Equatable, Sendable {
        public let x: Int
        public let y: Int?
        public init(x: Int, y: Int?) {
            self.x = x
            self.y = y
        }

        func isValid(count: Int) -> Bool {
            (1...count).contains(x) && (y.map { (1...count).contains($0) && $0 != x } ?? (count == 1))
        }
    }

    public struct Display: Codable, Equatable, Sendable {
        public var tables: [TableKind] = []
        public var maps: [Map] = []
        public var axes: [AxisPair] = []
        public var showSupplementary = false
        public init() {}
    }

    public struct Dimension: Codable, Equatable, Sendable {
        public let inertia: Double
        public let proportion: Double
        public let cumulative: Double
    }

    public struct Profile: Codable, Equatable, Sendable {
        public let name: String
        public let mass: Double
        public let inertia: Double
        public let quality: Double
        public let principal: [Double]
        public let standard: [Double?]
        public let correlation: [Double]
        public let contribution: [Double?]
        static func fitted(name: String, mass: Double, distance: Double, principal: [Double],
                           axes: [Double], totalInertia: Double) -> Profile {
            let squared = principal.map { $0 * $0 }
            let correlation = squared.map { distance > 0 ? min(1, $0 / distance) : 0 }
            let standard: [Double?] = zip(principal, axes).map { $1 > 0 ? $0 / sqrt($1) : nil }
            let contribution = standard.map { $0.map { mass * $0 * $0 } }
            return Profile(name: name, mass: mass, inertia: totalInertia > 0 ? mass * distance / totalInertia : 0,
                           quality: min(1, correlation.reduce(0, +)), principal: principal,
                           standard: standard, correlation: correlation, contribution: contribution)
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let table: Table
        public let count: Double
        public let retained: Int
        public let totalInertia: Double
        public let chiSquare: Double
        public let pValue: Double
        public let spectrum: [Dimension]
        public let rows: [Profile]
        public let columns: [Profile]
        public let supplementaryRows: [Profile]
        public let supplementaryColumns: [Profile]
        public let display: Display

        public func report(in sheet: Worksheet, inputs: [String]) -> AnalysisRun {
            AnalysisRun(title: "Простой анализ соответствий", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], correspondence: self)
        }

        public func value(_ kind: TableKind, row: Int, column: Int) -> Double {
            let observed = table.frequencies[row][column]
            let expected = rows[row].mass * columns[column].mass * count
            switch kind {
            case .observed: return observed
            case .rowProfiles: return observed / count / rows[row].mass
            case .columnProfiles: return observed / count / columns[column].mass
            case .expected: return expected
            case .differences: return observed - expected
            case .chiSquare, .inertia:
                let normalized = (observed - expected) / sqrt(expected)
                let cell = normalized * normalized
                return kind == .chiSquare ? cell : chiSquare > 0 ? cell / chiSquare : 0
            }
        }

        public func output(_ kind: Output) -> [Column] {
            if kind == .contingency {
                return table.columnNames.indices.map { index in
                    Column(id: "", name: table.columnNames[index], kind: .numeric,
                           values: table.frequencies.map { .number($0[index]) })
                }
            }
            let profiles = kind == .rowPrincipal || kind == .rowStandard ? rows + supplementaryRows : columns + supplementaryColumns
            let standard = kind == .rowStandard || kind == .columnStandard
            return (0..<retained).map { axis in
                let values: [Cell] = profiles.map {
                    let coordinate = standard ? $0.standard[axis] : $0.principal[axis]
                    return coordinate.map(Cell.number) ?? .missing
                }
                return Column(id: "", name: "\(kind.rawValue) \(axis + 1)", kind: .numeric, values: values)
            }
        }

        func validate() throws {
            let n = table.rowNames.count, m = table.columnNames.count
            let limit = WorkbookReading.maxCells
            func vector(_ values: [Double], unit: Bool = false) -> Bool {
                values.count == retained && values.allSatisfy { $0.isFinite && (!unit || (0...1).contains($0)) }
            }
            func optional(_ values: [Double?]) -> Bool {
                values.count == retained && values.allSatisfy { $0?.isFinite ?? true }
            }
            guard n >= 2, m >= 2, n <= limit / m, retained >= 1, retained < min(n, m),
                  count.isFinite, count > 0, totalInertia.isFinite, totalInertia >= 0,
                  chiSquare.isFinite, chiSquare >= 0, (0...1).contains(pValue),
                  spectrum.count == min(n, m) - 1,
                  spectrum.allSatisfy({ (0...1).contains($0.proportion) && (0...1).contains($0.cumulative) &&
                      $0.inertia.isFinite && $0.inertia >= 0 }),
                  table.frequencies.count == n,
                  table.frequencies.allSatisfy({ $0.count == m && $0.allSatisfy(validFrequency) }),
                  rows.map(\.name) == table.rowNames, columns.map(\.name) == table.columnNames,
                  supplementaryRows.count <= limit / m, supplementaryColumns.count <= limit / n,
                  (n + m + supplementaryRows.count + supplementaryColumns.count) <= limit / retained,
                  (rows + columns + supplementaryRows + supplementaryColumns).allSatisfy({ profile in
                      profile.mass.isFinite && profile.mass > 0 && profile.inertia.isFinite && profile.inertia >= 0 &&
                          (0...1).contains(profile.quality) && vector(profile.principal) && optional(profile.standard) &&
                          vector(profile.correlation, unit: true) && optional(profile.contribution)
                  }),
                  !display.axes.isEmpty, display.axes.count <= 15, display.axes.allSatisfy({ $0.isValid(count: retained) })
            else { throw SigmaError.invalid("Повреждён сохранённый анализ соответствий.") }
        }
    }

    static let invalidTable = SigmaError.invalid("Нужна таблица сопряжённости минимум из двух строк и двух столбцов с целыми неотрицательными частотами.")

    static func validFrequency(_ value: Double) -> Bool {
        value.isFinite && value >= 0 && value.rounded(.towardZero) == value
    }

    public static func fit(_ table: Table, components: Int? = nil, supplementaryRows: [Supplement] = [],
                           supplementaryColumns: [Supplement] = [], display: Display = Display(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let n = table.rowNames.count, m = table.columnNames.count, dimensions = min(n, m) - 1
        let limit = WorkbookReading.maxCells
        guard n >= 2, m >= 2, n <= limit / m,
              table.frequencies.count == n, table.frequencies.allSatisfy({ $0.count == m && $0.allSatisfy(validFrequency) })
        else { throw invalidTable }
        let retained = components ?? min(2, dimensions)
        guard (1...dimensions).contains(retained) else { throw SigmaError.invalid("Число осей должно быть от 1 до \(dimensions).") }
        guard supplementaryRows.count <= limit / m, supplementaryColumns.count <= limit / n,
              n + m + supplementaryRows.count + supplementaryColumns.count <= limit / retained else { throw invalidTable }
        var presentation = display
        if presentation.axes.isEmpty { presentation.axes = [AxisPair(x: 1, y: retained > 1 ? 2 : nil)] }
        guard presentation.axes.count <= 15, presentation.axes.allSatisfy({ $0.isValid(count: retained) }) else {
            throw SigmaError.invalid("Укажите до 15 пар различных осей из выбранных компонент.")
        }

        let rowTotals = table.frequencies.map { $0.reduce(0, +) }
        let colTotals = (0..<m).map { j in table.frequencies.reduce(0.0) { $0 + $1[j] } }
        let total = rowTotals.reduce(0, +)
        guard total.isFinite, rowTotals.allSatisfy({ $0 > 0 }), colTotals.allSatisfy({ $0 > 0 }) else {
            throw SigmaError.invalid("Суммы всех строк и столбцов таблицы должны быть положительными.")
        }
        let rm = rowTotals.map { $0 / total }, cm = colTotals.map { $0 / total }
        var residuals = MixedMatrix(rows: n, columns: m)
        for j in 0..<m {
            try cancellation()
            for i in 0..<n {
                let expected = rm[i] * cm[j]
                residuals[i, j] = (table.frequencies[i][j] / total - expected) / sqrt(expected)
            }
        }
        guard residuals.values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let inertia = LinearRegression.dot(residuals.values, residuals.values)
        let chiSquare = inertia * total
        let smallerIsColumn = m <= n
        let gram = residuals.multiply(residuals, transpose: smallerIsColumn, transposeOther: !smallerIsColumn)
        guard chiSquare.isFinite, let eigen = gram.spectralDecomposition() else { throw Statistics.rangeError }
        try cancellation()
        // Use the smaller Gram matrix. A null axis has no defined standard coordinates.
        let threshold = max(inertia * Double(max(n, m)) * Double.ulpOfOne, 4 * Double.ulpOfOne * Double.ulpOfOne)
        var rowCoordinates = Array(repeating: [Double](), count: n)
        var colCoordinates = Array(repeating: [Double](), count: m)
        var spectrum: [Dimension] = []
        var cumulative = 0.0
        for (axis, index) in eigen.values.indices.reversed().prefix(dimensions).enumerated() {
            let value = eigen.values[index] > threshold ? eigen.values[index] : 0
            let proportion = inertia > 0 ? min(1, value / inertia) : 0
            cumulative = min(1, cumulative + proportion)
            spectrum.append(Dimension(inertia: value, proportion: proportion, cumulative: cumulative))
            guard axis < retained else { continue }
            var row = Array(repeating: 0.0, count: n), column = Array(repeating: 0.0, count: m)
            if value > 0 {
                let vector = MixedMatrix(column: (0..<gram.rows).map { eigen.vectors[$0, index] })
                let sigma = sqrt(value)
                if smallerIsColumn {
                    let projected = residuals.multiply(vector)
                    row = rm.indices.map { projected[$0, 0] / sqrt(rm[$0]) }
                    column = cm.indices.map { vector[$0, 0] * sigma / sqrt(cm[$0]) }
                } else {
                    let projected = residuals.multiply(vector, transpose: true)
                    row = rm.indices.map { vector[$0, 0] * sigma / sqrt(rm[$0]) }
                    column = cm.indices.map { projected[$0, 0] / sqrt(cm[$0]) }
                }
            }
            let pivot = row.max { abs($0) < abs($1) } ?? 0
            let sign = pivot < 0 ? -1.0 : 1.0
            for i in row.indices { rowCoordinates[i].append(sign * row[i]) }
            for j in column.indices { colCoordinates[j].append(sign * column[j]) }
        }

        let axes = spectrum.prefix(retained).map(\.inertia)
        let rows = rm.indices.map { i in
            let sum = cm.indices.reduce(0.0) { $0 + residuals[i, $1] * residuals[i, $1] }
            return Profile.fitted(name: table.rowNames[i], mass: rm[i], distance: sum / rm[i],
                                  principal: rowCoordinates[i], axes: axes, totalInertia: inertia)
        }
        let columns = cm.indices.map { j in
            let sum = rm.indices.reduce(0.0) { $0 + residuals[$1, j] * residuals[$1, j] }
            return Profile.fitted(name: table.columnNames[j], mass: cm[j], distance: sum / cm[j],
                                  principal: colCoordinates[j], axes: axes, totalInertia: inertia)
        }
        func supplement(_ input: Supplement, against other: [Profile]) throws -> Profile {
            try cancellation()
            let count = input.frequencies.reduce(0, +)
            guard input.frequencies.count == other.count, count.isFinite, count > 0 else {
                throw SigmaError.invalid("У дополнительного профиля «\(input.name)» должна быть положительная сумма частот.")
            }
            let fractions = input.frequencies.map { $0 / count }
            let distance = zip(fractions, other).reduce(0.0) {
                let delta = ($1.0 - $1.1.mass) / sqrt($1.1.mass)
                return $0 + delta * delta
            }
            let principal = (0..<retained).map { axis in
                zip(fractions, other).reduce(0.0) { $0 + $1.0 * ($1.1.standard[axis] ?? 0) }
            }
            return Profile.fitted(name: input.name, mass: count / total, distance: distance, principal: principal,
                                  axes: axes, totalInertia: inertia)
        }
        let result = Result(table: table, count: total, retained: retained, totalInertia: inertia, chiSquare: chiSquare,
                            pValue: try ChiSquare.survival(chiSquare, df: (n - 1) * (m - 1)), spectrum: spectrum,
                            rows: rows, columns: columns, supplementaryRows: try supplementaryRows.map { try supplement($0, against: columns) },
                            supplementaryColumns: try supplementaryColumns.map { try supplement($0, against: rows) }, display: presentation)
        try result.validate()
        return result
    }
}

extension CorrespondenceAnalysis {
    static func spectrumTable(_ spectrum: [Dimension]) -> MinitabProjectTable {
        .init(section: nil, title: "Спектр", headers: ["Ось", "Инерция", "Доля", "Накопленная доля"],
              rows: spectrum.enumerated().map { index, value in
                  [.number(Double(index + 1)), .number(value.inertia), .number(value.proportion), .number(value.cumulative)]
              })
    }

    static func profileTable(_ name: String, _ profiles: [Profile]) -> MinitabProjectTable {
        let rows: [[Cell]] = profiles.flatMap { profile in
            profile.principal.indices.map { axis in
                [.text(profile.name), .number(Double(axis + 1)), .number(profile.quality), .number(profile.mass),
                 .number(profile.inertia), .number(profile.principal[axis]), profile.standard[axis].map(Cell.number) ?? .missing,
                 .number(profile.correlation[axis]), profile.contribution[axis].map(Cell.number) ?? .missing]
            }
        }
        return .init(section: nil, title: name,
                     headers: ["Профиль", "Ось", "Качество", "Масса", "Инерция", "Координата", "Стандартная", "Корр.", "Вклад"],
                     rows: rows)
    }
}

extension CorrespondenceAnalysis.Result {
    func checkExportSize() throws {
        let profiles = rows.count + columns.count + supplementaryRows.count + supplementaryColumns.count
        var cells = 5 + 4 * spectrum.count + 9 * retained * profiles
        guard Set(display.tables).count == display.tables.count else { throw WorkbookReading.archiveError }
        for kind in display.tables {
            let transpose = kind == .columnProfiles
            let height = transpose ? columns.count : rows.count
            let width = transpose ? rows.count : columns.count
            let margins = kind == .observed || kind == .expected || kind == .rowProfiles || transpose
            let headers = width + (margins ? 2 : 1)
            guard headers <= 2_048 else {
                throw SigmaError.invalid("Для «\(kind.rawValue)» нужно более 2 048 столбцов. Отмените вывод этой таблицы или сохраните проект .sigmatab.")
            }
            cells += headers * (height + (margins ? 1 : 0))
        }
        guard cells <= WorkbookReading.maxCells else {
            throw SigmaError.invalid("Таблицы анализа соответствий превышают 1 000 000 ячеек. Сократите число таблиц или сохраните проект .sigmatab.")
        }
    }

    var exportTables: [MinitabProjectTable] {
        var tables: [MinitabProjectTable] = [
            .init(section: nil, title: "Соответствия", headers: ["Всего", "Компоненты", "Общая инерция", "χ²", "p"],
                  rows: [[.number(count), .number(Double(retained)), .number(totalInertia), .number(chiSquare), .number(pValue)]]),
            CorrespondenceAnalysis.spectrumTable(spectrum),
            CorrespondenceAnalysis.profileTable("Профили строк по осям", rows),
            CorrespondenceAnalysis.profileTable("Профили столбцов по осям", columns)
        ]
        if !supplementaryRows.isEmpty { tables.append(CorrespondenceAnalysis.profileTable("Дополнительные строки", supplementaryRows)) }
        if !supplementaryColumns.isEmpty { tables.append(CorrespondenceAnalysis.profileTable("Дополнительные столбцы", supplementaryColumns)) }
        for kind in display.tables {
            let transpose = kind == .columnProfiles
            let vertical = transpose ? columns : rows
            let horizontal = transpose ? rows : columns
            let masses = kind == .rowProfiles || kind == .columnProfiles
            let totals = kind == .observed || kind == .expected
            var values: [[Cell]] = vertical.indices.map { i in
                var cells: [Cell] = [.text(vertical[i].name)]
                for j in horizontal.indices {
                    cells.append(.number(value(kind, row: transpose ? j : i, column: transpose ? i : j)))
                }
                if masses { cells.append(.number(vertical[i].mass)) }
                if totals { cells.append(.number(vertical[i].mass * count)) }
                return cells
            }
            if masses { values.append([.text("Масса")] + horizontal.map { .number($0.mass) } + [.missing]) }
            if totals { values.append([.text("Итого")] + horizontal.map { .number($0.mass * count) } + [.number(count)]) }
            let headers = ["Профиль"] + horizontal.map(\.name) + (masses ? ["Масса"] : totals ? ["Итого"] : [])
            tables.append(.init(section: nil, title: kind.rawValue, headers: headers, rows: values))
        }
        return tables
    }
}
