import XCTest
@testable import SigmaCore

final class NonnormalCapabilityTests: XCTestCase {
    func testSixpackMeanSignalsUseUnroundedGrandMean() throws {
        let x = 1e12
        let offsets = [3, -1, 3, -2, -2, -2, 0, 3, -1, -3, 1, -2, 5, 2, 5]
        let column = Column(id: "C1", name: "X", kind: .numeric,
                            values: offsets.map { .number(x + Double($0) * x.ulp) })
        let sheet = Worksheet(id: 1, name: "Groups", rowCount: offsets.count, columns: [column])
        // In ulps the grand mean is 9/15. R-bar puts the UCL below 4,
        // whereas S-bar puts the LCL below -2. Neither limit is an integer.
        for chart in ["CCRBAR", "CCSSBAR"] {
            let output = try SessionCommands.execute("NNSIXPACK C1 3;\nLNORMAL;\nLSPEC \(x);\nBIASED;\n\(chart).",
                                                     workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
            let points = try XCTUnwrap(saved.runs.first?.nonnormalCapability?.sixpack?.charts.first?.points)
            XCTAssertEqual(points[1].tests, [], chart)
            XCTAssertEqual(points[4].tests, [1], chart)
        }
    }

    func testSixpackIndividualsUseBothUnroundedTails() throws {
        let x = 1e12
        for offset in [-7, -6, 6, 7] {
            let offsets = [-1, 0, 1, -1, 0, 1, -1, 0, 1, -1, 1, offset]
            let column = Column(id: "C1", name: "X", kind: .numeric,
                                values: offsets.map { .number(x + Double($0) * x.ulp) })
            let sheet = Worksheet(id: 1, name: "Readings", rowCount: offsets.count, columns: [column])
            let output = try SessionCommands.execute("NNSIXPACK C1 1;\nLNORMAL;\nLSPEC \(x).",
                                                     workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
            let last = try XCTUnwrap(saved.runs.first?.nonnormalCapability?.sixpack?.charts.first?.points.last)
            // At ±7 ulps the reading is outside by 0.116865 ulp; ±6 are inside.
            XCTAssertEqual(last.tests, abs(offset) == 7 ? [1] : [], "\(offset)")
        }
    }

    func testNarrowLocationFamiliesKeepTailsAndCapabilityAfterReopening() throws {
        // MLE in centered units. Both the Z and percentile indices are below
        // one even when the displayed model percentile equals the limit.
        let cases: [(String, Int, Double, Double, Double)] = [
            ("LOGISTIC", -9, 0.00139487233296082, 0.996667754466264, 0.995032242328583),
            ("LLOGISTIC", -9, 0.00139487233296082, 0.996667754466264, 0.995032242328583),
            ("LEXTREMEVALUE", 12, 0.00143800762913979, 0.993562708817478, 0.989860872008505),
            ("SEXTREMEVALUE", -9, 0.0181026019714935, 0.698205100279387, 0.582652708426379)
        ]
        for x in [1.0, 1e15] {
            let offsets = [-1, 0, 1, -1, 0, 1, -1, 0, 1, 5, 6, 7]
            let column = Column(id: "C1", name: "X", kind: .numeric,
                                values: offsets.map { .number(x + Double($0) * x.ulp) })
            let sheet = Worksheet(id: 1, name: "Process", rowCount: offsets.count, columns: [column])
            let book = Workbook(name: sheet.name, sheets: [sheet])
            for (name, distance, tail, z, iso) in cases {
                let limit = x + Double(distance) * x.ulp
                let side = distance < 0 ? "LSPEC" : "USPEC"
                for method in ["MTBINDEX", "ISOINDEX"] {
                    let script = "NNCAPA C1;\n\(name);\n\(method);\n\(side) \(limit);\nPPK C2."
                    let result = try SessionCommands.execute(script, workbook: book, sheetID: 1)
                    XCTAssertNil(result.issue, name)
                    let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
                    let fit = try XCTUnwrap(saved.runs.first?.nonnormalCapability, name)
                    let prob = try fit.distribution.tails(limit)
                    XCTAssertEqual(distance < 0 ? prob.lower : prob.upper, tail, accuracy: 1e-12, name)
                    let ppk = try XCTUnwrap(fit.ppk)
                    XCTAssertEqual(ppk, method == "MTBINDEX" ? z : iso, accuracy: 1e-10, name)
                    XCTAssertLessThan(ppk, 1, name)
                    XCTAssertEqual(saved.workbook.sheets[0].columns.last?.values.first?.number, ppk)
                }
            }
        }
    }

    func testLocationResidualValidatesFamilyAndMagnitude() throws {
        typealias Fit = CapabilityDistribution.Fit
        let tiny = 1.0.ulp / 2
        XCTAssertTrue(Fit(.logistic, [1, 1], locationResidual: tiny).valid)
        XCTAssertFalse(Fit(.lognormal, [1, 1], locationResidual: tiny).valid)
        XCTAssertFalse(Fit(.smallestExtreme, [1, 1], locationResidual: .nan).valid)
        XCTAssertFalse(Fit(.largestExtreme, [1, 1], locationResidual: 1).valid)
        let legacy = #"{"distribution":"LOGISTIC","parameters":[1,1]}"#
        let model = try JSONDecoder().decode(Fit.self, from: Data(legacy.utf8))
        XCTAssertTrue(model.valid)
        XCTAssertEqual(try model.tails(1).lower, 0.5)
    }

    func testCapabilityIndicesSurviveUnderflowingTails() throws {
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [0.5, 1, 2, 4].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Extreme tails", rowCount: 4, columns: [column])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        // Invert the log probability, not the rounded zero in the PPM table.
        let cases: [(String, String, Double, Double)] = [
            ("LEXTREMEVALUE", "LSPEC -7", 46.730490381281, 46.730490381281),
            ("SEXTREMEVALUE", "USPEC 7", 46.730490381281, 46.730490381281),
            ("LNORMAL", "LSPEC \(exp(-40.0))", 40, 40),
            ("LOGISTIC", "LSPEC -800;\nUSPEC 800", 39.88469483825668, 39.867323187926644)
        ]
        for (name, spec, z, bench) in cases {
            let cmd = "NNCAPA C1;\n\(name);\nHPARAMETERS 0 1;\n\(spec);\n"
            let result = try SessionCommands.execute(cmd + "PPK C2.\n" + cmd + "ZBENCH;\nPP C3.",
                                                     workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let fit = try XCTUnwrap(saved.runs.first?.nonnormalCapability)
            XCTAssertEqual(fit.expected.total, 0)
            XCTAssertEqual(try XCTUnwrap(fit.ppk), z / 3, accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(fit.zBench), bench, accuracy: 1e-10)
            let columns = saved.workbook.sheets[0].columns
            XCTAssertEqual(columns[1].values[0].number, fit.ppk)
            XCTAssertEqual(columns[2].values[0].number, fit.zBench)
        }
    }

    func testLognormalKeepsNarrowTailAndIndexOnReopening() throws {
        let x = 10.0, limit = x - 7 * x.ulp
        let offsets = [-1, 0, 1, -1, 0, 1, -1, 0, 1, 5, 6, 7]
        let column = Column(id: "C1", name: "X", kind: .numeric,
                            values: offsets.map { .number(x + Double($0) * x.ulp) })
        let sheet = Worksheet(id: 1, name: "Process", rowCount: offsets.count, columns: [column])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        // MLE uses n, the distribution-identification route uses n-1.
        for command in ["NNCAPA C1", "NNSIXPACK C1 3", "ATCAPA C1 3"] {
            let store = command.hasPrefix("NNSIXPACK") ? "" : ";\nPPK C2"
            let output = try SessionCommands.execute("\(command);\nLNORMAL;\nLSPEC \(limit)\(store).",
                                                     workbook: workbook, sheetID: 1)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            let report = try XCTUnwrap(saved.runs.first)
            let fit: NonnormalCapability.Result
            if case .nonnormal(let selected) = report.automatedCapability?.analysis { fit = selected }
            else { fit = try XCTUnwrap(report.nonnormalCapability) }
            let adjusted = command.hasPrefix("ATCAPA")
            let expected = adjusted ? 0.9960909865234252 : 1.0403831043155787
            let tail = adjusted ? 0.001402794314963563 : 0.0009007333426381904
            XCTAssertEqual(try XCTUnwrap(fit.ppk), expected, accuracy: 1e-12, command)
            XCTAssertEqual(try fit.distribution.tails(limit).lower, tail, accuracy: 1e-14, command)
            XCTAssertEqual(try XCTUnwrap(fit.expected.lower), tail, accuracy: 1e-14, command)
            if !store.isEmpty {
                XCTAssertEqual(try XCTUnwrap(saved.workbook.sheets[0].columns[1].values[0].number),
                               expected, accuracy: 1e-12, command)
            }
        }
    }

    func testLognormalISOIndicesUseUnroundedPercentileDistances() throws {
        let step = Double.ulpOfOne
        let offsets = [-1, 0, 1, -1, 0, 1, -1, 0, 1, 5, 6, 7]
        let column = Column(id: "C1", name: "X", kind: .numeric,
                            values: offsets.map { .number(1 + Double($0) * step) })
        let sheet = Worksheet(id: 1, name: "ISO", rowCount: offsets.count, columns: [column])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        for command in ["NNCAPA C1", "ATCAPA C1 3"] {
            let output = try SessionCommands.execute("""
                \(command);
                  LNORMAL;
                  ISOINDEX;
                  LSPEC \(1 - 7 * step);
                  USPEC \(1 + 9 * step).
                """, workbook: workbook, sheetID: 1)
            XCTAssertNil(output.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
            let report = try XCTUnwrap(saved.runs.first)
            let fit: NonnormalCapability.Result
            if case .nonnormal(let selected) = report.automatedCapability?.analysis { fit = selected }
            else { fit = try XCTUnwrap(report.nonnormalCapability) }
            let adjusted = command.hasPrefix("ATCAPA")
            // Ratios formed with exp(μ ± 3σ) before rounding the percentiles.
            XCTAssertEqual(try XCTUnwrap(fit.ppl), adjusted ? 0.9960909865234253 : 1.040383104315579, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(fit.ppu), adjusted ? 0.878903811638315 : 0.9179850920431564, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(fit.pp), adjusted ? 0.9374973990808702 : 0.9791840981793676, accuracy: 1e-12)
        }
    }

    func testLognormalKeepsLegacyLocationsAndRejectsInvalidOffsets() throws {
        let legacy = #"{"distribution":"LNORMAL","parameters":[0,1]}"#
        let model = try JSONDecoder().decode(CapabilityDistribution.Fit.self, from: Data(legacy.utf8))
        XCTAssertTrue(model.valid)
        XCTAssertEqual(try model.tails(1).lower, 0.5)
        typealias Fit = CapabilityDistribution.Fit
        for bad in [Fit.LogCenter(origin: 0, offset: 0), .init(origin: 2, offset: 0),
                    .init(origin: 1, offset: -1), .init(origin: 1, offset: .infinity)] {
            XCTAssertFalse(Fit(.lognormal, [0, 1], logCenter: bad).valid)
        }
        XCTAssertFalse(Fit(.gamma, [1, 1], logCenter: .init(origin: 1, offset: 0)).valid)
    }

    func testWeibullTailAndDensitySurviveRoundingAndReopening() throws {
        for u in [0x1p-510, 1.0, 0x1p510] {
            let x = [u, u.nextUp, u.nextUp, u, u.nextUp, u, u.nextUp, u.nextUp]
            let input = Column(id: "C1", name: "Time", kind: .numeric, values: x.map(Cell.number))
            let result = try NonnormalCapability.fit([input], options: .init(lower: u))
            let restored = try JSONDecoder().decode(NonnormalCapability.Result.self, from: JSONEncoder().encode(result))
            let model = restored.distribution
            XCTAssertEqual(restored, result)
            XCTAssertEqual(try XCTUnwrap(restored.expected.lower), 0.0807904645752365, accuracy: 5e-13)
            XCTAssertEqual(try model.tails(u).upper, 0.9192095354247635, accuracy: 5e-13)
            XCTAssertEqual(model.density(u) * u / 1.0155150235693561e15, 1, accuracy: 5e-12)
            XCTAssertEqual(try model.quantile(0.25), u)
            XCTAssertEqual(try model.quantile(0.5), u.nextUp)
            let historical = CapabilityDistribution.Fit(.weibull, [0x1p52, u])
            XCTAssertEqual(try historical.tails(u - u.ulp).lower, 0.3077993724446536, accuracy: 5e-13)
        }
    }

    func testWeibullScaleCorrectionAcceptsLegacyModelsAndRejectsBadMetadata() throws {
        let json = #"{"distribution":"WEIBULL","parameters":[2,1]}"#
        let legacy = try JSONDecoder().decode(CapabilityDistribution.Fit.self, from: Data(json.utf8))
        XCTAssertEqual(legacy, CapabilityDistribution.Fit(.weibull, [2, 1]))
        XCTAssertThrowsError(try legacy.tails(.nan))
        XCTAssertEqual(try legacy.tails(.infinity).lower, 1)
        XCTAssertEqual(try legacy.tails(1).lower, -expm1(-1.0), accuracy: 1e-14)
        XCTAssertFalse(CapabilityDistribution.Fit(.weibull, [2, 1], weibullScaleResidual: 1).valid)
        XCTAssertFalse(CapabilityDistribution.Fit(.gamma, [2, 1], weibullScaleResidual: 1e-17).valid)
    }

    func testMPXRetainsCapabilityLimitsIntervalsAndSixpack() throws {
        let values = [1.0, 3, 5, 2, 6, 8, 1, 3, 4, 9, 3, 10].map(Cell.number)
        let sheet = Worksheet(id: 1, name: "Lots", rowCount: values.count,
                              columns: [Column(id: "C1", name: "Time", kind: .numeric, values: values)])
        let result = try SessionCommands.execute("""
            NPCAPA C1;
              LSPEC 1;
              ONECI;
              CONFIDENCE 90;
              PERCENT;
              CAIAGVDA;
              MPERFORMANCE;
              NOCHART.
            NNCAPA C1;
              EXPONENTIAL;
              LSPEC 0;
              LBOUND 1;
              USPEC 8;
              ZBENCH.
            NNSIXPACK C1 1;
              WEIBULL;
              USPEC 8.
            """, workbook: Workbook(name: "Lots", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("NNCAPA") == true && warning?.contains("NNSIXPACK") == true)
            XCTAssertFalse(warning?.contains("NPCAPA") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            for (saved, original) in zip(project.runs, result.reports) {
                XCTAssertEqual(saved.nonparametricCapability, original.nonparametricCapability)
                XCTAssertEqual(saved.nonnormalCapability, original.nonnormalCapability)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertNil(saved.minitabTables)
                let text = try ResultOutputExport.plainText(saved)
                if original.nonparametricCapability != nil {
                    XCTAssertTrue(text.contains("Pnmk"))
                    XCTAssertTrue(text.contains("Верхняя 90%"))
                    XCTAssertFalse(text.contains("Нижняя 90%"))
                } else if original.nonnormalCapability?.sixpack != nil {
                    XCTAssertTrue(text.contains("AD") && text.contains("Ppk"))
                } else {
                    XCTAssertTrue(text.contains("Z.Bench") && text.contains("LSL (граница)"))
                }
            }
        }
    }

    func testFittedPercentileReadoutUsesOriginalUnitsAndRestoredCurves() throws {
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: 4, columns: [
            Column(id: "C1", name: "Time", kind: .numeric, values: [2, 4, 8, 16].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            PPLOT C1;
              LNORMAL.
            PPLOT C1;
              TEXPONENTIAL;
              HPARAMETERS 4 1.
            PPLOT C1;
              TEXPONENTIAL;
              HPARAMETERS 4 1;
              UATHRESHOLD.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reports = try WorkbookReading.openProject(url).runs
        XCTAssertEqual(reports.count, 3)
        for (index, report) in reports.enumerated() {
            let plot = try XCTUnwrap(report.minitabTables.flatMap(GroupedProbabilityPlot.init))
            let group = try XCTUnwrap(plot.groups.first)
            let score = plot.distribution.score(0.5)
            let curve = plot.curve(for: group, scores: -3...3)
            let target = try XCTUnwrap(plot.fittedPercentile(at: score, in: group, along: curve))
            let expected = index == 0 ? sqrt(32) : 1 + 4 * log(2)
            XCTAssertEqual(target.measurement, expected, accuracy: 1e-10)
            XCTAssertEqual(target.probability, 0.5, accuracy: 1e-12)
            XCTAssertEqual(target.position, log(expected - (index == 1 ? 1 : 0)), accuracy: 1e-10)
            if index == 0 {
                let margin = 1.95996398454 * group.fit.scale / 2
                let interval = try XCTUnwrap(target.interval)
                XCTAssertEqual(interval.lowerBound, expected * exp(-margin), accuracy: 1e-9)
                XCTAssertEqual(interval.upperBound, expected * exp(margin), accuracy: 1e-9)
            } else {
                XCTAssertNil(target.interval)
            }
            XCTAssertNil(plot.fittedPercentile(at: .infinity, in: group, along: curve))
        }
    }

    func testProbabilityPlotPositionsKeepTiedRanksAndRestoreProjects() throws {
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: 3, columns: [
            Column(id: "C1", name: "Time", kind: .numeric, values: [4, 1, 2].map(Cell.number)),
            Column(id: "C2", name: "Count", kind: .numeric, values: [1, 2, 1].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let positions: [(String, [Double])] = [
            ("MEDRANK", [0.7 / 4.4, 1.7 / 4.4, 2.7 / 4.4, 3.7 / 4.4]),
            ("HJ", [0.2, 0.4, 0.6, 0.8]),
            ("MKM", [0.125, 0.375, 0.625, 0.875]),
            ("KM", [0.25, 0.5, 0.75, 0.975])
        ]
        let commands = ["NORMAL", "TEXPONENTIAL"].flatMap { distribution in
            positions.map { "PPLOT C1;\n\(distribution);\nFREQUENCY C2;\n\($0.0)" +
                (distribution == "TEXPONENTIAL" ? ";\nHPARAMETERS 4 0.5;\nUATHRESHOLD." : ".") }
        }
        let outcome = try SessionCommands.execute(commands.joined(separator: "\n"), workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, commands.count)
        let plots = try outcome.reports.map { try XCTUnwrap($0.minitabTables.flatMap(GroupedProbabilityPlot.init)) }
        for (index, plot) in plots.enumerated() {
            let position = index % positions.count
            let fit = plot.groups[0].fit
            let baseline = plots[index - position].groups[0].fit
            XCTAssertEqual(plot.position, ReliabilityDistributionID.Position.allCases[position])
            XCTAssertEqual(fit.points.map(\.id), [0, 1, 2, 3])
            XCTAssertEqual(fit.points[0].value, fit.points[1].value)
            XCTAssertEqual(fit.parameters, baseline.parameters)
            XCTAssertEqual(fit.statistic, baseline.statistic)
            XCTAssertEqual(fit.pValue, baseline.pValue)
            for (point, expected) in zip(fit.points, positions[position].1) {
                XCTAssertEqual(plot.distribution.probability(point.score), expected, accuracy: 1e-9)
            }
        }
        let invalid = try SessionCommands.execute("PPLOT C1;\nHJ;\nKM.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let saved = try WorkbookReading.openProject(url)
        XCTAssertEqual(saved.runs.map(\.minitabTables), project.runs.map(\.minitabTables))
        let restored = try saved.runs.map { try XCTUnwrap($0.minitabTables.flatMap(GroupedProbabilityPlot.init)) }
        for run in saved.runs {
            let table = try XCTUnwrap(run.minitabTables?.first { $0.section == "PPLOT · Точки" })
            XCTAssertEqual(table.rows.map { $0.last?.number }, [2, 2, 3, 1])
        }
        XCTAssertEqual(restored.map(\.position), plots.map(\.position))
        XCTAssertEqual(restored.map { $0.groups[0].sourceRows }, plots.map { $0.groups[0].sourceRows })
        let legacy = try XCTUnwrap(saved.runs.first?.minitabTables).map { table in
            guard table.section == "PPLOT · Точки" else { return table }
            return MinitabProjectTable(section: table.section, title: table.title,
                                       headers: Array(table.headers.dropLast()), rows: table.rows.map { Array($0.dropLast()) })
        }
        let legacyGroup = try XCTUnwrap(GroupedProbabilityPlot(tables: legacy)?.groups.first)
        XCTAssertEqual(legacyGroup.fit, restored[0].groups[0].fit)
        XCTAssertTrue(legacyGroup.sourceRows.isEmpty)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testProbabilityPlotIncludesAllRanksAndKeepsOriginalWorksheetRows() throws {
        let rows = 601
        let measurements = Column(id: "C1", name: "Time", kind: .numeric,
                                  values: (1...rows).reversed().map { .number(Double($0)) })
        let frequencies = Column(id: "C2", name: "Count", kind: .numeric,
                                  values: Array(repeating: .number(2), count: rows))
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: rows, columns: [measurements, frequencies])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("PPLOT C1.\nPPLOT C1;\nEXPONENTIAL;\nFREQUENCY C2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: workbook, runs: result.reports)
        let native = try SigmaProject.decode(project.encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.count, 2)
        for (index, run) in reopened.runs.enumerated() {
            let frequency = index + 1
            let count = rows * frequency
            let group = try XCTUnwrap(run.minitabTables.flatMap(GroupedProbabilityPlot.init)?.groups.first)
            XCTAssertEqual(group.fit.points.count, count)
            XCTAssertEqual(group.sourceRows.count, count)
            for (rank, point) in group.fit.points.enumerated() {
                XCTAssertEqual(point.id, rank)
                XCTAssertEqual(group.sourceRows[rank], rows - rank / frequency)
            }
        }

        let previous = try XCTUnwrap(native.runs.first?.minitabTables).map { table in
            guard table.section == "PPLOT · Точки" else { return table }
            let points = (0..<600).map { table.rows[$0 * (rows - 1) / 599] }
            return MinitabProjectTable(section: table.section, title: table.title, headers: table.headers, rows: points)
        }
        let previousGroup = try XCTUnwrap(GroupedProbabilityPlot(tables: previous)?.groups.first)
        XCTAssertEqual(previousGroup.fit.points.count, 600)
        XCTAssertEqual(previousGroup.sourceRows[rows - 1], 1)
    }

    func testProbabilityPlotHistoricalParametersAndConditionalFitsRestoreMPX() throws {
        let sample: [Double] = [1, 2, 3, 4, 8, 13]
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: sample.count, columns: [
            Column(id: "C1", name: "Time", kind: .numeric, values: sample.map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            PPLOT C1;
              NORMAL;
              HPARAMETERS 6 3;
              PTILES 50.
            PPLOT C1;
              NORMAL;
              HPARAMETERS '*' 7;
              PTILES 50.
            PPLOT C1;
              TWEIBULL;
              HPARAMETERS 2 * 0.5;
              UATHRESHOLD;
              PTILES 50.
            PPLOT C1;
              TEXPONENTIAL;
              HPARAMETERS 4 0.5;
              PTILES 50.
            PPLOT C1;
              LOGISTIC;
              HPARAMETERS * 2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 5)
        let plots = try outcome.reports.map { try XCTUnwrap($0.minitabTables.flatMap(GroupedProbabilityPlot.init)) }
        guard plots.count == 5 else { return }
        let fixed = plots[0].groups[0].fit, normal = plots[1].groups[0].fit
        XCTAssertEqual(fixed.parameters, [6, 3])
        XCTAssertEqual(try XCTUnwrap(fixed.statistic), 1.43478394728, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(fixed.pValue), 0.25 + (1.43478394728 - 1.248) / (1.610 - 1.248) * (0.15 - 0.25), accuracy: 1e-9)
        XCTAssertNil(plots[0].confidence)
        XCTAssertEqual(plots[0].percentileLines.first?.measurement, 6)
        XCTAssertEqual(try XCTUnwrap(normal.firstParameter), 31 / 6, accuracy: 1e-10)
        XCTAssertEqual(normal.scale, 7)
        XCTAssertEqual(try XCTUnwrap(normal.statistic), 0.53272555522, accuracy: 1e-9)
        XCTAssertEqual(normal.pValue, 0.25)
        XCTAssertEqual(normal.pBound, .lower)
        let bound = try XCTUnwrap(plots[1].curve(for: plots[1].groups[0], scores: -2...2).first { $0.lower != nil })
        XCTAssertEqual(bound.value - (try XCTUnwrap(bound.lower)), 1.95996398454 * 7 / sqrt(6), accuracy: 1e-8)
        let weibull = plots[2].groups[0].fit
        XCTAssertTrue(plots[2].unadjustedX)
        XCTAssertEqual(weibull.firstParameter, 2)
        XCTAssertEqual(weibull.threshold, 0.5)
        XCTAssertEqual(weibull.scale, 6.23832242407, accuracy: 1e-9)
        XCTAssertEqual(plots[3].groups[0].fit.parameters, [4, 0.5])
        XCTAssertEqual(try XCTUnwrap(plots[3].percentileLines.first?.measurement), 0.5 + 4 * log(2), accuracy: 1e-9)
        let logistic = plots[4].groups[0].fit
        XCTAssertEqual(try XCTUnwrap(logistic.firstParameter), 4.42782767360, accuracy: 1e-8)
        XCTAssertEqual(logistic.scale, 2)
        XCTAssertEqual(try XCTUnwrap(logistic.statistic), 0.51418702440, accuracy: 1e-8)
        XCTAssertEqual(logistic.pValue, 0.25)
        XCTAssertEqual(logistic.pBound, .lower)
        let invalid = try SessionCommands.execute("PPLOT C1;\nNORMAL;\nHPARAMETERS 4 -1.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let saved = try WorkbookReading.openProject(url)
        XCTAssertEqual(saved.runs.map(\.minitabTables), project.runs.map(\.minitabTables))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testUnadjustedProbabilityPlotKeepsFitAndSelectsScaleFromAllRows() throws {
        let data: [Double] = [1, 2, 3, 4, 8, 25]
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: data.count, columns: [
            Column(id: "C1", name: "Positive", kind: .numeric, values: data.map(Cell.number)),
            Column(id: "C2", name: "Signed", kind: .numeric, values: data.map { .number($0 - 2) })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            PPLOT C1;
              TEXPONENTIAL;
              PTILES 50.
            PPLOT C1;
              TEXPONENTIAL;
              UATHRESHOLD;
              PTILES 50.
            PPLOT C1 C2;
              TEXPONENTIAL;
              UATHRESHOLD;
              OVERLAY;
              PTILES 50.
            PPLOT C1;
              TEXPONENTIAL;
              UATHRESHOLD;
              PTILES 4;
              DVALUE.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 4)
        let plots = try outcome.reports.map { try XCTUnwrap($0.minitabTables.flatMap(GroupedProbabilityPlot.init)) }
        guard plots.count == 4 else { return }
        let (adjusted, positive, mixed, inverse) = (plots[0], plots[1], plots[2], plots[3])
        XCTAssertEqual(plots.map(\.unadjustedX), [false, true, true, true])
        XCTAssertEqual(plots.map(\.logarithmicX), [true, true, false, true])
        let adjustedFit = try XCTUnwrap(adjusted.groups.first?.fit)
        let positiveFit = try XCTUnwrap(positive.groups.first?.fit)
        let threshold = try XCTUnwrap(adjustedFit.threshold)
        XCTAssertEqual(positiveFit.parameters, adjustedFit.parameters)
        XCTAssertEqual(positiveFit.statistic, adjustedFit.statistic)
        XCTAssertEqual(positive.percentileLines.first?.measurement, adjusted.percentileLines.first?.measurement)
        XCTAssertEqual(try XCTUnwrap(adjustedFit.points.first?.value), log(1 - threshold), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(positiveFit.points.first?.value), 0, accuracy: 1e-10)
        XCTAssertEqual(mixed.groups.map { $0.fit.points.first?.value }, [1, -1])
        let adjustedCurve = adjusted.curve(for: adjusted.groups[0], scores: -4...1)
        let positiveCurve = positive.curve(for: positive.groups[0], scores: -4...1)
        let comparable = try XCTUnwrap(positiveCurve.first { $0.score > -0.5 })
        let old = try XCTUnwrap(adjustedCurve.first { $0.score == comparable.score })
        XCTAssertEqual(comparable.value, log(threshold + exp(old.value)), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(comparable.upper), log(threshold + exp(try XCTUnwrap(old.upper))), accuracy: 1e-10)
        XCTAssertLessThan(positiveCurve.count, adjustedCurve.count)
        let inverseLine = try XCTUnwrap(inverse.percentileLines.first)
        XCTAssertEqual(inverseLine.measurement, 4)
        XCTAssertEqual(inverseLine.score, log((4 - threshold) / adjustedFit.scale), accuracy: 1e-10)
        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let saved = try WorkbookReading.openProject(url)
        XCTAssertEqual(saved.runs.map(\.minitabTables), project.runs.map(\.minitabTables))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testGammaProbabilityPlotCalibratesADWithHistoricalParameters() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_DCAPA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/individual-distribution-identification"
        let sample = URL(fileURLWithPath: folder).appendingPathComponent("CalciumContent.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide CalciumContent.MWX.") }
        let workbook = try WorkbookReading.read(sample)
        let outcome = try SessionCommands.execute("""
            PPLOT C1;
              TGAMMA;
              HPARAMETERS 3.5 * 44.
            PPLOT C1;
              TGAMMA;
              HPARAMETERS 1.5 * 46.
            PPLOT C1;
              TGAMMA;
              HPARAMETERS 2 * 45.
            PPLOT C1;
              GAMMA;
              HPARAMETERS 351 *.
            PPLOT C1;
              TGAMMA;
              HPARAMETERS * * 45.88376.
            PPLOT C1;
              TGAMMA.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 6)
        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reports = try WorkbookReading.openProject(url).runs
        let fits = try reports.map {
            try XCTUnwrap($0.minitabTables.flatMap(GroupedProbabilityPlot.init)?.groups.first?.fit)
        }
        guard fits.count == 6 else { return }
        XCTAssertEqual(try XCTUnwrap(fits[0].statistic), 1.012805309, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(fits[0].pValue), 0.084042954, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(fits[1].pValue), 0.027721714, accuracy: 1e-8)
        XCTAssertEqual(fits.dropFirst(2).prefix(3).map(\.pValue), [0.01, 0.10, 0.25])
        XCTAssertEqual(fits.map(\.pBound), [nil, nil, .upper, .lower, .lower, nil])
        XCTAssertNil(fits[5].pValue)
    }

    func testGammaProbabilityPlotTransformsEachShapeAndRestoresMPX() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_DCAPA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/individual-distribution-identification"
        let sample = URL(fileURLWithPath: folder).appendingPathComponent("CalciumContent.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide CalciumContent.MWX.") }
        let data = try WorkbookReading.read(sample).sheets[0].columns[0].sampleNumbers.compactMap { $0 }
        let sheet = Worksheet(id: 1, name: "Calcium", rowCount: data.count, columns: [
            Column(id: "C1", name: "Original", kind: .numeric, values: data.map(Cell.number)),
            Column(id: "C2", name: "Offset -40", kind: .numeric, values: data.map { .number($0 - 40) }),
            Column(id: "C3", name: "Offset -100", kind: .numeric, values: data.map { .number($0 - 100) })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            PPLOT C1 C2;
              GAMMA;
              OVERLAY;
              PTILES 50.
            PPLOT C3;
              TGAMMA;
              PTILES -50;
              DVALUE.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 2)
        let gamma = try XCTUnwrap(outcome.reports.first?.minitabTables.flatMap(GroupedProbabilityPlot.init))
        let shifted = try XCTUnwrap(outcome.reports.last?.minitabTables.flatMap(GroupedProbabilityPlot.init))
        let first = try XCTUnwrap(gamma.groups.first?.fit)
        let second = try XCTUnwrap(gamma.groups.last?.fit)
        XCTAssertEqual(try XCTUnwrap(first.firstParameter), 351.04420611, accuracy: 1e-6)
        XCTAssertEqual(first.scale, 0.144659843736, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(first.statistic), 0.70195140015, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(first.pValue), 0.071, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(first.points.first?.value), log(46.8), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(first.points.first?.score), 5.74012808018, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(second.points.first?.score), 2.16343001887, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(gamma.percentileLines.first?.measurement), 50.7337882005, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(gamma.percentileLines.last?.measurement), 10.5619428419, accuracy: 1e-8)
        let fit = try XCTUnwrap(shifted.groups.first?.fit)
        let threshold = try XCTUnwrap(fit.threshold)
        XCTAssertEqual(try XCTUnwrap(fit.firstParameter), 2.99218, accuracy: 0.000005)
        XCTAssertEqual(fit.scale, 1.63698, accuracy: 0.000005)
        XCTAssertEqual(threshold, 45.88376 - 100, accuracy: 0.000005)
        XCTAssertEqual(try XCTUnwrap(fit.statistic), 0.268, accuracy: 0.0005)
        XCTAssertNil(fit.pValue)
        XCTAssertEqual(try XCTUnwrap(fit.points.first?.value), log(-53.2 - threshold), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(fit.points.first?.score), -0.7124502820, accuracy: 1e-8)
        let line = try XCTUnwrap(shifted.percentileLines.first)
        XCTAssertEqual(line.measurement, -50)
        XCTAssertEqual(line.score, log((-50 - threshold) / fit.scale), accuracy: 1e-10)
        for report in outcome.reports {
            let curve = try XCTUnwrap(report.minitabTables?.first { $0.section == "PPLOT · Подгонка" })
            XCTAssertTrue(curve.rows.allSatisfy { $0[3].number != nil && $0[4].number != nil })
        }
        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        XCTAssertEqual(restored.runs.map(\.minitabTables), project.runs.map(\.minitabTables))
        XCTAssertTrue(restored.runs.allSatisfy { $0.minitabTables.flatMap(GroupedProbabilityPlot.init) != nil })
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testShiftedProbabilityPlotsMatchPublishedCalciumFitsAndRestoreMPX() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_DCAPA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/individual-distribution-identification"
        let sample = URL(fileURLWithPath: folder).appendingPathComponent("CalciumContent.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide CalciumContent.MWX.") }
        let data = try WorkbookReading.read(sample).sheets[0].columns[0].values
        let sheet = Worksheet(id: 1, name: "Calcium", rowCount: data.count, columns: [
            Column(id: "C1", name: "Original", kind: .numeric, values: data),
            Column(id: "C2", name: "Shifted", kind: .numeric, values: data.map { $0.number.map { .number($0 - 100) } ?? .missing })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let reference: [(String, Double?, Double, Double, Double)] = [
            ("TEXPONENTIAL", nil, 4.06326, 46.71873, 1.684),
            ("TWEIBULL", 1.47605, 4.53647, 46.66579, 0.230),
            ("TLNORMAL", 1.69295, 0.46849, 44.74011, 0.341),
            ("TLLOGISTIC", 1.54860, 0.32763, 45.46180, 0.432)
        ]
        let commands = reference.map { "PPLOT C1 C2;\n\($0.0);\nOVERLAY;\nPTILES 50." }.joined(separator: "\n")
        let outcome = try SessionCommands.execute(commands, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, reference.count)
        for (report, expected) in zip(outcome.reports, reference) {
            let tables = try XCTUnwrap(report.minitabTables)
            let plot = try XCTUnwrap(GroupedProbabilityPlot(tables: tables))
            let summary = try XCTUnwrap(tables.first { $0.section == "PPLOT · Параметры" })
            let thresholdIndex = try XCTUnwrap(summary.headers.firstIndex(of: "Порог"))
            let original = try XCTUnwrap(plot.groups.first?.fit)
            let shifted = try XCTUnwrap(plot.groups.last?.fit)
            let threshold = try XCTUnwrap(summary.rows.first?[thresholdIndex].number)
            XCTAssertEqual(plot.groups.count, 2)
            XCTAssertEqual(plot.distribution.rawValue, expected.0)
            if let first = expected.1 {
                XCTAssertEqual(try XCTUnwrap(original.firstParameter), first, accuracy: 1e-4)
            } else {
                XCTAssertNil(original.firstParameter)
            }
            XCTAssertEqual(original.scale, expected.2, accuracy: 1e-4)
            XCTAssertEqual(threshold, expected.3, accuracy: 1e-4)
            XCTAssertEqual(try XCTUnwrap(original.statistic), expected.4, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(summary.rows.last?[thresholdIndex].number), threshold - 100, accuracy: 1e-4)
            XCTAssertEqual(try XCTUnwrap(original.points.first?.value), log(46.8 - threshold), accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(shifted.points.first?.value), try XCTUnwrap(original.points.first?.value), accuracy: 1e-4)
            XCTAssertEqual(try XCTUnwrap(plot.percentileLines.last?.measurement),
                           try XCTUnwrap(plot.percentileLines.first?.measurement) - 100, accuracy: 1e-4)
            let bounds = try XCTUnwrap(tables.first { $0.section == "PPLOT · Подгонка" })
            XCTAssertEqual(bounds.rows.count, 82)
            if expected.0 == "TEXPONENTIAL" || expected.0 == "TLNORMAL" {
                for row in bounds.rows.prefix(41) {
                    let score = try XCTUnwrap(row[1].number), center = try XCTUnwrap(row[2].number)
                    let error = expected.0 == "TEXPONENTIAL" ? 1 / sqrt(50.0)
                        : original.scale * sqrt((1 + score * score / 2) / 50)
                    XCTAssertEqual(try XCTUnwrap(row[3].number), center - 1.95996398454 * error, accuracy: 1e-5)
                    XCTAssertEqual(try XCTUnwrap(row[4].number), center + 1.95996398454 * error, accuracy: 1e-5)
                }
            }
        }
        let inverse = try SessionCommands.execute("PPLOT C2;\nTEXPONENTIAL;\nPTILES -50;\nDVALUE.",
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(inverse.issue)
        let inversePlot = try XCTUnwrap(inverse.reports.first?.minitabTables.flatMap(GroupedProbabilityPlot.init))
        let line = try XCTUnwrap(inversePlot.percentileLines.first)
        XCTAssertEqual(line.measurement, -50)
        XCTAssertEqual(inversePlot.distribution.probability(line.score), 0.55404800, accuracy: 1e-6)
        let belowSupport = try SessionCommands.execute("PPLOT C2;\nTEXPONENTIAL;\nPTILES -54;\nDVALUE.",
                                                       workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(belowSupport.issue)
        XCTAssertTrue(belowSupport.reports.isEmpty)
        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        XCTAssertEqual(restored.runs.map(\.minitabTables), project.runs.map(\.minitabTables))
        XCTAssertTrue(restored.runs.allSatisfy { $0.minitabTables.flatMap(GroupedProbabilityPlot.init) != nil })
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testLocationScaleProbabilityPlotsMatchIndependentFitsAndRestoreMPX() throws {
        let values: [Double] = [1, 2, 3, 4, 8, 13]
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: values.count, columns: [
            Column(id: "C1", name: "Offset -9", kind: .numeric, values: values.map { .number($0 - 9) }),
            Column(id: "C2", name: "Offset +1000", kind: .numeric, values: values.map { .number($0 + 1000) }),
            Column(id: "C3", name: "Positive", kind: .numeric, values: values.map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let reference = [
            ("C1", "SEXTREMEVALUE", -1.60286772258, 4.50848717034, -3.25528652279, -8.0, -2.15561600611),
            ("C1", "LEXTREMEVALUE", -5.67355117745, 2.84087666193, -4.63233317507, -8.0, -0.79433683068),
            ("C2", "LOGISTIC", 1004.56036242119, 2.36716483263, 1004.56036242119, 1001.0, -2.09714111878),
            ("C3", "LLOGISTIC", 1.29730471232, 0.50918870701, 3.65942017350, 0.0, -2.09714111878)
        ]
        let commands = reference.map { "PPLOT \($0.0);\n\($0.1);\nCONFIDENCE 95;\nPTILES 50." }.joined(separator: "\n")
        let execution = try SessionCommands.execute(commands, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.reports.count, 4)
        for (report, expected) in zip(execution.reports, reference) {
            let plot = try XCTUnwrap(report.minitabTables.flatMap(GroupedProbabilityPlot.init))
            let group = try XCTUnwrap(plot.groups.first)
            let first = try XCTUnwrap(group.fit.points.first)
            XCTAssertEqual(plot.distribution.rawValue, expected.1)
            XCTAssertEqual(try XCTUnwrap(group.fit.firstParameter), expected.2, accuracy: 1e-5)
            XCTAssertEqual(group.fit.scale, expected.3, accuracy: 1e-5)
            XCTAssertEqual(try XCTUnwrap(plot.percentileLines.first?.measurement), expected.4, accuracy: 1e-5)
            XCTAssertEqual(first.value, expected.5, accuracy: 1e-10)
            XCTAssertEqual(first.score, expected.6, accuracy: 1e-10)
            let curve = try XCTUnwrap(report.minitabTables?.first { $0.section == "PPLOT · Подгонка" })
            XCTAssertEqual(curve.rows.count, 41)
            XCTAssertTrue(curve.rows.allSatisfy { $0[3].number != nil && $0[4].number != nil })
        }
        let project = SigmaProject(workbook: workbook, runs: execution.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let saved = try WorkbookReading.openProject(url)
        XCTAssertEqual(saved.runs.map(\.minitabTables), execution.reports.map(\.minitabTables))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testExponentialProbabilityPlotUsesOneParameterAndRestoresIntervals() throws {
        let sheet = Worksheet(id: 1, name: "Intervals", rowCount: 4, columns: [
            Column(id: "C1", name: "Time", kind: .numeric, values: [0.5, 1.5, 2.5, 3.5].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let execution = try SessionCommands.execute("""
            PPLOT C1;
              EXPONENTIAL;
              SCORES;
              CONFIDENCE 95;
              PTILES 10 50 90.
            PPLOT C1;
              EXPONENTIAL;
              NOCI;
              PTILES 2;
              DVALUE.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.reports.count, 2)
        let tables = try XCTUnwrap(execution.reports.first?.minitabTables)
        let summary = try XCTUnwrap(tables.first)
        XCTAssertEqual(summary.headers.prefix(3), ["Группа", "N", "Масштаб"])
        XCTAssertEqual(try XCTUnwrap(summary.rows.first?[2].number), 2, accuracy: 1e-12)
        let plot = try XCTUnwrap(GroupedProbabilityPlot(tables: tables))
        let rank = try XCTUnwrap(plot.groups.first?.fit.points.first)
        XCTAssertEqual(rank.value, log(0.5), accuracy: 1e-12)
        XCTAssertEqual(rank.score, log(-log1p(-0.7 / 4.4)), accuracy: 1e-12)
        XCTAssertEqual(plot.scale, .scores)
        XCTAssertEqual(plot.percentileLines.map(\.group), [0, 0, 0])
        XCTAssertEqual(plot.percentileLines[1].measurement, 2 * log(2), accuracy: 1e-12)

        let fitted = try XCTUnwrap(tables.first { $0.section == "PPLOT · Подгонка" })
        XCTAssertEqual(fitted.rows.count, 41)
        let margin = 1.959963984540054 / sqrt(4.0)
        for row in fitted.rows {
            let score = try XCTUnwrap(row[1].number)
            let x = try XCTUnwrap(row[2].number)
            XCTAssertEqual(x, log(2) + score, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(row[3].number), x - margin, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(row[4].number), x + margin, accuracy: 1e-6)
        }
        let inverseTables = try XCTUnwrap(execution.reports.last?.minitabTables)
        let inverse = try XCTUnwrap(GroupedProbabilityPlot(tables: inverseTables))
        XCTAssertNil(inverse.confidence)
        XCTAssertEqual(try XCTUnwrap(inverse.percentileLines.first?.score), 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(inverse.percentileLines.first?.measurement), 2, accuracy: 1e-12)

        let project = SigmaProject(workbook: workbook, runs: execution.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let saved = try WorkbookReading.openProject(url)
        XCTAssertEqual(saved.runs.map(\.minitabTables), execution.reports.map(\.minitabTables))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testTileWarpingWeibullProbabilityPlotAndProjectRoundTrip() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_NONNORMAL_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/nonnormal-capability"
        let source = URL(fileURLWithPath: directory).appendingPathComponent("TileWarping.MWX")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Provide TileWarping.MWX.") }
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let outcome = try SessionCommands.execute("""
            PPLOT C1;
              WEIBULL;
              CONFIDENCE 95;
              PTILES 50.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let summary = try XCTUnwrap(tables.first?.rows.first)
        XCTAssertEqual(try XCTUnwrap(summary[2].number), 1.69368164, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(summary[3].number), 3.27812348, accuracy: 1e-7)
        let points = try XCTUnwrap(tables.first { $0.section == "PPLOT · Точки" })
        XCTAssertEqual(points.rows.count, 100)
        XCTAssertEqual(try XCTUnwrap(points.rows.first?[3].number), -4.962340925694, accuracy: 1e-10)
        let lines = try XCTUnwrap(tables.first { $0.section == "PPLOT · Подгонка" })
        XCTAssertEqual(lines.rows.count, 41)
        XCTAssertTrue(lines.rows.allSatisfy { row in
            guard let x = row[2].number, let lower = row[3].number, let upper = row[4].number else { return false }
            return lower < x && x < upper
        })
        let reference = try XCTUnwrap(tables.first { $0.section == "PPLOT · Процентили" }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(reference[2].number), 2.64024317, accuracy: 1e-7)

        let project = SigmaProject(workbook: workbook, runs: [report])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        XCTAssertEqual(restored.minitabTables, tables)
        XCTAssertNotNil(restored.minitabTables.flatMap(GroupedProbabilityPlot.init))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testShiftedWeibullInterpolatesAtReciprocalShapeBetweenRows() throws {
        let model = CapabilityDistribution.Fit(.shiftedWeibull, [1 / 0.225, 2, 1])
        let probabilities = [0.00002] + (1..<20).map { (Double($0) + 0.5) / 20 }
        let values = try probabilities.map { try model.quantile($0) }
        let result = try NonnormalProbabilityPlot.fit(values, model: model, options: .init(),
                                                      plotIntervals: false, cancellation: {})
        XCTAssertEqual(try XCTUnwrap(result.statistic), 0.3512784805460498, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.pValue), 0.39982244220350716, accuracy: 1e-10)
        XCTAssertNil(result.pBound)
    }

    func testPublishedTileWarpingSixpack() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_NNSIXPACK_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/nonnormal-sixpack"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("TileWarping.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide TileWarping.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let outcome = try SessionCommands.execute("""
            NNSIXPACK C1 10;
              WEIBULL;
              USPEC 8;
              GSAVE "TileWarping-Sixpack";
              PNGC.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(outcome.issue)
        guard outcome.issue == nil else { return }
        let report = try XCTUnwrap(outcome.reports.first?.nonnormalCapability)
        XCTAssertEqual(report.count, 100)
        XCTAssertEqual(try XCTUnwrap(report.ppk), 0.7661917357758293, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(report.expected.total) * 1e6, 10_764.536366673767, accuracy: 1e-6)
        let diagnostics = try XCTUnwrap(report.sixpack)
        XCTAssertEqual(diagnostics.charts.map(\.kind), [.mean, .standardDeviation])
        XCTAssertTrue(diagnostics.charts.allSatisfy { $0.signals.isEmpty })
        let xBar = try XCTUnwrap(diagnostics.charts[0].points[0].limits)
        let s = try XCTUnwrap(diagnostics.charts[1].points[0].limits)
        XCTAssertEqual(xBar.lower, 1.258444834957281, accuracy: 1e-10)
        XCTAssertEqual(xBar.upper, 4.587687765042719, accuracy: 1e-10)
        XCTAssertEqual(s.center, 1.706691273265627, accuracy: 1e-10)
        XCTAssertEqual(s.upper, 2.929184749174702, accuracy: 1e-10)
        XCTAssertEqual(diagnostics.recent.map(\.index), Array(1...10))
        XCTAssertTrue(diagnostics.recent.allSatisfy { $0.values.count == 10 })
        XCTAssertEqual(try XCTUnwrap(diagnostics.probability.statistic), 0.24755278765533717, accuracy: 1e-10)
        XCTAssertEqual(diagnostics.probability.pValue, 0.25)
        XCTAssertEqual(diagnostics.probability.pBound, .lower)
        XCTAssertTrue(diagnostics.probability.quantiles.allSatisfy { $0.lower != nil && $0.upper != nil })
        XCTAssertEqual(outcome.graphExports.count, 1)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let shifted = try SessionCommands.execute("""
            NNSIXPACK C1 10;
              TWEIBULL;
              USPEC 8.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(shifted.issue)
        let probability = try XCTUnwrap(shifted.reports.first?.nonnormalCapability?.sixpack?.probability)
        XCTAssertEqual(try XCTUnwrap(probability.pValue), 0.467097, accuracy: 1e-6)
        XCTAssertNil(probability.pBound)
    }

    func testNonnormalSixpackIndividualsWithMissingRows() throws {
        let sheet = Worksheet(id: 1, name: "Process", rowCount: 6, columns: [
            Column(id: "C1", name: "Wait", kind: .numeric,
                   values: [.number(1), .number(2), .number(4), .number(3), .missing, .number(2)])
        ])
        let outcome = try SessionCommands.execute("""
            NNSIXPACK C1 1;
              EXPONENTIAL;
              HPARAMETERS 2;
              USPEC 8;
              BREAKOUT 2;
              CCMMR.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.first?.nonnormalCapability?.count, 5)
        let diagnostics = try XCTUnwrap(outcome.reports.first?.nonnormalCapability?.sixpack)
        XCTAssertEqual(diagnostics.charts.map(\.kind), [.individuals, .movingRange])
        let limits = try XCTUnwrap(diagnostics.charts[0].points[0].limits)
        XCTAssertEqual(limits.lower, -2 * log1p(-0.0013498980316300946), accuracy: 1e-12)
        XCTAssertEqual(limits.upper, -2 * log1p(-0.9986501019683699), accuracy: 1e-12)
        XCTAssertEqual(limits.center, 2.4, accuracy: 1e-12)
        XCTAssertNil(diagnostics.charts[1].points[5].value)
        XCTAssertEqual(diagnostics.recent.map(\.values), [[], [2]])
        XCTAssertNil(diagnostics.probability.pValue)
    }

    func testNonnormalSixpackRowSubgroupsSelectChartAndWindow() throws {
        let sheet = Worksheet(id: 1, name: "Batches", rowCount: 3, columns: [
            Column(id: "C1", name: "First", kind: .numeric, values: [.number(1), .number(2), .number(4)]),
            Column(id: "C2", name: "Second", kind: .numeric, values: [.number(2), .number(4), .number(6)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            NNSIXPACK;
              RSUBS C1-C2;
              WEIBULL;
              USPEC 8;
              CCSBAR;
              BREAKOUT 1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let diagnostics = try XCTUnwrap(outcome.reports.first?.nonnormalCapability?.sixpack)
        XCTAssertEqual(diagnostics.charts.map(\.kind), [.mean, .standardDeviation])
        XCTAssertEqual(diagnostics.recent.map(\.index), [3])
        XCTAssertEqual(diagnostics.recent.map(\.values), [[4, 6]])
    }

    func testPublishedTileWarpingWeibull() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_NONNORMAL_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/nonnormal-capability"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("TileWarping.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide TileWarping.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let result = try SessionCommands.execute("""
            NNCAPA C1;
              WEIBULL;
              USPEC 6;
              SSHAPE C2;
              SSCALE C3;
              PPK C4;
              PPMU C5;
              EPUO C6.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(try number("C2", result), 1.6936816428687944, accuracy: 1e-11)
        XCTAssertEqual(try number("C3", result), 3.278123478701721, accuracy: 1e-11)
        XCTAssertEqual(try number("C4", result), 0.5132674681439928, accuracy: 1e-11)
        XCTAssertEqual(try number("C5", result), 70_000)
        XCTAssertEqual(try number("C6", result), 61_804.262837298264, accuracy: 1e-7)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPooledHistoricalISOAndBoundaries() throws {
        let sheet = Worksheet(id: 1, name: "Measurements", rowCount: 3, columns: [
            Column(id: "C1", name: "Part A", kind: .numeric, values: [.number(1), .missing, .number(4)]),
            Column(id: "C2", name: "Part B", kind: .numeric, values: [.number(2), .number(5), .number(9)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            NNCAPA;
              RSUBS C1-C2;
              WEIBULL;
              HPARAMETERS 2 5;
              LSPEC 1;
              USPEC 8;
              ISOINDEX;
              PERCENT;
              PPK C3;
              PP C4;
              PPMT C5;
              N C6.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(try number("C3", result), 0.4415693428276395, accuracy: 1e-12)
        XCTAssertEqual(try number("C4", result), 0.5525305771526489, accuracy: 1e-12)
        XCTAssertEqual(try number("C5", result), 20)
        XCTAssertEqual(try number("C6", result), 5)

        let boundary = try SessionCommands.execute("""
            NNCAPA C1;
              EXPONENTIAL;
              LSPEC 0;
              LBOUND 1;
              USPEC 2;
              ZBENCH;
              EPLO C3;
              PP C4;
              PPL C5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(boundary.issue)
        XCTAssertNil(boundary.worksheet.columns.first { $0.id == "C3" }?.sampleNumbers.first ?? nil)
        XCTAssertNil(boundary.worksheet.columns.first { $0.id == "C5" }?.sampleNumbers.first ?? nil)
        XCTAssertEqual(try number("C4", boundary), 0.127356898705434, accuracy: 1e-12)
    }

    private func number(_ id: String, _ result: SessionCommands.Result) throws -> Double {
        try XCTUnwrap(result.worksheet.columns.first { $0.id == id }?.sampleNumbers.first ?? nil)
    }
}
