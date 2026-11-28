import XCTest
@testable import SigmaCore

final class BetweenWithinCapabilityTests: XCTestCase {
    func testFilmThicknessPublishedCapability() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_BWCAPA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/between-within-capability"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FilmThickness.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide FilmThickness.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let result = try SessionCommands.execute("""
            BWCAPA C1 C2;
              LSPEC 47;
              USPEC 53;
              TARGET 50;
              TWOCI;
              SDB C3;
              SDW C4;
              SDT C5;
              SDO C6;
              CP C7;
              CPK C8;
              PPK C9;
              EPTW C10;
              CPLC C11;
              CPUC C12.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(try value("C3", result), 0.685488, accuracy: 0.000001)
        XCTAssertEqual(try value("C4", result), 0.406080, accuracy: 0.000001)
        XCTAssertEqual(try value("C5", result), 0.79674, accuracy: 0.000005)
        XCTAssertEqual(try value("C6", result), 0.838488, accuracy: 0.000001)
        XCTAssertEqual(try value("C7", result), 1.26, accuracy: 0.005)
        XCTAssertEqual(try value("C8", result), 1.21, accuracy: 0.005)
        XCTAssertEqual(try value("C9", result), 1.15, accuracy: 0.005)
        XCTAssertEqual(try value("C10", result), 193.92, accuracy: 0.005)
        XCTAssertLessThan(try value("C11", result), try value("C7", result))
        XCTAssertGreaterThan(try value("C12", result), try value("C7", result))
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testMajoritySizeAndIndependentSigmaMethods() throws {
        let values = [9.0, 11, 100, 100, 100, 19, 21, 22, 24]
        let labels = ["A", "A", "B", "B", "B", "C", "C", "A", "A"]
        let sheet = Worksheet(id: 1, name: "Unequal", rowCount: values.count, columns: [
            Column(id: "C1", name: "Value", kind: .numeric, values: values.map(Cell.number)),
            Column(id: "C2", name: "Batch", kind: .text, values: labels.map(Cell.text))
        ])
        let result = try SessionCommands.execute("""
            BWCAPA C1 C2;
              LSPEC 5;
              USPEC 110;
              POOLED;
              SRMSSD;
              BIASED;
              SDB C3;
              SDW C4;
              SDT C5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        let withinVariance = 6.0 / 5
        let betweenVariance = (100.0 + 9) / 4 - withinVariance / 2
        XCTAssertEqual(try value("C3", result), sqrt(betweenVariance), accuracy: 1e-10)
        XCTAssertEqual(try value("C4", result), sqrt(withinVariance), accuracy: 1e-10)
        XCTAssertEqual(try value("C5", result), sqrt(withinVariance + betweenVariance), accuracy: 1e-10)
    }

    func testRowSubgroupsHistoryAndBoxCoxStorage() throws {
        let sheet = Worksheet(id: 1, name: "Rows", rowCount: 3, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [.number(2), .number(4), .number(8)]),
            Column(id: "C2", name: "B", kind: .numeric, values: [.number(3), .number(6), .number(10)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let historical = try SessionCommands.execute("""
            BWCAPA;
              RSUBS C1-C2;
              USPEC 12;
              WITHIN;
              MU 5;
              BSIGMA 2;
              WSIGMA 1.5;
              SDT C3;
              CPK C4;
              CCPK C5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(historical.issue)
        XCTAssertEqual(try value("C3", historical), 2.5, accuracy: 1e-12)
        XCTAssertEqual(try value("C4", historical), (12.0 - 5) / 7.5, accuracy: 1e-12)
        XCTAssertEqual(try value("C5", historical), (12.0 - 5.5) / 7.5, accuracy: 1e-12)
        XCTAssertNil(historical.reports.first?.normalCapability?.overall)
        let boxCox = try SessionCommands.execute("""
            BWCAPA;
              RSUBS C1-C2;
              LSPEC 1;
              USPEC 12;
              BOXCOX 0;
              TSDB C3;
              TSDW C4;
              TSDT C5;
              TUSL C6.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(boxCox.issue)
        XCTAssertEqual(try value("C5", boxCox), hypot(try value("C3", boxCox), try value("C4", boxCox)), accuracy: 1e-12)
        XCTAssertEqual(try value("C6", boxCox), log(12), accuracy: 1e-12)
    }

    func testRejectsSubgroupsWithNoMajorityBeforeWorksheetStorage() throws {
        let sheet = Worksheet(id: 1, name: "Groups", rowCount: 5, columns: [
            Column(id: "C1", name: "Value", kind: .numeric, values: (1...5).map { .number(Double($0)) }),
            Column(id: "C2", name: "Group", kind: .text, values: ["A", "A", "B", "B", "B"].map(Cell.text))
        ])
        let result = try SessionCommands.execute("""
            BWCAPA C1 C2;
              USPEC 7;
              SDT C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertTrue(result.issue?.contains("больше половины подгрупп") ?? false)
        XCTAssertTrue(result.reports.isEmpty)
        XCTAssertEqual(result.worksheet, sheet)
    }

    private func value(_ id: String, _ result: SessionCommands.Result) throws -> Double {
        try XCTUnwrap(result.worksheet.columns.first { $0.id == id }?.sampleNumbers.first ?? nil)
    }
}
