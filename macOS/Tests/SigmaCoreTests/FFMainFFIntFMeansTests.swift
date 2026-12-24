import XCTest
@testable import SigmaCore

final class FFMainFFIntFMeansTests: XCTestCase {
    private let fittedMain = (101...108).map(Double.init) + [133.0]
    private let fittedInteraction = (101...133).map(Double.init)

    private func cornerBook(fitted: [Cell]) -> Workbook {
        let corners = (0..<16).map { mask in
            (0..<4).map { index in (((mask >> (3 - index)) & 1) == 0 ? -1.0 : 1.0) }
        }
        var columns = (0..<4).map { index in
            Column(id: "C\(index + 1)", name: ["A", "B", "C", "D"][index], kind: .numeric,
                   values: corners.map { Cell.number($0[index]) })
        }
        columns.append(Column(id: "C5", name: "Y", kind: .numeric,
                              values: (1...16).map { Cell.number(Double($0)) }))
        columns.append(Column(id: "C6", name: "CTPT", kind: .numeric,
                              values: Array(repeating: .number(1), count: 16)))
        columns.append(Column(id: "C7", name: "FMEANS", kind: .numeric, values: fitted))
        let rows = max(16, fitted.count)
        for i in columns.indices {
            let padding = rows - columns[i].values.count
            columns[i].values += Array(repeating: .missing, count: padding)
        }
        let sheet = Worksheet(id: 1, name: "DOE", rowCount: rows, columns: columns)
        return Workbook(name: "DOE", sheets: [sheet])
    }

    private func command(_ verb: String, full: Bool = false) -> String {
        var lines = [
            "\(verb) C1 C2 C3 C4;",
            "RESPONSE C5;",
            "INUNIT 0;",
            "LEVELS 1 2 1 2 1 2 1 2;",
            "CTPT C6;"
        ]
        if full { lines.append("FULL;") }
        lines.append("FMEANS C7.")
        return lines.joined(separator: "\n")
    }

    func testFourFactorFFMAINAndFFINTFittedMeansFollowPairOrderAndFullMatrix() throws {
        let mainBook = cornerBook(fitted: fittedMain.map(Cell.number))
        let interactionBook = cornerBook(fitted: fittedInteraction.map(Cell.number))
        let mainResult = try SessionCommands.execute(command("FFMAIN"), workbook: mainBook, sheetID: 1)
        XCTAssertNil(mainResult.issue)
        XCTAssertEqual(mainResult.workbook, mainBook)
        XCTAssertEqual(mainResult.reports.count, 1)
        guard mainResult.reports.count == 1 else { return }
        let main = try XCTUnwrap(mainResult.reports[0].minitabTables)

        let interactionResult = try SessionCommands.execute(
            [command("FFINT"), command("FFINT", full: true)].joined(separator: "\n"),
            workbook: interactionBook, sheetID: 1)
        XCTAssertNil(interactionResult.issue)
        XCTAssertEqual(interactionResult.workbook, interactionBook)
        XCTAssertEqual(interactionResult.reports.count, 2)
        guard interactionResult.reports.count == 2 else { return }
        let half = try XCTUnwrap(interactionResult.reports[0].minitabTables)
        let full = try XCTUnwrap(interactionResult.reports[1].minitabTables)

        XCTAssertEqual(main.count, 5)
        XCTAssertEqual(half.count, 7)
        XCTAssertEqual(full.count, 13)
        guard main.count == 5, half.count == 7, full.count == 13 else { return }

        XCTAssertEqual(main[0].rows.compactMap { $0[2].number }, [133, 133, 133, 133])
        XCTAssertEqual(main.dropFirst().map { $0.rows.compactMap { $0[2].number } },
                       [[101, 102], [103, 104], [105, 106], [107, 108]])
        XCTAssertEqual(Array(half.dropFirst()), [1, 2, 3, 5, 6, 9].map { full[$0] })
        let fullOptions = full[0]
        XCTAssertEqual(fullOptions.rows.map { $0[5].number }, [1, 1, 1, 1])
        let fullPanels = Array(full.dropFirst())
        XCTAssertEqual(fullPanels.map(\.title), [
            "B × A", "C × A", "D × A", "A × B", "C × B", "D × B",
            "A × C", "B × C", "D × C", "A × D", "B × D", "C × D"
        ])
        XCTAssertEqual(fullPanels.map { $0.rows.map { $0[2].number } }, [
            [109, 110, 111, 112], [113, 114, 115, 116], [117, 118, 119, 120],
            [109, 111, 110, 112], [121, 122, 123, 124], [125, 126, 127, 128],
            [113, 115, 114, 116], [121, 123, 122, 124], [129, 130, 131, 132],
            [117, 119, 118, 120], [125, 127, 126, 128], [129, 131, 130, 132]
        ])
    }

    func testFourFactorFittedMeansRejectInteriorGapAndColumnRoleConflictsWithoutChangingWorkbook() throws {
        let mainBook = cornerBook(fitted: fittedMain.map(Cell.number))
        let interactionBook = cornerBook(fitted: fittedInteraction.map(Cell.number))
        var mainGap = fittedMain.map(Cell.number)
        mainGap[6] = .missing
        var interactionGap = fittedInteraction.map(Cell.number)
        interactionGap[13] = .missing
        let gapCases: [(Workbook, String)] = [
            (cornerBook(fitted: mainGap), command("FFMAIN")),
            (cornerBook(fitted: interactionGap), command("FFINT")),
            (cornerBook(fitted: interactionGap), command("FFINT", full: true))
        ]
        for (book, request) in gapCases {
            let failed = try SessionCommands.execute(request, workbook: book, sheetID: 1)
            XCTAssertTrue(failed.issue?.contains("FMEANS") == true, failed.issue ?? request)
            XCTAssertTrue(failed.reports.isEmpty)
            XCTAssertEqual(failed.workbook, book)
        }
        for verb in ["FFMAIN", "FFINT"] {
            let book = verb == "FFMAIN" ? mainBook : interactionBook
            for conflict in ["C1", "C5", "C6"] {
                let request = command(verb).replacingOccurrences(of: "FMEANS C7.", with: "FMEANS \(conflict).")
                let failed = try SessionCommands.execute(request, workbook: book, sheetID: 1)
                XCTAssertTrue(failed.issue?.contains("разные столбцы") == true, failed.issue ?? request)
                XCTAssertTrue(failed.reports.isEmpty)
                XCTAssertEqual(failed.workbook, book)
            }
        }
    }
}
