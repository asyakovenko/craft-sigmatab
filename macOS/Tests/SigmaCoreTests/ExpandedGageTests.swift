import XCTest
@testable import SigmaCore

final class ExpandedGageTests: XCTestCase {
    func testShiftKeepsExpandedANOVAToleranceAndRisk() throws {
        let readings = [8.0, 10, 10, 14, 22, 24, 16, 6, 20, 10, 22, 28]
        let factors = [
            Column(id: "C1", name: "Part", kind: .numeric, values: readings.indices.map { .number(Double($0 / 2 % 3)) }),
            Column(id: "C2", name: "Operator", kind: .numeric, values: readings.indices.map { .number(Double($0 / 6)) })
        ]
        let model = ExpandedGage.Model(terms: [RegressionTerm(["C1"]), RegressionTerm(["C2"]), RegressionTerm(["C1", "C2"])])
        func study(_ shift: Double) throws -> ExpandedGage.Result {
            let response = Column(id: "C3", name: "Measurement", kind: .numeric, values: readings.map { .number($0 + shift) })
            var options = ExpandedGage.Options()
            options.sections.insert(.risk)
            options.gage.upperSpec = shift + 24
            return try ExpandedGage.fit(response: response, factors: factors, partID: "C1", operatorID: "C2",
                                        model: model, options: options)
        }
        let baseline = try study(0)
        for shift in [1e16, -1e16] {
            let report = try study(shift)
            XCTAssertEqual(try XCTUnwrap(report.full.last?.sequentialSS), 1715.0 / 3, accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(report.components.first?.percentTolerance),
                           try XCTUnwrap(baseline.components.first?.percentTolerance), accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(report.risk?.jointFalseAccept),
                           try XCTUnwrap(baseline.risk?.jointFalseAccept), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(report.risk?.jointFalseReject),
                           try XCTUnwrap(baseline.risk?.jointFalseReject), accuracy: 1e-12)
            XCTAssertEqual(report.observations.map(\.value), readings.map { $0 + shift })
        }
    }

    func testMPXRetainsAttributeAndExpandedStudies() throws {
        let study = [8.0, 10, 10, 14, 22, 24, 16, 6, 20, 10, 22, 28]
        let counts = [0.0, 2, 4, 7, 10, 14, 18, 20]
        let padding = Array(repeating: Cell.missing, count: study.count - counts.count)
        let sheet = Worksheet(id: 1, name: "Studies", rowCount: study.count, columns: [
            Column(id: "C1", name: "Part", kind: .numeric, values: study.indices.map { .number(Double($0 / 2 % 3)) }),
            Column(id: "C2", name: "Operator", kind: .numeric, values: study.indices.map { .number(Double($0 / 6)) }),
            Column(id: "C3", name: "Measurement", kind: .numeric, values: study.map(Cell.number)),
            Column(id: "C4", name: "Item", kind: .numeric, values: counts.indices.map { .number(Double($0 + 1)) } + padding),
            Column(id: "C5", name: "Standard", kind: .numeric, values: counts.indices.map { .number(Double(2 * $0)) } + padding),
            Column(id: "C6", name: "Accepted", kind: .numeric, values: counts.map(Cell.number) + padding)
        ])
        let result = try SessionCommands.execute("""
            LONGMETHOD;
              PARTS C4;
              REFERENCE C5;
              RESPONSE C6 20;
              USELOW;
              TOLERANCE 6.
            MGAGE C3=C1|C2;
              PARTS C1;
              OPERATORS C2;
              LSL 4;
              USL 25;
              TANOVA;
              TSTUDYVAR;
              TRISK.
            """, workbook: Workbook(name: "Studies", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("LONGMETHOD") == true && warning?.contains("MGAGE") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 2)
            for (saved, original) in zip(project.runs, result.reports) {
                XCTAssertEqual(saved.attributeGage, original.attributeGage)
                XCTAssertEqual(saved.expandedGage, original.expandedGage)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertNil(saved.minitabTables)
                XCTAssertEqual(project.isOutdated(saved), stale)
                let text = try ResultOutputExport.plainText(saved)
                if original.attributeGage != nil {
                    XCTAssertTrue(text.contains("Смещение") && text.contains("AIAG"))
                } else {
                    XCTAssertTrue(text.contains("ANOVA") && text.contains("Принять негодную деталь"))
                    XCTAssertTrue(text.contains("% допуска"))
                    XCTAssertFalse(text.contains("Компоненты дисперсии"))
                }
            }
        }
    }

    func testPublishedStationStudyViaMGAGE() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_EXPANDED_GAGE_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/expanded-gage-rr"
        let sample = URL(fileURLWithPath: directory).appendingPathComponent("GlassRefraction.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide GlassRefraction.MWX.") }
        let workbook = try WorkbookReading.read(sample)
        let result = try SessionCommands.execute("""
            MGAGE C4=C1|C2|C3 - C1*C3 - C1*C2*C3;
              PARTS C1;
              OPERATORS C2;
              FIXED C3;
              SVARCOMP C5 C6;
              GXBARR C2;
              GFMAIN C1 C2;
              GFINT C1 C2;
              LSL -4;
              USL 4;
              TRISK;
              VDA5;
              RESOLUTION 0.1.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        let report = try XCTUnwrap(result.reports.first?.expandedGage)
        XCTAssertEqual(report.observations.count, 132)
        XCTAssertEqual(report.factors.first(where: { $0.name == "Station" })?.fixed, true)
        XCTAssertEqual(report.distinctCategories, 1)
        let interaction = try XCTUnwrap(report.full.first { $0.source == "Part × Operator" })
        XCTAssertEqual(try XCTUnwrap(interaction.p), 0.18902688382841346, accuracy: 1e-10)
        let operatorTerm = try XCTUnwrap(report.full.first { $0.source == "Operator" })
        XCTAssertTrue(operatorTerm.approximate)
        XCTAssertEqual(try XCTUnwrap(operatorTerm.p), 0.164, accuracy: 0.0005)
        let reduced = try XCTUnwrap(report.reduced)
        XCTAssertEqual(reduced.map(\.df), [21, 2, 1, 107, 131])
        XCTAssertEqual(report.controlCharts.map(\.kind), [.mean, .range])
        XCTAssertEqual(report.controlCharts.first?.points.count, 66)
        XCTAssertNotNil(report.risk)
        let vda = try XCTUnwrap(report.vda5)
        XCTAssertEqual(try XCTUnwrap(vda.studyFactors?.first).name, "Station")
        XCTAssertEqual(try XCTUnwrap(vda.studyFactors?.first).uncertainty, sqrt(0.08520207185491277), accuracy: 1e-10)
        XCTAssertEqual(vda.processUncertainty, sqrt(7.107001420159539), accuracy: 1e-10)
        let stored = try XCTUnwrap(result.workbook.sheets[0].columns.first { $0.id == "C5" })
        let values = stored.values.compactMap(\.number)
        XCTAssertEqual(values.count, 8)
        for (actual, expected) in zip(values, [7.107001420159539, 6.810928596714811, 0.2960728234447275,
                                                    0.21087075158981472, 0.08520207185491277,
                                                    7.367248847396977, 7.367248847396977, 14.474250267556515]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-9)
        }
    }

    func testUnevenReplicatesKeepSignificantInteraction() throws {
        let counts = [[3, 2], [3, 4], [2, 3]]
        var measured: [Cell] = [], part: [Cell] = [], operators: [Cell] = []
        for (i, row) in counts.enumerated() {
            for (j, count) in row.enumerated() {
                for k in 0..<count {
                    let center = Double(i * 5 + j * 2) + Double((i - j) * (i - j)) * 1.7
                    measured.append(.number(center + (Double(k) - Double(count - 1) / 2) * 0.17))
                    part.append(.number(Double(i + 1)))
                    operators.append(.number(Double(j + 1)))
                }
            }
        }
        let response = Column(id: "C3", name: "Y", kind: .numeric, values: measured + [.number(6)])
        let factors = [Column(id: "C1", name: "Part", kind: .numeric, values: part + [.missing]),
                       Column(id: "C2", name: "Operator", kind: .numeric, values: operators + [.number(2)])]
        let model = ExpandedGage.Model(terms: [RegressionTerm(["C1"]), RegressionTerm(["C2"]), RegressionTerm(["C1", "C2"])])
        let result = try ExpandedGage.fit(response: response, factors: factors, partID: "C1", operatorID: "C2", model: model)
        XCTAssertEqual(result.omittedRows, 1)
        XCTAssertNil(result.reduced)
        let interaction = try XCTUnwrap(result.full.first { $0.source == "Part × Operator" })
        XCTAssertEqual(interaction.df, 2)
        XCTAssertEqual(try XCTUnwrap(interaction.meanSquare), 13.872, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(interaction.p), 3.1866355453067616e-11, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(result.components.first { $0.name == "Operator" }).variance, 0)
        XCTAssertEqual(try XCTUnwrap(result.components.first { $0.name == "Part × Operator" }).variance,
                       5.126101010101009, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.components.first { $0.name == "Part" }).variance,
                       38.40370370370372, accuracy: 1e-10)
    }

    func testNestedPartIdentifiersAndHistoricalStorage() throws {
        let indices = Array(0..<18)
        let part = Column(id: "C1", name: "Part", kind: .numeric, values: indices.map { .number(Double($0 / 3 % 3)) })
        let operatorColumn = Column(id: "C2", name: "Operator", kind: .text,
                                    values: indices.map { .text($0 < 9 ? "A" : "B") })
        let response = Column(id: "C3", name: "Measurement", kind: .numeric, values: indices.map { index in
            let mean = Double((index / 9) * 9 + (index / 3 % 3) * 3)
            return .number(mean + Double(index % 3 - 1) * 0.2)
        })
        let sheet = Worksheet(id: 1, name: "Nested", rowCount: indices.count, columns: [part, operatorColumn, response])
        let workbook = Workbook(name: "Nested", sheets: [sheet])
        let analysis = try SessionCommands.execute("""
            MGAGE C3 = C2!C1(C2);
              PARTS C1;
              OPER C2;
              SIGMA 10;
              SPROCESS C4;
              VSTUDY.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(analysis.issue)
        let result = try XCTUnwrap(analysis.reports.first?.expandedGage)
        XCTAssertEqual(result.factors.first { $0.id == "C1" }?.nestedIn, ["C2"])
        XCTAssertEqual(try XCTUnwrap(result.full.first?.p), 0.021311641128756713, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(result.components.first { $0.name == "Operator" }).variance, 37.5, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.components.first { $0.name == "Part (Operator)" }).variance, 8.986666666666666, accuracy: 1e-10)
        let process = try XCTUnwrap(analysis.workbook.sheets[0].columns.first { $0.id == "C4" })
        XCTAssertEqual(try XCTUnwrap(process.values[0].number), 10 * sqrt(37.54), accuracy: 1e-10)
        XCTAssertThrowsError(try ExpandedGage.worksheetModel("C2 C1(C2) C1*C2", in: sheet))
    }
}
