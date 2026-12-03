import Foundation
import ZIPFoundation

public enum MinitabWorksheetWriting {
    static let version = 20200604.0
    private static let sheetID = "/sheets/0/sheet"

    public static func encode(_ sheet: Worksheet, runs: [AnalysisRun] = [], manualFormulas: Bool = false) throws -> Data {
        try Workbook.checkDimensions([sheet])
        let metadata: [String: Any] = ["Version": version, "Worksheet": metadataLink(sheet, uri: sheetID)]
        let worksheet = try document(sheet, identifier: sheet.minitabIdentity?.id ?? UUID().uuidString.lowercased(),
                                     runs: runs, columnIDs: sheet.minitabIdentity?.columns ?? [:],
                                     manualFormulas: manualFormulas)
        return try archive([("/sheet_metadata_20.json", metadata), (sheetID + ".json", worksheet)])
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
        let models = try MinitabModelWriting.graph(runs, sheet: sheet, uri: uri, onStoredModel: onStoredModel)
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
            try add(path, JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes]))
        }
        for (path, data) in members { try add(path, data) }
        guard let data = archive.data, data.count <= WorkbookReading.maxFile else { throw sizeError }
        return data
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
                let packed = column.importedDateFormat ?? dateFormat(display)
                format["TimeFmt14_DEP"] = packed.legacy14
                format["TimeFmt17_DEP"] = packed.legacy17
                format.merge(["ClassId": 19, "TimeFmt": packed.modern,
                              "Class_Version": [2, 1]]) { _, new in new }
            } else {
                let present = numbers.lazy.filter { $0 != WorkbookReading.minitabMissingNumber }
                format.merge(["ClassId": 17, "Numeric": 0, "NumDecPlaces": 0, "PlacesToLeft": 0,
                              "MinValue": present.min() ?? 0, "MaxValue": present.max() ?? 0, "Subtype": 0,
                              "ShowFullPrecision": false, "Class_Version": [3, 1]]) { _, new in new }
            }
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

        case .dateTime: words = ([1_091_113_028, 2_150_668, 0, 0, 3_801_135], [2_980_155_724, 2, 3_801_135])
        case .time: words = ([1_108_156_610, 0, 0, 0, 3_801_088], [176_810, 0, 3_801_088])
        case .elapsedMinutes: words = ([0x020e20d2, 0, 0, 0, 3_801_088], [0, 0, 3_801_088])
        case .elapsedHours: words = ([0x020d20c2, 0, 0, 0, 3_801_088], [0, 0, 3_801_088])
        }
        return .init(modern: words.modern, legacy14: words.legacy, legacy17: words.legacy + [0])
    }
}
