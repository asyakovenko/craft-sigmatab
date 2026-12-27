import Foundation

enum MinitabReportArchive {
    struct Outputs {
        let all: [String]
        var selected: [SigmaProject.Report.Item.Output: String] = [:]
        var boxplotTables: [Int: String] = [:]

        init(all: [String], objects: [MinitabProjectOutput.ReportObject], run: AnalysisRun) {
            self.all = all
            let tables = run.minitabTables ?? []
            let graphs = run.minitabGraphs ?? []
            for object in objects {
                switch object.content {
                case .table(let table):
                    if let index = tables.indices.first(where: { tables[$0] == table && selected[.table($0)] == nil }) {
                        selected[.table(index)] = object.id
                    }
                case .graph(let graph):
                    if let index = graphs.indices.first(where: {
                        selected[.graph($0)] == nil && (graphs[$0] == graph || Self.sameBoxplot(graphs[$0], graph))
                    }) {
                        selected[.graph(index)] = object.id
                    }
                }
            }
            // The graph and its table share one visible output in Minitab.
            if MinitabProjectOutput.GraphSummary.command(run) == "BOXPLOT" {
                for i in graphs.indices where tables.indices.contains(i) && tables[i].section == graphs[i].title
                    && tables[i].title == "Сводка по группам" {
                    boxplotTables[i] = selected[.table(i)]
                }
            }
        }

        private static func sameBoxplot(_ lhs: MinitabProjectGraph, _ rhs: MinitabProjectGraph) -> Bool {
            func normalized(_ graph: MinitabProjectGraph) -> MinitabProjectGraph? {
                guard let plots = graph.boxplots, !plots.isEmpty else { return nil }
                var copy = graph
                var normalizedPlots: [MinitabProjectGraph.Boxplot] = []
                for plot in plots {
                    var panels: [MinitabProjectGraph.Boxplot.Panel] = []
                    for panel in plot.panels {
                        var groups: [MinitabProjectGraph.Boxplot.Group] = []
                        for group in panel.groups {
                            guard group.count == 0 || group.observations != nil else { return nil }
                            let summary = group.summary.map { box in
                                BoxPlotSummary(low: box.low, lowerQuartile: box.lowerQuartile, median: box.median,
                                               upperQuartile: box.upperQuartile, high: box.high, outliers: box.outliers.sorted())
                            }
                            groups.append(.init(label: group.label, count: group.count, summary: summary, mean: group.mean,
                                                confidenceInterval: group.confidenceInterval, observations: group.observations))
                        }
                        panels.append(.init(label: panel.label, groups: groups))
                    }
                    normalizedPlots.append(.init(categoryAxis: plot.categoryAxis, valueAxis: plot.valueAxis, panels: panels,
                        showsMeanSymbols: plot.showsMeanSymbols, connectsMeans: plot.connectsMeans, valueRange: plot.valueRange,
                        valueDateDisplay: plot.valueDateDisplay, panelLayout: plot.panelLayout))
                }
                copy.boxplots = normalizedPlots
                return copy
            }
            guard let left = normalized(lhs), let right = normalized(rhs) else { return false }
            return left == right
        }
    }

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

    static func read(_ link: Link, outputs: [UUID: Outputs], singleSelections: Set<UUID> = [], graphSelections: Set<UUID> = [],
                     read: (String) throws -> Data) throws -> SigmaProject.Report {
        guard let id = link.Id, let title = link.Title, let uri = link.Uri, link.Note?.isEmpty != false else {
            throw WorkbookReading.archiveError
        }
        let path = try WorkbookReading.archiveKey(uri + ".json")
        guard path.wholeMatch(of: #/reports\/[0-9]+\/report\.json/#) != nil else { throw WorkbookReading.archiveError }
        let root = try JSONDecoder().decode(Container.self, from: read(path))
        let prefix = String(path.dropLast("/report.json".count))
        var seen = Set<String>()
        var matchedSelections = Set<UUID>()
        var matchedGraphs = Set<UUID>()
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
                guard !singleSelections.contains(first.Id) else { throw WorkbookReading.archiveError }
                items.append(.init(.text(try plainText(first)), id: first.Id))
                continue
            }
            let references = decoded.Items.prefix { $0.ItemType == .outputReference }
            let rest = decoded.Items.dropFirst(references.count)
            let ids = references.compactMap(\.outputID)
            guard !references.isEmpty, rest.count <= 1,
                  let command = first.commandID, let expected = outputs[command],
                  references.allSatisfy({ $0.PropertyBag?.count == 2 && $0.commandID == command }),
                  ids.count == references.count else { throw WorkbookReading.archiveError }
            let caption = try rest.first.map(plainText) ?? ""
            if graphSelections.contains(first.Id) {
                guard ids.count == 1, let index = expected.boxplotTables.first(where: { $0.value == ids[0] })?.key else {
                    throw WorkbookReading.archiveError
                }
                matchedGraphs.insert(first.Id)
                items.append(.init(.output(runID: command, selection: .graph(index), caption: caption), id: first.Id))
            } else if singleSelections.contains(first.Id) {
                guard ids.count == 1, ids == expected.all,
                      let selection = expected.selected.first(where: { $0.value == ids[0] })?.key else {
                    throw WorkbookReading.archiveError
                }
                matchedSelections.insert(first.Id)
                items.append(.init(.output(runID: command, selection: selection, caption: caption), id: first.Id))
            } else if ids == expected.all {
                items.append(.init(.analysis(runID: command, caption: caption), id: first.Id))
            } else if ids.count == 1, let selection = expected.selected.first(where: { $0.value == ids[0] })?.key {
                items.append(.init(.output(runID: command, selection: selection, caption: caption), id: first.Id))
            } else {
                throw WorkbookReading.archiveError
            }
        }
        guard Set(items.map(\.id)).count == items.count, matchedSelections == singleSelections,
              matchedGraphs == graphSelections else { throw WorkbookReading.archiveError }
        return .init(title: title, items: items, id: id)
    }

    static func write(_ reports: [SigmaProject.Report], outputs: [UUID: Outputs])
        throws -> (links: [[String: Any]], documents: [(String, [String: Any])], singleSelections: [String: [String]],
                   graphSelections: [String: [String]]) {
        guard Set(reports.map(\.id)).count == reports.count else { throw WorkbookReading.archiveError }
        var links: [[String: Any]] = []
        var documents: [(String, [String: Any])] = []
        var singleSelections: [String: [String]] = [:]
        var graphSelections: [String: [String]] = [:]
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
                let items: [[String: Any]]
                switch item.content {
                case .text(let text):
                    items = [annotation(text, id: item.id)]
                case .analysis(let runID, let caption):
                    items = try references(outputs[runID]?.all, runID: runID, item: item.id, caption: caption, title: report.title)
                case .output(let runID, let selection, let caption):
                    guard selection != .figure else {
                        throw SigmaError.invalid("Отдельный график в отчёте «\(report.title)» пока нельзя сохранить в MPX. Сохраните проект в формате Craft SigmaTab.")
                    }
                    var id = outputs[runID]?.selected[selection]
                    if id == nil, case .graph(let index) = selection, let table = outputs[runID]?.boxplotTables[index] {
                        id = table
                        graphSelections[key(report.id), default: []].append(key(item.id))
                    }
                    items = try references(id.map { [$0] }, runID: runID, item: item.id, caption: caption, title: report.title)
                    if let id, outputs[runID]?.all == [id], outputs[runID]?.selected[selection] != nil {
                        singleSelections[key(report.id), default: []].append(key(item.id))
                    }
                }
                documents.append((uri + ".json", ["Items": items]))
            }
            documents.append((uri + ".json", ["Items": rows]))
        }
        return (links, documents, singleSelections, graphSelections)
    }

    private static func references(_ ids: [String]?, runID: UUID, item: UUID, caption: String, title: String) throws -> [[String: Any]] {
        guard let ids, !ids.isEmpty, Set(ids).count == ids.count else {
            throw SigmaError.invalid("В отчёте «\(title)» есть результат, для которого отсутствует представление MPX.")
        }
        var entries: [[String: Any]] = ids.enumerated().map { offset, id in
            ["Id": key(offset == 0 ? item : UUID()), "ItemType": ItemType.outputReference.rawValue,
             "PropertyBag": ["command_id": key(runID), "output_id": id]]
        }
        if !caption.isEmpty { entries.append(annotation(caption, id: UUID())) }
        return entries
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
