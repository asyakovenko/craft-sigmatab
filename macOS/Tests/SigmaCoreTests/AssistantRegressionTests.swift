import Foundation
import XCTest
@testable import SigmaCore

final class AssistantRegressionTests: XCTestCase {
    func testRequestedLineSurvivesOverflowInOptionalQuadraticComparison() throws {
        let y = Column(id: "C1", name: "Y", kind: .numeric, values: [2.0, 3, 6, 8, 9, 3].map(Cell.number))
        let x = Column(id: "C2", name: "X", kind: .numeric,
                       values: [0.0, 1e-170, 2e-170, 3e-170, 4e-170, 5e-170].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Small scale", rowCount: 6, columns: [y, x])
        func run(_ choice: AssistantRegression.Choice) throws -> AnalysisRun {
            try AssistantRegression.simple(response: y, predictor: x, choice: choice, alpha: 0.05,
                                           timeOrder: false, sheet: sheet, lines: [], cancellation: {})
        }
        let result = try run(.linear)
        let line = try XCTUnwrap(result.fittedLine)
        XCTAssertEqual(line.options.degree, .linear)
        XCTAssertEqual(line.observed.count, 6)
        XCTAssertEqual(line.coefficients[1] * 1e-170, 5.0 / 7, accuracy: 1e-12)
        let table = try XCTUnwrap(result.minitabTables?.first { $0.title == "Выбор модели" })
        XCTAssertEqual(table.rows.count, 1)
        XCTAssertEqual(table.rows.first?[3], .missing)
        XCTAssertEqual(table.rows.first?[4], .text("Да"))
        XCTAssertTrue(result.minitabTables?.last?.rows.last?.last?.text.contains("Квадратичная модель не оценена") == true)
        XCTAssertThrowsError(try run(.quadratic))
        XCTAssertThrowsError(try run(.automatic))
    }

    func testAssistantRegressionSelectsModelAndPreservesReport() throws {
        let x = (1...24).map { Double($0) - 12 }
        let z = x.indices.map { Double($0 % 3) - 1 }
        let noise = x.indices.map { Double(($0 * 17) % 7 - 3) / 10 }
        let y: [Double] = zip(x, noise).map { value, error in
            let squared = value * value
            return (5 + 2 * value) + (0.3 * squared + error)
        }
        let multi: [Double] = x.indices.map { index in
            let slope = 2 * x[index]
            let secondEffect = 3 * z[index]
            return 5 + slope + secondEffect + noise[index]
        }
        let columns = [y, x, z, multi].enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: ["Y", "X", "Z", "Multiple"][index], kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Regression", rowCount: x.count, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            XRegression;
              Response C1;
              Continuous C2;
              Alpha 0.05;
              TimeOrder.
            XRegression;
              Response C4;
              Continuous C2;
              Linear.
            XMRegression;
              Response C4;
              Continuous C2 C3;
              Order 1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.count, 3)
        let simple = try XCTUnwrap(result.reports.first?.fittedLine)
        XCTAssertEqual(simple.options.degree, .quadratic)
        XCTAssertEqual(simple.coefficients[2], 0.3, accuracy: 1e-10)
        XCTAssertTrue(simple.options.diagnostics.contains(.order))
        XCTAssertEqual(result.reports.dropFirst().first?.fittedLine?.options.degree, .linear)
        let multiple = try XCTUnwrap(result.reports.last?.regression)
        let effects = Dictionary(uniqueKeysWithValues: multiple.coefficients.map { ($0.term, $0.estimate) })
        XCTAssertEqual(try XCTUnwrap(effects["X"]), 2.00185185185185, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(effects["Z"]), 3.03564814814815, accuracy: 1e-10)
        XCTAssertEqual(multiple.selection?.settings.alphaEnter, 0.10)
        XCTAssertTrue(result.reports.allSatisfy { $0.minitabTables?.contains { $0.title == "Карта проверки" } == true })
        let project = SigmaProject(workbook: workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).MPX")
        try writeHistoricalReport(project, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.compactMap(\.fittedLine).first { $0.options.degree == .quadratic }, simple)
        let records = try roundTripLinearRecords(project.runs, in: sheet)
        let model = try XCTUnwrap(records.compactMap(\.storedLinearRegression).first { $0.response == "Multiple" })
        let predicted = try model.predict([.number(3), .number(1)])
        let expected = try multiple.model.predict([.number(3), .number(1)])
        XCTAssertEqual(predicted.value, expected.value, accuracy: 1e-9)
        let tableReport = try XCTUnwrap(restored.runs.first { $0.title == AssistantRegression.multipleTitle })
        XCTAssertTrue(tableReport.minitabTables?.contains { $0.title == "Карта проверки" } == true)
    }

    func testQuadraticAssistantPreservesVariationAndPredictsInWorksheetUnits() throws {
        for shift in [1e9, -1e16] {
            var a: [Cell] = [], b: [Cell] = [], y: [Cell] = []
            for i in 0..<48 {
                let x = Double(2 * ((3 * i * i + 11 * i) % 17 - 8))
                let z = Double(2 * ((5 * i * i + 7 * i) % 19 - 9))
                let noise = Double((i * i + 9 * i) % 13 - 6) * 0.05
                y.append(.number(x + 0.4 * z + noise + x * x / 8 - x * z / 32))
                a.append(.number(shift + x))
                b.append(.number(shift + z))
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: y.count, columns: [
                Column(id: "C1", name: "Response", kind: .numeric, values: y),
                Column(id: "C2", name: "X", kind: .numeric, values: a),
                Column(id: "C3", name: "Z", kind: .numeric, values: b)
            ])
            let book = Workbook(name: "Study", sheets: [sheet])
            let result = try SessionCommands.execute("XMREGRESSION;\nRESPONSE C1;\nCONTINUOUS C2 C3;\nORDER 2.",
                                                     workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, book)
            let run = try XCTUnwrap(result.reports.first)
            let fit = try XCTUnwrap(run.regression)
            // Least squares on the unshifted columns 1, x, z, x², xz.
            XCTAssertEqual(fit.rSquared, 0.9996005689024829, accuracy: 1e-12)
            XCTAssertEqual(fit.model.predictors.map(\.name), ["X", "Z"])
            let equation = try XCTUnwrap(run.minitabTables?.first { $0.title == "Уравнение регрессии" }?.rows.first?.first?.text)
            XCTAssertTrue(equation.contains(shift > 0 ? "(X − " : "(X + "))
            let project = SigmaProject(workbook: book, runs: [run])
            let restored = try SigmaProject.decode(project.encode())
            let model = try XCTUnwrap(restored.runs.first?.regression?.model)
            let point = try model.predict([.number(shift + 2), .number(shift - 4)])
            XCTAssertEqual(point.value, 1.2220172336726576, accuracy: 1e-10)
            XCTAssertThrowsError(try MinitabWorksheetWriting.encode(sheet, runs: [run])) {
                XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
            }
            XCTAssertThrowsError(try MinitabProjectWriting.encode(project)) {
                XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
            }
        }
    }

    func testAssistantRegressionPreservesHierarchyAndCompleteRows() throws {
        let x: [Double] = (0..<30).map { Double($0) - 14 }
        let y: [Cell] = x.enumerated().map { index, value in
            let sign = index.isMultiple(of: 2) ? 1.0 : -1.0
            let change = sign * (2 + 2 * value)
            let noise = Double((index * 11 % 7) - 3) / 10
            return .number(4 + 0.25 * value * value + change + noise)
        }
        let category: [Cell] = x.indices.map { $0 == 11 ? .missing : .text($0.isMultiple(of: 2) ? "A" : "B") }
        let sheet = Worksheet(id: 1, name: "Regression", rowCount: x.count, columns: [
            .init(id: "C1", name: "Y", kind: .numeric, values: y),
            .init(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number)),
            .init(id: "C3", name: "Factor", kind: .text, values: category),
        ])
        let result = try SessionCommands.execute("""
            XMRegression;
              Response C1;
              Continuous C2;
              Categorical C3;
              Order 2;
              TimeOrder.
            """, workbook: .init(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let fit = try XCTUnwrap(run.regression)
        XCTAssertEqual(fit.observations.count, 29)
        XCTAssertFalse(fit.observations.contains { $0.row == 12 })
        let terms = Set(try XCTUnwrap(fit.model.explicitTerms).map { $0.predictorIDs.sorted() })
        XCTAssertEqual(terms, Set([["C2"], ["C3"], ["C2","C2"], ["C2","C3"]]))
        XCTAssertEqual(run.minitabTables?.last?.title, "Остатки по порядку")
    }
}
