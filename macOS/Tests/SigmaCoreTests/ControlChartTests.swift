import XCTest
@testable import SigmaCore

final class ControlChartTests: XCTestCase {
    func testMovingRangeKeepsEndSignalsWhenSeriesIsReversed() throws {
        let q = 3.0 * (1 + 1e-10)
        let end = q / (10_000 * 1.128 - q)
        // The small endpoint is q sigma from zero, just outside the rule 1 limit.
        for reversed in [false, true] {
            var values = Array<Double?>(repeating: 0, count: 10_001)
            values[0] = reversed ? end : 1
            values[10_000] = reversed ? 1 : end
            let chart = try ControlCharts.individuals(values, options: .init(historicalMean: 0))
            XCTAssertEqual(chart.series[0].signals.map(\.index), [1, 10_001])
            XCTAssertEqual(chart.sigma / ((1 + end) / 10_000 / 1.128), 1, accuracy: 1e-12)
        }
    }

    func testCenterPreservesSmallTermsAndHandlesOverflowingPartialSums() throws {
        XCTAssertEqual(try Statistics.center([1e16, 1, -1e16]), 1.0 / 3)
        let values = [1e308, 1e308, -1e308, -1e308, 1]
        XCTAssertEqual(try Statistics.center(values), 0.2)
        XCTAssertEqual(try Statistics.sampleCenter(values).mean, 0.2)
        let maximum = Double.greatestFiniteMagnitude
        XCTAssertEqual(try Statistics.center([maximum, maximum, maximum]), maximum)
        XCTAssertThrowsError(try Statistics.center([1, .infinity]))
        XCTAssertThrowsError(try Statistics.center([]))
    }

    func testPooledXbarSAtExtremeScales() throws {
        for scale in [1.0, 4e-162, 1e-170, 1e155] {
            let data = [0.0, 1, 2, 3].map { $0 * scale }
            let groups = try ControlCharts.groups(data, by: .size(2))
            let chart = try ControlCharts.subgroups(groups, cells: 4, dispersion: .standardDeviation,
                                                    options: .init(), pooled: true)
            // df = 2, c4(3) = sqrt(pi)/2. Normalize before comparison, never round the limits.
            XCTAssertEqual(chart.sigma / scale, sqrt(2 / Double.pi), accuracy: 1e-12)
            for point in chart.series[0].points {
                let limits = try XCTUnwrap(point.limits)
                XCTAssertEqual(limits.lower / scale, 1.5 - 3 / sqrt(Double.pi), accuracy: 1e-12)
                XCTAssertEqual(limits.upper / scale, 1.5 + 3 / sqrt(Double.pi), accuracy: 1e-12)
                XCTAssertEqual(point.tests, [])
            }
            for point in chart.series[1].points {
                XCTAssertEqual(try XCTUnwrap(point.value) / scale, sqrt(0.5), accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(point.limits?.center) / scale, 2 / Double.pi, accuracy: 1e-12)
            }
        }
    }

    func testSignalsUseUnroundedLimitsAcrossOffsets() throws {
        let data = [0.0, 0, 0, 0, 4]
        // The last observation lies above mean + 3σ = 3.8, although both round to offset + 4.
        for offset in [0.0, 1e16, -1e16] {
            let shifted = data.map { offset + $0 }
            let individuals = try ControlCharts.individuals(shifted, options: .init(historicalSigma: 1))
            XCTAssertEqual(individuals.series[0].signals.map(\.index), [5])
            XCTAssertEqual(individuals.series[0].points.map(\.value), shifted.map(Optional.some))
            let response = Column(id: "C1", name: "Value", kind: .numeric, values: shifted.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Measurements", rowCount: shifted.count, columns: [response])
            let run = try SessionCommands.execute("XBARCHART C1 1;\nSIGMA 1.",
                                                   workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(run.issue)
            let chart = try XCTUnwrap(run.reports.first?.controlCharts?.first)
            XCTAssertEqual(chart.signals.map(\.index), [5])
            XCTAssertEqual(chart.points.last?.limits?.upper, offset + 3.8)
            let grouped = try ControlCharts.subgroups(shifted.flatMap { [$0, $0, $0, $0] }, grouping: .size(4),
                                                       dispersion: .range, options: .init(historicalSigma: 2))
            XCTAssertEqual(grouped.series[0].signals.map(\.index), [5])
            XCTAssertEqual(grouped.series[0].points.last?.value, offset + 4)
        }
    }

    func testRuleOneUsesUnroundedSubgroupMeansAndHistoricalLimits() throws {
        // With μ = 0 the exact upper limit is 3. One reading one ULP higher
        // puts the group above it, although the reported group mean is still 3.
        // At μ = 2^53 the limit itself rounds up to μ + 4. A distant group
        // prevents shifting all the measurements by a common nearby origin.
        for sign in [1.0, -1.0] {
            for mu in [0.0, sign * 0x1p53] {
                let x = (mu == 0
                    ? [3, 3, 3, 3.0.nextUp, 3, 3, 3, 3, 3, 3, 3, 3.0.nextDown]
                    : [4, 4, 4, 2, 4, 4, 2, 2, 4, 2, 2, 2]).map { mu + sign * $0 } + [0, 0, 0, 0]
                let expected = mu == 0 ? [1] : [1, 4]
                let c = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
                let sheet = Worksheet(id: 1, name: "Process", rowCount: x.count, columns: [c])
                let book = Workbook(name: "Process", sheets: [sheet])
                for cmd in ["XSCHART", "XRCHART", "XBARCHART", "SIXPACK"] {
                    let specs = cmd == "SIXPACK" ? "LSPEC \(mu - 20);\nUSPEC \(mu + 20);\n" : ""
                    let r = try SessionCommands.execute("\(cmd) C1 4;\n\(specs)MU \(mu);\nSIGMA 2;\nTEST 1.",
                                                        workbook: book, sheetID: 1)
                    XCTAssertNil(r.issue)
                    let restored = try SigmaProject.decode(SigmaProject(workbook: r.workbook, runs: r.reports).encode())
                    XCTAssertEqual(restored.workbook, book)
                    let run = try XCTUnwrap(restored.runs.first)
                    let chart = try XCTUnwrap(run.controlCharts?.first ?? run.normalCapability?.sixpack?.charts.first)
                    XCTAssertEqual(chart.signals.map(\.index), expected, "\(cmd), μ = \(mu)")
                }
            }
        }
        let base = 0x1p53
        let individuals = try ControlCharts.individuals([base + 4, base + 2, 0],
            options: .init(historicalMean: base, historicalSigma: 1))
        XCTAssertEqual(individuals.series[0].signals.map(\.index), [1, 3])
    }

    func testRunRulesUseUnroundedSubgroupMeans() throws {
        // With μ = 0, σ = 2 and groups of four, the zone widths are 1 and 2.
        // Moving one reading by one ULP changes the true mean by a quarter ULP.
        for rule in 3...8 {
            let n = ControlCharts.defaultTestLengths[rule - 1]
            let v = rule == 5 ? 2.0 : (rule < 5 ? 1.5 : 1.0)
            for sign in [1.0, -1.0] {
                for signal in [false, true] {
                    let x = (0..<n).flatMap { i -> [Double] in
                        var last = v
                        if signal {
                            switch rule {
                            case 3: last += Double(i) * v.ulp
                            case 4: if i % 2 == 1 { last = v.nextUp }
                            case 7: last = v.nextDown
                            default: last = v.nextUp
                            }
                        }
                        let side = rule == 8 && i % 2 == 1 ? -sign : sign
                        return [v / 2, v * 1.5, v, last].map { $0 * side }
                    }
                    let c = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
                    let sheet = Worksheet(id: 1, name: "Process", rowCount: x.count, columns: [c])
                    let book = Workbook(name: "Process", sheets: [sheet])
                    for cmd in ["XSCHART", "XRCHART", "XBARCHART", "SIXPACK"] {
                        let specs = cmd == "SIXPACK" ? "LSPEC -20;\nUSPEC 20;\n" : ""
                        let r = try SessionCommands.execute("\(cmd) C1 4;\n\(specs)MU 0;\nSIGMA 2;\nTEST \(rule).",
                                                            workbook: book, sheetID: 1)
                        XCTAssertNil(r.issue)
                        let restored = try SigmaProject.decode(SigmaProject(workbook: r.workbook, runs: r.reports).encode())
                        let run = try XCTUnwrap(restored.runs.first)
                        let chart = try XCTUnwrap(run.controlCharts?.first ?? run.normalCapability?.sixpack?.charts.first)
                        XCTAssertEqual(chart.signals.map(\.index), signal ? [n] : [], "\(cmd), test \(rule), sign \(sign)")
                    }
                }
            }
        }
    }

    func testRulesDoNotSignalOnEqualMeansOrExactZoneBoundaries() throws {
        let a = [0.1, 0.1, 1.0], b = Array(a.reversed())
        let prefix = [0.0, 0.1, 0.2, 0.3].flatMap { [$0, $0, $0] }
        let sequences: [(Int, [Double])] = [(2, Array(repeating: a, count: 9).flatMap { $0 }),
                          (3, prefix + a + b), (4, Array(repeating: a + b, count: 7).flatMap { $0 })]
        for (rule, x) in sequences {
            let r = try ControlCharts.subgroups(x, grouping: .size(3), dispersion: .standardDeviation,
                options: .init(tests: [rule], historicalMean: rule == 2 ? nil : 0, historicalSigma: 1))
            XCTAssertTrue(r.series[0].signals.isEmpty, "Rule \(rule)")
        }

        // For each repeated group the distance from the grand mean is
        // (a - b) / (9 * (m + 1)), exactly on the tested boundary.
        for (rule, m, a, b) in [(1, 5, 10, -44), (5, 3, 11, -61), (6, 5, 10, -44),
                                (7, 15, 3, -141), (8, 8, 10, -71), (6, 5, 6, 60)] {
            for offset in [0.0, 512.0] {
                let x = (Array(repeating: a, count: m) + [b]).flatMap {
                    [Double($0) + offset] + Array(repeating: offset, count: 8)
                }
                let r = try ControlCharts.subgroups(x, grouping: .size(9), dispersion: .standardDeviation,
                    options: .init(tests: [rule], historicalSigma: rule == 1 ? 1 : 3))
                XCTAssertEqual(r.series[0].signals.map(\.index), rule == 1 ? [m + 1] : [],
                               "Rule \(rule), offset \(offset), a \(a)")
            }
        }
    }

    func testControlLimitsRetainTinyReadingsAfterLargeTermsCancel() throws {
        let a = 0x1p1023, t = 0x1p-948
        let x = [a, a, -a, -a, 9*t, 0, 0, 0, 0, a, -a, a, -a, 9*t, 0, 0, 0, 0]
        let result = try ControlCharts.subgroups(x, grouping: .size(9), dispersion: .standardDeviation,
            options: .init(tests: [1], historicalMean: 0, historicalSigma: t))
        XCTAssertTrue(result.series[0].signals.isEmpty)

        let u = Double.leastNonzeroMagnitude
        let l = Double.leastNormalMagnitude
        let groups = Array(repeating: [l+u, l+u, l+2*u, l+2*u], count: 5).flatMap { $0 }
        let sample = groups + [-l-2*u, -4*l, -5*l, -10*l-16*u]
        let chart = try ControlCharts.subgroups(sample, grouping: .size(4), dispersion: .range,
            options: .init(tests: [6], historicalSigma: 2*(l+u)))
        XCTAssertTrue(chart.series[0].signals.isEmpty)

        // Both means are half-steps. Their exact distance is eleven steps.
        let y = [-17.0, -12, -4, -5, -34, 23, -2, 35, 12, 19].map { $0 * u }
        let group = Array(y.prefix(4))
        let mean = try Statistics.center(group), center = try Statistics.center(y)
        let limits = ControlLimits(lower: center - 11*u, center: center, upper: center + 11*u)
        for steps in [10.0, 11] {
            XCTAssertEqual(ControlCharts.outside(mean, limits, sd: 2*u, width: steps,
                residual: .init(group, mean: mean), centerResidual: .init(y, mean: center)), steps == 10)
        }
    }

    func testRuleOneDoesNotRoundSigmaTimesWidthBeforeComparison() throws {
        for width in [3.0, 1.7] {
            let sigma = 0.1
            let high = sigma * width
            // Both products round upward, so their rounded values are already outside.
            XCTAssertLessThan((-high).addingProduct(sigma, width), 0)
            let x = [-high, -high.nextDown, high.nextDown, high]
            let i = try ControlCharts.individuals(x, options: .init(limitWidth: width,
                historicalMean: 0, historicalSigma: sigma))
            XCTAssertEqual(i.series[0].signals.map(\.index), [1, 4])
            let g = try ControlCharts.subgroups(x.flatMap { [$0, $0, $0, $0] }, grouping: .size(4),
                dispersion: .standardDeviation, options: .init(limitWidth: width,
                    historicalMean: 0, historicalSigma: 2 * sigma))
            XCTAssertEqual(g.series[0].signals.map(\.index), [1, 4])
        }
    }

    func testRuleOneRetainsTheSelectedCentersResidual() throws {
        // Selected center B + 1/2 rounds to B. The point B - 3 is outside
        // the lower limit, while B + 3 1/2 is exactly on the upper limit.
        let b = 0x1p53
        let x = [b, b, b, b+2, b-3, b-3, b-3, b-3, b+2, b+4, b+4, b+4, 0, 0, 0, 0]
        let c = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Process", rowCount: x.count, columns: [c])
        for selection in ["ESTIMATE 1", "OMIT 2:4"] {
            let r = try SessionCommands.execute("XSCHART C1 4;\n\(selection);\nSIGMA 2;\nTEST 1.",
                                                 workbook: Workbook(name: "Process", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(r.issue)
            let chart = try XCTUnwrap(r.reports.first?.controlCharts?.first)
            XCTAssertEqual(chart.signals.map(\.index), [2, 4])
        }
    }

    func testOverflowWhenRestoringUpperLimitFails() {
        let large = Double.greatestFiniteMagnitude / 2
        let options = ControlChartOptions(historicalSigma: large / 2)
        XCTAssertThrowsError(try ControlCharts.individuals([large, large], options: options))
        XCTAssertThrowsError(try ControlCharts.subgroups([large, large], grouping: .size(2), dispersion: .range, options: options))
    }

    func testSubgroupSigmaIgnoresCommonOffsetAndRetainsGaps() throws {
        for offset in [0.0, 1e16, -1e16] {
            let values: [Double?] = [offset, offset + 2, nil, nil, offset + 4, offset + 6]
            let groups = try ControlCharts.groups(values, by: .size(2))
            for pooled in [false, true] {
                let result = try ControlCharts.subgroups(groups, cells: values.count, dispersion: .standardDeviation,
                    options: .init(historicalMean: offset + 4), pooled: pooled, unbiasSigma: false)
                XCTAssertEqual(result.sigma, sqrt(2), accuracy: 1e-12)
                XCTAssertEqual(result.series[0].points[0].limits?.center, offset + 4)
                XCTAssertNil(result.series[0].points[1].value)
                XCTAssertEqual(result.series[1].points.map(\.value), [sqrt(2), nil, sqrt(2)])
                XCTAssertEqual(result.missing, 2)
            }
        }
    }

    func testPublishedIndividualsAndMovingRange() throws {
        let columns = try sample("DetergentpH")
        let result = try ControlCharts.individuals(values("pH", in: columns).numbers,
                                                   options: .init(tests: [1, 2]))
        let charts = result.series
        XCTAssertEqual(charts.map(\.kind), [.individuals, .movingRange])
        XCTAssertEqual(charts[0].signals.map(\.index), [8])
        XCTAssertEqual(charts[0].signals.map(\.tests), [[1]])
        XCTAssertTrue(charts[1].signals.isEmpty)
        XCTAssertNil(charts[1].points[0].value)
        let limits = try XCTUnwrap(charts[0].points.first?.limits)
        XCTAssertEqual(limits.center, 5.985, accuracy: 0.00051)
        XCTAssertEqual(limits.upper, 6.390, accuracy: 0.00051)
        XCTAssertEqual(limits.lower, 5.579, accuracy: 0.00051)
    }

    func testPublishedRangeCharts() throws {
        let columns = try sample("CamshaftLength")
        let identifiers = try values("Subgroup ID", in: columns).values
        for (number, signals) in [[8], [], [2, 14]].enumerated() {
            let result = try ControlCharts.subgroups(values("Machine \(number + 1)", in: columns).numbers,
                grouping: .identifiers(identifiers), dispersion: .range, options: .init(tests: [1, 2, 7]))
            XCTAssertEqual(result.series[0].signals.map(\.index), signals)
            XCTAssertEqual(result.series[0].signals.map(\.tests), signals.map { _ in [1] })
            XCTAssertTrue(result.series[1].signals.isEmpty)
            if number == 0 {
                let limits = try XCTUnwrap(result.series[0].points.first?.limits)
                XCTAssertEqual(limits.center, 600.072, accuracy: 0.00051)
                XCTAssertEqual(limits.upper, 601.641, accuracy: 0.001)
                XCTAssertEqual(limits.lower, 598.503, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(result.series[1].points.first?.limits?.upper), 5.751, accuracy: 0.002)
            }
        }
    }

    func testPublishedStandardDeviationCharts() throws {
        let columns = try sample("CanWeight")
        let result = try ControlCharts.subgroups(values("Weight", in: columns).numbers,
            grouping: .identifiers(values("Subgroup ID", in: columns).values),
            dispersion: .standardDeviation, options: .init(tests: [1, 2, 7]))
        XCTAssertEqual(result.series[0].signals.map(\.index), [3])
        XCTAssertEqual(result.series[0].signals.map(\.tests), [[1]])
        XCTAssertTrue(result.series[1].signals.isEmpty)
        let averages = try XCTUnwrap(result.series[0].points.first?.limits)
        XCTAssertEqual(averages.center, 3.03864, accuracy: 0.0000051)
        XCTAssertEqual(averages.upper, 3.06170, accuracy: 0.0000051)
        XCTAssertEqual(averages.lower, 3.01558, accuracy: 0.0000051)
        let deviations = try XCTUnwrap(result.series[1].points.first?.limits)
        XCTAssertEqual(deviations.center, 0.02364, accuracy: 0.0000051)
        XCTAssertEqual(deviations.upper, 0.04057, accuracy: 0.0000051)
        XCTAssertEqual(deviations.lower, 0.00671, accuracy: 0.0000051)
    }

    func testEachSignalAndInterruptedRuns() throws {
        let examples: [(Int, [Double?])] = [
            (1, [3, 3.1]), (2, Array(repeating: 0.3, count: 9)), (3, [0, 1, 2, 3, 4, 5]),
            (4, (0..<14).map { $0.isMultiple(of: 2) ? 0.2 : 0.4 }), (5, [2.1, 0, 2.2]),
            (6, [1.1, 1.2, 0, 1.3, 1.4]), (7, Array(repeating: 0.3, count: 15)),
            (8, (0..<8).map { $0.isMultiple(of: 2) ? -1.2 : 1.2 })
        ]
        for (rule, values) in examples {
            let options = ControlChartOptions(tests: [rule], historicalMean: 0, historicalSigma: 1)
            let result = try ControlCharts.individuals(values, options: options)
            XCTAssertEqual(result.series[0].signals.map(\.index), [values.count], "Rule \(rule)")
        }
        let missing = try ControlCharts.individuals([0.5, 1, nil, 1, 2, 3], span: 2,
            options: .init(tests: [2, 3], historicalMean: 0, historicalSigma: 1))
        XCTAssertEqual(missing.series[1].points.map(\.value), [nil, 0.5, nil, nil, 1, 1])
        XCTAssertTrue(missing.series[0].signals.isEmpty)
        XCTAssertThrowsError(try ControlCharts.individuals([1, nil, 2]))
    }

    func testSubgroupSizesAndProjectRoundTrip() throws {
        XCTAssertThrowsError(try ControlCharts.subgroups([1], grouping: .size(2), dispersion: .range))
        let data: [Double?] = [1, 2, nil, 10, 11, 13]
        let labels: [Cell] = Array(repeating: .text("A"), count: 3) + Array(repeating: .text("B"), count: 3)
        let result = try ControlCharts.subgroups(data, grouping: .identifiers(labels), dispersion: .range)
        let points = result.series[0].points
        XCTAssertEqual(points.map(\.label), ["A", "B"])
        XCTAssertEqual(points.map(\.size), [2, 3])
        XCTAssertEqual(points[0].limits?.center, 7.4)
        XCTAssertGreaterThan(try XCTUnwrap(points[0].limits?.upper), try XCTUnwrap(points[1].limits?.upper))
        XCTAssertThrowsError(try ControlCharts.subgroups([1, 2, 3],
            grouping: .identifiers([.text("A"), .missing, .text("B")]), dispersion: .range))
        let run = AnalysisRun(title: "X̄–R", worksheet: "Process", inputs: ["value"], metrics: [],
                              controlCharts: result.series)
        let project = SigmaProject(workbook: Workbook(name: "Process", sheets: []), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    private func sample(_ name: String) throws -> [Column] {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_CONTROL_SAMPLES"] else {
            throw XCTSkip("MINITAB_CONTROL_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("\(name).MWX"))
            .sheets[0].columns
    }

    private func values(_ name: String, in columns: [Column]) throws -> Column {
        try XCTUnwrap(columns.first { $0.name == name }, name)
    }
}
