import CoreFoundation
import Foundation

public actor MCPStdioSession {
    package static let maxRequestBytes = 65_536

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

    private let tools = MCPStdioSession.makeTools()
    package static let argumentNames: [String: Set<String>] = makeTools().reduce(into: [:]) { index, tool in
        guard let name = tool["name"] as? String, let schema = tool["inputSchema"] as? [String: Any],
              let properties = schema["properties"] as? [String: Any] else { return }
        index[name] = Set(properties.keys)
    }
    private var state = State.new
    private var pending: [ID: Pending] = [:]
    private var closed = false
    private let serverInfo: [String: String]
    private let call: MCPToolHandler
    private let write: @Sendable (Data) throws -> Void
    private static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let modernVersion = "2026-07-28"
    private static let supportedVersions = [modernVersion] + legacyVersions

    public init(serverVersion: String? = nil, call: @escaping MCPToolHandler, write: @escaping @Sendable (Data) throws -> Void) {
        self.serverInfo = ["name": "craft-sigmatab", "version": serverVersion ?? "0.0.0-dev"]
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
        // Raw NUL is invalid in UTF-8 JSON. Without this check Foundation also accepts UTF-16/32.
        guard data.count <= Self.maxRequestBytes, !data.contains(0), String(data: data, encoding: .utf8) != nil,
              let object = try? JSONSerialization.jsonObject(with: data) else {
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
        let params = message["params"] as? [String: Any]
        let metadata = params?["_meta"] as? [String: Any]
        let version = metadata?["io.modelcontextprotocol/protocolVersion"]
        let capabilities = metadata?["io.modelcontextprotocol/clientCapabilities"]
        // Only initialize establishes legacy state. Modern metadata belongs to this request alone.
        let modern = version != nil || capabilities != nil || method == "server/discover"
            || (state == .new && method != "initialize" && method != "ping")
        if modern {
            guard let requested = version as? String, capabilities is [String: Any] else {
                return Self.error(-32602, "Supply protocolVersion and clientCapabilities in params._meta.", id: id.value)
            }
            guard requested == Self.modernVersion else {
                return Self.error(-32022, "Unsupported protocol version", id: id.value,
                                  data: ["requested": requested, "supported": Self.supportedVersions])
            }
        } else if method == "ping" {
            return response(id.value, [:])
        } else if method == "initialize" {
            guard state == .new, let version = params?["protocolVersion"] as? String,
                  params?["capabilities"] is [String: Any],
                  let clientInfo = params?["clientInfo"] as? [String: Any],
                  clientInfo["name"] is String, clientInfo["version"] is String else {
                return Self.error(-32602, "Invalid initialize request", id: id.value)
            }
            state = .awaitingInitialized
            return response(id.value, [
                "protocolVersion": Self.legacyVersions.contains(version) ? version : Self.legacyVersions[0],
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": serverInfo
            ])
        }
        guard modern || state == .ready else { return Self.error(-32002, "Server not initialized", id: id.value) }
        switch method {
        case "server/discover":
            return response(id.value, ["supportedVersions": Self.supportedVersions,
                                       "capabilities": ["tools": [:] as [String: Any]]], modern: true, cacheable: true)
        case "tools/list":
            return response(id.value, ["tools": tools], modern: modern, cacheable: true)
        case "tools/call":
            guard let name = params?["name"] as? String,
                  let supportedKeys = Self.argumentNames[name],
                  params?["arguments"] == nil || params?["arguments"] is [String: Any] else {
                return Self.error(-32602, "Unknown tool or invalid arguments", id: id.value)
            }
            let arguments = params?["arguments"] as? [String: Any] ?? [:]
            guard arguments.keys.allSatisfy(supportedKeys.contains),
                  let body = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]) else {
                return Self.error(-32602, "Invalid arguments", id: id.value)
            }
            guard pending.count < 16 else { return Self.error(-32000, "Too many active requests", id: id.value) }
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
                finish(result, id: id, modern: modern)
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

    private func finish(_ result: MCPToolResult, id: ID, modern: Bool) {
        guard let request = pending.removeValue(forKey: id), !request.cancelled else { return }
        let structured = (try? JSONSerialization.jsonObject(with: result.body)) as? [String: Any] ?? [:]
        emit(response(id.value, [
            "content": [["type": "text", "text": String(decoding: result.body, as: UTF8.self)]],
            "structuredContent": structured, "isError": result.isError
        ], modern: modern))
    }

    private func response(_ id: Any, _ result: [String: Any], modern: Bool = false, cacheable: Bool = false) -> Data? {
        var body = result
        if modern {
            body["resultType"] = "complete"
            body["_meta"] = ["io.modelcontextprotocol/serverInfo": serverInfo]
            if cacheable {
                body["ttlMs"] = 300_000
                body["cacheScope"] = "private"
            }
        }
        return try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": body], options: [.sortedKeys])
    }

    private static func error(_ code: Int, _ message: String, id: Any = NSNull(), data: [String: Any]? = nil) -> Data? {
        var error: [String: Any] = ["code": code, "message": message]
        error["data"] = data
        return try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "error": error], options: [.sortedKeys])
    }

    private static func makeTools() -> [[String: Any]] {
        let uuid: [String: Any] = ["type": "string", "format": "uuid"]
        let sheet: [String: Any] = ["type": "integer"]
        let text: [String: Any] = ["type": "string"]
        let request: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 100, "description": "1-100 UTF-8 bytes"]
        let columns: [String: Any] = ["type": "array", "items": text, "minItems": 1, "maxItems": 20]
        let cell: [String: Any] = [
            "type": "object", "properties": ["row": ["type": "integer", "minimum": 1],
                                             "column": text, "value": ["type": ["number", "string", "null"]]],
            "required": ["row", "column", "value"], "additionalProperties": false
        ]
        return [
            tool("list_projects", "Shared project ID, name.", [:], []),
            tool("describe_project", "Shared sheet, revision, permissions, visible columns. Page from 0 via nextOffset. Dates in days since 1899-12-30. Check dateDisplay.",
                 ["projectId": uuid, "columnOffset": ["type": "integer", "minimum": 0],
                  "columnLimit": ["type": "integer", "minimum": 1, "maximum": 50]], ["projectId"]),
            tool("profile_columns", "Counts, missing and numeric min/max without rows.",
                 ["projectId": uuid, "sheetId": sheet, "columns": columns], ["projectId", "sheetId", "columns"]),
            tool("read_range", "Visible rows from 1. Missing is null.",
                 ["projectId": uuid, "sheetId": sheet, "columns": columns,
                  "startRow": ["type": "integer", "minimum": 1], "rowCount": ["type": "integer", "minimum": 1, "maximum": 100]],
                 ["projectId", "sheetId", "columns", "startRow", "rowCount"]),
            tool("list_analyses", "Granted methods, optionally by ID.", ["projectId": uuid, "method": text], ["projectId"]),
            tool("run_analysis", "check validates, preview computes without saving, summary/full (default full) add a report. See list_analyses. Retry identical requestId only.",
                 ["projectId": uuid, "sheetId": sheet,
                  "mode": ["type": "string", "enum": ["check", "preview", "summary", "full"]],
                  "method": text, "xColumn": ["type": "string", "description": "Scatterplot X ID; column is Y."],
                  "column": ["type": "string", "description": "Visible numeric column ID."],
                  "nullMean": ["type": "number"], "expectedRevision": uuid, "requestId": request,
                  "confidence": ["type": "number", "exclusiveMinimum": 0, "exclusiveMaximum": 1, "default": 0.95],
                  "alternative": ["type": "string", "enum": ["two_sided", "less", "greater"], "default": "two_sided"],
                  "partColumn": ["type": "string", "description": "Gage part column ID."],
                  "operatorColumn": ["type": "string", "description": "Gage operator column ID."],
                  "trialColumn": ["type": "string", "description": "Numeric trial column ID."],
                  "historicalMean": ["type": "number", "description": "Gage reference line."]],
                 ["projectId", "sheetId", "method", "column", "expectedRevision", "requestId"], writes: true),
            tool("get_result", "Report from this grant.",
                 ["projectId": uuid, "resultId": uuid], ["projectId", "resultId"]),
            tool("update_cells", "One undoable batch. Rows from 1. Null clears a cell.",
                 ["projectId": uuid, "sheetId": sheet, "expectedRevision": uuid, "requestId": request,
                  "cells": ["type": "array", "minItems": 1, "maxItems": 100, "items": cell]],
                 ["projectId", "sheetId", "expectedRevision", "requestId", "cells"], writes: true, replaces: true),
            tool("export_copy", "Save a new copy in the granted folder. Omit extension.",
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
