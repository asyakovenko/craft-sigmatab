import Foundation

enum RepositoryFile: Sendable {
    case project
    case worksheet

    var title: String {
        switch self {
        case .project: "Открыть проект из хранилища"
        case .worksheet: "Открыть лист из хранилища"
        }
    }

    var extensions: [String] {
        switch self {
        case .project: ["sigmatab", "mpx", "mpj"]
        case .worksheet: ["mwx", "mtw", "xlsx", "csv", "tsv", "txt", "dat"]
        }
    }

    static func read<Value>(_ url: URL, coordinated: Bool, _ read: (URL) throws -> Value) throws -> Value {
        guard coordinated else { return try read(url) }

        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Value, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { resolved in
            result = Result { try read(resolved) }
        }
        if let result { return try result.get() }
        throw coordinationError ?? CocoaError(.fileReadUnknown)
    }
}
