import Foundation

public enum ExistingFactorialDesign {
    public static let title = "Определить собственный факторный план"
    public static let screeningTitle = "Определить собственный отсеивающий план"
    public static let surfaceTitle = "Определить собственный план поверхности отклика"

    public enum Kind: String, CaseIterable, Sendable {
        case twoLevel = "CFFD", generalFull = "CGFD", splitPlot = "CSPD", responseSurface = "CRSD"
        case definitiveScreening = "CDSD"

        public var title: String {
            switch self {
            case .twoLevel: "Двухуровневый факторный"
            case .generalFull: "Общий полный факторный"
            case .splitPlot: "Двухуровневый с трудноизменяемыми факторами"
            case .responseSurface: "Поверхность отклика"
            case .definitiveScreening: "Определяющий отсеивающий"
            }
        }

        public var maximumFactors: Int {
            switch self {
            case .twoLevel: 50
            case .generalFull: 15
            case .splitPlot: 7
            case .responseSurface: 10
            case .definitiveScreening: 48
            }
        }
    }

    public struct Options: Sendable {
        public let kind: Kind
        public internal(set) var factors: [String]
        public var coded = false
        public var levels: [String: [Cell]] = [:]
        public var standardOrder: String?
        public var runOrder: String?
        public var pointType: String?
        public var block: String?
        public var wholePlots: String?
        public var wholePlotSize: Int?
        public var hardToChange: [String] = []
        public var categorical: Set<String> = []
        public var surfaceKind = ResponseSurfaceAnalysis.Kind.centralComposite

        public init(kind: Kind, factors: [String]) {
            self.kind = kind
            self.factors = factors
        }
    }

    public static func suggestedLevels(for column: Column, kind: Kind, coded: Bool) -> [Cell] {
        let observed = Set(column.values.filter { $0 != .missing })
        let ordered = column.levelOrder?.filter(observed.contains)
        let sorted = ordered.flatMap { $0.count == observed.count ? $0 : nil } ?? observed.sorted(by: Cell.levelPrecedes)
        if kind == .generalFull || column.kind == .text { return sorted }
        if coded { return [.number(-1), .number(1)] }
        return [sorted.min(by: Cell.levelPrecedes), sorted.max(by: Cell.levelPrecedes)].compactMap { $0 }
    }

    public static func define(in sheet: Worksheet, options: Options,
                              cancellation: () throws -> Void = {}) throws -> Worksheet {
        let general = options.kind == .generalFull
        let split = options.kind == .splitPlot
        let surface = options.kind == .responseSurface
        let screening = options.kind == .definitiveScreening
        let pointName = options.kind == .twoLevel ? "CenterPt" : "PtType"
        var roleIDs = [options.standardOrder, options.runOrder, options.pointType, options.block, options.wholePlots]
        let available = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let ids = options.factors + roleIDs.compactMap { $0 }
        let factorIDs = Set(options.factors)
        let factors = options.factors.compactMap { available[$0] }
        guard (2...options.kind.maximumFactors).contains(factors.count),
              ids.count == Set(ids).count, ids.allSatisfy({ available[$0] != nil }),
              factors.allSatisfy({ $0.kind != .dateSerial }),
              Set(options.levels.keys).isSubset(of: factorIDs) else {
            throw SigmaError.invalid("Укажите разные столбцы факторов и отдельных ролей плана.")
        }
        var categorical = surface || screening ? options.categorical.union(factors.filter { $0.kind == .text }.map(\.id)) : []
        if screening, options.coded {
            categorical.formUnion(factors.filter { column in
                options.levels[column.id]?.first.map { $0.number == nil } == true
            }.map(\.id))
        }
        guard categorical.isSubset(of: factorIDs) else {
            throw SigmaError.invalid("Категориальный фактор должен входить в список факторов плана.")
        }
        let continuous = factors.filter { !categorical.contains($0.id) }
        if surface {
            let minimum = options.surfaceKind == .boxBehnken ? 3 : 2
            guard options.surfaceKind != .definitiveScreening,
                  continuous.count >= minimum,
                  continuous.allSatisfy({ $0.kind == .numeric }) else {
                throw SigmaError.invalid("Укажите не менее \(minimum) числовых непрерывных факторов плана.")
            }
        }
        let hard = Set(options.hardToChange)
        if split {
            guard (1...min(3, factors.count - 1)).contains(hard.count),
                  hard.count == options.hardToChange.count, hard.isSubset(of: factorIDs),
                  (options.wholePlots == nil) != (options.wholePlotSize == nil) else {
                throw SigmaError.invalid("Укажите трудноизменяемые факторы и столбец либо размер целых участков.")
            }
        } else if !hard.isEmpty || options.wholePlots != nil || options.wholePlotSize != nil {
            throw SigmaError.invalid("Целые участки используются в плане с трудноизменяемыми факторами.")
        }
        let runs = factors.compactMap { $0.values.lastIndex { $0 != .missing } }.max().map { $0 + 1 } ?? 0
        guard runs >= 2, runs <= sheet.rowCount else {
            throw SigmaError.invalid("На листе должно быть не менее двух опытов факторного плана.")
        }

        var levels: [String: [Cell]] = [:]
        for column in factors {
            try cancellation()
            let observed = Set(column.values.prefix(runs).filter { $0 != .missing })
            let category = categorical.contains(column.id)
            let pair = options.levels[column.id] ?? suggestedLevels(for: column, kind: category ? .generalFull : options.kind, coded: options.coded)
            let text = column.kind == .text || (!surface && options.coded && pair.first?.number == nil)
            let codedLabels = screening && options.coded && text && column.kind == .numeric
            guard observed.count >= 2, general || (surface && category) || pair.count == 2,
                  MinitabFactorialDesignFormat.valid(pair, isText: text),
                  pair.allSatisfy({ $0.number != nil || $0.text.utf16.count <= 80 }) else {
                throw SigmaError.invalid("Проверьте уровни фактора «\(column.name)».")
            }
            if column.kind == .text || category || (general && !options.coded) {
                let allowed: Set<Cell> = codedLabels ? [.number(-1), .number(1)] : Set(pair)
                guard observed == allowed else {
                    throw SigmaError.invalid("Уровни фактора «\(column.name)» должны совпадать с данными листа.")
                }
            }
            if (surface || screening) && !category {
                guard let low = pair.first?.number, let high = pair.last?.number, low < high,
                      LinearRegressionModel.InputCoding(low: low, high: high) != nil else {
                    throw SigmaError.invalid("Нижний уровень «\(column.name)» должен быть меньше верхнего.")
                }
            }
            if general && options.coded && column.kind == .numeric {
                let codes = (1...pair.count).map { Cell.number(Double($0)) }
                guard observed == Set(codes) else {
                    throw SigmaError.invalid("Коды уровней «\(column.name)» должны идти от 1 до \(pair.count).")
                }
            }
            levels[column.id] = pair
        }

        let roleNames = ["StdOrder", "RunOrder", pointName, "Blocks", "WholePlots"]
        var usedNames = Set(sheet.columns.map { $0.name.lowercased() })
        var added: [Column] = []
        var addedRoles: [Int] = []
        var groups: [Cell: Int] = [:]
        var wholePlotValues: [Cell] = []
        for index in roleNames.indices.prefix(split ? 5 : 4) {
            try cancellation()
            let name = roleNames[index]
            let cells: [Cell]
            if let id = roleIDs[index], let column = available[id] {
                cells = Array(column.values.prefix(runs))
                let valid: Bool
                if index >= 3 {
                    valid = column.kind != .dateSerial && cells.allSatisfy { $0 != .missing }
                } else if index == 2 {
                    let integers = cells.compactMap { $0.number.flatMap(Int.init(exactly:)) }
                    let codes = screening ? 0...2 : general || split || surface ? -1...2 : 0...1
                    valid = column.kind == .numeric && integers.count == runs && integers.allSatisfy(codes.contains)
                } else {
                    valid = column.kind == .numeric && cells.allSatisfy { $0.number?.isFinite == true }
                }
                guard cells.count == runs, valid, column.values.dropFirst(runs).allSatisfy({ $0 == .missing }) else {
                    throw SigmaError.invalid("Проверьте значения столбца «\(column.name)» для роли \(name).")
                }
            } else {
                if index == 4 {
                    guard let size = options.wholePlotSize, (1..<runs).contains(size), runs.isMultiple(of: size) else {
                        throw SigmaError.invalid("Размер целого участка должен делить число опытов на равные группы.")
                    }
                    cells = (0..<runs).map { .number(Double($0 / size + 1)) }
                } else {
                    cells = (1...runs).map { .number(index < 2 ? Double($0) : 1) }
                }
                var unique = name
                var suffix = 2
                while !usedNames.insert(unique.lowercased()).inserted {
                    unique = name + "_" + String(suffix)
                    suffix += 1
                }
                added.append(Column(id: "", name: unique, kind: .numeric, values: cells))
                addedRoles.append(index)
            }
            if index == 4 { wholePlotValues = cells }
        }

        if split {
            let hardColumns = factors.filter { hard.contains($0.id) }
            var firstRows: [Cell: Int] = [:]
            for (row, plot) in wholePlotValues.enumerated() {
                if row.isMultiple(of: 256) { try cancellation() }
                let first = firstRows[plot, default: row]
                firstRows[plot] = first
                groups[plot, default: 0] += 1
                for column in hardColumns where column.values[row] == .missing || column.values[row] != column.values[first] {
                    throw SigmaError.invalid("Фактор «\(column.name)» должен быть постоянным внутри целого участка \(plot.text).")
                }
            }
            guard groups.count >= 2 else { throw SigmaError.invalid("Укажите не менее двух целых участков.") }
        }

        var draft = sheet
        if !added.isEmpty {
            try draft.storeNumericColumns(added)
            for (index, column) in zip(addedRoles, draft.columns.dropFirst(sheet.columns.count)) {
                roleIDs[index] = column.id
            }
        }
        let orderedFactors = surface ? continuous.map(\.id) + options.factors.filter(categorical.contains) : options.factors
        var layout = FactorialAnalysis.Layout(factors: orderedFactors, block: roleIDs[3], center: roleIDs[2],
                                               runOrder: roleIDs[1], coded: options.coded, levels: levels,
                                               isGeneralFull: general ? true : nil, standardOrder: roleIDs[0])
        if let whole = roleIDs[4] {
            let sizes = Set(groups.values)
            layout.splitPlot = .init(wholePlots: whole, hardToChange: options.hardToChange,
                                     baseWholePlots: groups.count, baseSubplots: sizes.count == 1 ? sizes.first : nil,
                                     wholeReplicates: 1, subplotReplicates: 1, fraction: nil)
        }
        var surfaceLayout: ResponseSurfaceAnalysis.Layout?
        if surface || screening {
            let kind = screening ? ResponseSurfaceAnalysis.Kind.definitiveScreening : options.surfaceKind
            let alpha = kind == .centralComposite
                ? axialDistance(continuous, points: options.pointType.flatMap { available[$0] }, levels: levels, coded: options.coded) : nil
            surfaceLayout = .init(kind: kind, alpha: alpha, columns: layout, categorical: categorical)
        }
        let factorialLayout = surfaceLayout == nil ? layout : nil
        if sheet.factorialLayout != factorialLayout || sheet.responseSurfacePlan != surfaceLayout || sheet.taguchiPlan != nil || sheet.mixturePlan != nil {
            draft.dataRevision = UUID()
        }
        draft.factorialLayout = factorialLayout
        draft.responseSurfacePlan = surfaceLayout
        draft.taguchiPlan = nil
        draft.mixturePlan = nil
        return draft
    }

    private static func axialDistance(_ factors: [Column], points: Column?, levels: [String: [Cell]], coded: Bool) -> Double? {
        guard let points else { return nil }
        let coding = factors.map { factor -> LinearRegressionModel.InputCoding? in
            guard !coded, let pair = levels[factor.id], let low = pair[0].number, let high = pair[1].number else { return nil }
            return .init(low: low, high: high)
        }
        var alpha: Double?
        for row in points.values.indices where points.values[row] == .number(-1) {
            let coordinates = zip(factors, coding).compactMap { factor, transform -> Double? in
                guard factor.values.indices.contains(row), let value = factor.values[row].number else { return nil }
                return abs(transform.map { (value - $0.midpoint) / $0.halfSpan } ?? value)
            }
            guard coordinates.count == factors.count, let distance = coordinates.max(), distance.isFinite, distance > 0,
                  coordinates.filter({ $0 > 1e-7 }).count == 1,
                  alpha.map({ abs($0 - distance) <= 1e-7 * max($0, distance) }) ?? true else { return nil }
            alpha = distance
        }
        return alpha
    }
}
