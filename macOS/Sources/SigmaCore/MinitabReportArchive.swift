import Foundation

enum MinitabReportArchive {
    struct Link: Decodable {
        let Id: UUID?
        let Title: String?
        let Uri: String?
        let Note: String?

        private enum CodingKeys: String, CodingKey { case Id, Title, Uri, Note }

        init(from decoder: any Decoder) throws {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            Id = try? fields?.decode(UUID.self, forKey: .Id)
            Title = try? fields?.decode(String.self, forKey: .Title)
            Uri = try? fields?.decode(String.self, forKey: .Uri)
            Note = try? fields?.decode(String.self, forKey: .Note)
        }
    }

    private enum ItemType: Int, Decodable {
        case collection, outputReference, annotation
    }

    private struct Item: Decodable {
        let Id: UUID
        let ItemType: MinitabReportArchive.ItemType
        let PropertyBag: [String: String]?
        let Layout: Int?
        let Uri: String?

        var commandID: UUID? { PropertyBag?["command_id"].flatMap(UUID.init(uuidString:)) }
        var outputID: String? { PropertyBag?["output_id"].flatMap(UUID.init(uuidString:)).map { $0.uuidString.lowercased() } }
    }

    private struct Container: Decodable { let Items: [Item] }

    private static let entities = [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("'", "&#39;")]

    static func read(_ link: Link, outputs: [UUID: [String]], read: (String) throws -> Data) throws -> SigmaProject.Report {
        guard let id = link.Id, let title = link.Title, let uri = link.Uri, link.Note?.isEmpty != false else {
            throw WorkbookReading.archiveError
        }
        let path = try WorkbookReading.archiveKey(uri + ".json")
        guard path.wholeMatch(of: #/reports\/[0-9]+\/report\.json/#) != nil else { throw WorkbookReading.archiveError }
        let root = try JSONDecoder().decode(Container.self, from: read(path))
        let prefix = String(path.dropLast("/report.json".count))
        var seen = Set<String>()
        var items: [SigmaProject.Report.Item] = []
        for row in root.Items {
            guard row.ItemType == .collection, row.Layout == 0, row.PropertyBag?.isEmpty != false, let uri = row.Uri else {
                throw WorkbookReading.archiveError
            }
            let rowPath = try WorkbookReading.archiveKey(uri + ".json")
            guard rowPath.hasPrefix(prefix), rowPath.dropFirst(prefix.count).wholeMatch(of: #/\/reportitems\/[0-9]+\/item\.json/#) != nil,
                  seen.insert(rowPath).inserted else { throw WorkbookReading.archiveError }
            let decoded = try JSONDecoder().decode(Container.self, from: read(rowPath))
            guard let first = decoded.Items.first else { throw WorkbookReading.archiveError }
            if decoded.Items.count == 1, first.ItemType == .annotation {
                items.append(.init(.text(try plainText(first)), id: first.Id))
                continue
            }
            let references = decoded.Items.prefix { $0.ItemType == .outputReference }
            let rest = decoded.Items.dropFirst(references.count)
            guard !references.isEmpty, rest.count <= 1,
                  let command = first.commandID, let expected = outputs[command],
                  references.allSatisfy({ $0.PropertyBag?.count == 2 && $0.commandID == command }),
                  references.compactMap(\.outputID) == expected,
                  expected.count == references.count else { throw WorkbookReading.archiveError }
            let caption = try rest.first.map(plainText) ?? ""
            items.append(.init(.analysis(runID: command, caption: caption), id: first.Id))
        }
        guard Set(items.map(\.id)).count == items.count else { throw WorkbookReading.archiveError }
        return .init(title: title, items: items, id: id)
    }

    static func write(_ reports: [SigmaProject.Report], outputs: [UUID: [String]])
        throws -> (links: [[String: Any]], documents: [(String, [String: Any])]) {
        guard Set(reports.map(\.id)).count == reports.count else { throw WorkbookReading.archiveError }
        var links: [[String: Any]] = []
        var documents: [(String, [String: Any])] = []
        for (reportIndex, report) in reports.enumerated() {
            guard Set(report.items.map(\.id)).count == report.items.count else { throw WorkbookReading.archiveError }
            let prefix = "/reports/\(reportIndex + 1)"
            let uri = prefix + "/report"
            links.append(["Id": key(report.id), "Title": report.title, "Note": "", "Executed": "", "Uri": uri])
            var rows: [[String: Any]] = []
            for (index, item) in report.items.enumerated() {
                let uri = prefix + "/reportitems/\(index + 1)/item"
                rows.append(["Id": key(UUID()), "PropertyBag": [:], "ItemType": ItemType.collection.rawValue,
                             "Layout": 0, "Uri": uri])
                var items: [[String: Any]]
                switch item.content {
                case .text(let text):
                    items = [annotation(text, id: item.id)]
                case .analysis(let runID, let caption):
                    guard let ids = outputs[runID], !ids.isEmpty, Set(ids).count == ids.count else {
                        throw SigmaError.invalid("В отчёте «\(report.title)» есть результат, для которого отсутствует представление MPX.")
                    }
                    items = ids.enumerated().map { offset, id in
                        ["Id": key(offset == 0 ? item.id : UUID()), "ItemType": ItemType.outputReference.rawValue,
                         "PropertyBag": ["command_id": key(runID), "output_id": id]]
                    }
                    if !caption.isEmpty { items.append(annotation(caption, id: UUID())) }
                }
                documents.append((uri + ".json", ["Items": items]))
            }
            documents.append((uri + ".json", ["Items": rows]))
        }
        return (links, documents)
    }

    private static func annotation(_ text: String, id: UUID) -> [String: Any] {
        let markup = "<p>" + entities.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            .replacingOccurrences(of: "\n", with: "<br/>") + "</p>"
        return ["Id": key(id), "ItemType": ItemType.annotation.rawValue, "PropertyBag": ["annotation_info": markup]]
    }

    private static func plainText(_ item: Item) throws -> String {
        guard item.ItemType == .annotation, item.PropertyBag?.count == 1, let source = item.PropertyBag?["annotation_info"] else {
            throw WorkbookReading.archiveError
        }
        var text = source.hasPrefix("<p>") && source.hasSuffix("</p>") ? String(source.dropFirst(3).dropLast(4)) : source
        text = text.replacingOccurrences(of: "<br/>", with: "\n").replacingOccurrences(of: "<br>", with: "\n")
        guard !text.contains("<") else { throw WorkbookReading.archiveError }
        return entities.reversed().reduce(text) { $0.replacingOccurrences(of: $1.1, with: $1.0) }
    }

    private static func key(_ uuid: UUID) -> String { uuid.uuidString.lowercased() }
}
