import XCTest
@testable import SigmaCore

final class EMPTests: XCTestCase {
    func testPublishedGageDataThroughSession() throws {
        let workbook = try gageData()
        let output = try SessionCommands.execute("""
            WHEELER;
              PARTS C1;
              OPERATORS C2;
              RESPONSE C3;
              ANOVA;
              SVARCOMP C4;
              SPCONTRIBUTION C5;
              SSTDDEV C6.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(output.issue)
        let result = try XCTUnwrap(output.reports.first?.emp)
        XCTAssertEqual(result.sections, EMP.Options.defaultSections)
        XCTAssertEqual(result.components.map(\.source), [.repeatability, .operatorEffect, .partToPart, .total])
        let variances = [0.039973276353276355, 0.05145526115859447, 1.0864466044106784, 1.1778751419225493]
        for (row, expected) in variances.enumerated() {
            XCTAssertEqual(result.components[row].variance, expected, accuracy: 1e-12)
            let stored = output.workbook.sheets[0].columns
            XCTAssertEqual(try XCTUnwrap(stored[3].values[row].number), expected, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(stored[4].values[row].number), 100 * expected / variances[3], accuracy: 1e-11)
            XCTAssertEqual(try XCTUnwrap(stored[5].values[row].number), sqrt(expected), accuracy: 1e-12)
        }
        XCTAssertEqual(result.degreesOfFreedom, 78)
        XCTAssertEqual(result.probableError, 0.1348528804458019, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.iccWithoutBias), 0.9645129875316424, accuracy: 1e-12)
        let withBias = try XCTUnwrap(result.iccWithBias)
        XCTAssertEqual(withBias, 0.9223784132479105, accuracy: 1e-12)
        XCTAssertEqual(EMP.Classification(icc: withBias), .first)
        XCTAssertNil(result.iccWithInteraction)
        XCTAssertEqual(result.resolution.current, 0.01)
        XCTAssertEqual(result.resolution.smallest, 0.02966763369807642, accuracy: 1e-12)
        let main = try XCTUnwrap(result.mainEffects)
        let ranges = try XCTUnwrap(result.operatorDispersion)
        let effects = try XCTUnwrap(main.points.first?.limits)
        let dispersion = try XCTUnwrap(ranges.points.first?.limits)
        XCTAssertEqual(effects.lower, -0.07122672444412823, accuracy: 1e-11)
        XCTAssertEqual(effects.upper, 0.07411561333301708, accuracy: 1e-11)
        XCTAssertEqual(dispersion.lower, 0.2340416666666667, accuracy: 1e-12)
        XCTAssertEqual(dispersion.upper, 0.4547583333333333, accuracy: 1e-12)
        XCTAssertEqual(main.points.filter { !$0.tests.isEmpty }.compactMap(\.label), ["A", "C"])
        XCTAssertEqual(ranges.points.filter { !$0.tests.isEmpty }.compactMap(\.label), ["A", "B"])
        let charts = result.study.charts
        XCTAssertEqual(try XCTUnwrap(charts[0].points.first?.limits?.upper), 0.351, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(charts[1].points.first?.limits?.upper), 0.880, accuracy: 0.0005)
        XCTAssertEqual(charts[1].points.filter { !$0.tests.isEmpty }.compactMap(\.label), ["B · 4"])
    }

    func testMPXRetainsEMPSectionsAndTypeOneStudyWithoutDuplicateTables() throws {
        let workbook = try gageData()
        let sheet = workbook.sheets[0]
        let cols = sheet.columns
        var options = EMP.Options()
        options.sections = [.risk]
        options.lowerSpec = -1.2
        options.upperSpec = 1.2
        let risk = try EMP.fit(parts: cols[0], operators: cols[1], measurements: cols[2], options: options)
        options = .init()
        options.method = .ranges
        let emp = try EMP.fit(parts: cols[0], operators: cols[1], measurements: cols[2], options: options)
        var settings = TypeOneGage.Options(reference: 0.1, tolerance: .width(8))
        settings.vda5 = .init()
        settings.resolution = 0.25
        let study = try TypeOneGage.fit(cols[2], options: settings)
        XCTAssertEqual(risk.exportTables.compactMap(\.title), ["Условия исследования", EMP.Section.risk.title])
        XCTAssertEqual(risk.exportTables.last?.rows.first?[1].number, try XCTUnwrap(risk.risk).jointFalseAccept)
        let riskOnly = SigmaProject(workbook: workbook, runs: [risk.report(in: sheet)])
        XCTAssertNil(MinitabProjectWriting.graphSummaryWarning(for: riskOnly))
        XCTAssertEqual(study.exportTables.last?.rows.first?.first?.number, study.vda5?.processUncertainty)
        let reports = [risk.report(in: sheet), emp.report(in: sheet), study.report(in: sheet)]
        var project = SigmaProject(workbook: workbook, runs: reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }

        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("TOGAGE") == true)
            XCTAssertTrue(warning?.contains("WHEELER") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.compactMap(\.emp), [risk, emp])
            XCTAssertEqual(project.runs.compactMap(\.typeOneGage), [study])
            XCTAssertEqual(project.runs.map(\.inputs), reports.map(\.inputs))
            XCTAssertTrue(project.runs.allSatisfy { $0.minitabTables == nil && project.isOutdated($0) == stale })
        }
    }

    func testRangeFallbackAndConditionalRisk() throws {
        let workbook = try gageData()
        let session = try SessionCommands.execute("""
            WHEELER;
              PARTS C1;
              OPER C2;
              RESP C3;
              XBAR;
              ALPHA 0.07;
              INCREMENT 0.25;
              TESTAT;
              NODEFAULT;
              GMRANGE.
            WHEELER;
              PARTS C1;
              OPERATORS C2;
              RESPONSE C3;
              ALPHA 0.07;
              LSL -1.2;
              USL 1.2;
              SIGMA 1.2;
              NODEFAULT;
              TRISK.
            WHEELER;
              PARTS C1;
              OPERATORS C2;
              RESPONSE C3;
              NODEFAULT;
              SSTDDEV C4.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(session.issue)
        XCTAssertEqual(session.reports.count, 2)
        let ranges = try XCTUnwrap(session.reports.first?.emp)
        XCTAssertEqual(ranges.sections, [.statistics, .operatorDispersion])
        XCTAssertEqual(try XCTUnwrap(ranges.degreesOfFreedom), 54.65, accuracy: 1e-12)
        XCTAssertEqual(ranges.resolution.current, 0.25)
        for (value, expected) in zip(ranges.components.map(\.variance),
                                     [0.04074852974080061, 0.05275424388439338, 1.2152886768421651, 1.3087914504673592]) {
            XCTAssertEqual(value, expected, accuracy: 1e-12)
        }
        let anome = try XCTUnwrap(ranges.mainEffects?.points.first?.limits)
        let anomr = try XCTUnwrap(ranges.operatorDispersion?.points.first?.limits)
        XCTAssertEqual(anome.lower, -0.06666759621747094, accuracy: 1e-11)
        XCTAssertEqual(anomr.lower, 0.24277505233049204, accuracy: 1e-11)
        XCTAssertEqual(anomr.upper, 0.4479583886782472, accuracy: 1e-11)
        let anova = try XCTUnwrap(session.reports.last?.emp)
        XCTAssertEqual(anova.sections, [.risk])
        XCTAssertEqual(anova.degreesOfFreedom, 78)
        XCTAssertEqual(anova.total, 1.1778751419225493, accuracy: 1e-12)
        let risk = try XCTUnwrap(anova.risk)
        XCTAssertEqual(risk.jointFalseAccept, 0.040703890570795986, accuracy: 1e-10)
        XCTAssertEqual(risk.jointFalseReject, 0.056570698769118494, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(risk.falseAcceptGivenBad), 0.13502966980492012, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(risk.falseRejectGivenGood), 0.08098234477838502, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(session.workbook.sheets[0].columns.last?.values.first?.number),
                       0.19993317972081662, accuracy: 1e-12)
    }

    func testOneWayAndInteractionWithMoreThanEightReplicates() throws {
        let parts = Column(id: "C1", name: "Part", kind: .text,
                           values: (0..<36).map { .text($0 / 9 % 2 == 0 ? "P1" : "P2") })
        let operators = Column(id: "C2", name: "Operator", kind: .text,
                               values: (0..<36).map { .text($0 < 18 ? "A" : "B") })
        let responses = Column(id: "C3", name: "Response", kind: .numeric,
                               values: (0..<36).map { index in
            let sample = [0.0, 10, 5, 6][index / 9]
            return .number(sample + Double(index % 9 - 4) * (index < 18 ? 0.1 : 0.2))
        })
        let oneWay = try EMP.fit(parts: parts, operators: nil, measurements: responses)
        XCTAssertNil(oneWay.iccWithBias)
        XCTAssertNil(oneWay.mainEffects)
        XCTAssertFalse(oneWay.sections.contains(.parallelism))
        var options = EMP.Options()
        options.decisionAlpha = 0.001
        let result = try EMP.fit(parts: parts, operators: operators, measurements: responses, options: options)
        XCTAssertEqual(result.degreesOfFreedom, 32)
        XCTAssertNotNil(result.iccWithInteraction)
        XCTAssertEqual(result.operatorDispersion?.kind, .standardDeviation)
        let values = try XCTUnwrap(result.operatorDispersion).points.compactMap(\.value)
        XCTAssertEqual(values[0], sqrt(7.5) * 0.1, accuracy: 1e-12)
        XCTAssertEqual(values[1], sqrt(7.5) * 0.2, accuracy: 1e-12)

        options.method = .ranges
        XCTAssertThrowsError(try EMP.fit(parts: parts, operators: nil, measurements: responses, options: options))
    }

    private func gageData() throws -> Workbook {
        let samples = ProcessInfo.processInfo.environment["MINITAB_GAGE_RR_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/crossed-gage-rr"
        let url = URL(fileURLWithPath: samples).appendingPathComponent("GageData.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide GageData.MWX.") }
        return try WorkbookReading.read(url)
    }
}
