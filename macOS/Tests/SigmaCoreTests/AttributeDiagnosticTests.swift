import XCTest
@testable import SigmaCore

final class AttributeDiagnosticTests: XCTestCase {
    func testDiagnosticCommandsKeepOriginalSubgroupsAndRejectConflictingSelections() throws {
        let book = try DelimitedWorkbook.read(Data("Count,Size,Omit\n1,10,2\n8,10,\n3,10,\n4,10,\n5,10,\n,10,\n7,10,".utf8), name: "Counts")
        let output = try SessionCommands.execute("""
            PDIAGNOSTIC C1 C2;
              OMIT C3.
            UDIAGNOSTIC C1 10;
              ESTIMATE 1 3:7.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 2)
        for (run, model) in zip(output.reports, [AttributeDispersion.Model.binomial, .poisson]) {
            let result = try XCTUnwrap(run.dispersionDiagnostic)
            XCTAssertEqual(result.model, model)
            XCTAssertEqual(result.points.map(\.subgroup).sorted(), [1, 3, 4, 5, 7])
            XCTAssertEqual(result.missing, 1)
            XCTAssertEqual(result.rate, 0.4, accuracy: 1e-12)
            XCTAssertEqual(run.metrics.count, 6)
            XCTAssertEqual(run.minitabSourceColumns, model == .binomial ? ["C1", "C2", "C3"] : ["C1"])
        }
        let project = SigmaProject(workbook: book, runs: output.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        for line in ["OMIT 2; ESTIMATE 3:6", "OMIT 0", "ESTIMATE 8", "TEST 1", "OMIT 1:6"] {
            let failed = try SessionCommands.execute("PDIAGNOSTIC C1 C2; \(line).", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(failed.issue, line)
            XCTAssertTrue(failed.reports.isEmpty)
        }
    }

    func testPublishedPAndUDiagnostics() throws {
        let p = try fixture("DefectiveRecords", count: "Defectives", size: "Total Records", model: .binomial)
        XCTAssertEqual(p.subgroups, 92)
        XCTAssertEqual(p.fitCount, 46)
        XCTAssertEqual(p.ratio, 1.843085573597184, accuracy: 1e-11)
        XCTAssertEqual(p.upper, 1.2938930810640215, accuracy: 1e-12)
        XCTAssertEqual(p.classification, .overdispersed)
        XCTAssertEqual(p.recommendedChart, .laneyP)
        let u = try fixture("MedicationErrors", count: "Errors", size: "Patients", model: .poisson)
        XCTAssertEqual(u.subgroups, 32)
        XCTAssertEqual(u.fitCount, 16)
        XCTAssertEqual(u.ratio, 7.385359681704394, accuracy: 1e-11)
        XCTAssertEqual(u.upper, 1.4412604898898687, accuracy: 1e-12)
        XCTAssertEqual(u.classification, .overdispersed)
        XCTAssertEqual(u.recommendedChart, .laneyU)
    }

    func testLowVariationTracksTiesAndExcludesIncompletePairs() throws {
        let counts: [Double?] = [49, 51, 50, 50, 51, 49, 48, 52, 49, 50, 51, 50, nil, 12]
        let sizes: [Double?] = Array(repeating: 100, count: 13) + [nil]
        let diagnostic = try ControlCharts.diagnoseDispersion(.binomial, counts: counts, sizes: sizes)
        XCTAssertEqual(diagnostic.missing, 2)
        XCTAssertEqual(diagnostic.lower, 0.6)
        XCTAssertEqual(diagnostic.ratio, 0.2507763067661033, accuracy: 1e-11)
        XCTAssertEqual(diagnostic.classification, .underdispersed)
        XCTAssertEqual(diagnostic.points.map(\.subgroup).sorted(), Array(1...12))
        XCTAssertEqual(diagnostic.points.filter { $0.inFit }.count, diagnostic.fitCount)
        XCTAssertEqual(diagnostic.points[0].subgroup, 7)
        let run = AnalysisRun(title: "P", worksheet: "Process", inputs: ["Defectives", "Total"],
                              metrics: [], dispersionDiagnostic: diagnostic)
        let project = SigmaProject(workbook: Workbook(name: "Process", sheets: []), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testExpectedVariationAndDegenerateInput() throws {
        let counts: [Double?] = [42, 47, 50, 51, 53, 49, 55, 58, 45, 52, 56, 44]
        let sizes: [Double?] = Array(repeating: 100, count: counts.count)
        let diagnostic = try ControlCharts.diagnoseDispersion(.binomial, counts: counts, sizes: sizes)
        XCTAssertEqual(diagnostic.ratio, 1.0890586613385767, accuracy: 1e-11)
        XCTAssertEqual(diagnostic.classification, .withinLimits)
        XCTAssertEqual(diagnostic.recommendedChart, .p)
        let minimum = try ControlCharts.diagnoseDispersion(.poisson, counts: [1, 2, 3], sizes: [10, 10, 10])
        XCTAssertEqual(minimum.fitCount, 3)
        XCTAssertThrowsError(try ControlCharts.diagnoseDispersion(.binomial, counts: [8, 2, 3, 4], sizes: [3, 5, 5, 5]))
        XCTAssertThrowsError(try ControlCharts.diagnoseDispersion(.binomial, counts: [0, 0, 0, 0], sizes: [5, 5, 5, 5]))
        XCTAssertThrowsError(try ControlCharts.diagnoseDispersion(.poisson, counts: [4, 4, 4, 4], sizes: [1, 1, 1, 1]))
        XCTAssertThrowsError(try ControlCharts.diagnoseDispersion(.poisson, counts: [1, 2], sizes: [0.5, 1.5]))
    }

    private func fixture(_ file: String, count: String, size: String,
                         model: AttributeDispersion.Model) throws -> AttributeDispersion {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ATTRIBUTE_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: path).appendingPathComponent("\(file).MWX")
        let book = try WorkbookReading.read(url)
        let sheet = book.sheets[0]
        let counts = try XCTUnwrap(sheet.columns.first { $0.name == count })
        let sizes = try XCTUnwrap(sheet.columns.first { $0.name == size })
        let expected = try ControlCharts.diagnoseDispersion(model, counts: counts.numbers, sizes: sizes.numbers)
        let command = model == .binomial ? "PDIAGNOSTIC" : "UDIAGNOSTIC"
        let output = try SessionCommands.execute("\(command) \(counts.id) \(sizes.id).", workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let result = try XCTUnwrap(output.reports.first?.dispersionDiagnostic)
        XCTAssertEqual(result, expected)
        return result
    }
}
