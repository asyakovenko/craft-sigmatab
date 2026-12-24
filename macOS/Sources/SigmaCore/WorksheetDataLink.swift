import Foundation

public struct WorksheetDataLink: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var source: URL
    public var sourceSheet: String
    public var range: String
    public var anchor: Int
    public var mode: ExternalDataTransfer.Mode
    public var priority: Int
    public var enabled: Bool
    public var lastDigest: String?

    public init(id: UUID = UUID(), source: URL, sourceSheet: String = "", range: String = "",
                anchor: Int = 1, mode: ExternalDataTransfer.Mode = .replace,
                priority: Int = 16, enabled: Bool = true) {
        self.id = id
        self.source = source
        self.sourceSheet = sourceSheet
        self.range = range
        self.anchor = anchor
        self.mode = mode
        self.priority = priority
        self.enabled = enabled
    }

    public var hasValidDestination: Bool {
        guard source.isFileURL, source.baseURL == nil, ["", "localhost"].contains(source.host?.lowercased() ?? ""),
              (1...2_048).contains(anchor), (1...32).contains(priority) else { return false }
        // A paused link can be repaired later. A whole sheet needs the actual source width.
        guard enabled, source.pathExtension.lowercased() == "xlsx" else { return true }
        guard range.utf8.count <= 64 else { return false }
        if range.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let selection = try? ExternalDataTransfer.Selection(excelRange: range) else { return false }
        return selection.columns.count <= 2_049 - anchor
    }
}
