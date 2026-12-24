import XCTest
@testable import SigmaCore

final class SPCONTAmountTests: XCTestCase {
    private let compositions: [[Double]] = [
        [1, 0, 0], [0, 1, 0], [0, 0, 1],
        [0.5, 0.5, 0], [0.5, 0, 0.5], [0, 0.5, 0.5]
    ]
    private let amounts = [10.0, 20.0]

    private func directPrediction(_ x: Double, _ y: Double, amount: Double) -> Double {
        let fractions = [x, y, 1 - x - y]
        let linear = [10.0, 20.0, 30.0]
        let amountEffect = [2.0, -4.0, 1.0]
        let coded = (amount - 15) / 5
        return fractions.indices.reduce(0.0) { sum, index in
            sum + fractions[index] * (linear[index] + amountEffect[index] * coded)
        }
    }

    private func makeBook() -> (Workbook, Worksheet) {
        var a: [Cell] = [], b: [Cell] = [], c: [Cell] = [], amount: [Cell] = [], response: [Cell] = []
        for total in amounts {
            for fractions in compositions {
                a.append(.number(fractions[0] * total))
                b.append(.number(fractions[1] * total))
                c.append(.number(fractions[2] * total))
                amount.append(.number(total))
                response.append(.number(directPrediction(fractions[0], fractions[1], amount: total)))
            }
        }
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: a),
            Column(id: "C2", name: "B", kind: .numeric, values: b),
            Column(id: "C3", name: "C", kind: .numeric, values: c),
            Column(id: "C4", name: "Amount", kind: .numeric, values: amount),
            Column(id: "C5", name: "Response", kind: .numeric, values: response)
        ]
        let sheet = Worksheet(id: 1, name: "Amount blend", rowCount: response.count, columns: columns)
        return (Workbook(name: "SPCONT amount", sheets: [sheet]), sheet)
    }

    private func run(_ request: String, book: Workbook, sheetID: Int) throws -> SessionCommands.Result {
        try SessionCommands.execute(
            "MIXREG C5 = C1 C2 C3;\nAMOUNT C4;\nINUNIT 2;\nLINEAR;\nDESIGN.\n" + request,
            workbook: book, sheetID: sheetID)
    }

    private func point(in plot: MixtureGrid.Plot, x: Double, y: Double,
                       file: StaticString = #filePath, line: UInt = #line) throws -> MixtureGrid.Point {
        try XCTUnwrap(plot.points.first { abs($0.x - x) < 1e-10 && abs($0.y - y) < 1e-10 },
                      file: file, line: line)
    }

    func testSPCONTType3PredictsAmountPanelsAndReopensFromMPX() throws {
        let (book, sheet) = makeBook()
        let result = try run("""
            SPCONT C5;
            TYPE 3;
            SINGLE C1 C2 C3;
            AMOUNT C4;
            TOTAL 10 20;
            LABEL C4;
            PANEL.
            """, book: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let contourReports = result.reports.filter { report in
            (report.minitabTables ?? []).contains { $0.section == MixtureGrid.settingsSection }
        }
        XCTAssertEqual(contourReports.count, 1)
        let tables = try XCTUnwrap(contourReports.first?.minitabTables)
        let plots = MixtureGrid.Plot.plots(in: tables).map(\.plot)
        guard plots.count == 2 else { return XCTFail("Expected two amount panels") }
        XCTAssertEqual(plots.map(\.settings.kind), [.contour, .contour])
        XCTAssertEqual(plots.map(\.settings.names), [["A", "B", "C"], ["A", "B", "C"]])
        XCTAssertEqual(plots.map(\.settings.fixed), [["Amount = 10"], ["Amount = 20"]])
        XCTAssertEqual(plots.map(\.points.count), [496, 496])
        XCTAssertEqual(plots[0].settings.levels, plots[1].settings.levels)
        XCTAssertEqual(plots[0].settings.scale, plots[1].settings.scale)

        let expectedValues: [[(Double, Double, Double)]] = [
            [(0, 0, 29), (0, 1, 24), (1, 0, 8), (0.2, 0.3, 23.3)],
            [(0, 0, 31), (0, 1, 16), (1, 0, 12), (0.2, 0.3, 22.7)]
        ]
        for (index, plot) in plots.enumerated() {
            for sample in plot.points {
                XCTAssertEqual(sample.z, directPrediction(sample.x, sample.y, amount: amounts[index]), accuracy: 1e-8)
            }
            for (x, y, z) in expectedValues[index] {
                let found = try point(in: plot, x: x, y: y)
                XCTAssertTrue(found.inside)
                XCTAssertEqual(found.z, z, accuracy: 1e-8)
                XCTAssertEqual(found.z, directPrediction(x, y, amount: amounts[index]), accuracy: 1e-8)
            }
        }

        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: target) }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        try MinitabProjectWriting.encode(project).write(to: target)
        let reopened = try WorkbookReading.openProject(target)
        let reopenedTables = try XCTUnwrap(reopened.runs.compactMap(\.minitabTables).first { tables in
            tables.contains { $0.section == MixtureGrid.settingsSection }
        })
        XCTAssertEqual(reopenedTables, tables)
        let restored = MixtureGrid.Plot.plots(in: reopenedTables).map(\.plot)
        guard restored.count == 2 else { return XCTFail("Expected two restored panels") }
        for (i, panel) in restored.enumerated() {
            XCTAssertEqual(panel.samples.map { $0.sample?.rows }, (1...6).map { [$0 + i * 6] })
            XCTAssertEqual(panel.samples.map { $0.sample?.label }, Array(repeating: i == 0 ? "10" : "20", count: 6))
            XCTAssertEqual(panel.samples.first?.x, 1)
            XCTAssertEqual(panel.samples.first?.y, 0)
        }
        XCTAssertEqual(restored.map(\.settings.fixed), [["Amount = 10"], ["Amount = 20"]])
        let restoredInterior = try point(in: restored[1], x: 0.2, y: 0.3)
        XCTAssertEqual(restoredInterior.z, 22.7, accuracy: 1e-8)
    }

    func testSPCONTType3RejectsInvalidAmountAndTotalRequests() throws {
        let (book, sheet) = makeBook()
        let invalid = [
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C3;\nAMOUNT C4;\nPANEL.",
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C3;\nAMOUNT C1;\nTOTAL 10 20;\nPANEL.",
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C4;\nAMOUNT C4;\nTOTAL 10 20;\nPANEL.",
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C3 C4;\nAMOUNT C4;\nTOTAL 10 20;\nPANEL.",
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C3;\nAMOUNT C4;\nTOTAL 10 15;\nPANEL.",
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C3;\nAMOUNT C4;\nTOTAL 10 30;\nPANEL.",
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C3;\nAMOUNT C4;\nTOTAL 10 10;\nPANEL.",
            "SPCONT C5;\nTYPE 3;\nSINGLE C1 C2 C3;\nAMOUNT C4;\nTOTAL 0 10;\nPANEL."
        ]
        for request in invalid {
            let bad = try run(request, book: book, sheetID: sheet.id)
            XCTAssertNotNil(bad.issue, request)
            XCTAssertEqual(bad.worksheet, sheet, request)
        }

        let noAmountModel = try SessionCommands.execute("""
            MIXREG C5 = C1 C2 C3;
            INUNIT 2;
            LINEAR;
            DESIGN.
            SPCONT C5;
            TYPE 3;
            SINGLE C1 C2 C3;
            AMOUNT C4;
            TOTAL 10 20;
            PANEL.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(noAmountModel.issue)
        XCTAssertEqual(noAmountModel.worksheet, sheet)
    }
}
