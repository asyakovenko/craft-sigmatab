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
        source.isFileURL && source.baseURL == nil && ["", "localhost"].contains(source.host?.lowercased() ?? "")
            && (1...2_048).contains(anchor) && (1...32).contains(priority)
    }
}
