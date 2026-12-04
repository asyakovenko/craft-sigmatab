import CoreFoundation
import Foundation

public struct MCPStdioSession: Sendable {
    private enum State: Sendable {
        case new, awaitingInitialized, ready
    }

    private var state = State.new
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    public init() {}

    public mutating func receive(_ data: Data, call: @Sendable (MCPToolCall) async -> MCPToolResult) async -> Data? {
        guard data.count <= 65_536, let object = try? JSONSerialization.jsonObject(with: data) else {
            return Self.error(-32700, "Parse error")
        }
        guard let message = object as? [String: Any], let method = message["method"] as? String,
              message["jsonrpc"] as? String == "2.0" else {
            return Self.error(-32600, "Invalid request")
        }
        guard let id = message["id"] else {
            if method == "notifications/initialized", state == .awaitingInitialized { state = .ready }
            return nil
        }
        if !(id is String) {
            guard let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite, number.doubleValue.rounded(.towardZero) == number.doubleValue else {
                return Self.error(-32600, "Invalid request id")
            }
        }
        if method == "ping" { return Self.response(id, [:]) }
        let params = message["params"] as? [String: Any]
        if method == "initialize" {
            guard state == .new, let version = params?["protocolVersion"] as? String,
                  params?["capabilities"] is [String: Any],
                  let clientInfo = params?["clientInfo"] as? [String: Any],
                  clientInfo["name"] is String, clientInfo["version"] is String else {
                return Self.error(-32602, "Invalid initialize request", id: id)
            }
            state = .awaitingInitialized
            return Self.response(id, [
                "protocolVersion": Self.versions.contains(version) ? version : Self.versions[0],
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": ["name": "craft-sigmatab", "version": "0.2.0"]
            ])
        }
        guard state == .ready else { return Self.error(-32002, "Server not initialized", id: id) }
        switch method {
        case "tools/list":
            return Self.response(id, ["tools": Self.tools])
        case "tools/call":
            guard let name = params?["name"] as? String,
                  let tool = Self.tools.first(where: { $0["name"] as? String == name }),
                  params?["arguments"] == nil || params?["arguments"] is [String: Any] else {
                return Self.error(-32602, "Unknown tool or invalid arguments", id: id)
            }
            let arguments = params?["arguments"] as? [String: Any] ?? [:]
            let schema = tool["inputSchema"] as? [String: Any]
            let supportedKeys = (schema?["properties"] as? [String: Any])?.keys.map { $0 } ?? []
            guard Set(arguments.keys).isSubset(of: supportedKeys),
                  let body = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]) else {
                return Self.error(-32602, "Invalid arguments", id: id)
            }
            let result = await call(MCPToolCall(name: name, arguments: body))
            let structured = (try? JSONSerialization.jsonObject(with: result.body)) as? [String: Any] ?? [:]
            return Self.response(id, [
                "content": [["type": "text", "text": String(decoding: result.body, as: UTF8.self)]],
                "structuredContent": structured, "isError": result.isError
            ])
        default:
            return Self.error(-32601, "Method not found", id: id)
        }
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
            tool("describe_project", "Describe the authorized worksheet, its columns and the current revision.",
                 ["projectId": uuid], ["projectId"]),
            tool("read_range", "Read visible columns from consecutive rows. Rows start at 1. Date serials are numeric and missing cells are null.",
                 ["projectId": uuid, "sheetId": sheet, "columns": ["type": "array", "items": text, "minItems": 1, "maxItems": 20],
                  "startRow": ["type": "integer", "minimum": 1], "rowCount": ["type": "integer", "minimum": 1, "maximum": 100]],
                 ["projectId", "sheetId", "columns", "startRow", "rowCount"]),
            tool("list_analyses", "List analysis methods allowed by the grant.", ["projectId": uuid], ["projectId"]),
            tool("run_analysis", "Run a one-sample t-test and add a report to the open project. Reuse requestId only for an identical retry.",
                 ["projectId": uuid, "sheetId": sheet, "method": ["type": "string", "enum": ["one_sample_t"]],
                  "column": text, "nullMean": ["type": "number"], "expectedRevision": uuid,
                  "requestId": request,
                  "confidence": ["type": "number", "exclusiveMinimum": 0, "exclusiveMaximum": 1, "default": 0.95],
                  "alternative": ["type": "string", "enum": ["two_sided", "less", "greater"], "default": "two_sided"]],
                 ["projectId", "sheetId", "method", "column", "nullMean", "expectedRevision", "requestId"], writes: true),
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
