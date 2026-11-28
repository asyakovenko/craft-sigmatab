import XCTest
@testable import SigmaCore

final class FactorAnalysisTests: XCTestCase {
    func testPublishedJobApplicantsLikelihoodAndVarimax() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_FACTOR_SAMPLES"] else {
            throw XCTSkip("MINITAB_FACTOR_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: path).appendingPathComponent("JobApplicants.MWX")
        let sheet = try XCTUnwrap(WorkbookReading.read(input).sheets.first)
        var options = FactorAnalysis.Options()
        options.extraction = .maximumLikelihood
        options.count = 4
        options.rotation = .varimax
        let fit = try FactorAnalysis.fit(sheet.columns, options: options)
        XCTAssertEqual(fit.completeRows.count, 50)
        XCTAssertTrue(fit.converged)
        XCTAssertEqual(fit.iterations.count >= 7, true)
        let expected = [1.59123, 1.46511, 1.44098, 1.42962, 1.41848, 1.41058]
        for (step, published) in zip(fit.iterations, expected) {
            XCTAssertEqual(step.objective, published, accuracy: 0.000005)
        }
        XCTAssertEqual(try XCTUnwrap(fit.totalProportion), 0.754, accuracy: 0.003)
        XCTAssertEqual(fit.loadings[0][5], 0.844, accuracy: 0.02)
        XCTAssertEqual(fit.loadings[1][1], 0.730, accuracy: 0.02)
        XCTAssertEqual(fit.loadings[2][8], 0.889, accuracy: 0.02)
        XCTAssertEqual(fit.loadings[3][6], 0.947, accuracy: 0.02)
        XCTAssertEqual((try XCTUnwrap(fit.coefficients))[3][6], 1.068, accuracy: 0.03)
        XCTAssertEqual(fit.boundary, [6])
        XCTAssertGreaterThan(fit.iterations.first?.objective ?? 0, fit.iterations.last?.objective ?? 0)
    }

    func testPrincipalComponentExtractionAndOrthogonalRotation() throws {
        let sheet = try sourceSheet()
        var options = FactorAnalysis.Options()
        options.count = 2
        let pca = try PrincipalComponents.fit(sheet.columns, count: 2)
        let fit = try FactorAnalysis.fit(sheet.columns, options: options)
        for factor in fit.loadings.indices {
            let eigenvalue = pca.spectrum[factor].eigenvalue
            for variable in fit.variables.indices {
                XCTAssertEqual(fit.loadings[factor][variable], pca.coefficients[factor][variable] * sqrt(eigenvalue), accuracy: 1e-12)
            }
            for (index, observation) in pca.observations.enumerated() {
                XCTAssertEqual(fit.scores[factor][index], observation.scores[factor] / sqrt(eigenvalue), accuracy: 1e-12)
            }
        }
        for rotation in FactorAnalysis.Rotation.allCases where rotation != .none {
            options.rotation = rotation
            let rotated = try FactorAnalysis.fit(sheet.columns, options: options)
            let residual = try XCTUnwrap(rotated.residual)
            let basis = try XCTUnwrap(rotated.rotationMatrix)
            for i in fit.variables.indices {
                XCTAssertEqual(rotated.communalities[i], fit.communalities[i], accuracy: 1e-12)
                for j in fit.variables.indices {
                    XCTAssertEqual(residual[i][j], try XCTUnwrap(fit.residual)[i][j], accuracy: 1e-12)
                }
            }
            for i in 0..<2 {
                for j in 0..<2 {
                    XCTAssertEqual(zip(basis[i], basis[j]).reduce(0) { $0 + $1.0 * $1.1 }, i == j ? 1 : 0, accuracy: 1e-12)
                }
                for row in sheet.columns.indices {
                    let expected = zip(fit.loadings, basis[i]).reduce(0) { $0 + $1.0[row] * $1.1 }
                    XCTAssertEqual(rotated.loadings[i][row], expected, accuracy: 1e-12)
                }
            }
        }
        options.rotation = .varimax
        let rotated = try FactorAnalysis.fit(sheet.columns, options: options)
        options.rotation = .none
        let reused = try FactorAnalysis.fit(sheet.columns, options: options, initialLoadings: rotated.columns(.loadings))
        XCTAssertEqual(reused.loadings, rotated.loadings)
        XCTAssertEqual(reused.scores, rotated.scores)
    }

    func testSessionStorageMissingRowsAndReportPersistence() throws {
        let sheet = try sourceSheet()
        let workbook = Workbook(name: "Факторы", sheets: [sheet], unhandled: [])
        let execution = try SessionCommands.execute("""
            FACTOR C1-C3;
              NFACTORS 2;
              VMAX;
              LOADINGS C4-C5;
              COEFFICIENTS C6-C7;
              SCORES C8-C9;
              EIGEN C10 C11-C13;
              RESIDUAL C14-C16;
              ROTMAT C17-C18;
              SORT 0.1;
              BRIEF 2;
              GLOADING.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let run = try XCTUnwrap(execution.reports.first)
        let result = try XCTUnwrap(run.factorAnalysis)
        XCTAssertEqual(run.factorPlot, .loadings)
        XCTAssertEqual(run.factorDetail, 2)
        XCTAssertEqual(run.factorCutoff, 0.1)
        XCTAssertEqual(result.completeRows, [1, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(execution.worksheet.columns[7].values[1], .missing)
        XCTAssertEqual(Array(execution.worksheet.columns[13].values.prefix(3)), result.columns(.residual)[0].values)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        XCTAssertFalse(project.isOutdated(run))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let hidden = try SessionCommands.execute("FACTOR C1-C3;\n NFACTORS 1;\n SCORES C4;\n BRIEF 0.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(hidden.issue)
        XCTAssertTrue(hidden.reports.isEmpty)
        XCTAssertEqual(hidden.worksheet.columns.count, 4)
    }

    func testPrecomputedMatrixAndInvalidInputs() throws {
        let matrix = try DelimitedWorkbook.read(Data("X,Y\n4,1\n1,2\n".utf8), name: "Матрица")
        let columns = try XCTUnwrap(matrix.sheets.first).columns
        var options = FactorAnalysis.Options()
        options.matrix = .covariance
        options.count = 1
        let result = try FactorAnalysis.fit([], options: options, matrixColumns: columns)
        XCTAssertEqual(result.eigenvalues?[0] ?? 0, 3 + sqrt(2), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.totalProportion), (3 + sqrt(2)) / 6, accuracy: 1e-12)
        XCTAssertEqual(result.columns(.scores), [])
        XCTAssertNotNil(result.coefficients)
        XCTAssertThrowsError(try FactorAnalysis.fit([], matrixColumns: columns))
        options.extraction = .maximumLikelihood
        XCTAssertThrowsError(try FactorAnalysis.fit([], options: options, matrixColumns: columns))
    }

    func testNamedMatricesFlowThroughCommandsAndArchive() throws {
        let raw = try DelimitedWorkbook.read(Data("X,Y\n4,1\n1,2\n".utf8), name: "Матрица")
        let sheet = try XCTUnwrap(raw.sheets.first)
        let computed = try SessionCommands.execute("""
            COPY C1-C2 M1.
            FACTOR;
              COVARIANCE M1;
              NFACTORS 1;
              VMAX;
              EIGEN C3 M2;
              RESIDUAL M3;
              ROTMAT M4.
            COPY M3 M5.
            COPY M5 C4-C5.
            """, workbook: raw, sheetID: sheet.id)
        XCTAssertNil(computed.issue)
        let report = try XCTUnwrap(computed.reports.first)
        let fit = try XCTUnwrap(report.factorAnalysis)
        XCTAssertEqual(fit.columns(.scores), [])
        XCTAssertEqual(try computed.worksheet.matrixColumns(2).map(\.values), fit.columns(.eigenvectors).map(\.values))
        XCTAssertEqual(try computed.worksheet.matrixColumns(3).map(\.values), computed.worksheet.columns.suffix(2).map(\.values))
        XCTAssertEqual(try computed.worksheet.matrixColumns(4).first?.values, [.number(1)])
        let project = SigmaProject(workbook: computed.workbook, runs: computed.reports)
        XCTAssertFalse(project.isOutdated(report))
        let decoded = try SigmaProject.decode(project.encode())
        XCTAssertEqual(decoded, project)

        let overwritten = try SessionCommands.execute("COPY M2 M1.", workbook: decoded.workbook, sheetID: sheet.id)
        XCTAssertNil(overwritten.issue)
        XCTAssertTrue(SigmaProject(workbook: overwritten.workbook, runs: [report]).isOutdated(report))
        let rejected = try SessionCommands.execute("FACTOR;\n COVARIANCE M1;\n NFACTORS 1;\n EIGEN C6 M3;\n RESIDUAL M3.",
                                                   workbook: decoded.workbook, sheetID: sheet.id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, decoded.workbook)
        XCTAssertTrue(rejected.reports.isEmpty)
    }

    private func sourceSheet() throws -> Worksheet {
        let csv = "X,Y,Z\n1,3,4\n2,,5\n3,6,2\n4,1,1\n5,9,3\n6,8,5\n7,2,7\n8,7,9\n"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Факторы")
        return try XCTUnwrap(workbook.sheets.first)
    }
}
