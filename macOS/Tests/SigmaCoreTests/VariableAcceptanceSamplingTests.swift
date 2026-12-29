import Foundation
import XCTest
@testable import SigmaCore

final class VariableAcceptanceSamplingTests: XCTestCase {
    func testMPXRetainsSamplingPlansAndLotDecision() throws {
        var sheet = Worksheet(id: 1, name: "Lots", rowCount: 4, columns: [
            Column(id: "C1", name: "Thickness", kind: .numeric, values: [.number(4.05), .missing, .number(4.1), .number(3.95)])
        ])
        sheet.dataRevision = UUID()
        let result = try SessionCommands.execute("""
            AASA 2;
              CREATE;
              PROPORTION;
              AQL .01;
              RQL .06;
              LOTSIZE 5000;
              GOC;
              GAOQ;
              GATI.
            VASAMPLING;
              CREATE;
              LSPEC .395;
              USPEC .415;
              LOTSIZE 3600;
              AQL 100;
              RQL 600;
              PPM;
              GAREGION.
            ARDECISION C1;
              USPEC 4.4;
              SIGMA .1;
              CDISTANCE 3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let attr = try XCTUnwrap(result.reports.first?.acceptanceSampling)
        let variable = try XCTUnwrap(result.reports[1].variableAcceptanceSampling)
        let qualities = try XCTUnwrap(attr.exportTables.last?.rows.first)
        XCTAssertEqual(qualities[1], .number(0.01))
        XCTAssertEqual(try XCTUnwrap(qualities[2].number), 97.275578833844, accuracy: 1e-10)
        XCTAssertEqual(variable.exportTables.last?.rows.first?[1], .number(100))
        XCTAssertEqual(variable.evaluations.first?.region.count, 103)
        XCTAssertTrue(result.reports.allSatisfy { $0.worksheetRevision == sheet.dataRevision })
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("AASA") == true && warning?.contains("VASAMPLING") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            for (saved, original) in zip(project.runs, result.reports) {
                XCTAssertEqual(saved.acceptanceSampling, original.acceptanceSampling)
                XCTAssertEqual(saved.variableAcceptanceSampling, original.variableAcceptanceSampling)
                XCTAssertEqual(saved.acceptanceDecision, original.acceptanceDecision)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertNil(saved.minitabTables)
                let text = try ResultOutputExport.plainText(saved, source: stale ? .changed : .current)
                XCTAssertEqual(text.contains("Данные изменились"), stale)
                if saved.acceptanceSampling != nil { XCTAssertTrue(text.contains("Дефектов на изделие")) }
                if saved.variableAcceptanceSampling != nil { XCTAssertTrue(text.contains("Несоответствующих на миллион")) }
                if saved.acceptanceDecision != nil { XCTAssertTrue(text.contains("Партия принята")) }
            }
        }
    }

    func testDecisionRejectsInconsistentStoredResults() throws {
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [.number(1), .number(2)])
        for k in [1.0, 3.0] {
            let decision = try VariableAcceptanceSampling.decide(column, specifications: .init(lower: 0, sigma: 1), criticalDistance: k)
            XCTAssertEqual(decision.accepted, k == 1)
            try decision.validate()
            let data = try JSONEncoder().encode(decision)
            let changes: [String: Any] = ["accepted": !decision.accepted, "deviation": 2.0, "upperZ": 2.0, "lowerZ": NSNull()]
            for (field, value) in changes {
                var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                object[field] = value
                let modified = try JSONSerialization.data(withJSONObject: object)
                let stored = try JSONDecoder().decode(VariableAcceptanceSampling.Decision.self, from: modified)
                XCTAssertThrowsError(try stored.validate(), field)
            }
        }
    }

    func testPublishedPlansAndStorage() throws {
        let sheet = Worksheet(id: 1, name: "Планы", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            VASAMPLING;
              CREATE;
              LSPEC 0.09;
              SIGMA 0.025;
              LOTSIZE 2500;
              AQL 100;
              RQL 300;
              PPM;
              SSIZE C1;
              SANUMBER C2;
              SPACCEPT C3;
              SATI C4.
            VASAMPLING;
              CREATE;
              LSPEC .395;
              USPEC .415;
              LOTSIZE 3600;
              AQL 100;
              RQL 600;
              PPM;
              GAREGION;
              SSIZE C5;
              SANUMBER C6.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        guard columns.count == 6 else { return XCTFail("Expected six output columns") }
        XCTAssertEqual(columns[0].sampleNumbers, [104])
        XCTAssertEqual(try XCTUnwrap(columns[1].sampleNumbers.first ?? nil), 3.557503095496762, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(columns[2].sampleNumbers.first ?? nil), 0.9502332935160827, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(columns[3].sampleNumbers.last ?? nil), 2261.3515517004694, accuracy: 1e-4)
        XCTAssertEqual(columns[4].sampleNumbers, [259])
        XCTAssertEqual(try XCTUnwrap(columns[5].sampleNumbers.first ?? nil), 3.4491447510542783, accuracy: 1e-8)
        let camera = try XCTUnwrap(result.reports.last?.variableAcceptanceSampling?.evaluations.first)
        XCTAssertEqual(try XCTUnwrap(camera.points[0].accepting), 0.9511248331390809, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(camera.points[1].accepting), 0.10289908854690091, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(camera.maximumDeviation), 0.0027594655, accuracy: 1e-9)
        XCTAssertEqual(camera.region.count, 103)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testDecisionKeepsNonzeroVariationAfterChangesOfUnits() throws {
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let column = Column(id: "C1", name: "Lot", kind: .numeric,
                                values: [.number(10*unit), .missing, .number(2*unit), .number(14*unit)])
            let sheet = Worksheet(id: 1, name: "Lot", rowCount: 4, columns: [column])
            let workbook = Workbook(name: sheet.name, sheets: [sheet])
            let output = try SessionCommands.execute("""
                ARDECISION C1;
                  LSPEC \(-2 * unit);
                  CDISTANCE 2.
                ARDECISION C1;
                  USPEC \(16 * unit);
                  CDISTANCE 2.
                ARDECISION C1;
                  LSPEC \(-2 * unit);
                  USPEC \(16 * unit);
                  SIGMA \(2 * unit);
                  CDISTANCE 2.
                """, workbook: workbook, sheetID: 1)
            XCTAssertNil(output.issue)
            guard output.issue == nil else { continue }
            XCTAssertEqual(output.workbook, workbook)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            let lots = restored.runs.compactMap(\.acceptanceDecision)
            XCTAssertEqual(lots.map(\.accepted), [false, false, true])
            guard lots.count == 3 else { continue }
            let sd = sqrt(112.0 / 3)
            XCTAssertEqual(lots[0].deviation / unit, sd, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(lots[0].lowerZ), 32 / (3*sd), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(lots[1].upperZ), 22 / (3*sd), accuracy: 1e-12)
            XCTAssertEqual(lots[2].deviation, 2 * unit)
        }
    }

    func testPublishedObservationDecision() throws {
        guard let samples = ProcessInfo.processInfo.environment["MINITAB_VARIABLE_ACCEPTANCE_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_VARIABLE_ACCEPTANCE_SAMPLES to the official Minitab sample folder.")
        }
        let input = URL(fileURLWithPath: samples).appendingPathComponent("CameraLensThickness.MWX")
        let book = try WorkbookReading.read(input)
        let sheet = try XCTUnwrap(book.sheets.first)
        let outcome = try SessionCommands.execute("""
            ARDECISION C1;
              LSPEC .395;
              USPEC .415;
              CDISTANCE 3.44914.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first?.acceptanceDecision)
        XCTAssertFalse(report.accepted)
        XCTAssertEqual(report.plan.sampleSize, 259)
        XCTAssertEqual(report.mean, 0.403108, accuracy: 5e-7)
        XCTAssertEqual(report.deviation, 0.0469204, accuracy: 5e-8)
        XCTAssertEqual(try XCTUnwrap(report.lowerZ), 0.172803, accuracy: 5e-7)
        XCTAssertEqual(try XCTUnwrap(report.upperZ), 0.253452, accuracy: 5e-7)
        XCTAssertEqual(try XCTUnwrap(report.maximumDeviation), 0.0027594687456, accuracy: 1e-12)
        XCTAssertEqual(outcome.workbook, book)
    }

    func testKnownSigmaOCMatchesMinitabForNarrowAndVeryWideLimits() throws {
        var options = VariableAcceptanceSampling.Options()
        options.specifications = .init(lower: 0, upper: 1.5, sigma: 1)
        options.unit = .proportion
        options.additionalLevels = [0.4, 0.5, 0.55, 0.6, 0.7, 0.8]
        options.curves = []
        let request = VariableAcceptanceSampling.Request.compare(sampleSizes: [5], criticalDistances: [0.05])
        let plan = try VariableAcceptanceSampling.run(request, options: options)
        let points = try XCTUnwrap(plan.evaluations.first?.points)
        XCTAssertNil(try XCTUnwrap(points.first).accepting)
        // Minitab 22.6 switches to the dominant tail when the mean is outside the limits.
        let expected = [0.6958002396584491, 0.5114691714138558, 0.2487194243078209, 0.0994962095794939, 0.023090870844700406]
        XCTAssertEqual(points.count, expected.count + 1)
        for (point, reference) in zip(points.dropFirst(), expected) {
            XCTAssertEqual(try XCTUnwrap(point.accepting), reference, accuracy: 2e-10)
        }

        options.specifications.upper = 1e22
        let wide = try VariableAcceptanceSampling.run(request, options: options)
        XCTAssertEqual(try XCTUnwrap(wide.evaluations.first?.points.first?.accepting), 0.675336720479579, accuracy: 2e-10)
        options.specifications.upper = nil
        let oneSided = try VariableAcceptanceSampling.run(request, options: options)
        for (point, reference) in zip(try XCTUnwrap(wide.evaluations.first).points, try XCTUnwrap(oneSided.evaluations.first).points) {
            XCTAssertEqual(try XCTUnwrap(point.accepting), try XCTUnwrap(reference.accepting), accuracy: 1e-12)
        }
    }

    func testPublishedComparisonBroadcastAndWallis() throws {
        var options = VariableAcceptanceSampling.Options()
        options.specifications = .init(lower: 0.09, sigma: 0.025)
        options.unit = .ppm
        options.aql = 100
        options.rql = 300
        options.lotSize = 2500
        let result = try VariableAcceptanceSampling.run(.compare(sampleSizes: [50, 75, 100, 104],
                                                                 criticalDistances: [3.5575]), options: options)
        XCTAssertEqual(result.evaluations.map(\.plan.sampleSize), [50, 75, 100, 104])
        XCTAssertEqual(result.evaluations.map { ($0.consumerRisk ?? 0) * 1000 }.map { Int($0.rounded()) },
                       [187, 138, 104, 100])
        XCTAssertEqual(try XCTUnwrap(result.evaluations.first?.maximumOutgoingQuality?.outgoingQuality),
                       96.8, accuracy: 0.05)

        options.specifications = .init(lower: 0.395, upper: 0.415, wallis: true)
        options.rql = 600
        options.acceptanceRegion = true
        let wallis = try VariableAcceptanceSampling.run(.compare(sampleSizes: [259], criticalDistances: [3.44914]), options: options)
        XCTAssertEqual(try XCTUnwrap(wallis.evaluations.first?.maximumDeviation), 0.0027532722532993, accuracy: 1e-12)
        XCTAssertEqual(wallis.evaluations.first?.region.count, 101)

        options.specifications = .init(lower: 0, upper: 2, sigma: 1)
        options.aql = 100
        options.rql = 200
        XCTAssertThrowsError(try VariableAcceptanceSampling.run(.create, options: options))
        XCTAssertThrowsError(try VariableAcceptanceSampling.run(.compare(sampleSizes: [259], criticalDistances: [3.44914]),
                                                                 options: options, cancellation: { throw CancellationError() }))
    }

    func testDecisionRetainsLowComponentsAndSubnormalRatios() throws {
        let k = 1.0.nextUp, t = 0x1p-110, u = Double.leastNonzeroMagnitude
        let b = 0x1p800, r = 0x1p-800
        let examples: [([Double], Double, Double?, Double, Double, Bool)] = [
            ([b, 2*b, -r], 0, b, 1, 1.0.nextDown, false),
            ([-b, -r, b], -b, nil, 1, 1.0.nextDown, false),
            ([-b, r, b], -b, nil, 1, 1, true),
            ([k, 2*k, -t], 0, 1, k, 1, false),
            ([-1, t, 1], -k, nil, k, k, true),
            ([0, 3*u], 0, u, 1.75, 1.5, false),
            ([0, 3*u], 0, nil, 0.75, sqrt(0.5), false)
        ]
        for (x, limit, sigma, threshold, z, accepted) in examples {
            for sign in [-1.0, 1.0] {
                let column = Column(id: "C1", name: "Lot", kind: .numeric, values: x.map { .number(sign * $0) })
                let spec = VariableAcceptanceSampling.Specifications(lower: sign > 0 ? limit : nil,
                                                                      upper: sign < 0 ? -limit : nil, sigma: sigma)
                let lot = try VariableAcceptanceSampling.decide(column, specifications: spec, criticalDistance: threshold)
                XCTAssertEqual(lot.accepted, accepted)
                XCTAssertEqual(try XCTUnwrap(lot.lowerZ ?? lot.upperZ), z, accuracy: 1e-15)
                XCTAssertNoThrow(try lot.validate())
            }
        }
    }

    func testDecisionKeepsTheSideOfTheCriticalDistanceAfterProjectRestore() throws {
        let cases: [([Double], Double?, Double, Bool)] = [
            ([0, 6, 14], 3, 2.555555555555556, false),
            ([6, 12, 3, 13, 8, 5, 4], 3, 2.761904761904762, true),
            ([2, 8, 16, 9], nil, 1.6994042142893209, false),
            ([5, 11, 2, 12, 7, 4], nil, 1.9727709519948156, true),
            ([0, 1, 2], nil, 2, true),
            ([1, 1, 1], 1, 2, true)
        ]
        for (x, sigma, k, expected) in cases {
            for sign in [-1.0, 1.0] {
                let values = x.map { Cell.number(sign * $0) }
                let column = Column(id: "C1", name: "Lot", kind: .numeric, values: values)
                let sheet = Worksheet(id: 1, name: "W", rowCount: x.count, columns: [column])
                let spec = VariableAcceptanceSampling.Specifications(lower: sign > 0 ? -1 : nil,
                                                                      upper: sign < 0 ? 1 : nil, sigma: sigma)
                let lot = try VariableAcceptanceSampling.decide(column, specifications: spec, criticalDistance: k)
                let project = SigmaProject(workbook: Workbook(name: "W", sheets: [sheet]), runs: [lot.report(in: sheet)])
                let saved = try SigmaProject.decode(project.encode())
                XCTAssertEqual(try XCTUnwrap(saved.runs.first?.acceptanceDecision), lot)
                XCTAssertEqual(lot.accepted, expected)
                XCTAssertEqual(try XCTUnwrap(lot.lowerZ ?? lot.upperZ) >= k, expected)
            }
        }
    }

    func testDecisionKeepsDistancesWhenTheMeanIsBetweenRepresentableValues() throws {
        for offset in [0.0, 1e16, -1e16] {
            let input = Column(id: "C1", name: "X", kind: .numeric,
                               values: [.number(offset), .missing, .number(offset + 2)])
            let measured = try VariableAcceptanceSampling.decide(input, specifications: .init(lower: offset - 2),
                                                                 criticalDistance: 2)
            XCTAssertTrue(measured.accepted)
            XCTAssertEqual(measured.deviation, sqrt(2), accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(measured.lowerZ), 3 / sqrt(2), accuracy: 1e-14)
            let known = try VariableAcceptanceSampling.decide(input, specifications: .init(upper: offset + 4, sigma: 1),
                                                              criticalDistance: 3.5)
            XCTAssertFalse(known.accepted)
            XCTAssertEqual(known.upperZ, 3)
        }
    }

    func testKnownSigmaDecisionAndInvalidOptions() throws {
        let column = Column(id: "C1", name: "Толщина", kind: .numeric,
                            values: [.number(4.05), .missing, .number(4.1), .number(3.95)])
        let sheet = Worksheet(id: 1, name: "Измерения", rowCount: 4, columns: [column])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let valid = try SessionCommands.execute("""
            ARDECISION C1;
              USPEC 4.4;
              SIGMA .1;
              CDISTANCE 3.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(valid.issue)
        XCTAssertEqual(valid.reports.first?.acceptanceDecision?.accepted, true)
        let invalid = try SessionCommands.execute("""
            ARDECISION C1;
              LSPEC 5;
              USPEC 4;
              CDISTANCE 3.
            """, workbook: book, sheetID: 1)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }
}
