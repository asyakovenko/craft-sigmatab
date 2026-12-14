import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class ResultGraphExportTests: XCTestCase {
    func testDescribeHistogramRendersPNGForBothExportFormats() throws {
        _ = NSApplication.shared
        let workbook = try DelimitedWorkbook.read(Data("Измерение\n10\n11\n12\n13\n14\n".utf8), name: "Пример")
        let result = try SessionCommands.execute("DESCRIBE C1;\nGHISTOGRAM.", workbook: workbook,
                                                 sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let graph = try XCTUnwrap(result.reports.first?.minitabGraphs?.first)
        let png = try ResultGraphExport.png(graph)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_GRAPH_EXPORT_SAMPLE"] {
            try png.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(bitmap.pixelsWide, 720)
        XCTAssertGreaterThanOrEqual(bitmap.pixelsHigh, 195)
        var colours = Set<String>()
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                guard let colour = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                colours.insert("\(Int(colour.redComponent * 255)),\(Int(colour.greenComponent * 255)),\(Int(colour.blueComponent * 255)),\(Int(colour.alphaComponent * 255))")
            }
        }
        XCTAssertGreaterThan(colours.count, 2, "Graph must not be a blank image")
        let html = try XCTUnwrap(String(data: ResultHTML.encode([.image(png)]), encoding: .utf8))
        XCTAssertTrue(html.contains(png.base64EncodedString()))
        let rtf = try XCTUnwrap(String(data: ResultRTF.encode([.image(png)]), encoding: .ascii))
        XCTAssertTrue(rtf.contains("\\pngblip"))
    }
}
