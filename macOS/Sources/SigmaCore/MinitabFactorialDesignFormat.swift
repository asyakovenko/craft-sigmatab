import Foundation

enum MinitabFactorialDesignFormat {
    // CmDOEDesign::mRead maps DOEDesign to the field checked by IsGeneralFactorialDesign.
    static let generalType = 7
    static let plackettBurmanType = 2
    // The native mGetWPColumn checks for DOEDesign 9 before reading the role.
    static let splitPlotType = 9

    static func valid(_ levels: [Cell], isText: Bool) -> Bool {
        (2...100).contains(levels.count) && Set(levels).count == levels.count && levels.allSatisfy { cell in
            switch cell {
            case .number(let number):
                !isText && number.isFinite && number != WorkbookReading.minitabMissingNumber
            case .text(let text):
                isText && !text.isEmpty && !text.contains("\0")
            case .missing:
                false
            }
        }
    }

    static func levels(_ list: String, count: Int, isText: Bool) -> [Cell]? {
        guard (2...100).contains(count),
              let parsed = try? SessionSyntax.read(Substring("LEVELS " + list), number: 1),
              parsed.ending == .newline, parsed.tokens.count == count + 1 else { return nil }
        let result = parsed.tokens.dropFirst().compactMap { token -> Cell? in
            isText ? (token.quoted ? .text(token.value) : nil) : token.number.map(Cell.number)
        }
        return result.count == count && valid(result, isText: isText) ? result : nil
    }

    static func encode(_ sheet: Worksheet, screeningResponses: [Int] = []) throws -> [String: Any]? {
        if let taguchi = sheet.taguchiPlan { return try MinitabTaguchiDesignFormat.encode(taguchi, sheet: sheet) }
        if let mixture = sheet.mixturePlan { return try encodeMixture(mixture, sheet: sheet) }
        // The stock Analysis and CustomTerms records refer to the original worksheet layout.
        if let identity = sheet.minitabIdentity, let original = identity.stockDesign,
           sheet.dataRevision == original.compatibleRevision, sheet.rowCount == original.rowCount,
           sheet.factorialLayout == original.layout, sheet.responseSurfacePlan == nil,
           sheet.columns.map(\.id) == identity.columnOrder, sheet.columns.map(\.name) == original.columnNames {
            guard let doe = try JSONSerialization.jsonObject(with: original.document) as? [String: Any] else {
                throw WorkbookReading.archiveError
            }
            return VariabilityPreprocessing.archive(doe, sheet: sheet)
        }
        let surface = sheet.responseSurfacePlan
        let screening = surface?.kind == .definitiveScreening
        guard let layout = surface?.columns ?? sheet.factorialLayout else { return nil }
        let error = SigmaError.invalid("Проверьте столбцы и уровни факторного плана «\(sheet.name)» перед экспортом.")
        let available = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let factors = layout.factors.compactMap { available[$0] }
        let general = layout.isGeneralFull == true
        let splitPlot = layout.splitPlot
        let plackettBurman = layout.plackettBurmanRuns
        let pointType = layout.center ?? (general ? sheet.columns.first { $0.name == "PtType" }?.id : nil)
        let standard = layout.standardOrder ?? sheet.columns.first { $0.name == "StdOrder" }?.id
        let roles = [layout.block, pointType, standard, layout.runOrder]
        let ids = layout.factors + roles.compactMap { $0 }
        guard (2...50).contains(factors.count), factors.count == layout.factors.count,
              Set(ids).count == ids.count, ids.allSatisfy({ available[$0] != nil }) else { throw error }
        if let splitPlot {
            guard surface == nil, !general, plackettBurman == nil,
                  splitPlot.isValid(factors: layout.factors, roles: ids, columns: Set(available.keys)),
                  available[splitPlot.wholePlots]?.kind != .dateSerial else { throw error }
        }
        let categories = surface?.categorical ?? []
        let categoryIDs = factors.map(\.id).filter(categories.contains)
        let continuousCount = factors.count - categoryIDs.count
        if let surface {
            let minimumContinuous = surface.kind == .boxBehnken ? 3
                : layout.assistantObjective != nil && surface.kind == .centralComposite && surface.alpha == 1 ? 1 : 2
            guard categoryIDs.count == categories.count,
                  screening || (categoryIDs.count <= 10 && continuousCount >= minimumContinuous),
                  surface.alpha.map({ $0.isFinite && $0 > 0 }) ?? true else { throw error }
        }

        let centers = pointType.flatMap { available[$0]?.values }
        let blockValues = layout.block.flatMap { available[$0]?.values }
        let runCount = factors.map(\.dataRowCount).max() ?? 0
        var groups: [[Cell]: Int] = [:]
        var cornerRuns: [Int] = []
        var cubeBlocks = Set<Cell>(), starBlocks = Set<Cell>()
        var centerCount = 0
        for row in 0..<runCount {
            if (surface != nil || (!general && splitPlot == nil)), centers?[row] == .number(0) {
                centerCount += 1
            } else {
                let setting = factors.map { $0.values[row] }
                if !setting.contains(.missing) { groups[setting, default: 0] += 1 }
                if surface != nil {
                    if centers?[row] == .number(-1) {
                        if let block = blockValues?[row], block != .missing { starBlocks.insert(block) }
                    } else {
                        cornerRuns.append(row)
                        if let block = blockValues?[row], block != .missing { cubeBlocks.insert(block) }
                    }
                }
            }
        }

        var definitions = try factors.enumerated().map { index, factor -> [String: Any] in
            let codedLabels = layout.coded && layout.levels[factor.id]?.first.map { $0.number == nil } == true
            let isText = factor.kind == .text || codedLabels
            let categorical = categories.contains(factor.id)
            let observed = Set(groups.keys.map { $0[index] })
            let ordered = factor.levelOrder?.filter(observed.contains)
            let observedOrder = ordered.flatMap { $0.count == observed.count ? $0 : nil }
                ?? observed.sorted(by: Cell.levelPrecedes)
            var fallback = layout.coded && !isText && !general && !categorical ? [Cell.number(-1), .number(1)] : observedOrder
            if surface != nil && !categorical && !layout.coded {
                let corners = cornerRuns.compactMap { factor.values[$0].number }
                let values = corners.isEmpty ? observedOrder.compactMap(\.number) : corners
                fallback = [values.min(), values.max()].compactMap { $0 }.map(Cell.number)
            }
            let levels = layout.levels[factor.id] ?? fallback
            guard factor.kind != .dateSerial, (surface == nil || categorical || !isText),
                  (general || categorical || levels.count == 2), valid(levels, isText: isText),
                  levels.allSatisfy({ $0.number != nil || $0.text.utf16.count <= 80 }) else { throw error }
            return factorRecord(factor.name, levels: levels, isText: isText, general: general || (categorical && !screening),
                                surfaceCategory: categorical && (!screening || !isText))
        }

        let blockCount = Set(blockValues?.prefix(runCount).filter { $0 != .missing } ?? []).count
        let counts = Set(groups.values)
        // Custom surfaces can contain repeated settings; repetition counts describe the observed base matrix.
        var replicates = counts.count == 1 ? (counts.first ?? 0) : 0
        var axialCenters = 0
        var terms: [Int] = []
        if let splitPlot {
            replicates = splitPlot.wholeReplicates ?? 1
        } else if let plackettBurman {
            terms = Array(1...factors.count)
            for index in definitions.indices {
                definitions[index]["LevelCt"] = 2
                if factors[index].kind == .text {
                    definitions[index]["LowLevelDouble"] = -1.0
                    definitions[index]["HighLevelDouble"] = 1.0
                }
            }
            let corners = runCount - centerCount
            let combinations = 1 << factors.filter { $0.kind == .text }.count
            guard surface == nil, !general, PlackettBurman.runChoices(factors: factors.count).contains(plackettBurman),
                  corners >= plackettBurman, corners.isMultiple(of: plackettBurman),
                  centerCount.isMultiple(of: combinations) else { throw error }
            replicates = corners / plackettBurman
            centerCount /= combinations
        } else if screening {
            replicates = 0
            if let order = DefinitiveScreeningDesign.matrixOrder(for: factors.count) {
                let base = 2 * order + (categories.isEmpty ? 1 : 2)
                if runCount > base, runCount.isMultiple(of: base) { replicates = runCount / base }
            }
            centerCount = 0
        } else if let surface {
            replicates = max(1, counts.min() ?? 1)
            let axialOnly = starBlocks.subtracting(cubeBlocks)
            if let centers, let blockValues {
                axialCenters = zip(centers.prefix(runCount), blockValues.prefix(runCount)).count {
                    $0.0 == .number(0) && axialOnly.contains($0.1)
                }
            }
            let categoryIndices = factors.indices.filter { categories.contains(factors[$0].id) }
            let categoricalCombinations = Set(groups.keys.map { row in categoryIndices.map { row[$0] } }).count
            let divisor = replicates * max(1, categoricalCombinations)
            centerCount = (centerCount - axialCenters) / divisor
            axialCenters /= divisor
            // The observed legacy decimal representation can encode up to nine factors.
            if factors.count <= 9 {
                let numbers = Array(1...factors.count)
                terms = numbers + numbers.filter { !categories.contains(factors[$0 - 1].id) }.map { 11 * $0 }
                for first in numbers {
                    terms += numbers.dropFirst(first).map { first * 10 + $0 }
                }
            }
            if surface.kind == .boxBehnken { axialCenters = 0 }
        }
        guard blockCount <= Int16.max, replicates <= Int16.max else { throw error }
        let factorIDs = factors.map { Int($0.id.dropFirst())! }
        let categoryColumns = try (screening ? [] : categoryIDs).map { id in
            guard let value = Int(id.dropFirst()) else { throw error }
            return value
        }
        let continuousRecords = screening ? definitions : zip(factors, definitions).filter { !categories.contains($0.0.id) }.map(\.1)
        let categoricalRecords = screening ? [] : zip(factors, definitions).filter { categories.contains($0.0.id) }.map(\.1)
        let roleIDs = roles.map { $0.flatMap { Int($0.dropFirst()) } ?? 0 }
        let hardIDs = splitPlot?.hardToChange.compactMap { Int($0.dropFirst()) } ?? []
        let wholeID = splitPlot.flatMap { Int($0.wholePlots.dropFirst()) } ?? 0
        let custom: [String: Any] = [
            "ClassId": 0, "DesignType": screening ? 4 : surface == nil ? 0 : 1,
            "BlockCol": roleIDs[0], "CtPtCol": roleIDs[1], "StdOrdrCol": roleIDs[2], "RunOrdrCol": roleIDs[3],
            "FactorsColumns": factorIDs + Array(repeating: 0, count: 50 - factorIDs.count),
            "FactorsString": "", "Blocks": "", "CenterPts": "", "StdOrdr": "", "RunOrdr": "",
            "EffectsSN": false, "EffectsMeans": false, "EffectsStdDev": false, "UseIns": false,
            "StoreSN": false, "StoreMeans": false, "StoreStdDev": false, "StoreCoeff": false,
            "SpecifyValues": false, "UncodedDesign": !layout.coded, "AllSumToOne": false,
            "MixAmountCol": 0, "TotalsCol": 0, "LowerCol": 0, "UpperCol": 0,
            "LinearCols": Array(repeating: 0, count: 10), "ProcVars": Array(repeating: 0, count: 7),
            "MixTotal": 0.0, "ProcVarString": "", "HTCFactorsString": "",
            "HTCFactors": hardIDs + Array(repeating: 0, count: 3 - hardIDs.count),
            "WPColString": "", "WPCol": wholeID, "CFactors": categoryColumns + Array(repeating: 0, count: 10 - categoryColumns.count),
            "Class_Version": [3]
        ]
        let blank = factorRecord("", levels: [], isText: false, general: false)
        let termCount = screening ? min(255, factors.count * (factors.count + 3) / 2)
            : surface == nil && plackettBurman == nil ? min(255, (1 << factors.count) - 1) : terms.count
        let design: [String: Any] = [
            "ClassId": 0, "Alias": 0, "DisplayOrder": 0, "DisplayUnit": 0,
            "DOEDesign": splitPlot != nil ? splitPlotType
                : surface?.kind.rawValue ?? (general ? generalType : plackettBurman == nil ? 0 : plackettBurmanType),
            "FoldType": 0, "FractionType": 0, "Results": 0, "RandomizeRuns": false, "StoreDesign": true,
            "UseCustomLabels": true, "UseCustomLevels": general || plackettBurman != nil, "UseCustomCntrPts": surface == nil && centerCount > 0,
            "UseCustomAlpha": false, "UseCustomBase": false, "HalfDesign": false, "HasDesign": true, "AugmentDesign": false,
            "FactorCt": screening ? factors.count : continuousCount, "Runs": plackettBurman ?? (surface == nil ? groups.count : 0), "NRuns": runCount,
            "CenterPoints": centerCount, "CenterAxialPoints": axialCenters, "Replicates": replicates,
            "Blocks": blockCount > 1 || plackettBurman != nil ? blockCount : 0, "BlocksSelection": 0, "DesignSelection": 0,
            "RunsSelection": 0, "FoldFactor": 0, "Fraction": splitPlot?.fraction ?? 0, "RandomBase": 0, "InteractionOrder": 0,
            "AddFactors": 0, "BlocksAdded": 0, "Degree": plackettBurman == nil ? 0 : 1,
            "NumberOfTerms": termCount,
            "Terms": terms + Array(repeating: 0, count: 255 - terms.count),
            "Alpha": surface?.alpha ?? 0.0, "MixTotal": 0.0, "AddBlocks": Array(repeating: "", count: 6), "DisplayUnitProcVar": 0,
            "StoreParameters": false, "AugmentCenter": false, "UseSelectedReps": false, "ProcVar": 0,
            "TypeOfDesign": 0, "IdOfFraction": 0, "NumMixTotals": 0, "NumConstraints": 0,
            "PointTypes": Array(repeating: 0, count: 22), "RepValues": Array(repeating: 0, count: 22),
            "MixTotals": Array(repeating: 0.0, count: 5), "LinearConstraint": Array(repeating: 0.0, count: 520),
            "AmountColumnName": "", "Filler_DEP": "", "Replicate": false,
            "BlockReps": (plackettBurman != nil || splitPlot != nil) && blockCount > 1, "QuarterDesign": false,
            "Factors": continuousRecords + Array(repeating: blank, count: 50 - continuousRecords.count),
            "ProcVars": Array(repeating: blank, count: 7), "HTCFactorCt": splitPlot == nil ? 1 : hardIDs.count,
            "WPCt": splitPlot?.baseWholePlots ?? 0, "WPSize": splitPlot?.baseSubplots ?? 0,
            "SPRepCt": splitPlot?.subplotReplicates ?? 1,
            "Filler": "", "CFactors": categoricalRecords, "Assistant": layout.assistantObjective != nil,
            "Goal": layout.assistantObjective.flatMap { $0.goal == .none ? nil : $0.goal.rawValue } ?? -1,
            "Target": layout.assistantObjective?.target ?? WorkbookReading.minitabMissingNumber, "Class_Version": [3]
        ]
        var doe = envelope()
        doe["HasCustomDesign"] = true
        doe["HasCDLCustomDesign"] = true
        doe["CustomDesign"] = custom
        doe["CDesign"] = design
        if screening, !screeningResponses.isEmpty {
            let objects: [[String: Any]] = screeningResponses.map { response in
                ["Response": response, "UseBlocks": 0, "Covariates": "", "Terms": Array(repeating: 0, count: termCount),
                 "UseCenter": 0, "CustomTerms": [], "VariabilityAnalysis": 0]
            }
            doe["HasFFModels"] = true
            doe["FFModels"] = ["ClassId": 0, "DOEObjects_Size_DEP": objects.count, "DOEObjects": objects,
                               "Weights": Array(repeating: "", count: objects.count), "MLE": Array(repeating: false, count: objects.count)]
        }
        return VariabilityPreprocessing.archive(doe, sheet: sheet)
    }

    private static func encodeMixture(_ layout: MixtureDesign.Layout, sheet: Worksheet) throws -> [String: Any] {
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let error = SigmaError.invalid("Проверьте столбцы плана смеси «\(sheet.name)» перед экспортом.")
        func pad<T>(_ values: [T], to count: Int, with value: T) -> [T] {
            values + Array(repeating: value, count: count - values.count)
        }
        func number(_ id: String) -> Int { Int(id.dropFirst()) ?? 0 }
        let count = layout.components.count
        guard (2...20).contains(count), (1...5).contains(layout.total.count), layout.process.count <= 7,
              count == layout.lower.count, count == layout.upper.count, layout.process.count == layout.processLevels.count,
              layout.constraints.count <= 10, layout.constraints.allSatisfy({ $0.coefficients.count == count }),
              layout.columnIDs.allSatisfy({ columns[$0] != nil && number($0) > 0 }) else { throw error }
        let definitions = zip(layout.components.indices, layout.components).map { index, id in
            factorRecord(columns[id]?.name ?? "", levels: [.number(layout.lower[index]), .number(layout.upper[index])],
                         isText: false, general: false)
        }
        let process = try layout.processLevels.map { levels in
            let isText = levels.first?.number == nil
            guard valid(levels, isText: isText) else { throw error }
            return factorRecord("", levels: levels, isText: isText, general: false)
        }
        let blank = factorRecord("", levels: [], isText: false, general: false)
        let parameters = layout.parameterColumns.flatMap { options in
            options.linear.count == layout.constraints.count
                && options.ids.allSatisfy { columns[$0]?.kind == .numeric && number($0) > 0 } ? options : nil
        }
        let custom: [String: Any] = [
            "ClassId": 0, "DesignType": 2, "BlockCol": number(layout.block), "CtPtCol": number(layout.pointType),
            "StdOrdrCol": number(layout.standardOrder), "RunOrdrCol": number(layout.runOrder),
            "FactorsColumns": pad(layout.components.map(number), to: 50, with: 0), "FactorsString": "",
            "Blocks": "", "CenterPts": "", "StdOrdr": "", "RunOrdr": "", "EffectsSN": false,
            "EffectsMeans": false, "EffectsStdDev": false, "UseIns": false, "StoreSN": false, "StoreMeans": false,
            "StoreStdDev": false, "StoreCoeff": false, "SpecifyValues": false, "UncodedDesign": true,
            "AllSumToOne": false, "MixAmountCol": layout.amount.map(number) ?? 0, "TotalsCol": parameters.map { number($0.totals) } ?? 0,
            "LowerCol": parameters.map { number($0.lower) } ?? 0, "UpperCol": parameters.map { number($0.upper) } ?? 0,
            "LinearCols": pad(parameters?.linear.map(number) ?? [], to: 10, with: 0),
            "ProcVars": pad(layout.process.map(number), to: 7, with: 0), "MixTotal": layout.total[0],
            "ProcVarString": "", "HTCFactorsString": "", "HTCFactors": [0, 0, 0], "WPColString": "",
            "WPCol": 0, "CFactors": pad([Int](), to: 10, with: 0), "Class_Version": [3]
        ]
        let missing = WorkbookReading.minitabMissingNumber
        let linear: [Double] = layout.constraints.flatMap { constraint in
            let values: [Double] = [constraint.lower ?? missing] + constraint.coefficients + [constraint.upper ?? missing]
            return pad(values, to: 52, with: 0)
        }
        let runCount = layout.components.compactMap { columns[$0]?.dataRowCount }.max() ?? 0
        let design: [String: Any] = [
            "ClassId": 0, "Alias": 0, "DisplayOrder": 0,
            "DisplayUnit": layout.unit == .amount ? 2 : layout.unit == .pseudo ? 1 : 0,
            "DOEDesign": layout.kind.rawValue, "FoldType": 0, "FractionType": 0, "Results": 0,
            "RandomizeRuns": false, "StoreDesign": true, "UseCustomLabels": true, "UseCustomLevels": false,
            "UseCustomCntrPts": false, "UseCustomAlpha": false, "UseCustomBase": false, "HalfDesign": false,
            "HasDesign": true, "AugmentDesign": false, "FactorCt": count, "Runs": 0, "NRuns": runCount,
            "CenterPoints": 0, "CenterAxialPoints": 0, "Replicates": 0, "Blocks": 0, "BlocksSelection": 0,
            "DesignSelection": 0, "RunsSelection": 0, "FoldFactor": 0, "Fraction": 0, "RandomBase": 0,
            "InteractionOrder": 0, "AddFactors": 0, "BlocksAdded": 0, "Degree": layout.degree,
            "NumberOfTerms": count, "Terms": pad(Array(1...count), to: 255, with: 0), "Alpha": 0.0,
            "MixTotal": layout.total[0], "AddBlocks": pad([String](), to: 6, with: ""), "DisplayUnitProcVar": layout.processCoded == true ? 1 : 0,
            "StoreParameters": parameters != nil, "AugmentCenter": false, "UseSelectedReps": false, "ProcVar": process.count,
            "TypeOfDesign": 0, "IdOfFraction": 0, "NumMixTotals": layout.total.count, "NumConstraints": layout.constraints.count,
            "PointTypes": pad([Int](), to: 22, with: 0), "RepValues": pad([Int](), to: 22, with: 0),
            "MixTotals": pad(layout.total, to: 5, with: 0), "LinearConstraint": pad(linear, to: 520, with: 0),
            "AmountColumnName": layout.amount.flatMap { columns[$0]?.name } ?? "", "Filler_DEP": "",
            "Replicate": false, "BlockReps": false, "QuarterDesign": false, "Factors": pad(definitions, to: 50, with: blank),
            "ProcVars": pad(process, to: 7, with: blank), "HTCFactorCt": 1, "WPCt": 0, "WPSize": 0,
            "SPRepCt": 1, "Filler": "", "CFactors": [], "Assistant": false, "Goal": -1, "Target": missing, "Class_Version": [3]
        ]
        var doe = envelope()
        doe["HasCustomDesign"] = true
        doe["HasCDLCustomDesign"] = true
        doe["CustomDesign"] = custom
        doe["CDesign"] = design
        return doe
    }

    static func envelope() -> [String: Any] {
        var doe: [String: Any] = ["ClassId": 0, "Class_Version": [4]]
        doe["HasCustomDesign"] = false
        doe["HasCDLCustomDesign"] = false
        for flag in [
            "HasDesign", "HasAnalysis", "HasPlotMain", "HasPlotCube", "HasPlotInteract", "HasPlotContour", "HasPlotSurface",
            "HasPlotOptimize", "HasPlotMixSimplex", "HasPlotMixTrace", "HasPlotMixContour", "HasPlotMixSurface",
            "HasPlotMixOverlaid", "HasFactPlotContour", "HasFactPlotSurface", "HasCustomAnalysis", "HasInnerOuterDesign",
            "HasInnerOuterAnalysis", "HasFFModels", "HasMixtureModels", "HasResponseModels", "HasOADesign", "HasOAAnalysis",
            "HasOAPredict", "HasVariabilityData", "HasVariabilityAnalysis", "HasPreprocessData", "HasCustomTerms", "HasMROptimize"
        ] { doe[flag] = false }
        return doe
    }

    private static func factorRecord(_ name: String, levels: [Cell], isText: Bool, general: Bool,
                                     surfaceCategory: Bool = false) -> [String: Any] {
        let low = levels.first
        let high = levels.last
        let serialized = levels.map { level in
            if let number = level.number { return String(number) }
            let quoted = level.text.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"" + quoted + "\""
        }.joined(separator: " ")
        return [
            "ClassId": 0, "Type": isText ? 1 : 0, "LevelCt": general ? levels.count : 0,
            "LowLevelDouble": general ? 0 : low?.number ?? 0, "HighLevelDouble": general ? 0 : high?.number ?? 0,
            "LowLevelString": isText && !general ? low?.text ?? "" : "",
            "HighLevelString": general ? serialized : isText ? high?.text ?? "" : "",
            "Name": name, "Generator": "", "IsRSCatFactor": surfaceCategory, "FullName": name, "Class_Version": [2]
        ]
    }
}
