import Foundation

extension Worksheet {
    mutating func assignFormula(_ expression: String, to id: String, cancellation: () throws -> Void) throws {
        var draft = self
        let formula = try SessionCalculator.bind(expression, to: draft)
        var formulas = draft.formulas ?? [:]
        formulas[id] = formula
        draft.formulas = formulas
        _ = try draft.formulaOrder()
        try draft.calculateFormula(formula, at: id, cancellation: cancellation)
        self = draft
    }

    public mutating func removeFormulas(for ids: [String]) {
        for id in ids { formulas?.removeValue(forKey: id) }
        if formulas?.isEmpty == true { formulas = nil }
    }

    func requireUnassigned(_ id: String) throws {
        guard formulas?[id] == nil else {
            throw SigmaError.invalid("Для \(id) назначена формула. Снимите её перед записью значения.")
        }
    }

    mutating func refreshFormulas(previous: Worksheet, manual: Bool, recalculateAll: Bool = false,
                                  cancellation: () throws -> Void = {}) throws {
        guard var formulas, !formulas.isEmpty else { return }
        let oldColumns = Dictionary(previous.columns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = Set(columns.compactMap { column -> String? in
            guard let old = oldColumns[column.id], old.kind == column.kind, old.dateDisplay == column.dateDisplay,
                  old.storedRowCount == column.storedRowCount, old.values == column.values else { return column.id }
            return nil
        })
        for id in Set(constants?.keys.map { $0 } ?? []).union(previous.constants?.keys.map { $0 } ?? []) {
            if constants?[id] != previous.constants?[id] { changed.insert("K\(id)") }
        }

        for id in try formulaOrder() {
            try cancellation()
            guard var formula = formulas[id], recalculateAll || formula.stale == true ||
                  !changed.isDisjoint(with: formula.dependencies) else { continue }
            if manual {
                formula.stale = true
            } else {
                try calculateFormula(formula, at: id, cancellation: cancellation)
                formula.stale = nil
            }
            formulas[id] = formula
            changed.insert(id)
        }
        self.formulas = formulas
    }

    private mutating func calculateFormula(_ formula: Formula, at id: String, cancellation: () throws -> Void) throws {
        let value = try SessionCalculator.evaluateFormula(formula.expression, in: self, cancellation: cancellation)
        try storeValue(value, at: id, formulaOutput: true)
    }

    private func formulaOrder() throws -> [String] {
        let formulas = formulas ?? [:]
        let order = Self.orderedFormulaIDs(formulas)
        guard order.count == formulas.count else {
            throw SigmaError.invalid("Цикл в формулах листа «\(name)».")
        }
        return order
    }

    static func orderedFormulaIDs(_ formulas: [String: Formula]) -> [String] {
        var waiting: [String: Int] = [:]
        var dependents: [String: [String]] = [:]
        for (id, formula) in formulas {
            let inputs = formula.dependencies.filter { formulas[$0] != nil }
            waiting[id] = inputs.count
            for input in inputs { dependents[input, default: []].append(id) }
        }
        var ready = waiting.keys.filter { waiting[$0] == 0 }.sorted(by: >)
        var order: [String] = []
        while let id = ready.popLast() {
            order.append(id)
            for dependent in dependents[id] ?? [] {
                waiting[dependent, default: 0] -= 1
                if waiting[dependent] == 0 { ready.append(dependent) }
            }
        }
        return order
    }

    var formulaValidationShape: Worksheet {
        var shape = self
        shape.columns = columns.map {
            Column(id: $0.id, name: $0.name, kind: $0.kind, values: [], dateDisplay: $0.dateDisplay)
        }
        shape.rowCount = 0
        return shape
    }

    func validateFormulaResult(_ formula: Formula, at id: String) throws {
        let value = try SessionCalculator.evaluateFormula(formula.expression, in: self, cancellation: {})
        let constantKind = value.kind == .dateSerial ? Column.Kind.numeric : value.kind
        if let key = try SessionCalculator.constantID(.init(value: id)), !value.isScalar || constants?[key]?.kind != constantKind {
            throw SigmaError.invalid("Формула константы \(id) требует одного значения сохранённого типа.")
        }
        if let column = columns.first(where: { $0.id == id }), column.kind != value.kind {
            throw SigmaError.invalid("Тип результата формулы \(id) не совпадает с типом столбца.")
        }
    }

    func validateFormulas() throws {
        guard let formulas, !formulas.isEmpty else { return }
        _ = try formulaOrder()
        let shape = formulaValidationShape
        for (id, formula) in formulas {
            let bound = try SessionCalculator.bind(formula.expression, to: shape)
            guard bound.dependencies == formula.dependencies else {
                throw SigmaError.invalid("Нарушены ссылки формулы \(id).")
            }
            if let key = try SessionCalculator.constantID(.init(value: id)) {
                guard id == "K\(key)", constants?[key] != nil else {
                    throw SigmaError.invalid("Константа формулы \(id) отсутствует.")
                }
            } else if !columns.contains(where: { $0.id == id }) {
                throw SigmaError.invalid("Столбец формулы \(id) отсутствует или имеет другой тип.")
            }
            if formula.stale != true {
                try shape.validateFormulaResult(formula, at: id)
            }
        }
    }
}
