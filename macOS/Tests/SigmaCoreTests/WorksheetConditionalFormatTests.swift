import XCTest
@testable import SigmaCore

final class WorksheetConditionalFormatTests: XCTestCase {
    func testControlHighlightAndSubsetKeepSourceRowsAtLargeOffsets() throws {
        for origin in [0.0, 0x1p53, -0x1p53] {
            for size in [1, 4] {
                let offsets: [Double] = size == 1 ? [0, 0, 0, 0, 2]
                    : Array(repeating: [0.0, 0, 0, 2], count: 9).flatMap { $0 } + [2, 2, 2, 4]
                let rows = Array(offsets.indices.suffix(size))
                let ids = offsets.indices.map { Cell.number(Double($0 + 1)) }
                let sheet = Worksheet(id: 1, name: "Study", rowCount: offsets.count, columns: [
                    Column(id: "C1", name: "X", kind: .numeric, values: offsets.map { .number(origin + $0) }),
                    Column(id: "C2", name: "ID", kind: .numeric, values: ids)
                ])
                let formatted = try SessionCommands.execute("CFORMAT C1;\nCONTROL 1 \(size).",
                    workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
                XCTAssertNil(formatted.issue)
                let reopened = try SigmaProject.decode(SigmaProject(workbook: formatted.workbook).encode())
                let highlighted = reopened.workbook.sheets[0].columns[0].conditionalFormatting(cancellation: {})
                XCTAssertEqual(highlighted.keys.sorted(), rows)
                let subset = try SessionCommands.execute("SUBSET;\nINCLUDE;\nCFORMAT C1;\nNAME 'Highlighted'.",
                    workbook: reopened.workbook, sheetID: 1)
                XCTAssertNil(subset.issue)
                XCTAssertEqual(subset.workbook.sheets.first { $0.name == "Highlighted" }?.columns[1].values,
                               rows.map { ids[$0] })
            }
        }
    }

    func testOutlierRowsWhenOnlyTheStandardDeviationIsRepresentable() throws {
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let cells: [Cell] = [.number(0), .number(unit), .missing, .number(2 * unit), .number(3 * unit), .number(4 * unit)]
            for cutoff in [1.0, 1.3] {
                var column = Column(id: "C1", name: "X", kind: .numeric, values: cells)
                try column.addConditionalFormat(.init(.outlier, values: [.number(cutoff)]))
                XCTAssertEqual(column.conditionalFormatting(cancellation: {}).keys.sorted(), cutoff == 1 ? [0, 5] : [])
            }
        }
    }

    func testOutliersKeepTheirOriginalRowsWhenTheColumnHasALargeOffset() throws {
        for shift in [0.0, 1e16, -1e16] {
            let offsets: [Double] = [6, -14, 12, -46, -2, -8, -2, 16, 12]
            let data = offsets.map { Cell.number(shift + $0) }
            let column = Column(id: "C1", name: "X", kind: .numeric, values: data)
            let sheet = Worksheet(id: 0, name: "Study", rowCount: data.count, columns: [column])
            let result = try SessionCommands.execute("BOXPLOT C1.\nCFORMAT C1;\nOUTLIER;\nBOXPLOT.",
                                                     workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 0)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.boxplots?.first)
            XCTAssertEqual(plot.panels.first?.groups.first?.summary?.outliers, [shift - 46])
            XCTAssertEqual(Set(result.worksheet.columns[0].conditionalFormatting(cancellation: {}).keys), [3])

            let readings: [Double] = [-14, -12, 2, -6, 8, 14, 8, 14]
            var sample = Column(id: "C1", name: "X", kind: .numeric,
                                values: [.missing] + readings.map { .number(shift + $0) })
            try sample.addConditionalFormat(.init(.outlier, values: [.number(1)]))
            XCTAssertEqual(Set(sample.conditionalFormatting(cancellation: {}).keys), [1, 2, 6, 8])
        }
    }

    func testStandardDeviationBoundaryIsInclusiveAndLargeSamplesStayFinite() throws {
        let offsets: [Double] = [-16, 12, -16, 2, -2, -42, -8, -10]
        for shift in [0.0, 1e16, -1e16] {
            var column = Column(id: "C1", name: "X", kind: .numeric, values: offsets.map { .number(shift + $0) })
            try column.addConditionalFormat(.init(.outlier, values: [.number(2)]))
            XCTAssertTrue(column.conditionalFormatting(cancellation: {}).isEmpty)
        }
        let large = 1e154
        let variance = try Statistics.sampleMoments([-large, large, -large, large]).summary.variance
        XCTAssertEqual(variance / 1e308, 4.0 / 3, accuracy: 1e-14)
        XCTAssertThrowsError(try Statistics.sampleMoments([-1e155, 1e155]))
    }

    func testMissingAndInclusiveBoundsSurviveMWX() throws {
        let book = fixture()
        let result = try SessionCommands.execute("""
        CFORMAT C1;
          MISSING;
          COLOR 121;
          TCOLOR 9.
        CFORMAT C1;
          BETWEEN 0 4;
          COLOR 121;
          TCOLOR 9;
          BOLD.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns[0].values, book.sheets[0].columns[0].values)
        let exported = try MinitabWorksheetWriting.encode(result.worksheet)
        let reopened = try WorkbookReading.readMinitab(exported, isProject: false).sheets[0]
        XCTAssertEqual(reopened.columns[0].minitabConditionalFormat, result.worksheet.columns[0].minitabConditionalFormat)
        let subset = try SessionCommands.execute("SUBSET;\nINCLUDE;\nCFORMAT C1;\nNAME 'Highlighted'.",
                                                 workbook: result.workbook, sheetID: 0)
        XCTAssertNil(subset.issue)
        XCTAssertEqual(subset.workbook.sheets.last?.columns[0].values, [.missing, .number(0), .number(4)])
    }

    func testTextMatchesAreCaseSensitiveAndNotBetweenExcludesBounds() throws {
        let result = try SessionCommands.execute("""
        CFORMAT C2;
          TEXT "abc";
          COLOR 121.
        CFORMAT C1;
          NOTBETWEEN 0 4;
          COLOR 121.
        SUBSET;
          INCLUDE;
          CFORMAT C2;
          NAME "Text".
        SUBSET;
          INCLUDE;
          CFORMAT C1;
          NAME "Outside".
        """, workbook: fixture(), sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook.sheets.first { $0.name == "Text" }?.columns[1].values, [.text("xabcx")])
        XCTAssertEqual(result.workbook.sheets.last?.columns[0].values, [.number(-1), .number(5)])
    }

    func testComparisonsListsAndRanksSelectExpectedRows() throws {
        var book = fixture()
        book.sheets[0].columns[0].values[4] = .number(4)
        let rules: [(String, String, Set<Int>)] = [
            ("C1", "LT 0", [1]), ("C1", "EQUALS 4", [3, 4]),
            ("C1", "VALUES 0 4", [2, 3, 4]), ("C2", "NOVALUES \"Labels\" \"ABC\"", [1, 3, 4, 5]),
            ("C1", "HVALUE 1", [3, 4]), ("C1", "HPERCENT 49", [3, 4]),
            ("C1", "LVALUE 2", [1, 2]), ("C1", "LPERCENT 49", [1])
        ]
        for (column, rule, rows) in rules {
            let result = try SessionCommands.execute("CFORMAT \(column);\n  \(rule);\n  COLOR 121.",
                                                     workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, rule)
            let styled = try XCTUnwrap(result.worksheet.columns.first { $0.id == column }).conditionalFormatting(cancellation: {})
            XCTAssertEqual(Set(styled.keys), rows, rule)
            XCTAssertTrue(styled.values.allSatisfy { $0.style.fill == 64 }, rule)
        }
    }

    func testDatePeriodAndRulePrioritySurviveMPX() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-04T12:00:00Z"))
        let dates = try [-2, -1, 0, 1].map { offset in
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: now))
            return Cell.number(WorksheetDates.serial(local: date))
        }
        let sheet = Worksheet(id: 0, name: "Dates", rowCount: 4, columns: [
            Column(id: "C1", name: "Date", kind: .dateSerial, values: dates)
        ])
        let result = try SessionCommands.execute("""
        CFORMAT C1;
          LAST 2;
          COLOR 121.
        CFORMAT C1;
          TODAY;
          TCOLOR 9;
          BOLD.
        """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let file = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook))
        let reopened = try WorkbookReading.readMinitab(file, isProject: true).sheets[0].columns[0]
        let styled = reopened.conditionalFormatting(now: now, cancellation: {})
        XCTAssertEqual(Set(styled.keys), [1, 2])
        XCTAssertEqual(styled[1]?.style.fill, 64)
        XCTAssertEqual(styled[2]?.criterion, .today)
        XCTAssertEqual(styled[2]?.style.text, 69)
        XCTAssertEqual(styled[2]?.style.bold, true)
    }

    func testParetoThresholdUsesObservedFrequenciesAndIncludesTies() throws {
        let labels = ["a", "b", "a", "c", "b", "d", "a", "b", "e"].map(Cell.text) + [.missing, .missing]
        let values = [4, 2, 4, 8, 2, 9, 4, 2, 3].map { Cell.number(Double($0)) } + [.missing, .missing]
        let sheet = Worksheet(id: 0, name: "Frequencies", rowCount: 11, columns: [
            Column(id: "C1", name: "Labels", kind: .text, values: labels, storedRowCount: 10),
            Column(id: "C2", name: "Values", kind: .numeric, values: values, storedRowCount: 10),
            Column(id: "C3", name: "Dates", kind: .dateSerial, values: values, storedRowCount: 10)
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let rules: [(String, String, Set<Int>)] = [
            ("C1", "MFREQUENT 1", [0, 1, 2, 4, 6, 7]),
            ("C2", "MPERCENT 66", [0, 1, 2, 4, 6, 7]),
            ("C3", "MPERCENT 67", Set(0..<9)),
            ("C1", "BFREQUENT 2", [3, 5, 8]),
            ("C3", "BPERCENT 20", [3, 5, 8]),
            ("C2", "BFREQUENT 10", Set(0..<9))
        ]
        for (id, rule, expected) in rules {
            let result = try SessionCommands.execute("CFORMAT \(id);\n  \(rule);\n  COLOR 121.",
                                                     workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue, rule)
            let column = try XCTUnwrap(result.worksheet.columns.first { $0.id == id })
            XCTAssertEqual(Set(column.conditionalFormatting(cancellation: {}).keys), expected, rule)
        }
        let invalid = try SessionCommands.execute("CFORMAT C1;\n  BPERCENT 101.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.worksheet.columns[0], sheet.columns[0])
    }

    func testPaintFlawsParetoCommandUsesNativeArchiveFields() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_SAMPLES to verify PaintFlaws.MWX")
        }
        let sample = URL(fileURLWithPath: directory).appendingPathComponent(
            "20261125-analysis-components/conditional-format-pareto/PaintFlaws.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("PaintFlaws.MWX unavailable") }
        let book = try WorkbookReading.readMinitab(Data(contentsOf: sample), isProject: false)
        let result = try SessionCommands.execute("""
        CFORMAT 'Flaws';
          BPERCENT 20;
          COLOR 115.
        SUBSET;
          INCLUDE;
          CFORMAT 'Flaws';
          NAME 'Rare'.
        """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let file = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook))
        let reopened = try WorkbookReading.readMinitab(file, isProject: true)
        let column = reopened.sheets[0].columns[0]
        let matchingRows = column.conditionalFormatting(cancellation: {}).keys.sorted()
        XCTAssertEqual(matchingRows.count, 12)
        XCTAssertEqual(Set(matchingRows.map { column.values[$0] }), [.text("Other"), .text("Smudge")])
        XCTAssertEqual(reopened.sheets.last?.columns[0].values, matchingRows.map { column.values[$0] })
        let data = try XCTUnwrap(column.minitabConditionalFormat)
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let format = try XCTUnwrap((envelope["ConditionalFormats"] as? [[String: Any]])?.first)
        let fields = try XCTUnwrap(format["Value"] as? [String: Any])
        XCTAssertEqual(format["Key"] as? Int, 12)
        XCTAssertEqual(fields["Value"] as? Double, 20)
        XCTAssertEqual(fields["Percent"] as? Int, 1)
        XCTAssertEqual(fields["Top"] as? Int, 0)
    }

    func testSpecificationsAreStrictAndAllowEitherLimit() throws {
        let book = fixture()
        let cases: [(String, Set<Int>, Double, Double)] = [
            ("LSPEC 0", [1], 0, WorkbookReading.minitabMissingNumber),
            ("USPEC 4", [4], WorkbookReading.minitabMissingNumber, 4),
            ("USPEC 4;\n  LSPEC 0", [1, 4], 0, 4)
        ]
        for (bounds, rows, lower, upper) in cases {
            let result = try SessionCommands.execute("CFORMAT C1;\n  SPECIFICATION;\n  \(bounds).",
                                                     workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let file = try MinitabWorksheetWriting.encode(result.worksheet)
            let column = try WorkbookReading.readMinitab(file, isProject: false).sheets[0].columns[0]
            XCTAssertEqual(Set(column.conditionalFormatting(cancellation: {}).keys), rows)
            let format = try XCTUnwrap(column.conditionalFormats.first)
            let raw = try XCTUnwrap(format.native(for: .numeric)["Value"] as? [String: Any])
            XCTAssertEqual(raw["LSL"] as? Double, lower)
            XCTAssertEqual(raw["USL"] as? Double, upper)
        }
        let result = try SessionCommands.execute("CFORMAT C1;\n  SPECIFICATION;\n  LSPEC 4;\n  USPEC 4.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNotNil(result.issue)
        XCTAssertEqual(result.worksheet.columns[0], book.sheets[0].columns[0])
        let first = try XCTUnwrap(WorksheetDates.editedSerial("2026-12-01", display: .dateTime))
        let dated = Worksheet(id: 0, name: "Dates", rowCount: 4, columns: [
            Column(id: "C1", name: "Date", kind: .dateSerial,
                   values: [.number(first), .number(first + 1), .number(first + 2), .missing])
        ])
        let dateResult = try SessionCommands.execute("""
        CFORMAT C1;
          SPECIFICATION;
          USPEC "2026-12-02".
        """, workbook: Workbook(name: dated.name, sheets: [dated]), sheetID: dated.id)
        XCTAssertNil(dateResult.issue)
        XCTAssertEqual(Set(dateResult.worksheet.columns[0].conditionalFormatting(cancellation: {}).keys), [2])
    }

    func testPulseRatesBoxplotAndStandardDeviationUseDifferentRows() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_SAMPLES to verify PulseRates.MWX")
        }
        let sample = URL(fileURLWithPath: directory).appendingPathComponent(
            "20261125-analysis-components/conditional-format-statistical/PulseRates.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("PulseRates.MWX unavailable") }
        let book = try WorkbookReading.readMinitab(Data(contentsOf: sample), isProject: false)
        for (criterion, rows, usesDeviation): (String, Set<Int>, Int) in [
            ("BOXPLOT", [24, 34], 0), ("STDEV 3", [24], 1)
        ] {
            let result = try SessionCommands.execute("CFORMAT 'Pulse2';\n  OUTLIER;\n  \(criterion).",
                                                     workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let file = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook))
            let sheet = try WorkbookReading.readMinitab(file, isProject: true).sheets[0]
            let column = try XCTUnwrap(sheet.columns.first { $0.name == "Pulse2" })
            XCTAssertEqual(Set(column.conditionalFormatting(cancellation: {}).keys), rows)
            let rule = try XCTUnwrap(column.conditionalFormats.first)
            let native = try rule.native(for: column.kind)
            XCTAssertEqual(native["Key"] as? Int, 14)
            XCTAssertEqual((native["Value"] as? [String: Any])?["StdDev"] as? Int, usesDeviation)
        }
        let box = WorksheetConditionalFormat(.outlier)
        let observations = [0.0, 0, 0, 0, 1, 2, 4]
        var native = try box.native(for: .numeric)
        var value = try XCTUnwrap(native["Value"] as? [String: Any])
        value["IQRType"] = 1
        native["Value"] = value
        let hinges = try XCTUnwrap(WorksheetConditionalFormat(native: native))
        XCTAssertEqual(box.outlierLimits(observations)?.contains(4), true)
        XCTAssertEqual(hinges.outlierLimits(observations)?.contains(4), false)
    }

    func testControlFormattingHighlightsPublishedIndividualAndSubgroupSignals() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_CONTROL_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_CONTROL_SAMPLES to verify published control signals")
        }
        let root = URL(fileURLWithPath: directory)
        let cases: [(String, String, Int, Set<Int>)] = [
            ("DetergentpH", "pH", 1, [7]),
            ("CamshaftLength", "Machine 1", 5, Set(35..<40)),
            ("CamshaftLength", "Machine 3", 5, Set(5..<10).union(65..<70))
        ]
        for (sample, name, size, rows) in cases {
            let book = try WorkbookReading.read(root.appendingPathComponent(sample + ".MWX"))
            let result = try SessionCommands.execute("CFORMAT '\(name)';\n  CONTROL 1 \(size);\n  COLOR 121.",
                                                     workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let file = try MinitabWorksheetWriting.encode(result.worksheet)
            let sheet = try WorkbookReading.readMinitab(file, isProject: false).sheets[0]
            let column = try XCTUnwrap(sheet.columns.first { $0.name == name })
            XCTAssertEqual(Set(column.conditionalFormatting(cancellation: {}).keys), rows)
            let rule = try XCTUnwrap(column.conditionalFormats.first)
            let native = try rule.native(for: column.kind)
            XCTAssertEqual(native["Key"] as? Int, 3)
            let options = try XCTUnwrap(native["Value"] as? [String: Any])
            XCTAssertEqual(options["SubgroupSize"] as? Int, size)
            XCTAssertEqual(options["Biased"] as? Int, 0)
            XCTAssertEqual(options["IndividualSigmaType"] as? Int, 0)
            XCTAssertEqual(options["RSpan"] as? Int, 2)
            XCTAssertEqual(options["SubgroupSigmaType"] as? Int, 0)
        }
    }

    func testControlFormattingValidatesPCountsAndKeepsSubgroupRows() throws {
        let defects = Array(repeating: Cell.number(1), count: 20) + [.missing, .number(12)]
        let measurements = Array(repeating: [Cell.number(0), .number(1), .number(2)], count: 10).flatMap { $0 }
            + [.number(10), .missing, .number(11)]
        let sheet = Worksheet(id: 0, name: "Process", rowCount: measurements.count, columns: [
            Column(id: "C1", name: "Defectives", kind: .numeric,
                   values: defects + Array(repeating: .missing, count: measurements.count - defects.count),
                   storedRowCount: defects.count),
            Column(id: "C2", name: "Measurements", kind: .numeric, values: measurements)
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
        CFORMAT C1;
          CONTROL 2 20.
        CFORMAT C2;
          CONTROL 1 3.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let file = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook))
        let columns = try WorkbookReading.readMinitab(file, isProject: true).sheets[0].columns
        XCTAssertEqual(Set(columns[0].conditionalFormatting(cancellation: {}).keys), [21])
        XCTAssertEqual(Set(columns[1].conditionalFormatting(cancellation: {}).keys), [30, 31, 32])
        let pRule = try XCTUnwrap(columns[0].conditionalFormats.first)
        XCTAssertEqual(try pRule.native(for: .numeric)["Key"] as? Int, 4)
        let invalid = try SessionCommands.execute("CFORMAT C1;\n  CONTROL 2 10.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertNil(invalid.worksheet.columns[0].minitabConditionalFormat)
    }

    func testModelRulesSelectDifferentResponseRowsAndDeactivateWhenModelIsStale() throws {
        let predictors = Array(0...16) + [50]
        let responses = predictors.enumerated().map { index, x in
            Cell.number(Double(1 + 2 * x + index % 2 + (index == 6 ? 30 : 0)))
        } + [.number(10_000)]
        let sheet = Worksheet(id: 0, name: "Diagnostic", rowCount: responses.count, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: responses),
            Column(id: "C2", name: "Predictor", kind: .numeric, values: predictors.map { .number(Double($0)) } + [.missing])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let fit = "REGRESS;\n  RESPONSE C1;\n  CONTINUOUS C2;\n  TERMS C2."
        let select = "SUBSET;\n  INCLUDE;\n  CFORMAT C1;\n  NAME 'Flagged'."
        for (rule, expected) in [("RESIDUAL", [responses[6]]), ("RESIDUAL 5", []), ("UNUSUAL", [responses[17]])] {
            let apply = "CFORMAT C1;\n  \(rule)."
            let result = try SessionCommands.execute([fit, apply, select].joined(separator: "\n"), workbook: workbook, sheetID: sheet.id)
            if expected.isEmpty {
                XCTAssertTrue(result.issue?.description.contains("ни одна строка") == true)
            } else {
                XCTAssertNil(result.issue, rule)
                let flagged = try XCTUnwrap(result.workbook.sheets.last(where: { $0.name == "Flagged" }))
                XCTAssertEqual(flagged.columns.first?.values, expected, rule)
            }

            if rule == "UNUSUAL" {
                let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mwx")
                defer { try? FileManager.default.removeItem(at: path) }
                XCTAssertThrowsError(try MinitabWorksheetWriting.encode(result.worksheet, runs: result.reports)) {
                    XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
                }
                try MinitabWorksheetWriting.encode(result.worksheet).write(to: path)
                let opened = try WorkbookReading.openProject(path)
                let reopenedSheet = try XCTUnwrap(opened.workbook.sheets.first)
                let response = try XCTUnwrap(reopenedSheet.columns.first)
                let models = try roundTripLinearRecords(result.reports, in: result.worksheet, restoringInto: reopenedSheet)
                let diagnostics = try XCTUnwrap(reopenedSheet.conditionalFormattingDiagnostics(for: response, models: models, cancellation: {}))
                XCTAssertEqual(diagnostics.observations.map(\.row), Array(1...18))
                XCTAssertEqual(Array(response.conditionalFormatting(diagnostics: diagnostics, cancellation: {}).keys), [17])
            }

            var edited = result.worksheet
            try edited.editCell(row: 0, columnID: "C2", text: "-1")
            var updated = result.workbook
            try updated.replaceSheet(edited)
            let stale = try SessionCommands.execute(apply, workbook: updated, sheetID: sheet.id, availableModels: result.reports)
            XCTAssertNotNil(stale.issue)
            let subset = try SessionCommands.execute(select.replacingOccurrences(of: "Flagged", with: "Stale"),
                                                     workbook: updated, sheetID: sheet.id, availableModels: result.reports)
            XCTAssertTrue(subset.issue?.description.contains("ни одна строка") == true)
            XCTAssertFalse(subset.workbook.sheets.contains { $0.name == "Stale" })

            let refitted = try SessionCommands.execute(fit + "\n" + select.replacingOccurrences(of: "Flagged", with: "Refitted"),
                                                        workbook: updated, sheetID: sheet.id, availableModels: result.reports)
            if expected.isEmpty {
                XCTAssertTrue(refitted.issue?.description.contains("ни одна строка") == true)
            } else {
                XCTAssertNil(refitted.issue)
                XCTAssertEqual(refitted.workbook.sheets.last(where: { $0.name == "Refitted" })?.columns.first?.values, expected, rule)
            }
        }
    }

    func testModelFormattingMatchesThermalEnergyAndSurvivesMinitabArchiveRoundTrips() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_REGRESSION_SAMPLES to verify the Minitab diagnostics example")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("ThermalEnergyTest.MWX")
        let original = try WorkbookReading.openProject(file)
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let result = try SessionCommands.execute("""
        CFORMAT 'Heat Flux';
          RESIDUAL 2;
          COLOR 121.
        CFORMAT 'Heat Flux';
          UNUSUAL;
          COLOR 115.
        """, workbook: original.workbook, sheetID: sheet.id, availableModels: original.runs)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: original.runs)
        func check(_ project: SigmaProject) throws {
            let sheet = try XCTUnwrap(project.workbook.sheets.first)
            let response = try XCTUnwrap(sheet.columns.first { $0.name == "Heat Flux" })
            let diagnostics = try XCTUnwrap(sheet.conditionalFormattingDiagnostics(for: response, models: project.runs, cancellation: {}))
            let styled = response.conditionalFormatting(diagnostics: diagnostics, cancellation: {})
            XCTAssertEqual(styled.mapValues(\.criterion), [3: .largeResidual, 21: .largeResidual])
            let highResidual = try XCTUnwrap(diagnostics.observations.first { $0.row == 22 })
            XCTAssertEqual(highResidual.standardizedResidual ?? .nan, 2.31921910, accuracy: 1e-8)
            for rule in response.conditionalFormats {
                let native = try rule.native(for: response.kind)
                let fields = try XCTUnwrap(native["Value"] as? [String: Any])
                XCTAssertEqual(native["Key"] as? Int, 15)
                XCTAssertEqual(fields["Residual"] as? Int, rule.criterion == .largeResidual ? 1 : 0)
                XCTAssertEqual(fields["Limit"] as? Double, 2)
            }
        }
        try check(project)
        try check(SigmaProject.decode(project.encode()))
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(result.worksheet, runs: project.runs)) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        XCTAssertThrowsError(try MinitabProjectWriting.encode(project)) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        let archives = [
            ("mwx", try MinitabWorksheetWriting.encode(result.worksheet)),
            ("mpx", try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook)))
        ]
        for (ext, data) in archives {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try data.write(to: temporary)
            var copy = try WorkbookReading.openProject(temporary)
            let destination = try XCTUnwrap(copy.workbook.sheets.first)
            XCTAssertTrue(copy.runs.isEmpty)
            copy.runs = try roundTripLinearRecords(project.runs, in: result.worksheet, restoringInto: destination)
            try check(copy)
        }
    }

    func testManageRulesPreservesOpaqueRecordsAndUpdatesPrecedenceAndStyle() throws {
        let book = fixture()
        let result = try SessionCommands.execute("""
        CFORMAT C1;
          GT 0;
          COLOR 121.
        CFORMAT C1;
          LT 5;
          COLOR 115.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        var source = result.worksheet.columns[0]
        let data = try XCTUnwrap(source.minitabConditionalFormat)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var saved = try XCTUnwrap(raw["ConditionalFormats"] as? [[String: Any]])
        let opaque: [String: Any] = ["Key": 900, "Valid_DEP": 1, "Value": ["FutureField": "retained", "Class_Version": [5]]]
        saved.insert(opaque, at: 1)
        raw["ConditionalFormats"] = saved
        raw["Valid"] = [false, false, true]
        source.minitabConditionalFormat = try JSONSerialization.data(withJSONObject: raw)
        let entries = source.managedConditionalFormats
        XCTAssertEqual(entries.map(\.id), [2, 1, 0])
        XCTAssertEqual(source.conditionalFormatting(cancellation: {})[3]?.criterion, .less)

        var reordered = entries.reversed().map { $0 }
        reordered[0].style = .init(fill: 52, text: 16, bold: true, italic: true, underline: true)
        var column = source
        try column.replaceConditionalFormatRules(reordered, basedOn: source)
        let matching = try XCTUnwrap(column.conditionalFormatting(cancellation: {})[3])
        XCTAssertEqual(matching.criterion, .greater)
        XCTAssertEqual(matching.style, reordered[0].style)
        let editedRaw = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(column.minitabConditionalFormat)) as? [String: Any])
        let editedRules = try XCTUnwrap(editedRaw["ConditionalFormats"] as? [[String: Any]])
        XCTAssertEqual(editedRules.compactMap { $0["Key"] as? Int }, [1, 900, 1])
        XCTAssertTrue(NSDictionary(dictionary: opaque).isEqual(to: editedRules[1]))
        XCTAssertEqual(editedRaw["Valid"] as? [Bool], [true, false, false])
        var sheet = result.worksheet
        sheet.columns[0] = column
        let dataAfterEditing = try MinitabWorksheetWriting.encode(sheet)
        let reopened = try XCTUnwrap(WorkbookReading.readMinitab(dataAfterEditing, isProject: false).sheets.first?.columns.first)
        XCTAssertEqual(reopened.managedConditionalFormats, column.managedConditionalFormats)
        XCTAssertEqual(reopened.minitabConditionalFormat, column.minitabConditionalFormat)

        let committed = column
        XCTAssertThrowsError(try column.replaceConditionalFormatRules([], basedOn: source))
        XCTAssertEqual(column, committed)
        XCTAssertThrowsError(try column.replaceConditionalFormatRules(
            [committed.managedConditionalFormats[0], committed.managedConditionalFormats[0]], basedOn: committed
        ))

        try column.replaceConditionalFormatRules(Array(committed.managedConditionalFormats.dropFirst()), basedOn: committed)
        XCTAssertEqual(column.conditionalFormatting(cancellation: {})[3]?.criterion, .less)
        let remaining = column
        try column.replaceConditionalFormatRules([], basedOn: remaining)
        XCTAssertFalse(column.hasConditionalFormatting)
    }

    private func fixture() -> Workbook {
        let sheet = Worksheet(id: 0, name: "Data", rowCount: 6, columns: [
            Column(id: "C1", name: "Numbers", kind: .numeric, values: [
                .missing, .number(-1), .number(0), .number(4), .number(5), .missing
            ], storedRowCount: 5),
            Column(id: "C2", name: "Labels", kind: .text, values: [
                .missing, .text("xabcx"), .text("ABC"), .text("other"), .text("X"), .text("padding")
            ])
        ])
        return Workbook(name: sheet.name, sheets: [sheet])
    }
}
