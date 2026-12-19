import XCTest
import ZIPFoundation
@testable import SigmaCore

final class MinitabNumericExportTests: XCTestCase {
    func testNewNumericWorksheetColumnsKeepUsefulPrecisionAndValues() throws {
        let cases: [([Cell], Bool)] = [
            ([.number(-10.746350547), .number(3.536502)], false),
            ([.number(1.2e-12), .number(-4.5e-12)], true),
            ([.number(1e10), .number(-3e10)], true),
            ([.number(1), .number(20), .missing], false)
        ]
        for (cells, scientific) in cases {
            let column = Column(id: "C1", name: "Measured", kind: .numeric, values: cells)
            let variable = try MinitabWorksheetWriting.variable(column, number: 1, type: 3)
            let body = try XCTUnwrap(variable["WorksheetVarBody"] as? [String: Any])
            let format = try XCTUnwrap((body["Format"] as? [String: Any])?["Value"] as? [String: Any])
            let decimals = try XCTUnwrap(format["NumDecPlaces"] as? Int)
            let isScientific = (format["Numeric"] as? Int) == 1
            XCTAssertEqual(isScientific, scientific)
            if cells.contains(where: { $0.number.map { $0 != $0.rounded() } ?? false }) {
                XCTAssertGreaterThan(decimals, 0)
            }
            let data = try XCTUnwrap((body["VarData"] as? [String: Any])?["VarDataBody"] as? [String: Any])
            let saved = try XCTUnwrap(data["NumericData"] as? [Double])
            for (cell, value) in zip(cells, saved) where cell.number != nil { XCTAssertEqual(value, cell.number) }
        }
    }

    func testLargeFractionalValuesRemainVisibleInAutomaticFormat() {
        for values in [[100_000.125, 100_000.25], [-1_000_000.001, 1_000_000.002],
                       [10_000_000_000.125, 10_000_000_000.25]] {
            let format = MinitabWorksheetWriting.automaticNumericFormat(values)
            let style = format.numeric == 1 ? "%.*e" : "%.*f"
            let first = String(format: style, format.decimals, values[0])
            let second = String(format: style, format.decimals, values[1])
            let rounded = String(format: style, format.decimals, values[0].rounded(.towardZero))
            XCTAssertNotEqual(first, second, "Values collapsed: \(values)")
            XCTAssertNotEqual(first, rounded, "Fraction disappeared: \(values)")
        }
    }

    func testScientificFormatDistinguishesAdjacentLargeIntegers() {
        for values in [[10_000_000_001.0, 10_000_000_002.0],
                       [-10_000_000_001.0, -10_000_000_002.0],
                       [9_007_199_254_740_990.0, 9_007_199_254_740_991.0],
                       [1.000000000001e-12, 1.000000000002e-12]] {
            let format = MinitabWorksheetWriting.automaticNumericFormat(values)
            XCTAssertEqual(format.numeric, 1)
            XCTAssertNotEqual(String(format: "%.*e", format.decimals, values[0]),
                              String(format: "%.*e", format.decimals, values[1]))
        }
        XCTAssertEqual(MinitabWorksheetWriting.automaticNumericFormat([1e10, 2e10]).decimals, 5)
    }

    func testLargeFractionalMPXWritesVisibleSheetAndTableFormats() throws {
        var workbook = Workbook(name: "Precision", sheets: [])
        let values = [100_000.125, 100_000.25, 10_000_000_000.125, 10_000_000_000.25]
        let integers = [10_000_000_001.0, 10_000_000_002.0]
        let tiny = [1.000000000001e-12, 1.000000000002e-12]
        let id = try workbook.addSheet(name: "Precision", columns: [
            Column(id: "C1", name: "Fixed", kind: .numeric, values: values.prefix(2).map(Cell.number)),
            Column(id: "C2", name: "Scientific", kind: .numeric, values: values.suffix(2).map(Cell.number)),
            Column(id: "C3", name: "Integer", kind: .numeric, values: integers.map(Cell.number)),
            Column(id: "C4", name: "Tiny", kind: .numeric, values: tiny.map(Cell.number))
        ])
        let sheet = try XCTUnwrap(workbook.sheets.first)
        var run = AnalysisRun(title: "Precision", worksheet: sheet.name, worksheetID: id,
                              worksheetRevision: sheet.dataRevision, inputs: ["C1", "C2", "C3", "C4"], metrics: [])
        run.minitabTables = [.init(section: nil, title: "Precision", headers: ["Fixed", "Scientific", "Integer", "Tiny"],
                                  rows: [[.number(values[0]), .number(values[2]), .number(integers[0]), .number(tiny[0])],
                                         [.number(values[1]), .number(values[3]), .number(integers[1]), .number(tiny[1])]])]
        let encoded = try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [run]))
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_LARGE_FRACTION_PROBE"] {
            try encoded.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let archive = try Archive(data: encoded, accessMode: .read)
        let sheetEntry = try XCTUnwrap(archive.first { $0.path.hasSuffix("/sheet.json") })
        var bytes = Data()
        _ = try archive.extract(sheetEntry) { bytes.append($0) }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let data = try XCTUnwrap(object["Data"] as? [String: Any])
        let columns = try XCTUnwrap(data["Columns"] as? [[String: Any]])
        for (index, minimum) in [3, 13, 10, 12].enumerated() {
            let body = try XCTUnwrap(columns[index]["WorksheetVarBody"] as? [String: Any])
            let format = try XCTUnwrap((body["Format"] as? [String: Any])?["Value"] as? [String: Any])
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(format["NumDecPlaces"] as? Int), minimum)
        }
        let restored = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [run]).encode())
        XCTAssertEqual(restored.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testNewResultTableWritesFractionalDisplayPrecision() throws {
        var workbook = Workbook(name: "Test", sheets: [])
        let id = try workbook.addSheet(name: "Sheet", columns: [
            Column(id: "C1", name: "Normal", kind: .numeric, values: [.number(-10.746350547)]),
            Column(id: "C2", name: "Small", kind: .numeric, values: [.number(1.2e-12)]),
            Column(id: "C3", name: "Large", kind: .numeric, values: [.number(1e10)]),
            Column(id: "C4", name: "Integer", kind: .numeric, values: [.number(20)])
        ])
        let sheet = try XCTUnwrap(workbook.sheets.first)
        var run = AnalysisRun(title: "Test", worksheet: sheet.name, worksheetID: id, worksheetRevision: sheet.dataRevision,
                              inputs: ["C1"], metrics: [])
        run.minitabTables = [.init(section: nil, title: "Result", headers: ["Normal", "Small", "Large", "Integer"],
                                  rows: [[.number(-10.746350547), .number(1.2e-12), .number(1e10), .number(20)]])]
        let data = try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [run]))
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_NUMERIC_EXPORT_PROBE"] {
            try data.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let archive = try Archive(data: data, accessMode: .read)
        let entry = try XCTUnwrap(archive.first { $0.path.hasSuffix("/group.json") })
        var bytes = Data()
        _ = try archive.extract(entry) { bytes.append($0) }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        func numericColumn(in value: Any) -> [String: Any]? {
            if let object = value as? [String: Any] {
                if object["ClassId"] as? Int == 412,
                   (object["Values"] as? [Double])?.first == -10.746350547 { return object }
                for item in object.values { if let found = numericColumn(in: item) { return found } }
            } else if let array = value as? [Any] {
                for item in array { if let found = numericColumn(in: item) { return found } }
            }
            return nil
        }
        let column = try XCTUnwrap(numericColumn(in: root))
        let format = try XCTUnwrap((column["Format"] as? [String: Any])?["Value"] as? [String: Any])
        XCTAssertGreaterThan(try XCTUnwrap(format["NumDecPlaces"] as? Int), 0)
        XCTAssertEqual((column["Values"] as? [Double])?.first, -10.746350547)
    }
}
