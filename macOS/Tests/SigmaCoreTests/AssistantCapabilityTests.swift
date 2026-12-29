import Foundation
import XCTest
@testable import SigmaCore

final class AssistantCapabilityTests: XCTestCase {
    func testMPXRestoresAssistantScoresFromSavedModelEvenWhenSheetChanges() throws {
        let data = [-1.0, 0, 1, -1, 1, -1, 1, -1, 1]
        let col = Column(id: "C1", name: "X", kind: .numeric, values: data.map(Cell.number))
        let sheet = Worksheet(id: 1, name: "W", rowCount: data.count, columns: [col])
        let book = Workbook(name: "Z", sheets: [sheet])
        let session = try SessionCommands.execute("""
            XOCAPA;
              RESPONSE C1;
              USPEC -9.
            XCAPA;
              BASELINE;
              ONECOLUMN C1 1;
              USPEC -9.
            CAPA C1 1;
              USPEC -9;
              OVERALL.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(session.issue)
        let runs = session.reports
        XCTAssertEqual(runs.count, 3)
        for run in runs.prefix(2) {
            XCTAssertEqual(run.metrics.first { $0.name == "Z процесса" }?.value, -9)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        var project = SigmaProject(workbook: book, runs: runs)
        for pass in 0...2 {
            let historical = pass > 0
            if pass == 1 {
                project.workbook.sheets[0].columns[0].values[0] = .number(1000)
                project.workbook.sheets[0].dataRevision = UUID()
            }
            try MinitabProjectWriting.encode(project).write(to: url)
            let saved = try WorkbookReading.openProject(url)
            XCTAssertEqual(saved.runs.map(\.title), runs.map(\.title))
            XCTAssertEqual(saved.runs.prefix(2).map(\.inputs), runs.prefix(2).map(\.inputs))
            XCTAssertEqual(saved.runs.map(\.metrics), runs.map(\.metrics))
            XCTAssertEqual(saved.runs.map(\.normalCapability), runs.map(\.normalCapability))
            XCTAssertTrue(saved.runs.allSatisfy { saved.isOutdated($0) == historical })
            project = saved
        }
    }

    func testCompleteAndSnapshotUsePublishedRingData() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_NORMAL_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/normal-capability"
        let sheet = try sample(folder, "PistonRingDiameter")
        let column = try XCTUnwrap(sheet.columns.first)
        let limits = NormalCapability.Options(lower: 73.95, upper: 74.05, target: 74)
        let complete = try AssistantCapability.continuous([column], grouping: .size(5), snapshot: false,
                                                          options: limits, in: sheet)
        XCTAssertEqual(try XCTUnwrap(complete.normalCapability?.overall?.centered?.estimate), 1.59573071141233, accuracy: 1e-10)
        XCTAssertEqual(complete.normalCapability?.sixpack?.charts.map(\.kind), [.mean, .range])
        XCTAssertNotNil(complete.minitabTables?.first { $0.title == "Карта проверки" }?.rows.first { $0[0] == .text("Устойчивость") })
        let snapshot = try AssistantCapability.continuous([column], grouping: .size(1), snapshot: true,
                                                          options: limits, in: sheet)
        XCTAssertNil(snapshot.normalCapability?.within)
        XCTAssertNil(snapshot.normalCapability?.sixpack)
        XCTAssertEqual(snapshot.normalCapability?.overall, complete.normalCapability?.overall)
        let project = SigmaProject(workbook: Workbook(name: sheet.name, sheets: [sheet]), runs: [complete, snapshot])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let replay = try SessionCommands.execute("""
            XCapa;
              Baseline;
                OneColumn C1 5;
              LSpec 73.95;
              USpec 74.05;
              Target 74.
            XOCapa;
              Response C1;
              LSpec 73.95;
              USpec 74.05;
              Target 74.
            """, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.workbook, project.workbook)
        XCTAssertEqual(replay.reports.map(\.title), [AssistantCapability.completeTitle, AssistantCapability.snapshotTitle])
        XCTAssertEqual(replay.reports.map(\.normalCapability), [complete.normalCapability, snapshot.normalCapability])
        XCTAssertEqual(replay.reports.first?.minitabCommandLines?.first, "XCapa;")

        let bad = try SessionCommands.execute("""
            XCapa;
              Baseline;
              OneColumn C1 5;
              RSubgroups C1;
              USpec 74.05.
            """, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
        XCTAssertTrue(bad.reports.isEmpty)
        XCTAssertEqual(bad.workbook, project.workbook)
    }

    func testAttributeAssistantUsesExactRatesAndSupportsNoDefects() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/attribute-capability"
        let calls = try sample(folder, "UnansweredCalls")
        let binomial = try AssistantCapability.attribute(.binomial, counts: calls.columns[1], sizes: .column(calls.columns[0]),
                                                         maximum: 20, in: calls)
        XCTAssertEqual(try XCTUnwrap(binomial.attributeCapability?.rate.estimate), 511.0 / 5342.0, accuracy: 1e-12)
        XCTAssertEqual(binomial.attributeCapability?.options.tests, [1, 2])
        XCTAssertNotNil(binomial.metrics.first { $0.name == "p (ниже максимума)" })
        let wire = try sample(folder, "WireDefects")
        let poisson = try AssistantCapability.attribute(.poisson, counts: wire.columns[0], sizes: .column(wire.columns[1]),
                                                        maximum: 0.03, in: wire)
        XCTAssertEqual(try XCTUnwrap(poisson.attributeCapability?.rate.estimate), 329.0 / 12406.0, accuracy: 1e-12)
        let empty = Column(id: "C3", name: "Дефекты", kind: .numeric, values: Array(repeating: .number(0), count: 25))
        let zero = try AssistantCapability.attribute(.poisson, counts: empty, sizes: .constant(100), maximum: 0.01, in: wire)
        XCTAssertEqual(zero.attributeCapability?.rate.estimate, 0)
        XCTAssertEqual(zero.attributeCapability?.rate.lower, 0)
        XCTAssertEqual(try XCTUnwrap(zero.attributeCapability?.rate.upper), -log(0.025) / 2500, accuracy: 1e-9)

        let callsBook = Workbook(name: calls.name, sheets: [calls])
        let replay = try SessionCommands.execute("""
            XBCapa;
              Baseline C2 C1;
              Maximum 20.
            """, workbook: callsBook, sheetID: calls.id)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.reports.first?.attributeCapability, binomial.attributeCapability)

        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = """
            XPCapa;
              Baseline C1 C2;
              Laney;
              Maximum 0.03.
            """
        try script.write(to: directory.appending(path: "Capability.MTB"), atomically: true, encoding: .utf8)
        let wireBook = Workbook(name: wire.name, sheets: [wire])
        let result = try SessionCommands.execute("EXECUTE \"Capability.MTB\".", workbook: wireBook,
                                                 sheetID: wire.id, execDirectory: directory)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, wireBook)
        XCTAssertEqual(result.reports.first?.attributeCapability?.chart.kind, .laneyU)
        XCTAssertEqual(result.reports.first?.attributeCapability?.rate, poisson.attributeCapability?.rate)
        let project = SigmaProject(workbook: wireBook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testCompleteCommandReplaysRowSubgroupsAndSizeColumn() throws {
        let columns: [Column] = [
            .init(id: "C1", name: "M1", kind: .numeric, values: [2, 3, 3.5, 4].map(Cell.number)),
            .init(id: "C2", name: "M2", kind: .numeric, values: [2.2, 2.9, 3.8, 4.1].map(Cell.number)),
            .init(id: "C3", name: "Подгруппа", kind: .text, values: ["a", "a", "b", "b"].map(Cell.text))
        ]
        let sheet = Worksheet(id: 0, name: "Измерения", rowCount: 4, columns: columns)
        let book = Workbook(name: "Пригодность", sheets: [sheet])
        let result = try SessionCommands.execute("""
            XCAP;
              BASE;
              RSUB C1-C2;
              LSPE 1;
              USPE 5.
            XCapa;
              Baseline;
              OneColumn C1 C3;
              USpec 5.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.compactMap { $0.normalCapability?.count }, [8, 4])
        XCTAssertEqual(result.reports.compactMap { $0.normalCapability?.subgroups }, [4, 2])
        let snapshot = try AssistantCapability.continuous(Array(columns.prefix(2)), grouping: .size(1), snapshot: true,
                                                          options: .init(lower: 1, upper: 5), in: sheet)
        let runs = result.reports + [snapshot]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: book, runs: runs)
        try MinitabProjectWriting.encode(project).write(to: url)
        let saved = try WorkbookReading.openProject(url)
        XCTAssertEqual(saved.runs.map(\.inputs), [["C1", "C2"], ["C1", "C3"], ["C1", "C2"]])
        XCTAssertEqual(saved.runs.map(\.metrics), runs.map(\.metrics))
        let card = try XCTUnwrap(snapshot.minitabTables?.first)
        let other = MinitabProjectTable(section: nil, title: card.title, headers: card.headers, rows: [[.text("Размер подгрупп"), .number(0), .text("Проверено")]])
        let fit = try XCTUnwrap(snapshot.normalCapability)
        XCTAssertNil(AssistantCapability.savedContinuousTitle(fit, tables: [other]))
    }

    private func sample(_ folder: String, _ name: String) throws -> Worksheet {
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(name).MWX.") }
        return try XCTUnwrap(WorkbookReading.read(url).sheets.first)
    }
}
