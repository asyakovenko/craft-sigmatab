import Foundation
import XCTest
@testable import SigmaCore

final class AssistantDOEAnalysisTests: XCTestCase {
    func testImplicitResponseRequiresOnePopulatedNonDesignColumn() throws {
        let empty = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute("""
            XFFDes 2;
              FNames "A" "B";
              Levels -1 1 -1 1;
              RName "Y";
              Reps 2;
              NoRandomize.
            """, workbook: .init(name: "DOE", sheets: [empty]), sheetID: 1)
        XCTAssertNil(created.issue)
        XCTAssertNil(AssistantDOEAnalysis.defaultResponse(in: AssistantDOEAnalysis.responses(in: created.worksheet)))
        var sheet = try observations(in: created.worksheet, start: 0)
        sheet.columns.append(Column(id: "C8", name: "Other", kind: .numeric,
                                    values: Array(repeating: .missing, count: sheet.rowCount)))
        func analyze(_ command: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(command, workbook: .init(name: "DOE", sheets: [sheet]), sheetID: 1)
        }
        let implicit = try analyze("XFFact.")
        XCTAssertNil(implicit.issue)
        XCTAssertEqual(implicit.reports.first?.minitabSourceColumns?.first, "C7")
        sheet.columns[7].values = sheet.columns[6].values
        let ambiguous = try analyze("XFFact.")
        XCTAssertTrue(ambiguous.issue?.contains("RESPONSE") == true)
        XCTAssertTrue(ambiguous.reports.isEmpty)
        XCTAssertEqual(ambiguous.worksheet, sheet)
        for id in ["C7", "C8"] {
            let explicit = try analyze("XFFact;\nResponse " + id + ".")
            XCTAssertNil(explicit.issue)
            XCTAssertEqual(explicit.reports.first?.minitabSourceColumns?.first, id)
        }
    }

    func testAssistantDOETransitionsFromCurvatureToQuadraticModel() throws {
        let empty = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute("""
            XFFDes 2;
              FNames "A" "B";
              Levels -1 1 -1 1;
              Rname "Y";
              Goal 3;
              Reps 2;
              NoRandomize.
            """, workbook: .init(name: "DOE", sheets: [empty]), sheetID: 1)
        XCTAssertNil(created.issue)
        let observed = try observations(in: created.worksheet, start: 0)
        let linear = try SessionCommands.execute("XFFact.", workbook: .init(name: "DOE", sheets: [observed]), sheetID: 1)
        XCTAssertNil(linear.issue)
        let report = try XCTUnwrap(linear.reports.first)
        let curvature = try XCTUnwrap(report.regression?.anova.first { $0.source == "Кривизна" }?.p)
        XCTAssertLessThan(curvature, 0.001)
        let augmented = try SessionCommands.execute("XMFDes.", workbook: linear.workbook, sheetID: 1)
        XCTAssertNil(augmented.issue)
        XCTAssertEqual(augmented.worksheet.rowCount, 18)
        XCTAssertEqual(augmented.worksheet.responseSurfacePlan?.alpha, 1)
        let response = try XCTUnwrap(augmented.worksheet.columns.last)
        XCTAssertEqual(Array(response.values.prefix(observed.rowCount)), observed.columns.last?.values)
        XCTAssertTrue(response.values.dropFirst(observed.rowCount).allSatisfy { $0 == .missing })

        let filled = try observations(in: augmented.worksheet, start: observed.rowCount)
        let result = try SessionCommands.execute("XRSREG.", workbook: .init(name: "DOE", sheets: [filled]), sheetID: 1)
        XCTAssertNil(result.issue)
        let quadratic = try XCTUnwrap(result.reports.first)
        let fit = try XCTUnwrap(quadratic.regression)
        let terms = try XCTUnwrap(fit.model.explicitTerms).map(\.predictorIDs)
        XCTAssertTrue(terms.contains(["C5", "C5"]))
        XCTAssertTrue(terms.contains(["C6", "C6"]))
        XCTAssertEqual(fit.model.predictors.last?.id, "C6")
        XCTAssertNotNil(quadratic.responseOptimization)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.sheets.first?.responseSurfacePlan?.alpha, 1)
        XCTAssertTrue(reopened.runs.contains { $0.responseOptimization != nil })
    }

    func testAxialBlockContainsBothLevelsOfTheCategoricalFactor() throws {
        let empty = Worksheet(id: 1, name: "Mixed plan", rowCount: 0, columns: [])
        let outcome = try SessionCommands.execute("""
            XFFDes 2;
              FNames "Temperature" "Tool";
              Levels 20 60 "A" "B";
              Rname "Y";
              Reps 2;
              NoRandomize.
            XMFDes.
            """, workbook: .init(name: empty.name, sheets: [empty]), sheetID: 1)
        XCTAssertNil(outcome.issue)
        let sheet = outcome.worksheet
        XCTAssertEqual(sheet.rowCount, 20)
        XCTAssertEqual(sheet.responseSurfacePlan?.categorical, ["C6"])
        let axial = sheet.columns[2].values.indices.filter { sheet.columns[2].values[$0] == .number(-1) }
        XCTAssertEqual(axial.count, 4)
        XCTAssertEqual(Set(axial.map { sheet.columns[3].values[$0] }), [.number(2)])
        for level in [Cell.text("A"), .text("B")] {
            let matching = axial.filter { sheet.columns[5].values[$0] == level }
            XCTAssertEqual(Set(matching.map { sheet.columns[4].values[$0] }), [.number(20), .number(60)])
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: outcome.workbook, runs: outcome.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let saved = try XCTUnwrap(reopened.workbook.sheets.first)
        XCTAssertEqual(saved.responseSurfacePlan, sheet.responseSurfacePlan)
        XCTAssertEqual(saved.columns.map(\.values), sheet.columns.map(\.values))
    }

    private func observations(in source: Worksheet, start: Int) throws -> Worksheet {
        var sheet = source
        for row in start..<sheet.rowCount {
            let a = try XCTUnwrap(sheet.columns[4].values[row].number)
            let b = try XCTUnwrap(sheet.columns[5].values[row].number)
            let linear = 10 + 2 * a - b
            let curvature = 3 * a * a + 2 * b * b
            let noise = Double((row * 11 % 7) - 3) / 100
            sheet.columns[6].values[row] = .number(linear + curvature + noise)
        }
        return sheet
    }
}
