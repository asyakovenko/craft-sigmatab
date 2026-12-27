import XCTest
@testable import SigmaCore

final class MultipleCorrespondenceTests: XCTestCase {
    func testExportRejectsDenseIndicatorTableBeforeAllocation() throws {
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: (0..<10_000).map { .number(Double($0 % 50)) }),
            Column(id: "C2", name: "B", kind: .numeric, values: (0..<10_000).map { .number(Double($0 / 50 % 50)) })
        ]
        var display = MultipleCorrespondence.Display()
        display.indicatorTable = true
        let result = try MultipleCorrespondence.fit(columns, display: display)
        XCTAssertEqual(result.columns.count, 100)
        XCTAssertNoThrow(try result.validate())
        let source = try workbook("A,B\n0,0\n1,1\n")
        let run = result.report(in: source.sheets[0], inputs: ["C1", "C2"])
        XCTAssertThrowsError(try ResultOutputExport.plainText(run)) {
            XCTAssertTrue($0.localizedDescription.contains("индикатор"))
        }
        XCTAssertThrowsError(try MinitabProjectWriting.encode(SigmaProject(workbook: source, runs: [run]))) {
            XCTAssertTrue($0.localizedDescription.contains("индикатор"))
        }
    }

    func testOfficialAccidentBlobDataAndPublishedResults() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MCA_SAMPLES"] else {
            throw XCTSkip("MINITAB_MCA_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: folder).appendingPathComponent("AutomobileAccident.MWX")
        let workbook = try WorkbookReading.read(input)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let data = sheet.columns
        XCTAssertTrue(workbook.unhandled.isEmpty)
        XCTAssertEqual(sheet.rowCount, 4831)
        XCTAssertEqual(data.prefix(4).map { $0.sampleNumbers.count }, [4831, 4831, 4831, 4831])
        var display = MultipleCorrespondence.Display()
        display.indicatorTable = true
        display.burtTable = true
        let result = try MultipleCorrespondence.fit(Array(data.prefix(4)), names: data[4], display: display)
        XCTAssertEqual(result.columns.map(\.name), ["Small", "Standard", "NoEject", "Eject", "Collis", "Rollover", "NoSevere", "Severe"])
        XCTAssertEqual(result.observations, 4831)
        XCTAssertEqual(result.variables, 4)
        XCTAssertEqual(result.totalInertia, 1, accuracy: 1e-12)
        let spectrum = [0.4031733547112585, 0.2520251597375809, 0.1898942487193008, 0.15490723683185717]
        for (actual, expected) in zip(result.spectrum, spectrum) { XCTAssertEqual(actual.inertia, expected, accuracy: 1e-11) }
        XCTAssertEqual(result.spectrum[1].cumulative, 0.6552, accuracy: 0.00005)
        let small = result.columns[0]
        XCTAssertEqual(small.mass, 0.0424, accuracy: 0.00005)
        XCTAssertEqual(small.quality, 0.9655, accuracy: 0.00005)
        XCTAssertEqual(small.principal[0], 0.3814, accuracy: 0.00005)
        XCTAssertEqual(abs(small.principal[1]), 2.1394, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(small.contribution[1]), 0.7707, accuracy: 0.00005)
        XCTAssertEqual(result.columns[3].principal[0], 1.6587, accuracy: 0.00005)
        XCTAssertEqual(result.indicator?.first, [0, 2, 4, 6])
        let burt = try XCTUnwrap(result.burt)
        XCTAssertEqual(burt[0][0], 820)
        XCTAssertEqual(burt[0][1], 0)
        XCTAssertEqual(burt[2][3], 0)
        XCTAssertEqual(burt[0][3], burt[3][0])
    }

    func testSupplementaryCategoriesAndIndicatorsShareTheSameFit() throws {
        let sheet = try workbook("A,B,C\n0,0,0\n0,0,1\n0,1,0\n1,0,1\n1,1,0\n1,1,1\n").sheets[0]
        var display = MultipleCorrespondence.Display()
        display.indicatorTable = true
        display.burtTable = true
        let raw = try MultipleCorrespondence.fit(sheet.columns, components: 3, display: display)
        let encoded = raw.columns.indices.map { index in
            Column(id: "C\(10 + index)", name: raw.columns[index].name, kind: .numeric,
                   values: (raw.indicator ?? []).map { .number($0.contains(index) ? 1 : 0) })
        }
        let duplicate = Column(id: "C30", name: "Проверка", kind: .numeric, values: encoded[1].values)
        let fitted = try MultipleCorrespondence.fit(encoded, encoded: true, components: 3,
                                                    supplementary: [duplicate], display: display)
        XCTAssertEqual(fitted.spectrum, raw.spectrum)
        XCTAssertEqual(fitted.columns, raw.columns)
        XCTAssertEqual(fitted.burt, raw.burt)
        XCTAssertEqual(fitted.supplementary.count, 1)
        for (actual, expected) in zip(fitted.supplementary[0].principal, raw.columns[1].principal) {
            XCTAssertEqual(actual, expected, accuracy: 1e-12)
        }
        XCTAssertEqual(fitted.coordinates()[0].values.count, 7)
        XCTAssertEqual(fitted.supplementary[0].mass, raw.columns[1].mass, accuracy: 1e-12)
        XCTAssertEqual(fitted.supplementary[0].quality, 1, accuracy: 1e-12)
    }

    func testCommandAndStorageSurvivePaddingAndRoundTrip() throws {
        let workbook = try workbook("A,B,C,Доп\n0,0,0,А\n0,0,1,А\n0,1,0,Б\n1,0,1,А\n1,1,0,Б\n1,1,1,В\n")
        let source = workbook.sheets[0]
        let execution = try SessionCommands.execute("""
            MCA C1-C3;
              NCOMPONENTS 3;
              CSUPPLEMENTARY C4;
              SUPPLEMENTARY;
              CPLOT;
              AXES 2 1, 3 2;
              ITABLE;
              BURT;
              COORDINATES C5-C7.
            """, workbook: workbook, sheetID: source.id)
        XCTAssertNil(execution.issue)
        let run = try XCTUnwrap(execution.reports.first)
        let result = try XCTUnwrap(run.multipleCorrespondence)
        XCTAssertEqual(result.display.axes, [.init(x: 1, y: 2), .init(x: 2, y: 3)])
        XCTAssertEqual(result.supplementary.count, 3)
        XCTAssertEqual(execution.worksheet.rowCount, 9)
        XCTAssertEqual(execution.worksheet.columns[4].values, result.coordinates()[0].values)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        XCTAssertFalse(project.isOutdated(run))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let rejected = try SessionCommands.execute("MCA C1-C3;\n COORDINATES C5 C5.", workbook: workbook, sheetID: source.id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, workbook)
    }

    func testMissingInvalidEncodedRowsAbsentCategoriesAndCancellation() throws {
        let incomplete = try workbook("A,B,C\n0,1,0\n1,,0\n0,0,1\n").sheets[0]
        XCTAssertThrowsError(try MultipleCorrespondence.fit(incomplete.columns))
        let unequal = try workbook("A,B,C\n0,1,0\n1,1,0\n0,0,1\n").sheets[0]
        XCTAssertThrowsError(try MultipleCorrespondence.fit(unequal.columns, encoded: true))
        let absent = try workbook("A,B,C\n0,1,0\n1,0,0\n0,1,0\n").sheets[0]
        XCTAssertThrowsError(try MultipleCorrespondence.fit(absent.columns, encoded: true))
        XCTAssertThrowsError(try MultipleCorrespondence.fit(unequal.columns, cancellation: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func workbook(_ csv: String) throws -> Workbook {
        try DelimitedWorkbook.read(Data(csv.utf8), name: "Категории")
    }
}
