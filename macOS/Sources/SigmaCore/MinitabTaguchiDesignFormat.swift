import Foundation

enum MinitabTaguchiDesignFormat {
    struct RawDesign: Decodable {
        struct Factor: Decodable {
            let ColumnID: Int
            let LevelVals: String
            let LevelValsFiltered: String
            let Column: String
            let Levels: String?

            private enum CodingKeys: String, CodingKey { case ColumnID, LevelVals, LevelValsFiltered, Column, Levels }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                ColumnID = try fields.decode(Int.self, forKey: .ColumnID)
                LevelVals = try fields.decode(String.self, forKey: .LevelVals)
                LevelValsFiltered = try fields.decode(String.self, forKey: .LevelValsFiltered)
                Column = try fields.decode(String.self, forKey: .Column)
                Levels = try? fields.decode(String.self, forKey: .Levels)
            }

            func parsedLevels(_ source: String, column: SigmaCore.Column, uniqueSignal: Bool = false) -> [Cell]? {
                let parsed = try? TaguchiDesign.Factor.parseLevels(source)
                guard column.kind == .numeric, source.contains(",") else { return parsed }
                let words = source.split(whereSeparator: \.isWhitespace)
                let numbers = words.compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
                guard numbers.count == words.count, numbers.count >= 2, numbers.allSatisfy(\.isFinite) else { return parsed }
                let decimals = numbers.map(Cell.number)
                let expected = Levels.flatMap(Int.init)
                if let expected, expected > 0 {
                    if decimals.count == expected && parsed?.count != expected { return decimals }
                } else {
                    let observed = Set(column.values.filter { $0 != .missing })
                    if !observed.isEmpty, Set(decimals) == observed {
                        if Set(parsed ?? []) != observed { return decimals }
                        if uniqueSignal, Set(decimals).count == decimals.count,
                           let parsed, Set(parsed).count != parsed.count { return decimals }
                    }
                }
                // shortcut: ambiguous comma lists keep the existing interpretation; upgrade when MPX locale is known.
                return parsed
            }

            func values(for column: SigmaCore.Column, displayCoded: Bool) -> [Cell]? {
                let source = LevelValsFiltered.isEmpty ? LevelVals : LevelValsFiltered
                if let parsed = parsedLevels(source, column: column),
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
                      let tokens = OASignalFactor.parsedLevels(OASignalFactor.LevelVals, column: column, uniqueSignal: true),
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
        // The native settings refer to the original worksheet's data and column names.
        if let original = sheet.compatibleTaguchiSettings, layout == original.layout {
            guard let settings = try JSONSerialization.jsonObject(with: original.document) as? [String: Any] else {
                throw WorkbookReading.archiveError
            }
            result["HasOAAnalysis"] = true
            result["OAAnalysis"] = settings
        }
        return result
    }
}

extension TaguchiAnalysis {
    package static func designOnlyCopy(of sheet: Worksheet) -> Worksheet? {
        guard minitabExportWarning(for: [sheet]) != nil else { return nil }
        var copy = sheet
        copy.minitabIdentity?.taguchiSettings = nil
        return copy
    }

    public static func minitabExportWarning(for sheets: [Worksheet]) -> String? {
        for sheet in sheets where sheet.taguchiPlan != nil {
            // Check the OAAnalysis sent to Minitab, not the local dialog overrides.
            guard let original = sheet.compatibleTaguchiSettings,
                  let settings = try? JSONDecoder().decode(NativeAnalysisInputs.self, from: original.document) else { continue }
            if settings.OptionsSelection == nil {
                return "В исходном анализе Тагути отсутствует параметр OptionsSelection. Minitab 22.6 может показать данные без настроек анализа или не открыть файл. Сохраните также копию .sigmatab."
            }
            guard sheet.taguchiPlan?.signal != nil, settings.UseSignalFactor else { continue }
            if settings.DisplayPlots == nil || settings.ResidualsType == nil || settings.ResFourPack == nil {
                return "В исходном динамическом анализе Тагути не хватает настроек графиков или остатков. Minitab 22.6 может не открыть файл. Сохраните также копию .sigmatab."
            }
        }
        return nil
    }

    public struct ImportedSettings: Sendable {
        public struct Residuals: Sendable {
            public let type: Int?
            public let fourPack: Bool
            public let plots: Set<MovingAverage.ResidualPlot>
            public let variableIDs: [String]
        }

        public struct PlotLayout: Equatable, Sendable {
            public let signalScatter: Bool
            public let separateInteractions: Bool
            public let rowIDs: [String]
            public let columnIDs: [String]

            fileprivate var nativeFields: [String: Any] {
                ["GFitted": signalScatter, "DisplayPlots": separateInteractions ? 1 : 0,
                 "IntRows": rowIDs.joined(separator: " "), "IntCols": columnIDs.joined(separator: " ")]
            }
        }

        public let goal: Goal?
        public let reference: Reference?
        public let hasConflictingReference: Bool
        public let conflictingFixedReference: Reference?
        public let adjusted: Bool?
        public let logDeviation: Bool?
        public let tables: Set<Characteristic>?
        public let models: Set<Characteristic>?
        public let graphs: Set<Characteristic>?
        public let plotLayout: PlotLayout
        public let residuals: Residuals
        public let storage: Set<Storage>
    }

    public struct ImportedInputs: Sendable {
        public let responseIDs: [String]
        public let factorIDs: [String]
        public let interactionTerms: [String]
        public let residualOrderID: String?
        public let groupingIDs: [String]?
        public let signalID: String?
        public let settings: ImportedSettings
    }

    public static func importedInputs(in sheet: Worksheet) -> ImportedInputs? {
        guard let original = sheet.taguchiSettings(forDialog: true),
              let settings = try? JSONDecoder().decode(NativeAnalysisInputs.self, from: original.localAnalysis ?? original.document),
              let responses = settings.responseColumns(in: sheet) else { return nil }

        let terms = settings.SelectedTerms.filter(\.Selected)
        let plan = original.layout
        let mainTerms = terms.filter { $0.FirstFactorIndex == $0.SecondFactorIndex }.map(\.FirstFactorIndex)
        let factors = Set(mainTerms)
        guard factors.count == mainTerms.count, factors.count >= 2,
              factors.allSatisfy(plan.factors.indices.contains) else { return nil }
        let factorIDs = plan.factors.indices.filter(factors.contains).map { plan.factors[$0] }
        let interactions = terms.filter { $0.FirstFactorIndex != $0.SecondFactorIndex }
        guard interactions.allSatisfy({ factors.contains($0.FirstFactorIndex) && factors.contains($0.SecondFactorIndex) }),
              !settings.UseSignalFactor || plan.signal != nil else { return nil }
        let pairs = interactions.map { term in
            let indices = [term.FirstFactorIndex, term.SecondFactorIndex].sorted()
            return plan.factors[indices[0]] + "*" + plan.factors[indices[1]]
        }
        let signal = settings.UseSignalFactor ? plan.signal : nil
        guard Set(pairs).count == pairs.count, Set(responses).isDisjoint(with: factorIDs),
              signal.map({ !responses.contains($0) && !factorIDs.contains($0) }) ?? true else { return nil }
        let interactionFactors = Set(interactions.flatMap { [plan.factors[$0.FirstFactorIndex], plan.factors[$0.SecondFactorIndex]] })
        let orderID = original.residualOrderID.flatMap { id in
            sheet.columns.first { $0.id == id && $0.kind != .text }?.id
        }
        let groupingIDs = original.groupingIDs.flatMap { ids -> [String]? in
            let group = Set(ids)
            guard group.count == ids.count, group.isSubset(of: plan.factors),
                  group.isSuperset(of: factorIDs), group.isDisjoint(with: responses),
                  !group.contains(signal ?? "") else { return nil }
            return ids
        }
        return ImportedInputs(responseIDs: responses, factorIDs: factorIDs, interactionTerms: pairs,
                              residualOrderID: orderID, groupingIDs: groupingIDs, signalID: signal,
                              settings: settings.formSettings(dynamic: signal != nil, interactionFactors: interactionFactors, in: sheet))
    }
}

extension Worksheet {
    mutating func rememberTaguchiAnalysis(responses: [String], factors: [String], signal: String?,
                                          options: TaguchiAnalysis.Options, residuals: TaguchiAnalysis.ImportedSettings.Residuals,
                                          storage: Set<TaguchiAnalysis.Storage>, orderID: String?) {
        let terms = options.terms ?? factors.map { RegressionTerm([$0]) }
        let plotLayout = TaguchiAnalysis.ImportedSettings.PlotLayout(signalScatter: options.signalPlots,
                                                                   separateInteractions: options.interactionPlots && terms.contains { $0.predictorIDs.count > 1 },
                                                                   rowIDs: options.interactionRows, columnIDs: options.interactionColumns)
        let mainTerms = terms.filter { $0.predictorIDs.count == 1 }.flatMap(\.predictorIDs)
        let reduced = taguchiPlan.map { Set(mainTerms).isStrictSubset(of: $0.factors) } ?? false
        let groupingIDs = reduced ? factors : nil
        let imported = compatibleTaguchiSettings.map { $0.columnIDs == nil } ?? false
        var tables = options.tables ?? []
        var graphs = options.graphs
        if imported {
            minitabIdentity?.taguchiSettings?.localAnalysis = nil
            minitabIdentity?.taguchiSettings?.residualOrderID = nil
            minitabIdentity?.taguchiSettings?.groupingIDs = nil
            updateImportedTaguchiOutputs(storage, plots: plotLayout, responses: responses, factors: factors, signal: signal, terms: terms)
            if !reduced && !residuals.fourPack && !residuals.plots.contains(.order) {
                // Retain implicit selections, but remember the goal and reference used in Craft.
                let past = TaguchiAnalysis.importedInputs(in: self)?.settings
                if tables.isEmpty { tables = past?.tables ?? [] }
                if options.models.isEmpty && graphs.isEmpty { graphs = past?.graphs ?? [] }
            }
        }
        guard let layout = taguchiPlan, signal == nil || signal == layout.signal,
              Set(layout.factors).count == layout.factors.count else { return }
        let indices = Dictionary(uniqueKeysWithValues: layout.factors.enumerated().map { ($0.element, $0.offset) })
        guard Set(mainTerms).isSubset(of: factors), Set(mainTerms).count == mainTerms.count else { return }
        var selectedTerms: [[String: Any]] = []
        var seenTerms = Set<[Int]>()
        for term in terms {
            let positions = term.predictorIDs.compactMap { indices[$0] }.sorted()
            guard positions.count == term.predictorIDs.count, seenTerms.insert(positions).inserted,
                  let first = positions.first, let last = positions.last else { return }
            let firstLabel = TaguchiDesign.factorLabel(first)
            let name = first == last
                ? firstLabel + ":" + (columns.first { $0.id == layout.factors[first] }?.name ?? layout.factors[first])
                : firstLabel + TaguchiDesign.factorLabel(last)
            selectedTerms.append(["ClassId": 0, "Selected": true, "Name": name,
                                  "FirstFactorIndex": first, "SecondFactorIndex": last])
        }
        let responseText = responses.joined(separator: " ")
        let goalCodes: [TaguchiAnalysis.Goal: Int] = [.larger: 0, .deviation: 1, .nominal: 2, .smaller: 3]
        var fields: [String: Any] = [
            "ClassId": 0, "HasAnalysis": false, "NumberOfAnalysis": 0,
            "UseSignalFactor": signal != nil, "NumberOfResponses": responses.count,
            "Responses": responseText, "FilteredResponses": responseText, "TermsValidated": true,
            "SelectedTerms": selectedTerms, "OptionsSelection": goalCodes[options.goal] ?? 2,
            "Adjust": options.adjusted, "UseLn": options.logDeviation,
            "UseRef": false, "UseEachRef": false, "SignalRef": "0", "ResponseRef": "0", "EachSignalRef": "0",
            "ResidualsType": (residuals.type ?? 1) - 1, "ResFourPack": residuals.fourPack,
            "ResidualsColumns": residuals.variableIDs.joined(separator: " "),
            "ResResVsVarPlt": !residuals.variableIDs.isEmpty
        ]
        fields.merge(plotLayout.nativeFields, uniquingKeysWith: { _, new in new })
        switch options.reference {
        case .fixed(let input, let output):
            fields["UseRef"] = true
            fields["SignalRef"] = String(input)
            fields["ResponseRef"] = String(output)
        case .average(let input):
            fields["UseEachRef"] = true
            fields["EachSignalRef"] = String(input)
        case .free: break
        }
        let outputs: [(Set<TaguchiAnalysis.Characteristic>, [(String, TaguchiAnalysis.Characteristic)])] = [
            (tables, [("TSN", .sn), ("TMeans", .mean), ("TSlopes", .slope), ("TStdDev", .deviation)]),
            (options.models, [("ASN", .sn), ("AMeans", .mean), ("ASlopes", .slope), ("AStdDev", .deviation)]),
            (graphs, [("GSN", .sn), ("GMeans", .mean), ("GSlope", .slope), ("GStdDev", .deviation)])
        ]
        for (selection, keys) in outputs {
            for (key, statistic) in keys { fields[key] = selection.contains(statistic) }
        }
        let plotKeys: [(String, MovingAverage.ResidualPlot)] = [
            ("ResHistPlt", .histogram), ("ResNormalPlt", .normal),
            ("ResResVsFitsPlt", .fits), ("ResResVsOrderPlt", .order)
        ]
        for (key, plot) in plotKeys {
            fields[key] = !residuals.fourPack && residuals.plots.contains(plot)
        }
        for (key, _, output) in NativeAnalysisInputs.storageFields(dynamic: signal != nil) {
            fields[key] = storage.contains(output)
        }
        fields[signal == nil ? "SMSE" : "SStdDev"] = false
        guard let document = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) else { return }
        if imported {
            minitabIdentity?.taguchiSettings?.localAnalysis = document
            minitabIdentity?.taguchiSettings?.residualOrderID = orderID
            minitabIdentity?.taguchiSettings?.groupingIDs = groupingIDs
            return
        }
        let columnIDs = columns.map(\.id)
        if minitabIdentity == nil {
            minitabIdentity = .init(uri: nil, id: nil, columns: [:], columnOrder: columnIDs)
        }
        minitabIdentity?.taguchiSettings = .init(document: document, columnNames: columns.map(\.name),
                                                 rowCount: rowCount, layout: layout, compatibleRevision: dataRevision,
                                                 residualOrderID: orderID, groupingIDs: groupingIDs, columnIDs: columnIDs)
    }

    private mutating func updateImportedTaguchiOutputs(_ selected: Set<TaguchiAnalysis.Storage>,
                                                       plots: TaguchiAnalysis.ImportedSettings.PlotLayout,
                                                       responses: [String], factors: [String],
                                                       signal: String?, terms: [RegressionTerm]) {
        guard let original = compatibleTaguchiSettings, let inputs = TaguchiAnalysis.importedInputs(in: self),
              responses == inputs.responseIDs, Set(factors) == Set(inputs.factorIDs), signal == inputs.signalID else { return }
        let interactions = terms.map(\.predictorIDs).filter { $0.count > 1 }
            .map { $0.sorted().joined(separator: "*") }
        let previousInteractions = inputs.interactionTerms.map {
            $0.split(separator: "*").sorted().joined(separator: "*")
        }
        guard Set(interactions) == Set(previousInteractions) else { return }
        let changed = selected.symmetricDifference(inputs.settings.storage)
        let plotsChanged = plots != inputs.settings.plotLayout
        guard !changed.isEmpty || plotsChanged,
              var settings = (try? JSONSerialization.jsonObject(with: original.document)) as? [String: Any] else { return }
        if plotsChanged { settings.merge(plots.nativeFields, uniquingKeysWith: { _, new in new }) }
        for (key, _, output) in NativeAnalysisInputs.storageFields(dynamic: signal != nil) where changed.contains(output) {
            settings[key] = selected.contains(output)
        }
        guard let document = try? JSONSerialization.data(withJSONObject: settings, options: .sortedKeys) else { return }
        minitabIdentity?.taguchiSettings = .init(document: document, columnNames: original.columnNames, rowCount: original.rowCount,
                                                 layout: original.layout, compatibleRevision: original.compatibleRevision)
    }
}

private struct NativeAnalysisInputs: Decodable {
    struct Term: Decodable {
        let Selected: Bool
        let FirstFactorIndex: Int
        let SecondFactorIndex: Int
    }

    let NumberOfResponses: Int
    let Responses: String
    let FilteredResponses: String
    let UseSignalFactor: Bool
    let SelectedTerms: [Term]

    let OptionsSelection: Int?
    let UseRef: Bool?
    let UseEachRef: Bool?
    let SignalRef: String?
    let ResponseRef: String?
    let EachSignalRef: String?
    let Adjust: Bool?
    let UseLn: Bool?
    let TSN: Bool?
    let TMeans: Bool?
    let TSlopes: Bool?
    let TStdDev: Bool?
    let ASN: Bool?
    let AMeans: Bool?
    let ASlopes: Bool?
    let AStdDev: Bool?
    let GSN: Bool?
    let GMeans: Bool?
    let GSlope: Bool?
    let GStdDev: Bool?
    let GFitted: Bool?
    let DisplayPlots: Int?
    let IntRows: String?
    let IntCols: String?
    let ResidualsType: Int?
    let ResidualsColumns: String?
    let ResHistPlt: Bool?
    let ResNormalPlt: Bool?
    let ResResVsFitsPlt: Bool?
    let ResResVsOrderPlt: Bool?
    let ResResVsVarPlt: Bool?
    let ResFourPack: Bool?
    let SSN: Bool?
    let SMeans: Bool?
    let SStdDev: Bool?
    let SLnStdDev: Bool?
    let SCoeff: Bool?
    let SSlope: Bool?
    let SMSE: Bool?
    let SIntercept: Bool?
    let Fits: Bool?
    let Residuals: Bool?
    let SResiduals: Bool?
    let TResiduals: Bool?
    let Coefficients: Bool?
    let DesignMatrix: Bool?
    let Hi: Bool?
    let Cook: Bool?
    let DFits: Bool?

    func formSettings(dynamic: Bool, interactionFactors: Set<String>, in sheet: Worksheet) -> TaguchiAnalysis.ImportedSettings {
        let goal: TaguchiAnalysis.Goal?
        // These are the archive's OptionsSelection values, not the fitted model's S/N enum.
        switch OptionsSelection {
        case 0: goal = .larger
        case 1: goal = .deviation
        case 2: goal = .nominal
        case 3: goal = .smaller
        default: goal = nil
        }
        let center: TaguchiAnalysis.Characteristic = dynamic ? .slope : .mean
        func selection(_ sn: Bool?, _ middle: Bool?, _ deviation: Bool?) -> Set<TaguchiAnalysis.Characteristic>? {
            guard sn != nil || middle != nil || deviation != nil else { return nil }
            let flags: [(Bool?, TaguchiAnalysis.Characteristic)] = [(sn, .sn), (middle, center), (deviation, .deviation)]
            return Set(flags.compactMap { $0.0 == true ? $0.1 : nil })
        }
        return .init(goal: dynamic ? nil : goal, reference: dynamic ? reference : nil,
                     hasConflictingReference: dynamic && UseRef == true && UseEachRef == true,
                     conflictingFixedReference: dynamic && UseRef == true && UseEachRef == true ? fixedReference : nil,
                     adjusted: Adjust, logDeviation: UseLn,
                     tables: selection(TSN, dynamic ? TSlopes : TMeans, TStdDev),
                     models: selection(ASN, dynamic ? ASlopes : AMeans, AStdDev),
                     graphs: selection(GSN, dynamic ? GSlope : GMeans, GStdDev),
                     plotLayout: plotLayout(dynamic: dynamic, factors: interactionFactors, in: sheet),
                     residuals: residualSettings(in: sheet), storage: storageSelection(dynamic: dynamic))
    }

    private func plotLayout(dynamic: Bool, factors: Set<String>, in sheet: Worksheet) -> TaguchiAnalysis.ImportedSettings.PlotLayout {
        let separate = !factors.isEmpty && DisplayPlots == 1
        func axes(_ source: String?) -> [String] {
            guard !separate, let source,
                  let columns = referencedColumns(source, in: sheet, limit: factors.count),
                  columns.allSatisfy({ factors.contains($0.id) }) else { return [] }
            return columns.map(\.id)
        }
        return .init(signalScatter: dynamic && GFitted == true, separateInteractions: separate,
                     rowIDs: axes(IntRows), columnIDs: axes(IntCols))
    }

    static func storageFields(dynamic: Bool) -> [(String, KeyPath<Self, Bool?>, TaguchiAnalysis.Storage)] {
        [
            ("SSN", \.SSN, .ratio), ("SMeans", \.SMeans, .mean),
            dynamic ? ("SMSE", \.SMSE, .deviation) : ("SStdDev", \.SStdDev, .deviation),
            ("SLnStdDev", \.SLnStdDev, .logDeviation), ("SCoeff", \.SCoeff, .variation),
            ("SSlope", \.SSlope, .slope), ("SIntercept", \.SIntercept, .intercept),
            ("Fits", \.Fits, .fits), ("Residuals", \.Residuals, .residuals),
            ("SResiduals", \.SResiduals, .standardizedResiduals), ("TResiduals", \.TResiduals, .deletedResiduals),
            ("Coefficients", \.Coefficients, .coefficients), ("DesignMatrix", \.DesignMatrix, .matrix),
            ("Hi", \.Hi, .leverage), ("Cook", \.Cook, .cooksDistance), ("DFits", \.DFits, .dfits)
        ]
    }

    private func storageSelection(dynamic: Bool) -> Set<TaguchiAnalysis.Storage> {
        Set(Self.storageFields(dynamic: dynamic).compactMap { _, flag, output in
            self[keyPath: flag] == true && output.isAvailable(dynamic: dynamic, model: true) ? output : nil
        })
    }

    private func residualSettings(in sheet: Worksheet) -> TaguchiAnalysis.ImportedSettings.Residuals {
        // Minitab maps stored codes 0–2 and 3–5 to ROBUST's one-based RTYPE.
        let type = ResidualsType.flatMap { (0...5).contains($0) ? $0 % 3 + 1 : nil }
        let fourPack = ResFourPack == true
        let flags: [(Bool?, MovingAverage.ResidualPlot)] = [
            (ResHistPlt, .histogram), (ResNormalPlt, .normal),
            (ResResVsFitsPlt, .fits), (ResResVsOrderPlt, .order)
        ]
        let plots = fourPack ? [] : Set(flags.compactMap { $0.0 == true ? $0.1 : nil })
        var variableIDs: [String] = []
        if ResResVsVarPlt == true, let source = ResidualsColumns,
           let variables = referencedColumns(source, in: sheet, limit: sheet.columns.count),
           variables.allSatisfy({ $0.kind != .text }) {
            variableIDs = variables.map(\.id)
        }
        return .init(type: type, fourPack: fourPack, plots: plots, variableIDs: variableIDs)
    }

    private func finite(_ field: String?) -> Double? {
        field.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            .flatMap { $0.isFinite ? $0 : nil }
    }

    private var fixedReference: TaguchiAnalysis.Reference? {
        guard let signal = finite(SignalRef), let response = finite(ResponseRef) else { return nil }
        return .fixed(signal: signal, response: response)
    }

    private var reference: TaguchiAnalysis.Reference? {
        if UseEachRef == true { return finite(EachSignalRef).map { .average(signal: $0) } }
        if UseRef == true { return fixedReference }
        return UseRef == false && UseEachRef == false ? .free : nil
    }


    func responseColumns(in sheet: Worksheet) -> [String]? {
        let source = FilteredResponses.isEmpty ? Responses : FilteredResponses
        guard NumberOfResponses > 0, NumberOfResponses <= sheet.columns.count,
              let columns = referencedColumns(source, in: sheet, limit: NumberOfResponses),
              columns.count == NumberOfResponses, columns.allSatisfy({ $0.kind == .numeric }) else { return nil }
        return columns.map(\.id)
    }

    private func referencedColumns(_ source: String, in sheet: Worksheet, limit: Int) -> [Column]? {
        let command = "ROBUST " + source
        guard let line = try? SessionSyntax.read(Substring(command), number: 1, modelOperators: "-,"),
              line.ending == .newline else { return nil }
        let tokens = Array(line.tokens.dropFirst().filter { $0.quoted || $0.value != "," })
        var columns: [Column] = []
        var cursor = 0
        func position(_ token: SessionSyntax.Token) -> Int? {
            guard token.quoted || token.value != "-",
                  let column = try? SessionCommands.column(token, in: sheet) else { return nil }
            return sheet.columns.firstIndex(where: { $0.id == column.id })
        }
        while cursor < tokens.count {
            guard let first = position(tokens[cursor]) else { return nil }
            if cursor + 1 < tokens.count, !tokens[cursor + 1].quoted, tokens[cursor + 1].value == "-" {
                guard cursor + 2 < tokens.count, let last = position(tokens[cursor + 2]) else { return nil }
                columns.append(contentsOf: stride(from: first, through: last, by: first <= last ? 1 : -1).map { sheet.columns[$0] })
                cursor += 3
            } else {
                columns.append(sheet.columns[first])
                cursor += 1
            }
            guard columns.count <= limit else { return nil }
        }
        guard Set(columns.map(\.id)).count == columns.count else { return nil }
        return columns
    }
}

private extension Worksheet {
    var compatibleTaguchiSettings: ImportedTaguchiSettings? { taguchiSettings(forDialog: false) }

    func taguchiSettings(forDialog: Bool) -> ImportedTaguchiSettings? {
        guard let identity = minitabIdentity, let original = identity.taguchiSettings,
              dataRevision == original.compatibleRevision
                || (forDialog && dataRevision != nil && dataRevision == original.localRevision),
              rowCount == original.rowCount,
              taguchiPlan == original.layout else { return nil }
        let originalColumns = columns.prefix(original.columnNames.count)
        guard originalColumns.map(\.id) == (original.columnIDs ?? identity.columnOrder),
              originalColumns.map(\.name) == original.columnNames else { return nil }
        return original
    }
}
