import XCTest
@testable import SigmaCore

final class NormalCapabilityTests: XCTestCase {
    func testOneSidedCapabilityReportsSurviveMPXWithDisplayOptions() throws {
        let sheet = Worksheet(id: 1, name: "Process", rowCount: 5, columns: [
            Column(id: "C1", name: "Load Time", kind: .numeric, values: [9, 10, 11, 12, 13].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let session = try SessionCommands.execute("""
            CAPA C1 1;
              USPEC 10;
              PPM.
            CAPA C1 1;
              USPEC 10;
              PERCENT;
              ZBENCH.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(session.issue)
        let expected = session.reports.compactMap(\.normalCapability)
        XCTAssertEqual(expected.count, 2)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        var project = SigmaProject(workbook: workbook, runs: session.reports)
        project.sessionHistory = session.history
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.compactMap(\.normalCapability), expected)
        XCTAssertEqual(reopened.workbook.minitabHistory, session.history.map(\.text))
        let observed = reopened.runs.map { run in
            run.minitabTables?.last?.rows.first { $0.first == .text("Выше USL") }?[1].number
        }
        XCTAssertEqual(observed, [600_000, 60])
        XCTAssertTrue(reopened.runs.allSatisfy { !reopened.isOutdated($0) })

        var edited = reopened
        edited.workbook.sheets[0].columns[0].values[0] = .number(14)
        edited.workbook.sheets[0].dataRevision = UUID()
        try MinitabProjectWriting.encode(edited).write(to: url)
        let historical = try WorkbookReading.openProject(url)
        XCTAssertEqual(historical.runs.compactMap(\.normalCapability), expected)
        XCTAssertTrue(historical.runs.allSatisfy(historical.isOutdated))
    }

    func testCapabilityIsInvariantWhenMeasurementsAndSpecsShiftTogether() throws {
        let data = [0.0, 2, 2, 4, 4, 6, 8, 10]
        func fit(_ shift: Double, historical: Bool, between: Bool) throws -> NormalCapability.Result {
            let column = Column(id: "C1", name: "Value", kind: .numeric, values: data.map { .number(shift + $0) })
            var options = NormalCapability.Options(lower: shift - 6, upper: shift + 12)
            if historical { options.historicalMean = shift + 2 }
            if between {
                options.betweenWithin = .init()
                options.sixpack = .init()
            }
            options.confidence = .two
            return try NormalCapability.fit([column], grouping: .size(2), options: options)
        }
        let base = try Statistics.capability(data, subgroup: 2, lower: -6, upper: 12)
        for shift in [-1e16, 1e16] {
            let shifted = try Statistics.capability(data.map { shift + $0 }, subgroup: 2, lower: shift - 6, upper: shift + 12)
            XCTAssertEqual(shifted.cpk, base.cpk, accuracy: 1e-12)
            XCTAssertEqual(shifted.ppk, base.ppk, accuracy: 1e-12)
            for (known, between) in [(false, false), (true, false), (false, true)] {
                let expected = try fit(0, historical: known, between: between)
                let actual = try fit(shift, historical: known, between: between)
                XCTAssertEqual(actual.within, expected.within)
                XCTAssertEqual(actual.overall, expected.overall)
                XCTAssertEqual(actual.ccpk, expected.ccpk)
                if between {
                    let moving = try XCTUnwrap(actual.sixpack?.charts.first { $0.kind == .movingRange })
                    XCTAssertEqual(moving.points.map(\.value), [nil, 2, 2, 4])
                }
            }
        }
    }

    func testPublishedRingCapabilityAndIntervals() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_NORMAL_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/normal-capability"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("PistonRingDiameter.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide PistonRingDiameter.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let session = try SessionCommands.execute("""
            CAPA C1 5;
              LSPEC 73.95;
              USPEC 74.05;
              TARGET 74;
              TWOCI;
              SDT C2;
              SDO C3;
              CP C4;
              CPK C5;
              PPK C6;
              CPM C7;
              EPTW C8;
              EPTO C9;
              CPLC C10;
              CPUC C11.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(session.issue)
        guard session.issue == nil else { return }
        XCTAssertEqual(try value("C2", session), 0.010050862158511233, accuracy: 1e-12)
        XCTAssertEqual(try value("C3", session), 0.01019888039396147, accuracy: 1e-12)
        XCTAssertEqual(try value("C4", session), 1.6582325380467104, accuracy: 1e-11)
        XCTAssertEqual(try value("C5", session), 1.619230908751818, accuracy: 1e-11)
        XCTAssertEqual(try value("C6", session), 1.59573071141233, accuracy: 1e-11)
        XCTAssertEqual(try value("C7", session), 1.6298564248391387, accuracy: 1e-11)
        XCTAssertEqual(try value("C8", session), 0.7712388998231072, accuracy: 1e-8)
        XCTAssertEqual(try value("C9", session), 1.1069795058757654, accuracy: 1e-8)
        XCTAssertEqual(try value("C10", session), 1.42860296, accuracy: 1e-7)
        XCTAssertEqual(try value("C11", session), 1.88748239, accuracy: 1e-7)
        let project = SigmaProject(workbook: session.workbook, runs: session.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testSubgroupIdentifiersAndKnownParameters() throws {
        let sheet = Worksheet(id: 1, name: "Groups", rowCount: 4, columns: [
            .init(id: "C1", name: "Value", kind: .numeric, values: [.number(1), .number(3), .number(4), .number(6)]),
            .init(id: "C2", name: "Batch", kind: .text, values: [.text("A"), .text("A"), .text("B"), .text("B")])
        ])
        let result = try SessionCommands.execute("""
            CAPA C1 C2;
              LSPEC 0;
              LBOUND 1;
              USPEC 7;
              TARGET 4;
              MU 4;
              SIGMA 1.5;
              PERCENT;
              SDT C3;
              CPK C4;
              PPML C5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(try value("C3", result), 1.5)
        XCTAssertEqual(try value("C4", result), 2.0 / 3, accuracy: 1e-12)
    }

    private func value(_ id: String, _ result: SessionCommands.Result) throws -> Double {
        try XCTUnwrap(result.worksheet.columns.first { $0.id == id }?.sampleNumbers.first ?? nil)
    }
}
