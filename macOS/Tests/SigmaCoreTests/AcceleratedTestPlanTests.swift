import XCTest
@testable import SigmaCore

final class AcceleratedTestPlanTests: XCTestCase {
    private let capacitor = """
            ALTTESTPLAN;
              WEIBULL;
              ARRHENIUS;
              SHSCALE 3.5;
              PTILE .5 70;
              TIME 90 90;
              STRESSES 50 125;
              DSTRESS 45;
              TSTRESSES 85 105 125;
              UPTIME 90 90 90;
              ERELIABILITY 360;
            """
    private let search = """
              INCRANGES .05;
              NBESTPLANS 3.
            """

    func testMPXRetainsAllThreeTestPlansAndInfeasibleRows() throws {
        var sheet = Worksheet(id: 1, name: "Планы", rowCount: 1, columns: [
            Column(id: "C1", name: "Stress", kind: .numeric, values: [.number(85)])
        ])
        sheet.dataRevision = UUID()
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let commands = """
            ETESTPLAN;
              NORMAL;
              SCLOCATION 500;
              SHSCALE 100;
              EPTILE 50;
              DUPPER 25;
              NINSPECTIONS 1;
              ESITIMES 500.
            DTESTPLAN 0 1;
              SCLOCATION 1000;
              WEIBULL;
              SHSCALE 1.3;
              SAMPLE 1 3;
              GPOPGRAPH;
              OVMAXFAILURES.
            """ + "\n" + capacitor + "\nSAMPLE 100;\n" + search
        let result = try SessionCommands.execute(commands, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let estimation = try XCTUnwrap(result.reports.first?.estimationTestPlan)
        let demonstration = try XCTUnwrap(result.reports.compactMap(\.demonstrationTestPlan).first)
        let accelerated = try XCTUnwrap(result.reports.last?.acceleratedTestPlan)
        let estimated = try XCTUnwrap(estimation.exportTables.first { $0.headers.contains("Объём выборки") }?.rows.first)
        XCTAssertEqual(estimated[1], .missing)
        XCTAssertEqual(estimated.last, .text(EstimationTestPlan.Unavailable.noInformation.title))
        let limited = try XCTUnwrap(demonstration.exportTables.last?.rows.first { $0.first == .number(1) && $0[1] == .number(1) })
        XCTAssertEqual(limited[2], .missing)
        XCTAssertEqual(limited.last, .text(DemonstrationTestPlan.Unavailable.tooFewUnits.title))
        let levels = accelerated.exportTables.filter { $0.title == "Распределение изделий" }
        XCTAssertEqual(levels.count, 3)
        for table in levels {
            XCTAssertEqual(table.rows.compactMap { $0[5].number }.reduce(0, +), 100, accuracy: 1e-10)
            XCTAssertEqual(table.rows.compactMap { $0[6].number }.reduce(0, +), 100)
        }
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }

        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            XCTAssertTrue(MinitabProjectWriting.graphSummaryWarning(for: project)?.contains("DTESTPLAN") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            XCTAssertEqual(project.runs.compactMap(\.estimationTestPlan), result.reports.compactMap(\.estimationTestPlan))
            XCTAssertEqual(project.runs.compactMap(\.demonstrationTestPlan), result.reports.compactMap(\.demonstrationTestPlan))
            XCTAssertEqual(project.runs.compactMap(\.acceleratedTestPlan), result.reports.compactMap(\.acceleratedTestPlan))
            XCTAssertTrue(project.runs.allSatisfy { $0.minitabTables == nil && project.isOutdated($0) == stale })
        }
    }

    func testPublishedCapacitorPlanAndPrecision() throws {
        let sheet = Worksheet(id: 1, name: "Конденсаторы", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = capacitor + "\nSAMPLE 100;\n" + search + "\n" + capacitor + "\nDLOWER .1;\nNBESTPLANS 3."
        let outcome = try SessionCommands.execute(commands, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let result = try XCTUnwrap(outcome.reports.first?.acceleratedTestPlan)
        XCTAssertEqual(result.intercept, -2.301138855007812, accuracy: 1e-10)
        XCTAssertEqual(result.slope, 0.23151066657796995, accuracy: 1e-10)
        XCTAssertEqual(result.estimate, 0.6662283447784224, accuracy: 1e-10)
        XCTAssertEqual(result.plans.map { $0.levels.compactMap(\.units) }, [[63, 4, 33], [58, 9, 33], [68, 4, 28]])
        let expected = [0.3389392519095568, 0.3399223389025365, 0.34118461566530645]
        for (plan, error) in zip(result.plans, expected) {
            XCTAssertEqual(try XCTUnwrap(plan.standardError), error, accuracy: 1e-8)
        }
        XCTAssertEqual(result.plans.first?.levels.compactMap(\.expectedFailures), [5, 1, 23])
        XCTAssertEqual(outcome.reports.last?.acceleratedTestPlan?.plans.first?.sampleSize, 3743)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testColumnDesignsAndLogPercentileError() throws {
        func column(_ id: String, _ name: String, _ values: [Double]) -> Column {
            Column(id: id, name: name, kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Два плана", rowCount: 2, columns: [
            column("C1", "Нагрузки A", [2, 3]), column("C2", "Нагрузки B", [2, 4]),
            column("C3", "Доли A", [60, 40]), column("C4", "Доли B", [70, 30]),
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let command = """
            ALTTESTPLAN;
              EXPO;
              LINEAR;
              INTERCEPT 7;
              SLOPE -1;
              DSTRESS 1;
              TSTRESSES C1 C2;
              ALLOCATIONS C3 C4;
              EPTILE 50;
            """
        let outcome = try SessionCommands.execute(command + "\nSAMPLE 100.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let result = try XCTUnwrap(report.acceleratedTestPlan)
        XCTAssertEqual(result.estimate, log(2) * exp(6), accuracy: 1e-10)
        XCTAssertEqual(result.inputColumns, ["Нагрузки A", "Нагрузки B", "Доли A", "Доли B"])
        XCTAssertEqual(result.plans.map { $0.levels.compactMap(\.units) }, [[60, 40], [70, 30]])
        XCTAssertEqual(try XCTUnwrap(result.plans.first?.standardError), 0.30276503540974903, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.plans.last?.standardError), 0.20118695404073894, accuracy: 1e-10)

        let precision = try SessionCommands.execute(command + "\nDUPPER 10;\nTWOSIDED.",
                                                    workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(precision.issue)
        XCTAssertEqual(precision.reports.first?.acceleratedTestPlan?.plans.compactMap(\.sampleSize), [28524, 12595])
    }

    func testKnownShapeAndDifferentInspectionCounts() throws {
        let sheet = Worksheet(id: 1, name: "Инспекции", rowCount: 0, columns: [])
        let outcome = try SessionCommands.execute("""
            ALTTESTPLAN;
              WEIBULL;
              POWER;
              SETS 2;
              PTILE 50;
              TIME 100;
              STRESS 2;
              SLOPE -1;
              DSTRESS 1;
              TSTRESSES 2 4;
              ALLOCATIONS 70 30;
              NINSPECTIONS 2 4;
              ESILTIMES 20 10 100 100;
              EPTILE 50;
              SAMPLE 120.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let result = try XCTUnwrap(outcome.reports.first?.acceleratedTestPlan)
        XCTAssertEqual(result.estimate, 200, accuracy: 1e-10)
        XCTAssertEqual(result.plans.first?.levels.map { $0.inspections.count }, [2, 4])
        XCTAssertEqual(result.plans.first?.levels.compactMap(\.units), [84, 36])
        XCTAssertNotNil(result.plans.first?.standardError)
        XCTAssertEqual(try XCTUnwrap(result.plans.first?.levels.last?.failureProbability), 0.9375, accuracy: 1e-10)
    }
}
