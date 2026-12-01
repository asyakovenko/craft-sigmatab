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

    public struct Options: Sendable {
        public enum Input: Equatable, Sendable {
            case column(String)
            case literals([String])
        }

        public struct Branch: Sendable {
            public fileprivate(set) var name: String?
            public fileprivate(set) var input: Input?
            public fileprivate(set) var children: [Int: Input] = [:]
        }

        public fileprivate(set) var branches: [Int: Branch] = [:]
        public fileprivate(set) var effect = ""
        public fileprivate(set) var title: String?
        public fileprivate(set) var windowTitle: String?
        public fileprivate(set) var hideLabels = false
        public fileprivate(set) var hideEmpty = false
        public fileprivate(set) var ellipses: [Ellipse] = []
    }

    public let effect: String
    public var effectLabel: String { String(effect.prefix(20)) }
    public let branches: [Branch]
    public let ellipses: [Ellipse]
    public static let defaultLabels = ["Personnel", "Machines", "Materials", "Methods", "Measures", "Environment"]
    private static let title = "Диаграмма Исикавы"
    private static let headers = ["Ветвь", "Позиция", "Метка", "Подпричина"]

    public static func isTable(_ table: MinitabProjectTable) -> Bool {
        table.title == Self.title && table.headers == Self.headers
    }

    public init?(tables: [MinitabProjectTable]) {
        guard let table = tables.first(where: Self.isTable) else { return nil }
        let annotations = tables.filter(Ellipse.isTable)
        guard annotations.count <= 1 else { return nil }
        if let annotations = annotations.first {
            guard let ellipses = Ellipse.read(annotations) else { return nil }
            self.init(table: table, ellipses: ellipses)
        } else {
            self.init(table: table)
        }
    }

    public init?(table: MinitabProjectTable) {
        self.init(table: table, ellipses: [])
    }

    private init?(table: MinitabProjectTable, ellipses: [Ellipse]) {
        guard Self.isTable(table), let first = table.rows.first,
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
        self.ellipses = ellipses
    }

    private static let abbreviations = Dictionary(uniqueKeysWithValues:
        (["BRANCH", "SUBBRANCH", "NOEMPTY", "NOLABELS", "EFFECT", "TITLE", "WTITLE", "GSAVE", "RESOLUTION", "ELLIPSE"]
            + Ellipse.attributeNames).filter { $0.count > 4 }.map { (String($0.prefix(4)), $0) })

    private static func keyword(_ line: SessionSyntax.Line) -> String {
        abbreviations[line.verb] ?? line.verb
    }

    public static func options(for run: AnalysisRun, in sheet: Worksheet) throws -> Options {
        guard run.worksheetID == sheet.id,
              run.minitabTables?.contains(where: Self.isTable) == true,
              let lines = run.minitabCommandLines else { throw WorkbookReading.archiveError }
        let command = try readCommand(lines)
        let subcommands = command.subcommands.filter {
            !["GSAVE", "RESOLUTION"].contains(keyword($0))
                && SessionCommands.GraphExport.FileFormat(command: $0.verb) == nil
        }
        let aliases = Dictionary(zip(run.inputs.map { $0.lowercased() }, run.minitabSourceColumns ?? []), uniquingKeysWith: { first, _ in first })
        return try parse(.init(main: command.main, subcommands: subcommands),
                         in: sheet, sourceAliases: aliases, cancellation: {}).options
    }

    public static func edit(_ run: AnalysisRun, commands: [String], in sheet: Worksheet,
                            cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        guard run.worksheetID == sheet.id,
              run.minitabTables?.contains(where: Self.isTable) == true else {
            throw WorkbookReading.archiveError
        }
        guard let last = commands.last, commands.allSatisfy({ !$0.contains(where: \.isNewline) }) else {
            throw SigmaError.invalid("Используйте однострочные подписи диаграммы.")
        }
        let lines = commands.dropLast().map { $0 + ";" } + [last + "."]
        let command = try readCommand(lines)
        let parsed = try parse(command, in: sheet, cancellation: cancellation)
        guard parsed.file == nil else { throw SigmaError.invalid("GSAVE выполняется из команд сессии.") }
        var amended = try makeReport(parsed.options, command: command, in: sheet, cancellation: cancellation)
        amended.id = run.id
        return amended
    }

    public static func annotate(_ run: AnalysisRun, with ellipses: [Ellipse]) throws -> AnalysisRun {
        guard let original = run.minitabTables, Fishbone(tables: original) != nil,
              let lines = run.minitabCommandLines else { throw WorkbookReading.archiveError }
        let command = try readCommand(lines)
        let originalCommands = command.subcommands.filter {
            keyword($0) != "ELLIPSE" && !Ellipse.attributeNames.contains(keyword($0))
        }.map { line in line.ending == .newline ? line.text : String(line.text.dropLast()) }
        let commands = [command.main.verb] + originalCommands + ellipses.flatMap(\.commands)
        var updated = run
        updated.minitabTables = original.filter { !Ellipse.isTable($0) }
        if let annotations = Ellipse.table(ellipses) { updated.minitabTables?.append(annotations) }
        updated.minitabCommandLines = commands.dropLast().map { $0 + ";" } + [(commands.last ?? "FISHBONE") + "."]
        return updated
    }

    private static func readCommand(_ texts: [String]) throws -> SessionSyntax.Command {
        let lines = try texts.enumerated().map { index, text in
            try SessionSyntax.read(Substring(text.trimmingCharacters(in: .whitespacesAndNewlines)), number: index + 1)
        }.filter { !$0.tokens.isEmpty }
        guard let main = lines.first, main.verb.count >= 4, "FISHBONE".hasPrefix(main.verb) else {
            throw WorkbookReading.archiveError
        }
        return SessionSyntax.Command(main: main, subcommands: Array(lines.dropFirst()))
    }

    private static func parse(_ command: SessionSyntax.Command, in sheet: Worksheet, sourceAliases: [String: String] = [:],
                              cancellation: () throws -> Void)
        throws -> (options: Options, file: String?, format: SessionCommands.GraphExport.FileFormat?, dpi: Double?) {
        typealias Format = SessionCommands.GraphExport.FileFormat
        guard command.main.tokens.count == 1 else { throw SigmaError.invalid("FISHBONE принимает только подкоманды.") }
        var options = Options()
        var lastBranch: Int?
        var file: String?, format: Format?, dpi: Double?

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

        func input(_ args: ArraySlice<SessionSyntax.Token>) throws -> Options.Input {
            if args.count == 1, let token = args.first, !token.quotedTextValue,
               try SessionCalculator.constantID(token) == nil {
                let reference = token.quoted ? sourceAliases[token.value.lowercased()].map { SessionSyntax.Token(value: $0) } : nil
                let column = try SessionCommands.column(reference ?? token, in: sheet)
                guard column.kind == .text else { throw SigmaError.invalid("Для причин нужен текстовый столбец.") }
                return .column(column.id)
            }
            return .literals(try args.map(text).filter { !$0.isEmpty })
        }

        var readingEllipse = false
        func scalar(_ token: SessionSyntax.Token) throws -> Double? {
            if let id = try SessionCalculator.constantID(token) { return sheet.resolvedConstant(id)?.value }
            return token.number
        }

        for line in command.subcommands {
            try cancellation()
            let key = keyword(line)
            let args = line.tokens.dropFirst()
            let invalid = SigmaError.invalid("Проверьте параметры FISHBONE / \(line.verb).")
            if key == "ELLIPSE" {
                let coordinates = try args.compactMap(scalar)
                guard coordinates.count == args.count else { throw invalid }
                options.ellipses.append(try Ellipse(coordinates: coordinates))
                readingEllipse = true
                continue
            }
            if Ellipse.attributeNames.contains(key) {
                guard readingEllipse, let index = options.ellipses.indices.last, args.count == 1,
                      let token = args.first, let value = try scalar(token) else { throw invalid }
                try options.ellipses[index].setAttribute(key, value: value)
                continue
            }
            readingEllipse = false
            if let selected = Format(command: line.verb) {
                guard args.isEmpty, format == nil else { throw invalid }
                format = selected
                continue
            }
            switch key {
            case "GSAVE":
                guard file == nil, args.count <= 1 else { throw invalid }
                let path = try args.first.map(text) ?? "Minitab"
                guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid }
                file = path
            case "RESOLUTION":
                guard dpi == nil, args.count == 1, let token = args.first else { throw invalid }
                guard let value = try scalar(token), (36...600).contains(value) else { throw invalid }
                dpi = value
            case "BRANCH":
                guard args.count >= 2, let position = args.first else { throw invalid }
                let number = try index(position, maximum: 10)
                options.branches[number, default: .init()].input = try input(args.dropFirst())
                options.branches[number]?.children = [:]
                lastBranch = number
            case "SUBBRANCH":
                guard args.count >= 2, let position = args.first, let lastBranch else { throw invalid }
                let number = try index(position, maximum: WorkbookReading.maxCells)
                options.branches[lastBranch]?.children[number] = try input(args.dropFirst())
            case "NAME":
                guard args.count == 2, let position = args.first, let label = args.last else { throw invalid }
                options.branches[try index(position, maximum: 10), default: .init()].name = try text(label)
            case "EFFECT", "TITLE", "WTITLE":
                guard args.count == 1, let label = args.first else { throw invalid }
                let value = try text(label)
                switch key {
                case "EFFECT": options.effect = value
                case "TITLE": options.title = value
                default: options.windowTitle = value
                }
            case "NOEMPTY", "NOLABELS":
                guard args.isEmpty else { throw invalid }
                if key == "NOEMPTY" { options.hideEmpty = true }
                else { options.hideLabels = true }
            default: throw invalid
            }
        }

        if let file {
            let suffix = (file as NSString).pathExtension.lowercased()
            if format == nil, !suffix.isEmpty {
                format = Format(suffix: suffix)
            }
            guard suffix.isEmpty || format?.matches(suffix) == true else {
                throw SigmaError.invalid("Согласуйте расширение файла GSAVE с форматом графика.")
            }
        } else if format != nil || dpi != nil {
            throw SigmaError.invalid("Для формата или разрешения графика укажите GSAVE.")
        }

        return (options, file, format, dpi)
    }

    static func report(_ command: SessionSyntax.Command, in sheet: Worksheet, cancellation: () throws -> Void)
        throws -> (AnalysisRun, SessionCommands.GraphExport?) {
        let parsed = try parse(command, in: sheet, cancellation: cancellation)
        let run = try makeReport(parsed.options, command: command, in: sheet, cancellation: cancellation)
        guard let file = parsed.file else { return (run, nil) }
        guard let tables = run.minitabTables, let chart = Fishbone(tables: tables) else { throw WorkbookReading.archiveError }
        return (run, .init(path: file, plot: .fishbone(chart, title: parsed.options.title ?? Self.title,
                                                     format: parsed.format ?? .raster(.png), dpi: parsed.dpi)))
    }

    private static func makeReport(_ options: Options, command: SessionSyntax.Command, in sheet: Worksheet,
                                   cancellation: () throws -> Void) throws -> AnalysisRun {
        var columns: [Column] = []
        func values(_ input: Options.Input?) throws -> [String] {
            switch input {
            case nil: return []
            case .literals(let values): return values
            case .column(let id):
                guard let source = sheet.columns.first(where: { $0.id == id && $0.kind == .text }) else {
                    throw SigmaError.invalid("Текстовый столбец \(id) отсутствует на листе.")
                }
                if !columns.contains(where: { $0.id == id }) { columns.append(source) }
                var values: [String] = []
                for (row, cell) in source.values.prefix(source.dataRowCount).enumerated() {
                    if row.isMultiple(of: 256) { try cancellation() }
                    if case .text(let label) = cell, !label.isEmpty { values.append(String(label.prefix(20))) }
                }
                return values
            }
        }

        func labelCell(_ value: String) -> Cell { value.isEmpty ? .missing : .text(value) }
        var rows: [[Cell]] = [[.number(0), .number(0), labelCell(options.effect), .missing]]
        let count = max(Self.defaultLabels.count, options.branches.keys.max() ?? 0)
        for number in 1...count {
            let branch = options.branches[number]
            if number > Self.defaultLabels.count && branch == nil { continue }
            let causes = try values(branch?.input)
            if let children = branch?.children, children.keys.contains(where: { $0 > causes.count }) {
                throw SigmaError.invalid("Для подпричины укажите существующую причину на ветви \(number).")
            }
            if options.hideEmpty && causes.isEmpty { continue }
            let fallback = options.hideLabels || number > Self.defaultLabels.count ? "" : Self.defaultLabels[number - 1]
            let id = Cell.number(Double(number))
            rows.append([id, .number(0), labelCell(branch?.name ?? fallback), .missing])
            for (offset, cause) in causes.enumerated() {
                if offset.isMultiple(of: 256) { try cancellation() }
                let position = offset + 1
                let key = Cell.number(Double(position))
                rows.append([id, key, .text(cause), .missing])
                rows.append(contentsOf: try values(branch?.children[position]).map { [id, key, .missing, .text($0)] })
                guard rows.count <= WorkbookReading.maxCells / headers.count else { throw Statistics.rangeError }
            }
        }
        let title = options.title ?? Self.title
        let windowTitle = options.windowTitle
        var run = AnalysisRun(title: windowTitle ?? title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name),
                              parameters: windowTitle == nil || windowTitle == title ? [] : [title], metrics: [])
        run.minitabTables = [MinitabProjectTable(section: nil, title: Self.title, headers: Self.headers, rows: rows)]
        if let annotations = Ellipse.table(options.ellipses) { run.minitabTables?.append(annotations) }
        run.minitabCommandLines = command.text.components(separatedBy: .newlines)
        run.minitabSourceColumns = columns.map(\.id)
        return run
    }
}
