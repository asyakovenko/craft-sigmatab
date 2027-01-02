import Foundation
import XCTest
@testable import SigmaCore

final class OneProportionTests: XCTestCase {
    func testAgrestiCoullDecisionsBeforeRoundingInvertedInterval() throws {
        for (n,x,h,side,reject) in [
            (10,2,0.46726320221214374,Alternative.less,true),
            (10,2,0.06050197983790055,.greater,true),
            (10,2,0.045887270483884156,.twoSided,true),
            (91,17,0.11907187586991418,.twoSided,false),
            (301,104,0.39181640023032427,.less,false)
        ] {
            let sample = TwoProportions.Sample(label: "A", trials: n, events: x)
            let options = OneProportion.Options(method: .agrestiCoull, hypothesis: h, alternative: side)
            let fit = try OneProportion.estimate(sample, options: options, cancellation: {})
            XCTAssertEqual(try XCTUnwrap(fit.p) < 0.05, reject)
            XCTAssertNil(fit.z)
        }
    }

    func testBlakerSelectsOppositeTailBeforeRoundingSymmetricWeights() throws {
        let half = 0.5
        for (n,x,h,p) in [
            (34,23,half.nextDown,0.04095959151163695),
            (34,23,half,0.05761267291381955),
            (34,11,half.nextUp,0.04095959151163693),
            (3,2,half.nextDown,0.625),
            (3,2,half,1.0),
            (9,4,half.nextUp,0.75390625)
        ] {
            let sample = TwoProportions.Sample(label: "A", trials: n, events: x)
            let options = OneProportion.Options(method: .blaker, hypothesis: h)
            let fit = try OneProportion.estimate(sample, options: options, cancellation: {})
            let actual = try XCTUnwrap(fit.p)
            XCTAssertEqual(actual, p, accuracy: 1e-10)
            XCTAssertEqual(actual < 0.05, p < 0.05)
        }
    }

    func testScoreDecisionsAtRepresentableNullProportions() throws {
        let sample = TwoProportions.Sample(label: "A", trials: 10, events: 2)
        for (rate, side, corrected, reject) in [
            (0.45920719431251217, Alternative.less, false, false),
            (0.06855798773753208, .greater, false, false),
            (0.043685071674659064, .greater, true, false),
            (0.03542694374736631, .twoSided, true, true)
        ] {
            for method in corrected ? [.wilson] : [OneProportion.Method.wilson, .wald] {
                let options = OneProportion.Options(method: method, hypothesis: rate, alternative: side,
                                                     continuityCorrection: corrected)
                let result = try OneProportion.estimate(sample, options: options, cancellation: {})
                let p = try XCTUnwrap(result.p)
                XCTAssertEqual(p < 0.05, reject)
                XCTAssertEqual(p, 0.05, accuracy: 3e-17)
                XCTAssertEqual(result.z == nil, corrected)
            }
        }
    }

    func testOneFailureAtMaximumTrialCountRetainsSmallTail() throws {
        let n = Int(Int32.max)
        let sample = TwoProportions.Sample(label: "A", trials: n, events: n-1)
        let options = OneProportion.Options(method: .wilson, hypothesis: 0.9999999998961141, alternative: .less)
        let result = try OneProportion.estimate(sample, options: options, cancellation: {})
        XCTAssertEqual(result.z, -1.6448475308045643)
        XCTAssertEqual(result.p, 0.05000062873316746)
    }

    func testPublishedExampleAndProjectRoundTrip() throws {
        let sheet = Worksheet(id: 1, name: "Mail response", rowCount: 0, columns: [])
        let result = try SessionCommands.execute("PONE 1000 87;\nTEST 0.065;\nSPVALUE C1;\nSCONF C2 C3.",
                                                 workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        XCTAssertEqual(try XCTUnwrap(columns.first?.values.first?.number), 0.007, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(columns.dropFirst().first?.values.first?.number), 0.070617, accuracy: 0.0000005)
        XCTAssertEqual(try XCTUnwrap(columns.last?.values.first?.number), 0.106130, accuracy: 0.0000005)
        let report = try XCTUnwrap(result.reports.first)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, report.minitabTables)
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(project).write(to: mpx)
        let reopenedProject = try WorkbookReading.openProject(mpx)
        let reopened = try XCTUnwrap(reopenedProject.runs.first)
        XCTAssertEqual(reopened.title, report.title)
        XCTAssertEqual(reopened.minitabTables, report.minitabTables)
        XCTAssertEqual(reopened.inputs, report.inputs)
        XCTAssertEqual(reopened.parameters, report.parameters)
        XCTAssertTrue(project.isOutdated(report))
        XCTAssertTrue(reopenedProject.isOutdated(reopened))
        try MinitabProjectWriting.encode(reopenedProject).write(to: mpx)
        let twice = try WorkbookReading.openProject(mpx)
        XCTAssertEqual(twice.runs.first?.title, report.title)
        XCTAssertEqual(twice.runs.first?.parameters, report.parameters)
        XCTAssertTrue(twice.isOutdated(try XCTUnwrap(twice.runs.first)))
    }

    func testPublishedSmallSampleMethods() throws {
        let sheet = Worksheet(id: 1, name: "Defects", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let methods = [
            ("ABLAKER", 0.089, 0.0072, 0.1335),
            ("WILSON", 0.033, 0.0110, 0.1346),
            ("WILSON;\nCCORRRECTION", 0.155, 0.0070, 0.1486),
            ("ACOULL", 0.124, 0.0034, 0.1422)
        ]
        for (method, p, lower, upper) in methods {
            let run = try SessionCommands.execute("PONE 50 2;\nTEST 0.01;\n\(method);\nSPVALUE C1;\nSCONF C2 C3.",
                                                  workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(run.issue, method)
            let columns = run.worksheet.columns
            XCTAssertEqual(try XCTUnwrap(columns.first?.values.first?.number), p, accuracy: 0.0005, method)
            XCTAssertEqual(try XCTUnwrap(columns.dropFirst().first?.values.first?.number), lower, accuracy: 0.00005, method)
            XCTAssertEqual(try XCTUnwrap(columns.last?.values.first?.number), upper, accuracy: 0.00005, method)
        }
    }

    func testOneSidedTextColumnsAndAtomicStorage() throws {
        let sheet = Worksheet(id: 1, name: "Results", rowCount: 4, columns: [
            Column(id: "C1", name: "Machine A", kind: .text, values: [.text("Fail"), .text("Pass"), .missing, .text("Pass")]),
            Column(id: "C2", name: "Machine B", kind: .text, values: [.text("Pass"), .text("Fail"), .text("Fail"), .text("Pass")])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let command = "PONE C1 C2;\nEVENT \"Fail\";\nTEST 0.5;\nALTERNATIVE -1;\nSPVALUE C3;\nSCONF C4."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let pValues = Array(try XCTUnwrap(result.worksheet.columns.dropFirst(2).first).values.prefix(2))
        XCTAssertEqual(try XCTUnwrap(pValues.first?.number), 0.5, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(pValues.last?.number), 0.6875, accuracy: 1e-14)
        let limits = Array(try XCTUnwrap(result.worksheet.columns.last).values.prefix(2))
        XCTAssertEqual(try XCTUnwrap(limits.first?.number), 0.8646496378284162, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(limits.last?.number), 0.9023885371135856, accuracy: 1e-9)
        let bad = try SessionCommands.execute("PONE C1 C2;\nEVENT \"Fail\";\nSPVALUE C3;\nSCONF C3 C4.",
                                              workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.worksheet.columns.map(\.id), ["C1", "C2"])
    }

    func testWaldAndConfidenceOnlyAtTheCountBoundaries() throws {
        let sheet = Worksheet(id: 1, name: "Acceptance", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let wald = try SessionCommands.execute("PONE 45 24;\nTEST 0.7;\nCONFIDENCE 90;\nUSEZ;\nSPVALUE C1;\nSCONF C2 C3.",
                                               workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(wald.issue)
        let values = wald.worksheet.columns.compactMap { $0.values.first?.number }
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(try XCTUnwrap(values.first), 0.014695, accuracy: 0.000005)
        XCTAssertEqual(try XCTUnwrap(values.last), 0.655661, accuracy: 0.0000005)

        let exact = try SessionCommands.execute("PONE 10 0 10;\nCPEARSON;\nSCONF C1 C2.",
                                                workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(exact.issue)
        XCTAssertEqual(exact.reports.first?.minitabTables?.count, 1)
        XCTAssertEqual(exact.worksheet.columns.first?.values.first, .number(0))
        XCTAssertEqual(exact.worksheet.columns.last?.values.last, .number(1))
    }
}
