import XCTest
@testable import SigmaCore

final class JohnsonTransformationTests: XCTestCase {
    private func calcium() throws -> Workbook {
        let directory = ProcessInfo.processInfo.environment["MINITAB_JOHNSON_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/johnson-transformation"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("CalciumContent.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide CalciumContent.MWX.") }
        return try WorkbookReading.read(url)
    }

    func testMPXRetainsTransformSelectionPercentilesAndRerun() throws {
        let workbook = try calcium()
        let result = try SessionCommands.execute("""
            JOHNSON C1.
            DCAPA C1 1;
              NORMAL;
              WEIBULL;
              RFITTESTS;
              RESTIMATE;
              RPTILE 1 50.
            ATCAPA C1 1;
              AUTO;
              USPEC 58.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(["ATCAPA", "DCAPA", "JOHNSON"].allSatisfy { warning?.contains($0) == true })
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            for (saved, original) in zip(project.runs, result.reports) {
                XCTAssertEqual(saved.johnson, original.johnson)
                XCTAssertEqual(saved.distributionIdentification, original.distributionIdentification)
                XCTAssertEqual(saved.automatedCapability, original.automatedCapability)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertNil(saved.minitabTables)
                XCTAssertEqual(project.isOutdated(saved), stale)
                let text = try ResultOutputExport.plainText(saved)
                if let transform = saved.johnson {
                    XCTAssertTrue(text.contains("SB") && text.contains("После преобразования"))
                    XCTAssertEqual(try transform.columns(from: project.workbook.sheets[0]),
                                   try original.johnson?.columns(from: workbook.sheets[0]))
                } else if let auto = saved.automatedCapability {
                    XCTAssertTrue(text.contains("Сравнение методов") && text.contains(auto.selected.name))
                    XCTAssertEqual(try auto.rerun(.nonparametric, in: project.workbook.sheets[0]).selected, .nonparametric)
                } else {
                    XCTAssertTrue(text.contains("Процентили") && text.contains("Оценки параметров"))
                    XCTAssertFalse(text.contains("Асимметрия"))
                }
            }
        }
    }

    func testPublishedCalciumTransformationWithStorage() throws {
        let workbook = try calcium()
        let result = try SessionCommands.execute("""
            JOHNSON C1;
              STORE C2;
              SPARAMETERS C3.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        let report = try XCTUnwrap(result.reports.first?.johnson)
        XCTAssertEqual(report.original.test.pValue, 0.04638275, accuracy: 0.000002)
        XCTAssertEqual(try XCTUnwrap(report.transformed).test.pValue, 0.985835, accuracy: 0.000002)
        XCTAssertEqual(report.best?.z, 0.66)
        let transformed = result.worksheet.columns[1]
        XCTAssertEqual(transformed.kind, .numeric)
        XCTAssertEqual(transformed.sampleNumbers.count, workbook.sheets[0].columns[0].sampleNumbers.count)
        let parameters = result.worksheet.columns[2]
        XCTAssertEqual(parameters.values.first, .text("SB"))
        let expected = [0.804604, 0.893699, 46.2931, 59.8636 - 46.2931]
        for (cell, reference) in zip(parameters.values.dropFirst(), expected) {
            XCTAssertEqual(try XCTUnwrap(Double(cell.text)), reference, accuracy: 0.0001)
        }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testCapabilityWithBoundedTransformAndSpecificationOutsideSupport() throws {
        let workbook = try calcium()
        let result = try SessionCommands.execute("""
            CAPA C1;
              LSPEC 45;
              USPEC 58;
              TARGET 52;
              JOHNSON;
              PVALUE 0.1;
              TLSL C2;
              TUSL C3;
              EPLO C4.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        let report = try XCTUnwrap(result.reports.first?.normalCapability)
        XCTAssertEqual(report.johnson?.parameters.family, .bounded)
        XCTAssertNil(report.within)
        XCTAssertNil(report.cpm)
        XCTAssertNil(report.plotLower)
        XCTAssertNotNil(report.plotTarget)
        XCTAssertNotNil(report.overall?.spread)
        XCTAssertNotNil(report.overall?.centered)
        XCTAssertEqual(report.overall?.expected.below, 0)
        XCTAssertGreaterThan(try XCTUnwrap(report.overall?.expected.above), 0)
        XCTAssertEqual(result.worksheet.columns[1].values.first, .missing)
        XCTAssertEqual(result.worksheet.columns[3].values.first, .number(0))
    }

    func testRowStoragePreservesMissingCellsAndDoesNotWriteOnRejectedFit() throws {
        let sample = try calcium().sheets[0].columns[0].values
        let left = [Cell.missing] + stride(from: 0, to: sample.count, by: 2).map { sample[$0] }
        let right = stride(from: 1, to: sample.count, by: 2).map { sample[$0] } + [.missing]
        let sheet = Worksheet(id: 1, name: "Rows", rowCount: left.count, columns: [
            Column(id: "C1", name: "Left", kind: .numeric, values: left, storedRowCount: left.count),
            Column(id: "C2", name: "Right", kind: .numeric, values: right, storedRowCount: right.count)
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            JOHNSON;
              RSUB C1-C2;
              STORE C3-C4;
              SPARAMETERS.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first?.johnson)
        XCTAssertEqual(report.count, 50)
        XCTAssertEqual(report.missing, 2)
        XCTAssertEqual(report.best?.z, 0.66)
        XCTAssertEqual(result.worksheet.columns[2].values.first, .missing)
        XCTAssertEqual(result.worksheet.columns[3].sampleNumbers.count, 26)
        XCTAssertEqual(result.worksheet.columns[3].values.last, .missing)
        XCTAssertEqual(result.worksheet.columns[4].values.first, .text("SB"))
        let rejected = try SessionCommands.execute("""
            JOHNSON;
              RSUB C1-C2;
              STORE C3-C4;
              PVALUE 0.9999.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(rejected.issue)
        XCTAssertNil(rejected.reports.first?.johnson?.best)
        XCTAssertEqual(rejected.worksheet, sheet)
    }

    func testNormallyDistributedMeasurementsRequireNoTransformation() throws {
        let values = (1...61).map { Cell.number(Statistics.normalQuantile((Double($0) - 0.5) / 61)) }
        let sample = Column(id: "C1", name: "Normal", kind: .numeric, values: values)
        let result = try JohnsonTransformation.fit([sample])
        XCTAssertGreaterThan(result.original.test.pValue, 0.9)
        XCTAssertNil(result.best)
        XCTAssertTrue(result.candidates.isEmpty)
    }

    func testLognormalAndUnboundedFamiliesWithKnownNormalQuantiles() throws {
        let scores = (1...201).map { Statistics.normalQuantile((Double($0) - 0.5) / 201) }
        let lognormal = Column(id: "C1", name: "SL", kind: .numeric,
                               values: scores.map { .number(3 + exp($0 / 0.8)) })
        let logFit = try JohnsonTransformation.fit([lognormal])
        XCTAssertTrue(logFit.candidates.contains { $0.family == .lognormal && $0.pValue > 0.95 })
        let unbounded = Column(id: "C1", name: "SU", kind: .numeric,
                               values: scores.map { .number(2 + 3 * sinh(($0 - 0.6) / 0.65)) })
        let best = try XCTUnwrap(JohnsonTransformation.fit([unbounded]).best)
        XCTAssertEqual(best.parameters.family, .unbounded)
        XCTAssertGreaterThan(best.test.pValue, 0.95)
        for x in [-10.0, 0, 10] {
            XCTAssertEqual(best.parameters.original(best.parameters.transformed(x)), x, accuracy: 1e-12)
        }
    }
}
