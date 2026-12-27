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

    func testCenteringKeepsTheFractionalMeanAcrossSharedAnalyses() throws {
        func sample(_ origin: Double) -> [Column] {
            [[0, 4, 12, 24, 40, 2, 26], [0, 6, 16, 32, 54, 24, 2], [0, 8, 24, 48, 22, 12, 20]].enumerated().map { j, v in
                Column(id: "C\(j + 1)", name: "x\(j)", kind: .numeric,
                       values: v.map { .number(Double($0) + (j == 1 ? -origin : origin)) })
            }
        }
        let base = sample(0), shifted = sample(1e16)
        for matrix in PrincipalComponents.Matrix.allCases {
            let reference = try PrincipalComponents.fit(base, matrix: matrix)
            let result = try PrincipalComponents.fit(shifted, matrix: matrix)
            assertValues(result.spectrum.map(\.eigenvalue), reference.spectrum.map(\.eigenvalue))
            assertValues(result.observations.compactMap(\.distance), reference.observations.compactMap(\.distance))
            if matrix == .correlation {
                assertValues(result.observations.flatMap(\.scores), reference.observations.flatMap(\.scores))
            }
            var options = FactorAnalysis.Options()
            options.matrix = matrix
            options.count = 2
            let factors = try FactorAnalysis.fit(shifted, options: options)
            assertValues(factors.communalities, try FactorAnalysis.fit(base, options: options).communalities)
            let alpha = try XCTUnwrap(ItemAnalysis.fit(shifted, standardized: matrix == .correlation).alpha)
            let expected = try XCTUnwrap(ItemAnalysis.fit(base, standardized: matrix == .correlation).alpha)
            XCTAssertEqual(alpha, expected, accuracy: 1e-12)
        }
    }

    func testMPXPreservesMultivariateResultsAndDisplayChoices() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Y,Z\n1,2,4\n2,6,9\n3,1,7\n4,4,8\n5,3,7\n6,4,10\n7,5,11\n8,10,8\n".utf8), name: "Study")
        let response = try SessionCommands.execute("""
            PCA C1-C3;
              NCOMP 2;
              GSCREE.
            FACTOR C1-C3;
              NFACTORS 2;
              VMAX;
              SORT 0.1;
              BRIEF 2;
              GLOADING.
            ITEMANALYSIS C1-C3;
              STANDARDIZE;
              RALPHA;
              ROMIT;
              GMATRIX.
            CLUOBS C1-C3;
              COMPLETE;
              NUMBER 2;
              DENDOGRAM.
            CLUVARS C1-C3;
              NUMBER 2;
              BRIEF 1.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(response.issue)
        XCTAssertEqual(response.reports.count, 5)
        var project = SigmaProject(workbook: response.workbook, runs: response.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project) ?? ""
            for method in ["ITEMANALYSIS", "CLUOBS", "FACTOR", "PCA"] { XCTAssertTrue(warning.contains(method)) }
            XCTAssertFalse(warning.contains("CLUVARS"))
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 5)
            for (saved, original) in zip(project.runs, response.reports) {
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(saved.parameters, original.parameters)
                XCTAssertEqual(saved.principalComponents, original.principalComponents)
                XCTAssertEqual(saved.principalComponentsPlot, original.principalComponentsPlot)
                XCTAssertEqual(saved.factorAnalysis, original.factorAnalysis)
                XCTAssertEqual(saved.factorPlot, original.factorPlot)
                XCTAssertEqual(saved.factorDetail, original.factorDetail)
                XCTAssertEqual(saved.factorSorted, original.factorSorted)
                XCTAssertEqual(saved.factorCutoff, original.factorCutoff)
                XCTAssertEqual(saved.itemAnalysis, original.itemAnalysis)
                XCTAssertEqual(saved.clustering, original.clustering)
                XCTAssertNil(saved.minitabTables)
                XCTAssertEqual(project.isOutdated(saved), stale)
                let text = try ResultOutputExport.plainText(saved)
                if original.itemAnalysis != nil {
                    XCTAssertTrue(text.contains("Альфа Кронбаха") && text.contains("Исключение одного пункта"))
                    XCTAssertFalse(text.contains("Корреляционная матрица"))
                } else if let groups = original.clustering {
                    XCTAssertTrue(text.contains("Шаги объединения"))
                    XCTAssertEqual(text.contains("Итоговое разбиение"), groups.display.detail == 2)
                } else if original.factorAnalysis != nil {
                    XCTAssertTrue(text.contains("Varimax") && text.contains("Общность"))
                } else {
                    XCTAssertTrue(text.contains("PC1") && text.contains("Собственное значение"))
                }
            }
        }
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
