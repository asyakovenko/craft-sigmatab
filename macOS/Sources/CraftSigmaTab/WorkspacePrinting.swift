import AppKit
import CoreText
import PDFKit
import SigmaCore
import SwiftUI

extension EnvironmentValues {
    @Entry var workspacePrintLayout = false
}

enum WorkspacePrintTarget: Hashable {
    case worksheet, result, projectReport, history

    var title: String {
        switch self {
        case .worksheet: "Лист данных"
        case .result: "Активный результат"
        case .projectReport: "Отчёт проекта"
        case .history: "История команд"
        }
    }
}

extension Workspace {
    var printTargets: [WorkspacePrintTarget] {
        var targets: [WorkspacePrintTarget] = []
        if activeSheet != nil { targets.append(.worksheet) }
        if activeOutput != nil { targets.append(.result) }
        if activeReport != nil { targets.append(.projectReport) }
        if project != nil { targets.append(.history) }
        return targets
    }
}

struct WorkspacePrintOptions: Equatable {
    var rowLabels: Bool
    var columnLabels: Bool
    var columnNames: Bool
    var grid: Bool
    var title: String

    init(preferences: ApplicationPreferences = .init(), title: String = "") {
        rowLabels = preferences.printRowLabels ?? true
        columnLabels = preferences.printColumnLabels ?? true
        columnNames = preferences.printColumnNames ?? true
        grid = preferences.printGrid ?? true
        self.title = title
    }
}

struct WorkspacePrintDialog: View {
    let targets: [WorkspacePrintTarget]
    @State var target: WorkspacePrintTarget
    @State var options: WorkspacePrintOptions
    let accept: (WorkspacePrintTarget, WorkspacePrintOptions) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Picker("Что напечатать", selection: $target) {
                ForEach(targets, id: \.self) { Text($0.title).tag($0) }
            }
            if target == .worksheet {
                TextField("Заголовок", text: $options.title)
                Toggle("Номера строк", isOn: $options.rowLabels)
                Toggle("Обозначения столбцов", isOn: $options.columnLabels)
                Toggle("Имена столбцов", isOn: $options.columnNames)
                Toggle("Линии сетки", isOn: $options.grid)
            }
            HStack {
                Spacer()
                Button("Отменить") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Продолжить…") {
                    accept(target, options)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 385)
    }
}

@MainActor
enum WorkspacePrinting {
    static func standaloneBinnedPanels(_ run: AnalysisRun) -> [BinnedScatterPlot]? {
        guard run.minitabGraphs?.isEmpty != false, run.metrics.isEmpty,
              let tables = run.minitabTables, !tables.isEmpty else { return nil }
        let panels = BinnedScatterPlot.plots(in: tables)
        guard panels.count * 2 == tables.count,
              panels.enumerated().allSatisfy({ $0.element.index == 2 * $0.offset }) else { return nil }
        return panels.map(\.plot)
    }

    static func standaloneParallelTables(_ run: AnalysisRun) -> [MinitabProjectTable]? {
        guard run.minitabGraphs?.isEmpty != false, run.metrics.isEmpty,
              let tables = run.minitabTables, !tables.isEmpty,
              tables.allSatisfy({ $0.section?.hasPrefix("PARPLOT ") == true }) else { return nil }
        return tables
    }

    static func standaloneMatrixTables(_ run: AnalysisRun) -> [MinitabProjectTable]? {
        guard run.minitabGraphs?.isEmpty != false, run.metrics.isEmpty,
              let tables = run.minitabTables, !tables.isEmpty else { return nil }
        if tables.count == 1, CorrelationMatrixPlot.isPlotTable(tables[0]),
           CorrelationMatrixPlot(tables: tables)?.isStandalone == true { return tables }
        return tables.allSatisfy { $0.section?.hasPrefix("GCORRELATION ") == true } ? tables : nil
    }

    enum ReportPart {
        case view(AnyView, keepTogether: Bool, keepWithNext: Bool = false)
        case table(MinitabProjectTable)
        case textRows(title: String, headers: [String], rows: [[String]])
        case coloredTextRows([(text: String, color: Color)])
        case document(PDFDocument)
    }

    static func reportParts(_ parts: [ReportPart]) throws -> PDFDocument {
        let output = PDFDocument()
        var pending: [AnyView] = []
        func content(_ views: [AnyView]) -> some View {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(views.indices, id: \.self) { views[$0] }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        func height(_ views: [AnyView]) -> CGFloat {
            let renderer = ImageRenderer(content: content(views).padding(.top, 2).frame(width: 786)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.workspacePrintLayout, true).environment(\.colorScheme, .light))
            var height = CGFloat.infinity
            renderer.render { size, _ in height = size.height }
            return height
        }
        func append(_ views: [AnyView]) throws {
            guard !views.isEmpty else { return }
            let document = try report(content(views))
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index)?.copy() as? PDFPage else {
                    throw SigmaError.invalid("Не удалось подготовить страницу отчёта.")
                }
                output.insert(page, at: output.pageCount)
            }
        }
        for (index, part) in parts.enumerated() {
            switch part {
            case .document(let document):
                try append(pending)
                pending.removeAll()
                for index in 0..<document.pageCount {
                    guard let page = document.page(at: index)?.copy() as? PDFPage else {
                        throw SigmaError.invalid("Не удалось подготовить страницу отчёта.")
                    }
                    output.insert(page, at: output.pageCount)
                }
            case .view(let view, let keepTogether, let keepWithNext):
                if keepTogether {
                    let size = height([view])
                    guard size.isFinite, size <= 539 else {
                        throw SigmaError.invalid("График отчёта не помещается на странице. Уменьшите число подписей или панелей.")
                    }
                }
                // Move a short figure with its title and caption, but let long content paginate.
                var group = [view]
                if keepWithNext && !pending.isEmpty {
                    for next in parts.dropFirst(index + 1) {
                        guard case .view(let content, _, let continues) = next else { break }
                        group.append(content)
                        if !continues { break }
                    }
                    if height(group) > 539 { group = [view] }
                }
                let combined = pending.isEmpty ? 0 : height(pending + group)
                if !pending.isEmpty, !combined.isFinite || combined > 539 {
                    try append(pending)
                    pending.removeAll()
                }
                pending.append(view)
            case .table, .textRows, .coloredTextRows:
                let title: String?, headers: [String], compact: Bool
                var rowCount: Int
                var coloredRows: [(text: String, color: Color)] = []
                var textRows: [[String]] = []
                let rowSlice: (Range<Int>, Range<Int>) -> [[String]]
                let rowColor: (Int) -> Color?
                switch part {
                case .table(let table):
                    title = table.title ?? table.section
                    headers = table.headers
                    rowCount = table.rows.count
                    compact = false
                    rowColor = { _ in nil }
                    guard table.rows.allSatisfy({ $0.count == headers.count }) else {
                        throw SigmaError.invalid("Таблица отчёта повреждена.")
                    }
                    rowSlice = { rowRange, columns in table.rows[rowRange].map { row in
                        row[columns].map { $0 == .missing ? "*" : $0.text }
                    } }
                case .textRows(let listTitle, let listHeaders, let listRows):
                    title = listTitle
                    headers = listHeaders
                    rowCount = listRows.count
                    compact = true
                    textRows = listRows
                    rowColor = { _ in nil }
                    guard (1...2).contains(headers.count), listRows.allSatisfy({ $0.count == headers.count }) else {
                        throw SigmaError.invalid("Таблица отчёта повреждена.")
                    }
                    rowSlice = { rowRange, columns in textRows[rowRange].map { Array($0[columns]) } }
                case .coloredTextRows(let rows):
                    title = nil
                    headers = ["Значение"]
                    rowCount = rows.count
                    compact = true
                    coloredRows = rows
                    rowColor = { coloredRows[$0].color }
                    rowSlice = { rowRange, _ in coloredRows[rowRange].map { [$0.text] } }
                case .view, .document: continue
                }
                guard !headers.isEmpty else { throw SigmaError.invalid("Таблица отчёта повреждена.") }
                func fragment(_ start: Int, _ end: Int, columns: Range<Int>, first: Bool) -> AnyView {
                    let slice = rowSlice(start..<end, columns)
                    let colors = (start..<end).map(rowColor)
                    return AnyView(VStack(alignment: .leading, spacing: 8) {
                        if first, let title {
                            Text(title).font(.custom("Helvetica", size: 13).weight(.semibold))
                        }
                        if compact {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(slice.indices, id: \.self) { index in
                                    HStack(alignment: .top, spacing: 12) {
                                        if slice[index].count > 1 {
                                            Text(verbatim: slice[index][0]).frame(width: 160, alignment: .leading)
                                        }
                                        Text(verbatim: slice[index].last ?? "").foregroundStyle(colors[index] ?? .primary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }.fixedSize(horizontal: false, vertical: true)
                                }
                            }.font(.custom("Helvetica", size: 11))
                        } else {
                            AnalysisResultsTable(header: Array(headers[columns]), rows: slice)
                        }
                    })
                }
                var first = true
                for columnStart in stride(from: 0, to: headers.count, by: 7) {
                    let columns = columnStart..<min(columnStart + 7, headers.count)
                    var start = 0
                    repeat {
                        var minimumEnd = min(start + 1, rowCount)
                        var minimum = fragment(start, minimumEnd, columns: columns, first: first)
                        var size = height(pending + [minimum])
                        if !pending.isEmpty && (!size.isFinite || size > 539) {
                            try append(pending)
                            pending.removeAll()
                            size = height([minimum])
                        }
                        if (!size.isFinite || size > 539), case .coloredTextRows = part, start < coloredRows.count {
                            let original = coloredRows[start]
                            let count = original.text.count
                            var low = 0, high = max(0, count - 1)
                            while low < high {
                                let middle = (low + high + 1) / 2
                                let end = original.text.index(original.text.startIndex, offsetBy: middle)
                                coloredRows[start].text = String(original.text[..<end])
                                let measured = height([fragment(start, start + 1, columns: columns, first: first)])
                                if measured.isFinite && measured <= 539 { low = middle }
                                else { high = middle - 1 }
                            }
                            guard low > 0 else { throw SigmaError.invalid("Строка отчёта не помещается на странице.") }
                            var end = original.text.index(original.text.startIndex, offsetBy: low)
                            if let space = original.text[..<end].lastIndex(where: { $0.isWhitespace }) {
                                let wordEnd = original.text.index(after: space)
                                if original.text.distance(from: original.text.startIndex, to: wordEnd) >= low / 2 { end = wordEnd }
                            }
                            coloredRows[start].text = String(original.text[..<end])
                            coloredRows.insert((text: String(original.text[end...]), color: original.color), at: start + 1)
                            rowCount += 1
                            minimumEnd = start + 1
                            minimum = fragment(start, minimumEnd, columns: columns, first: first)
                            size = height([minimum])
                        }
                        if (!size.isFinite || size > 539), case .textRows = part, start < textRows.count {
                            let original = textRows[start]
                            var prefix = Array(repeating: "", count: original.count)
                            var suffix = prefix
                            for column in original.indices {
                                let value = original[column]
                                var low = 0, high = value.count
                                while low < high {
                                    let middle = (low + high + 1) / 2
                                    let end = value.index(value.startIndex, offsetBy: middle)
                                    textRows[start] = prefix
                                    textRows[start][column] = String(value[..<end])
                                    let measured = height([fragment(start, start + 1, columns: columns, first: first)])
                                    if measured.isFinite && measured <= 539 { low = middle }
                                    else { high = middle - 1 }
                                }
                                var end = value.index(value.startIndex, offsetBy: low)
                                if low < value.count, let space = value[..<end].lastIndex(where: { $0.isWhitespace }) {
                                    let wordEnd = value.index(after: space)
                                    if value.distance(from: value.startIndex, to: wordEnd) >= low / 2 { end = wordEnd }
                                }
                                prefix[column] = String(value[..<end])
                                suffix[column] = String(value[end...])
                            }
                            guard prefix.contains(where: { !$0.isEmpty }), suffix.contains(where: { !$0.isEmpty }) else {
                                throw SigmaError.invalid("Строка отчёта не помещается на странице.")
                            }
                            textRows[start] = prefix
                            textRows.insert(suffix, at: start + 1)
                            rowCount += 1
                            minimumEnd = start + 1
                            minimum = fragment(start, minimumEnd, columns: columns, first: first)
                            size = height([minimum])
                        }
                        guard size.isFinite, size <= 539 else {
                            throw SigmaError.invalid("Строка отчёта не помещается на странице.")
                        }
                        var low = minimumEnd
                        var high = min(start + 100, rowCount)
                        let upper = high
                        let pendingHeight = pending.isEmpty ? nil : height(pending)
                        while low < high {
                            let middle = (low + high + 1) / 2
                            let candidate = fragment(start, middle, columns: columns, first: first)
                            // Separate measurements include two outer paddings; the combined stack adds one spacing.
                            let measured = pendingHeight.map { $0 + height([candidate]) - 32 } ?? height([candidate])
                            if measured.isFinite && measured <= 539 { low = middle }
                            else { high = middle - 1 }
                        }
                        if pendingHeight != nil {
                            let selected = height(pending + [fragment(start, low, columns: columns, first: first)])
                            let next = low < upper ? height(pending + [fragment(start, low + 1, columns: columns, first: first)]) : .infinity
                            if !selected.isFinite || selected > 539 || next <= 539 || next.isNaN {
                                low = minimumEnd
                                high = upper
                                while low < high {
                                    let middle = (low + high + 1) / 2
                                    let measured = height(pending + [fragment(start, middle, columns: columns, first: first)])
                                    if measured.isFinite && measured <= 539 { low = middle }
                                    else { high = middle - 1 }
                                }
                            }
                        }
                        pending.append(fragment(start, low, columns: columns, first: first))
                        start = low
                        first = false
                        if start < rowCount {
                            try append(pending)
                            pending.removeAll()
                        }
                    } while start < rowCount
                    if columns.upperBound < headers.count {
                        try append(pending)
                        pending.removeAll()
                    }
                }
            }
        }
        try append(pending)
        guard output.pageCount > 0 else { throw SigmaError.invalid("Отчёт пуст.") }
        return output
    }

    static func run(_ document: PDFDocument, title: String, landscape: Bool = false) throws {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = landscape ? .landscape : .portrait
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else {
            throw SigmaError.invalid("Не удалось подготовить задание печати.")
        }
        operation.jobTitle = title
        operation.run()
    }

    static func worksheet(_ sheet: Worksheet, options: WorkspacePrintOptions) throws -> PDFDocument {
        let columns = sheet.visibleColumns
        let title = options.title.isEmpty ? sheet.name : options.title
        let rowsPerPage = 29
        let firstColumnWidth: CGFloat = options.rowLabels ? 45 : 0
        let headerLines = [options.columnLabels, options.columnNames].filter { $0 }.count
        let bands = stride(from: 0, to: max(1, columns.count), by: 7)
        let titleFont = NSFont(name: "Helvetica-Bold", size: 14) ?? .boldSystemFont(ofSize: 14)
        let headerFont = NSFont(name: "Helvetica-Bold", size: 9) ?? .boldSystemFont(ofSize: 9)
        let cellFont = NSFont(name: "Helvetica", size: 9) ?? .systemFont(ofSize: 9)
        return try pdf(width: 842, height: 595) { context, paper in
            for firstColumn in bands {
                let band = columns.dropFirst(firstColumn).prefix(7)
                let columnWidth = (paper.width - 56 - firstColumnWidth) / CGFloat(max(1, band.count))
                for firstRow in stride(from: 0, to: max(1, sheet.rowCount), by: rowsPerPage) {
                    context.beginPDFPage(nil)
                    let titleY = paper.height - 41
                    draw(title, at: CGPoint(x: 28, y: titleY), width: paper.width - 56,
                         font: titleFont, in: context)
                    var y = titleY - 20
                    for header in 0..<headerLines {
                        let labels = options.columnLabels && header == 0
                        for (index, column) in band.enumerated() {
                            let x = 28 + firstColumnWidth + CGFloat(index) * columnWidth
                            draw(labels ? column.id : column.name, at: CGPoint(x: x + 4, y: y),
                                 width: columnWidth - 8, font: headerFont, in: context)
                        }
                        y -= 15
                    }
                    for row in firstRow..<min(sheet.rowCount, firstRow + rowsPerPage) {
                        if options.grid {
                            context.setStrokeColor(NSColor.lightGray.cgColor)
                            context.setLineWidth(0.3)
                            let right = 28 + firstColumnWidth + CGFloat(band.count) * columnWidth
                            context.stroke(CGRect(x: 28, y: y - 4, width: right - 28, height: 15))
                            for index in band.indices {
                                let x = 28 + firstColumnWidth + CGFloat(index - band.startIndex) * columnWidth
                                context.move(to: CGPoint(x: x, y: y - 4))
                                context.addLine(to: CGPoint(x: x, y: y + 11))
                            }
                            context.strokePath()
                        }
                        if options.rowLabels {
                            draw(String(row + 1), at: CGPoint(x: 32, y: y), width: firstColumnWidth - 8,
                                 font: .monospacedDigitSystemFont(ofSize: 9, weight: .regular), in: context)
                        }
                        for (index, column) in band.enumerated() where column.values.indices.contains(row) {
                            let x = 28 + firstColumnWidth + CGFloat(index) * columnWidth
                            draw(column.displayText(for: column.values[row]), at: CGPoint(x: x + 4, y: y),
                                 width: columnWidth - 8, font: cellFont, in: context)
                        }
                        y -= 15
                    }
                    context.endPDFPage()
                }
            }
        }
    }

    static func history(_ records: [SessionCommands.Record]) throws -> PDFDocument {
        let body = records.isEmpty ? "История команд пуста" : records.map { $0.worksheet + "\n" + $0.text }
            .joined(separator: "\n\n")
        let attributed = NSAttributedString(string: "История команд\n\n" + body, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.black
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        return try pdf(width: 595, height: 842) { context, paper in
            let path = CGPath(rect: paper.insetBy(dx: 28, dy: 28), transform: nil)
            var offset = 0
            while offset < attributed.length {
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
                let visible = CTFrameGetVisibleStringRange(frame)
                guard visible.length > 0 else { throw SigmaError.invalid("Не удалось разместить историю команд.") }
                context.beginPDFPage(nil)
                CTFrameDraw(frame, context)
                context.endPDFPage()
                offset += visible.length
            }
        }
    }

    static func report<Content: View>(_ content: Content) throws -> PDFDocument {
        let width: CGFloat = 786
        let renderer = ImageRenderer(content: content.padding(.top, 2).frame(width: width).fixedSize(horizontal: false, vertical: true)
            .environment(\.workspacePrintLayout, true)
            .environment(\.colorScheme, .light))
        var renderingError: Error?
        let document: PDFDocument
        do {
            document = try pdf(width: 842, height: 595) { context, paper in
                let bounds = paper.insetBy(dx: 28, dy: 28)
                renderer.render { size, draw in
                    guard size.height.isFinite, size.height > 0 else { return }
                    do {
                        var offset: CGFloat = 0
                        while offset < size.height {
                            var lower = bounds.minY
                            if size.height - offset > bounds.height {
                                // Move a page break above any text line it would cut.
                                let probe = try pdf(width: paper.width, height: paper.height) { temporary, _ in
                                    temporary.beginPDFPage(nil)
                                    temporary.translateBy(x: bounds.minX, y: bounds.maxY - size.height + offset)
                                    draw(temporary)
                                    temporary.endPDFPage()
                                }
                                if let page = probe.page(at: 0),
                                   let selection = page.selection(for: CGRect(x: bounds.minX, y: 0,
                                       width: bounds.width, height: paper.height)) {
                                    let lines = selection.selectionsByLine().map { $0.bounds(for: page) }
                                    // Moving past one line can put the break inside its neighbour.
                                    var firstAdjustment: CGFloat?
                                    while let top = lines.filter({ $0.minY < lower + 2 && $0.maxY > lower })
                                        .map(\.maxY).max() {
                                        let next = top + 1
                                        guard next > lower else { break }
                                        if firstAdjustment == nil { firstAdjustment = next }
                                        if next >= bounds.maxY - 1 {
                                            // shortcut: dense pages use the first safe line; replace with structured pagination for all results.
                                            lower = firstAdjustment ?? bounds.minY
                                            break
                                        }
                                        lower = next
                                    }
                                }
                            }
                            let advance = bounds.maxY - lower
                            guard advance > 1 else { throw SigmaError.invalid("Строка отчёта не помещается на странице.") }
                            context.beginPDFPage(nil)
                            context.saveGState()
                            context.clip(to: CGRect(x: bounds.minX, y: lower, width: bounds.width, height: advance))
                            context.translateBy(x: bounds.minX, y: bounds.maxY - size.height + offset)
                            draw(context)
                            context.restoreGState()
                            context.endPDFPage()
                            offset += advance
                        }
                    } catch { renderingError = error }
                }
            }
        } catch { throw renderingError ?? error }
        if let renderingError { throw renderingError }
        return document
    }

    private static func pdf(width: CGFloat, height: CGFloat,
                            drawPages: (CGContext, CGRect) throws -> Void) throws -> PDFDocument {
        let data = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: width, height: height)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &paper, nil) else {
            throw SigmaError.invalid("Не удалось создать PDF.")
        }
        try drawPages(context, paper)
        context.closePDF()
        guard let document = PDFDocument(data: data as Data), document.pageCount > 0 else {
            throw SigmaError.invalid("В задании печати нет страниц.")
        }
        return document
    }

    private static func draw(_ text: String, at position: CGPoint, width: CGFloat, font: NSFont, in context: CGContext) {
        let style: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style))
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: style))
        let fitted = CTLineCreateTruncatedLine(line, width, .end, ellipsis) ?? line
        context.saveGState()
        context.clip(to: CGRect(x: position.x, y: position.y - 4, width: width, height: font.pointSize + 7))
        context.textPosition = position
        CTLineDraw(fitted, context)
        context.restoreGState()
    }
}
