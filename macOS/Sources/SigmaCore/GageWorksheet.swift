import Foundation

public enum GageWorksheet {
    public enum Study: String, CaseIterable, Identifiable, Sendable {
        case measurement, attribute
        public var id: Self { self }
        public var title: String {
            switch self {
            case .measurement: "Лист измерений Gage R&R"
            case .attribute: "Лист атрибутивных оценок"
            }
        }
    }

    public enum Order: String, CaseIterable, Identifiable, Sendable {
        case standard, all, within, withinRandomOperators
        public var id: Self { self }
        public var title: String {
            switch self {
            case .standard: "Стандартный порядок"
            case .all: "Перемешать все испытания"
            case .within: "Перемешать в блоках операторов"
            case .withinRandomOperators: "Перемешать блоки операторов и испытания"
            }
        }
    }

    public struct Options: Sendable {
        public var study = Study.measurement
        public var partCount = 10
        public var operatorCount = 3
        public var replicateCount = 2
        public var partNames: [String]?
        public var operatorNames: [String]?
        public var standards: [Cell]?
        public var standardLevels: [Cell]?
        public var reference: Cell?
        public var numericRatings = false
        public var order = Order.within
        public var base: Double?
        public var storeStandardOrder = false
        public init() {}
    }

    enum Field {
        case run, standardOrder, part, appraiser, trial, response, reference
    }

    public struct Plan: Sendable {
        public let options: Options
        public let standardOrder: [Int]
        public var rowCount: Int { standardOrder.count }
        private let parts: [Cell]
        private let operators: [Cell]
        private let referenceOrder: [Cell]?

        fileprivate init(options: Options, standardOrder: [Int], parts: [Cell], operators: [Cell], referenceOrder: [Cell]?) {
            self.options = options
            self.standardOrder = standardOrder
            self.parts = parts
            self.operators = operators
            self.referenceOrder = referenceOrder
        }

        public func worksheetColumns(includeTrialNumber: Bool = false) throws -> [Column] {
            var fields: [Field] = [.run, .part, .appraiser]
            if includeTrialNumber { fields.append(.trial) }
            fields.append(.response)
            if options.standards != nil || (includeTrialNumber && options.study == .attribute) {
                fields.append(.reference)
            }
            if options.storeStandardOrder { fields.append(.standardOrder) }
            guard rowCount <= WorkbookReading.maxCells / fields.count else {
                throw SigmaError.invalid("Число испытаний и столбцов превышает лимит размера листа.")
            }
            return fields.enumerated().map { offset, field in
                column(field, id: "C\(offset + 1)")
            }
        }

        func column(_ field: Field, id: String) -> Column {
            let name: String
            let kind: Column.Kind
            let values: [Cell]
            let levels: [Cell]?
            switch field {
            case .run:
                name = "Порядок испытаний"
                kind = .numeric
                values = (1...rowCount).map { .number(Double($0)) }
                levels = nil
            case .standardOrder:
                name = "Стандартный порядок"
                kind = .numeric
                values = standardOrder.map { .number(Double($0)) }
                levels = nil
            case .part:
                name = options.study == .measurement ? "Деталь" : "Образец"
                kind = .text
                values = standardOrder.map { parts[($0 - 1) % parts.count] }
                levels = parts
            case .appraiser:
                name = options.study == .measurement ? "Оператор" : "Эксперт"
                kind = .text
                values = standardOrder.map { operators[(($0 - 1) / parts.count) % operators.count] }
                levels = operators
            case .trial:
                name = "Испытание"
                kind = .numeric
                values = standardOrder.map { .number(Double(($0 - 1) / parts.count / operators.count + 1)) }
                levels = nil
            case .response:
                name = options.study == .measurement ? "Измерение" : "Оценка"
                let numeric = options.standards?.first.map { $0.number != nil } ?? options.numericRatings
                kind = options.study == .measurement || numeric ? .numeric : .text
                values = Array(repeating: .missing, count: rowCount)
                levels = referenceOrder
            case .reference:
                name = "Эталон"
                let numeric = options.standards?.first.map { $0.number != nil } ?? options.numericRatings
                kind = numeric ? .numeric : .text
                values = options.standards.map { standards in
                    standardOrder.map { standards[($0 - 1) % parts.count] }
                } ?? Array(repeating: .missing, count: rowCount)
                levels = referenceOrder
            }
            var column = Column(id: id, name: name, kind: kind, values: values,
                                storedRowCount: field == .response ? 0 : nil)
            column.levelOrder = levels
            return column
        }

        func report(in sheet: Worksheet) -> AnalysisRun {
            let isAttribute = options.study == .attribute
            return AnalysisRun(title: options.study.title, worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: [],
                               parameters: [options.order.title] + (options.base.map { ["База генератора \($0.formatted(.number.grouping(.never)))"] } ?? []),
                               metrics: [
                                   AnalysisMetric(isAttribute ? "Образцы" : "Детали", Double(options.partCount)),
                                   AnalysisMetric(isAttribute ? "Эксперты" : "Операторы", Double(options.operatorCount)),
                                   AnalysisMetric("Повторения", Double(options.replicateCount)),
                                   AnalysisMetric("Всего испытаний", Double(rowCount))
                               ])
        }
    }

    public static func identifier(_ cell: Cell) -> String {
        let spelling = cell.editingText
        guard let value = cell.number else { return spelling }
        if value == 0 { return "0" }
        return spelling.hasSuffix(".0") ? String(spelling.dropLast(2)) : spelling
    }

    public static func sourceValues(_ column: Column) throws -> [Cell] {
        let values = Array(column.values.prefix(column.dataRowCount))
        guard column.kind != .dateSerial, !values.isEmpty, !values.contains(.missing) else {
            throw SigmaError.invalid("Для «\(column.name)» нужен столбец текста или чисел без пропусков.")
        }
        return values
    }

    public static func make(_ options: Options, cancellation: () throws -> Void = {}) throws -> Plan {
        try cancellation()
        let p = options.partCount, o = options.operatorCount, r = options.replicateCount
        guard (2...200).contains(p), (1...50).contains(o), (1...50).contains(r),
              options.base?.isFinite ?? true else {
            throw SigmaError.invalid("Укажите от 2 до 200 деталей или образцов, от 1 до 50 операторов и от 1 до 50 повторов.")
        }
        func identifiers(_ names: [String]?, count: Int, label: String) throws -> [Cell] {
            let values = names ?? (1...count).map(String.init)
            guard values.count == count, Set(values).count == count,
                  values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw SigmaError.invalid("Укажите \(count) неповторяющихся идентификаторов для «\(label)».")
            }
            return values.map(Cell.text)
        }
        let parts = try identifiers(options.partNames, count: p, label: "Детали или образцы")
        let operators = try identifiers(options.operatorNames, count: o, label: "Операторы или эксперты")
        let order: [Cell]?
        if let expected = options.standards {
            let numbers = expected.first?.number != nil
            guard options.study == .attribute, expected.count == p, expected.allSatisfy({ cell in
                if case .text(let value) = cell { return !numbers && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                return numbers && cell.number?.isFinite == true
            }) else { throw SigmaError.invalid("Укажите по одному эталону одного типа для каждого образца.") }
            let levels = Set(expected)
            let supplied = options.standardLevels ?? []
            let defaults = supplied.filter { levels.contains($0) } + levels.subtracting(supplied).sorted(by: Cell.levelPrecedes)
            guard defaults.count == levels.count else { throw SigmaError.invalid("Порядок категорий эталона содержит повторения.") }
            if levels.count == 2, let reference = options.reference {
                guard levels.contains(reference) else { throw SigmaError.invalid("Опорная категория должна встречаться среди эталонов.") }
                order = [reference] + defaults.filter { $0 != reference }
            } else {
                order = defaults
            }
        } else {
            guard options.reference == nil else { throw SigmaError.invalid("Опорной категории нужны эталоны образцов.") }
            order = nil
        }
        let standardOrder = try makeOrder(parts: p, operators: o, replicates: r, order: options.order,
                                          base: options.base, cancellation: cancellation)
        return Plan(options: options, standardOrder: standardOrder, parts: parts, operators: operators, referenceOrder: order)
    }

    private static func makeOrder(parts: Int, operators: Int, replicates: Int, order: Order, base: Double?,
                                  cancellation: () throws -> Void) throws -> [Int] {
        let blocks = operators * replicates
        let rows = parts * blocks
        if order == .standard { return Array(1...rows) }

        let explicit = base.flatMap { $0 == 0 ? nil : abs($0) }
        var generator = RandomKeys(base: explicit ?? Double(UInt32.random(in: 1...UInt32.max)))
        if order == .all {
            _ = generator.next()
            return try generator.permutation(rows, cancellation: cancellation).map { $0 + 1 }
        }
        let blockOrder: [Int]
        if order == .withinRandomOperators {
            let permutation = try generator.permutation(blocks, cancellation: cancellation)
            var inverse = Array(repeating: 0, count: blocks)
            for (rank, block) in permutation.enumerated() { inverse[block] = rank }
            blockOrder = inverse
        } else {
            for _ in 0..<blocks { _ = generator.next() }
            blockOrder = Array(0..<blocks)
        }
        var rowsInRunOrder: [Int] = []
        rowsInRunOrder.reserveCapacity(rows)
        for (position, block) in blockOrder.enumerated() {
            try cancellation()
            let partOrder: [Int]
            if let explicit {
                var local = RandomKeys(base: explicit + Double(position) + 1)
                partOrder = try local.permutation(parts, cancellation: cancellation)
            } else {
                partOrder = try generator.permutation(parts, cancellation: cancellation)
            }
            rowsInRunOrder += partOrder.map { block * parts + $0 + 1 }
        }
        return rowsInRunOrder
    }

    // Minitab 22 uses three modular states and sorts each block by uniform keys.
    struct RandomKeys {
        private static let firstModulus = 32_363, secondModulus = 31_727, thirdModulus = 31_657
        private var a: Int
        private var b: Int
        private var c: Int

        init(base: Double) {
            let first = Self.firstModulus - 1, second = Self.secondModulus - 1, third = Self.thirdModulus - 1
            let seed = base.truncatingRemainder(dividingBy: Double(first * second * third))
            a = Int(seed / Double(second * third)) + 1
            b = Int((seed / Double(third)).truncatingRemainder(dividingBy: Double(second))) + 1
            c = Int(seed.truncatingRemainder(dividingBy: Double(third))) + 1
        }

        mutating func next() -> Double {
            a = (a * 157) % Self.firstModulus
            b = (b * 146) % Self.secondModulus
            c = (c * 142) % Self.thirdModulus
            let sum = Double(b) / Double(Self.secondModulus)
                + Double(a) / Double(Self.firstModulus) + Double(c) / Double(Self.thirdModulus)
            return sum.truncatingRemainder(dividingBy: 1)
        }

        mutating func permutation(_ count: Int, cancellation: () throws -> Void) throws -> [Int] {
            let keys = try (0..<count).map { index in
                if index.isMultiple(of: 4096) { try cancellation() }
                return next()
            }
            let order = keys.indices.sorted { keys[$0] < keys[$1] }
            try cancellation()
            return order
        }
    }
}
