import XCTest
@testable import SigmaCore

final class SplitPlotANOVATests: XCTestCase {
    func testIndependentLeastSquaresReferenceAndRowPermutation() throws {
        // Nested least-squares fits with whole-plot indicators. F tails from scipy.stats.f.sf.
        let y: [Double] = [11,14,10,17,9,12,12,14,18,20,17,16,14,19,16,21]
        for order in [Array(y.indices), y.indices.map { ($0 * 7 + 3) % 16 }] {
            func column(_ id: String, _ value: (Int) -> Double) -> Column {
                Column(id: id, name: id, kind: .numeric, values: order.map { .number(value($0)) })
            }
            let rows = try SplitPlotANOVA.fit(response: column("C1") { y[$0] },
                wholePlots: column("C2") { Double($0 / 4) },
                hardFactor: column("C3") { Double($0 / 8) },
                easyFactor: column("C4") { Double($0 % 2) }).rows
            XCTAssertEqual(rows.map(\.df), [1, 2, 1, 1, 10, 15])
            for (row, ss) in zip(rows, [110.25, 3.25, 42.25, 1, 37.25, 194]) {
                XCTAssertEqual(row.sumSquares, ss, accuracy: 1e-10)
            }
            for (i, f, p) in [(0, 67.84615384615384, 0.01442116562574264),
                              (2, 11.34228187919463, 0.007147476535610366),
                              (3, 0.2684563758389261, 0.6156381692655111)] {
                XCTAssertEqual(try XCTUnwrap(rows[i].f), f, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(rows[i].p), p, accuracy: 1e-10)
            }
        }
    }

    private struct Fixture {
        var response: Column
        var wholePlots: Column
        var hard: Column
        var easy: Column
    }

    private func mainFixture() -> Fixture {
        Fixture(
            response: Column(id: "C1", name: "Strength", kind: .numeric,
                             values: [10.0, 14, 12, 15, 11, 13, 20, 27, 23, 29, 21, 30].map(Cell.number)),
            wholePlots: Column(id: "C2", name: "WholePlots", kind: .numeric,
                               values: [1.0, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6].map(Cell.number)),
            hard: Column(id: "C3", name: "Temperature", kind: .text,
                         values: Array(repeating: Cell.text("low"), count: 6)
                            + Array(repeating: Cell.text("high"), count: 6)),
            easy: Column(id: "C4", name: "Catalyst", kind: .numeric,
                         values: [-1.0, 1, -1, 1, -1, 1, -1, 1, -1, 1, -1, 1].map(Cell.number))
        )
    }

    private func replicateFixture() -> Fixture {
        Fixture(
            response: Column(id: "C1", name: "Y", kind: .numeric,
                             values: [10.0, 12, 14, 16, 11, 13, 15, 17, 20, 22, 25, 27, 21, 23, 28, 30].map(Cell.number)),
            wholePlots: Column(id: "C2", name: "WholePlots", kind: .numeric,
                               values: [1.0, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4].map(Cell.number)),
            hard: Column(id: "C3", name: "Hard", kind: .text,
                         values: Array(repeating: Cell.text("low"), count: 8)
                            + Array(repeating: Cell.text("high"), count: 8)),
            easy: Column(id: "C4", name: "Easy", kind: .numeric,
                         values: [-1.0, -1, 1, 1, -1, -1, 1, 1, -1, -1, 1, 1, -1, -1, 1, 1].map(Cell.number))
        )
    }

    private func assertInvalid(_ data: Fixture, contains fragment: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(
            try SplitPlotANOVA.fit(response: data.response, wholePlots: data.wholePlots,
                                   hardFactor: data.hard, easyFactor: data.easy),
            file: file, line: line
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains(fragment), error.localizedDescription,
                          file: file, line: line)
        }
    }

    func testReportPreservesBothErrorsAndSourceColumnsAfterReopen() throws {
        let data = mainFixture()
        let sheet = Worksheet(id: 1, name: "Опыт", rowCount: 12,
                              columns: [data.response, data.wholePlots, data.hard, data.easy])
        let result = try SplitPlotANOVA.fit(response: data.response, wholePlots: data.wholePlots,
                                            hardFactor: data.hard, easyFactor: data.easy)
        let run = result.report(in: sheet, response: data.response, wholePlots: data.wholePlots,
                                hardFactor: data.hard, easyFactor: data.easy)
        let project = SigmaProject(workbook: Workbook(name: "План", sheets: [sheet]), runs: [run])
        let reopened = try SigmaProject.decode(project.encode())
        let saved = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(saved, run)
        XCTAssertFalse(reopened.isOutdated(saved))
        let parts = try ResultOutputExport.prepare(saved, source: .current)
        XCTAssertEqual(parts.compactMap { if case .table(let t) = $0 { t } else { nil } }, saved.minitabTables)
        XCTAssertEqual(saved.minitabSourceColumns, ["C1", "C2", "C3", "C4"])
        XCTAssertTrue(parts.contains(.metrics(saved.metrics)))
        var abbreviated = saved
        abbreviated.minitabCommandLines = ["SPFA; RESPONSE C1; FACTOR C3 C4; HTCHANGE C3; WPID C2; TERMS C3 C4 C3*C4."]
        XCTAssertEqual(try ResultOutputExport.prepare(abbreviated, source: .current), parts)
        abbreviated.minitabCommandLines = ["SPFAILURES C1."]
        XCTAssertThrowsError(try ResultOutputExport.prepare(abbreviated, source: .current))
        var unsupported = saved
        unsupported.minitabOutputText = ["Дополнение"]
        XCTAssertThrowsError(try ResultOutputExport.prepare(unsupported, source: .current))
        let table = try XCTUnwrap(saved.minitabTables?.last)
        XCTAssertEqual(table.rows.map { $0[0] }, result.rows.map { .text($0.source) })
        for i in [1, 4, 5] {
            XCTAssertEqual(Array(table.rows[i].suffix(2)), [.missing, .missing])
        }
        XCTAssertEqual(table.rows[0][4], .number(187.5))
    }

    func testLargeOriginPreservesBothErrorTerms() throws {
        let sample = mainFixture()
        var shifted = sample.response
        shifted.values = try sample.response.values.map { .number(-1e16 + 2 * (try XCTUnwrap($0.number))) }
        let rows = try SplitPlotANOVA.fit(response: shifted, wholePlots: sample.wholePlots,
                                           hardFactor: sample.hard, easyFactor: sample.easy).rows
        for (row, ss) in zip(rows, [1875.0, 40, 961.0 / 3, 169.0 / 3, 40.0 / 3, 2305]) {
            XCTAssertEqual(row.sumSquares, ss, accuracy: 1e-10)
        }
        XCTAssertEqual(try XCTUnwrap(rows.first?.p), 0.00016476418087291167, accuracy: 1e-12)
    }

    func testBalancedRepeatedWholePlotsMatchesHandCalculatedANOVA() throws {
        let data = mainFixture()
        let result = try SplitPlotANOVA.fit(response: data.response, wholePlots: data.wholePlots,
                                            hardFactor: data.hard, easyFactor: data.easy)
        XCTAssertEqual(result.observations, 12)
        XCTAssertEqual(result.wholePlots, 6)
        XCTAssertEqual(result.wholePlotsPerHardLevel, 3)
        XCTAssertEqual(result.subplotReplicates, 1)
        XCTAssertEqual(result.wholePlotErrorDF, 4)
        XCTAssertEqual(result.subplotErrorDF, 4)

        let rows = result.rows
        XCTAssertEqual(rows.map(\.source),
                       ["Temperature", "Ошибка целых участков", "Catalyst", "Temperature*Catalyst",
                        "Ошибка подучастков", "Всего"])
        XCTAssertEqual(rows.map(\.df), [1, 4, 1, 1, 4, 11])

        // Manual: N=12, r=3, s=1; A means 12.5/25, B means 97/6 and 128/6,
        // interaction contrast 13/3; SS_A = 3*(25/2)^2 = 468.75,
        // SS_B = 3*(31/6)^2 = 961/12, SS_AB = 3*(13/3)^2/4 = 169/12,
        // SS_WPErr = 2*(1.5+3.5) = 10, SS_SubErr = 10/3, SS_Total = 2305/4.
        XCTAssertEqual(rows[0].sumSquares, 468.75, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[0].meanSquare), 468.75, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[0].f), 187.5, accuracy: 1e-10)
        // F(1,4): p = 1 - 3/2*sin(theta) + 1/2*sin(theta)^3, sin(theta)=sqrt(F/(F+4)).
        XCTAssertEqual(try XCTUnwrap(rows[0].p), 0.00016476418087291167, accuracy: 1e-12)
        XCTAssertEqual(rows[1].sumSquares, 10, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[1].meanSquare), 2.5, accuracy: 1e-12)
        XCTAssertNil(rows[1].f)
        XCTAssertNil(rows[1].p)
        XCTAssertEqual(rows[2].sumSquares, 961.0 / 12, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[2].meanSquare), 961.0 / 12, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[2].f), 96.1, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(rows[2].p), 0.000606962046986459, accuracy: 1e-12)
        XCTAssertEqual(rows[3].sumSquares, 169.0 / 12, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[3].meanSquare), 169.0 / 12, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[3].f), 16.9, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(rows[3].p), 0.014720593813730143, accuracy: 1e-12)
        XCTAssertEqual(rows[4].sumSquares, 10.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[4].meanSquare), 5.0 / 6, accuracy: 1e-12)
        XCTAssertNil(rows[4].f)
        XCTAssertNil(rows[4].p)
        XCTAssertEqual(rows[5].sumSquares, 2305.0 / 4, accuracy: 1e-12)
        XCTAssertNil(rows[5].meanSquare)
        XCTAssertNil(rows[5].f)
        XCTAssertNil(rows[5].p)
        XCTAssertEqual(rows[0].sumSquares + rows[1].sumSquares + rows[2].sumSquares
                       + rows[3].sumSquares + rows[4].sumSquares, rows[5].sumSquares, accuracy: 1e-12)
        let decoded = try JSONDecoder().decode(SplitPlotANOVA.Result.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(decoded, result)
    }

    func testSubplotReplicatesAndBalancedErrorsMatchHandCalculatedANOVA() throws {
        let data = replicateFixture()
        let result = try SplitPlotANOVA.fit(response: data.response, wholePlots: data.wholePlots,
                                            hardFactor: data.hard, easyFactor: data.easy)
        XCTAssertEqual(result.observations, 16)
        XCTAssertEqual(result.wholePlots, 4)
        XCTAssertEqual(result.wholePlotsPerHardLevel, 2)
        XCTAssertEqual(result.subplotReplicates, 2)
        XCTAssertEqual(result.wholePlotErrorDF, 2)
        XCTAssertEqual(result.subplotErrorDF, 10)

        let rows = result.rows
        XCTAssertEqual(rows.map(\.source),
                       ["Hard", "Ошибка целых участков", "Easy", "Hard*Easy", "Ошибка подучастков", "Всего"])
        XCTAssertEqual(rows.map(\.df), [1, 2, 1, 1, 10, 15])
        // Manual: r=2, s=2; cell means 11.5, 15.5, 21.5, 27.5 -> D_A=11, D_B=5, C=2.
        // SS_A=484, SS_WPErr=10, SS_B=100, SS_AB=4; within-subcell SS=16,
        // easy x whole-plot(A) SS=2, subplot error SS=18; total SS=616.
        XCTAssertEqual(rows[0].sumSquares, 484, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[0].meanSquare), 484, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[0].f), 96.8, accuracy: 1e-10)
        // F(1,2): p = 1 - sqrt(F/(F+2)).
        XCTAssertEqual(try XCTUnwrap(rows[0].p), 0.010173204535135372, accuracy: 1e-12)
        XCTAssertEqual(rows[1].sumSquares, 10, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[1].meanSquare), 5, accuracy: 1e-12)
        XCTAssertNil(rows[1].f)
        XCTAssertNil(rows[1].p)
        XCTAssertEqual(rows[2].sumSquares, 100, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[2].meanSquare), 100, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[2].f), 500.0 / 9, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(rows[2].p), 2.176065268912103e-05, accuracy: 1e-12)
        XCTAssertEqual(rows[3].sumSquares, 4, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[3].meanSquare), 4, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[3].f), 20.0 / 9, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(rows[3].p), 0.16688959581639695, accuracy: 1e-12)
        XCTAssertEqual(rows[4].sumSquares, 18, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[4].meanSquare), 1.8, accuracy: 1e-12)
        XCTAssertNil(rows[4].f)
        XCTAssertNil(rows[4].p)
        XCTAssertEqual(rows[5].sumSquares, 616, accuracy: 1e-12)
        XCTAssertNil(rows[5].meanSquare)
        XCTAssertNil(rows[5].f)
        XCTAssertNil(rows[5].p)
        XCTAssertEqual(rows[0].sumSquares + rows[1].sumSquares + rows[2].sumSquares
                       + rows[3].sumSquares + rows[4].sumSquares, rows[5].sumSquares, accuracy: 1e-12)
    }

    func testRejectsMissingValuesAndInvalidInputs() {
        var data = mainFixture()
        data.response.values[3] = .missing
        assertInvalid(data, contains: "пропуск")

        data = mainFixture()
        data.wholePlots.values[2] = .missing
        assertInvalid(data, contains: "пропуск")

        data = mainFixture()
        data.hard.values[0] = .missing
        assertInvalid(data, contains: "пропуск")

        data = mainFixture()
        data.response.values[0] = .number(.nan)
        assertInvalid(data, contains: "конечным числом")

        data = mainFixture()
        data.easy.values[11] = .number(2)
        assertInvalid(data, contains: "ровно два уровня")

        data = mainFixture()
        data.easy.values = Array(repeating: Cell.number(-1), count: 12)
        assertInvalid(data, contains: "ровно два уровня")

        data = mainFixture()
        data.response.kind = .text
        data.response.values = data.response.values.map { Cell.text($0.text) }
        assertInvalid(data, contains: "числовым")

        data = mainFixture()
        data.hard.id = data.easy.id
        assertInvalid(data, contains: "разные столбцы")

        data = mainFixture()
        data.response.values = []
        data.wholePlots.values = []
        data.hard.values = []
        data.easy.values = []
        assertInvalid(data, contains: "Нет данных")
    }

    func testRejectsUnbalancedWholePlotStructure() {
        var data = mainFixture()
        data.easy.values[1] = .number(-1)
        assertInvalid(data, contains: "отсутствует один из уровней")

        data = mainFixture()
        data.hard.values[1] = .text("high")
        assertInvalid(data, contains: "содержит разные уровни")

        data = mainFixture()
        data.response.values = Array(data.response.values.prefix(10))
        data.wholePlots.values = Array(data.wholePlots.values.prefix(10))
        data.hard.values = Array(data.hard.values.prefix(10))
        data.easy.values = Array(data.easy.values.prefix(10))
        assertInvalid(data, contains: "Несбалансированный")

        data = replicateFixture()
        data.easy.values[1] = .number(1)
        assertInvalid(data, contains: "Несбалансированный")

        data = replicateFixture()
        data.response.values = Array(data.response.values.prefix(15))
        data.wholePlots.values = Array(data.wholePlots.values.prefix(15))
        data.hard.values = Array(data.hard.values.prefix(15))
        data.easy.values = Array(data.easy.values.prefix(15))
        assertInvalid(data, contains: "Несбалансированный")
    }

    func testRejectsInsufficientDegreesOfFreedomWithoutFallback() {
        let response = Column(id: "C1", name: "Y", kind: .numeric,
                              values: [10.0, 14, 20, 27].map(Cell.number))
        let wholePlots = Column(id: "C2", name: "WholePlots", kind: .numeric,
                                values: [1.0, 1, 2, 2].map(Cell.number))
        let hard = Column(id: "C3", name: "Hard", kind: .text,
                          values: [.text("low"), .text("low"), .text("high"), .text("high")])
        let easy = Column(id: "C4", name: "Easy", kind: .numeric,
                          values: [-1.0, 1, -1, 1].map(Cell.number))
        XCTAssertThrowsError(
            try SplitPlotANOVA.fit(response: response, wholePlots: wholePlots,
                                   hardFactor: hard, easyFactor: easy)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Недостаточно степеней свободы"),
                          error.localizedDescription)
        }

        let repeatedResponse = Column(id: "C1", name: "Y", kind: .numeric,
                                      values: [10.0, 11, 14, 15, 20, 21, 27, 28].map(Cell.number))
        let repeatedWholePlots = Column(id: "C2", name: "WholePlots", kind: .numeric,
                                        values: [1.0, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        let repeatedHard = Column(id: "C3", name: "Hard", kind: .text,
                                  values: Array(repeating: Cell.text("low"), count: 4)
                                     + Array(repeating: Cell.text("high"), count: 4))
        let repeatedEasy = Column(id: "C4", name: "Easy", kind: .numeric,
                                  values: [-1.0, -1, 1, 1, -1, -1, 1, 1].map(Cell.number))
        XCTAssertThrowsError(
            try SplitPlotANOVA.fit(response: repeatedResponse, wholePlots: repeatedWholePlots,
                                   hardFactor: repeatedHard, easyFactor: repeatedEasy)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Недостаточно степеней свободы"),
                          error.localizedDescription)
        }
    }
}
