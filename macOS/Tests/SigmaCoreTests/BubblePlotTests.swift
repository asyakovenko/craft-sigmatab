import XCTest
@testable import SigmaCore

final class BubblePlotTests: XCTestCase {
    func testDataLabelsKeepFullTextAcrossProjects() throws {
        let long = String(repeating: "Деталь-", count: 24) + "🔧 конец"
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Label\n1,2,3,\(long)\n2,3,4,\n3,4,5,Коротко".utf8), name: "Labels")
        let result = try SessionCommands.execute("BUBBLEPLOT C2 * C1;\nBSIZE C3;\nDATLAB C4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(BubblePlot.panels(in: run.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.points.map(\.label), [long, nil, "Коротко"])
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let restored = try XCTUnwrap(BubblePlot.panels(in: native.runs.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(restored.points.map(\.label), [long, nil, "Коротко"])
        XCTAssertThrowsError(try MinitabProjectWriting.encode(native)) { error in
            XCTAssertTrue(error.localizedDescription.contains("80"))
        }
        let allowed = String(repeating: "A", count: 80)
        let validBook = try DelimitedWorkbook.read(Data("X,Y,Size,Label\n1,2,3,\(allowed)\n2,3,4,\n3,4,5,Short".utf8), name: "Labels")
        let valid = try SessionCommands.execute("BUBBLEPLOT C2 * C1;\nBSIZE C3;\nDATLAB C4.", workbook: validBook, sheetID: 0)
        let validRun = try XCTUnwrap(valid.reports.first)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: validBook, runs: [validRun])).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let validPlot = try XCTUnwrap(BubblePlot.panels(in: reopened.runs.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(validPlot.points.map(\.label), [allowed, nil, "Short"])
    }

    func testSessionCommandCreatesBubbleReportWithoutChangingWorksheet() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Y,Size\n1,2,2\n2,4,0\n3,6,8".utf8), name: "Bubbles")
        let result = try SessionCommands.execute("BUBBLEPLOT C2*C1;\nBSIZE C3.", workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertEqual(result.reports.first?.minitabSourceColumns, ["C2", "C1", "C3"])
        let bubbles = try XCTUnwrap(BubblePlot.panels(in: result.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(bubbles.points.map(\.row), [1, 3])
        XCTAssertEqual(bubbles.points.map(\.value), [2, 8])
        XCTAssertEqual(bubbles.diameterFraction(bubbles.points[1]), 0.20, accuracy: 1e-12)
        XCTAssertEqual(bubbles.diameterFraction(bubbles.points[0]), 0.10, accuracy: 1e-12)
    }

    func testPanelsKeepOneSizeScaleAndTheSameGroupColors() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Group,Panel\n1,2,100,A,A\n10,3,25,B,A\n100,4,25,B,B\n10,5,10,,B".utf8),
                                               name: "Panels")
        let command = """
        BUBBLEPLOT C2*C1;
          BSIZE C3;
          BSYMBOL C4;
          BSCALE 30;
          COLOR 25 74;
          PANEL C5;
          RC 1 2;
          MARGIN .04;
          NOMISS;
          DATLAB;
          ROWNUM;
          SCALE 1;
          MIN 1;
          MAX 100;
          LOGS 10.
        """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let panels = BubblePlot.panels(in: tables).map(\.plot)
        XCTAssertEqual(panels.map(\.panel), ["Panel = A", "Panel = B"])
        XCTAssertEqual(panels.map { $0.points.map(\.row) }, [[1, 2], [3]])
        XCTAssertEqual(panels.map { $0.points.map(\.label) }, [["1", "2"], ["3"]])
        XCTAssertEqual(panels.map { $0.groupColors.map(\.code) }, [[25, 74], [74]])
        XCTAssertTrue(panels.allSatisfy { $0.maximumValue == 100 && $0.x.domain == 0...2 && $0.layout?.columns == 2 })
        let second = try XCTUnwrap(panels.last)
        XCTAssertEqual(second.diameterFraction(try XCTUnwrap(second.points.first)), 0.15, accuracy: 1e-12)
        XCTAssertEqual(second.x.position(10), 0.5, accuracy: 1e-12)

        let absolute = try SessionCommands.execute("BUBBLEPLOT C2*C1;\nBSIZE C3;\nNOSCALE;\nEXCLUDE;\nROWS 1.",
                                                  workbook: book, sheetID: 0)
        let direct = try XCTUnwrap(BubblePlot.panels(in: absolute.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(direct.points.map(\.row), [2, 3, 4])
        XCTAssertEqual(direct.diameterFraction(try XCTUnwrap(direct.points.first)), 0.25, accuracy: 1e-12)
    }

    func testLoanApplicantMatchesBubblesAndReopensMPX() throws {
        struct Reference: Decodable {
            struct Point: Decodable { let row: Int; let x: Double; let y: Double; let size: Double }
            let observations: [Point]
        }
        let path = ProcessInfo.processInfo.environment["MINITAB_BUBBLE_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/bubble-plot"
        let folder = URL(fileURLWithPath: path)
        let worksheet = folder.deletingLastPathComponent().appendingPathComponent("correlation/LoanApplicant.MWX")
        let file = folder.appendingPathComponent("loan-applicant-bubbles.json")
        guard [worksheet, file].allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("Set MINITAB_BUBBLE_SAMPLES to the reference directory beside correlation/LoanApplicant.MWX.")
        }
        let workbook = try WorkbookReading.read(worksheet)
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: file))
        let result = try SessionCommands.execute("BUBBLEPLOT C6*C1;\nBSIZE C7.", workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let bubbles = try XCTUnwrap(BubblePlot.panels(in: tables).first?.plot)
        let expected = reference.observations.filter { $0.size > 0 }
        XCTAssertEqual(bubbles.points.count, 29)
        XCTAssertEqual(bubbles.points.map(\.row), expected.map(\.row))
        XCTAssertEqual(bubbles.points.map(\.value), expected.map(\.size))
        XCTAssertEqual(bubbles.scatter.points.map(\.x), expected.map(\.x))
        XCTAssertEqual(bubbles.scatter.points.map(\.y), expected.map(\.y))
        XCTAssertEqual(bubbles.maximumValue, 22000)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report])).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        XCTAssertEqual(restored.runs.first?.minitabTables, tables)
        XCTAssertEqual(restored.workbook.sheets.first?.columns.map(\.values), workbook.sheets.first?.columns.map(\.values))
    }
}
