import Foundation
import SigmaCore

public struct MCPToolCall: Codable, Sendable {
    public let name: String
    public let arguments: Data

    public init(name: String, arguments: Data) {
        self.name = name
        self.arguments = arguments
    }
}

public struct MCPToolResult: Codable, Equatable, Sendable {
    public let body: Data
    public let isError: Bool

    public init(body: Data, isError: Bool) {
        self.body = body
        self.isError = isError
    }

    static func success(_ object: [String: Any]) throws -> Self {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard data.count <= 700_000 else {
            throw MCPToolFailure("response_too_large", "Request fewer rows or columns.")
        }
        return Self(body: data, isError: false)
    }

    static func failure(_ code: String, _ message: String) -> Self {
        let data = try? JSONSerialization.data(withJSONObject: ["code": code, "message": message], options: [.sortedKeys])
        return Self(body: data ?? Data(#"{"code":"internal_error"}"#.utf8), isError: true)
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

@MainActor
public final class MCPProjectAccess {
    private let projectID: UUID
    private let sheetID: Int
    private let grantID = UUID()
    private let canRun: Bool
    private let project: () -> (UUID, SigmaProject)?
    private let publish: (AnalysisRun, [SessionCommands.Record]) -> Void
    private var previous: SigmaProject?
    private var revision = UUID()
    private var active = true
    private var running = false
    private var completed: [String: Completed] = [:]
    private var resultRequests: [UUID: String] = [:]

    private struct Scope: Decodable {
        let projectId: UUID?
        let sheetId: Int?
    }

    private struct Range: Decodable {
        let columns: [String]
        let startRow: Int
        let rowCount: Int
    }

    private struct Analysis: Decodable, Equatable {
        let method: String
        let column: String
        let nullMean: Double
        let confidence: Double?
        let alternative: String?
        let expectedRevision: UUID
        let requestId: String
    }

    private struct ResultID: Decodable {
        let resultId: UUID
    }

    private struct Completed {
        let arguments: Analysis
        let result: MCPToolResult
    }

    public init(projectID: UUID, sheetID: Int, canRun: Bool,
                project: @escaping () -> (UUID, SigmaProject)?,
                publish: @escaping (AnalysisRun, [SessionCommands.Record]) -> Void) {
        self.projectID = projectID
        self.sheetID = sheetID
        self.canRun = canRun
        self.project = project
        self.publish = publish
    }

    public func revoke() {
        active = false
        previous = nil
        completed.removeAll()
        resultRequests.removeAll()
    }

    public func call(_ request: MCPToolCall) async -> MCPToolResult {
        do {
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
                let columns = sheet.visibleColumns.map {
                    ["id": $0.id, "name": $0.name, "kind": $0.kind.rawValue]
                }
                let summary: [String: Any] = ["id": sheetID, "name": sheet.name, "rowCount": sheet.rowCount,
                                               "columns": columns]
                return try .success(["projectId": projectID.uuidString, "name": current.workbook.name,
                                     "revision": revision.uuidString, "sheets": [summary],
                                     "canRunAnalysis": canRun])
            case "list_analyses":
                guard scope.projectId != nil else { throw missingScope() }
                let methods: [[String: Any]] = canRun ? [[
                    "id": "one_sample_t", "name": "One-sample t-test",
                    "parameters": ["nullMean", "confidence", "alternative"]
                ]] : []
                return try .success(["analyses": methods])
            case "read_range":
                guard scope.projectId != nil, scope.sheetId != nil else { throw missingScope() }
                let range = try JSONDecoder().decode(Range.self, from: request.arguments)
                return try readRange(range, sheet: sheet)
            case "run_analysis":
                guard canRun else { throw MCPToolFailure.access }
                guard scope.projectId != nil, scope.sheetId != nil else { throw missingScope() }
                let arguments = try JSONDecoder().decode(Analysis.self, from: request.arguments)
                return try await run(arguments, project: current, sheet: sheet)
            case "get_result":
                guard scope.projectId != nil else { throw missingScope() }
                let resultID = try JSONDecoder().decode(ResultID.self, from: request.arguments).resultId
                guard let key = resultRequests[resultID], let prior = completed[key] else {
                    throw MCPToolFailure("result_not_found", "The result is not available to this connection.")
                }
                return prior.result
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

    private func readRange(_ range: Range, sheet: Worksheet) throws -> MCPToolResult {
        guard (1...20).contains(range.columns.count), Set(range.columns).count == range.columns.count,
              (1...100).contains(range.rowCount), range.startRow > 0, range.startRow - 1 <= sheet.rowCount else {
            throw MCPToolFailure("invalid_arguments", "Request 1–20 different columns and 1–100 rows within the worksheet.")
        }
        let columns = try range.columns.map { id in
            guard let column = sheet.visibleColumns.first(where: { $0.id == id }) else {
                throw MCPToolFailure("unknown_column", "A requested column is not visible on the worksheet.")
            }
            return column
        }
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

    private func run(_ arguments: Analysis, project original: SigmaProject, sheet: Worksheet) async throws
        -> MCPToolResult {
        if let saved = completed[arguments.requestId] {
            guard saved.arguments == arguments else {
                throw MCPToolFailure("request_id_conflict", "Use a different requestId for changed arguments.")
            }
            return saved.result
        }
        guard !running else { throw MCPToolFailure("busy", "Another analysis is in progress.") }
        // shortcut: one in-memory replay history per grant, persist it before supporting replay across grants.
        guard completed.count < 256 else {
            throw MCPToolFailure("grant_limit", "The grant has reached its analysis limit. Create a new grant.")
        }
        guard arguments.expectedRevision == revision else { throw MCPToolFailure.revision }
        guard arguments.method == "one_sample_t" else {
            throw MCPToolFailure("unsupported_analysis", "Use a method returned by list_analyses.")
        }
        let confidence = arguments.confidence ?? 0.95
        let alternative: Int
        switch arguments.alternative ?? "two_sided" {
        case "two_sided": alternative = 0
        case "less": alternative = -1
        case "greater": alternative = 1
        default: throw MCPToolFailure("invalid_arguments", "Use two_sided, less or greater.")
        }
        guard arguments.nullMean.isFinite, confidence > 0, confidence < 1,
              (1...100).contains(arguments.requestId.utf8.count),
              arguments.column.range(of: #"\AC[1-9][0-9]*\z"#, options: .regularExpression) != nil,
              sheet.visibleColumns.contains(where: { $0.kind == .numeric && $0.id == arguments.column }) else {
            throw MCPToolFailure("invalid_arguments", "Use a visible numeric column, finite nullMean and valid confidence.")
        }
        running = true
        defer { running = false }
        let command = """
            ONET \(arguments.column);
            TEST \(arguments.nullMean);
            CONFIDENCE \(confidence * 100);
            ALTERNATIVE \(alternative).
            """
        let execution = try await SessionCommands.executeInBackground(command, workbook: original.workbook, sheetID: sheetID)
        try Task.checkCancellation()
        _ = try snapshot()
        guard arguments.expectedRevision == revision else { throw MCPToolFailure.revision }
        guard execution.issue == nil, execution.reports.count == 1, let report = execution.reports.first else {
            throw MCPToolFailure("analysis_failed", execution.issue ?? "The analysis did not produce a report.")
        }
        let resultRevision = UUID()
        let metrics = report.metrics.filter { $0.value.isFinite }
        let values = Dictionary(metrics.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        let tables: [[String: Any]] = (report.minitabTables ?? []).map { table in
            ["section": table.section.map { $0 as Any } ?? NSNull(),
             "title": table.title.map { $0 as Any } ?? NSNull(),
             "headers": table.headers, "rows": table.rows.map { $0.map(Self.jsonValue) }]
        }
        let result = try MCPToolResult.success([
            "projectId": projectID.uuidString, "sheetId": sheetID, "resultId": report.id.uuidString,
            "method": arguments.method, "column": arguments.column, "title": report.title,
            "inputRevision": arguments.expectedRevision.uuidString, "revision": resultRevision.uuidString,
            "count": values["Наблюдения (N)"].map { $0 as Any } ?? NSNull(),
            "mean": values["Оценка"].map { $0 as Any } ?? NSNull(),
            "pValue": values["p-value"].map { $0 as Any } ?? NSNull(),
            "lower": values["Нижняя граница ДИ"].map { $0 as Any } ?? NSNull(),
            "upper": values["Верхняя граница ДИ"].map { $0 as Any } ?? NSNull(),
            "parameters": report.parameters, "metrics": metrics.map { ["name": $0.name, "value": $0.value] },
            "tables": tables, "warnings": [String]()
        ])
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
        previous = project()?.1
        revision = resultRevision
        completed[arguments.requestId] = Completed(arguments: arguments, result: result)
        resultRequests[report.id] = arguments.requestId
        return result
    }
}
