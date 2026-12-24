import XCTest
@testable import SigmaCore

final class AssistantDOEExtraTests: XCTestCase {
    private func screeningCommand(_ count: Int, levels: [String], extra: String? = nil) -> String {
        let names = (1...count).map { "\"F\($0)\"" }.joined(separator: " ")
        let body = "XPBDes \(count);\n  FNames \(names);\n  Levels \(levels.joined(separator: " "));\n  RName \"Y\""
        return extra.map { body + ";\n  \($0)." } ?? (body + ".")
    }

    private func numericLevels(_ count: Int) -> [String] {
        Array(repeating: ["-1", "1"], count: count).flatMap { $0 }
    }

    private func orthogonalResidual(_ values: [Double], to columns: [[Double]]) -> [Double] {
        var residual = values
        for column in columns {
            let norm = zip(column, column).reduce(0.0) { $0 + $1.0 * $1.1 }
            guard norm > 0 else { continue }
            let dot = zip(residual, column).reduce(0.0) { $0 + $1.0 * $1.1 }
            for index in residual.indices {
                residual[index] -= dot / norm * column[index]
            }
        }
        return residual
    }

    func testScreeningPlanUpperBoundAndMixedFoldPairing() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let workbook = Workbook(name: "DOE", sheets: [blank])
        let fifteen = try SessionCommands.execute(screeningCommand(15, levels: numericLevels(15), extra: "NoRandomize"),
                                                  workbook: workbook, sheetID: 1)
        XCTAssertNil(fifteen.issue)
        XCTAssertEqual(fifteen.worksheet.rowCount, 20)
        XCTAssertEqual(fifteen.worksheet.factorialLayout?.plackettBurmanRuns, 20)
        XCTAssertEqual(fifteen.worksheet.factorialLayout?.factors.count, 15)
        XCTAssertEqual(fifteen.worksheet.columns[2].values, Array(repeating: .number(1), count: 20))
        XCTAssertEqual(fifteen.worksheet.columns[3].values, Array(repeating: .number(1), count: 20))
        XCTAssertEqual(fifteen.worksheet.columns[19].name, "Y")
        XCTAssertTrue(fifteen.worksheet.columns[19].values.allSatisfy { $0 == .missing })
        let report = try XCTUnwrap(fifteen.reports.first)
        XCTAssertEqual(report.title, "Помощник · Отсеивающий план")
        let parameters = try XCTUnwrap(report.minitabTables?.first { $0.title == "Параметры эксперимента" })
        XCTAssertTrue(parameters.rows.contains { $0.count == 3 && $0[0] == .text("Всего опытов") && $0[2] == .number(20) })
        XCTAssertTrue(parameters.rows.contains { $0.count == 3 && $0[0] == .text("Центральные точки") && $0[2] == .number(0) })

        let mixed = try SessionCommands.execute(screeningCommand(
            6, levels: ["10", "20", "\"Low\"", "\"High\"", "30", "35", "40", "45", "50", "55", "60", "65"],
            extra: "NoRandomize;\n  Fold"), workbook: workbook, sheetID: 1)
        XCTAssertNil(mixed.issue)
        XCTAssertEqual(mixed.worksheet.rowCount, 24)
        let pairs: [[Cell]] = [
            [.number(10), .number(20)], [.text("Low"), .text("High")],
            [.number(30), .number(35)], [.number(40), .number(45)],
            [.number(50), .number(55)], [.number(60), .number(65)]
        ]
        for offset in pairs.indices {
            let column = mixed.worksheet.columns[4 + offset]
            XCTAssertEqual(Set(column.values), Set(pairs[offset]))
            for row in 0..<12 {
                let expected = column.values[row] == pairs[offset][0] ? pairs[offset][1] : pairs[offset][0]
                XCTAssertEqual(column.values[row + 12], expected, "row \(row) factor \(offset)")
            }
        }
        let rows = Set((0..<24).map { row in (0..<6).map { mixed.worksheet.columns[4 + $0].values[row] } })
        XCTAssertEqual(rows.count, 24)
        XCTAssertEqual(Set(mixed.worksheet.columns[3].values), [.number(1)])
        XCTAssertEqual(mixed.worksheet.columns[2].values, Array(repeating: .number(1), count: 24))
    }

    func testAssistantPlanRejectsInvalidGoalRepsFoldAndScreeningClauses() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let workbook = Workbook(name: "DOE", sheets: [blank])
        let commands = [
            "XFFDes 2;\n  FNames \"A\" \"B\";\n  Levels 1 2 3 4;\n  RName \"Y\";\n  Reps 2;\n  Goal 2.",
            "XFFDes 2;\n  FNames \"A\" \"B\";\n  Levels 1 2 3 4;\n  RName \"Y\";\n  Reps 2;\n  Goal 3;\n  Target 42.",
            "XFFDes 2;\n  FNames \"A\" \"B\";\n  Levels 1 2 3 4;\n  RName \"Y\";\n  Reps 3.",
            screeningCommand(10, levels: numericLevels(10), extra: "Fold"),
            screeningCommand(6, levels: numericLevels(6), extra: "Goal 2")
        ]
        for command in commands {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 1)
            XCTAssertNotNil(result.issue, command)
            XCTAssertTrue(result.reports.isEmpty, command)
            XCTAssertEqual(result.worksheet, blank, command)
        }
    }

    func testScreeningModelUsesBackwardSelectionAndReportsNextPlanFactors() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute(screeningCommand(6, levels: numericLevels(6), extra: "NoRandomize"),
                                                  workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(created.issue)
        XCTAssertEqual(AssistantDOEAnalysis.actions(in: created.worksheet), [.screening])
        var sheet = created.worksheet
        let factors = try (0..<6).map { offset in
            try (0..<12).map { row in try XCTUnwrap(sheet.columns[4 + offset].values[row].number) }
        }
        let rawNoise = (0..<12).map { Double((($0 * 7) % 5) - 2) }
        let noise = orthogonalResidual(rawNoise, to: [Array(repeating: 1.0, count: 12)] + factors)
        let scale = noise.map { abs($0) }.max() ?? 1
        for row in 0..<12 {
            sheet.columns[10].values[row] = .number(100 + 20 * factors[0][row] + 0.02 * noise[row] / scale)
        }
        let result = try SessionCommands.execute("XPBFACT.", workbook: Workbook(name: "DOE", sheets: [sheet]),
                                                 sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.title, "Помощник · Отсеивающая модель")
        XCTAssertNotNil(report.minitabTables?.first { $0.title == "Обратный отбор" })
        XCTAssertNotNil(report.storedFactorialRegression)
        let fit = try XCTUnwrap(report.regression)
        XCTAssertEqual(try XCTUnwrap(fit.model.explicitTerms).map(\.predictorIDs), [["C5"]])
        let next = try XCTUnwrap(report.minitabTables?.first { $0.title == "Факторы для следующего плана" })
        XCTAssertEqual(next.headers, ["Фактор", "Сохранён в модели"])
        XCTAssertEqual(next.rows.count, 6)
        XCTAssertEqual(try XCTUnwrap(next.rows.first), [.text("F1"), .text("Да")])
        XCTAssertTrue(next.rows.dropFirst().allSatisfy { $0.count == 2 && $0[1] == .text("Нет") })
    }

    func testLinearModelWithoutCurvatureOptimizesNaturalBounds() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute("""
            XFFDes 2;
              FNames "A" "B";
              Levels 10 20 1 2;
              RName "Y";
              Goal 3;
              Reps 2;
              NoRandomize.
            """, workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(created.issue)
        XCTAssertEqual(created.worksheet.rowCount, 11)
        XCTAssertEqual(AssistantDOEAnalysis.actions(in: created.worksheet), [.linear, .augment])
        var sheet = created.worksheet
        var corner = 0
        for row in 0..<sheet.rowCount {
            let a = try XCTUnwrap(sheet.columns[4].values[row].number)
            let b = try XCTUnwrap(sheet.columns[5].values[row].number)
            let codedA = (a - 15) / 5
            let codedB = (b - 1.5) / 0.5
            let noise: Double
            if sheet.columns[2].values[row] == .number(0) {
                noise = 0
            } else {
                noise = corner < 4 ? 0.1 : -0.1
                corner += 1
            }
            sheet.columns[6].values[row] = .number(10 + 2 * codedA + 3 * codedB + noise)
        }
        let result = try SessionCommands.execute("XFFACT.", workbook: Workbook(name: "DOE", sheets: [sheet]),
                                                 sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.title, "Помощник · Линейная модель")
        let checks = try XCTUnwrap(report.minitabTables?.first { $0.title == "Карта проверки" })
        XCTAssertTrue(checks.rows.contains { $0.count > 1 && $0[0] == .text("Кривизна") && $0[1] == .text("Не обнаружена при α = 0,10") })
        XCTAssertNotNil(report.minitabTables?.first { $0.title == "Обратный отбор" })
        let fit = try XCTUnwrap(report.regression)
        XCTAssertEqual(try XCTUnwrap(fit.model.explicitTerms).map(\.predictorIDs), [["C5"], ["C6"]])
        let optimization = try XCTUnwrap(report.responseOptimization)
        let domains = Dictionary(uniqueKeysWithValues: optimization.factors.map { ($0.id, $0.domain) })
        XCTAssertEqual(domains["C5"], .range(10, 20))
        XCTAssertEqual(domains["C6"], .range(1, 2))
        let settings = Dictionary(uniqueKeysWithValues: zip(optimization.factors.map(\.id), optimization.optimum.settings))
        XCTAssertEqual(try XCTUnwrap(settings["C5"]?.number), 20, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(settings["C6"]?.number), 2, accuracy: 1e-5)
    }

    func testBlockedLinearModelPinsBlockAndReportsInsufficientCurvature() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute("""
            XFFDes 3;
              FNames "A" "B" "C";
              Levels -1 1 -1 1 -1 1;
              RName "Y";
              Goal 3;
              Reps 2;
              NoRandomize.
            """, workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(created.issue)
        var sheet = created.worksheet
        XCTAssertEqual(sheet.rowCount, 22)
        XCTAssertEqual(sheet.columns[2].values.filter { $0 == .number(0) }.count, 6)
        for block in [1.0, 2.0] {
            let rows = sheet.columns[3].values.indices.filter { sheet.columns[3].values[$0] == .number(block) }
            XCTAssertEqual(rows.count, 11)
            XCTAssertEqual(rows.filter { sheet.columns[2].values[$0] == .number(0) }.count, 3)
        }
        for row in 0..<sheet.rowCount where sheet.columns[2].values[row] != .number(0) {
            let a = try XCTUnwrap(sheet.columns[4].values[row].number)
            let b = try XCTUnwrap(sheet.columns[5].values[row].number)
            let c = try XCTUnwrap(sheet.columns[6].values[row].number)
            let block = try XCTUnwrap(sheet.columns[3].values[row].number)
            sheet.columns[7].values[row] = .number(10 + 2 * a + 3 * b + 5 * (block - 1) + 0.05 * a * b * c)
        }
        let result = try SessionCommands.execute("XFFACT.", workbook: Workbook(name: "DOE", sheets: [sheet]),
                                                 sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.title, "Помощник · Линейная модель")
        let checks = try XCTUnwrap(report.minitabTables?.first { $0.title == "Карта проверки" })
        XCTAssertTrue(checks.rows.contains { $0.count > 1 && $0[0] == .text("Блоки") && $0[1] == .text("Эффект блока сохранён") })
        XCTAssertTrue(checks.rows.contains { $0.count > 1 && $0[0] == .text("Кривизна") && $0[1] == .text("Недостаточно измеренных центральных и угловых точек") })
        let optimization = try XCTUnwrap(report.responseOptimization)
        let domains = Dictionary(uniqueKeysWithValues: optimization.factors.map { ($0.id, $0.domain) })
        XCTAssertEqual(domains["C4"], .levels([.number(2)]))
        XCTAssertEqual(domains["C5"], .range(-1, 1))
        XCTAssertEqual(domains["C6"], .range(-1, 1))
        let settings = Dictionary(uniqueKeysWithValues: zip(optimization.factors.map(\.id), optimization.optimum.settings))
        XCTAssertEqual(settings["C4"], .number(2))
        XCTAssertEqual(try XCTUnwrap(settings["C5"]?.number), 1, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(settings["C6"]?.number), 1, accuracy: 1e-5)
    }

    func testAllCategoricalModelingPlanOffersOnlyLinearAnalysis() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute("""
            XFFDes 2;
              FNames "A" "B";
              Levels "Low" "High" "A" "B";
              RName "Y";
              Reps 2;
              NoRandomize.
            """, workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(created.issue)
        XCTAssertEqual(created.worksheet.rowCount, 8)
        XCTAssertEqual(AssistantDOEAnalysis.actions(in: created.worksheet), [.linear])
        XCTAssertEqual(AssistantDOEAnalysis.responses(in: created.worksheet).map(\.id), ["C7"])
    }

    func testCodedCentralCompositeOptimizesInNaturalUnits() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute("""
            XFFDes 2;
              FNames "A" "B";
              Levels 10 20 1 2;
              RName "Y";
              Goal 3;
              Reps 2;
              NoRandomize.
            """, workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(created.issue)
        XCTAssertEqual(created.worksheet.rowCount, 11)
        let coded = try SessionCommands.execute("MDESIGN;\n  CODED.", workbook: created.workbook,
                                                sheetID: created.worksheet.id)
        XCTAssertNil(coded.issue)
        let layout = try XCTUnwrap(coded.worksheet.factorialLayout)
        XCTAssertTrue(layout.coded)
        XCTAssertEqual(layout.levels["C5"], [.number(10), .number(20)])
        XCTAssertEqual(layout.levels["C6"], [.number(1), .number(2)])
        let augmented = try SessionCommands.execute("XMFDes.", workbook: coded.workbook,
                                                    sheetID: coded.worksheet.id)
        XCTAssertNil(augmented.issue)
        XCTAssertEqual(augmented.worksheet.rowCount, 18)
        XCTAssertEqual(augmented.worksheet.responseSurfacePlan?.kind, .centralComposite)
        XCTAssertEqual(augmented.worksheet.responseSurfacePlan?.columns.coded, true)
        var filled = augmented.worksheet
        for row in 0..<filled.rowCount {
            let a = try XCTUnwrap(filled.columns[4].values[row].number)
            let b = try XCTUnwrap(filled.columns[5].values[row].number)
            let noise = Double(((row * 7) % 5) - 2) / 1000
            filled.columns[6].values[row] = .number(10 + 5 * a + 7 * b - a * a - b * b + noise)
        }
        let result = try SessionCommands.execute("XRSREG.", workbook: Workbook(name: "DOE", sheets: [filled]),
                                                 sheetID: filled.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.title, "Помощник · Квадратичная модель")
        let optimization = try XCTUnwrap(report.responseOptimization)
        let center = try optimization.evaluate(optimization.factors.map {
            .number($0.id == "C5" ? 15 : 1.5)
        })
        XCTAssertEqual(try XCTUnwrap(center.responses.first).value, 10, accuracy: 0.01)
        let domains = Dictionary(uniqueKeysWithValues: optimization.factors.map { ($0.id, $0.domain) })
        XCTAssertEqual(domains["C5"], .range(10, 20))
        XCTAssertEqual(domains["C6"], .range(1, 2))
        let settings = Dictionary(uniqueKeysWithValues: zip(optimization.factors.map(\.id), optimization.optimum.settings))
        XCTAssertEqual(try XCTUnwrap(settings["C5"]?.number), 20, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(settings["C6"]?.number), 2, accuracy: 1e-5)

        // The second surface has its peak at the design center in coded units.
        for row in 0..<filled.rowCount {
            let a = try XCTUnwrap(filled.columns[4].values[row].number)
            let b = try XCTUnwrap(filled.columns[5].values[row].number)
            let noise = Double((row * 7) % 5 - 2) / 10000
            filled.columns[6].values[row] = .number(10 - a * a - 2 * b * b + noise)
        }
        let interior = try SessionCommands.execute("XRSREG.", workbook: Workbook(name: "DOE", sheets: [filled]),
                                                   sheetID: filled.id)
        XCTAssertNil(interior.issue)
        let optimum = try XCTUnwrap(interior.reports.first?.responseOptimization)
        for (factor, value) in zip(optimum.factors, optimum.optimum.settings) {
            XCTAssertEqual(try XCTUnwrap(value.number), factor.id == "C5" ? 15 : 1.5, accuracy: 0.1)
        }
        XCTAssertEqual(try XCTUnwrap(optimum.optimum.responses.first).value, 10, accuracy: 0.001)
    }

    func testCodedFactorialKeepsTextChoicesInOptimizer() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let created = try SessionCommands.execute("""
            XFFDes 2;
              FNames "A" "B";
              Levels 10 20 "Low" "High";
              RName "Y";
              Goal 3;
              Reps 2;
              NoRandomize.
            """, workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(created.issue)
        let coded = try SessionCommands.execute("MDESIGN;\n CODED.", workbook: created.workbook,
                                                sheetID: created.worksheet.id)
        XCTAssertNil(coded.issue)
        var sheet = coded.worksheet
        for row in 0..<sheet.rowCount {
            let a = try XCTUnwrap(sheet.columns[4].values[row].number)
            let b = try XCTUnwrap(sheet.columns[5].values[row].number)
            sheet.columns[6].values[row] = .number(10 + 2*a + 3*b + Double(row % 3) / 1000)
        }
        let result = try SessionCommands.execute("XFFACT.", workbook: Workbook(name: "DOE", sheets: [sheet]),
                                                 sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let optimum = try XCTUnwrap(result.reports.first?.responseOptimization)
        let settings = Dictionary(uniqueKeysWithValues: zip(optimum.factors.map(\.id), optimum.optimum.settings))
        XCTAssertEqual(settings["C6"], .text("High"))
        XCTAssertEqual(try XCTUnwrap(settings["C5"]?.number), 20, accuracy: 1e-5)
    }
}
