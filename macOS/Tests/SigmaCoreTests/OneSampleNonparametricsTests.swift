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

    func testMeanAndSumRecoverAfterIntermediateOverflow() throws {
        let m = Double.greatestFiniteMagnitude
        let tiny = Double.leastNonzeroMagnitude
        for tail in [tiny, -tiny, 1, -1, m, -m] {
            let data = [m, m, -m, -m, tail]
            XCTAssertEqual(Statistics.compensatedSum(data), tail)
            XCTAssertEqual(try Statistics.center(data), tail / 5)
        }
        XCTAssertFalse(Statistics.compensatedSum([m, m]).isFinite)
        XCTAssertFalse(Statistics.compensatedSum([m, .infinity, -m]).isFinite)
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [m, m, -m, -m, 1].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "W", rowCount: 5, columns: [column])
        let report = try SessionCommands.execute("LET K1=SUM(C1)\nSTATS C1;\nMEAN C2;\nSUMS C3.",
                                                 workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(report.issue)
        XCTAssertEqual(report.worksheet.constants?[1]?.value, 1)
        XCTAssertEqual(report.worksheet.columns.first { $0.id == "C2" }?.values.first, .number(0.2))
        XCTAssertEqual(report.worksheet.columns.first { $0.id == "C3" }?.values.first, .number(1))
    }

    func testRunsKeepTiesAtTheMeanAfterCancellation() throws {
        let h = 0x1p55
        let first = [-2, 3, -2, 2, 1, 2, -3, -3, -0.25, -3, -h, -1,
                     -3, -3.5, -2, -2, 2, h, 1, 1, 2, 2, 3]
        let result = try OneSampleNonparametrics.runs(first)
        XCTAssertEqual(result.cutoff, -0.25)
        XCTAssertEqual(result.above, 11)
        XCTAssertEqual(result.observed, 6)
        XCTAssertEqual(try XCTUnwrap(result.p), 0.0055938545431831795, accuracy: 1e-14)
        let second = try OneSampleNonparametrics.runs([3, h, 0.5, -h, -1])
        XCTAssertEqual(second.cutoff, 0.5)
        XCTAssertEqual(second.above, 2)
        let m = Double.greatestFiniteMagnitude, x = 0x1.ffffffffffffcp-1022
        let tiny = try OneSampleNonparametrics.runs([m, m, -m, -m, x, 6 * x, 0])
        XCTAssertEqual(tiny.cutoff, x)
        XCTAssertEqual(tiny.above, 3)
    }

    func testRunsKeepDecisionsWhenDifferentScalesCancel() throws {
        // The exact mean is negative, so zero starts its own run.
        let tail: [Double] = [1, 1, 1, -1, -1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, 1, -1, -1, -1, -1, 0, -1]
        for (high, low) in [(0x1p55, 0x1p-55), (1.0, Double.leastNonzeroMagnitude)] {
            let data = [high, 1, -low, -1, -high] + tail
            for sample in [data, Array(data.reversed())] {
                let runs = try OneSampleNonparametrics.runs(sample)
                XCTAssertEqual(runs.cutoff, -low / 28)
                XCTAssertEqual(runs.above, 14)
                XCTAssertEqual(runs.observed, 10)
                XCTAssertEqual(try XCTUnwrap(runs.p), 0.054126576447470466, accuracy: 1e-14)
                XCTAssertEqual(try OneSampleNonparametrics.runs(sample, cutoff: 0).observed, 8)
            }
        }
        let max = Double.greatestFiniteMagnitude, u = Double.leastNonzeroMagnitude
        let tiny = [max, max, -max, -max] + Array(repeating: -u, count: 10) + [0]
        XCTAssertEqual(try Statistics.center(tiny), -u)
        XCTAssertEqual(try OneSampleNonparametrics.runs(tiny).above, 3)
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

    func testSignIntervalsUseExactBinomialRanksAndPreserveZeroCrossings() throws {
        let start = -1.125
        for x in [start.nextDown, start, start.nextUp] {
            let values = [x, 0.125, 0.125, 0.125]
            let result = try MedianInterval.signIntervals(values, confidence: 0.5)
            XCTAssertEqual(result.narrower?.confidence, 0.375)
            XCTAssertEqual(result.wider?.confidence, 0.875)
            XCTAssertEqual(result.interpolated.lower, (x - start) / 10)
            XCTAssertEqual(result.interpolated.upper, 0.125)
        }
        let sorted = [0.0, 1, 2, 3]
        XCTAssertEqual(try MedianInterval.signIntervals(sorted, confidence: 0.375).outerRank, 2)
        XCTAssertEqual(try MedianInterval.signIntervals(sorted, confidence: 0.375.nextUp).outerRank, 1)
        let long = (0..<51).map { Double($0) }
        XCTAssertEqual(try MedianInterval.signIntervals(long, confidence: 0.4245969770872465.nextUp).outerRank, 23)
        XCTAssertEqual(try MedianInterval.signIntervals(long, confidence: 0.4245969770872464).outerRank, 24)
        let high = Double.greatestFiniteMagnitude
        let interval = try MedianInterval.interpolated([high, high, high, high], confidence: 0.8)
        XCTAssertEqual(interval.lower, high)
        XCTAssertEqual(interval.upper, high)
    }

    func testMedianIntervalPreservesOppositeSignsInTheNormalApproximation() throws {
        // Independent normal integrals at z = 15/√52 and 13/√52.
        let values = Array(repeating: -3420245609288080.0, count: 19)
            + Array(repeating: 3378805929606699.0, count: 33)
        let scaled = values.map { $0 * 0x1p60 }
        let lower = try MedianInterval.interpolated(scaled, confidence: 0.95)
        let upper = try MedianInterval.interpolated(scaled.reversed().map { -$0 }, confidence: 0.95)
        XCTAssertEqual(lower.lower, -21.9275787709634, accuracy: 1e-12)
        XCTAssertEqual(upper.upper, -lower.lower)
        let tiny = try MedianInterval.interpolated([-1e250, 0, 1], confidence: .leastNonzeroMagnitude)
        XCTAssertEqual(tiny.lower, -3.2937709722749766e-74, accuracy: 1e-87)
        let u = Double.leastNonzeroMagnitude
        let half = try MedianInterval.interpolated([-5 * u, 2 * u, 2 * u], confidence: 15.0 / 38)
        XCTAssertEqual(half.lower, -u)
        let mirrored = try MedianInterval.interpolated([-2 * u, -2 * u, 5 * u], confidence: 15.0 / 38)
        XCTAssertEqual(mirrored.upper, u)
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

    func testSignedRanksCompareUnroundedDistancesFromNull() throws {
        for (center, step) in [(0.0, 2.0), (1e16, 2.0), (0.0, Double.leastNonzeroMagnitude), (1.0, Double.ulpOfOne)] {
            let data = Array(repeating: center - step, count: 3) + Array(repeating: center + 2 * step, count: 7)
            let result = try OneSampleNonparametrics.median(data + [nil, center], method: .wilcoxon,
                                                             mode: .hypothesis(null: center, alternative: .twoSided))
            guard case .signedRanks(let test) = result.outcome else { return XCTFail("Missing signed ranks") }
            XCTAssertEqual(test.count, 10)
            XCTAssertEqual(test.statistic, 49) // Positive ranks 4...10.
            XCTAssertEqual(try XCTUnwrap(test.p), 0.032312911243244126, accuracy: 1e-14)
        }
        // Both absolute differences round to 1, but the positive one is smaller.
        let result = try OneSampleNonparametrics.median([-1, 1], method: .wilcoxon,
                                                         mode: .hypothesis(null: .leastNonzeroMagnitude, alternative: .less))
        guard case .signedRanks(let test) = result.outcome else { return XCTFail("Missing signed ranks") }
        XCTAssertEqual(test.statistic, 1)
    }

    func testWalshEstimateAndBoundsRoundOnlyAfterSelection() throws {
        let t = Double.leastNonzeroMagnitude
        for sign in [1.0, -1.0] {
            let neighbor = sign * 1.0.nextUp
            let estimate = try OneSampleNonparametrics.median([sign, neighbor, neighbor], method: .wilcoxon,
                                                              mode: .confidence(0.95))
            XCTAssertEqual(estimate.estimate, neighbor)
            let data = Array(repeating: sign * t, count: 2) + Array(repeating: sign * 2 * t, count: 8)
            let result = try OneSampleNonparametrics.median(data, method: .wilcoxon, mode: .confidence(0.95))
            guard case .intervals(let rows) = result.outcome else { return XCTFail("Missing interval") }
            XCTAssertEqual(rows[0].bounds.lower, sign * 2 * t)
            XCTAssertEqual(rows[0].bounds.upper, sign * 2 * t)
        }
        let mixed = try OneSampleNonparametrics.median([-1, -1, t, Double.ulpOfOne / 2], method: .wilcoxon,
                                                       mode: .confidence(0.95))
        XCTAssertEqual(mixed.estimate, (-0.5).nextUp)
        let max = Double.greatestFiniteMagnitude
        let high = max.nextDown
        let extreme = try OneSampleNonparametrics.median([high, high, t], method: .wilcoxon,
                                                         mode: .confidence(0.95))
        XCTAssertEqual(extreme.estimate, (0.75 * high).nextUp)
        XCTAssertEqual(RankTests.midpoint(max, max), max)
        XCTAssertEqual(RankTests.midpoint(-max, max), 0)
    }

    func testSignedRankIntervalResolvesCutoffOnBothSidesOfInteger() throws {
        for (level, lo, hi) in [(0.7149505925973874, 0.0, 40.0),
                                (0.7149505925973872, 9.5, 29.5),
                                (0.40701990198257326, 19.0, 20.0),
                                (0.4070199019825734, 9.5, 29.5)] {
            let ci = try OneSampleNonparametrics.median([0, 19, 40], method: .wilcoxon, mode: .confidence(level))
            guard case .intervals(let rows) = ci.outcome else { return XCTFail("Missing signed-rank interval") }
            XCTAssertEqual(rows[0].bounds.lower, lo)
            XCTAssertEqual(rows[0].bounds.upper, hi)
        }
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
