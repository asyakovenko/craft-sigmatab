import Foundation
import os
import XCTest
@testable import SigmaCore

final class OneVarianceTests: XCTestCase {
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
