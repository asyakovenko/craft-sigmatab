import XCTest
@testable import SigmaCore

final class SessionExecTests: XCTestCase {
    private func withExecFile(_ check: (URL, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("example.MTB")
        try check(directory, url)
    }

    func testNestedExecIdentifiesInnerFileAndSubcommandLine() throws {
        try withExecFile { directory, url in
            let book = try DelimitedWorkbook.read(Data("A\n1\n2\n3".utf8), name: "Data")
            try "EXECUTE 'inner.MTB'.".write(to: url, atomically: true, encoding: .utf8)
            let inner = directory.appendingPathComponent("inner.MTB")
            try "\nDESCRIBE C1;\n\nBY.".write(to: inner, atomically: true, encoding: .utf8)
            let result = try SessionCommands.execute("EXECUTE 'example.MTB'.", workbook: book,
                                                     sheetID: 0, execDirectory: directory)
            let issue = try XCTUnwrap(result.issue)
            XCTAssertTrue(issue.hasPrefix("inner.MTB, строка 4."), issue)
            XCTAssertTrue(issue.contains("BY"), issue)
            XCTAssertTrue(result.reports.isEmpty)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testSessionBriefAcrossCallsAndExecPreservesGraphsAndNotes() throws {
        try withExecFile { directory, url in
            let book = try DelimitedWorkbook.read(Data("A\n1\n2\n3\n4\n5".utf8), name: "Data")
            let first = try SessionCommands.execute("LET K1 = 0\nBRIEF K1.\nLET K1 = 2", workbook: book, sheetID: 0)
            XCTAssertNil(first.issue)
            XCTAssertEqual(first.history.map(\.text).filter { $0.hasPrefix("BRIEF") }, ["BRIEF 0."])
            try "PRINT C1.\nDESCRIBE C1.\nNOTE kept\nWRITE 10 20.".write(to: url, atomically: true, encoding: .utf8)
            let result = try SessionCommands.execute("EXECUTE 'example.MTB'.\nDESCRIBE C1;\nGHISTOGRAM.\nBRIEF 2.\nPRINT C1.",
                                                     workbook: first.workbook, sheetID: 0, precedingHistory: first.history,
                                                     execDirectory: directory)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.compactMap(\.minitabOutputText), [["kept"], ["10\t20"]])
            XCTAssertEqual(result.reports.count, 4)
            XCTAssertEqual(result.reports.compactMap(\.minitabGraphs).flatMap { $0 }.count, 1)
            XCTAssertEqual(result.reports.last?.minitabTables?.first?.headers, ["A"])
            for command in ["BRIEF.", "BRIEF -1.", "BRIEF 1.5.", "BRIEF 5.", "BRIEF 2 3.", "BRIEF 1;\nSTORE."] {
                let invalid = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNotNil(invalid.issue, command)
                XCTAssertTrue(invalid.history.isEmpty)
            }
        }
    }

    func testOutfileSessionAppendStopAndReplace() throws {
        try withExecFile { directory, _ in
            let book = try DelimitedWorkbook.read(Data("A\n1\n2".utf8), name: "Data")
            let first = try SessionCommands.execute("NOTE before\nLET K1 = \"sales\"\nOUTFILE K1.\nPRINT C1.",
                                                    workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertNil(first.issue)
            let url = try XCTUnwrap(first.outputFile)
            XCTAssertEqual(url.lastPathComponent, "sales.LIS")
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            try XCTUnwrap(first.worksheetExports.first).write()
            let initial = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(initial.contains("before"))
            XCTAssertTrue(initial.contains("A\n1\n2"))
            let next = try SessionCommands.execute("WRITE 10 20.\nNOOUTFILE.\nNOTE after", workbook: first.workbook,
                                                   sheetID: 0, execDirectory: directory, outputFile: url)
            XCTAssertNil(next.issue)
            XCTAssertNil(next.outputFile)
            try XCTUnwrap(next.worksheetExports.first).write()
            let appended = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(appended.hasPrefix(initial))
            XCTAssertTrue(appended.hasSuffix("10\t20\n"))
            XCTAssertFalse(appended.contains("after"))
            let last = try SessionCommands.execute("OUTFILE 'sales';\nREPLACE.\nNOTE new\nNOOUTFILE.",
                                                   workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertNil(last.issue)
            try XCTUnwrap(last.worksheetExports.first).write()
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Data\nПримечание\nnew\n")
        }
    }

    func testOutfileErrorsPreserveDataAndEarlierOutput() throws {
        try withExecFile { directory, _ in
            let book = try DelimitedWorkbook.read(Data("A\n1".utf8), name: "Data")
            for bad in ["OUTFILE '../x'.", "OUTFILE 'x.mtb'.", "OUTFILE 'x';\nREPLACE 2.", "NOOUTFILE K1."] {
                let r = try SessionCommands.execute(bad, workbook: book, sheetID: 0, execDirectory: directory)
                XCTAssertNotNil(r.issue, bad)
                XCTAssertTrue(r.worksheetExports.isEmpty)
            }
            let partial = try SessionCommands.execute("OUTFILE 'x.txt'.\nNOTE kept\nBOGUS.",
                                                      workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertNotNil(partial.issue)
            let file = try XCTUnwrap(partial.worksheetExports.first)
            XCTAssertTrue(String(decoding: file.data, as: UTF8.self).contains("kept"))
            let original = Data([0, 255, 1])
            try original.write(to: file.destination)
            XCTAssertThrowsError(try file.write())
            XCTAssertEqual(try Data(contentsOf: file.destination), original)
            try FileManager.default.removeItem(at: file.destination)
            try FileManager.default.createSymbolicLink(at: file.destination, withDestinationURL: directory.appendingPathComponent("absent"))
            XCTAssertThrowsError(try file.write())
        }
    }

    func testWriteScientificAndGeneralFieldsRoundTrip() throws {
        let book = Workbook(name: "Numeric", sheets: [Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])])
        let examples: [(String, String, String, Double)] = [
            ("E11.6", "123.456", "1.23456E+02", 123.456),
            ("E11,6", "123,456", "1,23456E+02", 123.456),
            ("E11", "-1", "-1.0000E+00", -1),
            ("E12.6", "-123.456", "-1.23456E+02", -123.456),
            ("E12.6", "1E+100", "1.00000E+100", 1e100),
            ("E13.6", "-1E-100", "-1.00000E-100", -1e-100),
            ("G7", "123.456", "123.456", 123.456),
            ("G7", "2", "2.00000", 2),
            ("G7", "-1", "-1.0000", -1),
            ("G7", "0.00123", "0.00123", 0.00123),
            ("G7,3", "10", "   10,0", 10),
            ("G7.3", "2", "   2.00", 2)
        ]
        for (field, input, expected, number) in examples {
            let format = "FORMAT (\(field))."
            let written = try SessionCommands.execute("WRITE \(input);\n" + format, workbook: book, sheetID: 0)
            XCTAssertNil(written.issue, field)
            let line = try XCTUnwrap(written.reports.first?.minitabOutputText?.first, field)
            XCTAssertEqual(line, expected, field)
            let read = try SessionCommands.execute("READ C1;\n\(format)\n\(line)\nEND.", workbook: book, sheetID: 0)
            XCTAssertNil(read.issue, field)
            XCTAssertEqual(read.worksheet.columns.first?.values, [.number(number)], field)
        }
        XCTAssertEqual(try FixedWidthReadFormat("(E11.6,G7)").write([.missing, .missing]), "          *      *")
        XCTAssertEqual(try FixedWidthReadFormat("(F7,2I5)").write([.number(1), .number(2), .number(3)]), "      1    2    3")
        for (field, value) in [("E11.6", -123.456), ("E11.6", 1e100), ("G7", -123.456), ("G6", 123.456)] {
            XCTAssertThrowsError(try FixedWidthReadFormat("(\(field))").write([.number(value)]))
        }
    }

    func testWriteFixedFieldsRoundTripAndNoReplace() throws {
        try withExecFile { directory, _ in
            let book = try DelimitedWorkbook.read(Data("A,B\n1,2\n2,10".utf8), name: "Data")
            let command = "WRITE C1 C2;\nFILE 'sample';\nNOREPLACE;\nFORMAT (2I5)."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, book)
            let export = try XCTUnwrap(result.worksheetExports.first)
            XCTAssertEqual(export.destination.lastPathComponent, "sample.DAT")
            XCTAssertEqual(String(decoding: export.data, as: UTF8.self), "    1    2\n    2   10\n")
            try Data("keep".utf8).write(to: export.destination)
            XCTAssertThrowsError(try export.write())
            XCTAssertEqual(try Data(contentsOf: export.destination), Data("keep".utf8))
            XCTAssertNotNil(try SessionCommands.execute(command, workbook: book, sheetID: 0, execDirectory: directory).issue)
            try FileManager.default.removeItem(at: export.destination)
            try export.write()
            let read = try SessionCommands.execute("READ C3 C4;\nFILE 'sample.DAT';\nFORMAT (2I5).",
                                                   workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertNil(read.issue)
            XCTAssertEqual(read.worksheet.columns.count, 4)
            XCTAssertEqual(read.worksheet.columns.suffix(2).map(\.values), result.worksheet.columns.map(\.values))
        }
    }

    func testWriteTabSubsetNamesAndConstantDestination() throws {
        try withExecFile { directory, _ in
            let book = try DelimitedWorkbook.read(Data("A,B,C\n1,first,10\n2,second,20\n,,30".utf8), name: "Data")
            let command = "LET K1 = \"выбор\"\nWRITE C2 C1;\nFILE K1;\nTAB"
            for names in [true, false] {
                let result = try SessionCommands.execute(command + (names ? "." : ";\nNONAMES."),
                                                         workbook: book, sheetID: 0, execDirectory: directory)
                XCTAssertNil(result.issue)
                let file = try XCTUnwrap(result.worksheetExports.first)
                XCTAssertEqual(file.destination.lastPathComponent, "выбор.DAT")
                let body = "first\t1.0\r\nsecond\t2.0\r\n"
                XCTAssertEqual(String(decoding: file.data, as: UTF8.self), (names ? "B\tA\r\n" : "") + body)
            }
            for bad in ["WRITE C1;\nFILE 'x';\nNONAMES.", "WRITE C1;\nFILE 'x';\nTAB;\nFORMAT (I3).",
                        "WRITE C1 C3;\nFILE 'x'.", "WRITE C1;\nTAB.", "WRITE C1;\nFILE 'x';\nTAB;\nTAB.",
                        "LET K1 = \"../x\"\nWRITE C1;\nFILE K1."] {
                let result = try SessionCommands.execute(bad, workbook: book, sheetID: 0, execDirectory: directory)
                XCTAssertNotNil(result.issue, bad)
                XCTAssertTrue(result.worksheetExports.isEmpty)
            }
        }
    }

    func testWriteTextEncodingsRoundTripAndRejectLoss() throws {
        try withExecFile { directory, _ in
            let book = try DelimitedWorkbook.read(Data("City\nОмск\nТула".utf8), name: "Data")
            for mode in ["TEXT", "UTEXT"] {
                let command = "WRITE C1;\nFILE 'cities';\n\(mode);\nFORMAT (A4)."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 0, execDirectory: directory)
                XCTAssertNil(result.issue)
                let file = try XCTUnwrap(result.worksheetExports.first)
                XCTAssertTrue(file.data.starts(with: mode == "TEXT" ? [0xCE, 0xEC] : [0xFF, 0xFE, 0x1E, 0x04]))
                try file.write()
                let read = try SessionCommands.execute("READ C2;\nFILE 'cities.DAT';\nFORMAT (A4).",
                                                       workbook: book, sheetID: 0, execDirectory: directory)
                XCTAssertNil(read.issue)
                XCTAssertEqual(read.worksheet.columns.count, 2)
                XCTAssertEqual(read.worksheet.columns.last?.values, [.text("Омск"), .text("Тула")])
            }
            let url = directory.appendingPathComponent("cities.DAT")
            let original = try Data(contentsOf: url)
            let other = try DelimitedWorkbook.read(Data("City\n東京".utf8), name: "Data")
            for clause in ["TEXT", "TAB;\nTEXT", "TEXT;\nUTEXT"] {
                let failed = try SessionCommands.execute("WRITE C1;\nFILE 'cities';\n\(clause).",
                                                         workbook: other, sheetID: 0, execDirectory: directory)
                XCTAssertNotNil(failed.issue)
                XCTAssertTrue(failed.worksheetExports.isEmpty)
                XCTAssertEqual(try Data(contentsOf: url), original)
            }
            try original.dropLast().write(to: url)
            let broken = try SessionCommands.execute("READ C2;\nFILE 'cities.DAT';\nFORMAT (A4).",
                                                     workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertNotNil(broken.issue)
            XCTAssertEqual(broken.workbook, book)
        }
    }

    func testWriteDisplayAndRejectOverflow() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n11,11\n22,22\n,33".utf8), name: "Data")
        let result = try SessionCommands.execute("WRITE C1 42 C2.\nWRITE 10 20 30.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.first?.minitabOutputText, ["42\t11\t11", "*\t22\t22", "*\t*\t33", "* NOTE * Column lengths not equal."])
        XCTAssertEqual(result.reports.last?.minitabOutputText, ["10\t20\t30"])
        XCTAssertEqual(try FixedWidthReadFormat("(A3,1X,F6.2)").write([.text("ab"), .number(1.5)]), "ab    1.50")
        let textBook = try DelimitedWorkbook.read(Data("Label\nTwo words\nOther".utf8), name: "Text")
        let display = try SessionCommands.execute("WRITE C1.", workbook: textBook, sheetID: 0)
        XCTAssertEqual(display.reports.first?.minitabOutputText, ["Two words", "Other"])
        for bad in ["WRITE C1;\nFORMAT (I1).", "WRITE C1;\nFORMAT (2I5).", "WRITE C1;\nNOREPLACE."] {
            let rejected = try SessionCommands.execute(bad, workbook: book, sheetID: 0)
            XCTAssertNotNil(rejected.issue)
            XCTAssertTrue(rejected.reports.isEmpty && rejected.worksheetExports.isEmpty)
            XCTAssertEqual(rejected.workbook, book)
        }
    }

    func testExecChartOverridesStayLocalAcrossFileBoundary() throws {
        try withExecFile { directory, url in
            let book = try DelimitedWorkbook.read(Data("Count\n2\n4\n8\n6\n10".utf8), name: "Defects")
            try """
            DEFTEST 1 3.
            CCHART C1;
              TEST 1;
              DEFTEST 1 1.
            CCHART C1;
              TEST 1.
            """.write(to: url, atomically: true, encoding: .utf8)
            let result = try SessionCommands.execute("DEFTEST 1 1.\nEXECUTE 'example.MTB'.\nCCHART C1.",
                                                     workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, book)
            let charts = try result.reports.map { try XCTUnwrap($0.controlCharts?.first) }
            XCTAssertEqual(charts.map { $0.signals.map(\.index) }, [[1, 5], [], []])
            for (index, chart) in charts.enumerated() {
                let limits = try XCTUnwrap(chart.points.first?.limits)
                let width = index == 0 ? 1.0 : 3.0
                XCTAssertEqual(limits.upper, 6 + width * sqrt(6), accuracy: 1e-10)
                XCTAssertEqual(limits.lower, max(0, 6 - width * sqrt(6)), accuracy: 1e-10)
            }
        }
    }

    func testExecRangeChartReportsInvalidDEFTESTOnExactPhysicalLine() throws {
        try withExecFile { directory, url in
            let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4".utf8), name: "Exec")
            try "\nRCHART C1 2;\n\nDEFTEST 5 1.".write(to: url, atomically: true, encoding: .utf8)
            let result = try SessionCommands.execute("EXECUTE 'example.MTB'.",
                                                     workbook: book, sheetID: 0, execDirectory: directory)
            XCTAssertEqual(result.issue, "example.MTB, строка 4. Проверьте подкоманду DEFTEST карты RCHART.")
            XCTAssertTrue(result.reports.isEmpty)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testMacroRequestsExplainExecLimitWithoutRunningTheBody() throws {
        try withExecFile { directory, url in
            let book = try DelimitedWorkbook.read(Data("X\n1\n2\n".utf8), name: "Exec")
            for header in ["MACRO", "gmacro"] {
                try "\(header)\nDEMO\nLET C1 = C1 + 1\nENDMACRO".write(to: url, atomically: true, encoding: .utf8)
                for command in ["EXECUTE 'example.MTB'.", "EXECUTE 'example.MAC'.", "%demo."] {
                    let result = try SessionCommands.execute(command, workbook: book, sheetID: 0, execDirectory: directory)
                    XCTAssertTrue(result.issue?.contains("Макросы Minitab") == true, command)
                    XCTAssertTrue(result.issue?.contains("сценарий .MTB") == true, command)
                    XCTAssertEqual(result.workbook, book)
                    XCTAssertTrue(result.reports.isEmpty)
                }
            }
        }
    }

    func testExternalCommandsStopExecAtTheNamedLine() throws {
        try withExecFile { directory, url in
            let book = try DelimitedWorkbook.read(Data("X\n1\n2".utf8), name: "Exec")
            for verb in ["PYSC", "RSCR", "XPPOINT", "XWORD"] {
                try "\n\(verb) 'example'.\nLET C1 = C1 + 1.".write(to: url, atomically: true, encoding: .utf8)
                let result = try SessionCommands.execute("EXECUTE 'example.MTB'.", workbook: book,
                                                         sheetID: 0, execDirectory: directory)
                let issue = try XCTUnwrap(result.issue)
                XCTAssertTrue(issue.hasPrefix("example.MTB, строка 2. Команда \(verb) недоступна."), issue)
                XCTAssertEqual(result.workbook, book)
                XCTAssertTrue(result.reports.isEmpty && result.graphExports.isEmpty && result.worksheetExports.isEmpty)
            }
        }
    }

    func testUnavailableDesignMacrosStopExecBeforeFollowingEdit() throws {
        try withExecFile { directory, url in
            let book = try DelimitedWorkbook.read(Data("X\n1\n2".utf8), name: "Exec")
            for name in ["%CONTPROC", "%FORM"] {
                try "\n\(name).\nLET C1 = C1 + 1.".write(to: url, atomically: true, encoding: .utf8)
                let result = try SessionCommands.execute("EXECUTE 'example.MTB'.", workbook: book,
                                                         sheetID: 0, execDirectory: directory)
                let issue = try XCTUnwrap(result.issue)
                XCTAssertTrue(issue.hasPrefix("example.MTB, строка 2."), issue)
                XCTAssertTrue(issue.contains("Макросы Minitab"), issue)
                XCTAssertEqual(result.workbook, book)
                XCTAssertTrue(result.reports.isEmpty)
            }
        }
    }

    func testLegacyAndUTF8ExecText() throws {
        try withExecFile { directory, url in
            try Data([0xEF, 0xBB, 0xBF] + Array("NOTE Тест.".utf8)).write(to: url)
            XCTAssertEqual(try SessionExec.read("example.MTB", relativeTo: directory).1, "NOTE Тест.")
            try Data([0x4E, 0x4F, 0x54, 0x45, 0x20, 0xE9, 0x2E, 0x1A]).write(to: url)
            XCTAssertEqual(try SessionExec.read("example", relativeTo: directory).1, "NOTE é.")
        }
    }

    func testRejectsInvalidPathsEmbeddedNULAndOversizeExec() throws {
        try withExecFile { directory, url in
            try Data("NOTE a.\0NOTE b.".utf8).write(to: url)
            XCTAssertThrowsError(try SessionExec.read("example", relativeTo: directory))
            try Data("NOTE a.".utf8).write(to: url)
            let other = directory.appendingPathComponent("example.txt")
            try Data("NOTE a.".utf8).write(to: other)
            for path in ["", "example.txt", "example.MTB\0.txt", "missing"] {
                XCTAssertThrowsError(try SessionExec.read(path, relativeTo: directory), path)
            }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.truncate(atOffset: UInt64(WorkbookReading.maxFile + 1))
            XCTAssertThrowsError(try SessionExec.read("example", relativeTo: directory)) { error in
                guard case SigmaError.invalid(let message) = error else { return XCTFail("Unexpected error: \(error)") }
                XCTAssertTrue(message.contains("32 МиБ"))
            }
        }
    }

    func testUTF16ExecRejectsPartialCodeUnitBeforeInterpretation() throws {
        try withExecFile { directory, url in
            let text = "NOTE Проверка."
            for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
                var data = try XCTUnwrap(("\u{FEFF}" + text + "\u{1A}").data(using: encoding))
                try data.write(to: url)
                XCTAssertEqual(try SessionExec.read("example", relativeTo: directory).1, text)
                data.removeLast()
                try data.write(to: url)
                XCTAssertThrowsError(try SessionExec.read("example", relativeTo: directory))
            }
        }
    }
}
