import XCTest
@testable import SigmaCore

final class OverlaidContourTests: XCTestCase {
    func testMixedFixedValuesKeepNumericPrecisionAndTextTypeInMPX() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Hold")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        func project(_ number: Double) -> SigmaProject {
            var run = AnalysisRun(title: "Наложенная контурная диаграмма", worksheet: sheet.name,
                                  worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: [], metrics: [])
            run.minitabTables = [MinitabProjectTable(section: OverlaidContour.holdSection,
                title: "Фиксированные значения", headers: ["Предиктор", "Значение"],
                rows: [[.text("A"), .number(number)], [.text("B"), .text("17")], [.text("C"), .missing]])]
            return SigmaProject(workbook: workbook, runs: [run])
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = project(16.70206896551724)
        var copy = original
        for _ in 1...2 {
            try MinitabProjectWriting.encode(copy).write(to: url)
            copy = try WorkbookReading.openProject(url)
            XCTAssertEqual(copy.runs.first?.minitabTables, original.runs.first?.minitabTables)
        }
        for sentinel in [WorkbookReading.minitabMissingNumber, -WorkbookReading.minitabMissingNumber] {
            XCTAssertThrowsError(try MinitabProjectWriting.encode(project(sentinel)))
        }
    }

    func testScreeningOverlayCombinesResponsesAndRestoresFeasibleRegion() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"] else {
            throw XCTSkip("MINITAB_DSD_SAMPLES")
        }
        let directory = URL(fileURLWithPath: folder)
        let original = try WorkbookReading.openProject(directory.appending(path: "ultrasonic_cleaner_model.MWX"))
        var workbook = original.workbook
        var sheet = try XCTUnwrap(workbook.sheets.first)
        let burst = try XCTUnwrap(sheet.columns.first { $0.id == "C7" })
        let center = try XCTUnwrap(sheet.columns.first { $0.id == "C9" })
        let values: [Cell] = try zip(burst.values, center.values).map { x, y in
            .number(0.4 * (try XCTUnwrap(x.number)) - 0.6 * (try XCTUnwrap(y.number)))
        }
        try sheet.storeNumericColumns([Column(id: "C13", name: "Guard", kind: .numeric, values: values)])
        try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true)
        let setup = """
        SCREEN;
          RESPONSE C13;
          TERMS C7 C9.
        """
        let command = """
        MOVERCONT C12 C13;
          SINGLE 2 4;
          LEVELS 600 630 -1.08 1.12;
        """
        let result = try SessionCommands.execute(setup + "\n" + command + "\nINUNIT 1.",
                                                 workbook: workbook, sheetID: sheet.id, availableModels: original.runs)
        XCTAssertNil(result.issue, result.issue ?? "")
        let report = try XCTUnwrap(result.reports.last)
        let graph = try XCTUnwrap(OverlaidContour(tables: report.minitabTables ?? []))
        XCTAssertEqual([graph.x, graph.y], ["Burst", "Center"])
        XCTAssertEqual(graph.layers.map(\.response), ["Power", "Guard"])
        XCTAssertEqual(graph.fixed, ["Train = \(Cell.number(0.55).text)", "Quiet = \(Cell.number(5.5).text)", "Sweep = 5"])
        let power = graph.layers[0], guardLayer = graph.layers[1]
        let relative = directory.appending(path: "movercont-screening-reference.tsv")
        let reference = try String(contentsOf: relative, encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst()
        XCTAssertEqual(reference.count, 1681)
        var feasible = 0
        var maxError = 0.0
        for (i, line) in reference.enumerated() {
            let row = line.split(separator: "\t")
            let (yi, xi) = (i / 41, i % 41)
            let a = power.mesh.values[yi][xi], b = guardLayer.mesh.values[yi][xi]
            maxError = max(maxError, abs(a - (try XCTUnwrap(Double(row[2])))), abs(b - (try XCTUnwrap(Double(row[3])))))
            let accepted = power.limits.contains(power.valueForContour(a))
                && guardLayer.limits.contains(guardLayer.valueForContour(b))
            XCTAssertEqual(accepted, row[6] == "1")
            if accepted { feasible += 1 }
        }
        XCTAssertEqual(feasible, 524)
        XCTAssertLessThan(maxError, 1e-9)
        XCTAssertEqual(guardLayer.valueForContour(1.12.nextUp), 1.12)
        XCTAssertEqual(guardLayer.valueForContour((-1.08).nextDown), -1.08)
        XCTAssertEqual(guardLayer.valueForContour(1.120001), 1.120001)

        let project = SigmaProject(workbook: result.workbook, runs: original.runs + result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertTrue(reopened.runs.last?.minitabTables == report.minitabTables)
        let coded = try SessionCommands.execute(command + "\nINUNIT 0.", workbook: reopened.workbook,
                                                sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(coded.issue, coded.issue ?? "")
        let restored = try XCTUnwrap(OverlaidContour(tables: coded.reports.last?.minitabTables ?? []))
        let mesh = restored.layers[0].mesh
        XCTAssertEqual([mesh.xs.first, mesh.xs.last, mesh.ys.first, mesh.ys.last], [-1, 1, -1, 1])
        for (a, b) in zip(restored.layers, graph.layers) {
            XCTAssertTrue(zip(a.mesh.values.joined(), b.mesh.values.joined()).allSatisfy { abs($0 - $1) < 1e-9 })
        }
    }

    func testBinaryScreeningOverlayUsesProbabilityLimits() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BINARY_DSD_SAMPLES"] else {
            throw XCTSkip("MINITAB_BINARY_DSD_SAMPLES")
        }
        let directory = URL(fileURLWithPath: folder)
        let source = try WorkbookReading.openProject(directory.appending(path: "PretzelColor.MWX"))
        let sheet = try XCTUnwrap(source.workbook.sheets.first)
        let script = try String(contentsOf: directory.appending(path: "Pretzel-Color.mtb"), encoding: .utf8)
        let fit = try SessionCommands.execute(script, workbook: source.workbook, sheetID: sheet.id)
        XCTAssertNil(fit.issue, fit.issue ?? "")
        let command = "MOVERCONT C16;\nSINGLE 1 2;\nLEVELS "
        let result = try SessionCommands.execute(command + "0.8 0.95.", workbook: fit.workbook,
                                                 sheetID: sheet.id, availableModels: fit.reports)
        XCTAssertNil(result.issue, result.issue ?? "")
        let graph = try XCTUnwrap(OverlaidContour(tables: result.reports.last?.minitabTables ?? []))
        XCTAssertEqual([graph.x, graph.y], ["Bake Time", "Bake Temperature 2"])
        XCTAssertEqual(graph.layers.first?.limits, 0.8...0.95)
        let center = try XCTUnwrap(graph.layers.first?.mesh.value(x: 3, y: 142))
        XCTAssertEqual(center, 0.9163332418086206, accuracy: 1e-9)
        let invalid = try SessionCommands.execute(command + "-0.1 0.95.", workbook: fit.workbook,
                                                  sheetID: sheet.id, availableModels: fit.reports)
        XCTAssertNotNil(invalid.issue)
    }

    func testStoredResponseSurfaceOverlayUsesBothModelsAndRestoresProject() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("SealStrength_model.MWX")
        let project = try WorkbookReading.openProject(file)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let setup = """
        MOVERCONT 'Strength' 'VarStrength';
          SINGLE 1 2;
          HOLD 0 0 125 95;
          LEVELS 15 30 0 3
        """
        func plot(_ units: Int) throws -> (AnalysisRun, OverlaidContour) {
            let output = try SessionCommands.execute(setup + ";\nINUNIT \(units).", workbook: project.workbook,
                                                     sheetID: sheet.id, availableModels: project.runs)
            XCTAssertNil(output.issue, output.issue ?? "")
            XCTAssertEqual(output.workbook, project.workbook)
            let report = try XCTUnwrap(output.reports.first)
            return (report, try XCTUnwrap(OverlaidContour(tables: report.minitabTables ?? [])))
        }
        let (report, graph) = try plot(1)
        XCTAssertEqual([graph.x, graph.y], ["HotBarT", "DwelTime"])
        XCTAssertEqual(graph.fixed, ["HotBarP = 125", "MatTemp = 95"])
        XCTAssertEqual(graph.layers.map(\.response), ["Strength", "VarStrength"])
        let mesh = graph.layers[0].mesh
        XCTAssertEqual([mesh.xs.first, mesh.xs.last, mesh.ys.first, mesh.ys.last], [150, 200, 0.5, 1])
        XCTAssertEqual(mesh.xs.count, 41)
        XCTAssertEqual(mesh.ys.count, 41)
        let expected: [(Double, Double, Double, Double, Bool)] = [
            (150, 0.5, 15.36015758876, 2.93553353890, true),
            (175, 0.75, 26.19116084131, 1.30645328180, true),
            (200, 0.5, 33.93948944007, 0.49013353890, false),
            (200, 1, 15.13729081018, 4.53286520556, false)
        ]
        for (x, y, strength, variation, feasible) in expected {
            let actual = try graph.layers.map { layer in try XCTUnwrap(layer.mesh.value(x: x, y: y)) }
            XCTAssertEqual(actual[0], strength, accuracy: 1e-8)
            XCTAssertEqual(actual[1], variation, accuracy: 1e-8)
            XCTAssertEqual(zip(actual, graph.layers).allSatisfy { $1.limits.contains($0) }, feasible)
        }
        let (_, coded) = try plot(0)
        let codedMesh = coded.layers[0].mesh
        XCTAssertEqual([codedMesh.xs.first, codedMesh.xs.last, codedMesh.ys.first, codedMesh.ys.last], [-1, 1, -1, 1])
        XCTAssertEqual(coded.fixed, graph.fixed)
        for (actual, reference) in zip(coded.layers, graph.layers) {
            for (actualRow, referenceRow) in zip(actual.mesh.values, reference.mesh.values) {
                for (a, b) in zip(actualRow, referenceRow) {
                    XCTAssertEqual(a, b, accuracy: 1e-10)
                }
            }
        }

        let saved = SigmaProject(workbook: project.workbook, runs: project.runs + [report])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(saved).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let restored = try XCTUnwrap(OverlaidContour(tables: reopened.runs.last?.minitabTables ?? []))
        XCTAssertEqual(restored.fixed, graph.fixed)
        XCTAssertTrue(restored.layers.map { $0.mesh.values } == graph.layers.map { $0.mesh.values })
    }

    func testCodedResponseSurfaceWorksheetPlotsNaturalFactorsAndHolds() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_SAMPLES")
        }
        var book = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("SealStrength.MWX"))
        var sheet = try XCTUnwrap(book.sheets.first)
        var plan = try XCTUnwrap(sheet.responseSurfacePlan)
        let layout = plan.columns
        for factor in layout.factors {
            let index = try XCTUnwrap(sheet.columns.firstIndex { $0.id == factor })
            let levels = try XCTUnwrap(layout.levels[factor])
            let low = try XCTUnwrap(levels.first?.number), high = try XCTUnwrap(levels.last?.number)
            let scale = try XCTUnwrap(LinearRegressionModel.InputCoding(low: low, high: high))
            sheet.columns[index].values = try sheet.columns[index].values.map { try scale.encode($0) }
        }
        plan.columns = .init(factors: layout.factors, block: layout.block, center: layout.center,
                             runOrder: layout.runOrder, coded: true, levels: layout.levels,
                             standardOrder: layout.standardOrder)
        sheet.responseSurfacePlan = plan
        try book.replaceSheet(sheet)
        let output = try SessionCommands.execute("""
        RSREG;
          RESPONSE C9;
          FACTOR C5-C8;
          INUNIT 0.
        MOVERCONT C9;
          SINGLE 1 2;
          LEVELS 15 30.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue, output.issue ?? "")
        let graph = try XCTUnwrap(OverlaidContour(tables: output.reports.last?.minitabTables ?? []))
        XCTAssertEqual(graph.fixed, ["HotBarP = 100", "MatTemp = 90"])
        XCTAssertEqual(graph.layers[0].mesh.xs.first, 150)
        XCTAssertEqual(try XCTUnwrap(graph.layers[0].mesh.value(x: 175, y: 0.75)), 28.4428571429, accuracy: 1e-8)
    }

    func testBinaryResponseSurfaceOverlayUsesProbabilitiesAndDefaultHold() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("TraySeal.MWX"))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let setup = """
        BRSREG;
          RESPONSE C8 C9;
          FACTOR C5-C7;
          LEVELS 1.5 3.5, 220 270, 50 65;
          INUNIT 1.
        MOVERCONT C8;
          SINGLE 1 2;
        """
        func plot(_ limits: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(setup + "\nLEVELS " + limits, workbook: project.workbook, sheetID: sheet.id)
        }
        let output = try plot("0.75 0.9.")
        XCTAssertNil(output.issue, output.issue ?? "")
        let graph = try XCTUnwrap(OverlaidContour(tables: output.reports.last?.minitabTables ?? []))
        XCTAssertEqual([graph.x, graph.y], ["Time", "Temperature"])
        XCTAssertEqual(graph.fixed, ["Pressure = 30"])
        let layer = graph.layers[0]
        XCTAssertEqual(layer.limits, 0.75...0.9)
        XCTAssertEqual(try XCTUnwrap(layer.mesh.value(x: 1.5, y: 220)), 0.6856417168, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(layer.mesh.value(x: 2.5, y: 245)), 0.8104166667, accuracy: 1e-9)
        XCTAssertTrue(try XCTUnwrap(plot("-0.1 0.9.").issue).contains("границы"))
    }

    func testPublishedFactorialOverlayUsesCommonRangeAndRestoresProject() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_STORED_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_STORED_FACTORIAL_SAMPLES")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("InsulationProperties_model.MWX")
        let project = try WorkbookReading.openProject(file)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let setup = """
        MOVERCONT C12 C11 C10;
          HOLD 0 0 35 21.4875;
          CHOLD "Formula1";
          LEVELS 25 27 0.9 1.1 16 17;
        """
        func plot(_ text: String, runs: [AnalysisRun]? = nil) throws -> SessionCommands.Result {
            try SessionCommands.execute(text, workbook: project.workbook, sheetID: sheet.id,
                                        availableModels: runs ?? project.runs)
        }
        let result = try plot(setup + "\n  SINGLE 1 2.")
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, project.workbook)
        let report = try XCTUnwrap(result.reports.first)
        let graph = try XCTUnwrap(OverlaidContour(tables: report.minitabTables ?? []))
        XCTAssertEqual([graph.x, graph.y], ["InjPress", "InjTemp"])
        XCTAssertEqual(graph.layers.map(\.response), ["Strength", "Density", "Insulation"])
        XCTAssertEqual(graph.fixed, ["Material = Formula1", "CoolTemp = 35", "MeasTemp = " + Cell.number(21.4875).text])
        func feasible(_ plot: OverlaidContour) -> Int {
            let mesh = plot.layers[0].mesh
            return mesh.ys.indices.reduce(0) { count, row in
                count + mesh.xs.indices.filter { column in
                    plot.layers.allSatisfy { $0.limits.contains($0.mesh.values[row][column]) }
                }.count
            }
        }
        XCTAssertEqual(feasible(graph), 135)
        let coded = try plot(setup + "\n  SINGLE 1 2;\n  INUNIT 0.")
        XCTAssertNil(coded.issue)
        let codedGraph = try XCTUnwrap(OverlaidContour(tables: coded.reports.first?.minitabTables ?? []))
        let codedMesh = codedGraph.layers[0].mesh
        XCTAssertEqual([codedMesh.xs.first, codedMesh.xs.last, codedMesh.ys.first, codedMesh.ys.last], [-1, 1, -1, 1])
        XCTAssertEqual(feasible(codedGraph), feasible(graph))
        XCTAssertNotNil(try plot(setup + "\n  SINGLE 1 4.").issue)

        var conflicting = project.runs
        let index = try XCTUnwrap(conflicting.firstIndex { $0.storedFactorialRegression?.response == "Density" })
        conflicting[index].storedFactorialRegression?.surfaceCoding?["C6"] = .init(low: 50, high: 150)
        let rejected = try plot(setup + "\n  SINGLE 1 2.", runs: conflicting)
        XCTAssertTrue(rejected.issue?.contains("различаются уровни фактора") == true)
        XCTAssertTrue(rejected.reports.isEmpty)
        XCTAssertEqual(rejected.workbook, project.workbook)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(.init(workbook: result.workbook, runs: project.runs + [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let restored = try XCTUnwrap(OverlaidContour(tables: reopened.runs.last?.minitabTables ?? []))
        XCTAssertEqual(restored.fixed, graph.fixed)
        XCTAssertEqual([restored.x, restored.y], [graph.x, graph.y])
        XCTAssertEqual(restored.layers.map(\.limits), graph.layers.map(\.limits))
        XCTAssertTrue(restored.layers.map { $0.mesh.values } == graph.layers.map { $0.mesh.values })
    }

    func testBinaryFactorialOverlayUsesProbabilityLimits() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BINARY_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_BINARY_FACTORIAL_SAMPLES")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("FoodSpoilage.MWX")
        let project = try WorkbookReading.openProject(file)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let fit = """
        BFFACTORIAL;
          RESPONSE C9 C10;
          FACTOR C5-C8;
          TERMS C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8.
        MOVERCONT C9;
          SINGLE 2 3;
        """
        let result = try SessionCommands.execute(fit + "\n  LEVELS 0.05 0.08.", workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let graph = try XCTUnwrap(OverlaidContour(tables: result.reports.last?.minitabTables ?? []))
        XCTAssertEqual([graph.x, graph.y], ["ContaminationLevel", "CoolTemp"])
        XCTAssertEqual(graph.layers[0].limits, 0.05...0.08)
        let model = try XCTUnwrap(result.reports.first?.binaryFactorialAnalysis?.predictionModel)
        let expected = try model.predict([.text("Formula1"), .number(15), .number(5), .number(10)]).probability
        XCTAssertEqual(graph.layers[0].mesh.values[0][0], expected, accuracy: 1e-10)
        let invalid = try SessionCommands.execute(fit + "\n  LEVELS -0.1 0.08.", workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.reports.count, 1)
    }

    func testGLMOverlaidContourLimitsAndModelScope() throws {
        let x = [0.0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 1, 2]
        let y = [0.0, 0, 0, 1, 1, 1, 0, 0, 0, 1, 1, 1]
        let z = [1.0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1]
        let group = Array(repeating: Cell.text("B"), count: 6) + Array(repeating: Cell.text("A"), count: 6)
        let columns = [
            Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C2", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C3", name: "Z", kind: .numeric, values: z.map(Cell.number)),
            Column(id: "C4", name: "Group", kind: .text, values: group)
        ] + (0..<26).map { index in
            let values = x.indices.map { row -> Cell in
                let offset = group[row] == .text("B") ? 5.0 : 0.0
                return .number(Double(index) + x[row] + 2 * y[row] + 3 * z[row] + offset)
            }
            return Column(id: "C\(index + 5)", name: "Y\(index + 1)", kind: .numeric, values: values)
        }
        let sheet = Worksheet(id: 1, name: "Model plots", rowCount: x.count, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = (5...30).map { "GLM;\nRESPONSE C\($0);\nCONTINUOUS C1 C2 C3;\nCATEGORICAL C4." }
        let models = try SessionCommands.execute(commands.joined(separator: "\n"), workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(models.issue)
        XCTAssertEqual(models.reports.count, 26)
        func plot(_ response: String, _ limits: String, models: [AnalysisRun]) throws -> SessionCommands.Result {
            try SessionCommands.execute("""
                MOVERCONT \(response);
                SINGLE 1 2;
                HOLD 0 0 0.5;
                CHOLD "A";
                LEVELS \(limits).
                """, workbook: workbook, sheetID: sheet.id, availableModels: models)
        }
        let two = try plot("C5 C6", "2 4 3 5", models: models.reports)
        XCTAssertNil(two.issue)
        let result = try XCTUnwrap(OverlaidContour(tables: two.reports.first?.minitabTables ?? []))
        XCTAssertEqual(result.fixed, ["Z = " + Cell.number(0.5).text, "Group = A"])
        let accepted = result.layers.allSatisfy { layer in
            layer.mesh.value(x: 1, y: 0.5).map(layer.limits.contains) == true
        }
        XCTAssertTrue(accepted)
        XCTAssertFalse(result.layers.allSatisfy { $0.limits.contains($0.mesh.values[0][0]) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(.init(workbook: workbook, runs: two.reports)).write(to: url)
        let copy = try WorkbookReading.openProject(url)
        XCTAssertEqual(copy.runs.first?.minitabTables, two.reports.first?.minitabTables)
        let restored = try XCTUnwrap(OverlaidContour(tables: copy.runs.first?.minitabTables ?? []))
        XCTAssertEqual(restored.fixed, result.fixed)
        XCTAssertEqual(restored.layers.map { $0.mesh.values }, result.layers.map { $0.mesh.values })

        let lastSupported = try plot("C5-C29", Array(repeating: "0 100", count: 25).joined(separator: " "), models: models.reports)
        XCTAssertNil(lastSupported.issue)
        XCTAssertEqual(OverlaidContour(tables: lastSupported.reports.first?.minitabTables ?? [])?.layers.count, 25)
        let excessive = try plot("C5-C30", Array(repeating: "0 100", count: 26).joined(separator: " "), models: models.reports)
        XCTAssertNotNil(excessive.issue)
        let unrelated = try SessionCommands.execute("REGRESS;\nRESPONSE C6;\nCONTINUOUS C1 C2 C3;\nCATEGORICAL C4.",
                                                    workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(unrelated.issue)
        let mixed = try plot("C5 C6", "2 4 3 5", models: models.reports + unrelated.reports)
        XCTAssertNotNil(mixed.issue)
    }

    func testThermalFeasibleRegionAndMPX() throws {
        guard let dir = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else { throw XCTSkip("MINITAB_REGRESSION_SAMPLES") }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath:dir).appendingPathComponent("ThermalEnergyTest.MWX"))
        let sheet = project.workbook.sheets[0]
        let command = """
        MOVERCONT Insolation 'Heat Flux';
        SINGLE 3 2;
        HOLD 31 35 17;
        LEVELS 725 775 175 225.
        """
        let result = try SessionCommands.execute(command,workbook:project.workbook,sheetID:sheet.id,availableModels:project.runs)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(OverlaidContour(tables:run.minitabTables ?? []))
        XCTAssertEqual([plot.x,plot.y],["North","South"])
        XCTAssertEqual(plot.layers.map(\.response),["Insolation","Heat Flux"])
        XCTAssertEqual(plot.fixed,["East = 31"])
        for (i,expected) in [741.345621,214.774213].enumerated() {
            let value = try XCTUnwrap(plot.layers[i].mesh.value(x:18,y:36.5))
            XCTAssertEqual(value,expected,accuracy:1e-6)
            XCTAssertTrue(plot.layers[i].limits.contains(value))
        }
        for (x,y,index,bound) in [(19.05,34.4681026908,0,775.0),(19.05,35.4033004580,0,725.0),
                                  (17.7246833323,37.1734531117,0,725.0),(17.5654496008,36.4509350906,0,775.0),
                                  (17.7246833323,37.1734531117,1,225.0),(17.5654496008,36.4509350906,1,225.0)] {
            XCTAssertEqual(try XCTUnwrap(plot.layers[index].mesh.value(x:x,y:y)),bound,accuracy:1e-6)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mpx")
        defer { try? FileManager.default.removeItem(at:url) }
        let complete = SigmaProject(workbook: project.workbook, runs: project.runs + [run])
        XCTAssertEqual(try SigmaProject.decode(complete.encode()), complete)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(complete)) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        let reportOnly = SigmaProject(workbook: project.workbook, runs: [run])
        try MinitabProjectWriting.encode(reportOnly).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertTrue(reopened.runs.compactMap(\.storedLinearRegression).isEmpty)
        let copy = try XCTUnwrap(reopened.runs.first { $0.title == run.title })
        XCTAssertEqual(copy.inputs,run.inputs)
        let restored = try XCTUnwrap(OverlaidContour(tables:copy.minitabTables ?? []))
        XCTAssertEqual(restored.layers.map { $0.mesh.values },plot.layers.map { $0.mesh.values })
    }
    func testCreditAndResinSurfaces() throws {
        let examples = [
            ("MINITAB_LOGISTIC_SAMPLES","CreditSurvey.MWX","MOVERCONT MasterCard 'American Express'; LEVELS 0 0.2 0.8 1.",[0.105822878,0.000447489]),
            ("MINITAB_POISSON_SAMPLES","ResinDefects.MWX","MOVERCONT 'Discoloration Defects'; CHOLD \"large\"; LEVELS 60 80.",[69.425229628])]
        for (env,file,command,reference) in examples {
            guard let dir = ProcessInfo.processInfo.environment[env] else { throw XCTSkip(env) }
            let project = try WorkbookReading.openProject(URL(fileURLWithPath:dir).appendingPathComponent(file))
            let run = try SessionCommands.execute(command.replacingOccurrences(of:"; ",with:";\n"),workbook:project.workbook,sheetID:project.workbook.sheets[0].id,availableModels:project.runs)
            XCTAssertNil(run.issue)
            let plot = try XCTUnwrap(OverlaidContour(tables:run.reports.first?.minitabTables ?? []))
            XCTAssertEqual(plot.layers.count,reference.count)
            for (layer,expected) in zip(plot.layers,reference) {
                XCTAssertEqual(layer.mesh.values[0][0],expected,accuracy:1e-5)
            }
        }
    }
}
