import XCTest
@testable import SigmaCore

final class TestPowerTests: XCTestCase {
    func testStandalonePowerMethodsExplainRequiredCommand() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Power")
        for method in ["TONE", "TTWO", "TPAIRED", "ONEVARIANCE", "TWOVARIANCE"] {
            let result = try SessionCommands.execute(method.lowercased() + ".", workbook: book, sheetID: 0)
            XCTAssertTrue(result.issue?.contains("POWER; \(method);") == true, method)
            XCTAssertEqual(result.workbook, book)
            XCTAssertTrue(result.reports.isEmpty)
        }
        for source in ["TONELESS.", "ZONE.", "ONEV.", "TWOVARIANCES."] {
            let result = try SessionCommands.execute(source, workbook: book, sheetID: 0)
            XCTAssertFalse(try XCTUnwrap(result.issue).contains("POWER;"), source)
        }
    }

    func testOneWayANOVAPowerAndSampleSize() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Power")
        let prefix = "POWER;\nONEWAY 4;\nSIGMA 1.64;\n"
        let program = prefix + "SAMPLE 5;\nMAXDIFFERENCE 4;\nGPCURVE;\nNSIZE 6;\nSPOWER C2.\n"
            + prefix + "POWER 0.9;\nMAXDIFFERENCE 4;\nSSAMPLE C3.\n"
            + prefix + "POWER 0.9;\nSAMPLE 5;\nSMAXDIFFERENCE C4."
        let result = try SessionCommands.execute(program, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        guard result.reports.count == 3, result.workbook.sheets[0].columns.count == 4 else {
            return XCTFail("Expected three analyses with stored results")
        }
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(TestPower.curves(in: tables).count, 2)
        let columns = result.workbook.sheets[0].columns
        XCTAssertEqual(try XCTUnwrap(columns[1].values.first?.number), 0.8268596115373471, accuracy: 1e-9)
        XCTAssertEqual(columns[2].sampleNumbers, [6])
        XCTAssertEqual(try XCTUnwrap(columns[3].values.first?.number), 4.424036415201783, accuracy: 1e-9)
        for invalid in ["ONEWAY", "ONEWAY 1", "ONEWAY 2.5", "ONEWAY 4;\nALTERNATIVE 1", "TTWO 4"] {
            let output = try SessionCommands.execute("POWER;\n" + invalid + ";\nSIGMA 1;\nMAXDIFFERENCE 1;\nSAMPLE 5.",
                                                    workbook: book, sheetID: 0)
            XCTAssertNotNil(output.issue)
        }
    }

    func testVariancePowerUnitsMethodsAndInversion() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Variance")
        let one = "POWER;\nONEVARIANCE;\n"
        let two = "POWER;\nTWOVARIANCE;\n"
        let program = one + "STDEV;\nRATIO 0.8;\nSAMPLE 50 100;\nGPCURVE.\n"
            + one + "RATIO 0.64;\nPOWER 0.86515;\nSSAMPLE C2.\n"
            + two + "SAMPLE 50;\nPOWER 0.9;\nSRATIO C3.\n"
            + two + "FTEST;\nRATIO 1.5;\nSAMPLE 50.\n"
            + two + "BONETT 3;\nRATIO 1.5;\nSAMPLE 50.\n"
            + one + "STDEV;\nALTERNATIVE -1;\nRATIO 0.8;\nSAMPLE 50.\n"
            + two + "FTEST;\nALTERNATIVE 1;\nRATIO 1.5;\nSAMPLE 50."
        let result = try SessionCommands.execute(program, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let tables = try result.reports.map { try XCTUnwrap($0.minitabTables) }
        guard tables.count == 7 else { return XCTFail("Expected seven power reports") }
        func value(_ run: Int, _ row: Int, _ column: Int) throws -> Double {
            try XCTUnwrap(tables[run][0].rows[row][column].number)
        }
        XCTAssertEqual(try value(0, 0, 3), 0.539065, accuracy: 5e-7)
        XCTAssertEqual(try value(0, 1, 3), 0.865153, accuracy: 5e-7)
        XCTAssertEqual(TestPower.curves(in: tables[0]).count, 2)
        XCTAssertEqual(result.workbook.sheets[0].columns[1].sampleNumbers, [100])
        XCTAssertEqual(try value(2, 0, 0), 2.83320, accuracy: 5e-6)
        XCTAssertEqual(try value(2, 1, 0), 0.35296, accuracy: 5e-6)
        XCTAssertEqual(try value(3, 0, 3), 0.28796543788099843, accuracy: 1e-9)
        XCTAssertEqual(try value(4, 0, 3), 0.2875674554927281, accuracy: 1e-9)
        XCTAssertEqual(try value(5, 0, 3), 0.6779834548655719, accuracy: 1e-9)
        XCTAssertEqual(try value(6, 0, 3), 0.40495578897830864, accuracy: 1e-9)
        for invalid in ["BONETT 0.9", "FTEST;\nLEVENE", "SIGMA 2"] {
            let rejected = try SessionCommands.execute(two + invalid + ";\nRATIO 2;\nSAMPLE 50.", workbook: book, sheetID: 0)
            XCTAssertNotNil(rejected.issue)
        }
    }

    func testPoissonRatePowerAndExposure() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Rates")
        let one = "POWER;\nONERATE;\nRNULL 15;\nALTERNATIVE -1;\n"
        let two = "POWER;\nTWORATE;\nRBASELINE 35;\n"
        let unequal = "POWER;\nTWORATE;\nRBASELINE 15;\nALTERNATIVE -1;\nLENGTH 2 3;\n"
        let program = one + "RCOMPARE 13;\nSAMPLE 25 30;\nSPOWER C2.\n"
            + two + "RCOMPARE 32 38;\nPOWER 0.9;\nGPCURVE;\nSSAMPLE C3.\n"
            + unequal + "RCOMPARE 13;\nSAMPLE 30.\n"
            + unequal + "POWER 0.9408288633336394;\nSAMPLE 30;\nSCOMPARE C4.\n"
            + two + "SAMPLE 86;\nPOWER 0.9."
        let result = try SessionCommands.execute(program, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 5)
        let tables = try result.reports.map { try XCTUnwrap($0.minitabTables) }
        let storage = result.workbook.sheets[0].columns
        for (cell, expected) in zip(storage[1].sampleNumbers, [0.842947, 0.898200]) {
            XCTAssertEqual(try XCTUnwrap(cell), expected, accuracy: 5e-7)
        }
        XCTAssertEqual(storage[2].sampleNumbers, [79, 86])
        XCTAssertEqual(TestPower.curves(in: tables[1]).count, 2)
        XCTAssertEqual(try XCTUnwrap(tables[2].first?.rows.first?[3].number), 0.9408288633336394, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(storage[3].values.first?.number), 13, accuracy: 1e-10)
        let solved = tables[4][0].rows.compactMap { $0[0].number }
        XCTAssertTrue(solved.contains { $0 < 35 })
        XCTAssertTrue(solved.contains { $0 > 35 })
        for invalid in ["LENGTH 0", "LENGTH 1 2", "RCOMPARE 0"] {
            let output = try SessionCommands.execute(one + invalid + ";\nSAMPLE 30;\nPOWER 0.8.", workbook: book, sheetID: 0)
            XCTAssertNotNil(output.issue)
        }
    }

    func testOneProportionPublishedValuesAndInverseCalculations() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Power")
        let prefix = "POWER;\nPONE;\nPNULL 0.065;\n"
        let program = prefix + "PCOMPARE 0.045 0.085;\nSAMPLE 500 1000;\nSPOWER C2;\nGPCURVE.\n"
            + prefix + "PCOMPARE 0.045;\nPOWER 0.8;\nALTERNATIVE -1.\n"
            + prefix + "SAMPLE 1025;\nPOWER 0.8001010858854649;\nALTERNATIVE 1.\n"
            + prefix + "SAMPLE 1000;\nPOWER 0.8."
        let result = try SessionCommands.execute(program, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 4)
        let stored = try XCTUnwrap(result.workbook.sheets.first?.columns.last?.sampleNumbers)
        XCTAssertEqual(stored.count, 4)
        for (power, expected) in zip(stored, [0.431131, 0.764259, 0.449114, 0.703796]) {
            XCTAssertEqual(try XCTUnwrap(power), expected, accuracy: 5e-7)
        }
        let tables = try result.reports.map { try XCTUnwrap($0.minitabTables) }
        XCTAssertEqual(TestPower.curves(in: tables[0]).count, 2)
        XCTAssertEqual(tables[1][0].rows.first?[1].number, 841)
        XCTAssertEqual(try XCTUnwrap(tables[2][0].rows.first?[0].number), 0.085, accuracy: 1e-10)
        let effects = tables[3][0].rows.compactMap { $0[0].number }
        XCTAssertTrue(effects.contains { $0 < 0.065 })
        XCTAssertTrue(effects.contains { $0 > 0.065 })
        let wrong = try SessionCommands.execute("POWER;\nPONE;\nPBASELINE 0.1;\nPCOMPARE 0.2;\nSAMPLE 50.",
                                                workbook: book, sheetID: 0)
        XCTAssertNotNil(wrong.issue)
    }

    func testOneSamplePublishedPowerAndMinimumSize() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Power")
        for (command, sigma, difference, size, expected) in [("ZONE", 2.6, 1.5, 32, 0.903816),
                                                              ("TONE", 150, 100, 26, 0.904254)] {
            let prefix = "POWER;\n\(command);\nSIGMA \(sigma);\n"
            let program = prefix + "DIFFERENCE \(difference);\nPOWER 0.9;\nGPCURVE;\nSSAMPLE C2.\n"
                + prefix + "DIFFERENCE \(difference);\nSAMPLE \(size - 1).\n"
                + prefix + "SAMPLE \(size);\nPOWER \(expected);\nALTERNATIVE -1."
            let result = try SessionCommands.execute(program, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.count, 3)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            let first = try XCTUnwrap(tables.first?.rows.first)
            XCTAssertEqual(first[1].number, Double(size))
            XCTAssertEqual(try XCTUnwrap(first[3].number), expected, accuracy: 5e-7)
            XCTAssertEqual(result.workbook.sheets[0].columns.last?.sampleNumbers, [Double(size)])
            XCTAssertEqual(TestPower.curves(in: tables).first?.name, "n = \(size)")
            let prior = try XCTUnwrap(result.reports.dropFirst().first?.minitabTables?.first?.rows.first?.last?.number)
            XCTAssertLessThan(prior, 0.9)
            let left = try XCTUnwrap(result.reports.last?.minitabTables?.first?.rows.first)
            XCTAssertLessThan(try XCTUnwrap(left[0].number), 0)
            XCTAssertEqual(try XCTUnwrap(left[3].number), expected, accuracy: 1e-9)
        }
    }

    func testGeneralFactorialPowerUsesLargestFactorAndModelOrder() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Factorial")
        func table(_ input: String) throws -> [[Cell]] {
            let result = try SessionCommands.execute("POWER;\nFDESIGN;\n" + input + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows)
        }
        let blocked = try table("NLEVELS 3 3;\nSIGMA 0.15;\nFITB;\nPOWER 0.9;\nMAXDIFFERENCE 0.4")
        XCTAssertEqual(blocked.first?[1].number, 2)
        XCTAssertEqual(blocked.first?[2].number, 18)
        XCTAssertEqual(try XCTUnwrap(blocked.first?.last?.number), 0.930521, accuracy: 5e-7)
        let base = "NLEVELS 4 3 3;\nSIGMA 1.8;\nREPS 1 3;\n"
        let reduced = try table(base + "TORDER 2;\nPOWER 0.9")
        XCTAssertEqual(reduced.count, 2)
        for (row, expected) in zip(reduced, [3.77758, 1.88781]) {
            XCTAssertEqual(try XCTUnwrap(row.last?.number), expected, accuracy: 5e-6)
        }
        let saturated = try table(base + "TORDER 3;\nMAXDIFFERENCE 2")
        XCTAssertEqual(saturated.count, 1)
        XCTAssertEqual(try XCTUnwrap(saturated.first?.last?.number), 0.930642, accuracy: 5e-7)
    }

    func testFactorialDesignPowerAndInversePlanning() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "DOE")
        for (model, cornerCount, expected) in [("FFDESIGN 5 8;\nOMIT 2", 8, [0.229128, 0.533156, 0.735391, 0.858431]),
                                              ("PBDESIGN 10 12", 12, [0.272032, 0.720550, 0.894838, 0.963485])] {
            func run(_ clauses: String) throws -> [[Cell]] {
                let command = "POWER;\n" + model + ";\nFITC;\nSIGMA 4.5;\n" + clauses + "."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNil(result.issue)
                return try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows)
            }
            let rows = try run("REPS 1:4;\nEFFECT 5;\nCPBLOCK 3")
            XCTAssertEqual(rows.count, 4)
            for (i,row) in rows.enumerated() {
                XCTAssertEqual(row[3].number, Double((i + 1) * cornerCount + 3))
                XCTAssertEqual(try XCTUnwrap(row.last?.number), expected[i], accuracy: 5e-7)
            }
            let p = try XCTUnwrap(rows[1].last?.number)
            let reps = try run("POWER \(p - 1e-8);\nEFFECT 5;\nCPBLOCK 3")
            XCTAssertEqual(reps.first?[2].number, 2)
            let centers = try run("POWER \(p - 1e-8);\nEFFECT 5;\nREPS 2")
            XCTAssertEqual(centers.first?[0].number, 3)
            let effect = try run("POWER \(p);\nCPBLOCK 3;\nREPS 2")
            XCTAssertEqual(try XCTUnwrap(effect.first?[1].number), 5, accuracy: 1e-8)
        }
    }

    func testGreenBeltSampleSizesAndWorksheetStorage() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Green Belt")
        let program = """
        POWER;
          TTWO;
          SIGMA 3;
          DIFFERENCE 1;
          POWER 0.8 0.9 0.95;
          SSAMPLE C2.
        POWER;
          TPAIRED;
          SIGMA 2;
          DIFFERENCE 1;
          POWER 0.8 0.9 0.95.
        POWER;
          PTWO;
          PBASELINE 0.45;
          PCOMPARE 0.55;
          POWER 0.8.
        """
        let result = try SessionCommands.execute(program, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let tables = try result.reports.map { try XCTUnwrap($0.minitabTables?.first) }
        XCTAssertEqual(tables.map { $0.rows.compactMap { $0[1].number } }, [[143, 191, 235], [34, 44, 54], [392]])
        let storage = try XCTUnwrap(result.workbook.sheets.first?.columns.first { $0.id == "C2" })
        XCTAssertEqual(storage.sampleNumbers, [143, 191, 235])
        let achieved = try XCTUnwrap(tables.last?.rows.first?.last?.number)
        XCTAssertEqual(achieved, 0.8007410170008556, accuracy: 1e-10)
    }

    func testVendorPowerAndDetectableProportions() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Power")
        let program = """
        POWER;
          TPAIRED;
          SIGMA 5;
          DIFFERENCE 3;
          SAMPLE 10 20 50.
        POWER;
          PTWO;
          PBASELINE 0.6;
          SAMPLE 1000;
          POWER 0.9;
          GPCURVE.
        """
        let result = try SessionCommands.execute(program, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let paired = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        for (row, expected) in zip(paired.rows, [0.395918, 0.721005, 0.986031]) {
            XCTAssertEqual(try XCTUnwrap(row.last?.number), expected, accuracy: 5.1e-7)
        }
        let proportions = try XCTUnwrap(result.reports.last?.minitabTables)
        let outcomes = try XCTUnwrap(proportions.first)
        XCTAssertEqual(outcomes.rows.count, 2)
        XCTAssertEqual(try XCTUnwrap(outcomes.rows.first?.first?.number), 0.669724, accuracy: 5.1e-7)
        XCTAssertEqual(try XCTUnwrap(outcomes.rows.last?.first?.number), 0.528190, accuracy: 5.1e-7)
        XCTAssertEqual(proportions.count, 2)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: file)
        let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.last?.minitabTables)
        let curve = try XCTUnwrap(TestPower.curves(in: restored).first)
        XCTAssertEqual(curve.name, "n = 1000")
        XCTAssertTrue(curve.points.contains { abs($0.power - 0.9) < 1e-10 })
        XCTAssertTrue(curve.points.contains { $0.effect == 0.6 && $0.power == 0.05 })
    }

    func testLeftSidedDifferenceAndInvalidInputs() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Power")
        let result = try SessionCommands.execute("POWER;\nTPAIRED;\nSIGMA 2;\nALTERNATIVE -1;\nSAMPLE 20;\nPOWER 0.8.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let row = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows.first)
        XCTAssertEqual(try XCTUnwrap(row.first?.number), -1.1538340026767402, accuracy: 1e-9)
        let invalid = try SessionCommands.execute("POWER;\nTPAIRED;\nSIGMA 2;\nALTERNATIVE -1;\nSAMPLE 20;\nDIFFERENCE 1.",
                                                  workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }
}
