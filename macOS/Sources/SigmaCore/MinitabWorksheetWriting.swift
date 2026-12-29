import Foundation
import ZIPFoundation

public enum MinitabWorksheetWriting {
    static let version = 20200604.0
    private static let sheetID = "/sheets/0/sheet"

    static func automaticNumericFormat(_ values: [Double]) -> (numeric: Int, decimals: Int, left: Int, subtype: Int) {
        let present = values.lazy.filter { $0 != WorkbookReading.minitabMissingNumber && $0.isFinite }
        let nonzero = present.map(abs).filter { $0 > 0 }
        guard let smallest = nonzero.min(), let largest = nonzero.max() else { return (0, 0, 0, 0) }
        // shortcut: six significant digits approximate Minitab, replace when its selection rules are verified.
        let scientific = smallest < 1e-8 || largest >= 1e9
        let order = Int(floor(log10(largest)))
        let baseline = scientific ? 5 : (present.contains { $0 != $0.rounded() } ? min(16, max(0, 5 - Int(floor(log10(smallest))))) : 0)
        let resolution = pow(10.0, Double(-baseline))
        var decimals = baseline
        for value in present where value != 0 {
            if scientific {
                // Keep the shortest round-trippable significant digits so nearby values stay distinguishable.
                let mantissa = String(value).lowercased().split(separator: "e", maxSplits: 1)[0]
                var digits = mantissa.filter(\.isNumber)
                while digits.first == "0" { digits.removeFirst() }
                while digits.last == "0" { digits.removeLast() }
                decimals = min(16, max(decimals, digits.count - 1))
            } else {
                let fraction = abs(value - value.rounded(.towardZero))
                guard fraction > 0, fraction < resolution else { continue }
                let parts = String(value).lowercased().split(separator: "e", maxSplits: 1)
                let exponent = parts.count == 2 ? (Int(parts[1]) ?? 0) : 0
                let mantissa = parts[0].split(separator: ".", maxSplits: 1)
                let places = max(0, (mantissa.count == 2 ? mantissa[1].count : 0) - exponent)
                decimals = min(16, max(decimals, places))
            }
            if decimals == 16 { break }
        }
        if scientific { return (1, decimals, 1, 2) }
        let left = max(1, order + 1)
        return (0, decimals, left, 0)
    }

    public static func encode(_ sheet: Worksheet, runs: [AnalysisRun] = [], manualFormulas: Bool = false) throws -> Data {
        try fileContents(sheet, runs: runs, manualFormulas: manualFormulas).data
    }

    package static func fileContents(_ sheet: Worksheet, runs: [AnalysisRun],
                                     manualFormulas: Bool) throws -> (data: Data, compatibilityWarning: String?) {
        try WorkbookReading.withMinitabStack { try archiveContents(sheet, runs: runs, manualFormulas: manualFormulas) }
    }

    private static func archiveContents(_ sheet: Worksheet, runs: [AnalysisRun], manualFormulas: Bool) throws -> (Data, String?) {
        try Workbook.checkDimensions([sheet])
        let metadata: [String: Any] = ["Version": version, "Worksheet": metadataLink(sheet, uri: sheetID)]
        var unsupported = false
        var written = Set<String>()
        let worksheet = try document(sheet, identifier: sheet.minitabIdentity?.id ?? UUID().uuidString.lowercased(),
                                     runs: runs, columnIDs: sheet.minitabIdentity?.columns ?? [:],
                                     manualFormulas: manualFormulas, onUnsupportedFactorial: { unsupported = true }) { _, record in
            if let number = record["ResponseVarId"] as? Int { written.insert("C\(number)") }
        }
        let missingFit = runs.contains { run in
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let response = run.predictionFit?.responseIdentity else { return false }
            let id = MinitabModelWriting.responseID(response, in: sheet)
            return id.map { !written.contains($0) } ?? true
        }
        let data = try archive([("/sheet_metadata_20.json", metadata), (sheetID + ".json", worksheet)])
        let warning = unsupported
            ? "В MWX не войдёт последняя модель факторного плана с весами или оценкой MLE. Данные листа сохранятся. Для прогноза сохраните проект в .sigmatab."
            : nil
        let predictionWarning = !unsupported && missingFit
            ? "В MWX войдут не все модели для прогноза. Данные листа сохранятся. Для повторного прогноза сохраните проект в .sigmatab."
            : nil
        let warnings = [warning, predictionWarning, emptyTextWarning(for: [sheet])].compactMap { $0 }
        return (data, warnings.isEmpty ? nil : warnings.joined(separator: " "))
    }

    static func emptyTextWarning(for sheets: [Worksheet]) -> String? {
        let hasEmptyText = sheets.contains { sheet in
            sheet.columns.contains { $0.kind == .text && $0.values.contains(.text("")) }
        }
        return hasEmptyText
            ? "Пустые текстовые значения в копии станут пропусками. Чтобы сохранить различие, выберите .sigmatab."
            : nil
    }

    package struct LinearModelExportError: LocalizedError {
        package var errorDescription: String? {
            "Экспорт MWX и MPX с сохранённой линейной регрессией временно отключён. В Minitab 22.6 при прогнозе (Predict) возможен аварийный выход. Сохраните проект в .sigmatab или выгрузите данные в XLSX либо CSV и заново постройте модель в Minitab."
        }
    }

    package static func validateExport(_ sheet: Worksheet, runs: [AnalysisRun]) throws {
        try validateExport(sheet)
        try validateModels(sheet, runs: runs)
    }

    static func validateModels(_ sheet: Worksheet, runs: [AnalysisRun]) throws {
        guard runs.contains(where: {
            $0.worksheetID == sheet.id && $0.worksheetRevision == sheet.dataRevision &&
                ($0.regression != nil || $0.storedLinearRegression != nil || $0.minitabLinearRegressionRecord != nil)
        }) else { return }
        try Workbook.checkDimensions([sheet])
        let models = try MinitabModelWriting.graph(runs, sheet: sheet, uri: sheetID)
        guard models.regressions.isEmpty else { throw LinearModelExportError() }
    }

    public static func validateExport(_ sheet: Worksheet) throws {
        if let count = sheet.unimportedConstantCount, count > 0 {
            throw SigmaError.invalid("Экспорт остановлен. На листе «\(sheet.name)» не удалось прочитать константы (\(count)).")
        }
        if let count = sheet.unimportedModelCount, count > 0 {
            throw SigmaError.invalid("Экспорт остановлен. На листе «\(sheet.name)» не удалось прочитать сохранённые модели (как минимум \(count)).")
        }
        if let count = sheet.unimportedMatrixCount, count > 0 {
            throw SigmaError.invalid("Экспорт остановлен. На листе «\(sheet.name)» есть матрицы без импорта (\(count)).")
        }
    }

    static func metadataLink(_ sheet: Worksheet, uri: String, identifier: String? = nil) -> [String: Any] {
        var link: [String: Any] = ["Name": sheet.name, "Uri": uri, "Comments": sheet.listingDescription?.comments ?? "",
                                  "Creator": sheet.listingDescription?.creator ?? "", "Date": sheet.listingDescription?.date ?? "",
                                  "ExtraInformation": [String: String]()]
        link["Id"] = identifier
        return link
    }

    static func document(_ source: Worksheet, identifier: String = UUID().uuidString.lowercased(),
                         uri: String = sheetID, runs: [AnalysisRun] = [], columnIDs: [String: String] = [:], manualFormulas: Bool = false,
                         linkedDOEModels: Set<UUID> = [], onUnsupportedFactorial: () -> Void = {},
                         onStoredModel: ((AnalysisRun, [String: Any]) -> Void)? = nil) throws -> [String: Any] {
        var sheet = source
        // Archived formula references point to concrete entries in the worksheet variable list.
        for id in 998...1000 where sheet.constants?[id] == nil &&
            sheet.formulas?.values.contains(where: { $0.dependencies.contains("K\(id)") }) == true {
            var constants = sheet.constants ?? [:]
            constants[id] = sheet.resolvedConstant(id)
            sheet.constants = constants
        }
        try validateExport(sheet)
        var conditionalFormats: [[String: Any]] = []
        let columns = try sheet.columns.map { column in
            guard let match = column.id.wholeMatch(of: #/C([1-9][0-9]*)/#),
                  let number = Int(match.1), (1...2_048).contains(number) else {
                throw SigmaError.invalid("Столбец «\(column.name)» не имеет идентификатора Minitab.")
            }
            if let format = column.minitabConditionalFormat {
                guard var value = try JSONSerialization.jsonObject(with: format) as? [String: Any] else {
                    throw WorkbookReading.archiveError
                }
                value["ColumnId"] = number
                conditionalFormats.append(["Key": number, "Value": value])
            }
            return try variable(column, number: number, type: 3, identifier: columnIDs[column.id], locked: sheet.formulas?[column.id] != nil)
        }
        let names = sheet.columns.filter { $0.name != $0.id }.map(\.name)
        guard Set(names.map { $0.lowercased() }).count == names.count else {
            throw SigmaError.invalid("Перед экспортом укажите разные имена столбцов.")
        }
        let constants = try (sheet.constants ?? [:]).sorted { $0.key < $1.key }.map { number, constant in
            let column = Column(id: "K\(number)", name: constant.name ?? "K\(number)", kind: constant.kind,
                                values: [constant.cell], storedRowCount: 1)
            return try variable(column, number: number, type: 2, identifier: sheet.minitabIdentity?.constantUUIDs?[number], locked: sheet.formulas?[column.id] != nil)
        }
        let matrices = try (sheet.matrices ?? [:]).sorted { $0.key < $1.key }.map { number, columns in
            let id = "M\(number)"
            let cells = columns.flatMap { $0.map { $0.map(Cell.number) ?? .missing } }
            let column = Column(id: id, name: sheet.matrixName(number) ?? id, kind: .numeric,
                                values: cells, storedRowCount: cells.count)
            return try variable(column, number: number, type: 4, identifier: sheet.matrixIdentities?[number]?.uuid,
                                matrixWidth: columns.count)
        }
        let models = try MinitabModelWriting.graph(runs, sheet: sheet, uri: uri, linkedDOEModels: linkedDOEModels,
                                                    onStoredModel: onStoredModel)
        if models.unsupportedFactorial { onUnsupportedFactorial() }
        // Gate the selected model records even when no save panel is used (WSAVE, MCP).
        guard models.regressions.isEmpty else { throw LinearModelExportError() }
        let design = try MinitabFactorialDesignFormat.encode(sheet, screeningResponses: models.screeningResponses)
        var payload: [String: Any] = [
            "ClassId": 1, "Type_DEP": 1263685463, "IOtype_DEP": 1, "Name": "", "PrivateTitle": sheet.name,
            "HTMLOptions": ["ClassId": 0, "Title": ""], "UseHiddenColumns": true,
            "WorksheetViewData": ["ClassId": 0, "PrintGrid": true, "PrintColNames": true, "PrintColLabels": true,
                                  "PrintRowLabels": true, "UseAllColumns": true, "DirectionIsHorizontal": true,
                                  "ActiveRow": 1, "ActiveCol": 1, "TopVisibleRow": 1, "LeftmostVisibleCol": 1,
                                  "StandardColumnWidthInt": 8, "PrintJustification": 2, "DataStyle": 0, "LabelStyle": 2,
                                  "DataPointSize": 10, "LabelPointSize": 10, "StandardColumnWidthDouble": 8,
                                  "DataFaceName": "Arial", "LabelFaceName": "Arial", "MissingValue": "*"],
            "Columns": columns, "Constants": constants, "Matrices": matrices, "HasDOE": design != nil, "DDE": [], "Unknown_DEP": [],
            "FormulaManager": ["ClassId": 0, "UpdateAutomatically": !manualFormulas, "RecalcNeeded": sheet.formulas?.values.contains { $0.stale == true } == true,
                               "StatusUpdateNeeded": false, "SetNodes": models.nodes, "Class_Version": [1, 1]],
            "ConditionalFormatManager": ["ClassId": 0, "Formats": conditionalFormats, "Class_Version": [1, 1]],
            "CellPropertiesManager": ["ClassId": 0, "CellStyles": [], "UserDefinedCellStyle": [],
                                      "CellComments": [], "Class_Version": [1, 1]],
            "RegressionModel": models.regressions, "ResponseSurfaceModel": models.surfaces, "FactorialModel": models.factorials, "BinaryLogisticModel": models.binary,
            "PoissonRegressionModel": models.poisson, "GeneralLinearModel": models.generalLinear, "StabilityStudyModel": models.stability,
            "DefinitiveScreeningModel": models.screenings, "REMLModel": [],
            "WorksheetId_DEP": identifier, "Class_Version": [1, 7]
        ]
        payload["DOE"] = design
        if !sheet.reliabilityDefinitions.isEmpty {
            try ReliabilityDataDefinition.validateArchive(sheet.reliabilityDefinitions)
            let json = try JSONEncoder().encode(sheet.reliabilityDefinitions)
            payload["CraftSigmaTabReliabilityDefinitions"] = try JSONSerialization.jsonObject(with: json)
        }
        let now = WorksheetDates.serial(local: Date())
        return [
            "Data": payload, "Word_DEP": [:], "MaxRows_DEP": sheet.rowCount, "MaxColumns_DEP": columns.count,
            "MaxConstants_DEP": constants.count, "MaxMatrices_DEP": matrices.count, "CreationDate": 0, "LastSavedDate": 0,
            "Version": version, "SaveAsVersion": version, "Creator": sheet.documentDescription?.creator ?? "",
            "Date": sheet.documentDescription?.date ?? "", "Comment": sheet.documentDescription?.comments ?? "",
            "OSVersion_DEP": 0, "CodePage_DEP": 0, "CreatedDate": sheet.minitabIdentity?.createdDate ?? now, "SavedDate": now, "Class_Version": [2]
        ]
    }

    static func archive(_ documents: [(String, [String: Any])], preserving members: [(String, Data)] = []) throws -> Data {
        let archive = try Archive(accessMode: .create)
        var expanded = 0
        var names = Set<String>()
        guard documents.count + members.count <= WorkbookReading.maxArchiveEntries else { throw sizeError }
        func add(_ path: String, _ data: Data) throws {
            guard names.insert(path).inserted else { throw WorkbookReading.archiveError }
            expanded += data.count
            guard expanded <= WorkbookReading.maxInflated else { throw sizeError }
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { offset, size in
                data.subdata(in: Int(offset)..<(Int(offset) + size))
            }
        }
        for (path, document) in documents {
            var order: [String: [String]]
            switch path {
            case "/project_metadata_20.json": order = projectFieldOrder
            case "/sheet_metadata_20.json":
                // Standalone WOPEN reads worksheet metadata in sequence, unlike our JSON decoder.
                order = ["": ["Version", "Worksheet"],
                         "/Worksheet": ["Name", "Uri", "Comments", "Creator", "Date", "ExtraInformation"]]
            default:
                order = path.hasPrefix("/sheets/") && path.hasSuffix("/sheet.json") ? worksheetFieldOrder : [:]
            }
            if !order.isEmpty, let data = document["Data"] as? [String: Any],
               let design = data["DOE"] as? [String: Any], design["OADesign"] != nil || design["Design"] != nil,
               var fields = order["/Data"], let index = fields.firstIndex(of: "HasDOE") {
                fields.insert("DOE", at: index + 1)
                order["/Data"] = fields
                order.merge(design["OADesign"] != nil ? taguchiFieldOrder : factorialFieldOrder) { _, native in native }
            }
            let group = path.hasSuffix("/group.json") && isRecognizedTableGroup(document)
            try add(path, orderedJSON(document, fieldOrder: order, group: group))
        }
        for (path, data) in members { try add(path, data) }
        guard let data = archive.data, data.count <= WorkbookReading.maxFile else { throw sizeError }
        return data
    }

    private static let projectFieldOrder: [String: [String]] = [
        "": ["Version", "Worksheets", "Commands", "History", "Creator", "Date", "Comments", "Id", "NextSheet", "ExtraInformation", "Models", "Reports", "Class_Version"],
        "/Worksheets": ["Items", "ExtraInformation"],
        "/Worksheets/Items/*": ["Id", "Name", "Uri", "Comments", "Creator", "Date", "ExtraInformation"],
        "/Commands": ["Items", "ExtraInformation", "PendingUpdates", "Class_Version"],
        "/Commands/Items/*": ["Id", "Uri", "Status", "DependentColumns", "CommandLines", "Executed", "InputWorksheet", "OutputWorksheet", "StatGuideId", "ExtraInformation", "Tag", "MinVersion", "WorksheetDependencies", "Category", "Context", "OutputGroups", "IsTrackingUpdates", "Module", "LiveLinkingIdMapping", "ParsedCommand", "WorksheetVarsSnapshot", "LiveLinkingIdVersion", "PostAnalysisData", "Class_Version"],
        "/Commands/Items/*/CommandLines/*": ["Original", "Expression", "Slots", "TemplateExpression", "IsDataLine", "Class_Version"],
        "/Commands/Items/*/CommandLines/*/Slots/*": ["Begin", "Length", "Variables", "Output", "Class_Version"],
        "/Commands/Items/*/OutputGroups/*": ["Title", "Uri"],
        "/Models/Items/*": ["Type", "Uri", "NextTreeId", "Items", "Class_Version"]
    ]

    private static let worksheetFieldOrder: [String: [String]] = {
        var order: [String: [String]] = [
            "": ["Data", "Word_DEP", "MaxRows_DEP", "MaxColumns_DEP", "MaxConstants_DEP", "MaxMatrices_DEP", "CreationDate", "LastSavedDate", "Version", "SaveAsVersion", "Creator", "Date", "Comment", "OSVersion_DEP", "CodePage_DEP", "CreatedDate", "SavedDate", "Class_Version"],
            "/Data": ["ClassId", "Type_DEP", "IOtype_DEP", "Name", "PrivateTitle", "HTMLOptions", "WorksheetViewData", "UseHiddenColumns", "Columns", "Constants", "Matrices", "HasDOE", "DDE", "Unknown_DEP", "FormulaManager", "RegressionModel", "ResponseSurfaceModel", "FactorialModel", "BinaryLogisticModel", "PoissonRegressionModel", "GeneralLinearModel", "StabilityStudyModel", "ConditionalFormatManager", "CellPropertiesManager", "DefinitiveScreeningModel", "REMLModel", "WorksheetId_DEP", "Class_Version"],
            "/Data/HTMLOptions": ["ClassId", "Title"],
            "/Data/WorksheetViewData": ["ClassId", "PrintGrid", "PrintColNames", "PrintColLabels", "PrintRowLabels", "UseAllColumns", "DirectionIsHorizontal", "ActiveRow", "ActiveCol", "TopVisibleRow", "LeftmostVisibleCol", "StandardColumnWidthInt", "PrintJustification", "DataStyle", "LabelStyle", "DataPointSize", "LabelPointSize", "StandardColumnWidthDouble", "DataFaceName", "LabelFaceName", "MissingValue"],
            "/Data/FormulaManager": ["ClassId", "UpdateAutomatically", "RecalcNeeded", "StatusUpdateNeeded", "SetNodes", "Class_Version"],
            "/Data/ConditionalFormatManager": ["ClassId", "Formats", "Class_Version"],
            "/Data/CellPropertiesManager": ["ClassId", "CellStyles", "UserDefinedCellStyle", "CellComments", "Class_Version"]
        ]
        for collection in ["Columns", "Constants", "Matrices"] {
            let root = "/Data/\(collection)/*"
            order[root] = ["ClassId", "DefaultBody", "VarId", "WorksheetVarBody", "WorksheetVar", "Id", "ReadOnly", "OriginalVarId", "Imported", "Class_Version"]
            order[root + "/VarId"] = ["ClassId", "Variable", "Copy", "Attached", "VarId"]
            let body = root + "/WorksheetVarBody"
            order[body] = ["ClassId", "Name", "Desc", "Format", "VarData", "Ordering", "FormatType", "GeneralVarFmt", "Available", "Compressed", "HasChanged", "FormatDirty", "Class_Version"]
            order[body + "/Format"] = ["Key", "Value"]
            order[body + "/Format/Value"] = ["ClassId", "AutoFormat", "MissingValueLabel", "PrevMissingValueLabel", "StrToStr", "DataToStr", "CharCt", "Numeric", "NumDecPlaces", "PlacesToLeft", "MinValue", "MaxValue", "Subtype", "NumericFmtSubtype", "ShowFullPrecision", "TimeFmt14_DEP", "TimeFmt17_DEP", "TimeFmt", "Class_Version"]
            order[body + "/VarData"] = ["ClassId", "VariableType", "Data", "VarDataBody", "Locked", "Class_Version"]
            order[body + "/VarData/VarDataBody"] = ["ClassId", "CellCt", "ColCt", "CharCt", "HasNumericData", "NumericData", "HasTextData", "TextData"]
            order[body + "/Ordering"] = ["ClassId", "DefinedSortOrder", "NumericOrder", "TextOrder"]
            order[body + "/GeneralVarFmt"] = ["ClassId", "Hidden", "AutoWidening", "FormatSet", "DisplayedWidthDouble", "DisplayedWidthInt", "WidthSetIndividually"]
        }
        return order
    }()

    // Ordering observed in Minitab 22 worksheets; keys and values are otherwise unchanged.
    private static let factorialFieldOrder: [String: [String]] = [
        "/Data/DOE": ["ClassId", "HasDesign", "HasAnalysis", "HasPlotMain", "HasPlotCube", "HasPlotInteract", "HasPlotContour", "HasPlotSurface", "HasPlotOptimize", "HasPlotMixSimplex", "HasPlotMixTrace", "HasPlotMixContour", "HasPlotMixSurface", "HasPlotMixOverlaid", "HasFactPlotContour", "HasFactPlotSurface", "HasCustomDesign", "HasCustomAnalysis", "HasInnerOuterDesign", "HasInnerOuterAnalysis", "HasFFModels", "HasMixtureModels", "HasResponseModels", "HasOADesign", "HasOAAnalysis", "HasOAPredict", "HasVariabilityData", "HasVariabilityAnalysis", "HasPreprocessData", "Design", "Analysis", "FFModels", "HasCustomTerms", "CustomTermsLegacy_DEP", "VariabilityAnalysis", "HasMROptimize", "HasCDLCustomDesign", "CustomTerms", "Class_Version"],
        "/Data/DOE/Design": ["ClassId", "Alias", "DisplayOrder", "DisplayUnit", "DOEDesign", "FoldType", "FractionType", "Results", "RandomizeRuns", "StoreDesign", "UseCustomLabels", "UseCustomLevels", "UseCustomCntrPts", "UseCustomAlpha", "UseCustomBase", "HalfDesign", "HasDesign", "AugmentDesign", "FactorCt", "Runs", "NRuns", "CenterPoints", "CenterAxialPoints", "Replicates", "Blocks", "BlocksSelection", "DesignSelection", "RunsSelection", "FoldFactor", "Fraction", "RandomBase", "InteractionOrder", "AddFactors", "BlocksAdded", "Degree", "NumberOfTerms", "Terms", "Alpha", "MixTotal", "AddBlocks", "DisplayUnitProcVar", "StoreParameters", "AugmentCenter", "UseSelectedReps", "ProcVar", "TypeOfDesign", "IdOfFraction", "NumMixTotals", "NumConstraints", "PointTypes", "RepValues", "MixTotals", "LinearConstraint", "AmountColumnName", "Filler_DEP", "Replicate", "BlockReps", "QuarterDesign", "Factors", "ProcVars", "HTCFactorCt", "WPCt", "WPSize", "SPRepCt", "Filler", "CFactors", "Assistant", "Goal", "Target", "Class_Version"],
        "/Data/DOE/Design/Factors/*": ["ClassId", "Type", "LevelCt", "LowLevelDouble", "HighLevelDouble", "LowLevelString", "HighLevelString", "Name", "Generator", "IsRSCatFactor", "FullName", "Class_Version"],
        "/Data/DOE/Design/ProcVars/*": ["ClassId", "Type", "LevelCt", "LowLevelDouble", "HighLevelDouble", "LowLevelString", "HighLevelString", "Name", "Generator", "IsRSCatFactor", "FullName", "Class_Version"],
        "/Data/DOE/Analysis": ["ClassId", "AliasDisplay", "ResultsDisplay", "DisplayUnitCopy", "AnalysisDisplayUnit", "DisplayOrderCopy", "ResidualType", "MixtureModel", "ResponsesString", "Covariates", "Residuals", "Display", "FitTermOrder", "DisplayTermOrder", "NumberOfResponses", "NumberOfTermsIncluded", "NumberOfMeansIncluded", "ResponsesColumns", "ConfLevel", "EffNormalPlt", "EffParetoPlt", "ResHistPlt", "ResNormalPlt", "ResResVsFitsPlt", "ResResVsOrderPlt", "ResResVsVarPlt", "StoreFits", "StoreResids", "StoreStdResids", "StoreDelResids", "StoreEff", "StoreCoeff", "StoreDsgnMat", "StoreHi", "StoreCooks", "StoreDFITS", "StoreQuad", "IncludeBlocks", "IncludeCPoints", "IncludedTerms", "ResultTerms", "MixtureModelType", "DisplayUnitProcVarCopy", "SelectionMethod", "Pseudo", "StoreModel", "IncludeInverseTerms", "NumForcedTerms", "NumBeginTerms", "NumAlternatives", "ProcessVarOrder", "AmountVarOrder", "ForcedTerms", "BeginTerms", "AlphaEnter", "AlphaRemove", "ModelExists", "ResFourPack", "Prediction", "PredFits", "PredSEFits", "PredCLimits", "PredPLimits", "StoreWeights", "StoreAdjWeights", "PredConfLevel", "PredFactors", "PredCovariates", "PredProcVars", "PredMixTotals", "PredBlocks", "AdjMeans", "AdjCovariates", "Weights", "HasCustomTerms", "CustomTermsLegacy_DEP", "MLE", "StoreREff", "EffHalfPlt", "CustomTerms", "WholePlotEffects", "StoreWholePlotResiduals", "DisplayModelSelectionTable", "DisplayModelSelectionDetails", "ConfidenceIntervalType", "BoxCox", "Lambda", "DisplayExpandedTables", "DisplayMethod", "DisplayANOVA", "DisplayModelSummary", "DisplayFactorInfo", "ShouldDisplayRegressionEquation", "DisplayRegressionEquation", "ShouldDisplayCoefficients", "DisplayCoefficients", "ShouldDisplayFits", "DisplayFits", "StoreBoxCox", "StoreFitsOrigResp", "StoreLogResp", "StoreMeans", "StoreOrigRespMeans", "StepwiseBlock", "StepwiseCtPt", "StepwiseCovariates", "MeansTable", "DisplayMeansTable", "ShouldShowAllEffects", "ShowAllEffects", "NumEnterTerms", "EnterTerms", "StepwiseHierarchy", "HierarchyCatTerms", "HierarchyOneTerm", "StoreRatioResids", "NonHierarchicalAction", "ScreeningTerms", "MeanScreeningTerms", "ForcedScreeningTerms", "EnterScreeningTerms", "ForwardInformationSelection", "EnhancedSelectionMethod", "Class_Version"],
        "/Data/DOE/FFModels": ["ClassId", "DOEObjects_Size_DEP", "DOEObjects", "Weights", "MLE"],
    ]

    private static let taguchiFieldOrder: [String: [String]] = [
        "/Data/DOE": ["ClassId", "HasDesign", "HasAnalysis", "HasPlotMain", "HasPlotCube", "HasPlotInteract", "HasPlotContour", "HasPlotSurface", "HasPlotOptimize", "HasPlotMixSimplex", "HasPlotMixTrace", "HasPlotMixContour", "HasPlotMixSurface", "HasPlotMixOverlaid", "HasFactPlotContour", "HasFactPlotSurface", "HasCustomDesign", "HasCustomAnalysis", "HasInnerOuterDesign", "HasInnerOuterAnalysis", "HasFFModels", "HasMixtureModels", "HasResponseModels", "HasOADesign", "HasOAAnalysis", "HasOAPredict", "HasVariabilityData", "HasVariabilityAnalysis", "HasPreprocessData", "HasCustomTerms", "OADesign", "OAAnalysis", "HasMROptimize", "HasCDLCustomDesign", "Class_Version"],
        "/Data/DOE/OADesign": ["ClassId", "DisplayCoded", "HasDesign", "CustomDesign", "StoreDesign", "HasSignalFactor", "UseSignalFactor", "SignalValidated", "UseInteractions", "UseLevels", "InteractionsValidated", "Runs", "Levels0", "Levels1", "Factors0", "Factors1", "FullFactors0", "FullFactors1", "NumberOfFactors", "DesignSelection", "FactorColumns", "OADesignType", "OADesignTypeLevel", "OASignalFactor", "OAFactors", "SelectedInteractions"],
        "/Data/DOE/OADesign/OASignalFactor": ["ClassId", "ColumnID", "Label", "Name", "LevelVals", "LevelValsFiltered", "Column", "Levels", "Extra"],
        "/Data/DOE/OADesign/OAFactors/*": ["ClassId", "ColumnID", "Label", "Name", "LevelVals", "LevelValsFiltered", "Column", "Levels", "Extra"],
        "/Data/DOE/OADesign/SelectedInteractions/*": ["ClassId", "Selected", "Name", "FirstFactorIndex", "SecondFactorIndex"],
        "/Data/DOE/OAAnalysis": ["ClassId", "HasAnalysis", "UseSignalFactor", "NumberOfAnalysis", "NumberOfResponses", "Responses", "FilteredResponses", "TSN", "TMeans", "TSlopes", "TStdDev", "OptionsSelection", "UseRef", "UseEachRef", "UseLn", "ResponseRef", "SignalRef", "EachSignalRef", "GSN", "GMeans", "GSlope", "GStdDev", "GFitted", "SSN", "SMeans", "SStdDev", "SLnStdDev", "SCoeff", "SSlope", "SMSE", "SIntercept", "DisplayPlots", "TermsValidated", "SelectedTerms", "IntRows", "IntCols", "ASN", "AMeans", "ASlopes", "AStdDev", "Fits", "Residuals", "SResiduals", "TResiduals", "Coefficients", "DesignMatrix", "Hi", "Cook", "DFits", "ResidualsType", "ResidualsColumns", "ResHistPlt", "ResNormalPlt", "ResResVsFitsPlt", "ResResVsOrderPlt", "ResResVsVarPlt", "ResFourPack", "Adjust"],
        "/Data/DOE/OAAnalysis/SelectedTerms/*": ["ClassId", "Selected", "Name", "FirstFactorIndex", "SecondFactorIndex"],
    ]

    // Field sequences observed in native Minitab table groups. Unknown keys remain present.
    private static let groupRootFieldOrder = ["Id", "Note", "InputDecimalSeparator", "OutputDecimalSeparator", "GroupingSymbol", "ListSeparator", "ErrorText", "ErrorPosition", "TitleOutput", "ExtraInformation", "Outputs"]
    private static let groupOutputFieldOrder = ["Data", "GraphDoc", "Outputs", "Visible", "Tag", "EditingAttributes", "Class_Version"]
    private static let groupClassFieldOrder: [Int: [String]] = [
        17: ["ClassId", "AutoFormat", "MissingValueLabel", "PrevMissingValueLabel", "StrToStr", "DataToStr", "Numeric", "NumDecPlaces", "PlacesToLeft", "MinValue", "MaxValue", "Subtype", "ShowFullPrecision", "Class_Version"],
        18: ["ClassId", "AutoFormat", "MissingValueLabel", "PrevMissingValueLabel", "StrToStr", "DataToStr", "CharCt", "Class_Version"],
        396: ["ClassId", "Umbrella", "ConvertedToString", "MaxWidth", "SpanColumnCt", "Label", "String", "SpanLabelAlignment", "Class_Version"],
        397: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Base", "MakeSubstitutions", "SentenceValues", "Class_Version"],
        402: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Base", "Class_Version"],
        406: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Titles", "Footnotes", "DefRowCountSet", "DefRowCount", "RowNumber", "ColNumber", "MaxTotemPoleColumnLabel", "RowBreakLines", "RowBreaks", "StringBreakLabels", "TableCol", "IsConstrained", "IsGroupedToPreviousTable", "IsNextTableGrouped", "Interactive", "TableRowTree", "TableRowTreeClassMetadataCounts", "TableRowTreeClassMetadataValues", "TableRowTreeClassMetadataFormattedValues", "TableRowTreeClassMetadataSources", "Class_Version"],
        407: ["ClassId", "Value", "MissingNumeric", "Missing", "Format"],
        408: ["ClassId", "Missing", "Format", "String"],
        410: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Align", "Style", "Truncate", "Blocking", "CanBreak", "Changed", "IsRowLabels", "LabelChanged", "Umbrella", "LabelRowCount", "LeftMargin", "RightMargin", "MaxColWidth", "LeftDecoration", "RightDecoration", "FootnoteMarkers", "Format", "SpanningLabelExists", "Labels", "UnformattedLabels", "LabelLevels", "WidthPercentage", "UserEnteredDecimalPlaces", "ValueTags", "WrapThreshold", "ClassInfoValues", "ClassInfoFormattedValues", "ClassInfoSources", "CellFormats", "StringValues", "Class_Version"],
        411: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Align", "Style", "Truncate", "Blocking", "CanBreak", "Changed", "IsRowLabels", "LabelChanged", "Umbrella", "LabelRowCount", "LeftMargin", "RightMargin", "MaxColWidth", "LeftDecoration", "RightDecoration", "FootnoteMarkers", "Format", "SpanningLabelExists", "Labels", "UnformattedLabels", "LabelLevels", "WidthPercentage", "UserEnteredDecimalPlaces", "ValueTags", "WrapThreshold", "ClassInfoValues", "ClassInfoFormattedValues", "ClassInfoSources", "AncillaryLabels", "Cells", "Class_Version"],
        412: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Align", "Style", "Truncate", "Blocking", "CanBreak", "Changed", "IsRowLabels", "LabelChanged", "Umbrella", "LabelRowCount", "LeftMargin", "RightMargin", "MaxColWidth", "LeftDecoration", "RightDecoration", "FootnoteMarkers", "Format", "SpanningLabelExists", "Labels", "UnformattedLabels", "LabelLevels", "WidthPercentage", "UserEnteredDecimalPlaces", "ValueTags", "WrapThreshold", "ClassInfoValues", "ClassInfoFormattedValues", "ClassInfoSources", "SeparateAutoFormat", "SpecialText", "Values", "SpecialValueStrings", "CellFormats", "SeparateAutoFormat_DEP", "Class_Version"],
        1365: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Title", "Class_Version"],
    ]

    // Inline bar charts use a different schema from opaque, imported graph documents.
    private static let barClassFieldOrder: [Int: [String]] = [
        1384: ["ClassId", "NewGroup", "Important", "IgnoreBriefZero", "UniqueId", "DecPt", "Tag", "Name", "GUID", "LiveLinkingId", "Type", "Title", "DisplayLegend", "ExtraInfo", "Series", "YAxis", "XAxis", "Legend", "Subtitle", "Footnote", "BuiltIn", "Version", "ColorAxis", "ZAxis", "Class_Version"],
        1387: ["ClassId", "Title", "Range", "Type", "DecimalPlace", "ThousandsSep", "CurrencySymbol", "UseParenthesesForNegCurrency", "CurrencySymbolAtEnd", "ExtraSpaceWithCurrency", "TickPositions", "WriteZeroSpanRange", "Class_Version"],
        1389: ["ClassId", "Title", "CategoricalLevels", "Opposite", "Class_Version"],
        1391: ["ClassId", "Title", "Type", "DecimalPlace", "ThousandsSep", "CurrencySymbol", "UseParenthesesForNegCurrency", "CurrencySymbolAtEnd", "ExtraSpaceWithCurrency", "Class_Version"],
        1393: ["ClassId", "data", "Labels", "Class_Version"]
    ]

    static func orderedBarChartGroup(_ group: [String: Any]) throws -> Data {
        try orderedJSON(group, fieldOrder: ["/Outputs/*/Data/YAxis/Range": ["Min", "Max"]], group: true)
    }

    // Rewrite only sorted, fully understood table groups; opaque native data stays byte-for-byte intact.
    static func orderedRecognizedTableGroup(_ bytes: Data) throws -> Data? {
        guard bytes.starts(with: Data(#"{"ErrorPosition":"#.utf8)),
              let object = try? JSONSerialization.jsonObject(with: bytes),
              isRecognizedTableGroup(object) else { return nil }
        return try orderedJSON(object, fieldOrder: [:], group: true)
    }

    private static func isRecognizedTableGroup(_ value: Any) -> Bool {
        guard let root = value as? [String: Any], root["Outputs"] is [Any],
              Set(root.keys).isSubset(of: Set(groupRootFieldOrder)) else { return false }
        func known(_ value: Any) -> Bool {
            if let array = value as? [Any] { return array.allSatisfy(known) }
            guard let object = value as? [String: Any] else { return true }
            let keys = Set(object.keys)
            if let classID = object["ClassId"] as? Int {
                guard let fields = groupClassFieldOrder[classID] else { return false }
                var allowed = Set(fields)
                if classID == 411 { allowed.insert("CellFormats") }
                guard keys.isSubset(of: allowed) else { return false }
            } else if object["Data"] != nil && object["GraphDoc"] != nil {
                guard keys.isSubset(of: Set(groupOutputFieldOrder)),
                      object["GraphDoc"] as? String == "" else { return false }
            } else if !keys.isSubset(of: ["Key", "Value"]) { return false }
            return object.values.allSatisfy(known)
        }
        // Craft snapshots are opaque strings. Minitab still needs the surrounding table in native field order.
        return root.allSatisfy { key, value in
            guard key == "ExtraInformation" else { return known(value) }
            guard let snapshots = value as? [String: String] else { return false }
            return snapshots.keys.allSatisfy { MinitabProjectOutput.ExtraKey(rawValue: $0) != nil }
        }
    }

    private static func orderedJSON(_ object: Any, fieldOrder: [String: [String]], group: Bool = false) throws -> Data {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        func encode(_ value: Any, path: String) throws -> Data {
            let node = path.hasPrefix("/Data/FormulaManager/SetNodes")
            guard group || node || fieldOrder[path] != nil || fieldOrder.keys.contains(where: { $0.hasPrefix(path + "/") }) else {
                return try JSONSerialization.data(withJSONObject: value, options: options)
            }
            if let object = value as? [String: Any] {
                let known: [String]
                if group, path.isEmpty { known = groupRootFieldOrder }
                else if group, path.hasSuffix("/Outputs/*") { known = groupOutputFieldOrder }
                else if group, let classID = object["ClassId"] as? Int {
                    known = groupClassFieldOrder[classID] ?? barClassFieldOrder[classID] ?? []
                }
                else { known = fieldOrder[path] ?? [] }
                // The native reader expects the class before the payload and its version last.
                var keys = known.filter { object[$0] != nil } + object.keys.filter { !known.contains($0) }.sorted()
                if node, object["ClassId"] != nil {
                    keys = ["ClassId"] + keys.filter { $0 != "ClassId" && $0 != "Class_Version" }
                    if object["Class_Version"] != nil { keys.append("Class_Version") }
                }
                var data = Data("{".utf8)
                for (index, key) in keys.enumerated() {
                    if index > 0 { data.append(contentsOf: ",".utf8) }
                    data.append(try JSONSerialization.data(withJSONObject: key, options: options))
                    data.append(contentsOf: ":".utf8)
                    data.append(try encode(object[key]!, path: path + "/" + key))
                }
                data.append(contentsOf: "}".utf8)
                return data
            }
            if let array = value as? [Any] {
                // Keep numeric matrices and row masks on the bulk serializer.
                if node, !array.contains(where: { $0 is [String: Any] }) {
                    return try JSONSerialization.data(withJSONObject: array, options: options)
                }
                var data = Data("[".utf8)
                for (index, item) in array.enumerated() {
                    if index > 0 { data.append(contentsOf: ",".utf8) }
                    data.append(try encode(item, path: path + "/*"))
                }
                data.append(contentsOf: "]".utf8)
                return data
            }
            return try JSONSerialization.data(withJSONObject: value, options: options)
        }
        return try encode(object, path: "")
    }

    private static var sizeError: SigmaError { .invalid("Экспорт превышает предельный размер архива Minitab.") }

    static func variable(_ column: Column, number: Int, type: Int, identifier: String? = nil, matrixWidth: Int = 1, locked: Bool = false) throws -> [String: Any] {
        let name = column.name == column.id ? "" : column.name
        guard name.utf16.count <= 31, !name.hasPrefix("*"),
              !name.contains("'"), !name.contains("#"), !name.contains("\0") else {
            throw SigmaError.invalid("Имя «\(column.name)» не соответствует правилам Minitab. Используйте до 31 символа, без ' и # и без звёздочки в начале.")
        }
        let values = column.values.prefix(column.dataRowCount)
        let isText = column.kind == .text
        let isDate = column.kind == .dateSerial
        let display = column.dateDisplay ?? .dateTime
        // An inline command literal carries its own UTF-16 width.
        let textWidth: Int
        if isText && type == 1 {
            textWidth = values.first?.text.utf16.count ?? 0
        } else if isText, let imported = column.importedTextWidth, (0..<80).contains(imported) {
            textWidth = values.reduce(imported) { width, cell in
                guard case .text(let value) = cell else { return width }
                return max(width, min(80, value.utf16.count))
            }
        } else {
            textWidth = 80
        }
        let missingLabel = isText ? "" : "*"
        var format: [String: Any] = ["AutoFormat": !isDate, "MissingValueLabel": missingLabel,
                                     "PrevMissingValueLabel": missingLabel, "StrToStr": [], "DataToStr": []]
        var storage: [String: Any] = ["ClassId": 447, "CellCt": values.count, "ColCt": matrixWidth, "CharCt": isText ? textWidth : 0,
                                      "HasNumericData": !isText, "HasTextData": isText]
        if isText {
            storage["TextData"] = try values.map { try textValue($0, column: column.name, width: textWidth) }
            format.merge(["ClassId": 18, "CharCt": textWidth, "Class_Version": [1, 1]]) { _, new in new }
        } else {
            let numbers = try values.map { try numericValue($0, column: column.name) }
            storage["NumericData"] = numbers
            if isDate {
                let hasMilliseconds = numbers.contains { value in
                    guard value != WorkbookReading.minitabMissingNumber else { return false }
                    let elapsed = display == .elapsedHours || display == .elapsedMinutes
                    guard elapsed ? abs(value) <= WorksheetDates.maximumDuration : WorksheetDates.contains(value) else { return false }
                    let days = elapsed ? abs(value) : WorksheetDates.timePart(value)
                    return Int64((days * Double(WorksheetDates.dayMilliseconds)).rounded()) % 1_000 != 0
                }
                let defaultFormat = dateFormat(display)
                var packed = column.importedDateFormat ?? defaultFormat
                if column.importedDateFormat == nil && hasMilliseconds {
                    let modern: [UInt32]
                    switch display {
                    case .time: modern = [0x720d20c4, 0x20f20e, 0, 0, 0x3a0000]
                    case .dateTime: modern = [0x72044017, 0x0d20c209, 0x20f20e2, 0, 0x3a002d]
                    case .elapsedHours: modern = [0x720d20c4, 0x20f20e, 0x20000000, 0, 0x3a0000]
                    case .elapsedMinutes: modern = [0x720e20d3, 0x20f, 0x20000000, 0, 0x3a0000]
                    case .date: modern = defaultFormat.modern
                    }
                    packed = .init(modern: modern, legacy14: defaultFormat.legacy14, legacy17: defaultFormat.legacy17)
                }
                let modern: [UInt32]
                let old = packed.modern
                let oldFractionWidth = old.count == 5 ? (old[1] >> 20) & 15 : 0
                if old.count == 5, (old[0] == 0x420d10c4 || old[0] == 0x420d20c4),
                   (1...3).contains(oldFractionWidth), old[1] == (0x20e | ((oldFractionWidth << 8 | 0x11) << 12)),
                   old[2] == 0, old[3] == 0, old[4] == 0x3a0000 {
                    let tag = oldFractionWidth == 2 ? 0 : oldFractionWidth
                    modern = [old[0] | tag << 28, 0x20f20e, 0, 0, 0x3a0000]
                } else if old == [0x42044017, 0x0d20c209, 0x31120e2, 0, 0x3a002d] {
                    modern = [0x72044017, 0x0d20c209, 0x20f20e2, 0, 0x3a002d]
                } else { modern = packed.modern }
                format["TimeFmt14_DEP"] = packed.legacy14
                format["TimeFmt17_DEP"] = packed.legacy17
                format.merge(["ClassId": 19, "TimeFmt": modern,
                              "Class_Version": [2, 1]]) { _, new in new }
            } else {
                let present = numbers.lazy.filter { $0 != WorkbookReading.minitabMissingNumber }
                let automatic = automaticNumericFormat(numbers)
                format.merge(["ClassId": 17, "Numeric": automatic.numeric, "NumDecPlaces": automatic.decimals, "PlacesToLeft": automatic.left,
                              "MinValue": present.min() ?? 0, "MaxValue": present.max() ?? 0, "Subtype": 0,
                              "ShowFullPrecision": false, "Class_Version": [3, 1]]) { _, new in new }
                format["Subtype"] = automatic.subtype
            }
        }
        if column.kind == .numeric, column.currencyFormat == nil, column.fixedDecimalPlaces == nil, column.numericNotation == nil,
           let automatic = column.importedAutoNumericFormat, let digest = automatic.valuesDigest,
           digest == column.autoNumericValuesDigest() {
            let subtype = automatic.subtype ?? 0
            guard (0...2).contains(automatic.numeric), (0...16).contains(automatic.decimalPlaces),
                  (0...308).contains(automatic.placesToLeft),
                  subtype == 0 || (subtype == 2 && automatic.numeric == 1) else {
                throw SigmaError.invalid("Недопустимый автоматический числовой формат.")
            }
            format["Numeric"] = automatic.numeric
            format["NumDecPlaces"] = automatic.decimalPlaces
            format["PlacesToLeft"] = automatic.placesToLeft
            format["Subtype"] = subtype
            format["ShowFullPrecision"] = automatic.showFullPrecision
        }
        if column.kind == .numeric, let currency = column.currencyFormat {
            format["AutoFormat"] = false
            format["Subtype"] = 3
            format["NumDecPlaces"] = currency.decimals
            format["NumericFmtSubtype"] = ["ClassId": 0, "Symbol": currency.symbol, "LanguageId": currency.language,
                                          "DecimalPlaces": currency.decimals, "PositiveFormat": currency.placement,
                                          "UseMinusForNegative": currency.negativeSign, "Class_Version": [1, 1]] as [String: Any]
        }
        if column.kind == .numeric, column.currencyFormat == nil, let places = column.fixedDecimalPlaces {
            guard (0...16).contains(places) else { throw SigmaError.invalid("Недопустимое число десятичных знаков.") }
            format["AutoFormat"] = false
            format["Numeric"] = column.numericNotation == .exponential ? 1 : 0
            format["Subtype"] = column.numericNotation?.rawValue ?? 1
            if column.numericNotation == .percentage {
                format["NumericFmtSubtype"] = ["ClassId": 0, "DecimalPlaces": places, "Class_Version": [1, 1]] as [String: Any]
            }
            format["NumDecPlaces"] = places
        }
        let worksheetOrder = isText && column.worksheetLevelOrder == true
        let order = worksheetOrder ? [] : (column.levelOrder ?? [])
        var ordering: [String: Any] = ["ClassId": 0, "DefinedSortOrder": worksheetOrder ? 1 : (order.isEmpty ? 0 : 2),
                                       "NumericOrder": [], "TextOrder": []]
        if !order.isEmpty {
            guard Set(order).count == order.count, !order.contains(.missing) else {
                throw SigmaError.invalid("Проверьте порядок значений столбца «\(column.name)».")
            }
            ordering[isText ? "TextOrder" : "NumericOrder"] = try order.enumerated().map { rank, level -> [String: Any] in
                if isText {
                    return ["Key": try textValue(level, column: column.name), "Value": rank + 1]
                }
                return ["Key": try numericValue(level, column: column.name), "Value": rank + 1]
            }
        }
        var body: [String: Any] = [
            "ClassId": 437, "Name": name, "Desc": column.columnDescription ?? "", "Format": ["Key": isText ? 3 : isDate ? 2 : 1, "Value": format],
            "VarData": ["ClassId": 439, "VariableType": type, "Data": isText ? 2 : 1, "VarDataBody": storage,
                        "Locked": locked, "Class_Version": [2]], "Ordering": ordering,
            "FormatType": type == 4 ? 0 : 3, "GeneralVarFmt": type == 4 ? ["ClassId": 0, "Hidden": false] : ["ClassId": 0, "Hidden": false, "AutoWidening": true,
                                              "FormatSet": false, "DisplayedWidthDouble": 0,
                                              "DisplayedWidthInt": 0, "WidthSetIndividually": false],
            "Available": true, "Compressed": false, "HasChanged": false, "FormatDirty": false, "Class_Version": [2]
        ]
        if type == 3, let layout = column.importedColumnLayout {
            body["GeneralVarFmt"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layout))
        }
        return ["ClassId": type == 4 ? 436 : 434, "DefaultBody": false,
                "VarId": ["ClassId": 440, "Variable": type, "Copy": false, "Attached": true, "VarId": number],
                "WorksheetVarBody": body, "WorksheetVar": NSNull(), "Id": identifier ?? UUID().uuidString.lowercased(),
                "ReadOnly": false, "OriginalVarId": "", "Class_Version": [1, 4]]
    }

    private static func numericValue(_ cell: Cell, column: String) throws -> Double {
        if cell == .missing { return WorkbookReading.minitabMissingNumber }
        guard let number = cell.number, number.isFinite, number != WorkbookReading.minitabMissingNumber else {
            throw SigmaError.invalid("В «\(column)» есть значение, которое нельзя записать как число Minitab.")
        }
        return number
    }

    private static func textValue(_ cell: Cell, column: String, width: Int = 80) throws -> String {
        if cell == .missing { return "" }
        guard case .text(let text) = cell, text.utf16.count <= width, !text.contains("\0") else {
            throw SigmaError.invalid("В «\(column)» есть значение, которое нельзя записать как текст Minitab. Допускается до \(width) символов.")
        }
        return text
    }

    static func dateFormat(_ display: Column.DateDisplay) -> Column.DateFormatWords {
        // The yyyy-mm-dd mask in Visualizing Data.mwx has different legacy encodings.
        let words: (modern: [UInt32], legacy: [UInt32])
        switch display {
        case .date:
            return .init(modern: [1_107_574_803, 521, 0, 0, 3_801_133],
                         legacy14: [68_305_563, 0, 3_801_134], legacy17: [43_140_123, 0, 3_801_133, 0])

        case .dateTime:
            return .init(modern: [0x42044016, 0x0d20c209, 0x20e2, 0, 0x3a002d],
                         legacy14: [2_980_155_724, 2, 3_801_135], legacy17: [2_980_155_724, 2, 3_801_135, 0])
        case .time:
            return .init(modern: [0x420d20c3, 0x20e, 0, 0, 0x3a0000],
                         legacy14: [176_810, 0, 3_801_088], legacy17: [176_810, 0, 3_801_088, 0])
        case .elapsedMinutes: words = ([0x420e20d2, 0, 0x20000000, 0, 3_801_088], [0, 0, 3_801_088])
        case .elapsedHours: words = ([0x420d20c3, 0x20e, 0x20000000, 0, 3_801_088], [0, 0, 3_801_088])
        }
        return .init(modern: words.modern, legacy14: words.legacy, legacy17: words.legacy + [0])
    }
}
