import Darwin
import Foundation
import SigmaCore
import SigmaMCP

private extension MCPToolResult {
    static func success(_ object: [String: Any]) throws -> Self {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard data.count <= 700_000 else {
            throw MCPToolFailure("response_too_large", "Request fewer rows or columns.")
        }
        return Self(body: data, isError: false)
    }
}

private struct MCPToolFailure: Error {
    let code: String
    let message: String

    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    static let access = Self("access_denied", "This project or worksheet is not shared with this connection.")
    static let revision = Self("revision_conflict", "The project changed. Read the project or worksheet again.")
}

enum MCPAnalysisMethod: String, CaseIterable {
    case oneSampleT = "one_sample_t"
    case gageRunChart = "gage_run_chart"

    case describe, histogram, boxplot, scatterplot

    var catalogEntry: [String: Any] {
        switch self {
        case .describe, .histogram, .boxplot, .scatterplot:
            let parameters = self == .scatterplot ? ["xColumn"] : []
            return ["id": rawValue, "name": self == .describe ? "Descriptive statistics" : rawValue.capitalized,
                    "parameters": parameters, "requiredParameters": parameters]
        case .oneSampleT:
            return ["id": rawValue, "name": "One-sample t-test",
             "parameters": ["nullMean", "confidence", "alternative"], "requiredParameters": ["nullMean"]]
        case .gageRunChart:
            return ["id": rawValue, "name": "Gage Run Chart",
             "parameters": ["partColumn", "operatorColumn", "trialColumn", "historicalMean"],
             "requiredParameters": ["partColumn", "operatorColumn"]]
        }
    }
}

@MainActor
public final class MCPProjectAccess {
    private let projectID: UUID
    private let sheetID: Int
    private let grantID = UUID()
    private let allowedAnalyses: Set<MCPAnalysisMethod>
    private let canEdit: Bool
    private let exportDirectory: URL?
    private let fileProtection: ProjectFileProtection?
    private let commit: ((Workbook?, SessionCommands.Record.AgentOrigin) -> Void)?
    private let project: () -> (UUID, SigmaProject)?
    private let publish: (AnalysisRun, [SessionCommands.Record]) -> Void
    private var previous: SigmaProject?
    private var revision = UUID()
    private var active = true
    private var running = false
    private var completed: [String: Completed] = [:]
    private var reports: [UUID: MCPToolResult] = [:]

    private struct Scope: Decodable {
        let projectId: UUID?
        let sheetId: Int?
    }

    private struct Page: Decodable {
        let columnOffset: Int?
        let columnLimit: Int?
    }

    private struct Profile: Decodable {
        let columns: [String]
    }

    private struct Range: Decodable {
        let columns: [String]
        let startRow: Int
        let rowCount: Int
    }

    private struct Analysis: Decodable, Equatable {
        enum Mode: String, Decodable { case check, preview, summary, full }
        let mode: Mode?
        let xColumn: String?
        let method: String
        let column: String
        let nullMean: Double?
        let confidence: Double?
        let alternative: String?
        let partColumn: String?
        let operatorColumn: String?
        let trialColumn: String?
        let historicalMean: Double?
        let expectedRevision: UUID
        let requestId: String
    }

    private struct ResultID: Decodable {
        let resultId: UUID
    }

    private struct CellEdit: Decodable, Equatable {
        let row: Int
        let column: String
        let value: Value

        private enum Key: String, CodingKey {
            case row, column, value, unknown

            // Keep unknown fields in allKeys so a supplied precondition cannot silently disappear.
            init?(stringValue: String) { self = Key(rawValue: stringValue) ?? .unknown }
        }

        enum Value: Equatable {
            case blank
            case number(Double)
            case text(String)

            var editingText: String {
                switch self {
                case .blank: ""
                case .number(let number): String(number)
                case .text(let text): text
                }
            }
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            guard !fields.allKeys.contains(.unknown) else {
                throw MCPToolFailure("invalid_arguments", "A cell edit accepts only row, column and value.")
            }
            row = try fields.decode(Int.self, forKey: .row)
            column = try fields.decode(String.self, forKey: .column)
            if try fields.decodeNil(forKey: .value) { value = .blank }
            else if let number = try? fields.decode(Double.self, forKey: .value), number.isFinite { value = .number(number) }
            else { value = .text(try fields.decode(String.self, forKey: .value)) }
        }
    }

    private struct Update: Decodable, Equatable {
        let cells: [CellEdit]
        let expectedRevision: UUID
        let requestId: String
    }

    private struct Export: Decodable, Equatable {
        enum Format: String, Decodable { case sigmatab, mpx, mwx }
        let format: Format
        let name: String
        let expectedRevision: UUID
        let requestId: String
    }

    private enum Operation: Equatable {
        case analysis(Analysis)
        case update(Update)
        case export(Export)
    }

    private struct Completed {
        let operation: Operation
        let result: MCPToolResult
    }

    public init(projectID: UUID, sheetID: Int, canRun: Bool, canRunGage: Bool = false,
                canDescribe: Bool = false, canGraph: Bool = false, canEdit: Bool = false,
                exportDirectory: URL? = nil,
                fileProtection: ProjectFileProtection? = nil,
                commit: ((Workbook?, SessionCommands.Record.AgentOrigin) -> Void)? = nil,
                project: @escaping () -> (UUID, SigmaProject)?,
                publish: @escaping (AnalysisRun, [SessionCommands.Record]) -> Void) {
        self.projectID = projectID
        self.sheetID = sheetID
        var allowedAnalyses = Set<MCPAnalysisMethod>()
        if canRun { allowedAnalyses.insert(.oneSampleT) }
        if canRunGage { allowedAnalyses.insert(.gageRunChart) }
        if canDescribe { allowedAnalyses.insert(.describe) }
        if canGraph { allowedAnalyses.formUnion([.histogram, .boxplot, .scatterplot]) }
        self.allowedAnalyses = allowedAnalyses
        self.canEdit = canEdit
        self.exportDirectory = exportDirectory?.resolvingSymlinksInPath()
        self.fileProtection = fileProtection
        self.commit = commit
        self.project = project
        self.publish = publish
    }

    public func revoke() {
        active = false
        previous = nil
        completed.removeAll()
        reports.removeAll()
    }

    public func call(_ request: MCPToolCall, progress: MCPProgressSink = { _ in }) async -> MCPToolResult {
        do {
            try Task.checkCancellation()
            guard request.arguments.count <= 16_384 else {
                throw MCPToolFailure("invalid_arguments", "The tool arguments are too large.")
            }
            let scope = try JSONDecoder().decode(Scope.self, from: request.arguments)
            if let id = scope.projectId, id != projectID { throw MCPToolFailure.access }
            if let id = scope.sheetId, id != sheetID { throw MCPToolFailure.access }
            let (current, sheet) = try snapshot()
            switch request.name {
            case "list_projects":
                return try .success(["projects": [["projectId": projectID.uuidString, "name": current.workbook.name]]])
            case "describe_project":
                guard scope.projectId != nil else { throw missingScope() }
                let page = try JSONDecoder().decode(Page.self, from: request.arguments)
                let visible = sheet.visibleColumns
                let start = page.columnOffset ?? 0
                let paged = page.columnLimit != nil || page.columnOffset != nil
                let limit = page.columnLimit ?? 10
                guard (0...visible.count).contains(start), (1...50).contains(limit) else {
                    throw MCPToolFailure("invalid_arguments", "Use a visible column offset and a limit of 1–50.")
                }
                let end = paged ? start + min(limit, visible.count - start) : visible.count
                let columns = visible[start..<end].map { column in
                    var entry = ["id": column.id, "name": column.name, "kind": column.kind.rawValue]
                    if column.kind == .dateSerial {
                        entry["dateDisplay"] = (column.dateDisplay ?? .dateTime).rawValue
                    }
                    return entry
                }
                var summary: [String: Any] = ["id": sheetID, "name": sheet.name, "rowCount": sheet.rowCount,
                                               "columns": columns]
                if paged {
                    summary["nextOffset"] = end < visible.count ? end as Any : NSNull()
                }
                return try .success(["projectId": projectID.uuidString, "name": current.workbook.name,
                                     "revision": revision.uuidString, "sheets": [summary],
                                     "canRunAnalysis": !allowedAnalyses.isEmpty, "canEditCells": canEdit && commit != nil,
                                     "canExport": exportDirectory != nil && commit != nil])
            case "list_analyses":
                guard scope.projectId != nil else { throw missingScope() }
                struct Query: Decodable { let method: String? }
                let query = try JSONDecoder().decode(Query.self, from: request.arguments)
                let methods = MCPAnalysisMethod.allCases.filter {
                    allowedAnalyses.contains($0) && (query.method == nil || query.method == $0.rawValue)
                }.map(\.catalogEntry)
                return try .success(["analyses": methods])
            case "profile_columns":
                guard scope.projectId != nil, scope.sheetId != nil else { throw missingScope() }
                let ids = try JSONDecoder().decode(Profile.self, from: request.arguments).columns
                let columns = try selectedColumns(ids, sheet: sheet)
                let expected = revision
                let result = try await Self.profile(columns, rows: sheet.rowCount, revision: expected)
                try verifyRevision(expected)
                return result
            case "read_range":
                guard scope.projectId != nil, scope.sheetId != nil else { throw missingScope() }
                let range = try JSONDecoder().decode(Range.self, from: request.arguments)
                return try readRange(range, sheet: sheet)
            case "run_analysis":
                guard !allowedAnalyses.isEmpty else { throw MCPToolFailure.access }
                guard scope.projectId != nil, scope.sheetId != nil else { throw missingScope() }
                let arguments = try decodeMutation(Analysis.self, from: request)
                guard let method = MCPAnalysisMethod(rawValue: arguments.method) else {
                    throw MCPToolFailure("unsupported_analysis", "Use a method returned by list_analyses.")
                }
                guard allowedAnalyses.contains(method) else { throw MCPToolFailure.access }
                return try await run(arguments, method: method, project: current, sheet: sheet, progress: progress)
            case "update_cells":
                guard canEdit, let commit else { throw MCPToolFailure.access }
                guard scope.projectId != nil, scope.sheetId != nil else { throw missingScope() }
                let arguments = try decodeMutation(Update.self, from: request)
                return try await update(arguments, project: current, sheet: sheet, commit: commit, progress: progress)
            case "export_copy":
                guard let exportDirectory, let commit else { throw MCPToolFailure.access }
                guard scope.projectId != nil else { throw missingScope() }
                let arguments = try decodeMutation(Export.self, from: request)
                return try await export(arguments, project: current, sheet: sheet, directory: exportDirectory,
                                        commit: commit, progress: progress)
            case "get_result":
                guard scope.projectId != nil else { throw missingScope() }
                let resultID = try JSONDecoder().decode(ResultID.self, from: request.arguments).resultId
                guard let report = reports[resultID] else {
                    throw MCPToolFailure("result_not_found", "The result is not available to this connection.")
                }
                return report
            default:
                throw MCPToolFailure("unsupported_tool", "This tool is unavailable.")
            }
        } catch let error as MCPToolFailure {
            return .failure(error.code, error.message)
        } catch is DecodingError {
            return .failure("invalid_arguments", "Check the names, types and values of the tool arguments.")
        } catch is CancellationError {
            return .failure("cancelled", "The operation was cancelled.")
        } catch {
            return .failure("analysis_failed", error.localizedDescription)
        }
    }

    private func decodeMutation<T: Decodable>(_ type: T.Type, from request: MCPToolCall) throws -> T {
        // Direct socket clients can skip stdio. Never let a misspelled preview flag select a write.
        guard let keys = MCPStdioSession.argumentNames[request.name],
              let args = try JSONSerialization.jsonObject(with: request.arguments) as? [String: Any],
              args.keys.allSatisfy(keys.contains), !(args["mode"] is NSNull) else {
            throw MCPToolFailure("invalid_arguments", "Check the argument names and mode before retrying.")
        }
        return try JSONDecoder().decode(type, from: request.arguments)
    }

    private func missingScope() -> MCPToolFailure {
        MCPToolFailure("invalid_arguments", "Specify the project and, for a worksheet operation, the worksheet.")
    }

    private func snapshot() throws -> (SigmaProject, Worksheet) {
        guard active, let (id, current) = project(), id == projectID,
              let sheet = current.workbook.sheets.first(where: { $0.id == sheetID }) else {
            throw MCPToolFailure.access
        }
        if let previous, previous != current { revision = UUID() }
        self.previous = current
        return (current, sheet)
    }

    private func selectedColumns(_ ids: [String], sheet: Worksheet) throws -> [Column] {
        guard (1...20).contains(ids.count), Set(ids).count == ids.count else {
            throw MCPToolFailure("invalid_arguments", "Request 1–20 different columns.")
        }
        let visible = sheet.visibleColumns
        return try ids.map { id in
            guard let column = visible.first(where: { $0.id == id }) else {
                throw MCPToolFailure("unknown_column", "A requested column is not visible on the worksheet.")
            }
            return column
        }
    }

    private nonisolated static func profile(_ columns: [Column], rows: Int, revision: UUID) async throws -> MCPToolResult {
        let profiles = try columns.map { column -> [String: Any] in
            var count = 0
            var low = Double.infinity
            var high = -Double.infinity
            var occupied = 0
            for index in 0..<min(rows, column.values.count) {
                if index % 4096 == 0 { try Task.checkCancellation() }
                switch column.values[index] {
                case .number(let value) where value.isFinite:
                    low = min(low, value)
                    high = max(high, value)
                case .text: break
                default: continue
                }
                count += 1
                occupied = index + 1
            }
            // Match Column.dataRowCount without scanning trailing blanks a second time.
            var entry: [String: Any] = ["id": column.id, "kind": column.kind.rawValue,
                                        "count": count, "missing": rows - count,
                                        "dataRowCount": max(column.storedRowCount ?? 0, occupied)]
            if column.kind == .numeric && low.isFinite {
                entry["min"] = low
                entry["max"] = high
            }
            return entry
        }
        return try .success(["revision": revision.uuidString, "rowCount": rows, "columns": profiles])
    }

    private nonisolated static func analysisLengths(_ columns: [Column]) async -> [Int] {
        columns.map(\.dataRowCount)
    }

    private func readRange(_ range: Range, sheet: Worksheet) throws -> MCPToolResult {
        guard (1...100).contains(range.rowCount), range.startRow > 0, range.startRow - 1 <= sheet.rowCount else {
            throw MCPToolFailure("invalid_arguments", "Request 1–20 different columns and 1–100 rows within the worksheet.")
        }
        let columns = try selectedColumns(range.columns, sheet: sheet)
        let start = range.startRow - 1
        let end = start + min(range.rowCount, sheet.rowCount - start)
        var textBytes = 0
        let cells: [[Any]] = try (start..<end).map { index in
            try columns.map { column -> Any in
                guard column.values.indices.contains(index) else { return NSNull() }
                let cell = column.values[index]
                if case .text(let value) = cell {
                    let count = value.utf8.count
                    guard count <= 500_000 - textBytes else {
                        throw MCPToolFailure("response_too_large", "Request fewer rows or columns.")
                    }
                    textBytes += count
                }
                return Self.jsonValue(cell)
            }
        }
        let nextRow: Any = end < sheet.rowCount ? end + 1 as Any : NSNull()
        return try .success(["projectId": projectID.uuidString, "sheetId": sheetID, "revision": revision.uuidString,
                             "columnIds": range.columns, "startRow": range.startRow, "rows": cells, "nextRow": nextRow])
    }

    private static func jsonValue(_ cell: Cell) -> Any {
        switch cell {
        case .number(let value): value.isFinite ? value as Any : NSNull()
        case .text(let value): value
        case .missing: NSNull()
        }
    }

    private func replay(_ id: String, operation: Operation, expected: UUID) throws -> MCPToolResult? {
        guard (1...100).contains(id.utf8.count) else {
            throw MCPToolFailure("invalid_arguments", "requestId must contain 1–100 UTF-8 bytes.")
        }
        if let saved = completed[id] {
            guard saved.operation == operation else {
                throw MCPToolFailure("request_id_conflict", "Use a different requestId for changed arguments.")
            }
            return saved.result
        }
        guard !running else { throw MCPToolFailure("busy", "Another operation is in progress.") }
        // shortcut: one in-memory replay history per grant, persist it before supporting replay across grants.
        guard completed.count < 256 else {
            throw MCPToolFailure("grant_limit", "The grant has reached its operation limit. Create a new grant.")
        }
        guard expected == revision else { throw MCPToolFailure.revision }
        return nil
    }

    private func complete(_ id: String, operation: Operation, revision: UUID, result: MCPToolResult) {
        previous = project()?.1
        self.revision = revision
        completed[id] = Completed(operation: operation, result: result)
    }

    private func checkpoint(_ step: Int, _ message: String, progress: MCPProgressSink) async throws {
        try Task.checkCancellation()
        try await progress(MCPProgress(progress: step, total: 2, message: message))
        try Task.checkCancellation()
    }

    private func verifyRevision(_ expected: UUID) throws {
        try Task.checkCancellation()
        _ = try snapshot()
        guard revision == expected else { throw MCPToolFailure.revision }
    }

    private func update(_ arguments: Update, project: SigmaProject, sheet: Worksheet,
                        commit: (Workbook?, SessionCommands.Record.AgentOrigin) -> Void,
                        progress: MCPProgressSink) async throws -> MCPToolResult {
        let operation = Operation.update(arguments)
        if let prior = try replay(arguments.requestId, operation: operation, expected: arguments.expectedRevision) {
            return prior
        }
        guard (1...100).contains(arguments.cells.count) else {
            throw MCPToolFailure("invalid_arguments", "Specify 1–100 cells.")
        }
        running = true
        defer { running = false }
        try await checkpoint(1, "Validating worksheet edits", progress: progress)
        let visible = Set(sheet.visibleColumns.map(\.id))
        var targets = Set<[String]>()
        var edited = sheet
        for cell in arguments.cells {
            try Task.checkCancellation()
            guard cell.row > 0, cell.row <= sheet.rowCount, visible.contains(cell.column),
                  targets.insert([cell.column, String(cell.row)]).inserted else {
                throw MCPToolFailure("invalid_cell", "Invalid, hidden or duplicate cell \(cell.column), row \(cell.row).")
            }
            do {
                try edited.editCell(row: cell.row - 1, columnID: cell.column, text: cell.value.editingText)
            } catch {
                throw MCPToolFailure("invalid_cell", "\(cell.column), row \(cell.row): \(error.localizedDescription)")
            }
        }
        var workbook = project.workbook
        do { try workbook.replaceSheet(edited, cancellation: Task.checkCancellation) }
        catch is CancellationError { throw CancellationError() }
        catch { throw MCPToolFailure("invalid_cell", error.localizedDescription) }

        try await checkpoint(2, "Worksheet edits prepared", progress: progress)
        try verifyRevision(arguments.expectedRevision)
        let origin = action("update_cells")
        let result = try MCPToolResult.success([
            "projectId": projectID.uuidString, "sheetId": sheetID, "applied": arguments.cells.count,
            "operationId": origin.resultId.uuidString, "inputRevision": origin.inputRevision.uuidString,
            "revision": origin.resultRevision.uuidString
        ])
        commit(workbook, origin)
        complete(arguments.requestId, operation: operation, revision: origin.resultRevision, result: result)
        return result
    }

    private func export(_ arguments: Export, project: SigmaProject, sheet: Worksheet, directory: URL,
                        commit: (Workbook?, SessionCommands.Record.AgentOrigin) -> Void,
                        progress: MCPProgressSink) async throws -> MCPToolResult {
        let protection = fileProtection
        if protection != nil, arguments.format != .sigmatab {
            throw MCPToolFailure("export_blocked", "Export this protected project as a password-protected SigmaTab copy.")
        }
        let operation = Operation.export(arguments)
        if let prior = try replay(arguments.requestId, operation: operation, expected: arguments.expectedRevision) {
            return prior
        }
        guard (1...180).contains(arguments.name.utf8.count),
              arguments.name == arguments.name.trimmingCharacters(in: .whitespaces),
              arguments.name.allSatisfy({ $0.isLetter || $0.isNumber || " -_".contains($0) }) else {
            throw MCPToolFailure("invalid_arguments", "Use a file name without an extension or path components.")
        }

        let target = directory.appendingPathComponent(arguments.name + "." + arguments.format.rawValue)
        if FileManager.default.fileExists(atPath: target.path) {
            throw MCPToolFailure("file_exists", "A file of this name already exists in the selected folder.")
        }
        let origin = action("export_copy")
        let staging = directory.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
        let temporary = staging.appendingPathComponent("copy")
        running = true
        defer { running = false }
        try await checkpoint(1, "Encoding export copy", progress: progress)
        let worker = Task.detached { () throws -> String? in
            try Task.checkCancellation()
            let bytes: Data
            var compatibilityWarning: String?
            do {
                switch arguments.format {
                case .sigmatab:
                    var copy = project
                    copy.agentOperations.append(origin)
                    let file = try copy.fileContents(protection: protection)
                    bytes = file.data
                    compatibilityWarning = file.compatibilityWarning
                case .mpx:
                    (bytes, compatibilityWarning) = try MinitabProjectWriting.fileContents(project)
                case .mwx:
                    (bytes, compatibilityWarning) = try MinitabWorksheetWriting.fileContents(
                        sheet, runs: project.runs, manualFormulas: project.workbook.usesManualFormulas)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as MinitabWorksheetWriting.LinearModelExportError {
                throw MCPToolFailure("export_blocked", error.localizedDescription)
            } catch {
                // Native export diagnostics can include private worksheet and report names.
                if arguments.format != .sigmatab {
                    let format = arguments.format.rawValue.uppercased()
                    throw MCPToolFailure("export_blocked", "Экспорт \(format) остановлен. Проверьте причину в диалоге экспорта Craft SigmaTab. Для сохранения проекта выберите .sigmatab.")
                }
                throw MCPToolFailure("export_blocked", error.localizedDescription)
            }
            try Task.checkCancellation()
            do {
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                do {
                    try bytes.write(to: temporary)
                    try Task.checkCancellation()
                } catch {
                    try? FileManager.default.removeItem(at: staging)
                    throw error
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw MCPToolFailure("export_failed", error.localizedDescription)
            }
            return compatibilityWarning
        }
        let compatibilityWarning = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        defer { try? FileManager.default.removeItem(at: staging) }

        try await checkpoint(2, "Export copy prepared", progress: progress)
        try verifyRevision(arguments.expectedRevision)
        var warnings: [String] = []
        let notices = project.workbook.unhandled.count
        if notices > 0 {
            warnings.append("Замечаний при импорте проекта — \(notices). Откройте «Объекты, пропущенные при импорте» на листе в Craft SigmaTab.")
        }
        if let compatibilityWarning { warnings.append(compatibilityWarning) }
        if arguments.format == .mpx, let warning = MinitabProjectWriting.graphSummaryWarning(for: project) {
            warnings.append(warning)
        }
        if arguments.format != .sigmatab,
           let warning = TaguchiAnalysis.minitabExportWarning(for: arguments.format == .mwx ? [sheet] : project.workbook.sheets) {
            warnings.append(warning)
        }
        if arguments.format == .mwx {
            warnings.append("MWX contains the shared worksheet and its supported models. Project history and other worksheets belong in a project copy.")
        }
        let result = try MCPToolResult.success([
            "projectId": projectID.uuidString, "format": arguments.format.rawValue,
            "path": target.path, "warnings": warnings, "operationId": origin.resultId.uuidString,
            "inputRevision": origin.inputRevision.uuidString, "revision": origin.resultRevision.uuidString
        ])

        guard renamex_np(temporary.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            let failure = errno
            if failure == EEXIST {
                throw MCPToolFailure("file_exists", "A file of this name already exists in the selected folder.")
            }
            throw MCPToolFailure("export_failed", POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO).localizedDescription)
        }
        commit(nil, origin)
        complete(arguments.requestId, operation: operation, revision: origin.resultRevision, result: result)
        return result
    }

    private func action(_ method: String) -> SessionCommands.Record.AgentOrigin {
        .init(grantId: grantID, completedAt: Date(), method: method, inputRevision: revision,
              resultRevision: UUID(), resultId: UUID())
    }

    private func visibleAnalysisColumn(_ id: String, in sheet: Worksheet) -> Column? {
        guard id.range(of: #"\AC[1-9][0-9]*\z"#, options: .regularExpression) != nil else { return nil }
        return sheet.visibleColumns.first { $0.id == id }
    }

    private func oneSampleTCommand(_ arguments: Analysis, sheet: Worksheet) throws -> String {
        let confidence = arguments.confidence ?? 0.95
        let alternative: Int
        switch arguments.alternative ?? "two_sided" {
        case "two_sided": alternative = 0
        case "less": alternative = -1
        case "greater": alternative = 1
        default: throw MCPToolFailure("invalid_arguments", "Use two_sided, less or greater.")
        }
        guard let mean = arguments.nullMean, mean.isFinite, confidence > 0, confidence < 1,
              visibleAnalysisColumn(arguments.column, in: sheet)?.kind == .numeric,
              arguments.partColumn == nil, arguments.operatorColumn == nil,
              arguments.trialColumn == nil, arguments.historicalMean == nil else {
            throw MCPToolFailure("invalid_arguments", "Use a visible numeric column, finite nullMean and valid confidence.")
        }
        return """
            ONET \(arguments.column);
            TEST \(mean);
            CONFIDENCE \(confidence * 100);
            ALTERNATIVE \(alternative).
            """
    }

    private func gageRunChartCommand(_ arguments: Analysis, sheet: Worksheet) throws -> String {
        guard arguments.nullMean == nil, arguments.confidence == nil, arguments.alternative == nil,
              arguments.historicalMean?.isFinite ?? true,
              let part = arguments.partColumn.flatMap({ visibleAnalysisColumn($0, in: sheet) }), part.kind != .dateSerial,
              let operatorID = arguments.operatorColumn.flatMap({ visibleAnalysisColumn($0, in: sheet) }), operatorID.kind != .dateSerial,
              visibleAnalysisColumn(arguments.column, in: sheet)?.kind == .numeric else {
            throw MCPToolFailure("invalid_arguments", "Use visible part, operator and numeric measurement columns and an optional finite historicalMean.")
        }
        var clauses = ["RNGAGE", "PARTS \(part.id)", "OPERS \(operatorID.id)", "RESPONSE \(arguments.column)"]
        if let trial = arguments.trialColumn {
            guard visibleAnalysisColumn(trial, in: sheet)?.kind == .numeric else {
                throw MCPToolFailure("invalid_arguments", "Use a visible numeric trial column.")
            }
            clauses.append("TRIALS \(trial)")
        }
        if let mean = arguments.historicalMean { clauses.append("MU \(mean)") }
        return clauses.joined(separator: ";\n") + "."
    }

    private func run(_ arguments: Analysis, method: MCPAnalysisMethod, project original: SigmaProject, sheet: Worksheet,
                     progress: MCPProgressSink) async throws -> MCPToolResult {
        let operation = Operation.analysis(arguments)
        if let prior = try replay(arguments.requestId, operation: operation, expected: arguments.expectedRevision) {
            return prior
        }
        guard method == .scatterplot || arguments.xColumn == nil else {
            throw MCPToolFailure("invalid_arguments", "Use xColumn only with scatterplot.")
        }
        let command: String
        let progressMessage: String
        switch method {
        case .describe, .histogram, .boxplot, .scatterplot:
            guard visibleAnalysisColumn(arguments.column, in: sheet)?.kind == .numeric,
                  arguments.nullMean == nil, arguments.confidence == nil, arguments.alternative == nil,
                  arguments.partColumn == nil, arguments.operatorColumn == nil, arguments.trialColumn == nil,
                  arguments.historicalMean == nil else {
                throw MCPToolFailure("invalid_arguments", "Use a visible numeric column without unrelated options.")
            }
            if method == .scatterplot {
                guard let x = arguments.xColumn, x != arguments.column,
                      visibleAnalysisColumn(x, in: sheet)?.kind == .numeric else {
                    throw MCPToolFailure("invalid_arguments", "Use distinct visible numeric column (Y) and xColumn (X).")
                }
                command = "PLOT \(arguments.column)*\(x)."
            } else {
                command = "\(method.rawValue.uppercased()) \(arguments.column)."
            }
            progressMessage = "Preparing \(method.rawValue)"
        case .oneSampleT:
            command = try oneSampleTCommand(arguments, sheet: sheet)
            progressMessage = "Computing one-sample t-test"
        case .gageRunChart:
            command = try gageRunChartCommand(arguments, sheet: sheet)
            progressMessage = "Preparing Gage Run Chart"
        }
        if arguments.mode == .check {
            if method == .scatterplot || method == .gageRunChart {
                let ids = [arguments.column, arguments.xColumn, arguments.partColumn,
                           arguments.operatorColumn, arguments.trialColumn].compactMap { $0 }
                let columns = try selectedColumns(ids, sheet: sheet)
                let lengths = await Self.analysisLengths(columns)
                try verifyRevision(arguments.expectedRevision)
                guard Set(lengths).count == 1 else {
                    throw MCPToolFailure("invalid_arguments", "Use columns of equal length. Check dataRowCount in profile_columns.")
                }
            }
            return try .success(["parametersValid": true, "revision": revision.uuidString])
        }
        running = true
        defer { running = false }
        try await checkpoint(1, progressMessage, progress: progress)
        let execution = try await SessionCommands.executeInBackground(command, workbook: original.workbook, sheetID: sheetID)
        try Task.checkCancellation()
        guard execution.issue == nil, execution.reports.count == 1, let report = execution.reports.first else {
            throw MCPToolFailure("analysis_failed", execution.issue ?? "The analysis did not produce a report.")
        }
        try await checkpoint(2, "Analysis report prepared", progress: progress)
        try verifyRevision(arguments.expectedRevision)
        let resultRevision = UUID()
        let metrics = report.metrics.filter { $0.value.isFinite }
        let values = Dictionary(metrics.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        // PLOT stores the raw XY pairs and source row numbers in internal tables.
        let exposedTables = method == .scatterplot || arguments.mode == .preview ? [] : report.minitabTables ?? []
        let tables: [[String: Any]] = exposedTables.map { table in
            ["section": table.section.map { $0 as Any } ?? NSNull(),
             "title": table.title.map { $0 as Any } ?? NSNull(),
             "headers": table.headers, "rows": table.rows.map { $0.map(Self.jsonValue) }]
        }
        var output: [String: Any] = [
            "projectId": projectID.uuidString, "sheetId": sheetID, "resultId": report.id.uuidString,
            "method": arguments.method, "column": arguments.column, "title": report.title,
            "inputRevision": arguments.expectedRevision.uuidString, "revision": resultRevision.uuidString,
            "parameters": report.parameters, "metrics": metrics.map { ["name": $0.name, "value": $0.value] },
            "tables": tables, "warnings": [String]()
        ]
        switch method {
        case .describe:
            guard let table = report.minitabTables?.first, let row = table.rows.first else {
                throw MCPToolFailure("analysis_failed", "Missing descriptive statistics.")
            }
            let keys = ["N": "count", "N*": "missing", "Mean": "mean", "SE Mean": "standardError",
                        "StDev": "stdev", "Minimum": "minimum", "Q1": "q1", "Median": "median",
                        "Q3": "q3", "Maximum": "maximum"]
            for (header, value) in zip(table.headers, row) {
                if let key = keys[header] { output[key] = Self.jsonValue(value) }
            }
        case .histogram:
            guard !report.histogram.isEmpty else {
                throw MCPToolFailure("analysis_failed", "Missing histogram bins.")
            }
            output["count"] = report.histogram.reduce(0) { $0 + $1.count }
            output["binCount"] = report.histogram.count
        case .boxplot:
            guard let group = report.minitabGraphs?.first?.boxplots?.first?.panels.first?.groups.first,
                  let box = group.summary else {
                throw MCPToolFailure("analysis_failed", "Missing boxplot summary.")
            }
            output["count"] = group.count
            output["median"] = box.median
            output["q1"] = box.lowerQuartile
            output["q3"] = box.upperQuartile
            output["outlierCount"] = box.outliers.count
        case .scatterplot:
            guard let mapping = report.minitabTables?.first(where: { $0.section == "PLOT · Строки листа" }) else {
                throw MCPToolFailure("analysis_failed", "Missing scatterplot.")
            }
            output["count"] = mapping.rows.count
            output["xColumn"] = arguments.xColumn
        case .oneSampleT:
            output["count"] = values["Наблюдения (N)"].map { $0 as Any } ?? NSNull()
            output["mean"] = values["Оценка"].map { $0 as Any } ?? NSNull()
            output["pValue"] = values["p-value"].map { $0 as Any } ?? NSNull()
            output["lower"] = values["Нижняя граница ДИ"].map { $0 as Any } ?? NSNull()
            output["upper"] = values["Верхняя граница ДИ"].map { $0 as Any } ?? NSNull()
        case .gageRunChart:
            guard let chart = report.gageRunChart else {
                throw MCPToolFailure("analysis_failed", "The analysis did not produce a Gage Run Chart.")
            }
            output["parameters"] = [
                "partColumn": arguments.partColumn.map { $0 as Any } ?? NSNull(),
                "operatorColumn": arguments.operatorColumn.map { $0 as Any } ?? NSNull(),
                "trialColumn": arguments.trialColumn.map { $0 as Any } ?? NSNull(),
                "historicalMean": chart.options.historicalMean.map { $0 as Any } ?? NSNull()
            ]
            output["count"] = chart.count
            output["partCount"] = chart.panels.count
            output["operatorCount"] = chart.operators.count
            output["omittedRows"] = chart.omittedRows
            output["maxTrials"] = chart.maxTrials
            output["center"] = chart.center
            output["minimum"] = chart.minimum
            output["maximum"] = chart.maximum
        }
        func compactResult() throws -> MCPToolResult {
            try .success(output.filter { $0.key != "tables" && $0.key != "metrics" })
        }
        if arguments.mode == .preview {
            output.removeValue(forKey: "resultId")
            output["revision"] = revision.uuidString
            output["preview"] = true
            return try compactResult()
        }
        let full = try MCPToolResult.success(output)
        let result = arguments.mode == .summary ? try compactResult() : full
        let origin = SessionCommands.Record.AgentOrigin(
            grantId: grantID, completedAt: Date(), method: arguments.method,
            inputRevision: arguments.expectedRevision, resultRevision: resultRevision, resultId: report.id
        )
        let history = execution.history.map { entry in
            var record = entry
            record.agentOrigin = origin
            return record
        }
        publish(report, history)
        complete(arguments.requestId, operation: operation, revision: resultRevision, result: result)
        reports[report.id] = full
        return result
    }
}
