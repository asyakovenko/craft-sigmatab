import AppKit
import PDFKit
import SigmaCore
import SwiftUI

@MainActor
enum CollectionForm {
    static func printForm(sheet: Worksheet, layout: FactorialAnalysis.Layout) throws {
        let document = try pdf(sheet: sheet, layout: layout)
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = .landscape
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else {
            throw SigmaError.invalid("Не удалось подготовить задание печати.")
        }
        operation.jobTitle = "Бланк сбора данных · " + sheet.name
        operation.run()
    }

    static func pdf(sheet: Worksheet, layout: FactorialAnalysis.Layout) throws -> PDFDocument {
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let factors = layout.factors.compactMap { columns[$0] }
        guard !factors.isEmpty, factors.count == layout.factors.count,
              let order = layout.runOrder.flatMap({ columns[$0] }) else {
            throw SigmaError.invalid("В плане отсутствуют факторы или столбец порядка опытов.")
        }
        let block = layout.block.flatMap { columns[$0] }
        let reserved = Set(layout.factors + [layout.runOrder, layout.standardOrder, layout.center, layout.block].compactMap { $0 })
        let response = sheet.columns.first { !reserved.contains($0.id) && $0.kind == .numeric }?.name ?? "Отклик"
        let designColumns = factors + [block].compactMap { $0 }
        var numbered: [(number: Double, row: Int)] = []
        for row in 0..<sheet.rowCount {
            if order.values.indices.contains(row), let number = order.values[row].number {
                numbered.append((number, row))
            } else if designColumns.contains(where: { $0.values.indices.contains(row) && $0.values[row] != .missing }) {
                throw SigmaError.invalid("В строке \(row + 1) отсутствует номер опыта.")
            }
        }
        let rows = numbered.sorted { ($0.number, $0.row) < ($1.number, $1.row) }.map(\.row)
        guard !rows.isEmpty else { throw SigmaError.invalid("В плане нет опытов для печати.") }
        func label(_ column: Column, _ row: Int) -> String {
            column.values.indices.contains(row) ? column.displayText(for: column.values[row]) : Cell.missing.text
        }
        var groups: [Cell: [Int]] = [:]
        var blocks: [Cell] = []
        for row in rows {
            let key = block.flatMap { $0.values.indices.contains(row) ? $0.values[row] : nil } ?? .missing
            if groups[key] == nil { blocks.append(key) }
            groups[key, default: []].append(row)
        }
        let data = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: 842, height: 595)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &paper, nil) else {
            throw SigmaError.invalid("Не удалось создать бланк PDF.")
        }
        for key in blocks {
            let blockRows = groups[key] ?? []
            for start in stride(from: 0, to: factors.count, by: 10) {
                let panel = Array(factors[start..<min(start + 10, factors.count)])
                let headers = [order.name] + panel.map(\.name) + [response]
                func page(_ rows: ArraySlice<Int>) throws {
                    let title = sheet.name + " · Бланк сбора данных" + (block.map { " · Блок " + $0.displayText(for: key) } ?? "")
                    let width = 780.0 / Double(headers.count)
                    let form = VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: title).font(.headline)
                        Grid(horizontalSpacing: 0, verticalSpacing: 2) {
                            GridRow {
                                ForEach(headers.indices, id: \.self) { i in
                                    Text(verbatim: headers[i]).bold().frame(width: width)
                                }
                            }
                            ForEach(Array(rows), id: \.self) { row in
                                GridRow {
                                    Text(verbatim: label(order, row)).frame(width: width)
                                    ForEach(panel, id: \.id) { column in
                                        Text(verbatim: label(column, row)).frame(width: width)
                                    }
                                    Rectangle().frame(width: width - 8, height: 1).padding(.top, 23)
                                }
                            }
                        }.font(.system(size: 10))
                    }.fixedSize().foregroundStyle(.black).environment(\.colorScheme, .light)
                    var rendered = false
                    ImageRenderer(content: form).render { size, draw in
                        guard size.height <= paper.height - 56, size.width <= paper.width - 48 else { return }
                        context.beginPDFPage(nil)
                        context.saveGState()
                        context.translateBy(x: 28, y: paper.height - 28 - size.height)
                        draw(context)
                        context.restoreGState()
                        context.endPDFPage()
                        rendered = true
                    }
                    if !rendered {
                        guard rows.count > 1 else { throw SigmaError.invalid("Подписи опыта не помещаются на странице бланка.") }
                        let half = rows.count / 2
                        try page(rows.prefix(half))
                        try page(rows.dropFirst(half))
                    }
                }
                for offset in stride(from: 0, to: blockRows.count, by: 20) {
                    try page(blockRows[offset..<min(offset + 20, blockRows.count)])
                }
            }
        }
        context.closePDF()
        guard let document = PDFDocument(data: data as Data), document.pageCount > 0 else {
            throw SigmaError.invalid("Не удалось прочитать подготовленный бланк.")
        }
        return document
    }
}
