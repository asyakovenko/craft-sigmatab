import Foundation
import os
import XCTest
@testable import SigmaCore

final class OneVarianceTests: XCTestCase {
    func testBonettUsesUnroundedSpreadInAllThreeCommands() throws {
        for unit in [1.0, Double.leastNonzeroMagnitude] {
            let values = [[1, 1, 2, 3, 4, 4, 5, 7], [0, 3, 4, 4, 7, 9, 11, 15]]
            let columns = zip(["C1", "C2"], values).map { id, data in
                Column(id: id, name: id, kind: .numeric, values: data.map { .number(Double($0) * unit) })
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 8, columns: columns)
            let result = try SessionCommands.execute("""
                ONEV C1;
                  STDEV;
                  STEST \(5 * unit).
                TWOVARIANCES C1 C2.
                VARTEST C1-C2;
                  UNSTACKED.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            XCTAssertEqual(saved.runs.count, 3)
            for (i, report) in saved.runs.enumerated() {
                let table = try XCTUnwrap(report.minitabTables?.first { $0.headers.last == "p-value" })
                XCTAssertEqual(try XCTUnwrap(table.rows.first?.last?.number),
                               i == 0 ? 0.0317066853485987 : 0.0688650678048135, accuracy: 1e-12)
            }
        }
    }

    func testVarianceReportsRoundHalfwayValuesAfterDividingByDegreesOfFreedom() throws {
        // For 0...(n-1), sample variance is n(n+1)/12. The two ties round in opposite directions.
        let unit = 0x1p-537
        for (n, rounded, p) in [(5, 2.0, 0.7107284141291443), (6, 4.0, 0.9935602354099848)] {
            let columns = [1, 2].map { k in
                Column(id: "C\(k)", name: "X\(k)", kind: .numeric,
                       values: (0..<n).map { Cell.number(Double($0 * k) * unit) })
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: n, columns: columns)
            let result = try SessionCommands.execute("""
                ONEV C1;
                  STDEV;
                  STEST \(2 * unit).
                TWOVARIANCES C1 C2;
                  STDEV.
                VARTEST C1-C2;
                  UNSTACKED;
                  VARIANCES C3.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let expected = Cell.number(rounded * Double.leastNonzeroMagnitude)
            XCTAssertEqual(project.runs.count, 3)
            for report in project.runs.prefix(2) {
                XCTAssertEqual(report.minitabTables?.first?.rows.first?[3], expected)
            }
            XCTAssertEqual(project.workbook.sheets[0].columns.last?.values.first, expected)
            let probability = try XCTUnwrap(project.runs.first?.minitabTables?.last?.rows.last?.last?.number)
            XCTAssertEqual(probability, p, accuracy: 1e-10)
        }
    }

    func testVarianceReportsPreserveRepresentableDecisionsAndWarnAboutMissingSquares() throws {
        let a = [-8, 8, -2, 2, -3, 3, -2, 2, -1, 1, -8, 8]
        let b = [-2, 4, -7, 9, -8, 10, -3, 5, -8, 10, -8, 10]
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let columns = zip(["C1", "C2"], [a, b]).map { id, sample in
                Column(id: id, name: id, kind: .numeric, values: sample.map { .number(Double($0) * unit) })
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: a.count, columns: columns)
            let book = Workbook(name: sheet.name, sheets: [sheet])
            let result = try SessionCommands.execute("""
                ONEV C1;
                  STDEV;
                  STEST \(8 * unit).
                TWOVARIANCES C1 C2;
                  STDEV;
                  GINTERVAL.
                VARTEST C1-C2;
                  UNSTACKED;
                  STDEVS C3;
                  VARIANCES C4.
                ONEV 12 \(5 * unit);
                  STDEV;
                  STEST \(8 * unit).
                TWOVARIANCES 12 \(5 * unit) 12 \(8 * unit);
                  STDEV.
                """, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            let pair = [0.04840529623557753, 0.01641533259298863]
            let expected = [[0.09718953404562933, 0.09901405629838118], pair, pair,
                            [0.07917099554507978], [0.13420177196922237]]
            XCTAssertEqual(saved.runs.count, expected.count)
            for (report, probabilities) in zip(saved.runs, expected) {
                let rows = try XCTUnwrap(report.minitabTables?.last { $0.headers.last == "p-value" }?.rows)
                XCTAssertEqual(rows.count, probabilities.count)
                for (row, p) in zip(rows, probabilities) {
                    XCTAssertEqual(try XCTUnwrap(row.last?.number), p, accuracy: 1e-12)
                }
                if unit == 0x1p-560 || unit == 0x1p515 {
                    XCTAssertTrue(report.parameters.contains { $0.contains("диапазон") })
                }
            }
            let stored = saved.workbook.sheets[0].columns
            XCTAssertEqual(try XCTUnwrap(stored.first { $0.id == "C3" }?.values.first?.number) / unit,
                           sqrt(292.0 / 11), accuracy: 1e-12)
            let variance = stored.first { $0.id == "C4" }?.values.first
            if unit == 0x1p-560 || unit == 0x1p515 {
                XCTAssertEqual(variance, .missing)
            } else {
                XCTAssertEqual(try XCTUnwrap(variance?.number), (292.0 / 11 * unit) * unit, accuracy: 1e-12 * unit * unit)
            }
        }
    }

    func testVarianceTestsKeepSmallDeviationsAtLargeOffsets() throws {
        let samples: [[Double]] = [[0, -10, -8, 6, -2, 2], [-6, -4, 14, 10, -16, 12], [6, -14, -14, 6, 4, -20]]
        let columns = samples.enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: "X\(index + 1)", kind: .numeric, values: values.map { .number(1e16 + $0) })
        }
        let sheet = Worksheet(id: 0, name: "Study", rowCount: 6, columns: columns)
        let output = try SessionCommands.execute("""
            ONEV C1;
              VTEST 100.
            TWOVARIANCES C1 C2;
              VTEST 1.
            VARTEST C1-C3;
              UNSTACKED.
            """, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 3)
        let expected = [[0.2500279149994446, 0.2583771959693378], [0.12258524952574693, 0.03433744614286755],
                        [0.11895842082737637, 0.01669672538994057]]
        for (report, probabilities) in zip(output.reports, expected) {
            let tables = try XCTUnwrap(report.minitabTables)
            let rows = try XCTUnwrap(tables.last { $0.headers.last == "p-value" }?.rows)
            XCTAssertEqual(rows.count, probabilities.count)
            for (row, p) in zip(rows, probabilities) {
                XCTAssertEqual(try XCTUnwrap(row.last?.number), p, accuracy: 1e-10)
            }
        }
    }

    func testOpenMinitabProjectOnSmallStack() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ONE_VARIANCE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ONE_VARIANCE_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("BeamLength-ONEV.mpx")
        let expected = try WorkbookReading.openProject(file)
        let bytes = try Data(contentsOf: file)
        let invalid = Data("invalid archive".utf8)
        let expectedError: String
        do { _ = try WorkbookReading.readMinitab(invalid, isProject: true); XCTFail("Expected invalid archive"); return }
        catch { expectedError = error.localizedDescription }
        let state = OSAllocatedUnfairLock<Result<(SigmaProject, Workbook, String), Error>?>(initialState: nil)
        let finished = DispatchSemaphore(value: 0)
        let worker = Thread {
            let result = Result {
                let project = try WorkbookReading.openProject(file)
                let workbook = try WorkbookReading.readMinitab(bytes, isProject: true)
                do { _ = try WorkbookReading.readMinitab(invalid, isProject: true); return (project, workbook, "") }
                catch { return (project, workbook, error.localizedDescription) }
            }
            state.withLock { $0 = result }
            finished.signal()
        }
        worker.stackSize = 384 * 1024
        worker.start()
        XCTAssertEqual(finished.wait(timeout: .now() + 30), .success)
        let (project, workbook, error) = try XCTUnwrap(state.withLock { $0 }).get()
        XCTAssertEqual(project.workbook.sheets.map(\.columns), expected.workbook.sheets.map(\.columns))
        XCTAssertEqual(project.runs.map(\.minitabTables), expected.runs.map(\.minitabTables))
        XCTAssertEqual(project.runs.map(\.inputs), expected.runs.map(\.inputs))
        XCTAssertEqual(project.runs.map(\.parameters), expected.runs.map(\.parameters))
        XCTAssertEqual(workbook.sheets.map(\.columns), expected.workbook.sheets.map(\.columns))
        XCTAssertEqual(error, expectedError)
    }

    func testConcurrentMinitabReadsOnSmallStacks() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ONE_VARIANCE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ONE_VARIANCE_SAMPLES is not set")
        }
        let root = URL(fileURLWithPath: folder)
        let files = [root.appendingPathComponent("BeamLength-ONEV.mpx"), root.appendingPathComponent("BeamLength.MWX")]
        let failures = OSAllocatedUnfairLock<[String]>(initialState: [])
        let group = DispatchGroup()
        var workers: [Thread] = []
        for index in 0..<4 {
            group.enter()
            let worker = Thread {
                defer { group.leave() }
                do {
                    let result = try WorkbookReading.openProject(files[index % files.count])
                    if result.workbook.sheets.isEmpty { failures.withLock { $0.append("Empty worksheet \(index)") } }
                } catch {
                    failures.withLock { $0.append(error.localizedDescription) }
                }
            }
            worker.stackSize = 384 * 1024
            workers.append(worker)
            worker.start()
        }
        XCTAssertEqual(group.wait(timeout: .now() + 30), .success)
        XCTAssertEqual(failures.withLock { $0 }, [])
        XCTAssertEqual(workers.count, 4)
    }
    func testOfficialBeamLengthAndProjectRoundTrip() async throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ONE_VARIANCE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ONE_VARIANCE_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: folder).appendingPathComponent("BeamLength.MWX")
        let bytes = try Data(contentsOf: input)
        let workbook = try WorkbookReading.read(input)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try await SessionCommands.executeInBackground(
            "ONEV 'Length';\nSTDEV;\nSTEST 1.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows.first?[1], .number(50))
        XCTAssertEqual(try XCTUnwrap(tables[0].rows.first?[2].number), 0.870943284665949, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows.first?[2].number), 0.7044397268848983, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows.first?[3].number), 1.120734109378203, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows.last?[2].number), 0.728, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows.last?[3].number), 1.085, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows.first?[4].number), 0.274561717315956, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows.last?[2].number), 37.1685680501309, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows.last?[4].number), 0.215, accuracy: 0.0005)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    func testSummaryKeepsStrictChiSquareDecisionsAcrossUnits() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        for scale in [0x1p-400, 1.0, 0x1p400] {
            let square = scale * scale
            for (spread, deviation, reject) in [(2.995732273553991 * square, false, false),
                                               (2.9957322735539913 * square, false, true),
                                               (1.7308183826022854 * scale, true, true)] {
                let mode = deviation ? "STDEV;\nSTEST \(scale)" : "VTEST \(square)"
                let command = "ONEV 3 \(spread);\n\(mode);\nALTERNATIVE 1."
                let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
                XCTAssertNil(result.issue)
                let p = try XCTUnwrap(result.reports.first?.minitabTables?[2].rows.first?[4].number)
                XCTAssertEqual(p < 0.05, reject, command)
            }
        }
    }

    func testChiSquareBoundsAndMonotonicityAtExtremeScales() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        func result(_ n: Int, _ variance: Double, _ null: Double) throws -> (p: Double, stat: Double, lower: Double) {
            let command = "ONEV \(n) \(variance);\nVTEST \(null);\nALTERNATIVE 1."
            let run = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(run.issue)
            let tables = try XCTUnwrap(run.reports.first?.minitabTables)
            let test = try XCTUnwrap(tables[2].rows.first)
            return try (XCTUnwrap(test[4].number), XCTUnwrap(test[2].number), XCTUnwrap(tables[1].rows.first?[2].number))
        }
        let null = 0x1p-800
        let small = try result(3, 4.4926901459333234e-241, null)
        XCTAssertLessThan(small.p, 0.05)
        XCTAssertEqual(small.lower / null, 1.0000000000000198, accuracy: 1e-15)
        for (n, v) in [(2_000_000, 1.0775699767195894e301), (2_000_000_000, 1.0717002844731058e301)] {
            let a = try result(n, v, 0x1p1000)
            let b = try result(n, v.nextUp, 0x1p1000)
            XCTAssertGreaterThan(b.stat, a.stat)
            XCTAssertLessThan(b.p, a.p)
        }
    }

    func testTinyChiSquareKeepsRepresentableTailsAndDistinguishesZero() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        for sd in [0.0, 0x1p-537, 0x1p-600] {
            let cmd = "ONEV 2 \(sd);\nSTDEV;\nSTEST 1;\nALTERNATIVE -1."
            let run = try SessionCommands.execute(cmd, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(run.issue)
            let test = try XCTUnwrap(run.reports.first?.minitabTables?.last?.rows.first)
            XCTAssertEqual(test[2], sd == 0x1p-600 ? .missing : .number(sd * sd))
            let p = try XCTUnwrap(test[4].number)
            XCTAssertEqual(p, sd * sqrt(2 / Double.pi), accuracy: sd * 1e-14)
        }
    }

    func testSummaryOneSidedAndConflictingHypotheses() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "ONEV 50 0.9;\nSTDEV;\nVTEST 1;\nALTERNATIVE 1;\nCONFIDENCE 90.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[1].rows.count, 1)
        XCTAssertEqual(tables[1].rows.first?[3], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows.first?[2].number), 0.799858706701724, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows.first?[4].number), 0.826159822405323, accuracy: 1e-10)
        let bad = try SessionCommands.execute("ONEV 50 1;\nVTEST 1;\nSTEST 1.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
    }

    func testMultipleColumnsOmitMissingAndKeepChiSquareForSmallSamples() throws {
        let sheet = Worksheet(id: 1, name: "Small", rowCount: 4, columns: [
            Column(id: "C1", name: "Small", kind: .numeric, values: [.number(1), .missing, .number(3), .missing]),
            Column(id: "C2", name: "Larger", kind: .numeric, values: [.number(1), .number(2), .number(3), .number(4)])
        ])
        let result = try SessionCommands.execute("ONEV C1-C2;\nCONFIDENCE 99.",
                                                 workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables.count, 2)
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2"])
        XCTAssertEqual(tables[0].rows.map { $0[1] }, [.number(2), .number(4)])
        XCTAssertEqual(tables[1].rows.first?[2], .missing)
        XCTAssertNotNil(tables[1].rows.dropFirst().first?[2].number)
        XCTAssertNotNil(tables[1].rows.dropFirst(2).first?[2].number)
    }
}
