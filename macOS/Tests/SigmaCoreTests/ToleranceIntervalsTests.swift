import XCTest
@testable import SigmaCore

final class ToleranceIntervalsTests: XCTestCase {
    func testWeibullFactorsStayInvariantUnderChangesOfUnits() throws {
        for u in [0x1p-510, 1.0, 0x1p510] {
            let v = u + 128 * u.ulp
            let x = [u, v, v, u, v, u, v, v]
            let input = Column(id: "C1", name: "Time", kind: .numeric, values: x.map(Cell.number))
            var settings = ToleranceIntervals.Options()
            settings.distribution = .weibull
            settings.plot = false
            let result = try ToleranceIntervals.fit(input, options: settings)
            // Independent conditional integral in verify.py, three low and five high readings.
            XCTAssertEqual(try XCTUnwrap(result.lowerFactor), 9.2059511513163, accuracy: 5e-12)
            XCTAssertEqual(try XCTUnwrap(result.upperFactor), 3.4628633330437313, accuracy: 5e-12)
            XCTAssertEqual(try XCTUnwrap(result.parametric?.lower) / u, 0.9999999999999343, accuracy: 0x1p-53)
            XCTAssertEqual(try XCTUnwrap(result.parametric?.upper) / u, 1.000000000000058, accuracy: 0x1p-52)
        }
        let sample = Column(id: "C1", name: "Time", kind: .numeric, values: [.number(1), .number(2)])
        var pair = ToleranceIntervals.Options()
        pair.distribution = .weibull
        pair.plot = false
        let tiny = try ToleranceIntervals.fit(sample, options: pair)
        XCTAssertEqual(try XCTUnwrap(tiny.lowerFactor), 164.00697211904404, accuracy: 5e-10)
        XCTAssertEqual(try XCTUnwrap(tiny.upperFactor), 75.0420893831233, accuracy: 5e-10)
    }

    func testToleranceLimitsAndStoredColumnsSurviveChangesOfUnits() throws {
        for scale in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let column = Column(id: "C1", name: "Readings", kind: .numeric,
                                values: (0...4).map { .number(Double($0) * scale) })
            let sheet = Worksheet(id: 1, name: "Limits", rowCount: 5, columns: [column])
            let output = try SessionCommands.execute("""
                TOLINTERVALS C1;
                  SPTLIMITS C2 C3.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, "Scale \(scale)")
            guard output.issue == nil else { continue }
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            let fit = try XCTUnwrap(restored.runs.first?.toleranceIntervals)
            XCTAssertEqual(fit.sigma / scale, sqrt(2.5), accuracy: 1e-12)
            // Independent integration of the conditional chi-square probability for n=5, 95%/95%.
            let radius = 5.076874532059396 * sqrt(2.5)
            let limits = try XCTUnwrap(fit.parametric)
            for (id, value, target) in [("C2", limits.lower, 2 - radius), ("C3", limits.upper, 2 + radius)] {
                let saved = restored.workbook.sheets[0].columns.first { $0.id == id }
                XCTAssertEqual(try XCTUnwrap(saved?.values.first?.number), try XCTUnwrap(value))
                XCTAssertEqual(try XCTUnwrap(value) / scale, target, accuracy: 1e-8)
            }
        }
    }

    func testMPXRetainsToleranceSectionsAndLimits() throws {
        let column = Column(id: "C1", name: "Time", kind: .numeric,
                            values: [.number(1), .missing, .number(2), .number(4), .number(6)])
        var sheet = Worksheet(id: 1, name: "Measurements", rowCount: 5, columns: [column])
        sheet.dataRevision = UUID()
        let result = try SessionCommands.execute("""
            TOLI C1;
              ITYPE -1.
            NNTI C1;
              NOPARA;
              ITYPE 1;
              TTOLINTERVAL;
              GTIPLOT.
            TOLI 12 10 2;
              TSTATISTICS.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("TOLINTERVALS") == true && warning?.contains("NNTINTERVALS") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            for (saved, original) in zip(project.runs, result.reports) {
                XCTAssertEqual(saved.toleranceIntervals, original.toleranceIntervals)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertNil(saved.minitabTables)
                let text = try ResultOutputExport.plainText(saved)
                let report = try XCTUnwrap(original.toleranceIntervals)
                XCTAssertEqual(text.contains("Пропусков"), report.options.sections.contains(.statistics))
                XCTAssertEqual(text.contains("Нижняя граница"), report.options.side == .lower)
                XCTAssertEqual(text.contains("Верхняя граница"), report.options.side == .upper)
                XCTAssertEqual(text.contains("Достигнутое доверие"), report.nonparametric != nil)
            }
        }
    }

    func testToleranceLimitsKeepResidualOfRoundedMean() throws {
        for offset in [1e16, -1e16] {
            let column = Column(id: "C1", name: "X", kind: .numeric,
                                values: [.number(offset), .missing, .number(offset + 2)])
            var options = ToleranceIntervals.Options()
            options.plot = false
            for side in ToleranceIntervals.Side.allCases {
                options.side = side
                let result = try ToleranceIntervals.fit(column, options: options)
                XCTAssertEqual(result.missing, 1)
                XCTAssertEqual(result.sigma, sqrt(2), accuracy: 1e-14)
                let limits = try XCTUnwrap(result.parametric)
                // The exact center is offset + 1. Round only after applying the tolerance factor.
                XCTAssertEqual(limits.lower, side == .upper ? nil : offset - (side == .both ? 50 : 36))
                XCTAssertEqual(limits.upper, side == .lower ? nil : offset + (side == .both ? 52 : 38))
            }
        }
    }

    func testPublishedNormalAndWeibullCommandsStoreLimits() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_TOLERANCE_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/tolerance-intervals"
        func execute(_ sample: String, _ command: String) throws -> SessionCommands.Result {
            let url = URL(fileURLWithPath: directory).appendingPathComponent(sample + ".MWX")
            guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(sample).MWX.") }
            let workbook = try WorkbookReading.read(url)
            return try SessionCommands.execute(command, workbook: workbook, sheetID: workbook.sheets[0].id)
        }

        let bulbs = try execute("LightBulbBurnTime", """
            TOLINTERVALS C1;
              ITYPE -1;
              SPTLIMITS C2;
              SNPTLIMITS C3;
              STFACTOR C4.
            """)
        XCTAssertNil(bulbs.issue)
        guard bulbs.issue == nil else { return }
        XCTAssertEqual(try XCTUnwrap(bulbs.worksheet.columns[1].values.first?.number), 1085.947430684603, accuracy: 1e-6)
        XCTAssertEqual(bulbs.worksheet.columns[2].values.first?.number, 1070.7)
        XCTAssertEqual(try XCTUnwrap(bulbs.worksheet.columns[3].values.first?.number), 1.92653885051, accuracy: 1e-8)
        XCTAssertEqual(try SigmaProject.decode(SigmaProject(workbook: bulbs.workbook, runs: bulbs.reports).encode()).runs, bulbs.reports)

        let pulp = try execute("PulpBrightness", """
            NNTINTERVALS C1;
              WEIBULL;
              PPERCENT 99;
              SPTLIMITS C2 C3;
              SNPTLIMITS C4 C5.
            """)
        XCTAssertNil(pulp.issue)
        guard pulp.issue == nil else { return }
        XCTAssertEqual(try XCTUnwrap(pulp.worksheet.columns[1].values.first?.number), 69.059, accuracy: 0.0006)
        XCTAssertEqual(try XCTUnwrap(pulp.worksheet.columns[2].values.first?.number), 89.684, accuracy: 0.0006)
        XCTAssertEqual(pulp.worksheet.columns[3].values.first?.number, 70.57)
        XCTAssertEqual(pulp.worksheet.columns[4].values.first?.number, 90.05)
    }

    func testNumericalFactorsAndSummaryOutput() throws {
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let summary = try SessionCommands.execute("""
            TOLI 12 10 2;
              PPERCENT .8;
              CONFIDENCE 90;
              TTOLINTERVAL;
              SPTLIMITS C1 C2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(summary.issue)
        let interval = try XCTUnwrap(summary.reports.first?.toleranceIntervals)
        XCTAssertNil(interval.nonparametric)
        XCTAssertTrue(interval.histogram.isEmpty)
        XCTAssertEqual(interval.options.sections, [.interval])
        XCTAssertEqual(try XCTUnwrap(interval.lowerFactor), 1.8851735824950677, accuracy: 2e-8)
        XCTAssertEqual(try XCTUnwrap(summary.worksheet.columns[0].values.first?.number), 6.22965283501, accuracy: 5e-8)
        XCTAssertEqual(try XCTUnwrap(summary.worksheet.columns[1].values.first?.number), 13.77034716499, accuracy: 5e-8)
        XCTAssertEqual(try ToleranceFactors.normal(count: 2, coverage: 0.95, confidence: 0.95, both: true),
                       36.5192146121, accuracy: 2e-7)
        XCTAssertEqual(try ToleranceFactors.normal(count: 2, coverage: 0.95, confidence: 0.999, both: false),
                       1314.31560925108, accuracy: 5e-5)
        XCTAssertEqual(try ToleranceFactors.normal(count: 8, coverage: 0.2, confidence: 0.3, both: false),
                       -1.12705118732, accuracy: 2e-8)
        let factor = try ToleranceFactors.exponential(count: 10, coverage: 0.8, confidence: 0.9, side: .both)
        XCTAssertEqual(try XCTUnwrap(factor.0), 0.05693158748198, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(factor.1), 2.8942356987553, accuracy: 1e-10)
    }

    func testNonnormalChoicesAndAtomicRankStorage() throws {
        let data = [2.4, 5, 3.8, 4.4, 6.4, 9.1, 1.2, 8.4, 0.7, 2.1]
        let column = Column(id: "C1", name: "Time", kind: .numeric, values: data.map(Cell.number) + [.missing])
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: data.count + 1, columns: [column])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        for distribution in ToleranceIntervals.distributions {
            var options = ToleranceIntervals.Options()
            options.distribution = distribution
            let result = try ToleranceIntervals.fit(column, options: options)
            XCTAssertEqual(result.distribution?.distribution, distribution)
            XCTAssertLessThan(try XCTUnwrap(result.parametric?.lower), try XCTUnwrap(result.parametric?.upper))
            XCTAssertEqual(result.count, data.count)
        }
        let duplicate = try SessionCommands.execute("""
            NNTI C1;
              NOPARA;
              SNPTLIMITS C2 C2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(duplicate.issue)
        XCTAssertEqual(duplicate.workbook, workbook)

        let ranks = try SessionCommands.execute("""
            NNTI C1;
              NOPARA;
              GTIPLOT;
              SNPTLIMITS C2 C3.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(ranks.issue)
        let rank = try XCTUnwrap(ranks.reports.first?.toleranceIntervals)
        XCTAssertNil(rank.parametric)
        XCTAssertNil(rank.normalPlot)
        XCTAssertEqual(rank.histogram.map(\.count).reduce(0, +), data.count)
        XCTAssertEqual(rank.nonparametric?.lower, data.min())
        XCTAssertEqual(rank.nonparametric?.upper, data.max())
        XCTAssertLessThan(try XCTUnwrap(rank.nonparametric?.achievedConfidence), 0.95)
    }
}
