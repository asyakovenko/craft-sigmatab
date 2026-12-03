import Foundation

extension MixtureDesign {
    public static let customTitle = "Определить собственный план смеси"

    public struct Existing: Sendable {
        public let components: [String]
        public var process: [String] = []
        public var amount: String?
        public var boundsTotal: Double?
        public var lower: [Double]?
        public var upper: [Double]?
        public var constraints: [Constraint] = []
        public var standardOrder: String?
        public var runOrder: String?
        public var pointType: String?
        public var block: String?
        public var storeParameters = false

        public init(components: [String]) { self.components = components }
    }

    private enum ExistingRole: Int, CaseIterable {
        case standardOrder, runOrder, pointType, block

        var name: String {
            switch self {
            case .standardOrder: "StdOrder"
            case .runOrder: "RunOrder"
            case .pointType: "PtType"
            case .block: "Blocks"
            }
        }

        func isValid(_ value: Int, runs: Int, components: Int) -> Bool {
            switch self {
            case .standardOrder, .runOrder: (1...runs).contains(value)
            case .pointType: (-1...components).contains(value)
            case .block: value > 0
            }
        }
    }

    public static func define(in sheet: Worksheet, options: Existing,
                              cancellation: () throws -> Void = {}) throws -> Worksheet {
        let count = options.components.count
        let roles = [options.standardOrder, options.runOrder, options.pointType, options.block]
        let ids = options.components + options.process + roles.compactMap { $0 } + [options.amount].compactMap { $0 }
        let available = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let components = options.components.compactMap { available[$0] }
        let process = options.process.compactMap { available[$0] }
        let amount = options.amount.flatMap { available[$0] }
        guard (2...20).contains(count), options.process.count <= 7, Set(ids).count == ids.count,
              ids.allSatisfy({ available[$0] != nil }), components.allSatisfy({ $0.kind == .numeric }),
              process.allSatisfy({ $0.kind != .dateSerial }), amount == nil || (amount?.kind == .numeric && process.isEmpty)
        else { throw SigmaError.invalid("Укажите разные столбцы. Количество смеси можно задать вместо процессных переменных.") }

        let runs = components.map(\.dataRowCount).max() ?? 0
        guard runs > 0, runs <= sheet.rowCount else { throw SigmaError.invalid("На листе нет опытов смеси.") }
        var observedLower = Array(repeating: Double.infinity, count: count)
        var observedUpper = Array(repeating: -Double.infinity, count: count)
        var totals = Set<Double>()
        var amounts: [[Double]] = []
        var commonTotal: Double?
        for row in 0..<runs {
            try cancellation()
            let values = components.compactMap { column in
                column.values.indices.contains(row) ? column.values[row].number : nil
            }
            guard values.count == count, values.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw SigmaError.invalid("В строке \(row + 1) заполните все компоненты неотрицательными количествами.")
            }
            let sum = values.reduce(0, +)
            let total: Double
            if let amount {
                guard amount.values.indices.contains(row), let declared = amount.values[row].number else {
                    throw SigmaError.invalid("Укажите количество смеси в строке \(row + 1).")
                }
                total = declared
            } else {
                if commonTotal == nil { commonTotal = sum }
                total = commonTotal ?? sum
            }
            guard sum.isFinite, total.isFinite, total > 0, abs(sum - total) <= 1e-7 * max(total, 1) else {
                throw SigmaError.invalid("Сумма компонентов в строке \(row + 1) должна совпадать с количеством смеси.")
            }
            totals.insert(total)
            for i in values.indices {
                observedLower[i] = min(observedLower[i], values[i])
                observedUpper[i] = max(observedUpper[i], values[i])
            }
            amounts.append(values)
        }

        let orderedTotals = totals.sorted()
        guard amount == nil || (2...5).contains(orderedTotals.count),
              let firstTotal = orderedTotals.first else {
            throw SigmaError.invalid("В столбце количества смеси должно быть от двух до пяти значений.")
        }
        let boundsTotal = options.boundsTotal ?? firstTotal
        guard totals.contains(boundsTotal) else {
            throw SigmaError.invalid("Для границ выберите одно из количеств в плане.")
        }
        let layoutTotals = [boundsTotal] + orderedTotals.filter { $0 != boundsTotal }
        let lower = options.lower ?? observedLower
        let upper = options.upper ?? observedUpper
        let constraints = options.constraints
        guard lower.count == count, upper.count == count,
              zip(lower, upper).allSatisfy({ $0.0.isFinite && $0.1.isFinite && $0.0 >= 0 && $0.0 <= $0.1 }),
              lower.reduce(0, +) < boundsTotal, constraints.count <= 10,
              constraints.allSatisfy({ rule in
                  rule.coefficients.count == count && rule.coefficients.allSatisfy(\.isFinite)
                      && (rule.lower != nil || rule.upper != nil)
                      && (rule.lower?.isFinite ?? true) && (rule.upper?.isFinite ?? true)
                      && (rule.lower ?? -.infinity) <= (rule.upper ?? .infinity)
              }) else { throw SigmaError.invalid("Проверьте границы компонентов и линейные ограничения смеси.") }
        for (row, values) in amounts.enumerated() {
            try cancellation()
            let margin = 1e-7 * max(1, values.reduce(0, +))
            let inBounds = values.indices.allSatisfy { values[$0] >= lower[$0] - margin && values[$0] <= upper[$0] + margin }
            let inConstraints = constraints.allSatisfy { rule in
                let value = LinearRegression.dot(values, rule.coefficients)
                return value.isFinite && value >= (rule.lower ?? -.infinity) - margin && value <= (rule.upper ?? .infinity) + margin
            }
            guard inBounds, inConstraints else {
                throw SigmaError.invalid("Строка \(row + 1) находится вне заданных ограничений смеси.")
            }
        }

        let processLevels = try process.map { column in
            let values = Array(column.values.prefix(runs))
            let levels = Set(values).sorted(by: Cell.levelPrecedes)
            guard values.count == runs, levels.count == 2, !values.contains(.missing),
                  MinitabFactorialDesignFormat.valid(levels, isText: column.kind == .text) else {
                throw SigmaError.invalid("Для процессной переменной «\(column.name)» нужны два уровня и заполненные строки.")
            }
            return levels
        }
        var roleIDs = roles
        var additions: [Column] = []
        var addedRoles: [ExistingRole] = []
        for role in ExistingRole.allCases {
            if let id = roles[role.rawValue], let column = available[id] {
                let cells = column.values.prefix(runs)
                let values = cells.compactMap { $0.number.flatMap(Int.init(exactly:)) }
                guard column.kind == .numeric, values.count == runs,
                      values.allSatisfy({ role.isValid($0, runs: runs, components: count) }),
                      role.rawValue > ExistingRole.runOrder.rawValue || Set(values).count == runs
                else { throw SigmaError.invalid("Проверьте значения столбца «\(column.name)» для роли \(role.name).") }
            } else {
                let isOrder = role == .standardOrder || role == .runOrder
                let values = (1...runs).map { Cell.number(isOrder ? Double($0) : 1) }
                additions.append(Column(id: "", name: role.name, kind: .numeric, values: values))
                addedRoles.append(role)
            }
        }

        if options.storeParameters {
            func field(_ name: String, _ values: [Double?]) -> Column {
                Column(id: "", name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
            }
            additions += [
                field("MixTotals", layoutTotals.map(Optional.some)),
                field("Lower", lower.map(Optional.some)),
                field("Upper", upper.map(Optional.some))
            ]
            for (index, rule) in constraints.enumerated() {
                additions.append(field("Linear\(index + 1)", [rule.lower] + rule.coefficients.map(Optional.some) + [rule.upper]))
            }
        }
        var draft = sheet
        if let length = additions.map({ $0.values.count }).max() {
            let reserved = Set(sheet.columns.map { $0.name.lowercased() })
            var names = reserved
            let columns = additions.map { column -> Column in
                var column = column
                let original = column.name
                var suffix = 2
                while !names.insert(column.name.lowercased()).inserted {
                    column.name = original + "_" + String(suffix)
                    suffix += 1
                }
                column.storedRowCount = column.values.count
                column.values += Array(repeating: .missing, count: length - column.values.count)
                return column
            }
            try draft.storeNumericColumns(columns)
        }
        let appended = Array(draft.columns.dropFirst(sheet.columns.count)).map(\.id)
        for (role, id) in zip(addedRoles, appended) { roleIDs[role.rawValue] = id }
        let assigned = roleIDs.compactMap { $0 }
        guard assigned.count == ExistingRole.allCases.count else { throw Statistics.rangeError }

        var layout = Layout(kind: .extremeVertices, degree: 1, components: options.components, lower: lower, upper: upper,
                            total: layoutTotals, unit: .amount, constraints: constraints, process: options.process,
                            processLevels: processLevels, amount: options.amount,
                            standardOrder: assigned[0], runOrder: assigned[1], pointType: assigned[2], block: assigned[3])
        if options.storeParameters {
            let ids = Array(appended.dropFirst(addedRoles.count))
            layout.parameterColumns = .init(totals: ids[0], lower: ids[1], upper: ids[2], linear: Array(ids.dropFirst(3)))
        }
        if layout != sheet.mixturePlan { draft.dataRevision = UUID() }
        draft.factorialLayout = nil
        draft.responseSurfacePlan = nil
        draft.taguchiPlan = nil
        draft.mixturePlan = layout
        return draft
    }
}
