import Foundation
import CryptoKit
import os
import ZIPFoundation

public enum SigmaError: LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        }
    }
}

public enum Cell: Codable, Hashable, Sendable {
    case number(Double)
    case text(String)
    case missing

    public var number: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    static func levelPrecedes(_ first: Cell, _ second: Cell) -> Bool {
        if let left = first.number, let right = second.number { return left < right }
        return first.text < second.text
    }

    public var text: String {
        switch self {
        case .number(let value):
            value.formatted(.number.grouping(.never).precision(.significantDigits(1...15)))
        case .text(let value): value
        case .missing: "—"
        }
    }
}

public struct Column: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case numeric, text, dateSerial
    }

    public enum DateDisplay: String, Codable, Equatable, Sendable {
        case date, dateTime, time, elapsedMinutes, elapsedHours
    }

    public struct CurrencyFormat: Codable, Equatable, Sendable {
        public var symbol: String
        let language: UInt32
        public var decimals: Int
        public var placement: Int
        public var negativeSign: Bool

        public init(locale: Locale) {
            let code = NSLocale.windowsLocaleCode(fromLocaleIdentifier: locale.identifier)
            language = code == 0 ? 1033 : code
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .currency
            symbol = formatter.currencySymbol ?? "$"
            decimals = formatter.maximumFractionDigits
            let suffix = formatter.positiveSuffix ?? ""
            let follows = !symbol.isEmpty && suffix.contains(symbol)
            let affix = follows ? suffix : formatter.positivePrefix ?? ""
            placement = (follows ? 1 : 0) + (affix.contains(where: \.isWhitespace) ? 2 : 0)
            negativeSign = true
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "Symbol", language = "LanguageId", decimals = "DecimalPlaces"
            case placement = "PositiveFormat", negativeSign = "UseMinusForNegative"
        }

        public func display(_ number: Double) -> String? {
            guard (0...30).contains(decimals), (0...3).contains(placement),
                  let identifier = NSLocale.localeIdentifier(fromWindowsLocaleCode: language) else { return nil }
            let amount = abs(number).formatted(.number.locale(Locale(identifier: identifier)).precision(.fractionLength(decimals)))
            let space = placement >= 2 ? " " : ""
            let text = placement.isMultiple(of: 2) ? symbol + space + amount : amount + space + symbol
            return number < 0 ? (negativeSign ? "-" + text : "(" + text + ")") : text
        }
    }

    public enum NumericNotation: Int, Codable, Sendable {
        case exponential = 2, percentage = 4
    }
    public var numericNotation: NumericNotation?
    public var fixedDecimalPlaces: Int?
    public var currencyFormat: CurrencyFormat?
    public var id: String
    public var name: String
    public var kind: Kind {
        didSet {
            if kind != oldValue {
                importedDateFormat = nil
                importedTextWidth = nil
                importedAutoNumericFormat = nil
            }
        }
    }
    public var values: [Cell]
    var minitabConditionalFormat: Data?
    public var hasConditionalFormatting: Bool { minitabConditionalFormat != nil }
    public var lightGreenHighlightThreshold: Double? {
        guard let data = minitabConditionalFormat, kind == .numeric,
              let format = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              format["Valid"] as? [Bool] == [true],
              let rules = format["ConditionalFormats"] as? [[String: Any]], rules.count == 1,
              let rule = rules.first, rule["Key"] as? Int == 1,
              let style = rule["Value"] as? [String: Any], style["Operator"] as? Int == 1,
              style["FillColorSet"] as? Int == 1, style["FillColor"] as? Int == 64,
              style["TextColor"] as? Int == 69,
              ["Bold", "Italic", "Underline"].allSatisfy({ style[$0] as? Int == 0 }),
              let threshold = style["Value"] as? Double, threshold.isFinite else { return nil }
        return threshold
    }

    public mutating func setLightGreenHighlightThreshold(_ threshold: Double) throws {
        guard kind == .numeric, threshold.isFinite, id.first == "C", let number = Int(id.dropFirst()), number > 0 else {
            throw SigmaError.invalid("Для подсветки нужен числовой столбец и конечный числовой порог.")
        }
        var format: [String: Any]
        if let existing = minitabConditionalFormat {
            guard lightGreenHighlightThreshold != nil,
                  var saved = try JSONSerialization.jsonObject(with: existing) as? [String: Any],
                  var rules = saved["ConditionalFormats"] as? [[String: Any]],
                  var style = rules[0]["Value"] as? [String: Any] else {
                throw SigmaError.invalid("Редактор порога поддерживает одно правило со светло-зелёной заливкой.")
            }
            style["Value"] = threshold
            rules[0]["Value"] = style
            saved["ConditionalFormats"] = rules
            format = saved
        } else {
            let style: [String: Any] = ["ClassId": 0, "Class_Version": [1, 1, 1], "Operator": 1, "Value": threshold,
                                        "FillColorSet": 1, "FillColor": 64, "TextColorSet": 1, "TextColor": 69,
                                        "BoldSet": 1, "Bold": 0, "ItalicSet": 1, "Italic": 0, "UnderlineSet": 1, "Underline": 0]
            format = ["ClassId": 0, "Class_Version": [1, 2], "ColumnId": number, "Valid": [true],
                      "ConditionalFormats": [["Key": 1, "Valid_DEP": 1, "Value": style]]]
        }
        minitabConditionalFormat = try JSONSerialization.data(withJSONObject: format, options: .sortedKeys)
    }

    public var columnDescription: String?
    private var customLevelOrder: [Cell]?
    public internal(set) var worksheetLevelOrder: Bool?
    public var levelOrder: [Cell]? {
        get {
            guard kind == .text, worksheetLevelOrder == true else { return customLevelOrder }
            var seen = Set<Cell>()
            return values.filter { $0 != .missing && seen.insert($0).inserted }
        }
        set {
            worksheetLevelOrder = nil
            customLevelOrder = newValue
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, values, dateDisplay, storedRowCount, fixedDecimalPlaces, numericNotation, currencyFormat, worksheetLevelOrder, columnDescription, minitabConditionalFormat, importedDateFormat
        case importedTextWidth, importedColumnLayout, importedAutoNumericFormat
        case customLevelOrder = "levelOrder"
    }
    struct DateFormatWords: Codable, Equatable, Sendable {
        let modern: [UInt32]
        let legacy14: [UInt32]?
        let legacy17: [UInt32]?
    }
    var importedDateFormat: DateFormatWords?
    struct AutoNumericFormat: Codable, Equatable, Sendable {
        let numeric: Int
        let decimalPlaces: Int
        let placesToLeft: Int
        let showFullPrecision: Bool
        var subtype: Int? = nil
        var valuesDigest: Data? = nil
    }
    var importedAutoNumericFormat: AutoNumericFormat?
    func autoNumericValuesDigest() -> Data? {
        guard kind == .numeric else { return nil }
        var hash = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(36_864)
        let end = values.lastIndex { $0 != .missing }.map { $0 + 1 } ?? 0
        for cell in values.prefix(end) {
            switch cell {
            case .missing: buffer.append(0)
            case .number(let value):
                guard value.isFinite else { return nil }
                buffer.append(1)
                var bits = value.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { buffer.append(contentsOf: $0) }
            default: return nil
            }
            if buffer.count >= 32_768 {
                hash.update(data: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        hash.update(data: buffer)
        return Data(hash.finalize())
    }
    struct MinitabColumnLayout: Codable, Equatable, Sendable {
        var ClassId = 0
        var Hidden = false
        var AutoWidening = true
        var FormatSet = false
        var DisplayedWidthDouble = 0.0
        var DisplayedWidthInt = 0
        var WidthSetIndividually = false
    }
    var importedColumnLayout: MinitabColumnLayout?
    public var isHidden: Bool {
        get { importedColumnLayout?.Hidden == true }
        set {
            var layout = importedColumnLayout ?? MinitabColumnLayout()
            layout.Hidden = newValue
            importedColumnLayout = layout == MinitabColumnLayout() ? nil : layout
        }
    }
    public var allowsAutomaticWidening: Bool {
        guard let layout = importedColumnLayout else { return true }
        return layout.AutoWidening && !layout.WidthSetIndividually
    }
    public var displayedWidthInCharacters: Double? {
        guard let layout = importedColumnLayout else { return nil }
        for width in [layout.DisplayedWidthDouble, Double(layout.DisplayedWidthInt)] where width > 0 && width <= 80 {
            return width
        }
        return nil
    }
    public mutating func setDisplayWidth(characters: Double) throws {
        guard (1...80).contains(characters) else { throw SigmaError.invalid("Укажите ширину от 1 до 80 символов.") }
        var layout = importedColumnLayout ?? MinitabColumnLayout()
        layout.AutoWidening = false
        layout.WidthSetIndividually = true
        layout.DisplayedWidthDouble = characters
        layout.DisplayedWidthInt = Int(characters)
        importedColumnLayout = layout
    }
    var importedTextWidth: Int?
    public internal(set) var dateDisplay: DateDisplay? {
        didSet { if dateDisplay != oldValue { importedDateFormat = nil } }
    }
    public var numbers: [Double?] { values.map(\.number) }
    public var sampleNumbers: [Double?] { values.prefix(dataRowCount).map(\.number) }
    // A row belongs to the pair if either column has data there, including
    // an explicitly stored missing value. Ignore spare worksheet capacity.
    public func pairedSampleNumbers(with other: Column) -> ([Double?], [Double?]) {
        let count = max(dataRowCount, other.dataRowCount)
        return (values.prefix(count).map(\.number), other.values.prefix(count).map(\.number))
    }

    // With two groups the first label defines the sign of a difference or
    // the numerator of a ratio. Keep the worksheet order for manual selection
    // among more than two groups.
    public var testGroupLevels: [Cell] {
        var seen = Set<Cell>()
        let levels = values.filter { $0 != .missing && $0 != .text("") && seen.insert($0).inserted }
        guard levels.count == 2 else { return levels }
        guard let first = levelOrder?.first(where: seen.contains) else {
            return levels.sorted(by: Cell.levelPrecedes)
        }
        return first == levels[0] ? levels : [levels[1], levels[0]]
    }

    func testSamples(groupedBy factor: Column, cancellation: () throws -> Void) throws
        -> [(level: Cell, values: [Double?])] {
        guard kind == .numeric, id != factor.id, values.count == factor.values.count else {
            throw SigmaError.invalid("Выберите числовой отклик и отдельный столбец групп такой же длины.")
        }
        let levels = factor.testGroupLevels
        guard levels.count == 2 else { throw SigmaError.invalid("Столбец групп должен содержать две группы.") }
        guard levels.allSatisfy({ $0.number?.isFinite ?? true }) else { throw Statistics.rangeError }
        var first: [Double?] = [], second: [Double?] = []
        for (index, level) in factor.values.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            if level == .missing || level == .text("") { continue }
            let cell = values[index]
            guard cell == .missing || cell.number?.isFinite == true else { throw Statistics.rangeError }
            if level == levels[0] { first.append(cell.number) }
            else { second.append(cell.number) }
        }
        return [(levels[0], first), (levels[1], second)]
    }

    public internal(set) var storedRowCount: Int?

    public var dataRowCount: Int {
        let occupied = values.lastIndex(where: { $0 != .missing }).map { $0 + 1 } ?? 0
        return max(storedRowCount ?? 0, occupied)
    }

    public init(id: String, name: String, kind: Kind, values: [Cell], storedRowCount: Int? = nil,
                dateDisplay: DateDisplay? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.values = values
        self.storedRowCount = storedRowCount
        self.dateDisplay = dateDisplay
    }
}

public struct Worksheet: Codable, Equatable, Identifiable, Sendable {
    struct MinitabIdentity: Codable, Equatable, Sendable {
        let uri: String?
        let id: String?
        var columns: [String: String]
        var deletedColumns: [String: String]? = nil
        let columnOrder: [String]
        var createdDate: Double? = nil
        var stockDesign: ImportedFactorialDesign? = nil
        var taguchiSettings: ImportedTaguchiSettings? = nil
        var constantUUIDs: [Int: String]? = nil
    }

    struct ImportedFactorialDesign: Codable, Equatable, Sendable {
        let document: Data
        let columnNames: [String]
        let rowCount: Int
        let layout: FactorialAnalysis.Layout
        var compatibleRevision: UUID? = nil
    }

    struct ImportedTaguchiSettings: Codable, Equatable, Sendable {
        let document: Data
        let columnNames: [String]
        let rowCount: Int
        let layout: TaguchiDesign.Layout
        var compatibleRevision: UUID?
        // Craft-only dialog state. The original OAAnalysis document remains available for export.
        var localAnalysis: Data? = nil
        var localRevision: UUID? = nil
        var residualOrderID: String? = nil
        var groupingIDs: [String]? = nil
        var columnIDs: [String]? = nil
    }

    struct StoredConstant: Codable, Equatable, Sendable {
        let value: Double?
        var text: String? = nil
        var name: String? = nil

        var kind: Column.Kind { text == nil ? .numeric : .text }
        var cell: Cell {
            if let text { return text.isEmpty ? .missing : .text(text) }
            return value.map(Cell.number) ?? .missing
        }
    }

    func resolvedConstant(_ id: Int) -> StoredConstant? {
        if let stored = constants?[id] { return stored }
        switch id {
        case 998: return StoredConstant(value: nil)
        case 999: return StoredConstant(value: exp(1.0))
        case 1000: return StoredConstant(value: .pi)
        default: return nil
        }
    }

    public struct Formula: Codable, Equatable, Sendable {
        public let expression: String
        let dependencies: [String]
        public internal(set) var stale: Bool?
    }

    public var id: Int
    public var name: String
    public var rowCount: Int
    public internal(set) var defaultColumnWidth: Int?
    public internal(set) var enterAcross: Bool?
    public var columns: [Column]
    public var visibleColumns: [Column] { columns.filter { !$0.isHidden } }
    public internal(set) var dataRevision: UUID?
    var constants: [Int: StoredConstant]?
    var matrices: [Int: [[Double?]]]?
    struct MatrixIdentity: Codable, Equatable, Sendable {
        let name: String
        let uuid: String?
    }
    var unimportedConstantCount: Int?
    var unimportedModelCount: Int?
    var unimportedMatrixCount: Int?
    var matrixIdentities: [Int: MatrixIdentity]?
    public func matrixName(_ id: Int) -> String? {
        guard let name = matrixIdentities?[id]?.name, !name.isEmpty else { return nil }
        return name
    }
    public internal(set) var formulas: [String: Formula]?
    public internal(set) var factorialLayout: FactorialAnalysis.Layout?
    public internal(set) var variabilityInputs: [String: VariabilityPreprocessing.Binding]?
    public internal(set) var responseSurfacePlan: ResponseSurfaceAnalysis.Layout?
    public internal(set) var mixturePlan: MixtureDesign.Layout?
    public internal(set) var taguchiPlan: TaguchiDesign.Layout?
    var storedReliabilityDefinitions: [ReliabilityDataDefinition.Named]?
    private var savedExternalLinks: [WorksheetDataLink]?
    public var externalLinks: [WorksheetDataLink] {
        get { savedExternalLinks ?? [] }
        set { savedExternalLinks = newValue.isEmpty ? nil : newValue }
    }
    public struct Description: Codable, Equatable, Sendable {
        public var creator = ""
        public var date = ""
        public var comments = ""
        public init() {}
        init(_ creator: String?, _ date: String?, _ comments: String?) {
            self.creator = creator ?? ""
            self.date = date ?? ""
            self.comments = comments ?? ""
        }
    }

    var documentDescription: Description?
    var listingDescription: Description?
    public var sheetDescription: Description {
        get {
            let body = documentDescription ?? Description()
            let link = listingDescription ?? Description()
            return Description(body.creator.isEmpty ? link.creator : body.creator,
                               body.date.isEmpty ? link.date : body.date,
                               body.comments.isEmpty ? link.comments : body.comments)
        }
        set {
            let prior = sheetDescription
            var body = documentDescription ?? Description()
            var link = listingDescription ?? Description()
            for key in [\Description.creator, \Description.date, \Description.comments] where prior[keyPath: key] != newValue[keyPath: key] {
                body[keyPath: key] = newValue[keyPath: key]
                link[keyPath: key] = newValue[keyPath: key]
            }
            documentDescription = body == Description() ? nil : body
            listingDescription = link == Description() ? nil : link
        }
    }
    public mutating func clearConditionalFormatting(columnID: String? = nil) {
        for index in columns.indices where columnID == nil || columnID == columns[index].id {
            columns[index].minitabConditionalFormat = nil
        }
    }

    var minitabIdentity: MinitabIdentity?

    private enum CodingKeys: String, CodingKey {
        case id, name, rowCount, columns, enterAcross, defaultColumnWidth, dataRevision, formulas, matrices, factorialLayout, responseSurfacePlan, minitabIdentity, variabilityInputs
        case mixturePlan, taguchiPlan, storedReliabilityDefinitions, savedExternalLinks
        case unimportedConstantCount, matrixIdentities, unimportedMatrixCount, unimportedModelCount, listingDescription, documentDescription
        case constants = "numericConstants"
    }

    init(blankWithID id: Int, name: String) {
        let initialColumn = Column(id: "C1", name: "C1", kind: .numeric, values: Array(repeating: .missing, count: 12))
        self.init(id: id, name: name, rowCount: initialColumn.values.count, columns: [initialColumn])
    }

    var isBlankForDesign: Bool {
        var blank = columns.isEmpty
            ? Worksheet(id: id, name: name, rowCount: 0, columns: [])
            : Worksheet(blankWithID: id, name: name)
        blank.defaultColumnWidth = defaultColumnWidth
        blank.enterAcross = enterAcross
        blank.dataRevision = dataRevision
        return self == blank
    }

    public init(id: Int, name: String, rowCount: Int, columns: [Column]) {
        self.id = id
        self.name = name
        self.rowCount = rowCount
        self.columns = columns
    }
}

public struct Workbook: Codable, Equatable, Sendable {
    public struct RelatedDocument: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case file = "FILE"
            case address = "ADDRESS"
        }

        public var kind: Kind
        public var path: String
        public var description: String

        public init(kind: Kind, path: String, description: String) {
            self.kind = kind
            self.path = path
            self.description = description
        }

        enum CodingKeys: String, CodingKey {
            case kind = "document_type", path, description
        }

        public func destination(relativeTo project: URL?) -> URL? {
            switch kind {
            case .file:
                let expanded = (path as NSString).expandingTildeInPath
                guard !expanded.isEmpty, !expanded.contains("\0") else { return nil }
                if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
                guard !expanded.contains("\\"), !expanded.contains(":"), let project else { return nil }
                return project.deletingLastPathComponent().appendingPathComponent(expanded).standardizedFileURL
            case .address:
                guard let parts = URLComponents(string: path),
                      ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                      let host = parts.host, !host.isEmpty else { return nil }
                return parts.url
            }
        }
    }

    public var name: String
    public var sheets: [Worksheet]
    public var savedCommands: Int
    public var historyEntries: Int
    var minitabProjectID: UUID?
    var minitabDOEModelRegistry: MinitabDOEModelRegistry?
    static let unsupportedModels = "Сохранённые модели Minitab"
    static let unsupportedReports = "Отчёты Minitab"
    public var projectDescription: Worksheet.Description?
    public var relatedDocuments: [RelatedDocument]?
    public var minitabHistory: [String]?
    public internal(set) var mpxExportLosses: [String]?
    public var unhandled: [String]
    var nextSheetID: Int?
    var lastMARSModelID: Int?
    var lastAutomaticRegressionModelID: Int?
    var lastAutomaticClassificationModelID: Int?
    var lastLogisticClassificationModelID: Int?
    var lastMultipleRegressionModelID: Int?
    var manualFormulaCalculation: Bool?
    public var usesManualFormulas: Bool { manualFormulaCalculation == true }

    public init(name: String, sheets: [Worksheet], savedCommands: Int = 0,
                historyEntries: Int = 0, unhandled: [String] = []) {
        self.name = name
        self.sheets = sheets
        self.savedCommands = savedCommands
        self.historyEntries = historyEntries
        self.unhandled = unhandled
    }
}

public enum WorkbookReading {
    public static let maxFile = 32 * 1024 * 1024
    static let maxInflated = 64 * 1024 * 1024
    static let maxCells = 1_000_000
    static let maxArchiveEntries = 2_048
    static let minitabMissingNumber = 1.23456e30
    static let archiveError = SigmaError.invalid("Повреждённый или неподдерживаемый ZIP-архив Minitab.")

    public static func fileData(_ url: URL) throws -> Data {
        let file: FileHandle
        do {
            file = try FileHandle(forReadingFrom: url)
        } catch let error as CocoaError where error.code == .fileReadNoPermission || error.code == .fileWriteNoPermission {
            // FileHandle can report a write denial (513) even when opening read-only.
            throw SigmaError.invalid("Нет разрешения на чтение файла «\(url.lastPathComponent)».")
        }
        defer { try? file.close() }
        let data = try file.read(upToCount: maxFile + 1) ?? Data()
        guard data.count <= maxFile else { throw SigmaError.invalid("Файл превышает 32 МиБ.") }
        return data
    }

    public static func read(_ url: URL) throws -> Workbook {
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        switch ext {
        case "mwx", "mpx":
            return try readMinitab(fileData(url), isProject: ext == "mpx", name: name)
        case "mtw":
            return try LegacyMinitabWorksheet.read(fileData(url), name: name)
        case "mpj":
            return try LegacyMinitabProject.read(fileData(url), name: name)
        case "csv", "tsv":
            return try DelimitedWorkbook.read(fileData(url), name: name, tabSeparated: ext == "tsv")
        case "xlsx":
            return try ExcelWorkbook(data: fileData(url), name: name).workbook()
        default:
            throw SigmaError.invalid("Выберите файл MWX, MTW, MPX, MPJ, XLSX, CSV или TSV.")
        }
    }

    public static func openProject(_ url: URL, password: String? = nil) throws -> SigmaProject {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "sigmatab":
            return try ProjectFileProtection.open(fileData(url), password: password).project
        case "mwx", "mpx":
            return try parseMinitabSafely(fileData(url), isProject: ext == "mpx",
                                          name: url.deletingPathExtension().lastPathComponent, restoreModels: true)
        default:
            return try SigmaProject(workbook: read(url))
        }
    }

    public static func readMinitab(_ data: Data, isProject: Bool, name: String = "Minitab") throws -> Workbook {
        try parseMinitabSafely(data, isProject: isProject, name: name, restoreModels: false).workbook
    }

    private static func parseMinitabSafely(_ data: Data, isProject: Bool, name: String, restoreModels: Bool) throws -> SigmaProject {
        try withMinitabStack {
            try parseMinitab(data, isProject: isProject, name: name, restoreModels: restoreModels)
        }
    }

    static func withMinitabStack<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) throws -> T {
        let thread = pthread_self()
        let top = UInt(bitPattern: pthread_get_stackaddr_np(thread))
        let size = UInt(pthread_get_stacksize_np(thread))
        var marker: UInt8 = 0
        let current = withUnsafePointer(to: &marker) { UInt(bitPattern: $0) }
        if top >= size, current >= top - size, current <= top, current - (top - size) >= 2 * 1024 * 1024 {
            return try operation()
        }
        let result = OSAllocatedUnfairLock<Result<T, Error>?>(initialState: nil)
        let finished = DispatchSemaphore(value: 0)
        let worker = Thread {
            defer { finished.signal() }
            let value = Result { try operation() }
            result.withLock { $0 = value }
        }
        // Reading and writing native model records keeps several large result structures on the stack in debug builds.
        worker.stackSize = 8 * 1024 * 1024
        worker.start()
        finished.wait()
        guard let value = result.withLock({ $0 }) else { throw SigmaError.invalid("Не удалось обработать файл Minitab.") }
        return try value.get()
    }

    private static func parseMinitab(_ data: Data, isProject: Bool, name: String, restoreModels: Bool) throws -> SigmaProject {
        let archive = try Zip(data, malformed: archiveError)
        let entries = archive.entries
        var used = Set<String>()
        func contents(at path: String, expectedSize: Int? = nil) throws -> Data {
            let data = try archive.contents(at: path, expectedSize: expectedSize)
            used.insert(path)
            return data
        }

        func decode<T: Decodable>(_ type: T.Type, at path: String) throws -> T {
            let data = try contents(at: path)
            do { return try JSONDecoder().decode(type, from: data) }
            catch { throw SigmaError.invalid("Неподдерживаемая структура Minitab: \(path).") }
        }

        func blobPath(_ link: String, count: Int, sheetPath: String) throws -> String {
            let fields = link.split(separator: "?", omittingEmptySubsequences: false)
            guard fields.count == 2, fields[1].hasPrefix("size="),
                  Int(fields[1].dropFirst(5)) == count,
                  (0...maxCells).contains(count) else { throw archiveError }
            let path = try archiveKey(String(fields[0]))
            let folder = path.hasPrefix("blobs/") ? "blobs/" : sheetPath + "/"
            guard path.hasPrefix(folder),
                  path.dropFirst(folder.count).range(of: #"^blob[0-9]+$"#, options: .regularExpression) != nil
            else { throw archiveError }
            return path
        }

        func numericBlob(_ link: String, _ count: Int, sheetPath: String) throws -> [Double] {
            let path = try blobPath(link, count: count, sheetPath: sheetPath)
            let bytes = try contents(at: path, expectedSize: count * MemoryLayout<UInt64>.stride)
            guard let values = decodeNumericBlob(bytes, count: count) else { throw archiveError }
            return values
        }

        func textBlob(_ link: String, _ count: Int, sheetPath: String) throws -> [String] {
            let data = try contents(at: blobPath(link, count: count, sheetPath: sheetPath))
            let encoding: String.Encoding
            switch Array(data.prefix(2)) {
            case [0xff, 0xfe]: encoding = .utf16LittleEndian
            case [0xfe, 0xff]: encoding = .utf16BigEndian
            default: throw archiveError
            }
            guard data.count.isMultiple(of: 2), data.count / 2 > count,
                  let text = String(data: data.dropFirst(2), encoding: encoding) else { throw archiveError }
            if count == 0 {
                guard text.isEmpty else { throw archiveError }
                return []
            }
            let records = text.split(separator: "\u{0}", maxSplits: count, omittingEmptySubsequences: false)
            guard records.count == count + 1, records.last?.isEmpty == true else { throw archiveError }
            return records.dropLast().map(String.init)
        }

        let stem = isProject ? "project" : "sheet"
        let metadataPaths = ["\(stem)_metadata.json", "\(stem)_metadata_20.json"].filter { entries[$0] != nil }
        guard let metadataPath = metadataPaths.first, metadataPaths.count == 1 else { throw archiveError }
        let metadata = try contents(at: metadataPath)
        let meta: Metadata
        do { meta = try JSONDecoder().decode(Metadata.self, from: metadata) }
        catch { throw SigmaError.invalid("Неподдерживаемая структура Minitab: \(metadataPath).") }
        let definitions = isProject ? meta.Worksheets?.Items : meta.Worksheet.map { [$0] }
        guard let definitions, !definitions.isEmpty else { throw SigmaError.invalid("В файле нет листов.") }
        var nextArchiveSheet = max(0, meta.NextSheet ?? 0)
        var worksheetList: [Worksheet] = []
        var runs: [AnalysisRun] = []
        var reportOutputIDs: [UUID: [String]] = [:]
        var reportObjects: [UUID: [MinitabProjectOutput.ReportObject]] = [:]
        var modelBudget = 128
        var unhandled: [String] = []
        var formulaModes = Set<Bool>()
        var budget = maxCells
        for (index, link) in definitions.enumerated() {
            let path = try archiveKey(link.Uri + ".json")
            guard path.range(of: #"^sheets/[0-9]+/sheet\.json$"#, options: .regularExpression) != nil,
                  !used.contains(path) else { throw archiveError }
            let sheetPath = String(path.dropLast(".json".count))
            func readNumbers(_ link: String, _ count: Int) throws -> [Double] {
                try numericBlob(link, count, sheetPath: sheetPath)
            }
            func readText(_ link: String, _ count: Int) throws -> [String] {
                try textBlob(link, count, sheetPath: sheetPath)
            }
            let sheetData = try contents(at: path)
            let sheet: Sheet
            do { sheet = try JSONDecoder().decode(Sheet.self, from: sheetData) }
            catch { throw SigmaError.invalid("Неподдерживаемая структура Minitab: \(path).") }
            let rowCount = sheet.MaxRows_DEP
            let rawColumns = sheet.Data.Columns
            guard rowCount >= 0, rawColumns.count <= 2_048,
                  rowCount <= budget / max(1, rawColumns.count) else {
                throw SigmaError.invalid("Лист превышает лимит размера.")
            }
            budget -= rowCount * max(1, rawColumns.count)
            let nativeIDs = rawColumns.compactMap { $0.VarId?.number(for: 3, limit: 2_048) }
            let ids = nativeIDs.count == rawColumns.count && Set(nativeIDs).count == nativeIDs.count
                ? nativeIDs : Array(1..<(rawColumns.count + 1))
            let columns = try zip(rawColumns, ids).map {
                var column = try convert($0.WorksheetVarBody, id: "C\($1)", rowCount: rowCount,
                                         numericBlob: readNumbers, textBlob: readText)
                if let layout = $0.WorksheetVarBody.GeneralVarFmt, layout != Column.MinitabColumnLayout() {
                    column.importedColumnLayout = layout
                }
                return column
            }
            var worksheet = Worksheet(id: index, name: link.Name, rowCount: rowCount, columns: columns)
            if let definitions = sheet.Data.CraftSigmaTabReliabilityDefinitions {
                try ReliabilityDataDefinition.validateArchive(definitions)
                worksheet.storedReliabilityDefinitions = definitions
            }
            if sheet.Data.ConditionalFormatManager?.Formats?.isEmpty == false {
                guard let document = try JSONSerialization.jsonObject(with: sheetData) as? [String: Any],
                      let payload = document["Data"] as? [String: Any],
                      let manager = payload["ConditionalFormatManager"] as? [String: Any],
                      let formats = manager["Formats"] as? [[String: Any]] else { throw archiveError }
                let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
                for format in formats {
                    guard let key = format["Key"] as? Int, let position = positions[key],
                          let value = format["Value"] as? [String: Any], value["ColumnId"] as? Int == key,
                          worksheet.columns[position].minitabConditionalFormat == nil else { throw archiveError }
                    worksheet.columns[position].minitabConditionalFormat = try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
                }
            }
            let listed = Worksheet.Description(link.Creator, link.Date, link.Comments)
            let bodyDescription = Worksheet.Description(sheet.Creator, sheet.Date, sheet.Comment)
            if listed != Worksheet.Description() { worksheet.listingDescription = listed }
            if bodyDescription != Worksheet.Description() { worksheet.documentDescription = bodyDescription }
            if isProject {
                guard let number = Int(path.split(separator: "/")[1]), number < Int.max else { throw archiveError }
                nextArchiveSheet = max(nextArchiveSheet, number + 1)
            }
            let nativeColumnIDs = zip(columns, rawColumns).compactMap { column, record in
                record.Id.map { (column.id, $0) }
            }
            worksheet.minitabIdentity = .init(uri: isProject ? "/" + String(path.dropLast(".json".count)) : nil,
                                              id: link.Id ?? sheet.Data.WorksheetId_DEP,
                                              columns: Dictionary(uniqueKeysWithValues: nativeColumnIDs),
                                              columnOrder: columns.map(\.id), createdDate: sheet.CreatedDate)
            for entry in sheet.Data.Matrices ?? [] {
                guard let record = entry.variable else {
                    worksheet.unimportedMatrixCount = (worksheet.unimportedMatrixCount ?? 0) + 1
                    continue
                }
                let raw = record.WorksheetVarBody
                let storage = raw.VarData.VarDataBody
                guard let id = record.VarId?.number(for: 4, limit: Int.max), worksheet.matrices?[id] == nil,
                      raw.Format.Key == 1, raw.VarData.Data == 1, storage.HasNumericData, !storage.HasTextData,
                      storage.CellCt > 0, storage.CellCt <= budget, storage.ColCt > 0,
                      storage.CellCt % storage.ColCt == 0, let payload = storage.NumericData else {
                    worksheet.unimportedMatrixCount = (worksheet.unimportedMatrixCount ?? 0) + 1
                    continue
                }
                let numbers: [Double]
                switch payload {
                case .inline(let values): numbers = values
                case .blob(let link): numbers = try readNumbers(link, storage.CellCt)
                }
                guard numbers.count == storage.CellCt, numbers.allSatisfy(\.isFinite) else { throw archiveError }
                let rows = numbers.count / storage.ColCt
                budget -= numbers.count
                if worksheet.matrices == nil { worksheet.matrices = [:] }
                worksheet.matrices?[id] = stride(from: 0, to: numbers.count, by: rows).map { start in
                    numbers[start..<(start + rows)].map { $0 == minitabMissingNumber ? nil : $0 }
                }
                if worksheet.matrixIdentities == nil { worksheet.matrixIdentities = [:] }
                worksheet.matrixIdentities?[id] = .init(name: raw.Name, uuid: record.Id)
            }
            if let count = worksheet.unimportedMatrixCount {
                unhandled.append("\(link.Name): матрицы без импорта (\(count))")
            }
            worksheet.factorialLayout = sheet.Data.DOE?.layout(for: columns)
            worksheet.variabilityInputs = sheet.Data.DOE?.variability?.bindings(for: columns)
            worksheet.responseSurfacePlan = sheet.Data.DOE?.responseSurface(for: columns)
            worksheet.mixturePlan = sheet.Data.DOE?.mixture(for: columns)
            worksheet.taguchiPlan = sheet.Data.DOE?.taguchi?.layout(for: columns)
            let stock = sheet.Data.DOE?.hasStockAnalysis == true ? worksheet.factorialLayout : nil
            let taguchi = sheet.Data.DOE?.hasTaguchiAnalysis == true ? worksheet.taguchiPlan : nil
            if stock != nil || taguchi != nil,
               let document = try JSONSerialization.jsonObject(with: sheetData) as? [String: Any],
               let payload = document["Data"] as? [String: Any], let doe = payload["DOE"] as? [String: Any] {
                if let stock {
                    worksheet.minitabIdentity?.stockDesign = .init(
                        document: try JSONSerialization.data(withJSONObject: doe, options: .sortedKeys),
                        columnNames: columns.map(\.name), rowCount: rowCount, layout: stock)
                }
                if let taguchi, let settings = doe["OAAnalysis"] as? [String: Any],
                   settings["HasAnalysis"] as? Bool == false, settings["NumberOfAnalysis"] as? Int == 0 {
                    worksheet.minitabIdentity?.taguchiSettings = .init(
                        document: try JSONSerialization.data(withJSONObject: settings, options: .sortedKeys),
                        columnNames: columns.map(\.name), rowCount: rowCount, layout: taguchi,
                        compatibleRevision: worksheet.dataRevision)
                }
            }
            let sheetURI = String(path.dropLast(".json".count))
            var references = Dictionary(uniqueKeysWithValues: columns.enumerated().map {
                ("/\(sheetURI)/Data/Columns/\($0.offset)", $0.element.id)
            })
            let constants = sheet.Data.Constants ?? []
            let constantIDs = constants.compactMap { $0.variable?.VarId?.number(for: 2, limit: 1_000) }
            let uniqueIDs = Dictionary(grouping: constantIDs, by: { $0 }).filter { $0.value.count == 1 }.keys
            let constantUUIDs = constants.compactMap { $0.variable?.Id }.compactMap(UUID.init(uuidString:))
            let uniqueUUIDs = Set(Dictionary(grouping: constantUUIDs, by: { $0 }).filter { $0.value.count == 1 }.keys)
            var identities: [Int: String] = [:]
            var stored: [Int: Worksheet.StoredConstant] = [:]
            for (offset, record) in constants.enumerated() {
                guard let variable = record.variable, let number = variable.VarId?.number(for: 2, limit: 1_000),
                      uniqueIDs.contains(number), let constant = try? convertConstant(variable.WorksheetVarBody, id: number,
                                                                                       numericBlob: readNumbers, textBlob: readText) else { continue }
                if let id = variable.Id, let uuid = UUID(uuidString: id), uniqueUUIDs.contains(uuid) {
                    identities[number] = id
                }
                stored[number] = constant
                references["/\(sheetURI)/Data/Constants/\(offset)"] = "K\(number)"
            }
            worksheet.constants = stored.isEmpty ? nil : stored
            worksheet.minitabIdentity?.constantUUIDs = identities.isEmpty ? nil : identities
            if stored.count != constants.count {
                worksheet.unimportedConstantCount = constants.count - stored.count
                unhandled.append("\(link.Name): константы без импорта (\(constants.count - stored.count))")
            }
            var modelObjects: [MinitabStoredModel.Entry] = []
            if let manager = sheet.Data.FormulaManager {
                if let automatic = manager.UpdateAutomatically { formulaModes.insert(automatic) }
                let imported = manager.importFormulas(into: &worksheet, references: references)
                unhandled += imported.warnings.map { "\(link.Name): \($0)" }
                modelObjects = imported.models
            }
            let binary = sheet.Data.BinaryLogisticModel?.entries ?? []
            let poisson = sheet.Data.PoissonRegressionModel?.entries ?? []
            let surfaces = sheet.Data.ResponseSurfaceModel?.entries ?? []
            let regressions = sheet.Data.RegressionModel?.entries ?? []
            let generalLinear = sheet.Data.GeneralLinearModel?.entries ?? []
            let factorials = sheet.Data.FactorialModel?.entries ?? []
            let screenings = sheet.Data.DefinitiveScreeningModel?.entries ?? []
            let families = [(binary, 7), (poisson, 9), (surfaces, 2), (regressions, 5), (generalLinear, 8), (factorials, 1), (screenings, 11), (sheet.Data.StabilityStudyModel?.entries ?? [], 10)]
            let savedModelCount = families.reduce(0) { $0 + $1.0.count }
            var importedModelCount = 0
            if restoreModels, ids == nativeIDs, Set(nativeIDs).count == nativeIDs.count, modelBudget > 0 {
                var declarations: [(MinitabStoredModel.Entry, Int)] = []
                for (entries, family) in families {
                    declarations += entries.prefix(modelBudget).map { ($0, family) }
                    modelBudget -= min(modelBudget, entries.count)
                }
                let archive = declarations.isEmpty ? nil : try? JSONSerialization.jsonObject(with: sheetData)
                let imported = MinitabStoredModel.restore(declarations, objects: modelObjects, sheetURI: sheetURI,
                                                          worksheet: worksheet, archive: archive)
                runs += imported
                importedModelCount = imported.count
            }
            let missingModels = savedModelCount - importedModelCount
                + (sheet.Data.REMLModel?.count ?? 0)
            if missingModels > 0 {
                // read(_:) requests worksheet data only. openProject(_:) attempts to restore saved models.
                worksheet.unimportedModelCount = restoreModels ? missingModels : 0
                unhandled.append("\(link.Name): сохранённые модели без импорта (\(missingModels))")
            }
            worksheetList.append(worksheet)
            if sheet.Data.HasDOE == true, worksheet.factorialLayout == nil, worksheet.responseSurfacePlan == nil,
               worksheet.mixturePlan == nil, worksheet.taguchiPlan == nil { unhandled.append("\(link.Name): план эксперимента (DOE)") }
        }
        let commands = meta.Commands?.Items ?? []
        let saved = commands.count
        let history = meta.History?.count ?? 0
        var incomplete = saved
        var mpxExportLosses: [String] = []
        // Keep command decoding and the bulk copy of AnalysisRun values in separate frames.
        func readCommandRuns() throws -> [[AnalysisRun]] {
            let commandMembers = Dictionary(grouping: entries.keys.filter { $0.hasPrefix("commands/") }) {
                $0.split(separator: "/", maxSplits: 2).prefix(2).joined(separator: "/")
            }
            var tableBudget = maxCells
            let treeBudget = BoostingTreeArchive.Budget()
            let columnReferences = worksheetList.map { sheet in
                Dictionary(grouping: sheet.minitabIdentity?.columns ?? [:], by: { $0.value.lowercased() })
            }
            var nativeResponses: [Int: Set<String>] = [:]
            for run in runs {
                if let sheet = run.worksheetID, let id = run.predictionFit?.responseIdentity.id {
                    nativeResponses[sheet, default: []].insert(id)
                }
            }
            var runIDs = Set(runs.map(\.id))
            let metadataObject = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any]
            let nativeCommands = (metadataObject?["Commands"] as? [String: Any])?["Items"] as? [Any]
            incomplete = 0
            var commandRuns: [[AnalysisRun]] = []
            for (index, command) in commands.enumerated() {
                guard let uri = command.Uri, let path = try? archiveKey(uri),
                      path.range(of: #"^commands/[0-9]+/command$"#, options: .regularExpression) != nil,
                      let groups = command.OutputGroups, !groups.isEmpty else {
                    if let groups = command.OutputGroups, !groups.isEmpty {
                        mpxExportLosses += groups.map { $0.Title ?? $0.Uri ?? "Результат Minitab" }
                    }
                    incomplete += 1
                    continue
                }
                // Only an output group declared by its own command belongs to this report.
                let base = String(path.dropLast("/command".count))
                let prefix = base + "/groups/"
                let id = definitions.firstIndex { $0.Id != nil && $0.Id == command.InputWorksheet }
                let source = id.map { worksheetList[$0] }
                let dependencies = command.DependentColumns ?? []
                let lines = command.CommandLines?.compactMap(\.Original) ?? []
                let sourceColumns = dependencies.compactMap { identifier -> String? in
                    guard let id, let matches = columnReferences[id][identifier.lowercased()],
                          matches.count == 1 else { return nil }
                    return matches[0].key
                }
                let content = try? decode(MinitabProjectOutput.CommandDocument.self, at: path + ".json")
                var complete = content?.Cmnds.isEmpty == true
                var output: [AnalysisRun] = []
                var checkedLinks = true
                var recode = false
                var graphBlobs: [String: Data] = [:]
                var unpreservedGroups: [String] = []
                let remainingTreeBytes = treeBudget.remaining
                for group in groups {
                    guard let uri = group.Uri, let member = try? archiveKey(uri + ".json"), member.hasPrefix(prefix),
                          member.dropFirst(prefix.count).range(of: #"^[0-9]+/group\.json$"#, options: .regularExpression) != nil,
                          !used.contains(member), let bytes = try? contents(at: member),
                          let content = try? MinitabProjectOutput.decode(bytes, treeBudget: treeBudget) else {
                        complete = false
                        checkedLinks = false
                        unpreservedGroups.append(group.Title ?? group.Uri ?? "Результат Minitab")
                        continue
                    }
                    if content.damagedSnapshot { checkedLinks = false }
                    let hasReports = meta.Reports?.Items.isEmpty == false
                    var nativeGage: GageRunChart.Result?
                    let selection = content.results(budget: &tableBudget, collectReportObjects: hasReports) { uri in
                        let graph = MinitabProjectOutput.linkedGraph(uri, in: base, source: source,
                            individualPlotRows: content.individualPlotRows?.result ?? [:],
                            readBlob: { link, count in
                                guard let path = MinitabGraphCommand.blobPath(link, count: count),
                                      let data = try? contents(at: path, expectedSize: count * MemoryLayout<UInt64>.stride),
                                      let values = decodeNumericBlob(data, count: count) else { return nil }
                                graphBlobs[path] = data
                                return values
                            }) { key in
                                let data = try? contents(at: key)
                                if let data {
                                    nativeGage = content.nativeGage(data, key: key, command: command, source: source,
                                                                    columns: sourceColumns, lines: lines)
                                }
                                return data
                            }
                        if graph == nil { checkedLinks = false }
                        return graph
                    }
                    if selection.complete, hasReports, let identifier = command.Id.flatMap(UUID.init(uuidString:)) {
                        reportOutputIDs[identifier, default: []] += content.reportOutputIDs
                        reportObjects[identifier, default: []] += selection.reportObjects
                    }
                    if !selection.tables.isEmpty || !selection.graphs.isEmpty || !selection.text.isEmpty || content.hasSnapshot {
                        let line = content.fittedLine?.result
                        let agreement = content.attributeAgreement?.result
                        let gage = content.gageLinearity?.result
                        let gageRR = content.gageRR?.result
                        let typeOne = content.typeOneGage?.result
                        let emp = content.emp?.result
                        let adf = content.adf?.result
                        let boxCox = content.boxCoxTimeSeries?.result
                        let attributeCapability = content.attributeCapability?.result
                        let nonparametricCapability = content.nonparametricCapability?.result
                        let nonnormalCapability = content.nonnormalCapability?.result
                        let johnson = content.johnson?.result
                        let distributionIdentification = content.distributionIdentification?.result
                        let automatedCapability = content.automatedCapability?.result
                        let attributeGage = content.attributeGage?.result
                        let expandedGage = content.expandedGage?.result
                        let tolerance = content.toleranceIntervals?.result
                        let attributes = content.acceptanceSampling?.result
                        let variables = content.variableAcceptanceSampling?.result
                        let decision = content.acceptanceDecision?.result
                        let gageRun = content.gageRunChart?.result
                            ?? (selection.complete && selection.graphs.count == 1 ? nativeGage : nil)
                        let series = content.timeSeriesMetadata
                        let seriesSource = series.flatMap { series -> String? in
                            guard let source else { return nil }
                            let matches = source.columns.filter { column in
                                guard column.kind == .numeric else { return false }
                                if dependencies.isEmpty { return column.name == series.variable }
                                return sourceColumns.count == dependencies.count && column.id == sourceColumns.first
                            }
                            guard matches.count == 1, let column = matches.first, column.dataRowCount == series.actual.count,
                                  column.values.prefix(series.actual.count).lazy.map(\.number).elementsEqual(series.actual) else { return nil }
                            return column.id
                        }
                        let summary = content.graphSummary?.result
                        let timeSeries = summary?.series ?? content.stratifiedTimeSeries?.result
                        let capability = content.normalCapability?.result
                        let mood = content.moodMedian?.result
                        let oneSample = content.oneSample?.result
                        let rankTest = content.rankTest?.result
                        let friedman = content.friedman?.result
                        // Worksheet records take precedence over older report snapshots.
                        let supplemental = content.generalizedModel.flatMap { snapshot -> StoredGeneralizedModel? in
                            guard let source else { return nil }
                            let response = snapshot.result.report.fit.responseIdentity
                            let id = MinitabModelWriting.responseID(response, in: source)
                            if let id, nativeResponses[source.id]?.contains(id) == true { return nil }
                            return snapshot.result.report
                        }
                        let batch = source == nil ? nil : content.batchPrediction?.result
                        let mixedForecast = content.mixedPrediction?.result
                        let kMeans = content.kMeans?.result
                        let correlations = content.correlations?.result
                        let factorial = content.factorialAnalysis?.result
                        let grid = content.surfaceGrid?.result
                        let surface = content.surfaceAnalysis?.result
                        let binaryFactorial = content.binaryFactorial?.result
                        let binaryDesign = content.binaryDesign?.result ?? binaryFactorial?.report
                        let anova = content.oneWayANOVA?.result
                        let optimization = content.responseOptimization?.result
                        let mixedModel = content.mixedEffectsModel?.result
                        let multivariate = content.multivariate?.result
                        let multi = multivariate?.report
                        let reliability = content.reliability?.result
                        let automatic = content.automaticRegression?.result
                        let classification = content.automaticClassification?.result
                        let linear: LinearRegressionResult?
                        if case .linear(let fit)? = automatic?.payload { linear = fit } else { linear = surface?.report.fit }
                        let plotResult = TTestPlots.restore(tables: selection.tables)
                        let tTest = group.Title.flatMap {
                            TTestReport.restore(title: $0, tables: selection.tables, lines: lines,
                                                source: source, sourceColumns: sourceColumns, plots: plotResult)
                        }
                        let singleTitle: String? = [OneProportion.title, OneVariance.title, TwoVariances.title, OneSampleZ.title].first {
                            group.Title == $0 || group.Title == $0 + " · прежняя версия листа"
                        }
                        let single = singleTitle == OneProportion.title ? OneProportion.savedDetails(in: selection.tables)
                            : singleTitle == OneVariance.title ? OneVariance.savedDetails(in: selection.tables)
                            : singleTitle == OneSampleZ.title ? OneSampleZ.savedDetails(in: selection.tables)
                            : singleTitle == TwoVariances.title ? TwoVariances.savedDetails(in: selection.tables) : nil
                        let singleWasHistorical = single != nil && group.Title == singleTitle.map { $0 + " · прежняя версия листа" }
                        let proportions = TwoProportions.savedDetails(in: selection.tables)
                        let proportionsWereHistorical = proportions != nil && group.Title == TwoProportions.title + " · прежняя версия листа"
                        let historical = command.ExtraInformation?.historical == "true"
                            || content.fittedLine?.historical == true || content.attributeAgreement?.historical == true
                            || content.gageLinearity?.historical == true || content.gageRunChart?.historical == true
                            || content.gageRR?.historical == true || content.typeOneGage?.historical == true
                            || content.adf?.historical == true || content.boxCoxTimeSeries?.historical == true
                            || content.attributeCapability?.historical == true
                            || content.nonparametricCapability?.historical == true
                            || content.nonnormalCapability?.historical == true
                            || content.johnson?.historical == true
                            || content.distributionIdentification?.historical == true
                            || content.automatedCapability?.historical == true
                            || content.attributeGage?.historical == true
                            || content.expandedGage?.historical == true
                            || content.toleranceIntervals?.historical == true
                            || content.emp?.historical == true || content.acceptanceSampling?.historical == true
                            || content.variableAcceptanceSampling?.historical == true || content.acceptanceDecision?.historical == true
                            || series?.historical == true
                            || content.marsRegression?.historical == true || content.nativeMARSAlternative?.historical == true
                            || content.automaticRegression?.historical == true || content.automaticClassification?.historical == true
                            || ((content.marsRegression != nil || content.nativeMARSAlternative != nil)
                                && (source == nil || sourceColumns.count != dependencies.count))
                            || (series != nil && seriesSource == nil)
                            || content.stratifiedTimeSeries?.historical == true || content.graphSummary?.historical == true
                            || content.normalCapability?.historical == true || content.moodMedian?.historical == true
                            || content.oneSample?.historical == true || content.kMeans?.historical == true || content.correlations?.historical == true
                            || content.generalizedModel?.historical == true
                            || content.batchPrediction?.historical == true || content.mixedPrediction?.historical == true
                            || content.rankTest?.historical == true || content.friedman?.historical == true
                            || content.factorialAnalysis?.historical == true || content.oneWayANOVA?.historical == true
                            || content.binaryDesign?.historical == true || content.binaryFactorial?.historical == true
                            || content.surfaceAnalysis?.historical == true || content.surfaceGrid?.historical == true
                            || content.responseOptimization?.historical == true || content.mixedEffectsModel?.historical == true
                            || content.predictiveModelDiagram?.historical == true || content.predictiveOptimization?.historical == true
                            || content.multivariate?.historical == true
                            || content.reliability?.historical == true || content.cartClassification?.historical == true
                            || content.treeNetRegression?.historical == true || content.treeNetClassification?.historical == true
                            || content.randomForestRegression?.historical == true
                            || content.randomForestClassification?.historical == true
                            || content.treeNetGraphs?.historical == true
                            || tTest?.historical == true || singleWasHistorical || proportionsWereHistorical
                        let gageTitle: String? = gage != nil ? GageLinearity.title : gageRun.map { _ in GageRunChart.title }
                        let suffix = " · прежняя версия листа"
                        let assistantCapability = capability.flatMap { result -> NormalCapability.Result? in
                            guard let name = AssistantCapability.savedContinuousTitle(result, tables: selection.tables),
                                  group.Title == name || (historical && group.Title == name + suffix) else { return nil }
                            return result
                        }
                        let capabilityTitle = assistantCapability == nil ? capability.map { $0.options.windowTitle ?? $0.analysisTitle } : group.Title
                        let archivedTitle: String? = line.map { $0.options.windowTitle ?? FittedLine.title }
                            ?? agreement.map { _ in AttributeAgreement.title } ?? gageTitle
                            ?? timeSeries.map { $0.options.windowTitle ?? $0.options.title }
                            ?? capabilityTitle
                        let marsTitle = content.marsRegression?.result.title
                        let sourceTitle = marsTitle ?? series?.title ?? archivedTitle ?? factorial?.title ?? binaryDesign?.title
                            ?? tTest?.kind.rawValue ?? group.Title ?? "Результаты Minitab"
                        let rawTitle = single == nil ? (proportionsWereHistorical ? TwoProportions.title : sourceTitle) : (singleTitle ?? sourceTitle)
                        let title = source != nil && command.ExtraInformation?.historical == "true"
                            && rawTitle == group.Title && rawTitle.hasSuffix(suffix)
                            ? String(rawTitle.dropLast(suffix.count)) : rawTitle
                        let probabilityLabels = GroupedProbabilityPlot.savedLabels(in: selection.tables, lines: lines,
                            source: source, sourceColumns: sourceColumns.count == dependencies.count ? sourceColumns : [])
                        let probabilityInputs = probabilityLabels?.inputs ?? NormalityTest.savedInput(in: selection.tables).map { [$0] }
                        let hasFactorialPlots = selection.tables.contains { $0.section == OverlaidContour.limitsSection || FactorialEffectsPlot.isPlotTable($0) || $0.section == RawEffectsPlot.panelSection || FactorialCubePlot.isPlotTable($0) || AnalysisOfMeans.isPlotTable($0) || $0.title == BalancedANOVA.tableTitle || $0.title?.hasPrefix("Критерии MANOVA для ") == true }
                        let hasTableInputs = mood != nil || anova != nil || title == CrossTabulation.title
                            || [OneSampleEquivalence.title, TwoSampleEquivalence.title, TwoSampleEquivalence.pairedTitle, CrossoverEquivalence.title].contains(title)
                            || [OrthogonalRegression.title, NonlinearRegression.title, PartialLeastSquares.title, NominalLogistic.title, OrdinalLogistic.title].contains(title) || hasFactorialPlots
                        let tableInputs = hasTableInputs ? sourceColumns.compactMap { id in
                            source?.columns.first { $0.id == id }?.name
                        } : []
                        let gageInputs = gage?.inputs ?? gageRun?.inputs
                        let snapshotInputs: [String]? = line.map { [$0.response, $0.predictor] } ?? agreement?.inputs ?? gageInputs
                            ?? timeSeries?.series.map(\.name) ?? capability?.inputs ?? factorial?.inputs
                        let lagSettings = title == SeriesTransforms.lagTitle ? SeriesTransforms.savedLagSettings(in: selection.tables) : nil
                        let tableParameters = proportions?.parameters ?? single?.parameters ?? lagSettings?.parameters
                        let parameters = line?.reportParameters ?? anova?.reportParameters ?? tableParameters
                            ?? tTest?.parameters ?? probabilityLabels?.parameters ?? series?.parameters
                        let controlCharts = ControlChartTables.restore(tables: selection.tables, lines: lines)
                        var reportParameters = parameters ?? (mood == nil ? [] : MoodMedianTest.hypotheses)
                        if controlCharts?.contains(where: { $0.kind.attributeCommand != nil || [.individuals, .movingRange, .mean, .range, .standardDeviation].contains($0.kind) }) == true {
                            reportParameters += ControlCharts.controlChartNotes(lines: lines)
                        }
                        let chartSummary = ControlChartTables.summary(in: selection.tables, charts: controlCharts, lines: lines)
                        let chartMetrics: [AnalysisMetric]
                        if let assistantCapability {
                            chartMetrics = AssistantCapability.continuousMetrics(assistantCapability)
                        } else if let chartSummary {
                            chartMetrics = chartSummary.metrics
                        } else if controlCharts?.contains(where: { $0.kind.isLaney }) == true,
                           let sigmaZ = selection.tables.lazy.compactMap(ControlChartTables.laneySigma(in:)).first {
                            chartMetrics = [.init(ControlChartTables.laneySigmaTitle, sigmaZ)]
                        } else {
                            chartMetrics = []
                        }
                        let optimizerInputs = optimization?.targets.map(\.response)
                        let mixedInputs = mixedModel.map { [$0.response] + $0.variables.map(\.name) }
                        let statisticalInputs = proportions?.inputs ?? single?.inputs ?? lagSettings?.inputs
                        var inputs = (snapshotInputs ?? optimizerInputs) ?? statisticalInputs ?? tTest?.inputs ?? probabilityInputs ?? tableInputs
                        if assistantCapability != nil, !sourceColumns.isEmpty, sourceColumns.count == dependencies.count {
                            inputs = sourceColumns
                        }
                        if let series { inputs = [series.variable] }
                        if let mars = content.marsRegression?.result { inputs = [mars.response] + mars.inputs }
                        if let native = content.nativeMARSAlternative?.result.model {
                            inputs = [native.response] + native.inputs.map(\.name)
                        }
                        if let grid {
                            inputs = grid.inputs
                            reportParameters = grid.parameters
                        } else if let surface {
                            inputs = surface.inputs
                            reportParameters = surface.parameters
                        } else if let binaryFactorial {
                            inputs = binaryFactorial.inputs
                            reportParameters = binaryFactorial.parameters
                        } else if let binaryDesign {
                            inputs = [binaryDesign.fit.model.response, binaryDesign.trialsColumn] + binaryDesign.factors.map(\.name)
                        }
                        if let mixedInputs { inputs = mixedInputs }
                        if let reliability { inputs = reliability.inputs }
                        if let multivariate {
                            inputs = multivariate.inputs
                            reportParameters = multivariate.parameters
                        }
                        if let kMeans { inputs = kMeans.partition.variables }
                        if let gageRR { inputs = gageRR.study.inputs }
                        if let measurementInputs = typeOne?.inputs ?? emp?.inputs {
                            inputs = measurementInputs
                            reportParameters = typeOne?.parameters ?? emp?.parameters ?? []
                        }
                        if let seriesInputs = adf?.inputs ?? boxCox?.inputs {
                            inputs = seriesInputs
                            reportParameters = adf?.parameters ?? boxCox?.parameters ?? []
                        }
                        if let capabilityInputs = attributeCapability?.inputs ?? nonparametricCapability?.inputs ?? nonnormalCapability?.inputs {
                            inputs = capabilityInputs
                            reportParameters = attributeCapability?.parameters ?? nonparametricCapability?.parameters ?? nonnormalCapability?.parameters ?? []
                        }
                        if let fitInputs = johnson?.inputs ?? distributionIdentification?.inputs ?? automatedCapability?.inputs {
                            inputs = fitInputs
                            reportParameters = johnson?.parameters ?? distributionIdentification?.parameters ?? automatedCapability?.parameters ?? []
                        }
                        if let gageInputs = attributeGage?.inputs ?? expandedGage?.inputs {
                            inputs = gageInputs
                            reportParameters = attributeGage?.parameters ?? expandedGage?.parameters ?? []
                        }
                        if let tolerance {
                            inputs = tolerance.inputs
                            reportParameters = tolerance.parameters
                        }
                        if let lotInputs = attributes?.inputs ?? variables?.inputs ?? decision?.inputs {
                            inputs = lotInputs
                            reportParameters = attributes?.parameters ?? variables?.parameters ?? decision?.parameters ?? []
                        }
                        if let correlations { inputs = correlations.series }
                        if let testInputs = oneSample?.inputs ?? rankTest?.inputs ?? friedman?.inputs {
                            inputs = testInputs
                            reportParameters = oneSample?.parameters ?? rankTest?.parameters ?? friedman?.parameters ?? []
                        }
                        if inputs.isEmpty, let source, sourceColumns.count == dependencies.count,
                           (EmpiricalCDF(tables: selection.tables) != nil || !EmpiricalCDF.panels(in: selection.tables).isEmpty),
                           let restored = SessionCommands.archivedECDFInputs(lines, sheet: source, sourceColumns: sourceColumns) {
                            inputs = restored
                        }
                        if inputs.isEmpty, let charts = controlCharts, !charts.isEmpty,
                           charts.allSatisfy({ [.individuals, .movingRange, .g, .t].contains($0.kind) }),
                           sourceColumns.count == dependencies.count, let response = sourceColumns.first,
                           let column = source?.columns.first(where: { $0.id == response }) {
                            inputs = [column.name]
                        }
                        let revision = historical ? UUID() : source?.dataRevision
                        var prediction = batch?.report
                        if let source {
                            // MPX assigns fresh worksheet identities. Never store into the sender's sheet number.
                            prediction?.worksheetID = source.id
                            prediction?.worksheetRevision = revision
                        }
                        if let saved = content.generalizedModel?.result {
                            inputs = saved.inputs
                            reportParameters = saved.parameters
                        }
                        if let context = batch?.inputs ?? mixedForecast?.inputs {
                            inputs = context
                            reportParameters = batch?.parameters ?? mixedForecast?.parameters ?? []
                        }
                        if let summary {
                            inputs = summary.inputs
                            reportParameters = summary.parameters
                        }
                        var run = AnalysisRun(title: title, worksheet: source?.name ?? name, worksheetID: source?.id,
                                              worksheetRevision: revision,
                                              inputs: inputs,
                                              parameters: content.marsRegression?.result.reportParameters
                                                ?? content.nativeMARSAlternative?.result.parameters ?? content.predictiveModelDiagram?.result ?? reportParameters,
                                              metrics: content.marsRegression?.result.reportMetrics ?? content.nativeMARSAlternative?.result.metrics
                                                  ?? series?.metrics ?? line?.reportMetrics ?? anova?.reportMetrics ?? tTest?.metrics
                                                  ?? gageRR?.metrics ?? summary?.metrics ?? chartMetrics,
                                              histogram: summary?.bins ?? [],
                                              regression: linear, oneWayANOVA: anova, mixedPrediction: mixedForecast?.report,
                                              rankTest: rankTest?.report,
                                              friedman: friedman?.report, moodMedian: mood,
                                              oneSampleNonparametric: oneSample?.report,
                                              storedGeneralizedModel: historical ? nil : supplemental,
                                              generalizedPrediction: prediction,
                                              principalComponents: multi?.principalComponents,
                                              principalComponentsPlot: multi?.principalComponentsPlot,
                                              factorAnalysis: multi?.factorAnalysis, factorPlot: multi?.factorPlot,
                                              factorDetail: multi?.factorDetail, factorSorted: multi?.factorSorted,
                                              factorCutoff: multi?.factorCutoff, clustering: multi?.clustering,
                                              kMeans: kMeans, discriminant: multi?.discriminant,
                                              itemAnalysis: multi?.itemAnalysis,
                                              correspondence: multi?.correspondence,
                                              multipleCorrespondence: multi?.multipleCorrespondence,
                                              seriesCorrelations: correlations,
                                              movingAverage: content.movingAverage?.result,
                                              timeSeriesPlot: timeSeries, trendAnalysis: content.trendAnalysis?.result,
                                              singleExponential: content.singleExponential?.result,
                                              doubleExponential: content.doubleExponential?.result,
                                              decomposition: content.seasonalDecomposition?.result, holtWinters: content.holtWinters?.result,
                                              arima: content.arima?.result.model, automaticARIMA: content.arima?.result.selection,
                                              adf: adf?.report, boxCoxTimeSeries: boxCox?.report,
                                              attributeCapability: attributeCapability?.report,
                                              nonparametricCapability: nonparametricCapability?.report,
                                              nonnormalCapability: nonnormalCapability?.report,
                                              normalCapability: capability,
                                              johnson: johnson?.report,
                                              distributionIdentification: distributionIdentification?.report,
                                              automatedCapability: automatedCapability?.report,
                                              gageRR: gageRR?.study, typeOneGage: typeOne?.report, gageLinearity: gage,
                                              gageRunChart: gageRun, attributeGage: attributeGage?.report,
                                              attributeAgreement: agreement, emp: emp?.report, expandedGage: expandedGage?.report,
                                              toleranceIntervals: tolerance?.report,
                                              acceptanceSampling: attributes?.report, variableAcceptanceSampling: variables?.report,
                                              acceptanceDecision: decision?.report,
                                              demonstrationTestPlan: reliability?.demonstration,
                                              estimationTestPlan: reliability?.estimation, acceleratedTestPlan: reliability?.accelerated,
                                              reliabilityDistributionID: reliability?.identification,
                                              reliabilityDistributionOverview: reliability?.overview,
                                              reliabilityLifeTest: reliability?.lifeTest, warrantyPrediction: reliability?.warranty,
                                              repairableGrowth: reliability?.repairable, parametricGrowth: reliability?.parametric,
                                              probit: reliability?.probit, lifeRegression: reliability?.life, coxRegression: reliability?.cox,
                                              factorialAnalysis: factorial, binaryFactorialAnalysis: binaryDesign)
                        run.surfacePlot = grid?.report
                        surface?.report.restoreDesign(in: &run)
                        if binaryDesign?.responseSurface == true { run.responseSurface = true }
                        run.fittedLine = line
                        run.fittedMARS = content.marsRegression?.result
                        if let alternative = content.nativeMARSAlternative?.result { run.nativeMARS = alternative.model }
                        run.responseOptimization = optimization
                        run.predictiveOptimization = content.predictiveOptimization?.result
                        run.storedMixedEffectsModel = mixedModel
                        run.cartArchive = content.cartClassification?.result
                        if case .cart(let model)? = automatic?.payload { run.storedCARTRegression = model }
                        run.storedTreeNetRegression = content.treeNetRegression?.result
                        run.storedTreeNetClassification = content.treeNetClassification?.result
                        run.storedRandomForestRegression = content.randomForestRegression?.result
                        run.storedRandomForestClassification = content.randomForestClassification?.result
                        if automatic?.isLinearAlternative == true { run.multipleRegressionObjectID = automatic?.objectID }
                        else { run.automaticRegressionObjectID = automatic?.objectID }
                        run.automaticRegressionTraining = automatic?.training
                        if let classification {
                            do { try run.restoreAutomaticClassification(classification) }
                            catch {
                                complete = false
                                unpreservedGroups.append(group.Title ?? uri)
                            }
                        }
                        if groups.count == 1, let identifier = command.Id.flatMap(UUID.init(uuidString:)),
                           !runIDs.contains(identifier) { run.id = identifier }
                        runIDs.insert(run.id)
                        if !sourceColumns.isEmpty, sourceColumns.count == dependencies.count {
                            run.minitabSourceColumns = sourceColumns
                        } else if let seriesSource {
                            run.minitabSourceColumns = [seriesSource]
                        }
                        let seriesMetricTable = (series?.metrics ?? summary?.metrics).map { metrics in
                            MinitabProjectTable(section: nil, title: nil, headers: ["Показатель", "Значение"],
                                                rows: metrics.map { [.text($0.name), .number($0.value)] })
                        }
                        var snapshotTables = (content.arima?.result.exportTables ?? []) + (oneSample?.tables ?? [])
                        if let rankTest { snapshotTables += rankTest.tables }
                        if let friedman { snapshotTables += friedman.tables }
                        if let saved = content.generalizedModel?.result, supplemental != nil, !historical { snapshotTables += saved.tables }
                        if let batch { snapshotTables += batch.tables }
                        if let mixedForecast { snapshotTables += mixedForecast.tables }
                        if let gageRR { snapshotTables += gageRR.study.exportTables }
                        if let typeOne { snapshotTables += typeOne.tables }
                        if let emp { snapshotTables += emp.tables }
                        if let tolerance { snapshotTables += tolerance.tables }
                        if let adf { snapshotTables += adf.tables }
                        if let boxCox { snapshotTables += boxCox.tables }
                        if let attributeCapability { snapshotTables += attributeCapability.tables }
                        if let nonparametricCapability { snapshotTables += nonparametricCapability.tables }
                        if let nonnormalCapability { snapshotTables += nonnormalCapability.tables }
                        if let johnson { snapshotTables += johnson.tables }
                        if let distributionIdentification { snapshotTables += distributionIdentification.tables }
                        if let automatedCapability { snapshotTables += automatedCapability.tables }
                        if let attributeGage { snapshotTables += attributeGage.tables }
                        if let expandedGage { snapshotTables += expandedGage.tables }
                        if let attributes { snapshotTables += attributes.tables }
                        if let variables { snapshotTables += variables.tables }
                        if let decision { snapshotTables += decision.tables }
                        if let reliability, reliability.hasGeneratedTables { snapshotTables += reliability.exportTables }
                        if let grid { snapshotTables += grid.tables }
                        if let surface { snapshotTables += surface.tables }
                        if let binaryFactorial { snapshotTables += binaryFactorial.tables }
                        if let multivariate { snapshotTables += multivariate.tables }
                        if let kMeans { snapshotTables += try kMeans.exportTables() }
                        if let correlations { snapshotTables += try correlations.exportTables() }
                        if let summary, summary.graphs?.contains(where: { $0.boxplots != nil }) != true {
                            try summary.appendTables(to: &snapshotTables)
                        }
                        let views = selection.tables.filter {
                            $0 != proportions?.settings && $0 != single?.settings && $0 != tTest?.settings && $0 != tTest?.metricTable && $0 != seriesMetricTable
                                && $0 != chartSummary?.table
                                && !snapshotTables.contains($0)
                        }
                        if !selection.tables.isEmpty, lagSettings == nil,
                           !views.isEmpty || (summary == nil && tTest == nil && series == nil && oneSample == nil && rankTest == nil
                                              && friedman == nil && gageRR == nil && kMeans == nil && correlations == nil
                                              && supplemental == nil && batch == nil && mixedForecast == nil && typeOne == nil && emp == nil && reliability?.hasGeneratedTables != true
                                              && adf == nil && boxCox == nil
                                              && attributeCapability == nil && nonparametricCapability == nil && nonnormalCapability == nil
                                              && johnson == nil && distributionIdentification == nil && automatedCapability == nil
                                              && attributeGage == nil && expandedGage == nil && multivariate == nil
                                              && binaryFactorial == nil && surface == nil && grid == nil
                                              && tolerance == nil && attributes == nil && variables == nil && decision == nil) {
                            run.minitabTables = views
                        }
                        let actions = content.assistantActions
                        if actions.contains(.printForm) { run.offersCollectionForm = true }
                        if actions.contains(.checklist) { run.offersExperimentChecklist = true }
                        if actions.contains(.fitScreening) { run.offersScreeningModel = true }
                        if !selection.text.isEmpty { run.minitabOutputText = selection.text }
                        if let graphs = content.nativeMARSAlternative?.result.graphs ?? content.treeNetGraphs?.result ?? summary?.graphs {
                            run.minitabGraphs = graphs
                        }
                        else if !selection.graphs.isEmpty { run.minitabGraphs = selection.graphs }
                        if let mars = run.fittedMARS {
                            let snapshots = mars.reportGraphs(sourceColumns: sourceColumns)
                            if !snapshots.isEmpty {
                                let titles = Set(snapshots.map(\.title))
                                run.minitabGraphs = snapshots + (run.minitabGraphs ?? []).filter { !titles.contains($0.title) }
                            }
                        }
                        if !lines.isEmpty { run.minitabCommandLines = lines }
                        run.pareto = ParetoAnalysis.restore(tables: selection.tables, lines: lines)
                        run.processRunChart = ProcessRunChart.restore(tables: selection.tables, lines: lines)
                        run.tTestPlots = plotResult
                        run.controlCharts = controlCharts
                        output.append(run)
                    }
                    if selection.recode && selection.complete { recode = true }
                    if !selection.complete || selection.tables.isEmpty && selection.text.isEmpty && !content.hasSnapshot { complete = false }
                    if !selection.complete || selection.tables.isEmpty && selection.graphs.isEmpty
                        && selection.text.isEmpty && !content.hasSnapshot {
                        unpreservedGroups.append(group.Title ?? uri)
                    }
                }
                let containsGraphs = output.contains { $0.minitabGraphs != nil }
                // Retain the original group document for its formatting, footnotes and command metadata.
                let singleTableGroup = complete && groups.count == 1 && output.count == 1
                let containsText = output.contains { $0.minitabOutputText != nil }
                let preserveCommand = (containsText && complete) || singleTableGroup || containsGraphs || recode || (!output.isEmpty && sourceColumns.count != dependencies.count)
                if preserveCommand, checkedLinks, content != nil,
                   let nativeCommands, nativeCommands.indices.contains(index),
                   let item = nativeCommands[index] as? [String: Any],
                   let record = try? JSONSerialization.data(withJSONObject: item,
                                                            options: [.sortedKeys, .withoutEscapingSlashes]),
                   let paths = commandMembers[base],
                   let members = try? Dictionary(uniqueKeysWithValues: paths.map { ($0, try contents(at: $0)) }) {
                    var run = output[0]
                    if groups.count > 1, let identifier = command.Id.flatMap(UUID.init(uuidString:)),
                       runIDs.insert(identifier).inserted { run.id = identifier }
                    run.minitabTables = output.contains { $0.minitabTables != nil }
                        ? output.flatMap { $0.minitabTables ?? [] } : nil
                    run.offersCollectionForm = output.contains { $0.offersCollectionForm == true } ? true : nil
                    run.offersExperimentChecklist = output.contains { $0.offersExperimentChecklist == true } ? true : nil
                    run.offersScreeningModel = output.contains { $0.offersScreeningModel == true } ? true : nil
                    run.minitabOutputText = containsText ? output.flatMap { $0.minitabOutputText ?? [] } : nil
                    run.minitabGraphs = containsGraphs ? output.flatMap { $0.minitabGraphs ?? [] } : nil
                    run.minitabGraphCommand = .init(prefix: base, metadata: record, members: members,
                                                    previewVersion: MinitabGraphCommand.currentPreviewVersion,
                                                    blobs: graphBlobs.isEmpty ? nil : graphBlobs)
                    if remainingTreeBytes != treeBudget.remaining {
                        run.minitabGraphCommand?.packedTreeBytes = remainingTreeBytes - treeBudget.remaining
                    }
                    if singleTableGroup, !containsText, !containsGraphs, !recode, members.count == 2, sourceColumns.count == dependencies.count,
                       let uri = groups[0].Uri {
                        run.minitabGraphCommand?.tableGroupPath = try archiveKey(uri + ".json")
                    }
                    output = [run]
                    complete = true
                    unpreservedGroups.removeAll()
                } else if preserveCommand {
                    for index in output.indices { output[index].minitabGraphs = nil }
                    output.removeAll { $0.minitabTables == nil && $0.minitabOutputText == nil }
                    unpreservedGroups += groups.map { $0.Title ?? $0.Uri ?? "Результат Minitab" }
                    complete = false
                }
                mpxExportLosses += unpreservedGroups
                if !output.isEmpty { commandRuns.append(output) }
                if !complete { incomplete += 1 }
            }
            return commandRuns
        }
        if isProject && restoreModels {
            for output in try readCommandRuns() { runs += output }
        }
        if incomplete != 0 { unhandled.append("Сохранённые результаты Minitab без полного импорта: \(incomplete)") }
        var registry: MinitabDOEModelRegistry?
        var lastNativeMARSModelID: Int?
        func readModelRegistry() {
            guard meta.Models?.Items.contains(where: { !$0.Items.isEmpty }) == true else { return }
            if restoreModels, let root = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any],
               let models = root["Models"], let data = try? JSONSerialization.data(withJSONObject: models, options: [.sortedKeys]) {
                registry = try? MinitabDOEModelRegistry.read(metadata: data, sheets: worksheetList, runs: runs, read: {
                    try archive.contents(at: $0)
                })
                lastNativeMARSModelID = MinitabDOEModelRegistry.attachScoring(
                    metadata: data, sheets: worksheetList, to: &runs, canSelectMARS: registry != nil,
                    read: { try archive.contents(at: $0) }
                )
            }
            if let registry {
                used.formUnion(registry.members.keys)
            } else {
                unhandled.append(Workbook.unsupportedModels)
            }
        }
        readModelRegistry()
        // Build the report index after restoring command output, in a separate stack frame.
        func readReports() -> [SigmaProject.Report] {
            guard isProject else { return [] }
            let links = meta.Reports?.Items ?? []
            let selections = meta.ExtraInformation?.reportSingleSelections ?? [:]
            let graphs = meta.ExtraInformation?.reportGraphSelections ?? [:]
            if links.isEmpty {
                if !selections.isEmpty || !graphs.isEmpty { unhandled.append(Workbook.unsupportedReports) }
                return []
            }
            guard Set(selections.keys).union(graphs.keys).isSubset(of: Set(links.compactMap(\.Id))) else {
                unhandled.append(Workbook.unsupportedReports)
                return []
            }
            var outputs: [UUID: MinitabReportArchive.Outputs] = [:]
            for run in runs {
                guard let ids = reportOutputIDs[run.id], outputs[run.id] == nil else { continue }
                outputs[run.id] = .init(all: ids, objects: reportObjects[run.id] ?? [], run: run)
            }
            var seen = Set<UUID>()
            var reports: [SigmaProject.Report] = []
            for link in links {
                guard let report = try? MinitabReportArchive.read(link, outputs: outputs,
                    singleSelections: link.Id.flatMap({ selections[$0] }) ?? [],
                    graphSelections: link.Id.flatMap({ graphs[$0] }) ?? [], read: { path in
                    guard !used.contains(path) else { throw archiveError }
                    return try contents(at: path)
                }),
                      seen.insert(report.id).inserted else { continue }
                reports.append(report)
            }
            if reports.count != links.count { unhandled.append(Workbook.unsupportedReports) }
            return reports
        }
        let reports = readReports()
        unhandled += entries.keys.filter { !used.contains($0) }.sorted()
        if formulaModes.count > 1 { unhandled.append("Листы используют разные режимы пересчёта. Проект открыт в ручном режиме.") }
        var workbook = Workbook(name: name, sheets: worksheetList, savedCommands: saved,
                                historyEntries: history, unhandled: unhandled)
        if isProject {
            workbook.nextSheetID = nextArchiveSheet
            workbook.lastMARSModelID = [meta.ExtraInformation?.lastMARSModelID, lastNativeMARSModelID]
                .compactMap { $0 }.max()
            workbook.lastAutomaticRegressionModelID = meta.ExtraInformation?.lastAutomaticRegressionModelID
            workbook.lastMultipleRegressionModelID = meta.ExtraInformation?.lastMultipleRegressionModelID
            workbook.lastAutomaticClassificationModelID = meta.ExtraInformation?.lastAutomaticClassificationModelID
            workbook.lastLogisticClassificationModelID = meta.ExtraInformation?.lastLogisticClassificationModelID
            workbook.minitabProjectID = meta.Id.flatMap(UUID.init(uuidString:))
            workbook.minitabDOEModelRegistry = registry
            let description = Worksheet.Description(meta.Creator, meta.Date, meta.Comments)
            if description != .init() { workbook.projectDescription = description }
            if let documents = meta.ExtraInformation?.relatedDocuments, !documents.isEmpty {
                workbook.relatedDocuments = documents
            }
        }
        if !mpxExportLosses.isEmpty { workbook.mpxExportLosses = Array(Set(mpxExportLosses)).sorted() }
        if isProject, history > 0 {
            workbook.minitabHistory = meta.History
        } else if history > 0 {
            workbook.unhandled.append("Записи истории Minitab: \(history)")
        }
        if formulaModes.contains(false) { workbook.manualFormulaCalculation = true }
        var project = SigmaProject(workbook: workbook, runs: runs)
        project.reports = reports
        return project
    }

    struct Zip {
        private let archive: Archive
        let entries: [String: Entry]
        private let malformed: SigmaError

        init(_ data: Data, malformed: SigmaError) throws {
            guard data.count <= maxFile, let expected = zipEntryCount(data), expected <= maxArchiveEntries else {
                throw malformed
            }
            do { archive = try Archive(data: data, accessMode: .read) }
            catch { throw malformed }
            self.malformed = malformed
            var entries: [String: Entry] = [:]
            var seen = Set<String>()
            var expanded: UInt64 = 0
            for entry in archive {
                let key: String
                do { key = entry.path == "/" && entry.type == .directory ? "" : try archiveKey(entry.path) }
                catch { throw malformed }
                guard seen.insert(key).inserted, entry.type != .symlink,
                      entry.uncompressedSize <= UInt64(maxInflated) - expanded else { throw malformed }
                expanded += entry.uncompressedSize
                if entry.type == .file { entries[key] = entry }
            }
            // ZIPFoundation stops iteration on an invalid or encrypted central-directory entry.
            guard seen.count == expected else { throw malformed }
            self.entries = entries
        }

        func contents(at path: String, expectedSize: Int? = nil) throws -> Data {
            guard let entry = entries[path] else { throw malformed }
            let limit = Int(entry.uncompressedSize)
            if let expectedSize, limit != expectedSize { throw malformed }
            var data = Data()
            do {
                let checksum = try archive.extract(entry) { chunk in
                    guard chunk.count <= limit - data.count else { throw malformed }
                    data.append(chunk)
                }
                guard checksum == entry.checksum, data.count == limit else { throw malformed }
            } catch { throw malformed }
            return data
        }
    }

    static func decodeNumericBlob(_ bytes: Data, count: Int) -> [Double]? {
        let stride = MemoryLayout<UInt64>.stride
        guard (0...maxCells).contains(count), bytes.count == count * stride else { return nil }
        return bytes.withUnsafeBytes { buffer in
            (0..<count).map { index in
                let bits = buffer.loadUnaligned(fromByteOffset: index * stride, as: UInt64.self)
                return Double(bitPattern: UInt64(littleEndian: bits))
            }
        }
    }

    static func archiveKey(_ name: String) throws -> String {
        var key = name
        if key.hasPrefix("/") { key.removeFirst() }
        if key.hasSuffix("/") { key.removeLast() }
        guard !name.contains("\\"), !name.contains(":"), !name.contains("\0"),
              key.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({
                !$0.isEmpty && $0 != "." && $0 != ".."
              }) else { throw archiveError }
        return key
    }

    private static func zipEntryCount(_ data: Data) -> Int? {
        let bytes = data.suffix(min(data.count, 65_557))
        guard data.count >= 22 else { return nil }
        func integer(at offset: Int) -> Int {
            Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
        }
        for i in stride(from: bytes.endIndex - 22, through: bytes.startIndex, by: -1) {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 5, bytes[i + 3] == 6,
               i + 22 + integer(at: i + 20) == bytes.endIndex {
                let total = integer(at: i + 10)
                guard integer(at: i + 4) == 0, integer(at: i + 6) == 0,
                      integer(at: i + 8) == total else { return nil }
                return total
            }
        }
        return nil
    }

    private static func convertConstant(_ raw: RawColumn, id: Int,
                                        numericBlob: (String, Int) throws -> [Double],
                                        textBlob: (String, Int) throws -> [String]) throws -> Worksheet.StoredConstant {
        let column = try convert(raw, id: "K\(id)", rowCount: 1, numericBlob: numericBlob, textBlob: textBlob)
        let name = raw.Name.isEmpty ? nil : raw.Name
        if column.kind == .text {
            return Worksheet.StoredConstant(value: nil, text: column.values[0].editingText, name: name)
        }
        return Worksheet.StoredConstant(value: column.values[0].number, name: name)
    }

    private static func convert(_ raw: RawColumn, id: String, rowCount: Int,
                                numericBlob: (String, Int) throws -> [Double], textBlob: (String, Int) throws -> [String]) throws -> Column {
        let error = SigmaError.invalid("Неподдерживаемый формат или размер столбца \(id).")
        let storage = raw.VarData.VarDataBody
        let name = raw.Name.isEmpty ? id : raw.Name
        if raw.Format.Key == 0, raw.VarData.Data == 0, storage.ColCt == 0, storage.CellCt == 0,
           !storage.HasNumericData, !storage.HasTextData, storage.NumericData == nil, storage.TextData == nil, id.hasPrefix("C") {
            return Column(id: id, name: name, kind: .numeric, values: Array(repeating: .missing, count: rowCount), storedRowCount: 0)
        }
        guard storage.ColCt == 1, storage.CellCt >= 0, storage.CellCt <= rowCount else { throw error }
        let kind: Column.Kind
        var values: [Cell]
        switch (raw.Format.Key, raw.VarData.Data, storage.HasNumericData, storage.HasTextData) {
        case (1, 1, true, false), (2, 1, true, false):
            let numbers: [Double]
            switch storage.NumericData {
            case .inline(let values): numbers = values
            case .blob(let link): numbers = try numericBlob(link, storage.CellCt)
            case nil: numbers = []
            }
            guard numbers.allSatisfy(\.isFinite) else { throw error }
            kind = raw.Format.Key == 1 ? .numeric : .dateSerial
            values = numbers.map { $0 == minitabMissingNumber ? .missing : .number($0) }
        case (3, 2, false, true):
            kind = .text
            let texts: [String]
            switch storage.TextData {
            case .inline(let values): texts = values
            case .blob(let link): texts = try textBlob(link, storage.CellCt)
            case nil: texts = []
            }
            values = texts.map { $0.isEmpty ? .missing : .text($0) }
        default: throw error
        }
        guard values.count == storage.CellCt else { throw error }
        values += Array(repeating: .missing, count: rowCount - values.count)
        var display: Column.DateDisplay?
        if kind == .dateSerial {
            display = WorksheetDates.importedDisplay(raw.Format.dateFormat?.modern)
            if display == nil {
                display = values.contains { cell in cell.number.map { $0 != floor($0) } == true } ? .dateTime : .date
            }
        }
        var column = Column(id: id, name: name, kind: kind,
                            values: values, storedRowCount: storage.CellCt, dateDisplay: display)
        if let display, let words = raw.Format.dateFormat,
           display != .date || words != MinitabWorksheetWriting.dateFormat(display) {
            column.importedDateFormat = words
        }
        if kind == .text, let width = storage.CharCt, (0..<80).contains(width) {
            column.importedTextWidth = width
        }
        column.columnDescription = raw.Desc.flatMap { $0.isEmpty ? nil : $0 }
        column.numericNotation = kind == .numeric ? raw.Format.notation : nil
        column.fixedDecimalPlaces = kind == .numeric ? raw.Format.fixedDecimals : nil
        column.currencyFormat = kind == .numeric ? raw.Format.currency : nil
        if kind == .numeric, var automatic = raw.Format.autoNumeric {
            automatic.valuesDigest = column.autoNumericValuesDigest()
            column.importedAutoNumericFormat = automatic
        }
        if kind == .text, raw.Ordering?.DefinedSortOrder == 1 {
            column.worksheetLevelOrder = true
        } else if kind == .text, let order = raw.Ordering?.TextOrder, !order.isEmpty {
            column.levelOrder = order.map(Cell.text)
        }
        if kind != .text, let order = raw.Ordering?.NumericOrder, !order.isEmpty, order.allSatisfy(\.isFinite) {
            column.levelOrder = order.map(Cell.number)
        }
        return column
    }
}

private struct Metadata: Decodable {
    struct ProjectProperties: Decodable {
        let relatedDocuments: [Workbook.RelatedDocument]?
        let reportSingleSelections: [UUID: Set<UUID>]?
        let reportGraphSelections: [UUID: Set<UUID>]?
        let lastMARSModelID: Int?
        let lastAutomaticRegressionModelID: Int?
        let lastMultipleRegressionModelID: Int?
        let lastAutomaticClassificationModelID: Int?
        let lastLogisticClassificationModelID: Int?

        init(from decoder: any Decoder) throws {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            relatedDocuments = try? fields?.decode([Workbook.RelatedDocument].self, forKey: .relatedDocuments)
            func markers(for field: CodingKeys) throws -> [UUID: Set<UUID>]? {
                guard let markers = try fields?.decodeIfPresent([String: [String]].self, forKey: field) else { return nil }
                var selections: [UUID: Set<UUID>] = [:]
                for (key, values) in markers {
                    guard let report = UUID(uuidString: key), selections[report] == nil else { throw WorkbookReading.archiveError }
                    let ids = values.compactMap(UUID.init(uuidString:))
                    guard !ids.isEmpty, ids.count == values.count, Set(ids).count == ids.count else { throw WorkbookReading.archiveError }
                    selections[report] = Set(ids)
                }
                return selections
            }
            reportSingleSelections = try markers(for: .reportSingleSelections)
            reportGraphSelections = try markers(for: .reportGraphSelections)
            let identifier = try? fields?.decode(Int.self, forKey: .lastMARSModelID)
            lastMARSModelID = identifier.flatMap { (1...Int(Int32.max)).contains($0) ? $0 : nil }
            let automaticID = try? fields?.decode(Int.self, forKey: .lastAutomaticRegressionModelID)
            lastAutomaticRegressionModelID = automaticID.flatMap { (1...Int(Int32.max)).contains($0) ? $0 : nil }
            let multipleID = try? fields?.decode(Int.self, forKey: .lastMultipleRegressionModelID)
            lastMultipleRegressionModelID = multipleID.flatMap { (1...Int(Int32.max)).contains($0) ? $0 : nil }
            let classificationID = try? fields?.decode(Int.self, forKey: .lastAutomaticClassificationModelID)
            lastAutomaticClassificationModelID = classificationID.flatMap { (1...Int(Int32.max)).contains($0) ? $0 : nil }
            let logisticID = try? fields?.decode(Int.self, forKey: .lastLogisticClassificationModelID)
            lastLogisticClassificationModelID = logisticID.flatMap { (1...Int(Int32.max)).contains($0) ? $0 : nil }
        }

        private enum CodingKeys: String, CodingKey {
            case relatedDocuments = "related_documents"
            case reportSingleSelections = "CraftSigmaTab.ReportSingleSelections"
            case reportGraphSelections = "CraftSigmaTab.ReportGraphSelections"
            case lastMARSModelID = "CraftSigmaTab.LastMARSModelID"
            case lastAutomaticRegressionModelID = "CraftSigmaTab.LastAutomaticRegressionModelID"
            case lastMultipleRegressionModelID = "CraftSigmaTab.LastMultipleRegressionModelID"
            case lastAutomaticClassificationModelID = "CraftSigmaTab.LastAutomaticClassificationModelID"
            case lastLogisticClassificationModelID = "CraftSigmaTab.LastLogisticClassificationModelID"
        }
    }

    struct Link: Decodable {
        let Name: String
        let Uri: String
        let Id: String?
        let Comments: String?
        let Creator: String?
        let Date: String?
    }
    struct Items<T: Decodable>: Decodable { let Items: [T] }
    let Creator: String?
    let Date: String?
    let Comments: String?
    let Id: String?
    let NextSheet: Int?
    let Worksheet: Link?
    let Worksheets: Items<Link>?
    let Commands: Items<MinitabProjectOutput.Command>?
    let History: [String]?
    let Models: Items<Items<IgnoredObject>>?
    let Reports: Items<MinitabReportArchive.Link>?
    let ExtraInformation: ProjectProperties?
}

private struct IgnoredObject: Decodable {
    init(from decoder: any Decoder) throws {}
}

private struct Sheet: Decodable {
    struct Payload: Decodable {
        struct ConditionalFormats: Decodable { let Formats: [IgnoredObject]? }
        let ConditionalFormatManager: ConditionalFormats?
        let WorksheetId_DEP: String?
        let Columns: [RawWorksheetVariable]
        let HasDOE: Bool?
        let CraftSigmaTabReliabilityDefinitions: [ReliabilityDataDefinition.Named]?
        let DOE: RawFactorialLayout?
        let FormulaManager: MinitabFormulaManager?
        let Constants: [OptionalWorksheetVariable]?
        let Matrices: [OptionalWorksheetVariable]?
        let RegressionModel: MinitabStoredModel.Collection?
        let ResponseSurfaceModel: MinitabStoredModel.Collection?
        let FactorialModel: MinitabStoredModel.Collection?
        let BinaryLogisticModel: MinitabStoredModel.Collection?
        let PoissonRegressionModel: MinitabStoredModel.Collection?
        let GeneralLinearModel: MinitabStoredModel.Collection?
        let StabilityStudyModel: MinitabStoredModel.Collection?
        let DefinitiveScreeningModel: MinitabStoredModel.Collection?
        let REMLModel: [IgnoredObject]?

    }
    let Creator: String?
    let Date: String?
    let Comment: String?
    let CreatedDate: Double?
    let MaxRows_DEP: Int
    let Data: Payload
}

private struct RawFactorialLayout: Decodable {
    private struct Base: Decodable {
        let DesignType: Int
        let FactorsColumns: [Int]
        let BlockCol: Int?
        let CtPtCol: Int?
        let StdOrdrCol: Int?
        let RunOrdrCol: Int?
        let UncodedDesign: Bool?
        let CFactors: [Int]?
        let WPCol: Int?
        let HTCFactors: [Int]?
        let ProcVars: [Int]?
        let MixAmountCol: Int?
        let MixTotal: Double?
        let TotalsCol: Int?
        let LowerCol: Int?
        let UpperCol: Int?
        let LinearCols: [Int]?
    }

    private struct Created: Decodable {
        struct Level: Decodable {
            let kind: Int?
            let LevelCt: Int?
            let LowLevelDouble: Double?
            let HighLevelDouble: Double?
            let LowLevelString: String?
            let HighLevelString: String?
            let Name: String?
            let IsRSCatFactor: Bool?

            private enum CodingKeys: String, CodingKey {
                case kind = "Type"
                case LevelCt, LowLevelDouble, HighLevelDouble, LowLevelString, HighLevelString, Name, IsRSCatFactor
            }

            func values(general: Bool) -> [Cell]? {
                guard let kind, (0...1).contains(kind) else { return nil }
                if general, let count = LevelCt, count >= 2, let text = HighLevelString {
                    return MinitabFactorialDesignFormat.levels(text, count: count, isText: kind == 1)
                }
                let pair: [Cell]
                if kind == 1, let low = LowLevelString, let high = HighLevelString {
                    pair = [.text(low), .text(high)]
                } else if kind == 0, let low = LowLevelDouble, let high = HighLevelDouble {
                    pair = [.number(low), .number(high)]
                } else {
                    return nil
                }
                return MinitabFactorialDesignFormat.valid(pair, isText: kind == 1) ? pair : nil
            }
        }
        let TypeOfDesign: Int?
        let DOEDesign: Int?
        let Runs: Int?
        let FactorCt: Int?
        let Alpha: Double?
        let HTCFactorCt: Int?
        let WPCt: Int?
        let WPSize: Int?
        let Replicates: Int?
        let SPRepCt: Int?
        let Fraction: Int?
        let Factors: [Level]?
        let CFactors: [Level]?
        let ProcVars: [Level]?
        let MixTotal: Double?
        let MixTotals: [Double]?
        let NumMixTotals: Int?
        let NumConstraints: Int?
        let LinearConstraint: [Double]?
        let Degree: Int?
        let DisplayUnit: Int?
        let DisplayUnitProcVar: Int?
        let Assistant: Bool?
        let Goal: Int?
        let Target: Double?

        var assistantObjective: AssistantDOEPlan.Objective? {
            guard Assistant == true else { return nil }
            let goal = AssistantDOEPlan.Goal(rawValue: Goal ?? -1) ?? .none
            let target = goal == .target ? Target.flatMap {
                $0.isFinite && $0 != WorkbookReading.minitabMissingNumber ? $0 : nil
            } : nil
            guard goal != .target || target != nil else { return nil }
            return .init(goal: goal, target: target)
        }
    }

    private enum CodingKeys: String, CodingKey { case HasDesign, Design, HasCustomDesign, CustomDesign, CDesign, HasAnalysis, Analysis, FFModels, VariabilityData, HasOADesign, OADesign, HasOAAnalysis }
    private struct AnalysisOptions: Decodable { let ModelExists: Bool? }
    private struct FactorialModels: Decodable { let DOEObjects: [IgnoredObject]? }
    let hasStockAnalysis: Bool
    let variability: VariabilityPreprocessing.Archive?
    private let hasCustomDesign: Bool?
    private let base: Base?
    private let created: Created?
    let taguchi: MinitabTaguchiDesignFormat.RawDesign?
    let hasTaguchiAnalysis: Bool

    init(from decoder: any Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        taguchi = (try? container?.decode(Bool.self, forKey: .HasOADesign)) == true
            ? try? container?.decode(MinitabTaguchiDesignFormat.RawDesign.self, forKey: .OADesign) : nil
        hasTaguchiAnalysis = (try? container?.decode(Bool.self, forKey: .HasOAAnalysis)) == true
        variability = try? container?.decode(VariabilityPreprocessing.Archive.self, forKey: .VariabilityData)
        hasCustomDesign = try? container?.decode(Bool.self, forKey: .HasCustomDesign)
        let analysis = try? container?.decode(AnalysisOptions.self, forKey: .Analysis)
        let models = try? container?.decode(FactorialModels.self, forKey: .FFModels)
        hasStockAnalysis = hasCustomDesign == false
            && (try? container?.decode(Bool.self, forKey: .HasDesign)) == true
            && (try? container?.decode(Bool.self, forKey: .HasAnalysis)) == true
            && analysis?.ModelExists == false && models?.DOEObjects?.isEmpty == true
        base = hasCustomDesign == true
            ? try? container?.decode(Base.self, forKey: .CustomDesign) : nil
        if let custom = try? container?.decode(Created.self, forKey: .CDesign) {
            created = custom
        } else if (try? container?.decode(Bool.self, forKey: .HasDesign)) == true {
            created = try? container?.decode(Created.self, forKey: .Design)
        } else {
            created = nil
        }
    }

    func mixture(for columns: [Column]) -> MixtureDesign.Layout? {
        guard let base, base.DesignType == 2, let created, created.TypeOfDesign == 0,
              let type = created.DOEDesign, let kind = MixtureDesign.Kind(rawValue: type),
              let factors = created.Factors else { return nil }
        let available = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0) })
        func id(_ index: Int?) -> String? {
            guard let index, index > 0, available["C\(index)"] != nil else { return nil }
            return "C\(index)"
        }
        let componentNumbers = base.FactorsColumns.filter { $0 > 0 }
        let processNumbers = (base.ProcVars ?? []).filter { $0 > 0 }
        let components = componentNumbers.compactMap { id($0) }, process = processNumbers.compactMap { id($0) }
        let count = components.count
        guard (2...20).contains(count), count == componentNumbers.count, process.count == processNumbers.count,
              factors.count >= count, process.count <= 7, (created.ProcVars?.count ?? 0) >= process.count,
              let standard = id(base.StdOrdrCol), let run = id(base.RunOrdrCol),
              let point = id(base.CtPtCol), let block = id(base.BlockCol) else { return nil }
        let amount = id(base.MixAmountCol)
        if let value = base.MixAmountCol, value > 0, amount == nil { return nil }
        let quantitative = [standard, run, point, block] + components + [amount].compactMap { $0 }
        guard quantitative.allSatisfy({ available[$0]?.kind == .numeric }) else { return nil }
        let lower = factors.prefix(count).compactMap(\.LowLevelDouble)
        let upper = factors.prefix(count).compactMap(\.HighLevelDouble)
        let processLevels = (created.ProcVars ?? []).prefix(process.count).compactMap { $0.values(general: false) }
        let numberOfTotals = created.NumMixTotals ?? 0
        guard (0...5).contains(numberOfTotals), lower.count == count, upper.count == count,
              zip(lower, upper).allSatisfy({ $0 >= 0 && $0 <= $1 }), processLevels.count == process.count else { return nil }
        let total = numberOfTotals > 0 ? Array((created.MixTotals ?? []).prefix(numberOfTotals))
            : [created.MixTotal ?? base.MixTotal ?? 1]
        let constraintCount = created.NumConstraints ?? 0
        let values = created.LinearConstraint ?? []
        guard total.count == max(1, numberOfTotals), total.allSatisfy({ $0.isFinite && $0 > 0 }),
              (0...10).contains(constraintCount), values.count >= 52 * constraintCount else { return nil }
        let missing = WorkbookReading.minitabMissingNumber
        let constraints: [MixtureDesign.Constraint] = (0..<constraintCount).map { index in
            let start = index * 52
            return .init(lower: values[start] == missing ? nil : values[start],
                         coefficients: Array(values[(start + 1)..<(start + 1 + count)]),
                         upper: values[start + 1 + count] == missing ? nil : values[start + 1 + count])
        }
        var layout = MixtureDesign.Layout(kind: kind, degree: created.Degree ?? 1, components: components,
                                          lower: lower, upper: upper, total: total,
                                          unit: created.DisplayUnit == 0 ? .proportion : created.DisplayUnit == 1 ? .pseudo : .amount,
                                          constraints: constraints, process: process, processLevels: processLevels, amount: amount,
                                          standardOrder: standard, runOrder: run, pointType: point, block: block)
        if created.DisplayUnitProcVar == 1, !process.isEmpty { layout.processCoded = true }
        if let totalColumn = id(base.TotalsCol), let lowerColumn = id(base.LowerCol), let upperColumn = id(base.UpperCol) {
            let linear = (base.LinearCols ?? []).filter { $0 > 0 }.compactMap { id($0) }
            let parameters = MixtureDesign.ParameterColumns(totals: totalColumn, lower: lowerColumn, upper: upperColumn, linear: linear)
            let all = layout.columnIDs + parameters.ids
            if linear.count == constraintCount, Set(all).count == all.count,
               parameters.ids.allSatisfy({ available[$0]?.kind == .numeric }) {
                layout.parameterColumns = parameters
            }
        }
        return Set(layout.columnIDs).count == layout.columnIDs.count ? layout : nil
    }

    func responseSurface(for columns: [Column]) -> ResponseSurfaceAnalysis.Layout? {
        guard let base, let created, let type = created.DOEDesign, let kind = ResponseSurfaceAnalysis.Kind(rawValue: type),
              var roles = layout(for: columns, surface: true) else { return nil }
        let categoryIDs = (base.CFactors ?? []).filter { $0 > 0 }.map { "C\($0)" }
        let categorical = Set(categoryIDs)
        guard categorical.count == categoryIDs.count, categorical.isSubset(of: Set(roles.factors)) else { return nil }
        var categories = categorical
        if categoryIDs.isEmpty {
            for (id, factor) in zip(roles.factors, created.Factors ?? []) where factor.kind == 1 || factor.IsRSCatFactor == true {
                categories.insert(id)
            }
        } else {
            for (id, factor) in zip(categoryIDs, created.CFactors ?? []) {
                roles.levels[id] = factor.values(general: true)
            }
        }
        let alpha = kind == .centralComposite ? created.Alpha.flatMap { $0 > 0 && $0.isFinite ? $0 : nil } : nil
        return ResponseSurfaceAnalysis.Layout(kind: kind, alpha: alpha, columns: roles, categorical: categories)
    }

    func layout(for columns: [Column], surface: Bool = false) -> FactorialAnalysis.Layout? {
        guard let created, created.TypeOfDesign == 0 else { return nil }
        let type = created.DOEDesign ?? 0
        let split = type == MinitabFactorialDesignFormat.splitPlotType
        guard let base else {
            guard !surface, let designType = created.DOEDesign else { return nil }
            let plackettBurman = designType == MinitabFactorialDesignFormat.plackettBurmanType
            guard plackettBurman || ((designType == 0 || split) && hasCustomDesign == false) else { return nil }
            return stockTwoLevelLayout(created, columns: columns, plackettBurman: plackettBurman, split: split)
        }
        let screening = type == ResponseSurfaceAnalysis.Kind.definitiveScreening.rawValue
        guard base.DesignType == (surface ? (screening ? 4 : 1) : 0) else { return nil }
        let general = type == MinitabFactorialDesignFormat.generalType
        let plackettBurman = type == MinitabFactorialDesignFormat.plackettBurmanType
        guard surface || type == 0 || general || plackettBurman || split else { return nil }
        let columnByID = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0) })
        func id(_ number: Int?) -> String? {
            guard let number, number > 0 else { return nil }
            let value = "C\(number)"
            return columnByID[value] == nil ? nil : value
        }
        let indices = base.FactorsColumns.filter { $0 > 0 }
        let factors = indices.compactMap { id($0) }
        guard (2...50).contains(factors.count), factors.count == indices.count, Set(factors).count == factors.count else { return nil }
        var levels: [String: [Cell]] = [:]
        if let raw = created.Factors {
            let categoryIDs = Set((surface ? base.CFactors ?? [] : []).filter { $0 > 0 }.map { "C\($0)" })
            for (key, level) in zip(factors.filter { !categoryIDs.contains($0) }, raw) where columnByID[key]?.name == level.Name {
                levels[key] = level.values(general: general || (surface && level.IsRSCatFactor == true))
            }
        }
        let block = id(base.BlockCol), center = id(base.CtPtCol), runOrder = id(base.RunOrdrCol)
        let standardOrder = id(base.StdOrdrCol)
        let roles = factors + [block, center, runOrder, standardOrder].compactMap { $0 }
        guard Set(roles).count == roles.count else { return nil }
        let pbRuns = plackettBurman ? created.Runs : nil
        if plackettBurman {
            guard let pbRuns, PlackettBurman.runChoices(factors: factors.count).contains(pbRuns) else { return nil }
        }
        var layout = FactorialAnalysis.Layout(factors: factors, block: block, center: center, runOrder: runOrder,
                                        coded: base.UncodedDesign == false, levels: levels,
                                        isGeneralFull: general ? true : nil, standardOrder: standardOrder, plackettBurmanRuns: pbRuns,
                                        assistantObjective: created.assistantObjective)
        if split {
            let hardColumns = base.HTCFactors?.filter { $0 > 0 } ?? []
            let hard = hardColumns.compactMap(id)
            guard hard.count == hardColumns.count,
                  let whole = id(base.WPCol), columnByID[whole]?.kind != .dateSerial,
                  let metadata = splitMetadata(created, whole: whole, hard: hard, factors: factors,
                                               roles: roles, columns: Set(columnByID.keys)) else { return nil }
            layout.splitPlot = metadata
        }
        return layout
    }
    private func stockTwoLevelLayout(_ design: Created, columns: [Column], plackettBurman: Bool,
                                     split: Bool) -> FactorialAnalysis.Layout? {
        guard let runs = design.Runs, let count = design.FactorCt,
              (2...50).contains(count), runs > 0,
              !plackettBurman || PlackettBurman.runChoices(factors: count).contains(runs),
              let definitions = design.Factors, definitions.count >= count else { return nil }
        let byName = Dictionary(grouping: columns, by: \.name)
        func column(_ names: [String]) -> Column? {
            let matches = names.flatMap { byName[$0] ?? [] }
            return matches.count == 1 ? matches.first : nil
        }
        guard let block = column(["Blocks"]), let center = column(["PtType", "CenterPt"]),
              let standard = column(["StdOrder"]), let runOrder = column(["RunOrder"]),
              [block, center, standard, runOrder].allSatisfy({ $0.kind == .numeric }) else { return nil }
        var factors: [String] = []
        var levels: [String: [Cell]] = [:]
        var coded = false
        for definition in definitions.prefix(count) {
            guard let name = definition.Name, let factor = column([name]),
                  let pair = definition.values(general: false), definition.kind == (factor.kind == .text ? 1 : 0),
                  levels[factor.id] == nil else { return nil }
            if factor.kind == .numeric {
                let observed = Set(zip(factor.values, center.values).compactMap {
                    $0.0 == .missing || $0.1 != .number(1) ? nil : $0.0
                })
                if observed == Set([Cell.number(-1), .number(1)]), observed != Set(pair) { coded = true }
            }
            factors.append(factor.id)
            levels[factor.id] = pair
        }
        let roles = factors + [block.id, center.id, standard.id, runOrder.id]
        guard Set(roles).count == count + 4 else { return nil }
        var layout = FactorialAnalysis.Layout(factors: factors, block: block.id, center: center.id, runOrder: runOrder.id,
                     coded: coded, levels: levels, standardOrder: standard.id, plackettBurmanRuns: plackettBurman ? runs : nil,
                     assistantObjective: design.assistantObjective)
        if split {
            guard let hardCount = design.HTCFactorCt, (1...3).contains(hardCount), hardCount < count,
                  let blockIndex = Int(block.id.dropFirst()), blockIndex < 2_048,
                  let whole = columns.first(where: { $0.id == "C\(blockIndex + 1)" && $0.kind == .numeric }),
                  let metadata = splitMetadata(design, whole: whole.id, hard: Array(factors.prefix(hardCount)),
                                               factors: factors, roles: roles, columns: Set(columns.map(\.id))) else { return nil }
            layout.splitPlot = metadata
        }
        return layout
    }

    private func splitMetadata(_ design: Created, whole: String, hard: [String], factors: [String],
                               roles: [String], columns: Set<String>) -> SplitPlotDesign.Layout? {
        func positive(_ value: Int?) -> Int? { value.flatMap { $0 > 0 ? $0 : nil } }
        let split = SplitPlotDesign.Layout(wholePlots: whole, hardToChange: hard,
                                           baseWholePlots: positive(design.WPCt), baseSubplots: positive(design.WPSize),
                                           wholeReplicates: positive(design.Replicates), subplotReplicates: positive(design.SPRepCt),
                                           fraction: positive(design.Fraction))
        return split.isValid(factors: factors, roles: roles, columns: columns) ? split : nil
    }
}

private struct RawWorksheetVariable: Decodable {
    struct Identifier: Decodable {
        let Variable: Int
        let VarId: Int

        func number(for type: Int, limit: Int) -> Int? {
            Variable == type && (1...limit).contains(VarId) ? VarId : nil
        }
    }

    let WorksheetVarBody: RawColumn
    let VarId: Identifier?
    let Id: String?
}

private struct OptionalWorksheetVariable: Decodable {
    let variable: RawWorksheetVariable?

    init(from decoder: any Decoder) throws {
        variable = try? RawWorksheetVariable(from: decoder)
    }
}

private struct RawColumn: Decodable {
    struct ValueOrdering: Decodable {
        private struct Ranked<Element: Decodable>: Decodable {
            let Key: Element
            let Value: Double
        }

        let DefinedSortOrder: Int?
        let TextOrder: [String]?
        let NumericOrder: [Double]?

        private enum CodingKeys: String, CodingKey { case TextOrder, NumericOrder, DefinedSortOrder }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            func order<Element: Decodable>(_ key: CodingKeys, as type: Element.Type) -> [Element]? {
                if let elements = try? fields.decode([Element].self, forKey: key) { return elements }
                guard let ranked = try? fields.decode([Ranked<Element>].self, forKey: key),
                      ranked.allSatisfy({ $0.Value.isFinite }),
                      Set(ranked.map(\.Value)).count == ranked.count else { return nil }
                return ranked.sorted { $0.Value < $1.Value }.map(\.Key)
            }
            DefinedSortOrder = try fields.decodeIfPresent(Int.self, forKey: .DefinedSortOrder)
            TextOrder = order(.TextOrder, as: String.self)
            NumericOrder = order(.NumericOrder, as: Double.self)
        }
    }
    struct Formatting: Decodable {
        struct Detail: Decodable {
            let TimeFmt14_DEP: [UInt32]?
            let TimeFmt17_DEP: [UInt32]?
            let TimeFmt: [UInt32]?
            let Subtype: Int?
            let NumDecPlaces: Int?
            let Numeric: Int?
            let PlacesToLeft: Int?
            let ShowFullPrecision: Bool?
            let AutoFormat: Bool?
            struct SubtypeSettings: Decodable {
                let decimals: Int?
                let currency: Column.CurrencyFormat?
                private enum CodingKeys: String, CodingKey { case DecimalPlaces }
                init(from decoder: Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    decimals = try fields.decodeIfPresent(Int.self, forKey: .DecimalPlaces)
                    currency = try? Column.CurrencyFormat(from: decoder)
                }
            }
            let NumericFmtSubtype: SubtypeSettings?
        }
        let notation: Column.NumericNotation?
        let fixedDecimals: Int?
        let currency: Column.CurrencyFormat?
        let autoNumeric: Column.AutoNumericFormat?
        let Key: Int
        let dateFormat: Column.DateFormatWords?

        private enum CodingKeys: String, CodingKey { case Key, Value }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            Key = try fields.decode(Int.self, forKey: .Key)
            let detail = try? fields.decode(Detail.self, forKey: .Value)
            if Key == 1, detail?.AutoFormat == true,
               let numeric = detail?.Numeric, (0...2).contains(numeric),
               let subtype = detail?.Subtype, subtype == 0 || (subtype == 2 && numeric == 1),
               let decimals = detail?.NumDecPlaces, (0...16).contains(decimals),
               let left = detail?.PlacesToLeft, (0...308).contains(left),
               numeric != 0 || decimals != 0 || left != 0 || detail?.ShowFullPrecision == true {
                autoNumeric = .init(numeric: numeric, decimalPlaces: decimals, placesToLeft: left,
                                    showFullPrecision: detail?.ShowFullPrecision == true, subtype: subtype == 0 ? nil : subtype)
            } else {
                autoNumeric = nil
            }
            if Key == 2, let detail, let modern = detail.TimeFmt {
                dateFormat = .init(modern: modern, legacy14: detail.TimeFmt14_DEP, legacy17: detail.TimeFmt17_DEP)
            } else {
                dateFormat = nil
            }
            let subtype = detail?.Subtype ?? 0
            let candidate = Column.NumericNotation(rawValue: subtype)
            let digits = candidate == .percentage ? detail?.NumericFmtSubtype?.decimals ?? detail?.NumDecPlaces : detail?.NumDecPlaces
            if Key == 1, detail?.AutoFormat == false, subtype == 1 || candidate != nil, detail?.ShowFullPrecision != true,
               let places = digits, (0...16).contains(places) {
                fixedDecimals = places
                notation = candidate
            } else {
                fixedDecimals = nil
                notation = nil
            }
            currency = Key == 1 && detail?.AutoFormat == false && detail?.Subtype == 3 ? detail?.NumericFmtSubtype?.currency : nil
        }
    }
    struct Variable: Decodable {
        struct Body: Decodable {
            enum Payload<Value: Decodable>: Decodable {
                case inline([Value])
                case blob(String)

                init(from decoder: any Decoder) throws {
                    let value = try decoder.singleValueContainer()
                    if let link = try? value.decode(String.self) { self = .blob(link) }
                    else { self = .inline(try value.decode([Value].self)) }
                }
            }

            let CellCt: Int
            let ColCt: Int
            let HasNumericData: Bool
            let HasTextData: Bool
            let CharCt: Int?
            let NumericData: Payload<Double>?
            let TextData: Payload<String>?
        }
        let Data: Int
        let VarDataBody: Body
    }
    let Name: String
    let Desc: String?
    let Format: Formatting
    let VarData: Variable
    let Ordering: ValueOrdering?
    let GeneralVarFmt: Column.MinitabColumnLayout?

    private enum CodingKeys: String, CodingKey { case Name, Desc, Format, VarData, Ordering, GeneralVarFmt }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        Name = try fields.decode(String.self, forKey: .Name)
        Desc = try fields.decodeIfPresent(String.self, forKey: .Desc)
        Format = try fields.decode(Formatting.self, forKey: .Format)
        VarData = try fields.decode(Variable.self, forKey: .VarData)
        Ordering = try? fields.decode(ValueOrdering.self, forKey: .Ordering)
        GeneralVarFmt = try? fields.decode(Column.MinitabColumnLayout.self, forKey: .GeneralVarFmt)
    }
}
