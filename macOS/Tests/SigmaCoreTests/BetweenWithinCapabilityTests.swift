import XCTest
@testable import SigmaCore

final class BetweenWithinCapabilityTests: XCTestCase {
    func testBetweenWithinDecisionIntervalsAndChartsAfterChangesOfUnits() throws {
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let x = [0, 2, 4, 6, 0, 2, 4, 6].map { Cell.number(Double($0) * unit) }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: x.count,
                                  columns: [Column(id: "C1", name: "X", kind: .numeric, values: x)])
            let limits = "LSPEC \(-5 * unit);\nUSPEC \(11 * unit);\nPOOLED;\nSRMSSD;\nBIASED;"
            let result = try SessionCommands.execute("""
                BWCAPA C1 2;
                \(limits)
                TWOCI;
                SDB C2;
                SDW C3;
                SDT C4;
                CPK C5;
                CPLC C6;
                CPUC C7.
                BWSIXPAC C1 2;
                \(limits)
                TEST 1.
                BWCHART C1 2;
                TEST 1.
                """, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(project, saved)
            // Within variance 2, successive differences give 8 for means, between variance 8 - 2/2.
            let expected = [sqrt(7.0) * unit, sqrt(2.0) * unit, 3 * unit, 8.0 / 9,
                            0.31660742523629487, 1.4752821759005037]
            for (index, v) in expected.enumerated() {
                let col = try XCTUnwrap(saved.workbook.sheets[0].columns.first { $0.id == "C\(index + 2)" })
                XCTAssertEqual(try XCTUnwrap(col.values.first?.number) / v, 1, accuracy: 1e-10)
            }
            // Satterthwaite contributions are 1 and 16/3, with 4 and 3 degrees of freedom.
            XCTAssertEqual(saved.runs.count, 3)
            for report in saved.runs.prefix(2) {
                let model = try XCTUnwrap(report.normalCapability?.within)
                XCTAssertEqual(try XCTUnwrap(model.centered?.estimate), 8.0 / 9, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(model.degreesOfFreedom), 4.121788772597526, accuracy: 1e-12)
            }
            let charts = [saved.runs.first { $0.normalCapability?.sixpack != nil }?.normalCapability?.sixpack?.charts.first,
                          saved.runs.last?.controlCharts?.first]
            for output in charts {
                let chart = try XCTUnwrap(output)
                XCTAssertTrue(chart.signals.isEmpty)
                XCTAssertEqual(try XCTUnwrap(chart.points.first?.limits?.upper) / unit, 3 + 12 / 1.128, accuracy: 1e-12)
            }
        }
    }

    func testBetweenWithinSignalsBeforeRestoringWorksheetOrigin() throws {
        let values: [Double] = Array(repeating: [0.0, 0, 0, 2], count: 9).flatMap { $0 } + [2, 2, 2, 4]
        for origin in [0.0, 0x1p53, -0x1p53] {
            let column = Column(id: "C1", name: "X", kind: .numeric, values: values.map { .number(origin + $0) })
            let sheet = Worksheet(id: 1, name: "Study", rowCount: values.count, columns: [column])
            let result = try SessionCommands.execute("""
                BWSIXPAC C1 4;
                LSPEC \(origin - 10);
                USPEC \(origin + 10);
                TEST 1.
                BWCHART C1 4;
                TEST 1.
                """, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            XCTAssertEqual(saved.runs.first?.normalCapability?.sixpack?.charts.first?.signals.map(\.index), [10])
            XCTAssertEqual(saved.runs.last?.controlCharts?.first?.signals.map(\.index), [10])
        }
    }

    func testMixedMagnitudeBatchesPreserveMedianRangeAndHistoricalCenter() throws {
        for first in [100.0, 1e16, -1e16] {
            let x = [first, first, 0, 2, 1, 3, 2, 4, 3, 5, 4, 6].map(Cell.number)
            let sheet = Worksheet(id: 1, name: "Study", rowCount: x.count,
                                  columns: [Column(id: "C1", name: "X", kind: .numeric, values: x)])
            let result = try SessionCommands.execute("BWCHART C1 2;\nMU 1.5;\nMMR;\nTEST 1.",
                workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let chart = try XCTUnwrap(project.runs.first?.controlCharts?.first)
            XCTAssertEqual(chart.points.compactMap(\.value), [first, 1, 2, 3, 4, 5])
            XCTAssertEqual(chart.signals.map(\.index), [1, 6])
            let limits = try XCTUnwrap(chart.points.first?.limits)
            XCTAssertEqual(limits.center, 1.5)
            XCTAssertEqual(limits.upper, 1.5 + 3 / 0.954, accuracy: 1e-12)
            let between = try XCTUnwrap(project.runs.first?.minitabTables?.last?.rows.first?.first?.number)
            let within = 10 / (6 * 1.128)
            XCTAssertEqual(between, sqrt(1 / pow(0.954, 2) - within * within / 2), accuracy: 1e-12)
        }
    }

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
