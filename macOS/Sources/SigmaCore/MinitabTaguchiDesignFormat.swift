import Foundation

enum MinitabTaguchiDesignFormat {
    struct RawDesign: Decodable {
        struct Factor: Decodable {
            let ColumnID: Int
            let LevelVals: String
            let LevelValsFiltered: String
            let Column: String

            func values(for column: SigmaCore.Column, displayCoded: Bool) -> [Cell]? {
                let source = LevelValsFiltered.isEmpty ? LevelVals : LevelValsFiltered
                if let parsed = try? TaguchiDesign.Factor.parseLevels(source),
                   TaguchiDesign.validLevels(parsed, kind: displayCoded && parsed.first?.number == nil ? .text : column.kind, maximum: 100) {
                    return parsed
                }
                let observed = column.levelOrder ?? Array(Set(column.values.filter { $0 != .missing })).sorted(by: Cell.levelPrecedes)
                return TaguchiDesign.validLevels(observed, kind: column.kind, maximum: 100) ? observed : nil
            }
        }

        struct Interaction: Decodable {
            let Selected: Bool
            let FirstFactorIndex: Int
            let SecondFactorIndex: Int
        }

        let Runs: Int
        let Levels0: Int
        let Levels1: Int
        let FullFactors0: Int
        let FullFactors1: Int
        let NumberOfFactors: Int
        let DesignSelection: Int
        let OADesignType: Int
        let OADesignTypeLevel: Int
        let HasDesign: Bool
        let CustomDesign: Bool
        let DisplayCoded: Bool
        let HasSignalFactor: Bool
        let UseSignalFactor: Bool
        let OASignalFactor: Factor
        let OAFactors: [Factor]
        let SelectedInteractions: [Interaction]

        func layout(for columns: [Column]) -> TaguchiDesign.Layout? {
            guard (1...WorkbookReading.maxCells).contains(Runs), (1...50).contains(NumberOfFactors),
                  NumberOfFactors == OAFactors.count, (0...31).contains(FullFactors0), (0...31).contains(FullFactors1),
                  FullFactors0 + FullFactors1 <= 31 else { return nil }
            let available = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0) })
            var factors: [String] = [], levels: [[Cell]] = [], arrayColumns: [Int] = []
            for factor in OAFactors {
                let id = "C\(factor.ColumnID)"
                guard let column = available[id], let values = factor.values(for: column, displayCoded: DisplayCoded) else { return nil }
                factors.append(id)
                levels.append(values)
                arrayColumns.append(Int(factor.Column) ?? (arrayColumns.count + 1))
            }
            var fullLevels = Array(repeating: Levels0, count: FullFactors0) + Array(repeating: Levels1, count: FullFactors1)
            if let profile = TaguchiDesign.catalogue.first(where: { $0.runs == Runs && $0.levels.sorted() == fullLevels.sorted() }) {
                fullLevels = profile.levels
            } else if fullLevels.isEmpty && !CustomDesign {
                fullLevels = levels.map(\.count)
            }
            var signal: String?, signalValues: [Double] = []
            if HasSignalFactor && UseSignalFactor {
                let id = "C\(OASignalFactor.ColumnID)"
                guard let column = available[id], column.kind == .numeric,
                      let tokens = try? TaguchiDesign.Factor.parseLevels(OASignalFactor.LevelVals),
                      tokens.allSatisfy({ $0.number?.isFinite == true }), tokens.count >= 2 else { return nil }
                signal = id
                signalValues = tokens.compactMap(\.number)
            }
            let interactions = SelectedInteractions.filter(\.Selected).map {
                TaguchiDesign.Interaction($0.FirstFactorIndex, $0.SecondFactorIndex)
            }
            let ids = factors + [signal].compactMap { $0 }
            guard Set(ids).count == ids.count, Set(arrayColumns).count == arrayColumns.count,
                  arrayColumns.allSatisfy({ (1...max(NumberOfFactors, fullLevels.count)).contains($0) }),
                  interactions.allSatisfy({ $0.first >= 0 && $0.first < $0.second && $0.second < NumberOfFactors }) else { return nil }
            return TaguchiDesign.Layout(runs: Runs, factors: factors, levels: levels, arrayColumns: arrayColumns,
                                        fullLevels: fullLevels, signal: signal, signalLevels: signalValues,
                                        interactions: interactions, designType: OADesignType, designTypeLevel: OADesignTypeLevel,
                                        designSelection: DesignSelection, isStock: HasDesign, isCustom: CustomDesign,
                                        displayCoded: DisplayCoded)
        }
    }

    static func encode(_ layout: TaguchiDesign.Layout, sheet: Worksheet) throws -> [String: Any] {
        let available = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let error = SigmaError.invalid("Проверьте столбцы плана Тагути «\(sheet.name)» перед экспортом.")
        let count = layout.factors.count
        guard (1...50).contains(count), count == layout.levels.count, count == layout.arrayColumns.count,
              layout.columnIDs.allSatisfy({ available[$0] != nil }),
              (layout.isCustom || !layout.fullLevels.isEmpty), layout.fullLevels.allSatisfy({ (2...8).contains($0) }),
              Set(layout.fullLevels).count <= 2, Set(layout.columnIDs).count == layout.columnIDs.count,
              Set(layout.arrayColumns).count == count,
              layout.arrayColumns.allSatisfy({ (1...max(count, layout.fullLevels.count)).contains($0) }),
              layout.interactions.allSatisfy({ $0.first >= 0 && $0.first < $0.second && $0.second < count })
        else { throw error }

        func field(_ id: String?, name: String, levels: [Cell], arrayColumn: Int?, label: String) -> [String: Any] {
            let filtered = levels.map { cell in
                if let number = cell.number { return String(number) }
                return "\"" + cell.text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: " ")
            return ["ClassId": 0, "ColumnID": id.flatMap { Int($0.dropFirst()) } ?? 0, "Label": label, "Name": name,
                    "LevelVals": filtered, "LevelValsFiltered": filtered, "Column": arrayColumn.map(String.init) ?? "",
                    "Levels": arrayColumn == nil ? "" : String(levels.count), "Extra": ""]
        }

        let factors = try layout.factors.enumerated().map { index, id in
            guard let column = available[id] else { throw error }
            let kind: Column.Kind = layout.displayCoded && layout.levels[index].first?.number == nil ? .text : column.kind
            guard TaguchiDesign.validLevels(layout.levels[index], kind: kind, maximum: 100) else { throw error }
            return field(id, name: column.name, levels: layout.levels[index], arrayColumn: layout.arrayColumns[index],
                         label: TaguchiDesign.factorLabel(index))
        }
        let first = layout.fullLevels.min() ?? 0
        let last = layout.fullLevels.max() ?? 0
        let second = last == first ? 0 : last
        let counts = layout.levels.map(\.count)
        let interactions: [[String: Any]] = layout.interactions.map {
            ["ClassId": 0, "Selected": true,
             "Name": TaguchiDesign.factorLabel($0.first) + TaguchiDesign.factorLabel($0.second),
             "FirstFactorIndex": $0.first, "SecondFactorIndex": $0.second]
        }
        let signal = layout.signal.flatMap { available[$0] }
        if let signal, signal.kind != .numeric { throw error }
        let oa: [String: Any] = [
            "ClassId": 0, "DisplayCoded": layout.displayCoded, "HasDesign": layout.isStock, "CustomDesign": layout.isCustom,
            "StoreDesign": true, "HasSignalFactor": signal != nil, "UseSignalFactor": signal != nil,
            "SignalValidated": signal != nil, "UseInteractions": !interactions.isEmpty, "UseLevels": true,
            "InteractionsValidated": !interactions.isEmpty, "Runs": layout.runs, "Levels0": first, "Levels1": second,
            "Factors0": counts.count(where: { $0 == first }), "Factors1": counts.count(where: { $0 == second }),
            "FullFactors0": layout.fullLevels.count(where: { $0 == first }), "FullFactors1": layout.fullLevels.count(where: { $0 == second }),
            "NumberOfFactors": count, "DesignSelection": layout.designSelection,
            "FactorColumns": layout.factors.joined(separator: " "), "OADesignType": layout.designType,
            "OADesignTypeLevel": layout.designTypeLevel,
            "OASignalFactor": field(layout.signal, name: signal?.name ?? "Signal", levels: layout.signalLevels.map(Cell.number),
                                    arrayColumn: nil, label: ""),
            "OAFactors": factors, "SelectedInteractions": interactions
        ]
        var result = MinitabFactorialDesignFormat.envelope()
        result["HasOADesign"] = true
        result["OADesign"] = oa
        return result
    }
}
