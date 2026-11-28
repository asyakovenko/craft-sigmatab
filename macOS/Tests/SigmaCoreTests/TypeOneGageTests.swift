import XCTest
@testable import SigmaCore

final class TypeOneGageTests: XCTestCase {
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
    }
}
