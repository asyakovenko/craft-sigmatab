import XCTest
@testable import SigmaCore

final class PrincipalComponentsTests: XCTestCase {
    private struct Reference: Decodable {
        struct Fit: Decodable {
            let eigenvalues: [Double]
            let proportions: [Double]
            let cumulative: [Double]
            let coefficients: [[Double]]
            let scores: [[Double]]
        }
        let correlation: Fit
        let covariance: Fit
        let distance: [Double]
        let reference95: Double
    }

    func testPublishedLoanApplicantsAndIndependentReference() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_PCA_SAMPLES"] else {
            throw XCTSkip("MINITAB_PCA_SAMPLES is not set")
        }
        let folder = URL(fileURLWithPath: path)
        let workbook = try WorkbookReading.read(folder.appendingPathComponent("LoanApplicant.MWX"))
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: folder.appendingPathComponent("loan-applicant-reference.json")))
        for (matrix, expected) in [(PrincipalComponents.Matrix.correlation, reference.correlation), (.covariance, reference.covariance)] {
            let result = try PrincipalComponents.fit(sheet.columns, matrix: matrix, count: 4)
            XCTAssertEqual(result.observations.count, 30)
            XCTAssertEqual(result.coefficients.count, 4)
            XCTAssertEqual(try XCTUnwrap(result.outlierLimit), reference.reference95, accuracy: 1e-10)
            assertValues(result.spectrum.map(\.eigenvalue), expected.eigenvalues)
            assertValues(result.spectrum.map(\.proportion), expected.proportions)
            assertValues(result.spectrum.map(\.cumulative), expected.cumulative)
            assertValues(result.observations.compactMap(\.distance), reference.distance)
            for index in result.coefficients.indices {
                assertValues(result.coefficients[index], expected.coefficients[index])
            }
            for (index, observation) in result.observations.enumerated() {
                assertValues(observation.scores, Array(expected.scores[index].prefix(4)))
            }
            if matrix == .correlation {
                XCTAssertEqual(result.spectrum.map { ($0.eigenvalue * 10_000).rounded() / 10_000 },
                               [3.5476, 2.1320, 1.0447, 0.5315, 0.4112, 0.1665, 0.1254, 0.0411])
                XCTAssertEqual(result.spectrum[3].cumulative, 0.9069762565141143, accuracy: 1e-10)
            }
        }
    }

    func testCommandStoresOutputsAndKeepsMissingRowsAndReport() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Y\n1,2\n2,\n3,1\n4,4\n5,3\n".utf8), name: "PCA")
        let source = try XCTUnwrap(workbook.sheets.first)
        let execution = try SessionCommands.execute("""
            PCA C1-C2;
              COVA;
              NCOMP 2;
              SCORES C3-C4;
              COEF C5-C6;
              EIGEN C7;
              DISTANCE C8;
              GSCREE.
            """, workbook: workbook, sheetID: source.id)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first)
        let result = try XCTUnwrap(report.principalComponents)
        XCTAssertEqual(report.principalComponentsPlot, .scree)
        XCTAssertEqual(result.matrix, .covariance)
        XCTAssertEqual(result.observations.map(\.row), [1, 3, 4, 5])
        XCTAssertEqual(result.observations[0].scores[0],
                       result.coefficients[0][0] + 2 * result.coefficients[0][1], accuracy: 1e-12)
        for (index, output) in PrincipalComponents.Output.allCases.flatMap({ result.columns($0) }).enumerated() {
            let stored = execution.worksheet.columns[index + 2].values
            XCTAssertEqual(Array(stored.prefix(output.values.count)), output.values)
        }
        XCTAssertEqual(execution.worksheet.columns[2].values[1], .missing)
        XCTAssertEqual(execution.worksheet.columns[7].values[1], .missing)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        XCTAssertFalse(project.isOutdated(report))
        let data = try project.encode()
        XCTAssertEqual(try SigmaProject.decode(data), project)

        var fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var runs = try XCTUnwrap(fixture["runs"] as? [[String: Any]])
        var pca = try XCTUnwrap(runs[0]["principalComponents"] as? [String: Any])
        var rows = try XCTUnwrap(pca["observations"] as? [[String: Any]])
        rows[0]["row"] = 0
        pca["observations"] = rows
        runs[0]["principalComponents"] = pca
        fixture["runs"] = runs
        XCTAssertThrowsError(try SigmaProject.decode(JSONSerialization.data(withJSONObject: fixture)))

        let conflicting = try SessionCommands.execute("PCA C1-C2;\n SCORES C3;\n EIGEN C3.",
                                                      workbook: workbook, sheetID: source.id)
        XCTAssertNotNil(conflicting.issue)
        XCTAssertEqual(conflicting.worksheet, source)
        XCTAssertTrue(conflicting.reports.isEmpty)
    }

    func testSingularAndConstantInputs() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Y,Z\n1,2,6\n2,4,6\n3,6,6\n".utf8), name: "PCA")
        let columns = try XCTUnwrap(workbook.sheets.first).columns
        let collinear = try PrincipalComponents.fit(Array(columns.prefix(2)), count: 1)
        XCTAssertEqual(collinear.spectrum[0].eigenvalue, 2, accuracy: 1e-12)
        XCTAssertEqual(collinear.spectrum[1].eigenvalue, 0, accuracy: 1e-12)
        XCTAssertEqual(collinear.coefficients.count, 1)
        XCTAssertFalse(collinear.hasDistances)
        XCTAssertNil(collinear.outlierLimit)
        XCTAssertThrowsError(try PrincipalComponents.fit(columns))
        XCTAssertEqual(try PrincipalComponents.fit(columns, matrix: .covariance).spectrum[0].eigenvalue, 5, accuracy: 1e-12)

        let short = try DelimitedWorkbook.read(Data("X,Y\n1,2\n3,1\n4,4\n".utf8), name: "PCA")
        let fullRank = try PrincipalComponents.fit(try XCTUnwrap(short.sheets.first).columns)
        XCTAssertTrue(fullRank.hasDistances)
        XCTAssertNil(fullRank.outlierLimit)
    }

    private func assertValues(_ actual: [Double], _ expected: [Double], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (value, reference) in zip(actual, expected) {
            XCTAssertEqual(value, reference, accuracy: 3e-6 * max(1, abs(reference)), file: file, line: line)
        }
    }
}
