import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class ResultGraphExportTests: XCTestCase {
    func testContourCrossingsStayFiniteAcrossExtremeLevels() {
        let m = Double.greatestFiniteMagnitude
        let a = ContourMeshVertex(x: 0, y: 8, z: -m)
        let b = ContourMeshVertex(x: 8, y: 0, z: m)
        for point in [a.crossing(b, at: m / 2), b.crossing(a, at: m / 2)] {
            XCTAssertEqual(point.x, 6, accuracy: 1e-12)
            XCTAssertEqual(point.y, 2, accuracy: 1e-12)
        }
        let c = ContourMeshVertex(x: 8, y: 8, z: m)
        let polygon = ContourMeshVertex.clip([a, b, c], at: 0, keepingAbove: true)
        XCTAssertEqual(polygon.map(\.x), [4, 4, 8, 8])
        XCTAssertEqual(polygon.map(\.y), [8, 4, 0, 8])
        let left = ContourMeshVertex(x: -m, y: m, z: -1)
        let right = ContourMeshVertex(x: m, y: -m, z: 1)
        XCTAssertEqual(left.crossing(right, at: 0).x, 0)
        XCTAssertEqual(left.crossing(right, at: 0).y, 0)
    }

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
