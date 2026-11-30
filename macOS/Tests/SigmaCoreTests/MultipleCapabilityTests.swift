import XCTest
@testable import SigmaCore

final class MultipleCapabilityTests: XCTestCase {
    private func sample(_ name: String) throws -> Workbook {
        let directory = ProcessInfo.processInfo.environment["MINITAB_MULTIPLE_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/multiple-variable-capability"
        let url = URL(fileURLWithPath: directory).appendingPathComponent(name + ".MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(name).MWX.") }
        return try WorkbookReading.read(url)
    }

    func testPinLengthByMachineAndStoredResults() throws {
        let workbook = try sample("PinLength")
        let result = try SessionCommands.execute("""
            MCAPA "Length";
              BY "Machine";
              SIZE 5;
              LSPEC 13;
              USPEC 25;
              GNORMAL;
              NAME C3;
              PPK C4.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let fits = result.reports.compactMap(\.normalCapability)
        XCTAssertEqual(fits.count, 2)
        guard fits.count == 2 else { return }
        for (fit, expected) in zip(fits, [(0.994, 0.909), (0.877, 0.875)]) {
            XCTAssertEqual(try XCTUnwrap(fit.overall?.spread?.estimate), expected.0, accuracy: 0.0005)
            XCTAssertEqual(try XCTUnwrap(fit.overall?.centered?.estimate), expected.1, accuracy: 0.0005)
        }
        XCTAssertEqual(fits.compactMap { $0.probability?.points.count }, fits.map(\.count))
        XCTAssertEqual(fits[0].histogramScale, fits[1].histogramScale)
        let sheet = result.worksheet
        XCTAssertEqual(sheet.columns[2].values.prefix(2).map(\.text), ["1", "2"])
        XCTAssertEqual(sheet.columns[3].sampleNumbers.compactMap { $0 }, fits.compactMap { $0.overall?.centered?.estimate })
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPelletWeightByMachineFitsSeparateWeibullModels() throws {
        let workbook = try sample("PelletWeight")
        let result = try SessionCommands.execute("""
            MNCAPA "Weight";
              BY "Machine";
              WEIBULL;
              LSPEC 12;
              USPEC 25;
              GPPLOT;
              PPK C3.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let fits = result.reports.compactMap(\.nonnormalCapability)
        XCTAssertEqual(fits.map(\.count), [50, 50])
        for (fit, expected) in zip(fits, [0.91, 0.97]) {
            XCTAssertEqual(try XCTUnwrap(fit.ppk), expected, accuracy: 0.005)
            XCTAssertEqual(fit.options.distribution, .weibull)
        }
        XCTAssertEqual(fits.compactMap { $0.probability?.points.count }, [50, 50])
        XCTAssertNotNil(fits.first?.histogramScale)
        XCTAssertEqual(fits.first?.histogramScale, fits.last?.histogramScale)
    }

    func testColumnsAcceptSeparateSubgroupsAndSpecificationLimits() throws {
        let columns = [
            Column(id: "C1", name: "Shift A", kind: .numeric, values: [5, 6, 7, 6, 8, 9].map(Cell.number)),
            Column(id: "C2", name: "Shift B", kind: .numeric, values: [10, 13, 12, 11, 14, 15].map(Cell.number)),
        ]
        let sheet = Worksheet(id: 1, name: "Shifts", rowCount: 6, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            MCAPA C1-C2;
              SIZE 2 3;
              LSPEC 2 9;
              USPEC 11 19;
              GHISTOGRAM;
              DSCALING;
              MINIMUM 1 8;
              MAXIMUM 12 20.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fits = result.reports.compactMap(\.normalCapability)
        XCTAssertEqual(fits.map(\.subgroups), [3, 2])
        XCTAssertEqual(fits.map(\.options.upper), [11, 19])
        XCTAssertEqual(fits.compactMap { $0.histogramScale?.range }, [1...12, 8...20])
        let invalid = try SessionCommands.execute("""
            MCAPA C1-C2;
              SIZE 2 3 4;
              LSPEC 2;
              PPK C3.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
        XCTAssertEqual(invalid.workbook, workbook)
    }

    func testInterleavedByKeysKeepMeasurementAndSubgroupRowsAligned() throws {
        let sheet = Worksheet(id: 1, name: "Shifts", rowCount: 9, columns: [
            Column(id: "C1", name: "Length", kind: .numeric, values: [8, 2, 10, 4, 12, 6, 14, 8, 200].map(Cell.number)),
            Column(id: "C2", name: "Shift", kind: .text,
                   values: ["B", "A", "B", "A", "B", "A", "B", "A"].map(Cell.text) + [.missing]),
            Column(id: "C3", name: "Machine", kind: .numeric, values: [2, 1, 2, 1, 2, 1, 2, 1, 2].map(Cell.number)),
            Column(id: "C4", name: "Batch", kind: .numeric, values: [1, 10, 1, 10, 2, 11, 2, 11, 3].map(Cell.number)),
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            MCAPA C1;
              BY C2 C3;
              SIZE C4;
              LSPEC 0;
              USPEC 20;
              NAME C5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fits = result.reports.compactMap(\.normalCapability)
        XCTAssertEqual(fits.map(\.count), [4, 4])
        XCTAssertEqual(fits.map(\.subgroups), [2, 2])
        XCTAssertEqual(fits.map(\.sampleMean), [5, 11])
        XCTAssertEqual(result.worksheet.columns.last?.values.prefix(2).map(\.text), ["A · 1", "B · 2"])
        XCTAssertTrue(result.reports.first?.title.contains("Shift = A · Machine = 1") == true)
    }

    func testWorksheetStageOrderControlsReportsAndPositionalSpecifications() throws {
        let stages = ["Before", "Pilot", "Improved"]
        let sheet = Worksheet(id: 1, name: "Load Time", rowCount: 12, columns: [
            Column(id: "C1", name: "Seconds", kind: .numeric,
                   values: [9, 4, 3, 10, 5, 4, 11, 4, 3, 12, 6, 6].map(Cell.number)),
            Column(id: "C2", name: "Stage", kind: .text,
                   values: (0..<12).map { .text(stages[$0 % stages.count]) })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            VORDER C2;
              WORKSHEET.
            MCAPA C1;
              BY C2;
              SIZE 1 2 1;
              USPEC 9 5 6;
              NAME C3.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fits = result.reports.compactMap(\.normalCapability)
        XCTAssertEqual(fits.flatMap(\.inputs), stages)
        XCTAssertEqual(fits.map(\.subgroups), [4, 2, 4])
        XCTAssertEqual(fits.map(\.options.upper), [9, 5, 6])
        XCTAssertEqual(result.worksheet.columns.last?.values.prefix(3).map(\.text), stages)
    }
}
