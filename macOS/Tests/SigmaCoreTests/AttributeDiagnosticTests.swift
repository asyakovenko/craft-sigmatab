import XCTest
@testable import SigmaCore

final class AttributeDiagnosticTests: XCTestCase {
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
        let columns = try WorkbookReading.read(url).sheets[0].columns
        let counts = try XCTUnwrap(columns.first { $0.name == count }).numbers
        let sizes = try XCTUnwrap(columns.first { $0.name == size }).numbers
        return try ControlCharts.diagnoseDispersion(model, counts: counts, sizes: sizes)
    }
}
