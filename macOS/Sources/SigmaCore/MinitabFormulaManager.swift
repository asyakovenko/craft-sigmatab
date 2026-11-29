import Foundation

struct MinitabFormulaManager: Decodable {
    private struct Position: Decodable {
        let Key: Int
        let Value: String
    }

    private struct Node: Decodable {
        struct Body: Decodable {
            let ClassId: Int?
            let WorksheetVar: String?
            let Formula: String?
            let VarPos: [Position]?
            let ListSeparator: String?
            let DecimalSymbol: String?
            let Dirty: Bool?
            let ModelObject: MinitabStoredModel.Entry?
            let ParentNodes: [Node]?
            let ChildNodes: [Node]?

            func bind(to sheet: Worksheet, at id: String, references: [String: String]) throws -> Worksheet.Formula {
                let error = SigmaError.invalid("Неподдерживаемая структура формулы Minitab.")
                guard ClassId == 442 || ClassId == 1319, let Formula, Formula.utf8.count <= 8_192 else { throw error }
                let decimal = DecimalSymbol ?? "."
                let separator = ListSeparator ?? ","
                guard [".", ","].contains(decimal), [",", ";"].contains(separator),
                      decimal != separator else { throw error }
                let prefix = ["form ", "formula "].first { Formula.lowercased().hasPrefix($0) } ?? ""
                var positions: [Int: String] = [:]
                for entry in VarPos ?? [] {
                    guard entry.Key >= prefix.count, let id = MinitabFormulaManager.variable(entry.Value, in: references),
                          positions.updateValue(id, forKey: entry.Key - prefix.count) == nil else { throw error }
                }
                if ClassId == 442 {
                    let text = Formula as NSString
                    var expanded = "", start = 0
                    for (offset, variable) in positions.sorted(by: { $0.key < $1.key }) {
                        guard prefix.isEmpty, offset >= 1, offset <= text.length,
                              text.character(at: offset - 1) == 32 else { throw error }
                        expanded += text.substring(with: NSRange(location: start, length: offset - start)) + variable
                        start = offset
                    }
                    expanded += text.substring(from: start)
                    return try SessionCalculator.bind(expanded, to: sheet, decimal: Character(decimal),
                                                      listSeparator: Character(separator), destination: id)
                }
                return try SessionCalculator.bind(String(Formula.dropFirst(prefix.count)), to: sheet,
                                                  references: positions, decimal: Character(decimal),
                                                  listSeparator: Character(separator), destination: id)
            }
        }

        let body: Body?
        let isLink: Bool

        init(from decoder: any Decoder) throws {
            isLink = (try? decoder.singleValueContainer().decode(String.self)) != nil
            body = isLink ? nil : try? Body(from: decoder)
        }
    }

    let UpdateAutomatically: Bool?
    private let RecalcNeeded: Bool?
    private let SetNodes: [Node]?

    private static func variable(_ path: String?, in references: [String: String]) -> String? {
        guard let path else { return nil }
        return references[path.hasPrefix("/") ? path : "/" + path]
    }

    func importFormulas(into sheet: inout Worksheet, references: [String: String])
        -> (warnings: [String], models: [MinitabStoredModel.Entry]) {
        let shape = sheet.formulaValidationShape
        var pending = SetNodes ?? []
        var targets = Set<String>()
        var candidates: [String: Worksheet.Formula] = [:]
        var hasModelLinks = false
        var models: [MinitabStoredModel.Entry] = []
        var unsupported = 0
        while let node = pending.popLast() {
            guard let body = node.body else {
                if !node.isLink { unsupported += 1 }
                continue
            }
            pending += body.ParentNodes ?? []
            pending += body.ChildNodes ?? []
            if body.ClassId == 1318 {
                hasModelLinks = true
                if let entry = body.ModelObject { models.append(entry) }
            }
            guard body.Formula?.isEmpty == false else { continue }
            guard let id = Self.variable(body.WorksheetVar, in: references) else {
                unsupported += 1
                continue
            }
            guard targets.insert(id).inserted else {
                candidates.removeValue(forKey: id)
                unsupported += 1
                continue
            }
            do {
                var formula = try body.bind(to: shape, at: id, references: references)
                try shape.validateFormulaResult(formula, at: id)
                if (body.Dirty ?? RecalcNeeded) == true { formula.stale = true }
                candidates[id] = formula
            } catch { continue }
        }

        var imported: [String: Worksheet.Formula] = [:]
        for id in Worksheet.orderedFormulaIDs(candidates) {
            guard var formula = candidates[id], formula.dependencies.allSatisfy({
                !targets.contains($0) || imported[$0] != nil
            }) else { continue }
            if formula.dependencies.contains(where: { imported[$0]?.stale == true }) { formula.stale = true }
            imported[id] = formula
        }
        sheet.formulas = imported.isEmpty ? nil : imported

        unsupported += targets.count - imported.count
        var warnings: [String] = []
        if unsupported > 0 { warnings.append("формулы без пересчёта (\(unsupported)). Сохранены значения") }
        if hasModelLinks { warnings.append("связи сохранённых моделей") }
        return (warnings, models)
    }
}
