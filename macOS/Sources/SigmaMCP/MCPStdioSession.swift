import CoreFoundation
import Foundation

public actor MCPStdioSession {
    private enum State: Sendable {
        case new, awaitingInitialized, ready
    }

    private enum ID: Hashable {
        case text(String)
        case integer(Int64)

        init?(_ input: Any?) {
            if let value = input as? String {
                self = .text(value)
            } else if let value = input as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                      value.compare(NSNumber(value: value.int64Value)) == .orderedSame {
                self = .integer(value.int64Value)
            } else {
                return nil
            }
        }

        var value: Any {
            switch self {
            case .text(let value): value
            case .integer(let value): value
            }
        }
    }

    private struct Pending {
        let task: Task<Void, Never>
        let progressToken: ID?
        var cancelled = false
        var lastProgress = 0
    }

    private var state = State.new
    private var pending: [ID: Pending] = [:]
    private var closed = false
    private let serverVersion: String
    private let call: MCPToolHandler
    private let write: @Sendable (Data) throws -> Void
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    public init(serverVersion: String? = nil, call: @escaping MCPToolHandler, write: @escaping @Sendable (Data) throws -> Void) {
        self.serverVersion = serverVersion ?? "0.3.0"
        self.call = call
        self.write = write
    }

    public func receive(_ data: Data) {
        guard !closed else { return }
        emit(handleMessage(data))
    }

    public func close() async {
        closed = true
        let operations = pending.values.map(\.task)
        for task in operations { task.cancel() }
        for task in operations { await task.value }
    }

    private func emit(_ data: Data?) {
        guard !closed, let data else { return }
        do { try write(data) }
        catch {
            closed = true
            for request in pending.values { request.task.cancel() }
        }
    }

    private func handleMessage(_ data: Data) -> Data? {
        guard data.count <= 65_536, let object = try? JSONSerialization.jsonObject(with: data) else {
            return Self.error(-32700, "Parse error")
        }
        guard let message = object as? [String: Any], let method = message["method"] as? String,
              message["jsonrpc"] as? String == "2.0" else {
            return Self.error(-32600, "Invalid request")
        }
        guard let rawID = message["id"] else {
            if method == "notifications/initialized", state == .awaitingInitialized { state = .ready }
            if method == "notifications/cancelled", let params = message["params"] as? [String: Any],
               let id = ID(params["requestId"]), let request = pending[id] {
                pending[id]?.cancelled = true
                request.task.cancel()
            }
            return nil
        }
        guard let id = ID(rawID) else { return Self.error(-32600, "Invalid request id") }
        guard pending[id] == nil else { return Self.error(-32600, "Request id is already in use") }
        if method == "ping" { return Self.response(id.value, [:]) }
        let params = message["params"] as? [String: Any]
        if method == "initialize" {
            guard state == .new, let version = params?["protocolVersion"] as? String,
                  params?["capabilities"] is [String: Any],
                  let clientInfo = params?["clientInfo"] as? [String: Any],
                  clientInfo["name"] is String, clientInfo["version"] is String else {
                return Self.error(-32602, "Invalid initialize request", id: id.value)
            }
            state = .awaitingInitialized
            return Self.response(id.value, [
                "protocolVersion": Self.versions.contains(version) ? version : Self.versions[0],
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": ["name": "craft-sigmatab", "version": serverVersion]
            ])
        }
        guard state == .ready else { return Self.error(-32002, "Server not initialized", id: id.value) }
        switch method {
        case "tools/list":
            return Self.response(id.value, ["tools": Self.tools])
        case "tools/call":
            guard let name = params?["name"] as? String,
                  let tool = Self.tools.first(where: { $0["name"] as? String == name }),
                  params?["arguments"] == nil || params?["arguments"] is [String: Any] else {
                return Self.error(-32602, "Unknown tool or invalid arguments", id: id.value)
            }
            let arguments = params?["arguments"] as? [String: Any] ?? [:]
            let schema = tool["inputSchema"] as? [String: Any]
            let supportedKeys = (schema?["properties"] as? [String: Any])?.keys.map { $0 } ?? []
            guard Set(arguments.keys).isSubset(of: supportedKeys),
                  let body = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]) else {
                return Self.error(-32602, "Invalid arguments", id: id.value)
            }
            guard pending.count < 16 else { return Self.error(-32000, "Too many active requests", id: id.value) }
            let metadata = params?["_meta"] as? [String: Any]
            let token = ID(metadata?["progressToken"])
            if let token, pending.values.contains(where: { $0.progressToken == token && !$0.cancelled }) {
                return Self.error(-32602, "Progress token is already in use", id: id.value)
            }
            let request = MCPToolCall(name: name, arguments: body)
            let task = Task {
                let result = await call(request) { stage in
                    try Task.checkCancellation()
                    await self.report(stage, for: id)
                }
                finish(result, id: id)
            }
            pending[id] = Pending(task: task, progressToken: token)
            return nil
        default:
            return Self.error(-32601, "Method not found", id: id.value)
        }
    }

    private func report(_ stage: MCPProgress, for id: ID) {
        guard let current = pending[id], !current.cancelled, let token = current.progressToken,
              stage.progress > current.lastProgress, stage.progress <= stage.total else { return }
        pending[id]?.lastProgress = stage.progress
        let packet: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/progress",
                                     "params": ["progressToken": token.value, "progress": stage.progress,
                                                "total": stage.total, "message": stage.message]]
        emit(try? JSONSerialization.data(withJSONObject: packet, options: [.sortedKeys]))
    }

    private func finish(_ result: MCPToolResult, id: ID) {
        guard let request = pending.removeValue(forKey: id), !request.cancelled else { return }
        let structured = (try? JSONSerialization.jsonObject(with: result.body)) as? [String: Any] ?? [:]
        emit(Self.response(id.value, [
            "content": [["type": "text", "text": String(decoding: result.body, as: UTF8.self)]],
            "structuredContent": structured, "isError": result.isError
        ]))
    }

    private static func response(_ id: Any, _ result: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": result], options: [.sortedKeys])
    }

    private static func error(_ code: Int, _ message: String, id: Any = NSNull()) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id,
                                                     "error": ["code": code, "message": message]], options: [.sortedKeys])
    }

    private static var tools: [[String: Any]] {
        let uuid: [String: Any] = ["type": "string", "format": "uuid"]
        let sheet: [String: Any] = ["type": "integer"]
        let text: [String: Any] = ["type": "string"]
        let request: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 100]
        let cell: [String: Any] = [
            "type": "object", "properties": ["row": ["type": "integer", "minimum": 1],
                                             "column": text, "value": ["type": ["number", "string", "null"]]],
            "required": ["row", "column", "value"], "additionalProperties": false
        ]
        return [
            tool("list_projects", "List the open project shared by the user.", [:], []),
            tool("describe_project", "Describe the authorized worksheet, its visible columns and the current revision. For dateSerial, dateDisplay distinguishes date, dateTime, time, elapsedMinutes and elapsedHours. Values are in days, with calendar dates relative to 1899-12-30.",
                 ["projectId": uuid], ["projectId"]),
            tool("read_range", "Read visible columns from consecutive rows. Rows start at 1. Date serials are numeric and missing cells are null.",
                 ["projectId": uuid, "sheetId": sheet, "columns": ["type": "array", "items": text, "minItems": 1, "maxItems": 20],
                  "startRow": ["type": "integer", "minimum": 1], "rowCount": ["type": "integer", "minimum": 1, "maximum": 100]],
                 ["projectId", "sheetId", "columns", "startRow", "rowCount"]),
            tool("list_analyses", "List analysis methods allowed by the grant.", ["projectId": uuid], ["projectId"]),
            tool("run_analysis", "Add an analysis report to the open project. Use list_analyses for grants. one_sample_t requires nullMean; gage_run_chart requires partColumn and operatorColumn. Reuse requestId only for an identical retry.",
                 ["projectId": uuid, "sheetId": sheet,
                  "method": ["type": "string", "enum": MCPAnalysisMethod.allCases.map(\.rawValue)],
                  "column": ["type": "string", "description": "Visible numeric measurement column ID, such as C3."],
                  "nullMean": ["type": "number"], "expectedRevision": uuid, "requestId": request,
                  "confidence": ["type": "number", "exclusiveMinimum": 0, "exclusiveMaximum": 1, "default": 0.95],
                  "alternative": ["type": "string", "enum": ["two_sided", "less", "greater"], "default": "two_sided"],
                  "partColumn": ["type": "string", "description": "Visible part column ID for Gage Run Chart."],
                  "operatorColumn": ["type": "string", "description": "Visible operator column ID for Gage Run Chart."],
                  "trialColumn": ["type": "string", "description": "Optional visible numeric trial column ID for Gage Run Chart."],
                  "historicalMean": ["type": "number", "description": "Optional reference line for Gage Run Chart."]],
                 ["projectId", "sheetId", "method", "column", "expectedRevision", "requestId"], writes: true),
            tool("get_result", "Read a report generated through this grant by its resultId.",
                 ["projectId": uuid, "resultId": uuid], ["projectId", "resultId"]),
            tool("update_cells", "Apply up to 100 edits as one undoable operation. Rows start at 1. Null clears a cell.",
                 ["projectId": uuid, "sheetId": sheet, "expectedRevision": uuid, "requestId": request,
                  "cells": ["type": "array", "minItems": 1, "maxItems": 100, "items": cell]],
                 ["projectId", "sheetId", "expectedRevision", "requestId", "cells"], writes: true, replaces: true),
            tool("export_copy", "Save a new copy in the folder chosen by the owner. Supply a file name without an extension.",
                 ["projectId": uuid, "expectedRevision": uuid, "requestId": request,
                  "format": ["type": "string", "enum": ["sigmatab", "mpx", "mwx"]],
                  "name": text], ["projectId", "expectedRevision", "requestId", "format", "name"], writes: true)
        ]
    }

    private static func tool(_ name: String, _ description: String, _ properties: [String: Any],
                             _ required: [String], writes: Bool = false, replaces: Bool = false) -> [String: Any] {
        ["name": name, "description": description,
         "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false],
         "annotations": ["readOnlyHint": !writes, "destructiveHint": replaces, "openWorldHint": false]]
    }
}
