import Foundation

public struct ApplicationPreferences: Codable, Equatable, Sendable {
    public var fileDirectory: String?
    public var macroDirectory: String?
    public var automaticFormulas: Bool?
    public var calculateBeforeSaving: Bool?
    public var textImport = DelimitedWorkbook.Options()
    public var descriptiveMetrics: Set<DescriptiveStatistics.Metric>?

    public init() {}

    fileprivate mutating func apply(_ options: Self) {
        fileDirectory = options.fileDirectory ?? fileDirectory
        macroDirectory = options.macroDirectory ?? macroDirectory
        automaticFormulas = options.automaticFormulas ?? automaticFormulas
        calculateBeforeSaving = options.calculateBeforeSaving ?? calculateBeforeSaving
        descriptiveMetrics = options.descriptiveMetrics ?? descriptiveMetrics
        textImport.apply(options.textImport)
    }

    fileprivate func validate() throws {
        guard descriptiveMetrics?.isEmpty != true else {
            throw SigmaError.invalid("Выберите хотя бы один показатель описательной статистики.")
        }
        try textImport.validate()
    }
}

public struct PreferenceProfiles: Codable, Equatable, Sendable {
    public struct Profile: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public fileprivate(set) var name: String
        public fileprivate(set) var options: ApplicationPreferences
    }

    private struct Export: Codable {
        let version: Int
        let name: String
        let options: ApplicationPreferences
    }

    public private(set) var profiles: [Profile] = []
    public private(set) var activeIDs: [UUID] = []

    public init() {}

    public var active: [Profile] {
        activeIDs.compactMap { id in profiles.first { $0.id == id } }
    }

    public var available: [Profile] { profiles.filter { !activeIDs.contains($0.id) } }

    public var effective: ApplicationPreferences {
        active.reversed().reduce(into: ApplicationPreferences()) { result, profile in result.apply(profile.options) }
    }

    @discardableResult
    public mutating func add(_ name: String, options: ApplicationPreferences? = nil) throws -> UUID {
        let name = try checkedName(name)
        let options = options ?? effective
        try options.validate()
        let id = UUID()
        profiles.append(Profile(id: id, name: name, options: options))
        return id
    }

    public mutating func rename(_ id: UUID, to name: String) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = try checkedName(name, excluding: id)
    }

    public mutating func activate(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }), !activeIDs.contains(id) else { return }
        activeIDs.append(id)
    }

    public mutating func deactivate(_ id: UUID) { activeIDs.removeAll { $0 == id } }

    public mutating func move(_ id: UUID, by offset: Int) {
        guard offset == -1 || offset == 1, let index = activeIDs.firstIndex(of: id),
              activeIDs.indices.contains(index + offset) else { return }
        activeIDs.swapAt(index, index + offset)
    }

    public mutating func removeAvailable(_ id: UUID) {
        guard !activeIDs.contains(id) else { return }
        profiles.removeAll { $0.id == id }
    }

    public mutating func applyOptions(_ edits: ApplicationPreferences) throws {
        guard edits != ApplicationPreferences() else { return }
        if let id = activeIDs.first, let index = profiles.firstIndex(where: { $0.id == id }) {
            var updated = profiles[index].options
            updated.apply(edits)
            try updated.validate()
            profiles[index].options = updated
        } else {
            let root = "Мой профиль"
            var name = root
            var suffix = 2
            while profiles.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                name = "\(root) \(suffix)"
                suffix += 1
            }
            let id = try add(name, options: edits)
            activate(id)
        }
    }

    public func encodedForStorage() throws -> Data {
        // A delimiter and a quote character can come from different active profiles.
        try effective.validate()
        return try JSONEncoder().encode(self)
    }

    public func exportProfile(_ id: UUID) throws -> Data {
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw SigmaError.invalid("Профиль не найден.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Export(version: 1, name: profile.name, options: profile.options))
    }

    @discardableResult
    public mutating func importProfile(_ data: Data) throws -> UUID {
        let profile = try JSONDecoder().decode(Export.self, from: data)
        guard profile.version == 1 else { throw SigmaError.invalid("Версия файла профиля не поддерживается.") }
        return try add(profile.name, options: profile.options)
    }

    private func checkedName(_ name: String, excluding id: UUID? = nil) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("$$"), !name.contains(where: \.isNewline) else {
            throw SigmaError.invalid("Введите название профиля в одну строку. Названия с $$ зарезервированы.")
        }
        guard !profiles.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw SigmaError.invalid("Профиль с таким названием уже существует.")
        }
        return name
    }
}
