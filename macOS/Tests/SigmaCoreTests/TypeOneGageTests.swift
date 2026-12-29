import XCTest
@testable import SigmaCore

final class TypeOneGageTests: XCTestCase {
    func testBiasDecisionAndCapabilitySurviveChangesOfUnits() throws {
        for scale in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let column = Column(id: "C1", name: "Readings", kind: .numeric,
                                values: (0...4).map { .number(Double($0) * scale) })
            let sheet = Worksheet(id: 1, name: "Gage", rowCount: 5, columns: [column])
            let output = try SessionCommands.execute("""
                TOGAGE C1;
                  REFERENCE \(scale / 8);
                  TOLERANCE \(100 * scale);
                  VDA5.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, "Scale \(scale)")
            guard output.issue == nil else { continue }
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            let fit = try XCTUnwrap(restored.runs.first?.typeOneGage)
            XCTAssertEqual(fit.standardDeviation / scale, sqrt(2.5), accuracy: 1e-12)
            XCTAssertEqual(fit.bias / scale, 1.875, accuracy: 1e-12)
            // Two-sided t with four df, t = 1.875 * sqrt(2).
            let t = 1.875 * sqrt(2.0)
            let z = t / sqrt(4 + t*t)
            let probability = 1 - 1.5*z + 0.5*z*z*z
            XCTAssertEqual(try XCTUnwrap(fit.biasTest?.probability), probability, accuracy: 1e-12)
            XCTAssertGreaterThan(try XCTUnwrap(fit.biasTest?.probability), 0.05)
            XCTAssertEqual(try XCTUnwrap(fit.capability?.cgk), 16.25 / (6 * sqrt(2.5)), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(fit.vda5?.processUncertainty) / scale,
                           sqrt(2.5 + 1.875 * 1.875 / 3), accuracy: 1e-12)
        }
    }

    func testPublishedThicknessStudyThroughSession() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_TYPE_ONE_GAGE_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/type-one-gage"
        let sample = URL(fileURLWithPath: folder).appendingPathComponent("HardcoatThickness.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide HardcoatThickness.MWX.") }
        let workbook = try WorkbookReading.read(sample)
        let output = try SessionCommands.execute("""
            TOGAGE C1;
              REFERENCE 0.025;
              TOLERANCE 0.0007;
              RESOLUTION 0.0002;
              VDA5;
                CALIBRATION 0.00003;
                LINEARITY 0.00002;
                REST 0.00003 0.00004.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 1)
        let result = try XCTUnwrap(output.reports.first?.typeOneGage)
        XCTAssertEqual(result.count, 50)
        XCTAssertEqual(result.mean, 0.02498524348618798, accuracy: 1e-15)
        XCTAssertEqual(result.standardDeviation, 0.0000437557031005624, accuracy: 1e-15)
        XCTAssertEqual(result.bias, -0.000014756513812022, accuracy: 1e-15)
        let test = try XCTUnwrap(result.biasTest)
        XCTAssertEqual(test.statistic, 2.3847019345506784, accuracy: 1e-10)
        XCTAssertEqual(test.probability, 0.021007280885256982, accuracy: 1e-12)
        let capability = try XCTUnwrap(result.capability)
        XCTAssertEqual(capability.cg, 0.5332638188833817, accuracy: 1e-12)
        XCTAssertEqual(capability.cgk, 0.4208478916147508, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(capability.repeatabilityPercent), 37.50488837191063, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(capability.repeatabilityAndBiasPercent), 47.52310846387284, accuracy: 1e-10)
        XCTAssertEqual(result.lowerLine, 0.02493, accuracy: 1e-15)
        XCTAssertEqual(result.upperLine, 0.02507, accuracy: 1e-15)
        let vda = try XCTUnwrap(result.vda5)
        XCTAssertEqual(vda.processUncertainty, 0.00008488768010315042, accuracy: 1e-15)
        XCTAssertEqual(try XCTUnwrap(vda.tolerancePercent), 72.76086865984323, accuracy: 1e-10)
        XCTAssertNil(vda.components.first { $0.source == .referenceRepeatability }?.percentOfTotal)
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testBiasDecisionAndCapabilitySurviveLargeOffsets() throws {
        let readings = [0.0, -14, 10, 4, 2, 4, 10, -14, 0, 18, 6, -2, -6]
        for offset in [0.0, 1e16, -1e16] {
            let column = Column(id: "C1", name: "Measurement", kind: .numeric,
                                values: readings.map { .number($0 + offset) })
            var options = TypeOneGage.Options(reference: offset - 4, tolerance: .width(100))
            options.vda5 = .init()
            XCTAssertThrowsError(try TypeOneGage.fit(column, options: options, cancellation: {
                throw CancellationError()
            })) { XCTAssertTrue($0 is CancellationError) }
            let result = try TypeOneGage.fit(column, options: options)
            XCTAssertEqual(result.bias, 70.0 / 13, accuracy: 1e-12)
            XCTAssertEqual(result.standardDeviation, 9.142742673276087, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(result.biasTest).probability, 0.055191222121249, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(result.capability).cgk, 0.168271337544959, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(result.vda5).processUncertainty, 9.65683373936936, accuracy: 1e-12)
        }
    }

    func testOneSidedReportsAndConstantMeasurements() throws {
        let data: [Cell] = [.number(9), .missing, .number(9.5), .number(10), .number(10.5), .number(11)]
        let column = Column(id: "C1", name: "Size", kind: .numeric, values: data)
        for limit in [TypeOneGage.Tolerance.upper(12), .lower(8)] {
            var options = TypeOneGage.Options(reference: 10, tolerance: limit)
            options.multiplier = 4
            options.testBias = false
            options.vda5 = .init()
            let result = try TypeOneGage.fit(column, options: options)
            XCTAssertEqual(result.count, 5)
            XCTAssertEqual(result.values.count, 6)
            XCTAssertNil(result.biasTest)
            XCTAssertNil(result.capability)
            XCTAssertNil(result.vda5?.tolerancePercent)
            XCTAssertFalse(result.exportTables.contains { $0.title == "Пригодность прибора" })
            XCTAssertEqual(result.exportTables.last?.rows.first?.last, .missing)
            let benchmark = 2.66 * sqrt(0.625)
            if case .upper = limit {
                XCTAssertEqual(result.upperLine, 12)
                XCTAssertEqual(result.lowerLine, 12 - benchmark, accuracy: 1e-12)
            } else {
                XCTAssertEqual(result.lowerLine, 8)
                XCTAssertEqual(result.upperLine, 8 + benchmark, accuracy: 1e-12)
            }
        }
        let constant = Column(id: "C1", name: "Constant", kind: .numeric, values: Array(repeating: .number(10), count: 5))
        let study = try TypeOneGage.fit(constant, options: .init(reference: 10, tolerance: .width(1)))
        XCTAssertNil(study.biasTest)
        XCTAssertNil(study.capability)
        XCTAssertEqual(study.studyVariation, 0)
        XCTAssertEqual(study.exportTables.count, 1)
        XCTAssertFalse(study.exportTables[0].rows.contains { $0.first?.text == "p-значение для смещения" })
    }
}
