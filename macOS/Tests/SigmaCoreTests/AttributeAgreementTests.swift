import XCTest
@testable import SigmaCore

final class AttributeAgreementTests: XCTestCase {
    func testTextilePrintQualityCommand() throws {
        let samples = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_AGREEMENT_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/attribute-agreement"
        let url = URL(fileURLWithPath: samples).appendingPathComponent("TextilePrintQuality.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide TextilePrintQuality.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let command = """
            ATGAGE;
              SAMPLES C3;
              APPRAISERS C1;
              RESPONSE C2;
              ATTRIBUTE C5;
              ORDINAL;
              GAPPRAISER;
              GATTRIBUTE;
              ONEDOC;
              BRIEF 2.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        let report = try XCTUnwrap(result.reports.first?.attributeAgreement)
        XCTAssertEqual(report.appraisers.map(\.id), ["Amanda", "Britt", "Eric", "Mike"].map(Cell.text))
        XCTAssertEqual(report.appraisers.compactMap { $0.within?.agreement.matched }, [50, 48, 43, 45])
        XCTAssertEqual(report.appraisers.compactMap { $0.againstStandard?.agreement.matched }, [47, 46, 41, 45])
        let within = try XCTUnwrap(report.appraisers.first?.within)
        XCTAssertEqual(within.agreement.lower, 0.9418449208830277, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(within.fleiss.last?.standardError), 0.071052, accuracy: 0.000001)
        let between = try XCTUnwrap(report.between)
        XCTAssertEqual(between.agreement.matched, 37)
        XCTAssertEqual(between.agreement.lower, 0.5965523212719344, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(between.fleiss.last?.estimate), 0.8817047952126289, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(between.fleiss.first?.estimate), 0.954392, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(between.fleiss.last?.standardError), 0.0134362, accuracy: 0.0000001)
        XCTAssertEqual(try XCTUnwrap(between.rank?.estimate), 0.9766807012483776, accuracy: 1e-12)
        let against = try XCTUnwrap(report.allAgainstStandard)
        XCTAssertEqual(against.agreement.matched, 37)
        XCTAssertEqual(try XCTUnwrap(against.fleiss.last?.estimate), 0.912082111676494, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(against.fleiss.last?.standardError), 0.0251705, accuracy: 0.0000001)
        XCTAssertEqual(try XCTUnwrap(against.rank?.estimate), 0.9655629385725133, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(against.rank?.statistic), 27.9817, accuracy: 0.0001)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        let savedReport = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(savedReport.attributeAgreement, report)
        XCTAssertEqual(savedReport.minitabTables?.first?.rows.first?[1], .number(50))
        XCTAssertEqual(savedReport.minitabGraphs?.count, 2)
        let intervals = try XCTUnwrap(savedReport.minitabGraphs?.first?.individualValuePlots?.first?.panels.first?.groups)
        XCTAssertEqual(intervals.map(\.label), report.appraisers.map { $0.id.text })
        XCTAssertEqual(try XCTUnwrap(intervals.first?.confidenceInterval?.lower), 94.18449208830277, accuracy: 1e-10)

        let graphOnly = try SessionCommands.execute(command.replacingOccurrences(of: "BRIEF 2.", with: "BRIEF 0."),
                                                     workbook: workbook, sheetID: workbook.sheets[0].id)
        let graphOnlyProject = SigmaProject(workbook: graphOnly.workbook, runs: graphOnly.reports)
        try MinitabProjectWriting.encode(graphOnlyProject).write(to: path)
        let graphOnlyReopened = try WorkbookReading.openProject(path)
        XCTAssertEqual(graphOnlyReopened.runs.first?.attributeAgreement, graphOnly.reports.first?.attributeAgreement)
        XCTAssertNil(graphOnlyReopened.runs.first?.minitabTables)
        XCTAssertEqual(graphOnlyReopened.runs.first?.minitabGraphs?.count, 2)
    }

    func testWideOneTrialAndDisagreements() throws {
        let responses = [
            Column(id: "C1", name: "A", kind: .numeric, values: [1, 0, 1, 0, 1, 0].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .numeric, values: [1, 1, 0, 0, 1, 0].map(Cell.number)),
            Column(id: "C3", name: "Reference", kind: .numeric, values: [1, 0, 0, 0, 1, 0].map(Cell.number))
        ]
        let worksheet = Worksheet(id: 1, name: "Study", rowCount: 6, columns: responses)
        let workbook = Workbook(name: worksheet.name, sheets: [worksheet])
        let command = """
            ATGAGE;
              UNSTACK 2 1;
              RESPONSE C1-C2;
              ATTRIBUTE C3;
              NAMES "A1" "B1";
              COHEN;
              DISAGREEMENT;
              CONFIDENCE 90.
            """
        let output = try SessionCommands.execute(command, workbook: workbook, sheetID: worksheet.id)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first?.attributeAgreement)
        XCTAssertEqual(report.appraisers.map(\.id), [.text("A1"), .text("B1")])
        XCTAssertTrue(report.appraisers.allSatisfy { $0.within == nil })
        XCTAssertEqual(report.options.confidence, 0.9)
        let between = try XCTUnwrap(report.between)
        XCTAssertEqual(between.agreement.matched, 4)
        XCTAssertEqual(try XCTUnwrap(between.cohen.last?.estimate), 1.0 / 3, accuracy: 1e-12)
        let errors = try XCTUnwrap(report.appraisers.first?.disagreement)
        XCTAssertEqual(errors.secondAsFirst, 1)
        XCTAssertEqual(errors.firstStandard, 4)
        XCTAssertEqual(errors.mixed, 0)
        let brief = try SessionCommands.execute(command.replacingOccurrences(of: "CONFIDENCE 90.", with: "BRIEF 0."),
                                               workbook: workbook, sheetID: worksheet.id)
        XCTAssertNil(brief.issue)
        XCTAssertTrue(brief.reports.isEmpty)
    }

    func testTextLevelOrderAndUnbalancedDesign() throws {
        let categories = ["Low", "Normal", "High"].map(Cell.text)
        var first = Column(id: "C1", name: "A", kind: .text,
                           values: [categories[0], categories[1], categories[2], categories[0], categories[1], categories[2]])
        var second = Column(id: "C2", name: "B", kind: .text,
                            values: [categories[0], categories[2], categories[1], categories[0], categories[2], categories[1]])
        first.levelOrder = categories
        second.levelOrder = categories
        var options = AttributeAgreement.Options()
        options.ordinal = true
        let result = try AttributeAgreement.fit(.wide(responses: [first, second], appraisers: 2, trials: 1, names: nil),
                                                options: options)
        XCTAssertEqual(result.levels, categories)
        XCTAssertEqual(try XCTUnwrap(result.between?.rank?.estimate), 0.75, accuracy: 1e-12)
        second.levelOrder = [.text("High"), .text("Low"), .text("Normal")]
        XCTAssertThrowsError(try AttributeAgreement.fit(.wide(responses: [first, second], appraisers: 2, trials: 1, names: nil),
                                                        options: options))
        let ids = Column(id: "C1", name: "Sample", kind: .numeric, values: [1, 2, 1, 2, 1].map(Cell.number))
        let experts = Column(id: "C2", name: "Expert", kind: .text, values: ["A", "A", "B", "B", "B"].map(Cell.text))
        let ratings = Column(id: "C3", name: "Rating", kind: .numeric, values: [1, 2, 1, 2, 3].map(Cell.number))
        XCTAssertThrowsError(try AttributeAgreement.fit(.stacked(samples: ids, appraisers: experts, response: ratings)))
    }
}
