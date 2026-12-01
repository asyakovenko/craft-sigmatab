import Foundation

public struct Fishbone: Sendable {
    public struct Branch: Sendable {
        public let number: Int
        public let label: String
        public fileprivate(set) var causes: [Cause]
    }

    public struct Cause: Sendable {
        public let label: String
        public fileprivate(set) var subcauses: [String] = []
    }

    public let effect: String
    public let branches: [Branch]
    public static let defaultLabels = ["Personnel", "Machines", "Materials", "Methods", "Measures", "Environment"]
    private static let title = "Диаграмма Исикавы"
    private static let headers = ["Ветвь", "Позиция", "Метка", "Подпричина"]

    public init?(table: MinitabProjectTable) {
        guard table.title == Self.title, table.headers == Self.headers, let first = table.rows.first,
              first.count == 4, first[0].number == 0, first[1].number == 0 else { return nil }
        effect = first[2] == .missing ? "" : first[2].text
        var branches: [Branch] = []
        for row in table.rows.dropFirst() {
            guard row.count == 4, let value = row[0].number, (1...10).contains(value),
                  let number = Int(exactly: value), let position = row[1].number else { return nil }
            let label = row[2] == .missing ? "" : row[2].text
            if position == 0 {
                guard (branches.last?.number ?? 0) < number else { return nil }
                branches.append(Branch(number: number, label: label, causes: []))
                continue
            }
            guard let branch = branches.indices.last, branches[branch].number == number else { return nil }
            if position == Double(branches[branch].causes.count + 1), row[3] == .missing {
                branches[branch].causes.append(Cause(label: label))
            } else if position == Double(branches[branch].causes.count),
                      let cause = branches[branch].causes.indices.last, case .text(let label) = row[3] {
                branches[branch].causes[cause].subcauses.append(label)
            } else {
                return nil
            }
        }
        self.branches = branches
    }

    static func report(_ command: SessionSyntax.Command, in sheet: Worksheet, cancellation: () throws -> Void)
        throws -> (AnalysisRun, SessionCommands.GraphExport?) {
        typealias GraphExport = SessionCommands.GraphExport
        guard command.main.tokens.count == 1 else { throw SigmaError.invalid("FISHBONE принимает только подкоманды.") }
        var branches: [Int: [Cause]] = [:]
        var labels: [Int: String] = [:]
        var lastBranch: Int?
        var effect = "", title = Self.title
        var windowTitle: String?
        var hideLabels = false, hideEmpty = false
        var columns: [Column] = []
        var file: String?, format: GraphExport.RasterFormat?, dpi: Double?

        func text(_ token: SessionSyntax.Token) throws -> String {
            if token.quoted { return token.value }
            if let id = try SessionCalculator.constantID(token), let value = sheet.resolvedConstant(id)?.text { return value }
            throw SigmaError.invalid("Введите текст в кавычках или укажите текстовую константу.")
        }

        func index(_ token: SessionSyntax.Token, maximum: Int) throws -> Int {
            let value: Double?
            if let id = try SessionCalculator.constantID(token) { value = sheet.resolvedConstant(id)?.value }
            else { value = token.number }
            guard let value, let number = Int(exactly: value), (1...maximum).contains(number) else {
                throw SigmaError.invalid("Позиция FISHBONE вне допустимого диапазона 1…\(maximum).")
            }
            return number
        }

        func causes(_ args: ArraySlice<SessionSyntax.Token>) throws -> [String] {
            if args.count == 1, let token = args.first, !token.quotedTextValue,
               try SessionCalculator.constantID(token) == nil {
                let source = try SessionCommands.column(token, in: sheet)
                guard source.kind == .text else { throw SigmaError.invalid("Для причин нужен текстовый столбец.") }
                if !columns.contains(where: { $0.id == source.id }) { columns.append(source) }
                var values: [String] = []
                for (row, cell) in source.values.prefix(source.dataRowCount).enumerated() {
                    if row.isMultiple(of: 256) { try cancellation() }
                    if case .text(let label) = cell, !label.isEmpty { values.append(label) }
                }
                return values
            }
            return try args.map(text).filter { !$0.isEmpty }
        }

        for line in command.subcommands {
            try cancellation()
            let args = line.tokens.dropFirst()
            let invalid = SigmaError.invalid("Проверьте параметры FISHBONE / \(line.verb).")
            if let raster = GraphExport.RasterFormat(rawValue: line.verb) {
                guard args.isEmpty, format == nil else { throw invalid }
                format = raster
                continue
            }
            switch line.verb {
            case "GSAVE", "GSAV":
                guard file == nil, args.count <= 1 else { throw invalid }
                let path = try args.first.map(text) ?? "Minitab"
                guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid }
                file = path
            case "RESOLUTION", "RESO":
                guard dpi == nil, args.count == 1, let token = args.first else { throw invalid }
                let value: Double?
                if let id = try SessionCalculator.constantID(token) { value = sheet.resolvedConstant(id)?.value }
                else { value = token.number }
                guard let value, (36...600).contains(value) else { throw invalid }
                dpi = value
            case "BRANCH":
                guard args.count >= 2, let position = args.first else { throw invalid }
                let number = try index(position, maximum: 10)
                branches[number] = try causes(args.dropFirst()).map { Cause(label: $0) }
                lastBranch = number
            case "SUBBRANCH":
                guard args.count >= 2, let position = args.first, let lastBranch,
                      let count = branches[lastBranch]?.count, count > 0 else { throw invalid }
                let number = try index(position, maximum: count)
                let children = try causes(args.dropFirst())
                branches[lastBranch]?[number - 1].subcauses = children
            case "NAME":
                guard args.count == 2, let position = args.first, let label = args.last else { throw invalid }
                labels[try index(position, maximum: 10)] = try text(label)
            case "EFFECT", "TITLE", "WTITLE":
                guard args.count == 1, let label = args.first else { throw invalid }
                let value = try text(label)
                switch line.verb {
                case "EFFECT": effect = value
                case "TITLE": title = value
                default: windowTitle = value
                }
            case "NOEMPTY", "NOLABELS":
                guard args.isEmpty else { throw invalid }
                if line.verb == "NOEMPTY" { hideEmpty = true }
                else { hideLabels = true }
            default: throw invalid
            }
        }

        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty {
                format = GraphExport.RasterFormat.allCases.first { $0.matches(suffix) }
            }
            guard suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Согласуйте расширение файла GSAVE с форматом графика.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Для формата или разрешения графика укажите GSAVE.")
        }

        func labelCell(_ value: String) -> Cell { value.isEmpty ? .missing : .text(value) }
        var rows: [[Cell]] = [[.number(0), .number(0), labelCell(effect), .missing]]
        let count = max(Self.defaultLabels.count, branches.keys.max() ?? 0, labels.keys.max() ?? 0)
        for number in 1...count {
            let causes = branches[number] ?? []
            if hideEmpty && causes.isEmpty { continue }
            if number > Self.defaultLabels.count && branches[number] == nil && labels[number] == nil { continue }
            let fallback = hideLabels || number > Self.defaultLabels.count ? "" : Self.defaultLabels[number - 1]
            let id = Cell.number(Double(number))
            rows.append([id, .number(0), labelCell(labels[number] ?? fallback), .missing])
            for (position, cause) in causes.enumerated() {
                if position.isMultiple(of: 256) { try cancellation() }
                let key = Cell.number(Double(position + 1))
                rows.append([id, key, .text(cause.label), .missing])
                rows.append(contentsOf: cause.subcauses.map { [id, key, .missing, .text($0)] })
                guard rows.count <= WorkbookReading.maxCells / headers.count else { throw Statistics.rangeError }
            }
        }
        var run = AnalysisRun(title: windowTitle ?? title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name),
                              parameters: windowTitle == nil || windowTitle == title ? [] : [title], metrics: [])
        let table = MinitabProjectTable(section: nil, title: Self.title, headers: Self.headers, rows: rows)
        run.minitabTables = [table]
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        run.minitabSourceColumns = columns.map(\.id)
        guard let file else { return (run, nil) }
        guard let chart = Fishbone(table: table) else { throw WorkbookReading.archiveError }
        return (run, GraphExport(path: file, plot: .fishbone(chart, title: title, format: format ?? .png, dpi: dpi)))
    }
}
