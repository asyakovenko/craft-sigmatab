import XCTest
@testable import SigmaCore

final class NormalCapabilityTests: XCTestCase {
    func testBenchmarkZSurvivesRoundedAndVanishingTailAreas() throws {
        let col = Column(id: "C1", name: "X", kind: .numeric, values: [-1, 0, 1].map(Cell.number))
        let book = Workbook(name: "Z", sheets: [Worksheet(id: 1, name: "W", rowCount: 3, columns: [col])])
        // Sample mean 0, sample deviation 1. Two-sided references use SciPy log_ndtr / ndtri_exp.
        for (spec, z) in [("USPEC -9", -9.0), ("LSPEC 8", -8), ("USPEC 40", 40), ("LSPEC -100", 100),
                          ("LSPEC 8;\nUSPEC 9", -8.000022340235553),
                          ("LSPEC -10;\nUSPEC -9", -9.00000741271892),
                          ("LSPEC -37.52751352334733;\nUSPEC 37.55491469952402", 37.5193793471445),
                          ("LSPEC -37.53;\nUSPEC 37.53", 37.51153940144473),
                          ("LSPEC -37.54;\nUSPEC 37.54", 37.52154431448089),
                          ("LSPEC -40;\nUSPEC 40", 39.982678384861636),
                          ("LSPEC -1e-20;\nUSPEC 1e-20", -9.286412105467555),
                          ("LSPEC 8;\nUSPEC 8.000000000000002", -11.272455721491546)] {
            let cmd = "CAPA C1 1;\n\(spec);\nOVERALL;\nZBENCH;\nPP C2."
            let result = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(project, saved)
            let fit = try XCTUnwrap(saved.runs.first?.normalCapability)
            let table = fit.exportTables.first { $0.title == "Общая пригодность" }
            for value in [fit.overall?.benchmark, table?.rows.first?[1].number, saved.workbook.sheets[0].columns.last?.values.first?.number] {
                XCTAssertEqual(value ?? .nan, z, accuracy: 1e-11, spec)
            }
        }
    }

    func testBenchmarkZLegacyDataAndCollapsedTransformedLimits() throws {
        let col = Column(id: "C1", name: "X", kind: .numeric, values: [1, 2, 3].map(Cell.number))
        let fit = try NormalCapability.fit([col], grouping: .size(1), options: .init(upper: 3))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fit)) as? [String: Any])
        var overall = try XCTUnwrap(json["overall"] as? [String: Any])
        func decode() throws -> NormalCapability.Result {
            json["overall"] = overall
            let data = try JSONSerialization.data(withJSONObject: json)
            return try JSONDecoder().decode(NormalCapability.Result.self, from: data)
        }
        overall["tailBenchmark"] = nil
        let legacy = try decode()
        try legacy.validate()
        XCTAssertEqual(legacy.overall?.benchmark ?? .nan, 1, accuracy: 1e-14)
        overall["tailBenchmark"] = -9.0
        XCTAssertThrowsError(try decode().validate())

        // A one-ulp interval can disappear when its two endpoints are transformed separately.
        let data = Column(id: "C1", name: "X", kind: .numeric, values: [50, 100, 150].map(Cell.number))
        let cases: [(Double?, JohnsonTransformation.Family?, Double, Double)] = [
            (0, nil, -8.221436570199792, 4.263311579063652e-17),
            (-1, nil, -8.252404972407513, 3.413336894306421e-17),
            (2, nil, -8.209877927779576, 4.688366168706595e-17),
            (nil, .lognormal, -8.221436570199792, 4.263311579063652e-17),
            (nil, .bounded, -8.218294737504108, 4.3117591352239394e-17),
            (nil, .unbounded, -8.221432053176903, 4.263455854611077e-17)
        ]
        for (lambda, family, z, pp) in cases {
            var options = NormalCapability.Options(lower: 100, upper: 100.0.nextUp)
            options.scope = .overall
            options.boxCox = lambda != nil
            options.lambda = lambda
            if let family {
                let scale: Double? = family == .lognormal ? nil : (family == .bounded ? 200 : 1)
                options.johnsonParameters = .init(family: family, gamma: 0, eta: 1, epsilon: 0, lambda: scale)
            }
            let fit = try NormalCapability.fit([data], grouping: .size(1), options: options)
            XCTAssertEqual(fit.overall?.benchmark ?? .nan, z, accuracy: 1e-11)
            XCTAssertEqual(fit.overall?.spread?.estimate ?? .nan, pp, accuracy: pp * 1e-12)
        }
    }

    func testBoxCoxWidthAcrossExtremeScalesAndAtIdentity() throws {
        for lambda in [-0.001, 0.001, 1.0] {
            let identity = lambda == 1
            let data = identity ? [11.0, 12, 13] : [1e-70, 1, 1e70]
            let col = Column(id: "C1", name: "X", kind: .numeric, values: data.map(Cell.number))
            var options = NormalCapability.Options(lower: identity ? 9 : 1e-200, upper: identity ? 15 : 1e200)
            options.scope = .overall
            options.boxCox = true
            options.lambda = lambda
            let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
            let pp = try XCTUnwrap(fit.overall?.spread?.estimate)
            XCTAssertEqual(pp, identity ? 1 : 0.98108761273438, accuracy: identity ? 0 : 1e-13)
            XCTAssertEqual(pp >= 1, identity)
        }
    }

    func testBenchmarkZWithSmallTransformedDispersion() throws {
        for (r, z) in [(1e-4, -6.447932531994767), (1e-7, -5.303848826413837), (1e-10, -3.860006105913618)] {
            let data = [100 - r, 100, 100 + r]
            let col = Column(id: "C1", name: "X", kind: .numeric, values: data.map(Cell.number))
            var options = NormalCapability.Options(lower: 100, upper: 100.0.nextUp)
            options.boxCox = true
            options.lambda = 0
            let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
            let overall = try XCTUnwrap(fit.overall)
            XCTAssertEqual(overall.benchmark ?? .nan, z, accuracy: 1e-11)
            XCTAssertEqual(overall.expected.total ?? .nan, erfc(z / sqrt(2)) / 2, accuracy: 1e-14)
            XCTAssertEqual(fit.mean, data.map { log($0) }.reduce(0, +) / 3, accuracy: 1e-14)
        }
    }

    func testOneSidedBenchmarkRetainsCurvatureForAdjacentMeasurements() throws {
        // At x ± h the first-order offsets cancel. For h = one ulp, the
        // next term in Z beyond h f″(x)/(2√2 f′(x)) is below binary64 precision.
        func check(_ x: Double, _ power: Double?, _ family: JohnsonTransformation.Family?,
                   _ curvature: Double, scale: Double? = nil) throws {
            let h = x.ulp
            let col = Column(id: "C1", name: "X", kind: .numeric, values: [x-h, x+h].map(Cell.number))
            for lower in [true, false] {
                var options = NormalCapability.Options(lower: lower ? x : nil, upper: lower ? nil : x)
                options.scope = .overall
                options.boxCox = power != nil
                options.lambda = power
                if let family {
                    options.johnsonParameters = .init(family: family, gamma: -0.375, eta: 1.5, epsilon: 0, lambda: scale)
                }
                let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
                let expected = (lower ? h : -h) * curvature / (2 * sqrt(2))
                let model = try XCTUnwrap(fit.overall)
                XCTAssertEqual(try XCTUnwrap(model.benchmark), expected, accuracy: abs(expected)*1e-12)
                XCTAssertEqual(try XCTUnwrap(model.centered?.estimate), expected/3, accuracy: abs(expected)*1e-12)
            }
        }
        try check(1, 0.5, nil, -0.5)
        try check(1.25, -0.01, nil, -1.01/1.25)
        try check(1.5, 2, nil, 1/1.5)
        try check(1.5, nil, .lognormal, -1/1.5)
        try check(1.125, nil, .unbounded, -16/(17*1.125), scale: 1.125/4)
        try check(1.5, nil, .bounded, -1/3.0, scale: 4.5)
        try check(1.5, nil, .bounded, 0, scale: 3)
    }

    func testLogarithmicCenterWhenOriginalHalfStepUnderflows() throws {
        for x in [0x1p-1040, Double.leastNormalMagnitude] {
            let col = Column(id: "C1", name: "X", kind: .numeric, values: [x, x.nextUp].map(Cell.number))
            var options = NormalCapability.Options(lower: x)
            options.scope = .overall
            options.boxCox = true
            options.lambda = 0
            let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
            let model = try XCTUnwrap(fit.overall)
            let sigma = log1p(x.ulp / x) / sqrt(2)
            XCTAssertEqual(model.sigma, sigma, accuracy: sigma*1e-12)
            XCTAssertEqual(try XCTUnwrap(model.benchmark), 1/sqrt(2), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(model.centered?.estimate), 1/(3*sqrt(2)), accuracy: 1e-12)
        }
    }

    func testBenchmarkAfterLowerOrderTermsCancel() throws {
        // For q = 2^26 + 2^12 and u = 2^-52, E[X²] - a² is exactly u²/2.
        let q = 0x1p26 + 0x1p12
        let a = q * (q+1) * Double.ulpOfOne
        let pair = [a-(q+1)*Double.ulpOfOne, a+q*Double.ulpOfOne]
        var options = NormalCapability.Options(lower: a)
        options.scope = .overall
        options.boxCox = true
        options.lambda = 2
        let x = Column(id: "C1", name: "X", kind: .numeric, values: pair.map(Cell.number))
        let fit = try NormalCapability.fit([x], grouping: .size(1), options: options)
        XCTAssertEqual(try XCTUnwrap(fit.overall?.benchmark), 5.84797921096215e-25, accuracy: 1e-36)

        // Around the SU inflection the first and third powers sum to zero.
        // Reference from 100-digit log(x + sqrt(1 + x²)).
        let series = [-8.0, -7, 1, 5, 9].map { Cell.number(1 + $0 * 0x1p-20) }
        let y = Column(id: "C1", name: "Y", kind: .numeric, values: series)
        var su = NormalCapability.Options(lower: 1)
        su.scope = .overall
        su.johnsonParameters = .init(family: .unbounded, gamma: 0, eta: 1, epsilon: 1, lambda: 1)
        let result = try NormalCapability.fit([y], grouping: .size(1), options: su)
        XCTAssertEqual(try XCTUnwrap(result.overall?.benchmark), 2.1080495085587607e-23, accuracy: 1e-34)
    }

    func testAutomaticBoxCoxLogOptimumAndExactCapabilityAtDifferentScales() throws {
        // At the optimum the three measurements are equally spaced in log units.
        // The limits are exactly three sample standard deviations from the mean.
        for exponent in [-200, 0, 200] {
            for k in [1, 2, 120, 250] {
                func point(_ step: Int) -> Double {
                    Double(sign: .plus, exponent: exponent + k*step, significand: 1)
                }
                let x = Column(id: "C1", name: "X", kind: .numeric, values: [-1, 0, 1].map { .number(point($0)) })
                for size in [0, 1, 3] {
                    var options = NormalCapability.Options(lower: point(-3), upper: point(3))
                    options.boxCox = true
                    if size == 0 { options.scope = .overall }
                    let fit = try NormalCapability.fit([x], grouping: .size(max(1, size)), options: options)
                    XCTAssertEqual(fit.lambda, 0)
                    let model = try XCTUnwrap(fit.overall)
                    XCTAssertEqual(model.sigma, Double(k)*log(2), accuracy: 1e-12)
                    XCTAssertEqual(model.spread?.estimate, 1)
                    XCTAssertEqual(model.centered?.estimate, 1)
                }
            }
        }
    }

    func testLogarithmicCapabilityRestoresWithinAndBetweenComponents() throws {
        let x = Column(id: "C1", name: "X", kind: .numeric, values: [1, 2, 4, 8].map(Cell.number))
        var options = NormalCapability.Options(upper: 16)
        options.boxCox = true
        options.lambda = 0
        options.estimator = .ranges
        options.betweenWithin = .init()
        let fit = try NormalCapability.fit([x], grouping: .size(2), options: options)
        let components = try XCTUnwrap(fit.components)
        XCTAssertEqual(components.within, log(2)/1.128, accuracy: 1e-14)
        XCTAssertEqual(fit.within?.sigma, components.combined)
        try fit.validate()
    }

    func testLogarithmicCapabilityRetainsLocalDifferencesAcrossSubgroups() throws {
        for s in [0x1p-200, 1, 0x1p200] {
            var options = NormalCapability.Options(upper: 4*s)
            options.boxCox = true
            options.lambda = 0
            options.withinCorrection = false
            let x = Column(id: "C1", name: "X", kind: .numeric, values: [s, s.nextUp, 2*s, (2*s).nextUp].map(Cell.number))
            let fit = try NormalCapability.fit([x], grouping: .size(2), options: options)
            let expected = log1p(Double.ulpOfOne) / sqrt(2)
            XCTAssertEqual(try XCTUnwrap(fit.within?.sigma), expected, accuracy: expected * 1e-12)

            options.upper = nil
            options.lower = s.nextUp
            options.scope = .overall
            let y = Column(id: "C1", name: "Y", kind: .numeric, values: [s/2, s, 2*s].map(Cell.number))
            let result = try NormalCapability.fit([y], grouping: .size(1), options: options)
            let z = -log1p(Double.ulpOfOne) / log(2)
            XCTAssertEqual(try XCTUnwrap(result.overall?.benchmark), z, accuracy: abs(z)*1e-12)
        }
    }

    func testAutomaticBoxCoxDoesNotChooseAnExtremePowerOnAFlatGrid() throws {
        for s in [1.0, 0x1p250] {
            let q = 1.0 + 0x1p-26
            let x = Column(id: "C1", name: "X", kind: .numeric, values: [s, s*q, s*q*q].map(Cell.number))
            var options = NormalCapability.Options(upper: 2*s)
            options.boxCox = true
            let fit = try NormalCapability.fit([x], grouping: .size(1), options: options)
            XCTAssertEqual(fit.lambda, 0)
            XCTAssertEqual(try XCTUnwrap(fit.overall?.sigma), log(q), accuracy: 1e-20)
        }
    }

    func testLogarithmicCapabilityWorksWithNonbinaryMeasurementUnits() throws {
        for s in [3.25, 6.5, 7] {
            let x = Column(id: "C1", name: "X", kind: .numeric, values: [s/2, s, 2*s].map(Cell.number))
            var options = NormalCapability.Options(lower: s/8, upper: 8*s)
            options.scope = .overall
            options.boxCox = true
            options.lambda = 0
            let fit = try NormalCapability.fit([x], grouping: .size(1), options: options)
            XCTAssertEqual(fit.overall?.spread?.estimate, 1)
            XCTAssertEqual(fit.overall?.centered?.estimate, 1)
        }
    }

    func testAutomaticPowerDoesNotFlattenTheOnlyVaryingSubgroup() throws {
        let x = Column(id: "C1", name: "X", kind: .numeric, values: [0x1p-40, 0x1p-40, 1, 2].map(Cell.number))
        var options = NormalCapability.Options(upper: 4)
        options.boxCox = true
        let fit = try NormalCapability.fit([x], grouping: .size(2), options: options)
        XCTAssertEqual(fit.lambda, -5)
        XCTAssertGreaterThan(try XCTUnwrap(fit.within?.sigma), 0)
    }

    func testDCAPAResolvesRoundingBoundaryBeforeStoringTransformation() throws {
        for k in [24, 26] {
            let step = Double(sign: .plus, exponent: -k, significand: 1)
            let values = (-2...2).map { 1 + Double($0)*step }
            let x = Column(id: "C1", name: "X", kind: .numeric, values: values.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "W", rowCount: values.count, columns: [x])
            let result = try SessionCommands.execute("DCAPA C1 1;\nBOXCOX;\nSTORE C2.",
                                                     workbook: Workbook(name: "Z", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            // The mathematical optimum is just below 0.75, even if its
            // nearest binary64 representation is 0.75.
            XCTAssertEqual(result.reports.first?.distributionIdentification?.lambda, 0.5)
            let stored = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C2" })
            XCTAssertEqual(stored.values, values.map { .number(sqrt($0)) })
        }
    }

    func testAutomaticBoxCoxDetectsShallowMinimumForMovingRanges() throws {
        for exponent in [-200, 0, 200] {
            for reverse in [true, false] {
                let s = Double(sign: .plus, exponent: exponent, significand: 1)
                let data = [-1.0, 0, 1].map { 1 + $0 * 0x1p-21 }
                let x = Column(id: "C1", name: "X", kind: .numeric,
                               values: (reverse ? Array(data.reversed()) : data).map { .number(s*$0) })
                var options = NormalCapability.Options(upper: 2*s)
                options.boxCox = true
                let fit = try NormalCapability.fit([x], grouping: .size(1), options: options)
                XCTAssertEqual(try XCTUnwrap(fit.lambda), 0.49999999999998296, accuracy: 1e-8)
            }
        }
    }

    func testAutomaticBoxCoxScalingUsesOnlyVaryingRanges() throws {
        for direction in [-1, 1] {
            let values = [-200, -200, 200, 201].map { Cell.number(Double(sign: .plus, exponent: direction * $0, significand: 1)) }
            for grouped in [true, false] {
                var data = values
                if !grouped { data.insert(.missing, at: 2) }
                let x = Column(id: "C1", name: "X", kind: .numeric, values: data)
                let layout = try NormalCapabilityDispersion.layout([x], grouping: .size(grouped ? 2 : 1))
                let power = try NormalCapabilityDispersion.boxCox(layout, method: grouped ? .pooled : .averageMovingRange,
                                                                  options: .init(), cancellation: {})
                XCTAssertEqual(power, -5 * Double(direction))
            }
        }
    }

    func testBoxCoxRefinementBelowDistributionRoundingBoundary() throws {
        let x = Column(id: "C1", name: "X", kind: .numeric, values: [1, 1.4573021182097943, 2].map(Cell.number))
        var options = NormalCapability.Options(upper: 4)
        options.boxCox = true
        let fit = try NormalCapability.fit([x], grouping: .size(1), options: options)
        let power = try XCTUnwrap(fit.lambda)
        XCTAssertLessThan(power, 0.25)
        XCTAssertEqual(power, 0.2499998, accuracy: 2e-7)
    }

    func testLogarithmicMeanNearOne() throws {
        let h = 0x1p-26
        let col = Column(id: "C1", name: "X", kind: .numeric, values: [1-2*h, 1-h, 1, 1+h, 1+2*h].map(Cell.number))
        var options = NormalCapability.Options(upper: 1)
        options.scope = .overall
        options.boxCox = true
        options.lambda = 0
        let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
        XCTAssertEqual(fit.mean, (log1p(-h*h) + log1p(-4*h*h))/5, accuracy: 1e-29)
    }

    func testSmallBoxCoxPowerAndNarrowSpecification() throws {
        let col = Column(id: "C1", name: "X", kind: .numeric, values: [99.9, 100, 100.1].map(Cell.number))
        var options = NormalCapability.Options(lower: 99.5, upper: 99.5001)
        options.scope = .overall
        options.boxCox = true
        options.lambda = 0.001
        let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
        XCTAssertEqual(fit.overall?.benchmark ?? .nan, -5.941835373615768, accuracy: 1e-11)
    }

    func testBenchmarkZPreservesSmallNegativeValuesWithOneLimitAtTheMean() throws {
        let col = Column(id: "C1", name: "X", kind: .numeric, values: [-1, 0, 1].map(Cell.number))
        for (limit, z) in [(5.0, -7.185289350398712e-7), (10, -1.9100139038893453e-23),
                           (15, -9.201747670412302e-51), (30, -1.2299307865316764e-197)] {
            for bounds in [(0.0, limit), (-limit, 0.0)] {
                var options = NormalCapability.Options(lower: bounds.0, upper: bounds.1)
                options.scope = .overall
                let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
                XCTAssertEqual(fit.overall?.benchmark ?? .nan, z, accuracy: abs(z) * 1e-12)
            }
        }
    }

    func testBenchmarkZUsesRemainderAtLargestFiniteDistance() throws {
        var options = NormalCapability.Options(upper: 0x1.8p1023)
        options.historicalMean = 0x1p970
        options.historicalSigma = 0.75
        options.tolerance = 2
        options.scope = .within
        let col = Column(id: "C1", name: "X", kind: .numeric, values: [-1, 0, 1].map(Cell.number))
        let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
        XCTAssertEqual(fit.within?.benchmark, Double.greatestFiniteMagnitude)
    }

    func testWideSpecificationPreservesIndicesAndProject() throws {
        let s = 0x1p1020
        let limit = 9 * s
        let x = [-s, 0, s, 0]
        // The width 18s overflows, while within sigma is s√(2/π) and overall sigma is s√(2/3).
        let cp = 3 * sqrt(Double.pi / 2), pp = 3 * sqrt(1.5)
        let column = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Wide", rowCount: 4, columns: [column])
        let output = try SessionCommands.execute("""
            CAPA C1 2;
              LSPEC -\(limit);
              USPEC \(limit);
              CP C2;
              PPK C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(output.issue)
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored, project)
        let fit = try XCTUnwrap(restored.runs.first?.normalCapability)
        let other = try Statistics.capability(x, subgroup: 2, lower: -limit, upper: limit)
        for actual in [fit.within?.spread?.estimate, fit.within?.centered?.estimate, fit.ccpk, other.cp, other.cpk] {
            XCTAssertEqual(try XCTUnwrap(actual), cp, accuracy: 1e-12)
        }
        for actual in [fit.overall?.spread?.estimate, fit.overall?.centered?.estimate, other.pp, other.ppk] {
            XCTAssertEqual(try XCTUnwrap(actual), pp, accuracy: 1e-12)
        }
        XCTAssertEqual(try value("C2", output), cp, accuracy: 1e-12)
        XCTAssertEqual(try value("C3", output), pp, accuracy: 1e-12)
    }

    func testWideOneSidedDistancePreservesTailProbability() throws {
        let s = 0x1p1020
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [-s, 0, s, 0].map(Cell.number))
        for sign in [-1.0, 1.0] {
            var options = NormalCapability.Options(lower: sign < 0 ? -9*s : nil, upper: sign > 0 ? 9*s : nil)
            options.historicalMean = -sign * 9 * s
            options.historicalSigma = 8 * s
            let fit = try NormalCapability.fit([column], grouping: .size(2), options: options)
            XCTAssertEqual(fit.within?.centered?.estimate, 0.75)
            XCTAssertEqual(try XCTUnwrap(fit.within?.expected.total), 0.0122244726550447, accuracy: 1e-15)
        }
    }

    func testPooledConstantGroupFarFromVariationScale() throws {
        // Constant group contributes one degree of freedom, no sum of squares.
        let s = 0x1p-1000
        let x = Column(id: "C1", name: "X", kind: .numeric,
                       values: [0x1p1000, 0x1p1000, -s, s].map(Cell.number))
        var options = NormalCapability.Options(upper: 3.3851375012865375 * s)
        options.historicalMean = 0
        options.scope = .within
        options.showGraph = false
        let model = try NormalCapability.fit([x], grouping: .size(2), options: options)
        XCTAssertEqual(model.within?.centered?.estimate, 1.0.nextDown)
        XCTAssertThrowsError(try EqualVariances.sumOfSquares([-s, s], scale: s, cancellation: {
            throw CancellationError()
        })) { XCTAssertTrue($0 is CancellationError) }
    }

    func testPooledIndicesPreserveLimitDecisionsThroughSave() throws {
        // Independent 85-digit reference for the binary64 observations and limits.
        let x = [37.0, 34, -22, -5, -27, 34, 10, -26]
        let col = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
        let book = Workbook(name: "Threshold", sheets: [Worksheet(id: 1, name: "W", rowCount: 8, columns: [col])])
        for (lower, upper, threshold) in [(-77.88840729794377, 86.63840729794377, 1.0),
                                           (-105.03533170626521, 113.78533170626521, 1.33)] {
            var oneSided = NormalCapability.Options(upper: upper)
            for target: Double? in [nil, 4.375] {
                oneSided.target = target
                let fitted = try NormalCapability.fit([col], grouping: .size(2), options: oneSided)
                XCTAssertEqual(fitted.ccpk, threshold.nextDown)
                XCTAssertEqual(fitted.ccpk, fitted.within?.centered?.estimate)
            }
            let output = try SessionCommands.execute("""
                CAPA C1 2;
                  LSPEC \(lower);
                  USPEC \(upper);
                  CP C2;
                  CPK C3.
                """, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            let model = try XCTUnwrap(saved.runs.first?.normalCapability?.within)
            let other = try Statistics.capability(x, subgroup: 2, lower: lower, upper: upper)
            let numbers: [Double?] = [model.spread?.estimate, model.centered?.estimate, other.cp, other.cpk,
                                      try value("C2", output), try value("C3", output)]
            XCTAssertEqual(numbers, Array(repeating: threshold.nextDown, count: numbers.count))
        }
        let groups = Column(id: "C2", name: "Lot", kind: .text,
                            values: ["a", "a", "b", "b", "c", "c", "d", "d"].map(Cell.text))
        for (within, correction, limit) in [(true, true, 113.78533170626521), (true, false, 107.21913662188038),
                                           (false, true, 120.71022088881276), (false, false, 116.64203128033625)] {
            for upper in [limit, limit.nextUp] {
                var options = NormalCapability.Options(upper: upper)
                options.estimator = .pooled
                options.withinCorrection = correction
                options.overallCorrection = correction
                let fit = try NormalCapability.fit([col], grouping: .identifiers(groups), options: options)
                let model = try XCTUnwrap(within ? fit.within : fit.overall)
                XCTAssertNil(model.spread)
                XCTAssertEqual(model.centered?.estimate, upper == limit ? 1.33.nextDown : 1.33)
            }
        }
    }

    func testWeightedCCPKUsesTargetAndRespectsHistoricalSigma() throws {
        let x = Column(id: "C1", name: "X", kind: .numeric,
                       values: (0..<8).flatMap { _ in [Cell.number(-1), .number(1)] })
        for (method, limit, threshold) in [(NormalCapability.Estimator.ranges, 5.319148936170213, 1.0),
                                           (.deviations, 7.072090865113009, 1.33)] {
            // Moving the target by 0.5 changes CCPK but leaves Cpk tied to the mean.
            for edge in [limit.nextDown, limit] {
                var options = NormalCapability.Options(upper: edge + 0.5, target: 0.5)
                options.estimator = method
                let fitted = try NormalCapability.fit([x], grouping: .size(2), options: options)
                XCTAssertEqual(try XCTUnwrap(fitted.ccpk) >= threshold, edge >= limit)
                XCTAssertGreaterThan(try XCTUnwrap(fitted.within?.centered?.estimate), threshold)
                options.historicalSigma = 2
                let known = try NormalCapability.fit([x], grouping: .size(2), options: options)
                XCTAssertEqual(known.ccpk, edge / 6)
                XCTAssertEqual(known.within?.centered?.estimate, (edge + 0.5) / 6)
            }
        }
    }

    func testWeightedIndicesPreserveDecisionsAtTheLastRepresentableStep() throws {
        for (method, limit, threshold) in [(NormalCapability.Estimator.ranges, 5.319148936170213, 1.0),
                                           (.ranges, 7.074468085106383, 1.33),
                                           (.deviations, 7.072090865113009, 1.33)] {
            // A symmetric pair has range 2 and sample deviation sqrt(2).
            // Corrected within sigma is 2 / 1.128 or sqrt(pi).
            for scale in [0x1p-550, 1.0, 0x1p480] {
                let x = Column(id: "C1", name: "X", kind: .numeric,
                               values: (0..<8).flatMap { _ in [Cell.number(-scale), .number(scale)] })
                for edge in [limit.nextDown, limit, limit.nextUp] {
                    var options = NormalCapability.Options(lower: -edge * scale, upper: edge * scale, target: 0)
                    options.estimator = method
                    let fit = try NormalCapability.fit([x], grouping: .size(2), options: options)
                    let model = try XCTUnwrap(fit.within)
                    for value in [model.spread?.estimate, model.centered?.estimate, fit.ccpk] {
                        XCTAssertEqual(try XCTUnwrap(value) >= threshold, edge >= limit)
                    }
                }
            }
        }
    }

    func testC4AwayFromSmallSubgroups() {
        for (df, expected) in [(255, 0.9990200907808635), (256, 0.9990239166630329),
                               (257, 0.9990277127865077), (91710, 0.9999972740196353),
                               (100001, 0.9999975000281247), (500000, 0.999999500000125)] {
            XCTAssertEqual(Statistics.c4(degreesOfFreedom: Double(df)), expected, "df=\(df)")
        }
    }

    func testCapabilityIndicesDoNotRoundUpAcrossOne() throws {
        // For the exact binary64 inputs, 0.03 / (3 × 0.01) rounds to 1.nextDown.
        // The next representable limit rounds to 1. Both distances used to give 1.
        for e in [-562, 0, 510, 1017] {
            let unit = Double(sign: .plus, exponent: e, significand: 1)
            let s = 0.01 * unit
            let values: [Double?] = [-s, 0, s, nil]
            let column = Column(id: "C1", name: "Sample", kind: .numeric,
                                values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: 4)
            let rms = Column(id: "C1", name: "RMS", kind: .numeric, values: [-s, s, s, -s].map(Cell.number))
            for (limit, expected) in [(0.03, Double(1).nextDown), (0.03.nextUp, 1.0)] {
                let d = limit * unit
                let other = try Statistics.capability(values, subgroup: 2, lower: -d, upper: d)
                var options = NormalCapability.Options(lower: -d, upper: d, target: 0)
                options.historicalSigma = s
                let fit = try NormalCapability.fit([column], grouping: .size(2), options: options)
                let target = try NormalCapability.fit([rms], grouping: .size(2), options: options)
                let indices: [Double?] = [
                    fit.within?.spread?.estimate, fit.within?.centered?.estimate,
                    fit.overall?.spread?.estimate, fit.overall?.centered?.estimate,
                    other.pp, other.ppk, fit.ccpk, target.cpm?.estimate
                ]
                XCTAssertEqual(indices, Array(repeating: expected, count: 8), "scale 2^\(e), limit \(limit)")
            }
        }
    }

    func testCapabilityIncludesRemainderFromLimitSubtraction() throws {
        let s = 0.01
        for sign in [-1.0, 1.0] {
            for shifted in [false, true] {
                let m = shifted ? sign * 0.015.nextUp : 0
                let l = shifted ? -0.015 : -0.03
                let u = shifted ? 0.09 : 0.03.nextUp
                let lower = sign > 0 ? l : -u
                let upper = sign > 0 ? u : -l
                let values: [Double?] = [m-s, m, m+s, nil]
                let column = Column(id: "C1", name: "Sample", kind: .numeric,
                                    values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: 4)
                let other = try Statistics.capability(values, subgroup: 2, lower: lower, upper: upper)
                var options = NormalCapability.Options(lower: lower, upper: upper, target: shifted ? m : nil)
                options.historicalSigma = s
                let fit = try NormalCapability.fit([column], grouping: .size(2), options: options)
                XCTAssertEqual(fit.ccpk, 1)
                if shifted {
                    XCTAssertEqual(fit.within?.centered?.estimate, 1)
                    XCTAssertEqual(fit.overall?.centered?.estimate, 1)
                    XCTAssertEqual(other.ppk, 1)
                    let rms = Column(id: "C1", name: "RMS", kind: .numeric,
                                     values: [m-s, m+s, m+s, m-s].map(Cell.number))
                    let target = try NormalCapability.fit([rms], grouping: .size(2), options: options)
                    XCTAssertEqual(target.cpm?.estimate, 1)
                } else {
                    XCTAssertEqual(fit.within?.spread?.estimate, 1)
                    XCTAssertEqual(fit.overall?.spread?.estimate, 1)
                    XCTAssertEqual(other.pp, 1)
                    XCTAssertEqual(other.ppk, Double(1).nextDown)
                }
            }
        }
    }

    func testCapabilityIndexRoundsSubnormalHalfStepsOnce() throws {
        // Nearest binary64 results of exact rational division.
        for sign in [-1.0, 1.0] {
            let index = try NormalCapability.index(NormalCapability.distance(3.759884011536016e-308 * sign, 0), sigma: 1.8570090992282218, divisor: 6)
            XCTAssertEqual(index, sign * Double(bitPattern: 0x26d30b90c1673))
            let half = try NormalCapability.index(NormalCapability.distance(sign * Double.leastNonzeroMagnitude, 0), sigma: 1, divisor: 2)
            XCTAssertEqual(half, 0)
            let oneAndAHalf = try NormalCapability.index(NormalCapability.distance(sign * 3 * Double.leastNonzeroMagnitude, 0), sigma: 1, divisor: 2)
            XCTAssertEqual(oneAndAHalf, sign * 2 * Double.leastNonzeroMagnitude)
        }
    }

    func testMovingRangeCapabilityKeepsDecisionWhenSeriesIsReversed() throws {
        // Only one nonzero range, so MR-bar is exactly 1/10000 in either order.
        let sigma = 1.0 / 10_000 / 1.128
        let upper = 1.0 / 10_001 + 3 * sigma * (1 + 1e-10)
        for spike in [0, 10_000] {
            var values = Array(repeating: Cell.number(0), count: 10_001)
            values[spike] = .number(1)
            let column = Column(id: "C1", name: "X", kind: .numeric, values: values)
            let result = try NormalCapability.fit([column], grouping: .size(1), options: .init(lower: -1, upper: upper))
            let within = try XCTUnwrap(result.within)
            XCTAssertEqual(within.sigma / sigma, 1, accuracy: 1e-12)
            let cpk = try XCTUnwrap(within.centered?.estimate)
            XCTAssertEqual(cpk, 1 + 1e-10, accuracy: 1e-12)
            XCTAssertGreaterThan(cpk, 1)
        }
    }

    func testChiSquareTailNearOneAndSmallPositiveQuantiles() throws {
        let p = 1.0.nextDown
        // At two degrees of freedom the survival function is exp(-x/2).
        XCTAssertEqual(try ChiSquare.quantile(p, df: 2), -2 * log1p(-p), accuracy: 1e-11)
        XCTAssertEqual(try ChiSquare.quantile(p, df: 2, upperTail: true) / (-2 * log(p)), 1, accuracy: 1e-11)
        XCTAssertEqual(try ChiSquare.quantile(1e-100, df: 2) / 2e-100, 1, accuracy: 1e-11)
        XCTAssertEqual(try ChiSquare.quantile(p, df: 1_999_999), 2016462.360032194, accuracy: 1e-5)
        XCTAssertEqual(try ChiSquare.quantile(p, df: 1_999_999, upperTail: true), 1983624.1685433614, accuracy: 1e-5)
    }

    func testLargeChiSquareQuantilesForTargetIntervals() throws {
        // Independent integration of the standardized gamma density on each side of the switch.
        // For df=1e8 the lower quantile was also checked by a 60-digit lower gamma series.
        for (df, lower, upper) in [(1_999_999.0, 1988795.3223782417, 2011243.3370166733),
                                   (2_000_000.0, 1988796.3195722424, 2011244.3398226723),
                                   (2_000_001.0, 1988797.3167662441, 2011245.3426286706),
                                   (1e8, 99920654.64590947, 100079386.01350084)] {
            XCTAssertEqual(try ChiSquare.quantile(1e-8, df: df), lower, accuracy: df * 1e-11)
            XCTAssertEqual(try ChiSquare.quantile(1e-8, df: df, upperTail: true), upper, accuracy: df * 1e-11)
        }
    }

    func testTargetIntervalsSurviveVerySmallDispersionAndProjectRestore() throws {
        for s in [0x1p-11, 0x1p-257, 0x1p-560] {
            let values = Array(repeating: [-s, s], count: 4).flatMap { $0 }.map(Cell.number)
            let column = Column(id: "C1", name: "X", kind: .numeric, values: values)
            let sheet = Worksheet(id: 1, name: "Targets", rowCount: 8, columns: [column])
            let output = try SessionCommands.execute("""
                CAPA C1 2;
                  LSPEC -5;
                  USPEC 5;
                  TARGET 1;
                  TWOCI;
                  LCPM C2;
                  UCPM C3;
                  CPKL C4;
                  CPKU C5;
                  PPKL C6;
                  PPKU C7.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, "\(s)")
            guard output.issue == nil else { continue }
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            let fit = try XCTUnwrap(restored.runs.first?.normalCapability)
            // df = 8(1 + h²/(1 + 2h)), h = 7/(8s²). At the two smallest scales
            // both Cpm bounds round to the point estimate in binary64.
            let lo = s == 0x1p-11 ? 1.332850883795322 : 4.0 / 3
            let hi = s == 0x1p-11 ? 1.3338154625800192 : 4.0 / 3
            XCTAssertEqual(try XCTUnwrap(fit.cpm?.lower), lo, accuracy: 1e-11)
            XCTAssertEqual(try XCTUnwrap(fit.cpm?.upper), hi, accuracy: 1e-11)
            XCTAssertEqual(try value("C2", output), lo, accuracy: 1e-11)
            XCTAssertEqual(try value("C3", output), hi, accuracy: 1e-11)
            for (id, df, k) in [(4, 4.0, 5 * sqrt(Double.pi) / 8), (6, 7.0, 5 * sqrt(7.0 / 8) / 3)] {
                let margin = 1.959963984540054 * sqrt(s * s / 72 + k * k / (2 * df))
                XCTAssertEqual(try value("C\(id)", output) * s, k - margin, accuracy: 1e-11)
                XCTAssertEqual(try value("C\(id + 1)", output) * s, k + margin, accuracy: 1e-11)
            }
        }
    }

    // Independent Decimal/Fraction pilot, seed 20261227.
    func testPooledIndicesAtExtremeScales() throws {
        let cases: [(String, [Double], Int, Double, Double, [Double])] = [
            ("9351", [0, 2e-162, 2.6e-161, 3e-162, -1.8e-161, 0, -2e-162, 2e-161], 4, -3.7e-161, 6.099999999999999e-161,
             [1.1189068494092218, 0.9333738259102438, 1.199982150692775, 1.0010055185625957]),
            ("scale", [0, 4e-162], 2, -8.8e-162, 1.28e-161,
             [1.0155412503859613, 1.0155412503859613, 1.2727922061357855, 1.2727922061357855]),
            ("zero_sigma", [0, 1e-170], 2, -1e-170, 1e-170,
             [0.37612638903183754, 0.18806319451591877, 0.4714045207910317, 0.23570226039551584]),
            ("variance_overflow", [0, 1e155], 2, -1e155, 1e155,
             [0.37612638903183754, 0.18806319451591877, 0.4714045207910317, 0.23570226039551584]),
            ("width_overflow", [-0.25, 0.25], 2, -5e307, 5e307,
             [3.7612638903183753e307, 3.7612638903183753e307, 4.714045207910316e307, 4.714045207910316e307]),
            ("edge_overflow", [0, 0.5], 2, 1e308, 1.1e308,
             [3.7612638903183736e306, -7.522527780636751e307, 4.714045207910315e306, -9.428090415820633e307]),
            ("pooled_sum_overflow", Array(repeating: [-5e153, 5e153], count: 4).flatMap { $0 }, 2, -1e154, 1e154,
             [0.443113462726379, 0.443113462726379, 0.6236095644623235, 0.6236095644623235])
        ]
        for (id, x, size, lower, upper, expected) in cases {
            func check(_ actual: [Double?]) {
                for (value, reference) in zip(actual, expected) {
                    guard let value else { XCTFail("\(id): missing index"); continue }
                    XCTAssertEqual(value, reference, accuracy: abs(reference) * 1e-12, id)
                    XCTAssertEqual(value >= 1, reference >= 1, id)
                }
            }
            do {
                let col = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
                let fit = try NormalCapability.fit([col], grouping: .size(size), options: .init(lower: lower, upper: upper))
                check([fit.within?.spread?.estimate, fit.within?.centered?.estimate,
                       fit.overall?.spread?.estimate, fit.overall?.centered?.estimate])
            } catch { XCTFail("\(id) main: \(error)") }
            do {
                let fit = try Statistics.capability(x, subgroup: size, lower: lower, upper: upper)
                check([fit.cp, fit.cpk, fit.pp, fit.ppk])
            } catch { XCTFail("\(id) auxiliary: \(error)") }
        }
        XCTAssertThrowsError(try Statistics.capability([1, 1], subgroup: 2, lower: 0, upper: 2))
    }

    func testWeightedSubgroupsSurviveCAPAAndProjectRoundTrip() throws {
        // Each row has range 4 and sample variance 5/2 in units of scale.
        let c4 = 3 * sqrt(Double.pi / 2) / 4
        for scale in [1.0, 0x1p-560, 0x1p1019] {
            let columns = (-2...2).map { i in
                Column(id: "C\(i + 3)", name: "X\(i + 3)", kind: .numeric,
                       values: Array(repeating: .number(Double(i) * scale), count: 3))
            }
            let sheet = Worksheet(id: 1, name: "Rows", rowCount: 3, columns: columns)
            for (method, sigma) in [("RBAR", 4 / 2.326), ("SBAR", sqrt(2.5) / c4)] {
                let output = try SessionCommands.execute("""
                    CAPA;
                      RSUBS C1-C5;
                      \(method);
                      LSPEC \(-4 * scale);
                      USPEC \(4 * scale);
                      TWOCI;
                      SDT C6;
                      CP C7;
                      CPK C8.
                    """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(output.issue, "\(method) at \(scale)")
                guard output.issue == nil else { continue }
                XCTAssertEqual(try value("C6", output) / scale, sigma, accuracy: 1e-12)
                let index = 4 / (3 * sigma)
                for column in ["C7", "C8"] {
                    XCTAssertEqual(try value(column, output), index, accuracy: 1e-12)
                }
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let restored = try SigmaProject.decode(project.encode())
                XCTAssertEqual(restored, project)
                let fit = try XCTUnwrap(restored.runs.first?.normalCapability)
                XCTAssertEqual(fit.subgroups, 3)
                XCTAssertEqual(try XCTUnwrap(fit.within?.centered?.estimate), index, accuracy: 1e-12)
                XCTAssertNotNil(fit.within?.spread?.upper)
            }
        }
    }

    func testShiftedAutomaticHistogramKeepsRowsBelowWideBoundaries() throws {
        for center in [1e13, -1e13, 1e15, -1e15] {
            let offsets: [Double?] = [-12000000, -6000000, -2000000, 0, 2000000, 2499999, 8000000, 10000000,
                                      nil, 2000000, 8000000, 2000000, -2000000, 6000000, 14000000, -8000000]
            let cells = offsets.map { $0.map { Cell.number(center + $0) } ?? .missing }
            let col = Column(id: "C1", name: "X", kind: .numeric, values: cells)
            let book = Workbook(name: "Shift", sheets: [Worksheet(id: 1, name: "W", rowCount: cells.count, columns: [col])])
            let output = try SessionCommands.execute("""
                HISTOGRAM C1.
                CAPA C1 1;
                  USPEC \(center + 20000000).
                DOTPLOT C1;
                  NINTERVAL 4 8.
                """, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let runs = try SigmaProject.decode(project.encode()).runs
            XCTAssertEqual(runs.count, 3)
            let expected = [2, 1, 7, 1, 3, 1]
            let capa = try XCTUnwrap(runs.dropFirst().first?.normalCapability)
            XCTAssertEqual(runs.first?.histogram.map(\.count), expected)
            XCTAssertEqual(capa.bins.map(\.count), expected)
            let plot = try XCTUnwrap(runs.last?.minitabTables?.first.flatMap(DotPlot.init(table:)))
            let bin = try XCTUnwrap(plot.groups.first?.bins.first { $0.center == center })
            XCTAssertEqual(bin.observationRows, [3, 4, 5, 6, 10, 12, 13])
        }
    }

    func testEqualWidthHistogramRoundsWeightedEndpointsOnlyOnce() throws {
        // Halfway cases at subnormal and normal magnitudes, on both sides of zero.
        let u = Double.leastNonzeroMagnitude, one = 1.0
        for sign in [1.0, -1.0] {
            let data = [0.0, 3 * u].map { Optional(sign * $0) }
            let bins = try Statistics.histogram(data)
            XCTAssertEqual(bins.map(\.count), [1, 1])
            XCTAssertEqual(bins[0].upper, sign * 2 * u)
            let near = [one.nextUp, one.nextUp.nextUp.nextUp.nextUp].map { Optional(sign * $0) }
            let middle = try XCTUnwrap(Statistics.histogram(near).first?.upper)
            XCTAssertEqual(middle, sign * one.nextUp.nextUp)
        }
        let max = Double.greatestFiniteMagnitude
        let wide = try Statistics.histogram([max / 2, max, max, max / 2])
        XCTAssertEqual(wide.map(\.count), [2, 0, 2])
        XCTAssertEqual(wide[0].lower, max / 2)
        XCTAssertEqual(wide[2].upper, max)
    }

    func testTTestHistogramKeepsBoundaryTiesWhenUnitsChangeAndAfterReopen() throws {
        for unit in ["", "e-5"] {
            let rows = [21, 16, 11, 6, 1, -4, -9, 6].map { String($0) + unit }
            let input = (["X"] + rows + ["*"]).joined(separator: "\n")
            let book = try DelimitedWorkbook.read(Data(input.utf8), name: "EqualWidth")
            let result = try SessionCommands.execute("ONET C1.\nONET C1;\nGHISTOGRAM.",
                                                     workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            XCTAssertEqual(saved.runs.count, 2)
            XCTAssertEqual(saved.runs.first?.metrics, saved.runs.last?.metrics)
            let bins = try XCTUnwrap(saved.runs.last?.tTestPlots?.samples.first?.bins)
            XCTAssertEqual(bins.map(\.count), [2, 1, 3, 2])
            XCTAssertEqual(bins[1].upper, unit.isEmpty ? 6 : 6e-5)
        }
    }

    func testAutomaticHistogramResolvesAdjacentRepresentableValues() throws {
        // For 16 responses Sturges asks for five bins. Near zero that
        // width can round to zero or carry the fourth edge past the maximum.
        let unit = Double.leastNonzeroMagnitude
        for start in [0.0, -8*unit, 1e15, -1e15] {
            for steps in [1, 2, 3, 5, 9] {
                let x = (0..<16).map { start + Double($0 % (steps+1)) * start.ulp }
                let data = x.map(Optional.some) + [nil]
                let cutpoints = (0...steps).map { start + Double($0) * start.ulp }
                for bins in [try Statistics.histogram(data), try HistogramAnalysis.automaticHistogram(data),
                             try Statistics.histogram(data, cutpoints: cutpoints)] {
                    XCTAssertLessThanOrEqual(try XCTUnwrap(bins.first?.lower), try XCTUnwrap(x.min()))
                    XCTAssertGreaterThanOrEqual(try XCTUnwrap(bins.last?.upper), try XCTUnwrap(x.max()))
                    XCTAssertEqual(bins.map(\.count).reduce(0,+), x.count)
                    for (i, bin) in bins.enumerated() {
                        XCTAssertLessThan(bin.lower, bin.upper)
                        if i > 0 { XCTAssertEqual(bins[i-1].upper, bin.lower) }
                        let members = x.filter {
                            $0 >= bin.lower && ($0 < bin.upper || (i == bins.count-1 && $0 == bin.upper))
                        }
                        XCTAssertEqual(bin.count, members.count)
                    }
                }
            }
        }
    }

    func testAutomaticHistogramCoversOffsetSampleWithoutRelaxingManualBounds() throws {
        for sign in [1.0, -1.0] {
            let x = [9_999_999_999_982.0, 10_000_000_000_006.0].map { sign * $0 }.sorted()
            let col = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
            let center = sign * 1e13
            let fit = try NormalCapability.fit([col], grouping: .size(2), options: .init(lower: center - 50, upper: center + 50))
            XCTAssertEqual(try XCTUnwrap(fit.within?.centered?.estimate), 0.6895650465583688, accuracy: 1e-12)
            XCTAssertLessThanOrEqual(try XCTUnwrap(fit.bins.first?.lower), x[0])
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(fit.bins.last?.upper), x[1])
            XCTAssertEqual(fit.bins.map(\.count).filter { $0 > 0 }, [1, 1])
            XCTAssertThrowsError(try Statistics.histogram(x, cutpoints: [x[0], x[1] - 1]))
        }
    }

    func testTargetDeviationAndSuccessiveDifferencesAreScaleInvariant() throws {
        for scale in [1.0, 4e-162, 1e-170, 1e155] {
            let x: [Double?] = [0, 2 * scale, nil, 6 * scale, 8 * scale]
            let col = Column(id: "C1", name: "X", kind: .numeric, values: x.map { $0.map(Cell.number) ?? .missing })
            var options = NormalCapability.Options(lower: -6 * scale, upper: 10 * scale, target: 4 * scale)
            options.confidence = .two
            options.withinCorrection = false
            do {
                let fit = try NormalCapability.fit([col], grouping: .size(3), options: options)
                // Mean square around the target is (16 + 4 + 4 + 16) / 4.
                XCTAssertEqual(try XCTUnwrap(fit.cpm?.estimate), 2 / sqrt(10), accuracy: 1e-12)
                XCTAssertNotNil(fit.cpm?.lower)
                XCTAssertNotNil(fit.cpm?.upper)
            } catch { XCTFail("Cpm at scale \(scale): \(error)") }

            options.target = nil
            options.estimator = .successive
            do {
                let fit = try NormalCapability.fit([col], grouping: .size(1), options: options)
                // Only two adjacent pairs are available. The missing row breaks the sequence.
                XCTAssertEqual(try XCTUnwrap(fit.within?.sigma) / scale, sqrt(2), accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(fit.within?.centered?.estimate), sqrt(2), accuracy: 1e-12)
            } catch { XCTFail("SRMSSD at scale \(scale): \(error)") }
            var chartOptions = ControlChartOptions()
            chartOptions.movingEstimator = .successive
            chartOptions.correctMovingSigma = false
            do {
                let chart = try ControlCharts.individuals(x, options: chartOptions)
                XCTAssertEqual(chart.sigma / scale, sqrt(2), accuracy: 1e-12)
                let ranges = chart.series[1].points
                XCTAssertEqual(ranges.compactMap { $0.value == nil ? nil : $0.index }, [2, 5])
                for range in ranges.compactMap(\.value) {
                    XCTAssertEqual(range / scale, 2, accuracy: 1e-12)
                }
            } catch { XCTFail("I-MR at scale \(scale): \(error)") }
        }
    }

    func testCpmIntervalWhenDistanceOverRMSOverflows() throws {
        let col = Column(id: "C1", name: "X", kind: .numeric, values: [.number(-0.25), .number(0.25)])
        var options = NormalCapability.Options(lower: -5e307, upper: 5e307, target: 0)
        options.confidence = .two
        let fit = try NormalCapability.fit([col], grouping: .size(2), options: options)
        let cpm = try XCTUnwrap(fit.cpm)
        // The target equals the sample mean. With df = 2, chi-square quantiles are -2 log(1-p).
        let expected = 5e307 / (3 * 0.25)
        XCTAssertEqual(cpm.estimate / expected, 1, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(cpm.lower) / expected, sqrt(-log(0.975)), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(cpm.upper) / expected, sqrt(-log(0.025)), accuracy: 1e-10)
    }

    func testOneSidedKnownLimitsAndIdentifiersPreserveMissingRows() throws {
        let groups = Column(id: "C2", name: "Lot", kind: .text,
                            values: ["A", "A", "B", "B", "B", "C", "C"].map(Cell.text))
        for scale in [1.0, 1e-170, 1e155] {
            let x: [Double?] = [0, 2, 1, nil, 3, 5, 7]
            let col = Column(id: "C1", name: "X", kind: .numeric,
                             values: x.map { $0.map { .number($0 * scale) } ?? .missing })
            for upper in [true, false] {
                var options = NormalCapability.Options(lower: upper ? nil : -2 * scale, upper: upper ? 8 * scale : nil)
                options.historicalMean = 2 * scale
                options.tolerance = 8
                options.withinCorrection = false
                options.overallCorrection = true
                options.confidence = .one
                for known in [false, true] {
                    options.historicalSigma = known ? 2 * scale : nil
                    let fit = try NormalCapability.fit([col], grouping: .identifiers(groups), options: options)
                    XCTAssertEqual([fit.count, fit.missing, fit.subgroups], [6, 1, 3])
                    let w = try XCTUnwrap(fit.within), o = try XCTUnwrap(fit.overall)
                    XCTAssertNil(w.spread)
                    XCTAssertNil(o.spread)
                    XCTAssertNil(upper ? w.lower : w.upper)
                    XCTAssertEqual(w.sigma / scale, known ? 2 : sqrt(2), accuracy: 1e-12)
                    // Overall sum of squares is 88 - 18²/6. c4(6) = 8 sqrt(2/5)/(3 sqrt(pi)).
                    let sd = sqrt(34.0 / 5) * 3 * sqrt(Double.pi) / (8 * sqrt(2.0 / 5))
                    XCTAssertEqual(o.sigma / scale, sd, accuracy: 1e-12)
                    let edge = upper ? 6.0 : 4.0
                    XCTAssertEqual(try XCTUnwrap(o.centered?.estimate), edge / (4 * sd), accuracy: 1e-12)
                    XCTAssertEqual(try XCTUnwrap(w.centered?.estimate), edge / (known ? 8 : 4 * sqrt(2)), accuracy: 1e-12)
                    XCTAssertNil(o.centered?.upper)
                    XCTAssertNotNil(o.centered?.lower)
                }
            }
        }
    }

    func testOneSidedCapabilityReportsSurviveMPXWithDisplayOptions() throws {
        let sheet = Worksheet(id: 1, name: "Process", rowCount: 5, columns: [
            Column(id: "C1", name: "Load Time", kind: .numeric, values: [9, 10, 11, 12, 13].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let session = try SessionCommands.execute("""
            CAPA C1 1;
              USPEC 10;
              PPM.
            CAPA C1 1;
              USPEC 10;
              PERCENT;
              ZBENCH.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(session.issue)
        let expected = session.reports.compactMap(\.normalCapability)
        XCTAssertEqual(expected.count, 2)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        var project = SigmaProject(workbook: workbook, runs: session.reports)
        project.sessionHistory = session.history
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.compactMap(\.normalCapability), expected)
        XCTAssertEqual(reopened.workbook.minitabHistory, session.history.map(\.text))
        let observed = reopened.runs.map { run in
            run.minitabTables?.last?.rows.first { $0.first == .text("Выше USL") }?[1].number
        }
        XCTAssertEqual(observed, [600_000, 60])
        XCTAssertTrue(reopened.runs.allSatisfy { !reopened.isOutdated($0) })

        var edited = reopened
        edited.workbook.sheets[0].columns[0].values[0] = .number(14)
        edited.workbook.sheets[0].dataRevision = UUID()
        try MinitabProjectWriting.encode(edited).write(to: url)
        let historical = try WorkbookReading.openProject(url)
        XCTAssertEqual(historical.runs.compactMap(\.normalCapability), expected)
        XCTAssertTrue(historical.runs.allSatisfy(historical.isOutdated))
    }

    func testCapabilityIsInvariantWhenMeasurementsAndSpecsShiftTogether() throws {
        let data = [0.0, 2, 2, 4, 4, 6, 8, 10]
        func fit(_ shift: Double, historical: Bool, between: Bool) throws -> NormalCapability.Result {
            let column = Column(id: "C1", name: "Value", kind: .numeric, values: data.map { .number(shift + $0) })
            var options = NormalCapability.Options(lower: shift - 6, upper: shift + 12)
            if historical { options.historicalMean = shift + 2 }
            if between {
                options.betweenWithin = .init()
                options.sixpack = .init()
            }
            options.confidence = .two
            return try NormalCapability.fit([column], grouping: .size(2), options: options)
        }
        let base = try Statistics.capability(data, subgroup: 2, lower: -6, upper: 12)
        for shift in [-1e16, 1e16] {
            let shifted = try Statistics.capability(data.map { shift + $0 }, subgroup: 2, lower: shift - 6, upper: shift + 12)
            XCTAssertEqual(shifted.cpk, base.cpk, accuracy: 1e-12)
            XCTAssertEqual(shifted.ppk, base.ppk, accuracy: 1e-12)
            for (known, between) in [(false, false), (true, false), (false, true)] {
                let expected = try fit(0, historical: known, between: between)
                let actual = try fit(shift, historical: known, between: between)
                XCTAssertEqual(actual.within, expected.within)
                XCTAssertEqual(actual.overall, expected.overall)
                XCTAssertEqual(actual.ccpk, expected.ccpk)
                if between {
                    let moving = try XCTUnwrap(actual.sixpack?.charts.first { $0.kind == .movingRange })
                    XCTAssertEqual(moving.points.map(\.value), [nil, 2, 2, 4])
                }
            }
        }
    }

    func testPublishedRingCapabilityAndIntervals() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_NORMAL_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/normal-capability"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("PistonRingDiameter.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide PistonRingDiameter.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let session = try SessionCommands.execute("""
            CAPA C1 5;
              LSPEC 73.95;
              USPEC 74.05;
              TARGET 74;
              TWOCI;
              SDT C2;
              SDO C3;
              CP C4;
              CPK C5;
              PPK C6;
              CPM C7;
              EPTW C8;
              EPTO C9;
              CPLC C10;
              CPUC C11.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(session.issue)
        guard session.issue == nil else { return }
        XCTAssertEqual(try value("C2", session), 0.010050862158511233, accuracy: 1e-12)
        XCTAssertEqual(try value("C3", session), 0.01019888039396147, accuracy: 1e-12)
        XCTAssertEqual(try value("C4", session), 1.6582325380467104, accuracy: 1e-11)
        XCTAssertEqual(try value("C5", session), 1.619230908751818, accuracy: 1e-11)
        XCTAssertEqual(try value("C6", session), 1.59573071141233, accuracy: 1e-11)
        XCTAssertEqual(try value("C7", session), 1.6298564248391387, accuracy: 1e-11)
        XCTAssertEqual(try value("C8", session), 0.7712388998231072, accuracy: 1e-8)
        XCTAssertEqual(try value("C9", session), 1.1069795058757654, accuracy: 1e-8)
        XCTAssertEqual(try value("C10", session), 1.42860296, accuracy: 1e-7)
        XCTAssertEqual(try value("C11", session), 1.88748239, accuracy: 1e-7)
        let project = SigmaProject(workbook: session.workbook, runs: session.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testSubgroupIdentifiersAndKnownParameters() throws {
        let sheet = Worksheet(id: 1, name: "Groups", rowCount: 4, columns: [
            .init(id: "C1", name: "Value", kind: .numeric, values: [.number(1), .number(3), .number(4), .number(6)]),
            .init(id: "C2", name: "Batch", kind: .text, values: [.text("A"), .text("A"), .text("B"), .text("B")])
        ])
        let result = try SessionCommands.execute("""
            CAPA C1 C2;
              LSPEC 0;
              LBOUND 1;
              USPEC 7;
              TARGET 4;
              MU 4;
              SIGMA 1.5;
              PERCENT;
              SDT C3;
              CPK C4;
              PPML C5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(try value("C3", result), 1.5)
        XCTAssertEqual(try value("C4", result), 2.0 / 3, accuracy: 1e-12)
    }

    private func value(_ id: String, _ result: SessionCommands.Result) throws -> Double {
        try XCTUnwrap(result.worksheet.columns.first { $0.id == id }?.sampleNumbers.first ?? nil)
    }
}
