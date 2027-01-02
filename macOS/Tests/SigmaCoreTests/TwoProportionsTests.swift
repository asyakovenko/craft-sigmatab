import Foundation
import XCTest
@testable import SigmaCore

final class TwoProportionsTests: XCTestCase {
    func testNonzeroDifferenceUsesUnroundedScoreAtFivePercent() throws {
        let a = TwoProportions.Sample(label: "A", trials: 10, events: 2)
        let b = TwoProportions.Sample(label: "B", trials: 10, events: 3)
        let limit = 0.2770065998967162
        for difference in [limit.nextDown, limit, limit.nextUp] {
            for reverse in [false, true] {
                var options = TwoProportions.Options()
                options.difference = reverse ? -difference : difference
                let result = try TwoProportions.test(reverse ? .summary(b,a) : .summary(a,b), options: options)
                XCTAssertEqual(try XCTUnwrap(result.p) < 0.05, difference >= limit)
                XCTAssertNil(result.fisherP)
                options.pooled = true
                XCTAssertThrowsError(try TwoProportions.test(.summary(a,b), options: options))
            }
        }
    }

    func testNormalTailsRoundOnceAtTheSmallestDouble() throws {
        for (x,n,y,m) in [(1,1,1,39), (1,39,1,1), (0,1,38,39), (38,39,0,1)] {
            let a = TwoProportions.Sample(label: "A", trials: n, events: x)
            let b = TwoProportions.Sample(label: "B", trials: m, events: y)
            let result = try TwoProportions.test(.summary(a,b))
            // Z² = 1482. The two tails together are 0.64599277 units of 2⁻¹⁰⁷⁴.
            XCTAssertEqual(result.p, Double.leastNonzeroMagnitude)
            XCTAssertEqual(result.fisherP, 0.05)
        }
        let unit = Double.leastNonzeroMagnitude
        for (n,two,one) in [(1479,3,1), (1480,2,1), (1481,1,1), (1482,1,0), (1483,0,0)] {
            for sign in [1,-1] {
                let sample = TwoProportions.Sample(label: "S", trials: n, events: sign == 1 ? n : 0)
                var options = OneProportion.Options()
                options.method = .wilson
                options.hypothesis = 0.5
                XCTAssertEqual(try OneProportion.estimate(sample, options: options, cancellation: {}).p, Double(two)*unit)
                options.alternative = sign == 1 ? .greater : .less
                XCTAssertEqual(try OneProportion.estimate(sample, options: options, cancellation: {}).p, Double(one)*unit)
                options.alternative = sign == 1 ? .less : .greater
                XCTAssertEqual(try OneProportion.estimate(sample, options: options, cancellation: {}).p, 1)
            }
        }
    }

    func testPTWOSavesLeastSubnormalAndKeepsExactFisherTie() throws {
        let sheet = Worksheet(id: 1, name: "W", rowCount: 0, columns: [])
        let command = "PTWO 1 1 39 1;\nSPVALUE C1;\nSFISHER C2."
        let output = try SessionCommands.execute(command, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(output.issue)
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        let native = try SigmaProject.decode(project.encode())
        XCTAssertEqual(native, project)
        let mpx = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(native), isProject: true)
        for book in [output.workbook, native.workbook, mpx] {
            let columns = try XCTUnwrap(book.sheets.first).columns
            XCTAssertEqual(columns.compactMap { $0.values.first?.number }, [Double.leastNonzeroMagnitude, 0.05])
        }
    }

    func testPublishedSummaryAndMPXTransfer() throws {
        let sheet = Worksheet(id: 1, name: "Summer jobs", rowCount: 0, columns: [])
        let workbook = Workbook(name: "Summer jobs", sheets: [sheet])
        let command = "PTWO 802 725 712 573;\nSPVALUE C1;\nSFISHER C2;\nSCONF C3 C4."
        let output = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first)
        let columns = output.worksheet.columns
        XCTAssertEqual(columns.compactMap { $0.values.first?.number }.count, 4)
        XCTAssertEqual(try XCTUnwrap(columns[0].values.first?.number), 4.47849304215e-8, accuracy: 1e-18)
        XCTAssertEqual(try XCTUnwrap(columns[1].values.first?.number), 4.02942159947e-8, accuracy: 1e-18)
        XCTAssertEqual(try XCTUnwrap(columns[2].values.first?.number), 0.063670566882, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(columns[3].values.first?.number), 0.134758921195, accuracy: 1e-12)
        XCTAssertEqual(report.minitabTables?.count, 3)
        var project = SigmaProject(workbook: output.workbook, runs: output.reports)
        project.sessionHistory = output.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, report.minitabTables)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let saved = try WorkbookReading.openProject(file)
        XCTAssertEqual(saved.runs.first?.title, report.title)
        XCTAssertEqual(saved.runs.first?.minitabTables, report.minitabTables)
        XCTAssertEqual(saved.runs.first?.inputs, report.inputs)
        XCTAssertEqual(saved.runs.first?.parameters, report.parameters)
        XCTAssertTrue(project.isOutdated(report))
        XCTAssertTrue(saved.isOutdated(try XCTUnwrap(saved.runs.first)))
        try MinitabProjectWriting.encode(saved).write(to: file)
        let twice = try WorkbookReading.openProject(file)
        XCTAssertEqual(twice.runs.first?.title, report.title)
        XCTAssertEqual(twice.runs.first?.parameters, report.parameters)
        XCTAssertTrue(twice.isOutdated(try XCTUnwrap(twice.runs.first)))
        XCTAssertEqual(saved.workbook.minitabHistory, output.history.map(\.text))
    }

    func testPTWOOnOriginalStackedAndUnstackedLegacySheets() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LEGACY_SAMPLES"] else {
            throw XCTSkip("MINITAB_LEGACY_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("2 PROPORTION TEST.MPJ")
        let input = try WorkbookReading.read(source)
        for (index, command) in ["PTWO C1 C2.", "PTWO C1 C2;\nSTACKED."].enumerated() {
            let run = try SessionCommands.execute(command, workbook: input, sheetID: input.sheets[index].id)
            XCTAssertNil(run.issue)
            let tables = try XCTUnwrap(run.reports.first?.minitabTables)
            XCTAssertEqual(tables[0].rows, [
                [.text("Area A"), .text("Satisfied"), .number(72), .number(80), .number(0.9)],
                [.text("Area B"), .text("Satisfied"), .number(79), .number(100), .number(0.79)]
            ])
            XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][2].number), 0.037090217635866, accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][2].number), 0.065241266770117, accuracy: 1e-14)
        }
    }

    func testExactFisherAtAlphaAndAssistantConclusion() throws {
        let sheet = Worksheet(id: 1, name: "Counts", rowCount: 0, columns: [])
        let workbook = Workbook(name: "Counts", sheets: [sheet])
        // For these tables the exact selected mass is 1/20 of the total.
        for counts in ["1 0 19 19", "19 19 1 0", "2 2 14 2", "2 2 23 4"] {
            let result = try SessionCommands.execute("PTWO \(counts);\nSFISHER C1.\nXPTWO \(counts).",
                                                     workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.count, 2)
            XCTAssertEqual(result.worksheet.columns.first?.values.first?.number, 0.05, counts)
            let summary = try XCTUnwrap(result.reports.last?.minitabTables?.first?.rows.first)
            XCTAssertEqual(summary[1].number, 0.05, counts)
            XCTAssertEqual(summary[2].text, "Нулевая гипотеза отклонена", counts)
        }
    }

    func testProportionLimitsStayInRangeInReportsAndStoredColumns() throws {
        let sheet = Worksheet(id: 1, name: "Bounds", rowCount: 0, columns: [])
        let workbook = Workbook(name: "Bounds", sheets: [sheet])
        // Minitab 22.6, SCONF: both orderings of the two samples and complementary event counts.
        for (command, boundary, index) in [
            ("PTWO 2 2 14 2", 1.0, 1), ("PTWO 14 2 2 2", -1.0, 0),
            ("PONE 10 1;\nUSEZ", 0.0, 0), ("PONE 10 9;\nUSEZ", 1.0, 1)
        ] {
            for sided in [false, true] {
                let tail = sided ? ";\nALTERNATIVE \(index == 0 ? 1 : -1)" : ""
                let save = sided && command.hasPrefix("PONE") ? "C1" : "C1 C2"
                let result = try SessionCommands.execute("\(command)\(tail);\nSCONF \(save).",
                                                         workbook: workbook, sheetID: sheet.id)
                XCTAssertNil(result.issue)
                let stored = result.worksheet.columns.compactMap { $0.values.first?.number }
                XCTAssertEqual(stored.count, sided ? 1 : 2)
                XCTAssertEqual(sided || index == 0 ? stored.first : stored.last, boundary, command)
                let tables = try XCTUnwrap(result.reports.first?.minitabTables)
                XCTAssertTrue(result.reports[0].parameters.contains(TwoProportions.Sample.approximationNote))
                let table = try XCTUnwrap(tables.first { $0.headers.last == "Верхняя граница" }?.rows.first)
                XCTAssertEqual(table.suffix(2).compactMap(\.number), stored, command)
            }
        }
    }

    func testOneSidedLimitsAtLowConfidenceStayInRange() throws {
        for tail in [Alternative.greater, .less] {
            var one = OneProportion.Options()
            one.method = .wald
            one.confidence = 0.01
            one.alternative = tail
            let half = TwoProportions.Sample(label: "A", trials: 2, events: 1)
            let all = TwoProportions.Sample(label: "B", trials: 2, events: 2)
            let single = try OneProportion.estimate(half, options: one, cancellation: {})
            var two = TwoProportions.Options()
            two.confidence = one.confidence
            two.alternative = tail
            let pair = try TwoProportions.test(tail == .greater ? .summary(all, half) : .summary(half, all), options: two)
            if tail == .greater {
                XCTAssertEqual(single.lower, 1)
                XCTAssertEqual(pair.lower, 1)
            } else {
                XCTAssertEqual(single.upper, 0)
                XCTAssertEqual(pair.upper, -1)
            }
        }
    }

    func testExactTailTiesAndOneSidedOptions() throws {
        let sample = TwoProportions.Input.summary(.init(label: "A", trials: 5, events: 2),
                                                   .init(label: "B", trials: 5, events: 3))
        let twoSided = try TwoProportions.test(sample)
        XCTAssertEqual(try XCTUnwrap(twoSided.fisherP), 0.6031746031746032, accuracy: 1e-14)
        var options = TwoProportions.Options()
        options.alternative = .less
        options.confidence = 0.9
        let oneSided = try TwoProportions.test(sample, options: options)
        XCTAssertEqual(try XCTUnwrap(oneSided.fisherP), 0.5, accuracy: 1e-14)
        XCTAssertNil(oneSided.lower)
        XCTAssertNotNil(oneSided.upper)
        options.pooled = true
        let pooled = try TwoProportions.test(sample, options: options)
        XCTAssertNotEqual(pooled.z, oneSided.z)
        XCTAssertEqual(pooled.upper, oneSided.upper)
        XCTAssertEqual(pooled.fisherP, oneSided.fisherP)
        options.difference = 0.1
        XCTAssertThrowsError(try TwoProportions.test(sample, options: options))
        options.pooled = false
        XCTAssertNil(try TwoProportions.test(sample, options: options).fisherP)
    }
}
