import Foundation
import XCTest
@testable import SigmaCore

final class OneSampleNonparametricsTests: XCTestCase {
    func testMPXRetainsTestsIntervalsAndRunsWithoutRerunningThem() throws {
        let book = try workbook("StainlessSteelComposition")
        let commands = "STEST 18 C1\nSINT 95 C1\nWTEST 18 C1\nWINT 95 C1\nRUNS C1\nRUNS 18 C1"
        let outcome = try SessionCommands.execute(commands, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 6)
        var project = SigmaProject(workbook: book, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            try MinitabProjectWriting.encode(project).write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, outcome.reports.count)
            for (saved, original) in zip(project.runs, outcome.reports) {
                XCTAssertEqual(saved.oneSampleNonparametric, original.oneSampleNonparametric)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(saved.parameters, original.parameters)
                XCTAssertEqual(saved.minitabCommandLines, original.minitabCommandLines)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertTrue(saved.minitabTables?.isEmpty != false)
                XCTAssertEqual(try ResultOutputExport.plainText(saved), try ResultOutputExport.plainText(original))
            }
        }
    }

    func testInvalidCountsInSavedSignReportFailBeforeRendering() throws {
        let book = try workbook("StainlessSteelComposition")
        let outcome = OneSampleNonparametrics.SignResult(below: Int.max, equal: 1, above: 1, p: 0.5)
        let report = OneSampleNonparametrics.MedianResult(method: .sign, count: 12, missing: 0,
                                                          estimate: 17.7, outcome: .sign(outcome))
        let run = AnalysisRun(title: "Sign", worksheet: book.sheets[0].name, inputs: [], metrics: [],
                              oneSampleNonparametric: .median(report))
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertThrowsError(try SigmaProject.decode(project.encode()))
        XCTAssertThrowsError(try MinitabProjectWriting.encode(project))
        XCTAssertThrowsError(try ResultOutputExport.plainText(run))
    }

    func testRunsCompareWithUnroundedMeanAndExportSmallSampleCaution() throws {
        let shift = 1e16
        let data = [0.0, 2, 2, 2].map { $0 + shift }
        let result = try OneSampleNonparametrics.runs(data)
        XCTAssertEqual(result.above, 3)
        XCTAssertEqual(result.observed, 2)
        XCTAssertEqual(try OneSampleNonparametrics.runs(data, cutoff: shift + 2).above, 0)
        let report = OneSampleNonparametrics.Report.runs(result)
        let run = AnalysisRun(title: "Runs", worksheet: "Sheet", inputs: [], metrics: [], oneSampleNonparametric: report)
        let caution = "не менее 11 наблюдений"
        XCTAssertTrue(try ResultOutputExport.plainText(run).contains(caution))
        let snapshot = MinitabProjectOutput.TableSnapshot(report: report, inputs: [], parameters: [])
        XCTAssertTrue(snapshot.tables.flatMap(\.rows).joined().contains { $0.text.contains(caution) })
    }

    func testPublishedOneSampleReportsRoundTrip() throws {
        let steel = try workbook("StainlessSteelComposition")
        let chromium = steel.sheets[0].columns[0].numbers
        let sign = try OneSampleNonparametrics.median(chromium, method: .sign,
                                                      mode: .hypothesis(null: 18, alternative: .twoSided))
        XCTAssertEqual(sign.count, 12)
        XCTAssertEqual(sign.estimate, 17.7, accuracy: 1e-12)
        guard case .sign(let signTest) = sign.outcome else { return XCTFail("Missing sign test") }
        XCTAssertEqual([signTest.below, signTest.equal, signTest.above], [8, 0, 4])
        XCTAssertEqual(signTest.p, 0.3876953125, accuracy: 1e-12)

        let antacid = try workbook("AntacidReactionTime").sheets[0].columns[0].numbers
        let signed = try OneSampleNonparametrics.median(antacid, method: .wilcoxon,
                                                        mode: .hypothesis(null: 12, alternative: .less))
        XCTAssertEqual(signed.estimate, 11.55, accuracy: 1e-12)
        guard case .signedRanks(let wilcoxon) = signed.outcome else { return XCTFail("Missing signed-rank test") }
        XCTAssertEqual(wilcoxon.count, 16)
        XCTAssertEqual(wilcoxon.statistic, 53)
        XCTAssertEqual(try XCTUnwrap(wilcoxon.p), 0.22669446631313372, accuracy: 1e-12)

        let treatments = try workbook("TreatmentAssignments").sheets[0].columns[0].numbers
        let runs = try OneSampleNonparametrics.runs(treatments)
        XCTAssertEqual(runs.cutoff, 2, accuracy: 1e-12)
        XCTAssertEqual(runs.atOrBelow, 23)
        XCTAssertEqual(runs.above, 12)
        XCTAssertEqual(runs.observed, 17)
        XCTAssertEqual(runs.expected, 16.771428571428572, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(runs.p), 0.9304170119168873, accuracy: 1e-12)
        XCTAssertFalse(runs.smallGroups)

        let reports: [OneSampleNonparametrics.Report] = [.median(sign), .median(signed), .runs(runs)]
        let project = SigmaProject(workbook: steel, runs: reports.map {
            AnalysisRun(title: "Test", worksheet: "Worksheet", inputs: [], metrics: [], oneSampleNonparametric: $0)
        })
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.compactMap(\.oneSampleNonparametric), reports)
    }

    func testSignIntervalAndDistributionThresholdUseTotalSampleSize() throws {
        let steel = try workbook("StainlessSteelComposition").sheets[0].columns[0].numbers
        let ci = try OneSampleNonparametrics.median(steel, method: .sign, mode: .confidence(0.95))
        guard case .intervals(let intervals) = ci.outcome else { return XCTFail("Missing sign intervals") }
        XCTAssertEqual(intervals.count, 3)
        XCTAssertEqual(intervals[0].lowerRank, 4)
        XCTAssertEqual(intervals[0].upperRank, 9)
        XCTAssertEqual(intervals[0].bounds.confidence, 0.85400390625, accuracy: 1e-12)
        XCTAssertNil(intervals[1].lowerRank)
        XCTAssertEqual(intervals[1].bounds.lower, 17.42631184407796, accuracy: 1e-12)
        XCTAssertEqual(intervals[1].bounds.upper, 18.763193403298352, accuracy: 1e-12)
        XCTAssertEqual(intervals[2].bounds.confidence, 0.96142578125, accuracy: 1e-12)
        let series: [Double?] = Array(repeating: 1, count: 31) + Array(repeating: -1, count: 18) + [0, nil]
        let mode = OneSampleNonparametrics.MedianMode.hypothesis(null: 0, alternative: .twoSided)
        let exact = try OneSampleNonparametrics.median(series, method: .sign, mode: mode)
        let normal = try OneSampleNonparametrics.median(series + [0], method: .sign, mode: mode)
        guard case .sign(let a) = exact.outcome, case .sign(let b) = normal.outcome else {
            return XCTFail("Missing sign tests")
        }
        XCTAssertTrue(a.exact)
        XCTAssertFalse(b.exact)
        XCTAssertEqual([a.equal, b.equal, exact.missing], [1, 2, 1])
        XCTAssertEqual(a.p, 0.08543313315739454, accuracy: 1e-12)
        XCTAssertEqual(b.p, 0.0864762654936656, accuracy: 1e-12)
    }

    func testSignedRankPublishedIntervalAndCoincidentPairs() throws {
        let data: [Double?] = [24, 12, 24, 19, 12, 21, 23, 11, 17, 19, 23, 14, 23, 15, 14, 6]
        let ci = try OneSampleNonparametrics.median(data, method: .wilcoxon, mode: .confidence(0.95))
        guard case .intervals(let intervals) = ci.outcome else { return XCTFail("Missing signed-rank interval") }
        XCTAssertEqual(ci.estimate, 17.5)
        XCTAssertEqual(intervals[0].bounds.lower, 14.5)
        XCTAssertEqual(intervals[0].bounds.upper, 21)
        XCTAssertEqual(intervals[0].bounds.confidence, 0.9475082608534733, accuracy: 1e-12)

        let mode = OneSampleNonparametrics.MedianMode.hypothesis(null: 0, alternative: .less)
        let tied = try OneSampleNonparametrics.median([-3, -1, 0, 1, 2, 2], method: .wilcoxon, mode: mode)
        XCTAssertEqual(tied.estimate, 0.5)
        guard case .signedRanks(let statistics) = tied.outcome else { return XCTFail("Missing signed-rank test") }
        XCTAssertEqual(statistics.count, 5)
        XCTAssertEqual(statistics.statistic, 8.5)
        XCTAssertEqual(try XCTUnwrap(statistics.p), 0.6570847827741971, accuracy: 1e-12)
    }

    func testRunsUsesSheetOrderAndReportsSmallSides() throws {
        let dice: [Double?] = [4, 6, 3, 2, 2, 1, 6, 4, 4, 5, 1, 1, 4, 5, 3, 1, 5, 6, 6, 3, 4, 4, 5, 2, 3]
        let result = try OneSampleNonparametrics.runs([nil] + dice + [nil], cutoff: 3.5)
        XCTAssertFalse(result.usesMean)
        XCTAssertEqual(result.observed, 10)
        XCTAssertEqual(try XCTUnwrap(result.p), 0.16843265868323576, accuracy: 1e-12)
        let small = try OneSampleNonparametrics.runs([1, 3, 1, 3, 1, 3], cutoff: 1)
        XCTAssertEqual(small.atOrBelow, 3)
        XCTAssertTrue(small.smallGroups)
        XCTAssertNotNil(small.p)
        let constant = try OneSampleNonparametrics.runs([1, 1, 1])
        XCTAssertEqual(constant.observed, 1)
        XCTAssertNil(constant.p)
        XCTAssertThrowsError(try OneSampleNonparametrics.runs([1, nil, 3]))
    }

    private func workbook(_ name: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ONE_SAMPLE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ONE_SAMPLE_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent(name + ".MWX"))
    }
}
