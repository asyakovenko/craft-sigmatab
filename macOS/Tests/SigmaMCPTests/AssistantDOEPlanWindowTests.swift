import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantDOEPlanWindowTests: XCTestCase {
    private func factor(_ name: String, categorical: Bool = false,
                        low: String = "-1", high: String = "1") -> AssistantDOEPlanWindow.Factor {
        .init(name: name, categorical: categorical, low: low, high: high)
    }

    private func command(_ kind: AssistantDOEPlan.Kind, factors: [AssistantDOEPlanWindow.Factor],
                         response: String = "Отклик", folded: Bool = false,
                         replicates: Int = 2, goal: AssistantDOEPlan.Goal = .none,
                         target: String = "") throws -> String {
        try AssistantDOEPlanWindow.command(kind: kind, count: factors.count, factors: factors,
                                           response: response, folded: folded, replicates: replicates,
                                           goal: goal, target: target)
    }

    func testScreeningCommandQuotesApostrophesNormalizesDecimalsAndFolds() throws {
        let factors = [
            factor("Печь 'A'", low: "-1,5", high: "2,25"),
            factor("Оператор", categorical: true, low: "Ваня '1'", high: "Петя '2'"),
            factor("Фактор 3"), factor("Фактор 4"), factor("Фактор 5"), factor("Фактор 6")
        ]
        let source = try command(.screening, factors: factors, response: "Отклик 'Y'", folded: true, replicates: 1)
        XCTAssertEqual(source,
                       "XPBDES 6;\n  FNames 'Печь ''A''' 'Оператор' 'Фактор 3' 'Фактор 4' 'Фактор 5' 'Фактор 6';\n  Levels -1.5 2.25 'Ваня ''1''' 'Петя ''2''' -1.0 1.0 -1.0 1.0 -1.0 1.0 -1.0 1.0;\n  RName 'Отклик ''Y''';\n  Fold.")
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let result = try SessionCommands.execute(source, workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.rowCount, 24)
        XCTAssertEqual(result.worksheet.columns.last?.name, "Отклик 'Y'")
        let furnace = try XCTUnwrap(result.worksheet.columns.first { $0.name == "Печь 'A'" })
        XCTAssertEqual(Set(furnace.values.compactMap(\.number)), [-1.5, 2.25])
        let operators = try XCTUnwrap(result.worksheet.columns.first { $0.name == "Оператор" })
        XCTAssertEqual(Set(operators.values.map(\.text)), ["Ваня '1'", "Петя '2'"])
    }

    func testModelingCommandRebuildsAfterReplacingInputs() throws {
        let factors = [factor("A", low: "10", high: "20"), factor("B", categorical: true, low: "A", high: "B")]
        XCTAssertEqual(try command(.modeling, factors: factors, response: "Y", replicates: 4,
                                   goal: .target, target: "42,5"),
                       "XFFDES 2;\n  FNames 'A' 'B';\n  Levels 10.0 20.0 'A' 'B';\n  RName 'Y';\n  Reps 4;\n  Goal 2;\n  Target 42.5.")

        let replaced = [factor("Pressure 'P'", low: "1,5", high: "3,5"),
                        factor("B", categorical: true, low: "A", high: "B")]
        XCTAssertEqual(try command(.modeling, factors: replaced, response: "Новый отклик",
                                   replicates: 6, goal: .maximize, target: "не число"),
                       "XFFDES 2;\n  FNames 'Pressure ''P''' 'B';\n  Levels 1.5 3.5 'A' 'B';\n  RName 'Новый отклик';\n  Reps 6;\n  Goal 3.")
    }

    func testInvalidBoundsAndNonNumericLevelsAreRejected() {
        func assertInvalid(_ factors: [AssistantDOEPlanWindow.Factor], _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertThrowsError(try command(.modeling, factors: factors, response: "Y",
                                             replicates: 2), file: file, line: line) { error in
                XCTAssertEqual(error.localizedDescription, message)
            }
        }
        assertInvalid([factor("A", low: "2", high: "2,0"), factor("B")],
                      "Нижний уровень фактора «A» должен быть меньше верхнего.")
        assertInvalid([factor("A", low: "3", high: "2"), factor("B")],
                      "Нижний уровень фактора «A» должен быть меньше верхнего.")
        assertInvalid([factor("A"), factor("B", categorical: true, low: "Да", high: "Да")],
                      "Укажите два различных уровня одного типа для «B».")
        assertInvalid([factor("A"), factor("B", categorical: true, low: " ", high: "Да")],
                      "Заполните поле «B».")
        assertInvalid([factor("A"), factor("B", low: "abc", high: "2")],
                      "Введите число в поле «B».")
    }
}
