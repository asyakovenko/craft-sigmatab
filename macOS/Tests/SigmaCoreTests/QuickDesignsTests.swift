import XCTest
@testable import SigmaCore

final class QuickDesignsTests: XCTestCase {
    func testPublishedDesignsStoreResponseAndPreserveSource() throws {
        var book = Workbook(name: "Quick Designs", sheets: [])
        let id = try book.addSheet(name: "Исходные данные", columns: [
            Column(id: "C1", name: "Source", kind: .numeric, values: [.number(3)])
        ])
        let source = try XCTUnwrap(book.sheets.first)
        let shrinkage = [
            ("Cooling time", 10.0, 20.0), ("Injection pressure", 150000, 250000),
            ("Injection speed", 5, 10), ("Injection temperature", 180, 360),
            ("Packing pressure", 150000, 250000), ("Holding pressure", 150000, 250000),
            ("Thickness", 1.4, 1.8)
        ].map { QuickDesigns.Factor($0, levels: [.number($1), .number($2)], continuous: true) }
        let growth = [
            ("Catalyst exposure time", 12.0, 36.0), ("Catalyst percentage", 2, 10), ("Temperature", 20, 45)
        ].map { QuickDesigns.Factor($0, levels: [.number($1), .number($2)], continuous: true) }
        let recall = [
            ("Website", ["News", "Social media", "Sports"]),
            ("Product", ["Car", "Video game", "Medicine"]),
            ("Message style", ["You know you should.", "Just the facts.", "That is awesome!"])
        ].map { QuickDesigns.Factor($0, levels: $1.map(Cell.text), continuous: false) }
        let cases: [(QuickDesigns.Kind, [QuickDesigns.Factor], String, Int, Int)] = [
            (.twoLevel, Array(shrinkage.prefix(6)), "Shrinkage", 35, 3),
            (.generalFactorial, recall, "Recall", 27, 0),
            (.responseSurface, growth, "Growth", 20, 6),
            (.screening, shrinkage, "Shrinkage", 17, 1)
        ]
        let directory = FileManager.default.temporaryDirectory
        for (kind, factors, response, rows, centers) in cases {
            let design = try QuickDesigns.create(kind, factors: factors, response: response, in: book, sourceID: id, randomize: false)
            XCTAssertEqual(design.workbook.sheets.first, source)
            let sheet = try XCTUnwrap(design.workbook.sheets.last)
            XCTAssertEqual(sheet.id, design.report.worksheetID)
            XCTAssertEqual(sheet.dataRevision, design.report.worksheetRevision)
            XCTAssertEqual(sheet.rowCount, rows)
            XCTAssertEqual(sheet.columns[2].values.filter { $0 == .number(0) }.count, centers)
            XCTAssertEqual(sheet.columns.last?.name, response)
            XCTAssertTrue(sheet.columns.last?.values.allSatisfy { $0 == .missing } == true)
            XCTAssertEqual(sheet.columns.dropFirst(4).dropLast().map(\.name), factors.map(\.name))
            let project = SigmaProject(workbook: design.workbook, runs: [design.report])
            let url = directory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            let imported = try XCTUnwrap(reopened.workbook.sheets.last)
            XCTAssertEqual(imported.rowCount, rows)
            XCTAssertEqual(imported.columns.map(\.name), sheet.columns.map(\.name))
            XCTAssertEqual(imported.factorialLayout?.factors, sheet.factorialLayout?.factors)
            XCTAssertEqual(imported.responseSurfacePlan?.kind, sheet.responseSurfacePlan?.kind)
        }
        XCTAssertThrowsError(try QuickDesigns.create(.responseSurface, factors: recall, response: "Recall", in: book, sourceID: id))
        XCTAssertThrowsError(try QuickDesigns.create(.screening, factors: shrinkage, response: " Blocks ", in: book, sourceID: id))
    }
}
