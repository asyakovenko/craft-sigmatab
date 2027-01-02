import CryptoKit
import XCTest
import ZIPFoundation
@testable import SigmaCore

// Check today's export first. The historical fixture is only for assertions about old native links.
func checkedLegacyGraphFixture(_ project: SigmaProject, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
    defer { try? FileManager.default.removeItem(at: url) }
    try MinitabProjectWriting.encode(project).write(to: url)
    let restored = try WorkbookReading.openProject(url)
    XCTAssertEqual(restored.runs.count, project.runs.count, file: file, line: line)
    for (before, after) in zip(project.runs, restored.runs) {
        XCTAssertEqual(before.timeSeriesPlot, after.timeSeriesPlot, file: file, line: line)
        XCTAssertEqual(before.histogram, after.histogram, file: file, line: line)
        XCTAssertFalse(after.minitabGraphCommand?.members.keys.contains { $0.hasSuffix("/graph.json") } == true,
                       file: file, line: line)
    }
    return try MinitabProjectWriting.archiveContents(project, legacyGraphLinks: true).data
}

final class NativeWorkflowTests: XCTestCase {
    func testCraftGraphsExportNumericTablesWithoutLinkedFiguresAndReopen() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n5\n6\n7\n8\n".utf8), name: "Study")
        let result = try SessionCommands.execute("HIST C1.\nBOXPLOT C1.\nTSPLOT C1.", workbook: workbook,
                                                 sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let warning = try XCTUnwrap(MinitabProjectWriting.graphSummaryWarning(for: project))
        XCTAssertTrue(warning.contains("таблиц"))
        XCTAssertFalse(warning.contains("может не открыть"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        var copy = project
        for _ in 0..<2 {
            let bytes = try MinitabProjectWriting.encode(copy)
            try bytes.write(to: file)
            copy = try WorkbookReading.openProject(file)
            XCTAssertEqual(copy.runs.count, 3)
            guard copy.runs.count == 3 else { return }
            for run in copy.runs {
                let command = try XCTUnwrap(run.minitabGraphCommand)
                XCTAssertFalse(command.members.keys.contains { $0.hasSuffix("/graph.json") })
                XCTAssertFalse(copy.isOutdated(run))
            }
            XCTAssertEqual(copy.runs[0].histogram, result.reports[0].histogram)
            XCTAssertEqual(copy.runs[0].metrics, result.reports[0].metrics)
            XCTAssertEqual(copy.runs[1].minitabGraphs, result.reports[1].minitabGraphs)
            XCTAssertEqual(copy.runs[2].timeSeriesPlot, result.reports[2].timeSeriesPlot)
            XCTAssertEqual(copy.runs.map(\.inputs), result.reports.map(\.inputs))
            XCTAssertEqual(copy.runs.map(\.parameters), result.reports.map(\.parameters))
            func tables(_ run: AnalysisRun) throws -> [MinitabProjectTable] {
                let command = try XCTUnwrap(run.minitabGraphCommand)
                let group = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/group.json") }?.value)
                var budget = WorkbookReading.maxCells
                return try MinitabProjectOutput.decode(group).results(budget: &budget) { _ in nil }.tables
            }
            XCTAssertNoThrow(try ResultOutputExport.prepare(copy.runs[0], source: .current))
            XCTAssertNoThrow(try ResultOutputExport.prepare(copy.runs[2], source: .current))
            let bins = try XCTUnwrap(tables(copy.runs[0]).first { $0.title == "Интервалы и частоты" })
            XCTAssertEqual(bins.rows, result.reports[0].histogram.map {
                [.number($0.lower), .number($0.upper), .number(Double($0.count))]
            })
            let groups = try XCTUnwrap(copy.runs[1].minitabTables?.first { $0.title == "Сводка по группам" })
            XCTAssertEqual(groups.rows.first?[5], .number(4.5))
            let points = try XCTUnwrap(tables(copy.runs[2]).first { $0.title == "Значения временного ряда" })
            XCTAssertEqual(points.rows, (1...8).map { [.number(Double($0)), .number(Double($0))] })
            XCTAssertEqual(MinitabProjectWriting.graphSummaryWarning(for: copy), warning)
        }
    }

    func testMinitabDescriptionsSurviveCraftProjectRoundTrip() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D11_D12_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D11_D12_NATIVE is not set")
        }
        let imported = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let projectDescription = Worksheet.Description("pq", "2026-12-17", "note")
        let worksheetDescription = Worksheet.Description("aq", "2026-12-18", "test")
        XCTAssertEqual(imported.workbook.sheets.count, 1)
        XCTAssertEqual(imported.workbook.projectDescription, projectDescription)
        XCTAssertEqual(imported.workbook.sheets.first?.sheetDescription, worksheetDescription)

        let reopened = try SigmaProject.decode(imported.encode())
        XCTAssertEqual(reopened.workbook.projectDescription, projectDescription)
        XCTAssertEqual(reopened.workbook.sheets.first?.sheetDescription, worksheetDescription)
    }

    func testImportedDistributionPlotRestoresNativeDensityAndShade() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D65_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D65_NATIVE is not set")
        }
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let runs = project.runs.filter { $0.title.hasPrefix("Distribution Plot") }
        let plots = try runs.map { try XCTUnwrap($0.minitabGraphs?.first?.distributionPlot, $0.title) }
        XCTAssertEqual(plots.count, 13)
        guard plots.count == 13 else { return }
        XCTAssertEqual(plots[0].points.count, 400)
        XCTAssertEqual(plots[0].points.first?.x, -3.0621656852009425)
        XCTAssertEqual(plots[0].points.last?.x, 3.0622635179866418)
        XCTAssertTrue(plots[0].shadeLabels.isEmpty)
        XCTAssertEqual(plots[2].points.filter { $0.shadedRegion > 0 }.first?.x, 11.5)
        XCTAssertEqual(plots[2].points.filter { $0.shadedRegion > 0 }.last?.x, 12.5)
        XCTAssertEqual(plots[3].points.first?.x, -6.146891715739953)
        XCTAssertEqual(plots[3].points.last { $0.shadedRegion > 0 }?.x, -6)
        XCTAssertEqual(plots[4].points.first { $0.shadedRegion > 0 }?.x, 6)
        XCTAssertEqual(plots[4].points.last?.x, 6.146886824100668)
        XCTAssertEqual(plots[5].points.first?.x, 11996.937834314836)
        XCTAssertEqual(plots[8].points.filter { $0.x == 3 }.map(\.height), [0, 0.5])
        XCTAssertEqual(plots[9].points.filter { $0.x == 7 }.map(\.height), [1.0 / 9, 0])
        XCTAssertEqual(plots[10].points.first { $0.shadedRegion > 0 }?.x, -1.2815515655662102)
        XCTAssertEqual(plots[10].points.last { $0.shadedRegion > 0 }?.x, 0.8416212335581408)
        XCTAssertEqual(plots[10].shadeLabels.map(\.text), ["-1,282", "0,7", "0,8416"])
        XCTAssertEqual(plots[12].points.last { $0.shadedRegion == 1 }?.x, -2.575829303517997)
        XCTAssertEqual(plots[12].points.first { $0.shadedRegion == 2 }?.x, 2.5758293035179967)

        let index = try XCTUnwrap(project.runs.firstIndex { $0.id == runs[10].id })
        let parts = try ResultOutputExport.prepare(project.runs[index], source: .current)
        XCTAssertTrue(parts.contains { if case .graph(let graph) = $0 { return graph.distributionPlot == plots[10] }; return false })
        project.runs[index].minitabGraphs?[0].distributionPlot = nil
        project.runs[index].minitabGraphCommand?.previewVersion = 42
        let restored = try SigmaProject.decode(project.encode()).runs[index]
        XCTAssertEqual(restored.minitabGraphs?.first?.distributionPlot, plots[10])
    }

    func testNativeDiscreteDistributionPlotsAndLegendSurviveReopening() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D65_DISCRETE"] else {
            throw XCTSkip("SIGMATAB_D65_DISCRETE is not set")
        }
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let plots = project.runs.compactMap { $0.minitabGraphs?.first?.distributionPlot }
        XCTAssertEqual(plots.count, 4)
        guard plots.count == 4 else { return }
        for (index, count) in [14, 15, 21].enumerated() {
            let series = try XCTUnwrap(ProbabilityDistributionPlot(imported: plots[index]).series.first)
            XCTAssertTrue(series.discrete)
            XCTAssertEqual(series.points.map(\.x), (1...count).map(Double.init))
            XCTAssertEqual(series.points.filter { $0.shadedRegion == 1 }.map(\.x), index == 2 ? [] : [Double(count)])
            for point in series.points { XCTAssertEqual(point.height, pow(0.5, point.x), accuracy: 1e-12) }
        }
        XCTAssertEqual(plots[0].shadeLabels.map(\.text), ["14", "0,0001221"])
        XCTAssertEqual(plots[1].shadeLabels.map(\.text), ["15", "0,00006104"])
        let overlay = ProbabilityDistributionPlot(imported: plots[3]).series
        XCTAssertEqual(overlay.map(\.name), ["Binomial 10 0,5", "Poisson 2"])
        XCTAssertEqual(overlay.map { $0.points.count }, [9, 8])
        XCTAssertEqual(try XCTUnwrap(overlay.first?.points.first?.height), 10.0 / 1024, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(overlay.last?.points.first?.height), exp(-2.0), accuracy: 1e-12)
        let command = "DPLOT;\nDISTRIBUTION;\nBINOMIAL 10 0.5;\nDISTRIBUTION;\nPOISSON 2."
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let result = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let tables = try XCTUnwrap(saved.runs.first?.minitabTables)
        let computed = try XCTUnwrap(ProbabilityDistributionPlot(tables: tables))
        XCTAssertEqual(computed.series.count, overlay.count)
        for (actual, native) in zip(computed.series, overlay) {
            XCTAssertTrue(actual.discrete)
            XCTAssertEqual(actual.points.map(\.x), native.points.map(\.x), native.name)
            for (bar, point) in zip(actual.points, native.points) {
                XCTAssertEqual(bar.height, point.height, accuracy: 1e-12, native.name)
                XCTAssertEqual(bar.shadedRegion, point.shadedRegion)
            }
        }
        for i in project.runs.indices where project.runs[i].minitabGraphs?.first?.distributionPlot != nil {
            project.runs[i].minitabGraphs?[0].distributionPlot = nil
            project.runs[i].minitabGraphCommand?.previewVersion = 43
        }
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored.runs.compactMap { $0.minitabGraphs?.first?.distributionPlot }, plots)
    }

    private func distributionFigure() throws -> (String, NSMutableDictionary) {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D65_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D65_NATIVE is not set")
        }
        let archive = try Archive(data: Data(contentsOf: URL(fileURLWithPath: path)), accessMode: .read)
        let figure = "commands/41/figures/42/figure"
        var data = Data()
        _ = try archive.extract(XCTUnwrap(archive["/" + figure + ".json"])) { data.append($0) }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data, options: .mutableContainers) as? NSMutableDictionary)
        return (figure, root)
    }

    func testHiddenDistributionLabelsDoNotChangeTheShadedCurve() throws {
        let (figure, root) = try distributionFigure()
        let fields = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
        let panels = try XCTUnwrap(fields["Panels"] as? NSArray)
        let panel = try XCTUnwrap(panels.firstObject as? NSDictionary)
        let frame = try XCTUnwrap(panel["Frame"] as? NSDictionary)
        let labels = try XCTUnwrap(frame["BorderLabels"] as? NSArray)
        func plot() throws -> MinitabDistributionPlot {
            let changed = try JSONSerialization.data(withJSONObject: root)
            let decoded = try JSONDecoder().decode(MinitabDistributionPlotDocument.self, from: changed)
            return try XCTUnwrap(decoded.plot(path: figure, subtitles: [], footnotes: []))
        }
        let original = try plot()
        XCTAssertEqual(original.shadeLabels.map(\.text), ["-1,282", "0,7", "0,8416"])
        guard original.shadeLabels.count == 3 else { return }
        for mask in 1...7 {
            var expected: [MinitabDistributionPlot.ShadeLabel] = []
            for index in 0..<3 {
                let label = try XCTUnwrap(labels[index] as? NSMutableDictionary)
                let visible = mask & (1 << index) == 0
                label["Show"] = visible
                if visible { expected.append(original.shadeLabels[index]) }
            }
            let result = try plot()
            XCTAssertEqual(result.shadeLabels, expected, "mask=\(mask)")
            XCTAssertEqual(result.points, original.points, "mask=\(mask)")
        }
    }

    func testDistributionPreviewDoesNotSilentlyDiscardASecondCurve() throws {
        let (figure, root) = try distributionFigure()
        let fields = try XCTUnwrap(root["Figure"] as? NSDictionary)
        let layers = try XCTUnwrap(fields["DataRepList"] as? NSArray)
        let layer = try XCTUnwrap(layers.firstObject as? NSDictionary)
        let entries = try XCTUnwrap(layer["DataReps"] as? NSMutableArray)
        entries.add(try XCTUnwrap(entries.firstObject))
        let changed = try JSONSerialization.data(withJSONObject: root)
        let decoded = try JSONDecoder().decode(MinitabDistributionPlotDocument.self, from: changed)
        XCTAssertNil(decoded.plot(path: figure, subtitles: [], footnotes: []))
    }

    func testImportedDistributionPlotRejectsShadeLinksOutsideFigure() throws {
        let (figure, root) = try distributionFigure()
        let fields = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
        let layers = try XCTUnwrap(fields["DataRepList"] as? NSArray)
        let layer = try XCTUnwrap(layers[0] as? NSDictionary)
        let entries = try XCTUnwrap(layer["DataReps"] as? NSArray)
        let entry = try XCTUnwrap(entries[0] as? NSDictionary)
        let curve = try XCTUnwrap(entry["Value"] as? NSMutableDictionary)
        let links = try XCTUnwrap(curve["ShadeLabels"] as? NSMutableArray)
        links[0] = "/commands/45/figures/46/figure/Figure/Panels/0/Frame/BorderLabels/0"
        let changed = try JSONSerialization.data(withJSONObject: root)
        let decoded = try JSONDecoder().decode(MinitabDistributionPlotDocument.self, from: changed)
        XCTAssertNil(decoded.plot(path: figure, subtitles: [], footnotes: []))
    }

    func testImportedECDFPreservesSavedSubsetAfterWorksheetEdit() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D64_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D64_NATIVE is not set")
        }
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let original = try XCTUnwrap(project.runs.first { $0.title.hasPrefix("Empirical CDF") })
        func exportedPlot(_ run: AnalysisRun, source: ResultOutputExport.Source) throws -> EmpiricalCDF {
            let parts = try ResultOutputExport.prepare(run, source: source)
            return try XCTUnwrap(parts.compactMap { part -> EmpiricalCDF? in
                if case .ecdf(let tables) = part { return EmpiricalCDF(tables: tables) }
                return nil
            }.first)
        }
        let plot = try exportedPlot(original, source: .current)
        let series = try XCTUnwrap(plot.series.first)
        XCTAssertEqual(plot.scale, .percent)
        XCTAssertEqual(plot.xAxisLabel, "C1")
        XCTAssertEqual(plot.yAxisLabel, "Percent")
        XCTAssertEqual(plot.yTicks, [0, 20, 40, 60, 80, 100])
        XCTAssertEqual(series.points.map(\.x), [12.1, 12.4])
        XCTAssertEqual(series.points.map(\.probability), [0.5, 1])
        XCTAssertEqual(series.points.map(\.sourceRows), [[1], [3]])
        XCTAssertEqual(series.stepDomain, 11...12.743492907132218)
        XCTAssertEqual(plot.xDomain, 10.8954...13.0349)
        XCTAssertEqual(series.fit.count, 234)
        XCTAssertEqual(series.summary?.count, 2)
        XCTAssertEqual(series.summary?.mean, 12.25)
        XCTAssertEqual(try XCTUnwrap(series.summary?.standardDeviation), 0.21213203435596, accuracy: 1e-12)

        let runIndex = try XCTUnwrap(project.runs.firstIndex { $0.id == original.id })
        let sheetIndex = try XCTUnwrap(project.workbook.sheets.firstIndex { $0.id == original.worksheetID })
        try project.workbook.sheets[sheetIndex].editCell(row: 0, columnID: "C1", text: "99")
        project.runs[runIndex].minitabGraphs = [MinitabProjectGraph(title: try XCTUnwrap(original.minitabGraphs?.first?.title))]
        project.runs[runIndex].minitabGraphCommand?.previewVersion = 44
        let reopened = try SigmaProject.decode(project.encode())
        let restored = reopened.runs[runIndex]
        XCTAssertTrue(reopened.isOutdated(restored))
        XCTAssertEqual(restored.minitabGraphs, original.minitabGraphs)
        XCTAssertEqual(try exportedPlot(restored, source: .changed).series.first?.points.map(\.x), [12.1, 12.4])
    }

    func testImportedECDFFullAndGroupedNativeProjects() throws {
        guard let directory = ProcessInfo.processInfo.environment["SIGMATAB_D64_FULL"] else {
            throw XCTSkip("SIGMATAB_D64_FULL is not set")
        }
        let root = URL(fileURLWithPath: directory)
        for (file, expectedNames, counts) in [
            ("minitab-single-and-group.mpx", ["T1H1"], [32]),
            ("minitab-two-groups.mpx", ["Variety = 1", "Variety = 2"], [16, 16])
        ] {
            let project = try WorkbookReading.openProject(root.appendingPathComponent(file))
            let plots = project.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap { graph in
                graph.ecdfTables.flatMap(EmpiricalCDF.init(tables:))
            }
            let plot = try XCTUnwrap(plots.first { $0.series.map(\.name) == expectedNames }, file)
            XCTAssertEqual(plot.series.map { $0.points.count }, counts, file)
            XCTAssertEqual(plot.series.map { $0.fit.count }, counts.map { _ in 228 }, file)
            XCTAssertEqual(plot.series.compactMap { $0.summary?.count }, counts, file)
            XCTAssertEqual(plot.series.flatMap(\.points).flatMap(\.sourceRows).sorted(), Array(1...32), file)
        }
    }

    func testImportedECDFKeepsFinalObservationWithoutTrailingPlateau() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_OUTLIER"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_OUTLIER is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let tables = try XCTUnwrap(project.runs.flatMap { $0.minitabGraphs ?? [] }.first?.ecdfTables)
        let curve = try XCTUnwrap(EmpiricalCDF(tables: tables)?.series.first)
        XCTAssertEqual(curve.stepDomain?.upperBound, 100)
        XCTAssertEqual(curve.points.last?.x, 100)
        XCTAssertEqual(curve.points.last?.probability, 1)
        XCTAssertEqual(curve.points.flatMap(\.sourceRows).sorted(), Array(1...32))
        XCTAssertEqual(curve.summary?.count, 32)
    }

    func testImportedECDFPreservesNonnormalFitsWithoutNormalSummaries() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_LOGNORMAL_FIXED_SCALE"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_LOGNORMAL_FIXED_SCALE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let plots = project.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap {
            $0.ecdfTables.flatMap(EmpiricalCDF.init(tables:))
        }
        let names = plots.compactMap { $0.subtitles.first?.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(names, ["Normal", "Normal", "Exponential", "Weibull", "Lognormal", "Lognormal", "Lognormal"])
        for plot in plots.dropFirst(2) {
            XCTAssertEqual(plot.series.count, 2)
            XCTAssertEqual(plot.series.flatMap(\.points).flatMap(\.sourceRows).sorted(), Array(1...32))
            for curve in plot.series {
                XCTAssertNil(curve.summary)
                XCTAssertEqual(curve.fit.count, 228)
            }
        }
    }

    func testImportedECDFRejectsAnInconsistentNativeRowMask() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D64_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D64_NATIVE is not set")
        }
        let archive = try Archive(data: Data(contentsOf: URL(fileURLWithPath: path)), accessMode: .read)
        var data = Data()
        _ = try archive.extract(XCTUnwrap(archive["/commands/1/figures/2/figure.json"])) { data.append($0) }
        let raw = try XCTUnwrap(String(data: data, encoding: .utf8))
        let changed = raw.replacingOccurrences(of: "\"Blocks\":[1,0,0,0,0,0,0,0,5,0,0,0,0,0,0,0]",
                                               with: "\"Blocks\":[1,0,0,0,0,0,0,0,3,0,0,0,0,0,0,0]")
        XCTAssertNotEqual(changed, raw)
        let decoded = try JSONDecoder().decode(MinitabEmpiricalCDFDocument.self, from: Data(changed.utf8))
        XCTAssertNil(decoded.tables(title: "Empirical CDF of C1", subtitles: [], footnotes: []))
    }

    func testImportedHistogramRejectsAmbiguousColorWithoutLosingBins() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let archive = try Archive(data: Data(contentsOf: URL(fileURLWithPath: path)), accessMode: .read)
        var data = Data()
        _ = try archive.extract(XCTUnwrap(archive["/commands/1/figures/2/figure.json"])) { data.append($0) }
        let source = try XCTUnwrap(String(data: data, encoding: .utf8))
        let original = "\"Transparency\":0.0,\"FillRGBA_VarEnteredType\":0,\"FillRGBA\":[\"7da7d9ff\"]"
        XCTAssertTrue(source.contains(original))
        let baseline = try XCTUnwrap(JSONDecoder().decode(MinitabHistogramDocument.self, from: data).Figure.histogram)
        let custom = Data(source.replacingOccurrences(of: "7da7d9ff", with: "ff0000ff").utf8)
        XCTAssertEqual(try JSONDecoder().decode(MinitabHistogramDocument.self, from: custom).Figure.histogram?.fillRGBA, "ff0000ff")
        let variableColor = source.replacingOccurrences(
            of: "\"FillColor\":{\"ClassId\":133,\"ObjectType\":3,\"VarEntered\":0",
            with: "\"FillColor\":{\"ClassId\":133,\"ObjectType\":3,\"VarEntered\":1")
        XCTAssertNotEqual(variableColor, source)
        let variableHistogram = try XCTUnwrap(JSONDecoder().decode(MinitabHistogramDocument.self, from: Data(variableColor.utf8)).Figure.histogram)
        XCTAssertNil(variableHistogram.fillRGBA)
        XCTAssertEqual(variableHistogram.panels, baseline.panels)
        for variant in [
            "\"Transparency\":0.5,\"FillRGBA_VarEnteredType\":0,\"FillRGBA\":[\"7da7d9ff\"]",
            "\"Transparency\":0.0,\"FillRGBA_VarEnteredType\":1,\"FillRGBA\":[\"7da7d9ff\"]",
            "\"Transparency\":0.0,\"FillRGBA_VarEnteredType\":0,\"FillRGBA\":[\"7da7d980\"]",
            "\"Transparency\":0.0,\"FillRGBA_VarEnteredType\":0,\"FillRGBA\":[\"invalid!\"]",
            "\"Transparency\":0.0,\"FillRGBA_VarEnteredType\":0,\"FillRGBA\":[\"7da7d9ff\",\"0054a6ff\"]"
        ] {
            let modified = Data(source.replacingOccurrences(of: original, with: variant).utf8)
            let histogram = try XCTUnwrap(JSONDecoder().decode(MinitabHistogramDocument.self, from: modified).Figure.histogram)
            XCTAssertNil(histogram.fillRGBA, variant)
            XCTAssertEqual(histogram.panels, baseline.panels, variant)
        }
    }

    func testImportedMarginalPlotIncludesSavedScatterAndBothHistograms() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let graph = try XCTUnwrap(project.runs.flatMap { $0.minitabGraphs ?? [] }.first)
        XCTAssertEqual(graph.histograms?.count, 2)
        XCTAssertEqual(graph.histograms?.map(\.fillRGBA), ["7da7d9ff", "7da7d9ff"])
        let scatter = try XCTUnwrap(graph.xy)
        XCTAssertEqual(scatter.markerRGBA, "0054a6ff")
        XCTAssertEqual(scatter.markerType, 6)
        XCTAssertEqual(scatter.markerSize, 1)
        XCTAssertEqual(MarginalPlot(importedGraph: graph)?.symbolStyle?.type, 6)
        XCTAssertEqual(MarginalPlot(importedGraph: graph)?.symbolStyle?.size, 1)
        XCTAssertEqual(scatter.xAxis, "C2")
        XCTAssertEqual(scatter.yAxis, "C1")
        let composite = try XCTUnwrap(MarginalPlot(importedGraph: graph))
        XCTAssertEqual(composite.points.map(\.x), scatter.series[0].points.map(\.x))
        XCTAssertEqual(composite.points.map(\.y), scatter.series[0].points.map(\.y))
        XCTAssertEqual(composite.x.bins, graph.histograms?[0].panels[0].bins)
        XCTAssertEqual(composite.y.bins, graph.histograms?[1].panels[0].bins)
        XCTAssertEqual(composite.x.domain.lowerBound, -2.5, accuracy: 1e-12)
        XCTAssertEqual(composite.x.domain.upperBound, 26.5, accuracy: 1e-12)
        XCTAssertEqual(composite.y.domain.lowerBound, 10.8333, accuracy: 1e-12)
        XCTAssertEqual(composite.y.domain.upperBound, 12.802, accuracy: 1e-12)
        XCTAssertEqual(scatter.xTicks, [0, 5, 10, 15, 20, 25])
        XCTAssertEqual(scatter.yTicks, [11, 11.5, 12, 12.5])
        XCTAssertEqual(composite.x.ticks, scatter.xTicks)
        XCTAssertEqual(composite.y.ticks, scatter.yTicks)
        XCTAssertEqual(scatter.xGrid, true)
        XCTAssertEqual(scatter.yGrid, true)
        XCTAssertEqual(scatter.xGridRGBA, "e5e5e5ff")
        XCTAssertEqual(scatter.yGridRGBA, "e5e5e5ff")
        XCTAssertEqual(scatter.xAxisRGBA, "808080ff")
        XCTAssertEqual(scatter.yAxisRGBA, "808080ff")
        XCTAssertTrue(composite.x.grid)
        XCTAssertTrue(composite.y.grid)
        var incompatible = graph
        let original = try XCTUnwrap(incompatible.histograms?.first)
        let wrongBin = HistogramBin(lower: 0, upper: 1, count: 1)
        incompatible.histograms?[0] = .init(xAxis: original.xAxis, yAxis: original.yAxis,
            panels: [.init(label: "", bins: [wrongBin], fit: [])], sharedY: original.sharedY)
        XCTAssertNil(MarginalPlot(importedGraph: incompatible))
        var badBounds = graph
        badBounds.xy?.xBounds = .init(lower: 4, upper: 2)
        XCTAssertNil(MarginalPlot(importedGraph: badBounds))
        var badRun = project.runs[0]
        badRun.minitabGraphs?[0] = badBounds
        XCTAssertThrowsError(try ResultOutputExport.prepare(badRun, source: .current))
        badRun = project.runs[0]
        badRun.minitabGraphs?[0].tables = [.init(section: nil, title: nil, headers: ["Hidden"], rows: [[.text("extra")]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(badRun, source: .current))
        badBounds = graph
        badBounds.xy?.yBounds = nil
        XCTAssertNil(MarginalPlot(importedGraph: badBounds))
        XCTAssertEqual(scatter.series.first?.points.map(\.x), (1...24).map(Double.init))
        XCTAssertEqual(scatter.series.first?.points.map(\.y), [12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.2, 12.1,
            11.4, 12.6, 12, 11.7, 11.6, 11.7, 11.2, 11.5, 11.9, 11.3, 11.8, 11.4, 11.7, 11, 11.2, 11.6])
        let exported = try MinitabProjectWriting.encode(project)
        let originalArchive = try Archive(data: Data(contentsOf: URL(fileURLWithPath: path)), accessMode: .read)
        let outputArchive = try Archive(data: exported, accessMode: .read)
        for member in ["/commands/1/graphs/6/graph.json", "/commands/1/figures/2/figure.json",
                       "/commands/1/figures/3/figure.json", "/commands/1/figures/4/figure.json"] {
            func contents(_ archive: Archive) throws -> Data {
                var result = Data()
                _ = try archive.extract(XCTUnwrap(archive[member])) { result.append($0) }
                return result
            }
            XCTAssertEqual(try contents(outputArchive), try contents(originalArchive), member)
        }
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try exported.write(to: mpx, options: .withoutOverwriting)
        let reopenedMPX = try WorkbookReading.openProject(mpx)
        XCTAssertEqual(reopenedMPX.runs.first?.minitabGraphs?.first?.xy, graph.xy)
        XCTAssertEqual(reopenedMPX.runs.first?.minitabGraphs?.first?.histograms, graph.histograms)
        let saved = try SigmaProject.decode(project.encode())
        let restored = try XCTUnwrap(saved.runs.flatMap { $0.minitabGraphs ?? [] }.first)
        XCTAssertEqual(restored.xy, graph.xy)
        XCTAssertEqual(restored.histograms, graph.histograms)
        for version in [25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36] {
            var older = project
            older.runs[0].minitabGraphCommand?.previewVersion = version
            if version == 25 {
                older.runs[0].minitabGraphs?[0].xy = nil
                older.runs[0].minitabGraphs?[0].marginalHistogram = nil
            } else if version == 26 {
                older.runs[0].minitabGraphs?[0].xy?.xBounds = nil
                older.runs[0].minitabGraphs?[0].xy?.yBounds = nil
            } else if version == 27 {
                older.runs[0].minitabGraphs?[0].xy?.xTicks = nil
                older.runs[0].minitabGraphs?[0].xy?.yTicks = nil
            } else if version == 28 {
                older.runs[0].minitabGraphs?[0].histograms?[0].fillRGBA = nil
            } else if version == 29 {
                older.runs[0].minitabGraphs?[0].xy?.markerRGBA = nil
            } else if version == 30 {
                older.runs[0].minitabGraphs?[0].xy?.markerType = nil
                older.runs[0].minitabGraphs?[0].xy?.markerSize = nil
            } else if version == 31 {
                older.runs[0].minitabGraphs?[0].xy?.xGrid = nil
                older.runs[0].minitabGraphs?[0].xy?.yGrid = nil
            } else if version == 32 {
                older.runs[0].minitabGraphs?[0].xy?.xGridRGBA = nil
                older.runs[0].minitabGraphs?[0].xy?.yGridRGBA = nil
            } else if version == 33 {
                older.runs[0].minitabGraphs?[0].xy?.xLowDisplay = nil
                older.runs[0].minitabGraphs?[0].xy?.xHighDisplay = nil
                older.runs[0].minitabGraphs?[0].xy?.yLowDisplay = nil
                older.runs[0].minitabGraphs?[0].xy?.yHighDisplay = nil
            } else if version == 34 {
                older.runs[0].minitabGraphs?[0].xy?.xAxisRGBA = nil
                older.runs[0].minitabGraphs?[0].xy?.yAxisRGBA = nil
            } else if version == 35 {
                older.runs[0].minitabGraphs?[0].xy?.subtitles = nil
                older.runs[0].minitabGraphs?[0].xy?.footnotes = nil
            } else {
                older.runs[0].minitabGraphs?[0].xy?.xReferenceValues = nil
                older.runs[0].minitabGraphs?[0].xy?.yReferenceValues = nil
                older.runs[0].minitabGraphs?[0].xy?.xReferenceColors = nil
                older.runs[0].minitabGraphs?[0].xy?.yReferenceColors = nil
            }
            let upgraded = try SigmaProject.decode(older.encode())
            XCTAssertEqual(upgraded.runs.first?.minitabGraphs?.first?.xy, graph.xy)
            XCTAssertEqual(upgraded.runs.first?.minitabGraphs?.first?.marginalHistogram, true)
            XCTAssertEqual(upgraded.runs.first?.minitabGraphs?.first?.histograms, graph.histograms)
        }
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let withoutSource = command.rebuildPreview(source: nil, treeBudget: .init())
        XCTAssertNil(withoutSource.graphs.first?.xy)
        XCTAssertEqual(withoutSource.graphs.first?.histograms?.count, 2)
    }

    func testImportedMarginalRejectsReusedSourceColumnNumber() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        struct LinkedScatter: Decodable { let Figure: MinitabResidualPlotDocument.Scatter }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let run = try XCTUnwrap(project.runs.first)
        let data = try XCTUnwrap(run.minitabGraphCommand?.members["commands/1/figures/4/figure.json"])
        let linked = try JSONDecoder().decode(LinkedScatter.self, from: data).Figure
        var sheet = try XCTUnwrap(project.workbook.sheets.first { $0.id == run.worksheetID })
        let scatter = try XCTUnwrap(run.minitabGraphs?.first?.xy)
        try sheet.moveColumns(["C1"], before: nil)
        XCTAssertEqual(linked.marginalXY(source: sheet, readBlob: { _, _ in nil })?.series, scatter.series)
        let removed = try XCTUnwrap(sheet.columns.last)
        try sheet.deleteColumn(id: "C1")
        try sheet.addColumn(name: removed.name, kind: .numeric)
        let replacement = try XCTUnwrap(sheet.columns.lastIndex { $0.id == "C1" })
        sheet.columns[replacement].values = removed.values
        sheet.columns[replacement].storedRowCount = removed.storedRowCount
        XCTAssertNil(linked.marginalXY(source: sheet, readBlob: { _, _ in nil }))
    }

    func testImportedMarginalGridRestoresEachValidAxisIndependently() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let key = "commands/1/figures/4/figure.json"
        func graph(_ value: Any, active: Any? = nil) throws -> MinitabProjectGraph {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(command.members[key]), options: .mutableContainers) as? NSMutableDictionary)
            let figure = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
            let panel = try XCTUnwrap((figure["Panels"] as? [NSMutableDictionary])?.first)
            let frame = try XCTUnwrap(panel["Frame"] as? NSMutableDictionary)
            let xGrid = try XCTUnwrap(frame["XGridLine"] as? NSMutableDictionary)
            xGrid["Show"] = value
            if let active { xGrid["Active"] = active }
            var members = command.members
            members[key] = try JSONSerialization.data(withJSONObject: root)
            let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            return try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        }
        let disabled = try graph(false)
        XCTAssertEqual(disabled.xy?.xGrid, false)
        XCTAssertEqual(disabled.xy?.yGrid, true)
        XCTAssertFalse(try XCTUnwrap(MarginalPlot(importedGraph: disabled)).x.grid)
        XCTAssertTrue(try XCTUnwrap(MarginalPlot(importedGraph: disabled)).y.grid)
        let invalid = try graph("invalid")
        XCTAssertNil(invalid.xy?.xGrid)
        XCTAssertEqual(invalid.xy?.yGrid, true)
        XCTAssertEqual(invalid.xy?.series.first?.points.count, 24)
        let inactive = try graph(true, active: false)
        XCTAssertNil(inactive.xy?.xGrid)
        XCTAssertEqual(inactive.xy?.yGrid, true)
    }

    func testImportedMarginalGridColorRejectsAmbiguousSettings() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let key = "commands/1/figures/4/figure.json"
        func graph(_ edit: (NSMutableDictionary) throws -> Void) throws -> MinitabProjectGraph {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(command.members[key]), options: .mutableContainers) as? NSMutableDictionary)
            let figure = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
            let panel = try XCTUnwrap((figure["Panels"] as? [NSMutableDictionary])?.first)
            let frame = try XCTUnwrap(panel["Frame"] as? NSMutableDictionary)
            let grid = try XCTUnwrap(frame["XGridLine"] as? NSMutableDictionary)
            let state = try XCTUnwrap(grid["GridState"] as? NSMutableDictionary)
            try edit(state)
            var members = command.members
            members[key] = try JSONSerialization.data(withJSONObject: root)
            let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            return try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        }
        let custom = try graph { $0["RGBA"] = "ff0000ff" }
        XCTAssertEqual(custom.xy?.xGridRGBA, "ff0000ff")
        XCTAssertEqual(custom.xy?.yGridRGBA, "e5e5e5ff")
        for variant in 0..<5 {
            let invalid = try graph { state in
                switch variant {
                case 0: state["RGBA"] = "invalid"
                case 1: state["RGBA"] = "ff000080"
                case 2: state["RGBA_VarEnteredType"] = 1
                case 3: try XCTUnwrap(state["Color"] as? NSMutableDictionary)["VarEntered"] = 1
                default: try XCTUnwrap(state["Color"] as? NSMutableDictionary)["WorksheetVar"] = ["Value": 1]
                }
            }
            XCTAssertNil(invalid.xy?.xGridRGBA, "variant \(variant)")
            XCTAssertEqual(invalid.xy?.yGridRGBA, "e5e5e5ff")
            XCTAssertEqual(invalid.xy?.xGrid, true)
            XCTAssertEqual(invalid.xy?.series.first?.points.count, 24)
        }
    }

    func testImportedMarginalRestoresIndependentAxisDisplayFlags() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let key = "commands/1/figures/4/figure.json"
        var latestCommand: MinitabGraphCommand?
        func graph(_ edit: (NSMutableDictionary, NSMutableDictionary) throws -> Void) throws -> MinitabProjectGraph {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(command.members[key]), options: .mutableContainers) as? NSMutableDictionary)
            let figure = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
            let panel = try XCTUnwrap((figure["Panels"] as? [NSMutableDictionary])?.first)
            let frame = try XCTUnwrap(panel["Frame"] as? NSMutableDictionary)
            let x = try XCTUnwrap(frame["XScale"] as? NSMutableDictionary)
            let y = try XCTUnwrap(frame["YScale"] as? NSMutableDictionary)
            try edit(x, y)
            var members = command.members
            members[key] = try JSONSerialization.data(withJSONObject: root)
            let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            latestCommand = altered
            return try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        }
        let changed = try graph { x, y in
            x["LowTickLabelsVisible"] = false
            x["HighMinorTicksVisible"] = true
            y["LowAxisLineVisible"] = false
            y["HighMajorTicksVisible"] = true
            y["HighTickLabelsVisible"] = true
        }
        let plot = try XCTUnwrap(MarginalPlot(importedGraph: changed))
        XCTAssertFalse(plot.x.lowDisplay.majorLabels)
        XCTAssertTrue(plot.x.highDisplay.minorTicks)
        XCTAssertFalse(plot.y.lowDisplay.line)
        XCTAssertTrue(plot.y.highDisplay.majorTicks)
        XCTAssertTrue(plot.y.highDisplay.majorLabels)
        XCTAssertTrue(plot.x.grid)
        XCTAssertEqual(plot.points.count, 24)
        var customProject = project
        customProject.runs[0].minitabGraphCommand = try XCTUnwrap(latestCommand)
        customProject.runs[0].minitabGraphs = [changed]
        let saved = try SigmaProject.decode(customProject.encode())
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(saved).write(to: output, options: .withoutOverwriting)
        let reopened = try WorkbookReading.openProject(output)
        for candidate in [saved, reopened] {
            let restored = try XCTUnwrap(candidate.runs.first?.minitabGraphs?.first.flatMap(MarginalPlot.init(importedGraph:)))
            XCTAssertEqual(restored.x.lowDisplay, plot.x.lowDisplay)
            XCTAssertEqual(restored.x.highDisplay, plot.x.highDisplay)
            XCTAssertEqual(restored.y.lowDisplay, plot.y.lowDisplay)
            XCTAssertEqual(restored.y.highDisplay, plot.y.highDisplay)
        }
        let invalid = try graph { x, y in
            x["LowTickLabelsVisible"] = "invalid"
            y["HighTickLabelsVisible"] = true
        }
        let fallback = try XCTUnwrap(MarginalPlot(importedGraph: invalid))
        XCTAssertTrue(fallback.x.lowDisplay.majorLabels)
        XCTAssertTrue(fallback.y.highDisplay.majorLabels)
        XCTAssertEqual(fallback.points.count, 24)
        let inactive = try graph { x, y in
            x["Active"] = false
            x["HighTickLabelsVisible"] = true
            y["HighTickLabelsVisible"] = true
        }
        let inactivePlot = try XCTUnwrap(MarginalPlot(importedGraph: inactive))
        XCTAssertFalse(inactivePlot.x.highDisplay.majorLabels)
        XCTAssertTrue(inactivePlot.y.highDisplay.majorLabels)
        let hidden = try graph { x, _ in x["Show"] = false }
        let hiddenPlot = try XCTUnwrap(MarginalPlot(importedGraph: hidden))
        XCTAssertEqual(hiddenPlot.x.lowDisplay, .init(line: false, majorTicks: false, majorLabels: false, minorTicks: false))
        XCTAssertEqual(hiddenPlot.x.highDisplay, .init(line: false, majorTicks: false, majorLabels: false, minorTicks: false))
        XCTAssertTrue(hiddenPlot.y.lowDisplay.majorLabels)
    }

    func testImportedMarginalAxisColorsRejectAmbiguousSettings() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let key = "commands/1/figures/4/figure.json"
        func graph(_ edit: (NSMutableDictionary) throws -> Void) throws -> MinitabProjectGraph {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(command.members[key]), options: .mutableContainers) as? NSMutableDictionary)
            let figure = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
            let scale = try XCTUnwrap((figure["ScaleStates"] as? [NSMutableDictionary])?.first)
            try edit(scale)
            var members = command.members
            members[key] = try JSONSerialization.data(withJSONObject: root)
            let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            return try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        }
        let custom = try graph { $0["RGBA"] = "ff0000ff" }
        XCTAssertEqual(custom.xy?.xAxisRGBA, "ff0000ff")
        XCTAssertEqual(custom.xy?.yAxisRGBA, "808080ff")
        for variant in 0..<8 {
            let invalid = try graph { scale in
                switch variant {
                case 0: scale["RGBA"] = "invalid"
                case 1: scale["RGBA"] = "ff000080"
                case 2: scale["RGBA_VarEnteredType"] = 1
                case 3: try XCTUnwrap(scale["Color"] as? NSMutableDictionary)["VarEntered"] = 1
                case 4: try XCTUnwrap(scale["Color"] as? NSMutableDictionary)["WorksheetVar"] = ["Value": 1]
                case 5: try XCTUnwrap(scale["Axis"] as? NSMutableDictionary)["Value"] = 2
                case 6: try XCTUnwrap(scale["Color"] as? NSMutableDictionary)["Value"] = "invalid"
                default: try XCTUnwrap(scale["Color"] as? NSMutableDictionary)["Graphsheet"] = ["Id": "other"]
                }
            }
            XCTAssertNil(invalid.xy?.xAxisRGBA, "variant \(variant)")
            XCTAssertEqual(invalid.xy?.yAxisRGBA, "808080ff")
            XCTAssertEqual(invalid.xy?.series.first?.points.count, 24)
            XCTAssertEqual(invalid.xy?.xBounds?.lower, -2.5)
        }
    }

    func testImportedMarginalRestoresVisibleSubtitlesAndFootnotes() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let key = "commands/1/graphs/6/graph.json"
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(command.members[key]), options: .mutableContainers) as? NSMutableDictionary)
        let graph = try XCTUnwrap(root["Graph"] as? NSMutableDictionary)
        let annotations = try XCTUnwrap(graph["AnnotationSet"] as? NSMutableDictionary)
        let elements = try XCTUnwrap(annotations["GraphElements"] as? [NSMutableDictionary])
        for (key, text) in [(44, "Подзаголовок проверки"), (45, "Сноска результата")] {
            let element = try XCTUnwrap(elements.first { ($0["Key"] as? Int) == key &&
                (($0["Value"] as? NSDictionary)?["Tag"] as? String)?.hasPrefix(key == 44 ? "Subtitle:" : "Footnote:") == true })
            let value = try XCTUnwrap(element["Value"] as? NSMutableDictionary)
            value["Show"] = true
            let state = try XCTUnwrap(value["StateObject"] as? NSMutableDictionary)
            let field = try XCTUnwrap(state["Text"] as? NSMutableDictionary)
            field["Value"] = text
        }
        var members = command.members
        members[key] = try JSONSerialization.data(withJSONObject: root)
        let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
            previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
            blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
        let imported = try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        let plot = try XCTUnwrap(MarginalPlot(importedGraph: imported))
        XCTAssertEqual(plot.subtitles, ["Подзаголовок проверки"])
        XCTAssertEqual(plot.footnotes, ["Сноска результата"])
        XCTAssertEqual(plot.points.count, 24)
        var customProject = project
        customProject.runs[0].minitabGraphCommand = altered
        customProject.runs[0].minitabGraphs = [imported]
        let saved = try SigmaProject.decode(customProject.encode())
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(saved).write(to: output, options: .withoutOverwriting)
        let reopened = try WorkbookReading.openProject(output)
        for candidate in [saved, reopened] {
            let restored = try XCTUnwrap(candidate.runs.first?.minitabGraphs?.first.flatMap(MarginalPlot.init(importedGraph:)))
            XCTAssertEqual(restored.subtitles, plot.subtitles)
            XCTAssertEqual(restored.footnotes, plot.footnotes)
        }
        let outputArchive = try Archive(data: Data(contentsOf: output), accessMode: .read)
        var restoredBytes = Data()
        _ = try outputArchive.extract(XCTUnwrap(outputArchive["/" + key])) { restoredBytes.append($0) }
        XCTAssertEqual(restoredBytes, members[key])
        var legacy = customProject
        legacy.runs[0].minitabGraphCommand?.previewVersion = 35
        legacy.runs[0].minitabGraphs?[0].xy?.subtitles = nil
        legacy.runs[0].minitabGraphs?[0].xy?.footnotes = nil
        let upgraded = try SigmaProject.decode(legacy.encode())
        let restored = try XCTUnwrap(upgraded.runs.first?.minitabGraphs?.first.flatMap(MarginalPlot.init(importedGraph:)))
        XCTAssertEqual(restored.subtitles, plot.subtitles)
        XCTAssertEqual(restored.footnotes, plot.footnotes)
        var historical = customProject
        let sourceIndex = try XCTUnwrap(historical.workbook.sheets.firstIndex { $0.id == source.id })
        try historical.workbook.sheets[sourceIndex].editCell(row: 0, columnID: "C1", text: "99")
        historical.runs[0].minitabGraphCommand?.previewVersion = 35
        let historicalSaved = try SigmaProject.decode(historical.encode())
        let historicalRun = try XCTUnwrap(historicalSaved.runs.first)
        XCTAssertTrue(historicalSaved.isOutdated(historicalRun))
        let historicalPlot = try XCTUnwrap(historicalRun.minitabGraphs?.first.flatMap(MarginalPlot.init(importedGraph:)))
        XCTAssertEqual(historicalPlot.subtitles, plot.subtitles)
        XCTAssertEqual(historicalPlot.footnotes, plot.footnotes)
        let first = try XCTUnwrap(elements.first { ($0["Key"] as? Int) == 44 && (($0["Value"] as? NSDictionary)?["Tag"] as? String)?.hasPrefix("Subtitle:") == true })
        try XCTUnwrap(first["Value"] as? NSMutableDictionary)["Show"] = false
        members[key] = try JSONSerialization.data(withJSONObject: root)
        let hidden = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
            previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
            blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
        let hiddenGraph = try XCTUnwrap(hidden.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        let hiddenPlot = try XCTUnwrap(MarginalPlot(importedGraph: hiddenGraph))
        XCTAssertTrue(hiddenPlot.subtitles.isEmpty)
        XCTAssertEqual(hiddenPlot.footnotes, plot.footnotes)
        try XCTUnwrap(first["Value"] as? NSMutableDictionary)["Show"] = true
        annotations["GraphElements"] = Array(repeating: first, count: 2049)
        members[key] = try JSONSerialization.data(withJSONObject: root)
        let excessive = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
            previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
            blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
        XCTAssertTrue(excessive.rebuildPreview(source: source, treeBudget: .init()).graphs.isEmpty)
    }

    func testImportedMarginalRestoresNativeReferencePositions() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"],
              let samples = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE or MINITAB_SAMPLES is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let referenceFile = URL(fileURLWithPath: samples).appendingPathComponent("releases/20261217_TAGUCHI_AVERAGE_REFERENCE/minitab-control.mpx")
        let archive = try Archive(data: Data(contentsOf: referenceFile), accessMode: .read)
        var referenceData = Data()
        _ = try archive.extract(XCTUnwrap(archive["/commands/1/graphs/3/graph.json"])) { referenceData.append($0) }
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: referenceData) as? [String: Any])
        let rootGraph = try XCTUnwrap(original["Graph"] as? [String: Any])
        let figures = try XCTUnwrap(rootGraph["FigureList"] as? [[String: Any]])
        let firstFigure = try XCTUnwrap((figures.first?["Figures"] as? [[String: Any]])?.first)
        let panel = try XCTUnwrap((firstFigure["Panels"] as? [[String: Any]])?.first)
        let oldFrame = try XCTUnwrap(panel["Frame"] as? [String: Any])
        let originalLine = try XCTUnwrap((oldFrame["YReference"] as? [[String: Any]])?.first)
        func line(axis: Int, value: Double, show: Bool = true) throws -> NSMutableDictionary {
            let result = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: originalLine), options: .mutableContainers) as? NSMutableDictionary)
            result["Show"] = show
            result["AxisType"] = axis
            let state = try XCTUnwrap(result["ReferenceState"] as? NSMutableDictionary)
            try XCTUnwrap(state["Axis"] as? NSMutableDictionary)["Value"] = axis
            try XCTUnwrap(state["ReferencePos"] as? NSMutableDictionary)["Value"] = value
            return result
        }
        let key = "commands/1/figures/4/figure.json"
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(command.members[key]), options: .mutableContainers) as? NSMutableDictionary)
        let figure = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
        let currentPanel = try XCTUnwrap((figure["Panels"] as? [NSMutableDictionary])?.first)
        let frame = try XCTUnwrap(currentPanel["Frame"] as? NSMutableDictionary)
        frame["XReference"] = [try line(axis: 1, value: 7), try line(axis: 1, value: 17), try line(axis: 1, value: 9, show: false)]
        frame["YReference"] = [try line(axis: 2, value: 11.5)]
        var members = command.members
        members[key] = try JSONSerialization.data(withJSONObject: root)
        let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
            previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
            blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
        let graph = try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        let plot = try XCTUnwrap(MarginalPlot(importedGraph: graph))
        XCTAssertEqual(plot.x.references, [7, 17])
        XCTAssertEqual(plot.y.references, [11.5])
        XCTAssertEqual(graph.xy?.xReferenceColors, ["999999ff", "999999ff"])
        XCTAssertEqual(graph.xy?.yReferenceColors, ["999999ff"])
        XCTAssertEqual(plot.points.count, 24)
        var customProject = project
        customProject.runs[0].minitabGraphCommand = altered
        customProject.runs[0].minitabGraphs = [graph]
        let saved = try SigmaProject.decode(customProject.encode())
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(saved).write(to: output, options: .withoutOverwriting)
        let reopened = try WorkbookReading.openProject(output)
        for candidate in [saved, reopened] {
            let restoredGraph = try XCTUnwrap(candidate.runs.first?.minitabGraphs?.first)
            let restored = try XCTUnwrap(MarginalPlot(importedGraph: restoredGraph))
            XCTAssertEqual(restored.x.references, [7, 17])
            XCTAssertEqual(restored.y.references, [11.5])
            XCTAssertEqual(restoredGraph.xy?.xReferenceColors, ["999999ff", "999999ff"])
        }
        let outputArchive = try Archive(data: Data(contentsOf: output), accessMode: .read)
        var restoredBytes = Data()
        _ = try outputArchive.extract(XCTUnwrap(outputArchive["/" + key])) { restoredBytes.append($0) }
        XCTAssertEqual(restoredBytes, members[key])
        var legacy = customProject
        legacy.runs[0].minitabGraphCommand?.previewVersion = 36
        legacy.runs[0].minitabGraphs?[0].xy?.xReferenceValues = nil
        legacy.runs[0].minitabGraphs?[0].xy?.yReferenceValues = nil
        legacy.runs[0].minitabGraphs?[0].xy?.xReferenceColors = nil
        legacy.runs[0].minitabGraphs?[0].xy?.yReferenceColors = nil
        let upgraded = try SigmaProject.decode(legacy.encode())
        XCTAssertEqual(upgraded.runs.first?.minitabGraphs?.first?.xy?.xReferenceValues, [7, 17])
        var historical = customProject
        let sourceIndex = try XCTUnwrap(historical.workbook.sheets.firstIndex { $0.id == source.id })
        try historical.workbook.sheets[sourceIndex].editCell(row: 0, columnID: "C1", text: "99")
        historical.runs[0].minitabGraphCommand?.previewVersion = 36
        let history = try SigmaProject.decode(historical.encode())
        let historicalRun = try XCTUnwrap(history.runs.first)
        XCTAssertTrue(history.isOutdated(historicalRun))
        XCTAssertEqual(historicalRun.minitabGraphs?.first?.xy?.xReferenceValues, [7, 17])
        XCTAssertEqual(historicalRun.minitabGraphs?.first?.xy?.xReferenceColors, ["999999ff", "999999ff"])
        XCTAssertThrowsError(try MinitabProjectWriting.encode(history))
        for variant in 0..<5 {
            let badLine = try line(axis: 1, value: 7)
            let badState = try XCTUnwrap(badLine["ReferenceState"] as? NSMutableDictionary)
            switch variant {
            case 0: try XCTUnwrap(badState["ReferencePos"] as? NSMutableDictionary)["Numeric"] = false
            case 1: badState["RGBA"] = "ff000080"
            case 2: try XCTUnwrap(badState["Type"] as? NSMutableDictionary)["Value"] = 1
            case 3: try XCTUnwrap(badState["Size"] as? NSMutableDictionary)["Value"] = 2
            default: badState["RGBA"] = "invalid"
            }
            frame["XReference"] = [badLine]
            members[key] = try JSONSerialization.data(withJSONObject: root)
            let invalid = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            let invalidGraph = try XCTUnwrap(invalid.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
            XCTAssertEqual(invalidGraph.xy?.marginalReferencesIncomplete, true, "variant \(variant)")
            XCTAssertNil(MarginalPlot(importedGraph: invalidGraph))
            var invalidRun = try XCTUnwrap(project.runs.first)
            invalidRun.minitabGraphs = [invalidGraph]
            XCTAssertThrowsError(try ResultOutputExport.prepare(invalidRun, source: .current))
            if variant == 0 {
                invalidRun.minitabGraphCommand = invalid
                var preserved = project
                preserved.runs[0] = invalidRun
                let data = try MinitabProjectWriting.encode(preserved)
                let zip = try Archive(data: data, accessMode: .read)
                var originalBytes = Data()
                _ = try zip.extract(XCTUnwrap(zip["/" + key])) { originalBytes.append($0) }
                XCTAssertEqual(originalBytes, members[key])
            }
        }
        let labelFile = URL(fileURLWithPath: samples).appendingPathComponent("20261206-predictive-optimizer/InjectionProcessMultipleResponses.MPX")
        let labelArchive = try Archive(data: Data(contentsOf: labelFile), accessMode: .read)
        var labelData = Data()
        _ = try labelArchive.extract(XCTUnwrap(labelArchive["/commands/25/graphs/27/graph.json"])) { labelData.append($0) }
        let labelRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: labelData) as? [String: Any])
        let labelGraph = try XCTUnwrap(labelRoot["Graph"] as? [String: Any])
        let labelGroups = try XCTUnwrap(labelGraph["FigureList"] as? [[String: Any]])
        let labelFigures = try XCTUnwrap(labelGroups.first?["Figures"] as? [[String: Any]])
        let labelPanels = try XCTUnwrap(labelFigures.first?["Panels"] as? [[String: Any]])
        let labelFrame = try XCTUnwrap(labelPanels.first?["Frame"] as? [String: Any])
        let labeledReference = try XCTUnwrap((labelFrame["XReference"] as? [[String: Any]])?.first)
        let nativeLabel = try XCTUnwrap(labeledReference["BorderLabel"] as? [String: Any])
        let labeled = try line(axis: 1, value: 7)
        labeled["BorderLabel"] = nativeLabel
        frame["XReference"] = [labeled]
        frame["YReference"] = []
        func labelGraphForCurrentFrame() throws -> (MinitabProjectGraph, MinitabGraphCommand) {
            members[key] = try JSONSerialization.data(withJSONObject: root)
            let command = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            return (try XCTUnwrap(command.rebuildPreview(source: source, treeBudget: .init()).graphs.first), command)
        }
        let (withLabel, labelCommand) = try labelGraphForCurrentFrame()
        XCTAssertNil(withLabel.xy?.marginalReferencesIncomplete)
        XCTAssertEqual(withLabel.xy?.xReferenceLabels?.first??.text, "Optimal = 89.92")
        XCTAssertEqual(withLabel.xy?.xReferenceLabels?.first??.color, "515151ff")
        XCTAssertNotNil(MarginalPlot(importedGraph: withLabel))
        var labelRun = try XCTUnwrap(project.runs.first)
        labelRun.minitabGraphs = [withLabel]
        XCTAssertNoThrow(try ResultOutputExport.prepare(labelRun, source: .current))
        var oldPreview = project
        oldPreview.runs[0].minitabGraphCommand = labelCommand
        oldPreview.runs[0].minitabGraphCommand?.previewVersion = 40
        oldPreview.runs[0].minitabGraphs = [graph]
        let sourceFreeGraphs = labelCommand.rebuildPreview(source: nil, treeBudget: .init()).graphs
        XCTAssertEqual(sourceFreeGraphs.count, 1)
        XCTAssertEqual(sourceFreeGraphs.first?.histograms?.map(\.xAxis), graph.histograms?.map(\.xAxis))
        let migrated = try SigmaProject.decode(oldPreview.encode())
        XCTAssertEqual(migrated.runs.first?.minitabGraphs?.first?.xy?.xReferenceLabels?.first??.text, "Optimal = 89.92")
        var oldHistorical = oldPreview
        let historicalSource = try XCTUnwrap(oldHistorical.workbook.sheets.firstIndex { $0.id == source.id })
        try oldHistorical.workbook.sheets[historicalSource].editCell(row: 0, columnID: "C1", text: "99")
        let migratedHistorical = try SigmaProject.decode(oldHistorical.encode())
        let historicalGraph = try XCTUnwrap(migratedHistorical.runs.first?.minitabGraphs?.first)
        XCTAssertEqual(historicalGraph.xy?.xReferenceLabels?.first??.text, "Optimal = 89.92")
        XCTAssertEqual(historicalGraph.xy?.series, graph.xy?.series)
        XCTAssertEqual(historicalGraph.histograms, graph.histograms)
        let historicalReopened = try SigmaProject.decode(migratedHistorical.encode())
        XCTAssertEqual(historicalReopened.runs.first?.minitabGraphs?.first?.xy?.xReferenceLabels?.first??.text, "Optimal = 89.92")
        var missingSource = oldPreview
        missingSource.workbook.sheets = [Worksheet(id: 999, name: "Other", rowCount: 0, columns: [])]
        let missingReopened = try SigmaProject.decode(missingSource.encode())
        XCTAssertEqual(missingReopened.runs.first?.minitabGraphs?.first?.xy?.xReferenceLabels?.first??.text, "Optimal = 89.92")
        XCTAssertEqual(missingReopened.runs.first?.minitabGraphs?.first?.xy?.series, graph.xy?.series)
        let graphKey = try XCTUnwrap(labelCommand.members.keys.first { $0.hasSuffix("/graphs/6/graph.json") })
        var ambiguousMembers = labelCommand.members
        ambiguousMembers[labelCommand.prefix + "/graphs/999/graph.json"] = labelCommand.members[graphKey]
        var ambiguous = oldHistorical
        ambiguous.runs[0].minitabGraphCommand = MinitabGraphCommand(prefix: labelCommand.prefix, metadata: labelCommand.metadata,
            members: ambiguousMembers, previewVersion: 40, tableGroupPath: labelCommand.tableGroupPath,
            blobs: labelCommand.blobs, packedTreeBytes: labelCommand.packedTreeBytes)
        let uncertain = try SigmaProject.decode(ambiguous.encode())
        XCTAssertEqual(uncertain.runs.first?.minitabGraphs?.first?.xy?.marginalReferencesIncomplete, true)
        XCTAssertEqual(uncertain.runs.first?.minitabGraphs?.first?.xy?.series, graph.xy?.series)
        let savedNative = try SigmaProject.decode(migrated.encode())
        XCTAssertEqual(savedNative.runs.first?.minitabGraphs?.first?.xy?.xReferenceLabels?.first??.text, "Optimal = 89.92")
        let savedWithLabel = try MinitabProjectWriting.encode(migrated)
        let preservedArchive = try Archive(data: savedWithLabel, accessMode: .read)
        var preservedBytes = Data()
        _ = try preservedArchive.extract(XCTUnwrap(preservedArchive["/" + key])) { preservedBytes.append($0) }
        XCTAssertEqual(preservedBytes, members[key])
        let reopenedURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: reopenedURL) }
        try savedWithLabel.write(to: reopenedURL, options: .withoutOverwriting)
        let reopenedLabel = try WorkbookReading.openProject(reopenedURL)
        XCTAssertEqual(reopenedLabel.runs.first?.minitabGraphs?.first?.xy?.xReferenceLabels?.first??.text, "Optimal = 89.92")
        let movedLabel = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: nativeLabel), options: .mutableContainers) as? NSMutableDictionary)
        movedLabel["MovedByUser"] = true
        labeled["BorderLabel"] = movedLabel
        XCTAssertEqual(try labelGraphForCurrentFrame().0.xy?.marginalReferencesIncomplete, true)
        let (_, movedCommand) = try labelGraphForCurrentFrame()
        var movedHistorical = oldHistorical
        movedHistorical.runs[0].minitabGraphCommand = movedCommand
        movedHistorical.runs[0].minitabGraphCommand?.previewVersion = 40
        let migratedMoved = try SigmaProject.decode(movedHistorical.encode())
        XCTAssertEqual(migratedMoved.runs.first?.minitabGraphs?.first?.xy?.marginalReferencesIncomplete, true)
        XCTAssertEqual(migratedMoved.runs.first?.minitabGraphs?.first?.xy?.series, graph.xy?.series)
        movedLabel["MovedByUser"] = false
        let movedState = try XCTUnwrap(movedLabel["BorderLabelState"] as? NSMutableDictionary)
        let movedText = try XCTUnwrap(movedState["LabelText"] as? NSMutableDictionary)
        movedText["Graphsheet"] = ["unexpected": true]
        XCTAssertEqual(try labelGraphForCurrentFrame().0.xy?.marginalReferencesIncomplete, true)
        labeled["BorderLabel"] = nativeLabel
        labeled["LineVisible"] = false
        XCTAssertEqual(try labelGraphForCurrentFrame().0.xy?.marginalReferencesIncomplete, true)
        labeled["Show"] = false
        XCTAssertNil(try labelGraphForCurrentFrame().0.xy?.marginalReferencesIncomplete)
        labeled["Show"] = true
        let inactiveLabel = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: nativeLabel), options: .mutableContainers) as? NSMutableDictionary)
        inactiveLabel["Show"] = false
        labeled["BorderLabel"] = inactiveLabel
        labeled["LineVisible"] = true
        let withoutLabel = try labelGraphForCurrentFrame().0
        XCTAssertNil(withoutLabel.xy?.marginalReferencesIncomplete)
        XCTAssertEqual(MarginalPlot(importedGraph: withoutLabel)?.x.references, [7])

        let yFile = URL(fileURLWithPath: samples).appendingPathComponent("20261125-analysis-components/green-belt-normality/Portion_M-Residuals-Graphs.mpx")
        let yArchive = try Archive(data: Data(contentsOf: yFile), accessMode: .read)
        var yData = Data()
        _ = try yArchive.extract(XCTUnwrap(yArchive["/commands/3/graphs/5/graph.json"])) { yData.append($0) }
        let yRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: yData) as? [String: Any])
        let yRootGraph = try XCTUnwrap(yRoot["Graph"] as? [String: Any])
        let yGroups = try XCTUnwrap(yRootGraph["FigureList"] as? [[String: Any]])
        let yFigures = try XCTUnwrap(yGroups.first?["Figures"] as? [[String: Any]])
        let yPanels = try XCTUnwrap(yFigures.first?["Panels"] as? [[String: Any]])
        let yFrame = try XCTUnwrap(yPanels.first?["Frame"] as? [String: Any])
        let yReference = try XCTUnwrap((yFrame["YReference"] as? [[String: Any]])?.first)
        let yLabel = try XCTUnwrap(yReference["BorderLabel"] as? [String: Any])
        let labeledY = try line(axis: 2, value: 11.5)
        labeledY["BorderLabel"] = yLabel
        frame["XReference"] = []
        frame["YReference"] = [labeledY]
        let yGraph = try labelGraphForCurrentFrame().0
        XCTAssertNil(yGraph.xy?.marginalReferencesIncomplete)
        XCTAssertEqual(yGraph.xy?.yReferenceLabels?.first??.text, "2.228")
        XCTAssertEqual(yGraph.xy?.yReferenceLabels?.first??.color, "931313ff")
        labeled["BorderLabel"] = nativeLabel
        frame["XReference"] = [labeled] + Array(repeating: try line(axis: 1, value: 7), count: 2048)
        frame["YReference"] = []
        let tooMany = try labelGraphForCurrentFrame().0
        XCTAssertEqual(tooMany.xy?.marginalReferencesIncomplete, true)
        XCTAssertNil(tooMany.xy?.xReferenceValues)
        XCTAssertNil(tooMany.xy?.xReferenceLabels)
    }

    func testImportedMarginalMarkerRejectsAmbiguousColorWithoutLosingPoints() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let key = "commands/1/figures/4/figure.json"
        let text = try XCTUnwrap(String(data: XCTUnwrap(command.members[key]), encoding: .utf8))
        let attribute = "\"MarkerRGBA_VarEnteredType\":0,\"MarkerRGBA\":[\"0054a6ff\"]"
        let variable = "\"MarkerColor\":{\"ClassId\":133,\"ObjectType\":3,\"VarEntered\":0"
        XCTAssertTrue(text.contains(attribute))
        XCTAssertTrue(text.contains(variable))
        let samples = [
            text.replacingOccurrences(of: attribute, with: "\"MarkerRGBA_VarEnteredType\":1,\"MarkerRGBA\":[\"0054a6ff\"]"),
            text.replacingOccurrences(of: attribute, with: "\"MarkerRGBA_VarEnteredType\":0,\"MarkerRGBA\":[\"0054a680\"]"),
            text.replacingOccurrences(of: attribute, with: "\"MarkerRGBA_VarEnteredType\":0,\"MarkerRGBA\":[\"invalid!\"]"),
            text.replacingOccurrences(of: attribute, with: "\"MarkerRGBA_VarEnteredType\":0,\"MarkerRGBA\":[\"0054a6ff\",\"ff0000ff\"]"),
            text.replacingOccurrences(of: variable, with: "\"MarkerColor\":{\"ClassId\":133,\"ObjectType\":3,\"VarEntered\":1")
        ]
        for sample in samples {
            XCTAssertNotEqual(sample, text)
            var members = command.members
            members[key] = Data(sample.utf8)
            let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            let graph = try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
            XCTAssertNil(graph.xy?.markerRGBA)
            XCTAssertEqual(graph.xy?.series.first?.points.count, 24)
        }
    }

    func testImportedMarginalSymbolConstantsRejectAmbiguousData() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        let key = "commands/1/figures/4/figure.json"
        func graph(_ edit: (NSMutableDictionary) throws -> Void) throws -> MinitabProjectGraph {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(command.members[key]), options: .mutableContainers) as? NSMutableDictionary)
            let figure = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
            let layers = try XCTUnwrap(figure["DataRepList"] as? NSMutableArray)
            let layer = try XCTUnwrap(layers[0] as? NSMutableDictionary)
            let reps = try XCTUnwrap(layer["DataReps"] as? NSMutableArray)
            let rep = try XCTUnwrap(reps[0] as? NSMutableDictionary)
            let value = try XCTUnwrap(rep["Value"] as? NSMutableDictionary)
            let state = try XCTUnwrap(value["DataRepState"] as? NSMutableDictionary)
            let style = try XCTUnwrap(state["SymbolAttrib"] as? NSMutableDictionary)
            try edit(style)
            var members = command.members
            members[key] = try JSONSerialization.data(withJSONObject: root)
            let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            return try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
        }
        func numbers(_ style: NSMutableDictionary, key: String) throws -> NSMutableDictionary {
            let constant = try XCTUnwrap(style[key] as? NSMutableDictionary)
            let variable = try XCTUnwrap(constant["WorksheetVar"] as? NSMutableDictionary)
            let body = try XCTUnwrap(variable["WorksheetVarBody"] as? NSMutableDictionary)
            let data = try XCTUnwrap(body["VarData"] as? NSMutableDictionary)
            return try XCTUnwrap(data["VarDataBody"] as? NSMutableDictionary)
        }
        let custom = try graph { style in
            try numbers(style, key: "Marker")["NumericData"] = [12.0]
            try numbers(style, key: "MarkerSize")["NumericData"] = [2.0]
        }
        XCTAssertEqual(custom.xy?.markerType, 12)
        XCTAssertEqual(custom.xy?.markerSize, 2)
        XCTAssertEqual(MarginalPlot(importedGraph: custom)?.symbolStyle?.type, 12)
        XCTAssertEqual(MarginalPlot(importedGraph: custom)?.symbolStyle?.size, 2)
        XCTAssertEqual(custom.xy?.markerRGBA, "0054a6ff")
        for kind in 0..<4 {
            let invalid = try graph { style in
                switch kind {
                case 0: try numbers(style, key: "Marker")["NumericData"] = [6.0, 12.0]
                case 1: try numbers(style, key: "Marker")["NumericData"] = [31.0]
                case 2:
                    let marker = try XCTUnwrap(style["Marker"] as? NSMutableDictionary)
                    marker["VarEntered"] = 1
                default:
                    let marker = try XCTUnwrap(style["Marker"] as? NSMutableDictionary)
                    let variable = try XCTUnwrap(marker["WorksheetVar"] as? NSMutableDictionary)
                    let identity = try XCTUnwrap(variable["VarId"] as? NSMutableDictionary)
                    identity["Attached"] = true
                }
                try numbers(style, key: "MarkerSize")["NumericData"] = [0.0]
            }
            XCTAssertNil(invalid.xy?.markerType)
            XCTAssertNil(invalid.xy?.markerSize)
            XCTAssertEqual(invalid.xy?.markerRGBA, "0054a6ff")
            XCTAssertEqual(invalid.xy?.series.first?.points.count, 24)
        }
    }

    func testImportedMarginalTicksFollowOnlyValidatedFigureLinks() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let command = try XCTUnwrap(project.runs.first?.minitabGraphCommand)
        let source = try XCTUnwrap(project.workbook.sheets.first)
        func graph(_ values: [Double], axis: Int = 0, wrongLink: Bool = false, missingLink: Bool = false) throws -> MinitabProjectGraph {
            let key = "commands/1/figures/\(axis + 2)/figure.json"
            let data = try XCTUnwrap(command.members[key])
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data, options: .mutableContainers) as? NSMutableDictionary)
            let figure = try XCTUnwrap(root["Figure"] as? NSMutableDictionary)
            let scales = try XCTUnwrap(figure["ScaleStates"] as? NSMutableArray)
            let scale = try XCTUnwrap(scales[0] as? NSMutableDictionary)
            let attributes = try XCTUnwrap(scale["AttrByModel"] as? NSMutableArray)
            let attribute = try XCTUnwrap(attributes[0] as? NSMutableDictionary)
            let value = try XCTUnwrap(attribute["Value"] as? NSMutableDictionary)
            let tick = try XCTUnwrap(value["TickPos"] as? NSMutableDictionary)
            let variable = try XCTUnwrap(tick["WorksheetVar"] as? NSMutableDictionary)
            let body = try XCTUnwrap(variable["WorksheetVarBody"] as? NSMutableDictionary)
            let storage = try XCTUnwrap(body["VarData"] as? NSMutableDictionary)
            let numbers = try XCTUnwrap(storage["VarDataBody"] as? NSMutableDictionary)
            numbers["NumericData"] = values
            numbers["CellCt"] = values.count
            var members = command.members
            members[key] = try JSONSerialization.data(withJSONObject: root)
            if wrongLink || missingLink {
                let scatterKey = "commands/1/figures/4/figure.json"
                let scatter = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(members[scatterKey]), options: .mutableContainers) as? NSMutableDictionary)
                let figure = try XCTUnwrap(scatter["Figure"] as? NSMutableDictionary)
                let scales = try XCTUnwrap(figure["ScaleStates"] as? NSMutableArray)
                let scale = try XCTUnwrap(scales[axis] as? NSMutableDictionary)
                let attributes = try XCTUnwrap(scale["AttrByModel"] as? NSMutableArray)
                let attribute = try XCTUnwrap(attributes[0] as? NSMutableDictionary)
                let value = try XCTUnwrap(attribute["Value"] as? NSMutableDictionary)
                let tick = try XCTUnwrap(value["TickPos"] as? NSMutableDictionary)
                let variable = try XCTUnwrap(tick["WorksheetVar"] as? NSMutableDictionary)
                variable["WorksheetVarBody"] = missingLink ? NSNull() : "/commands/1/figures/\(3 - axis)/figure/Figure/ScaleStates/0/AttrByModel/0/Value/TickPos/WorksheetVar/WorksheetVarBody" as Any
                members[scatterKey] = try JSONSerialization.data(withJSONObject: scatter)
            }
            let altered = MinitabGraphCommand(prefix: command.prefix, metadata: command.metadata, members: members,
                previewVersion: command.previewVersion, tableGroupPath: command.tableGroupPath,
                blobs: command.blobs, packedTreeBytes: command.packedTreeBytes)
            let rebuilt = try XCTUnwrap(altered.rebuildPreview(source: source, treeBudget: .init()).graphs.first)
            var cached = project
            cached.runs[0].minitabGraphCommand = altered
            cached.runs[0].minitabGraphCommand?.previewVersion = 37
            cached.runs[0].minitabGraphs?[0].xy?.xTicks = nil
            cached.runs[0].minitabGraphs?[0].xy?.yTicks = nil
            let migrated = try SigmaProject.decode(cached.encode())
            XCTAssertEqual(migrated.runs.first?.minitabGraphs?.first?.xy?.xTicks, rebuilt.xy?.xTicks)
            XCTAssertEqual(migrated.runs.first?.minitabGraphs?.first?.xy?.yTicks, rebuilt.xy?.yTicks)
            return rebuilt
        }
        let ticks = [1.0, 4, 9, 15, 22, 25]
        let custom = try graph(ticks)
        XCTAssertEqual(custom.xy?.xTicks, ticks)
        XCTAssertEqual(MarginalPlot(importedGraph: custom)?.x.ticks, ticks)
        let invalid = try graph([1, 4, 4, 15, 22, 25])
        XCTAssertNil(invalid.xy?.xTicks)
        XCTAssertEqual(invalid.xy?.yTicks, [11, 11.5, 12, 12.5])
        XCTAssertEqual(MarginalPlot(importedGraph: invalid)?.y.ticks, [11, 11.5, 12, 12.5])
        let wrongLink = try graph(ticks, wrongLink: true)
        XCTAssertNil(wrongLink.xy?.xTicks)
        XCTAssertEqual(wrongLink.xy?.yTicks, [11, 11.5, 12, 12.5])
        XCTAssertNotNil(MarginalPlot(importedGraph: wrongLink))
        let invalidY = try graph([11, 11, 12], axis: 1)
        XCTAssertEqual(invalidY.xy?.xTicks, [0, 5, 10, 15, 20, 25])
        XCTAssertEqual(MarginalPlot(importedGraph: invalidY)?.x.ticks, [0, 5, 10, 15, 20, 25])
        XCTAssertNil(invalidY.xy?.yTicks)
        let wrongY = try graph([11, 11.5, 12, 12.5], axis: 1, wrongLink: true)
        XCTAssertEqual(wrongY.xy?.xTicks, [0, 5, 10, 15, 20, 25])
        XCTAssertNil(wrongY.xy?.yTicks)
        let missingX = try graph(ticks, missingLink: true)
        XCTAssertNil(missingX.xy?.xTicks)
        XCTAssertEqual(missingX.xy?.yTicks, [11, 11.5, 12, 12.5])
        let missingY = try graph([11, 11.5, 12, 12.5], axis: 1, missingLink: true)
        XCTAssertEqual(missingY.xy?.xTicks, [0, 5, 10, 15, 20, 25])
        XCTAssertNil(missingY.xy?.yTicks)
    }

    func testImportedMarginalPlotAfterSourceEditPreservesHistoricalResult() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let original = try XCTUnwrap(project.runs.first)
        let graph = try XCTUnwrap(original.minitabGraphs?.first)
        let sheetID = try XCTUnwrap(original.worksheetID)
        let sheetIndex = try XCTUnwrap(project.workbook.sheets.firstIndex { $0.id == sheetID })
        try project.workbook.sheets[sheetIndex].editCell(row: 0, columnID: "C1", text: "99")
        XCTAssertTrue(project.isOutdated(original))
        project.runs[0].minitabGraphCommand?.previewVersion = 27
        let decoded = try SigmaProject.decode(project.encode())
        let decodedRun = try XCTUnwrap(decoded.runs.first)
        XCTAssertTrue(decoded.isOutdated(decodedRun))
        XCTAssertEqual(decodedRun.minitabGraphs?.first, graph)
        XCTAssertTrue(try ResultOutputExport.prepare(decodedRun, source: .changed)
            .contains(.text("Данные изменились после этого расчёта")))
        for export in [{ try MinitabProjectWriting.validateExport(decoded) },
                       { _ = try MinitabProjectWriting.encode(decoded) }] {
            XCTAssertThrowsError(try export()) { error in
                XCTAssertTrue(error.localizedDescription.contains("формате Craft SigmaTab"))
            }
        }
        XCTAssertEqual(decoded.workbook.sheets[sheetIndex].columns.first?.values.first?.number, 99)
        XCTAssertEqual(decodedRun.minitabGraphs?.first, graph)
    }

    func testA5ThroughA10PreserveRecognizedContentOnMPXExport() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: root).appendingPathComponent("20261207-taguchi-windows-beta/Windows/02-Projects")
        let names = ["GolfBall-storage.MPX", "BasilGrowth-storage.MPX", "Taguchi-Static.MPX",
                     "Taguchi-Dynamic.MPX", "Export-Combined-installed.mpx", "Export-Individual-installed.mpx"]
        for (index, name) in names.enumerated() {
            let original = try WorkbookReading.openProject(directory.appendingPathComponent(name))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(original).write(to: url, options: .withoutOverwriting)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.workbook.sheets.map { $0.columns.map(\.values) },
                           original.workbook.sheets.map { $0.columns.map(\.values) }, name)
            XCTAssertEqual(reopened.workbook.sheets.map(\.name), original.workbook.sheets.map(\.name), name)
            XCTAssertEqual(reopened.runs.count, original.runs.count, name)
            for (before, after) in zip(original.runs, reopened.runs) {
                XCTAssertEqual(after.inputs, before.inputs, name)
                XCTAssertEqual(after.parameters, before.parameters, name)
                XCTAssertEqual(after.metrics, before.metrics, name)
                XCTAssertEqual(after.minitabTables, before.minitabTables, name)
                XCTAssertEqual(after.minitabGraphs, before.minitabGraphs, name)
                print("A\(index + 5) recognized tables=\(before.minitabTables?.count ?? 0), graphs=\(before.minitabGraphs?.count ?? 0)")
            }
        }
    }

    func testHistoricalMarkerDecodingToleratesUnrelatedMetadata() throws {
        let bytes = Data(#"{"ExtraInformation":{"CraftSigmaTab.Historical.v1":"true","unrelated":{"nested":1}}}"#.utf8)
        let command = try JSONDecoder().decode(MinitabProjectOutput.Command.self, from: bytes)
        XCTAssertEqual(command.ExtraInformation?.historical, "true")
        let unrelated = Data(#"{"ExtraInformation":{"unrelated":[1,2]}}"#.utf8)
        let plain = try JSONDecoder().decode(MinitabProjectOutput.Command.self, from: unrelated)
        XCTAssertNil(plain.ExtraInformation?.historical)
    }

    func testA5ThroughA10KeepHistoricalResultsAfterSourceEdit() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: root).appendingPathComponent("20261207-taguchi-windows-beta/Windows/02-Projects")
        let names = ["GolfBall-storage.MPX", "BasilGrowth-storage.MPX", "Taguchi-Static.MPX",
                     "Taguchi-Dynamic.MPX", "Export-Combined-installed.mpx", "Export-Individual-installed.mpx"]
        for name in names {
            var project = try WorkbookReading.openProject(directory.appendingPathComponent(name))
            let run = try XCTUnwrap(project.runs.first, name)
            let sheetID = try XCTUnwrap(run.worksheetID, name)
            let sheetIndex = try XCTUnwrap(project.workbook.sheets.firstIndex { $0.id == sheetID }, name)
            let column = try XCTUnwrap(project.workbook.sheets[sheetIndex].columns.first(where: { $0.values.first?.number != nil }), name)
            try project.workbook.sheets[sheetIndex].editCell(row: 0, columnID: column.id, text: "999999")
            XCTAssertTrue(project.isOutdated(run), name)
            let native = try SigmaProject.decode(project.encode())
            XCTAssertTrue(native.isOutdated(try XCTUnwrap(native.runs.first)), name)
            XCTAssertEqual(native.runs.first?.minitabTables, run.minitabTables, name)
            let data = try MinitabProjectWriting.encode(native)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try data.write(to: url, options: .withoutOverwriting)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.first?.minitabTables, run.minitabTables, name)
            let restored = try XCTUnwrap(reopened.runs.first)
            XCTAssertTrue(reopened.isOutdated(restored), name)
            XCTAssertEqual(restored.title, run.title, name)
            let secondURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: secondURL) }
            try MinitabProjectWriting.encode(reopened).write(to: secondURL, options: .withoutOverwriting)
            let twice = try WorkbookReading.openProject(secondURL)
            XCTAssertTrue(twice.isOutdated(try XCTUnwrap(twice.runs.first)), name)
            XCTAssertEqual(twice.runs.first?.title, run.title, name)
            XCTAssertEqual(twice.runs.first?.minitabTables, run.minitabTables, name)
        }
    }

    func testImportedAutomaticScientificFormatSurvivesWorksheetExport() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_AUTO_NATIVE"] else {
            throw XCTSkip("SIGMATAB_AUTO_NATIVE is not set")
        }
        let sheet = try XCTUnwrap(WorkbookReading.read(URL(fileURLWithPath: path)).sheets.first)
        XCTAssertEqual(sheet.columns.count, 5)
        let formats = [(0, 1, 2, 0), (0, 4, 2, 0), (0, 7, 1, 0), (1, 5, 1, 2), (2, 0, 2, 0)]
        func verify(_ sheet: Worksheet) throws {
            XCTAssertEqual(sheet.columns.count, formats.count)
            guard sheet.columns.count == formats.count else { return }
            for (index, expected) in formats.enumerated() {
                let variable = try MinitabWorksheetWriting.variable(sheet.columns[index], number: index + 1, type: 3)
                let body = try XCTUnwrap(variable["WorksheetVarBody"] as? [String: Any])
                let value = try XCTUnwrap((body["Format"] as? [String: Any])?["Value"] as? [String: Any])
                XCTAssertEqual(value["AutoFormat"] as? Bool, true, "C\(index + 1)")
                XCTAssertEqual(value["Numeric"] as? Int, expected.0, "C\(index + 1)")
                XCTAssertEqual(value["NumDecPlaces"] as? Int, expected.1, "C\(index + 1)")
                XCTAssertEqual(value["PlacesToLeft"] as? Int, expected.2, "C\(index + 1)")
                XCTAssertEqual(value["Subtype"] as? Int, expected.3, "C\(index + 1)")
            }
        }
        try verify(sheet)
        let project = SigmaProject(workbook: Workbook(name: "Automatic", sheets: [sheet]), runs: [])
        try verify(XCTUnwrap(SigmaProject.decode(project.encode()).workbook.sheets.first))
        let data = try MinitabWorksheetWriting.encode(sheet)
        let restored = try XCTUnwrap(WorkbookReading.readMinitab(data, isProject: false).sheets.first)
        XCTAssertEqual(restored.columns.map(\.values), sheet.columns.map(\.values))
        try verify(restored)
        var invalid = sheet.columns[3]
        invalid.importedAutoNumericFormat?.subtype = 4
        XCTAssertThrowsError(try MinitabWorksheetWriting.variable(invalid, number: 4, type: 3))
        if let output = ProcessInfo.processInfo.environment["SIGMATAB_AUTO_OUTPUT"] {
            try data.write(to: URL(fileURLWithPath: output), options: .withoutOverwriting)
        }
    }

    func testImportedAutomaticNumericFormatSurvivesUnchangedProject() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let column = try XCTUnwrap(sheet.columns.first)
        XCTAssertNil(column.fixedDecimalPlaces)
        XCTAssertEqual(column.values.first?.number, 12.1)
        func format(_ column: Column) throws -> [String: Any] {
            let variable = try MinitabWorksheetWriting.variable(column, number: 1, type: 3)
            let body = try XCTUnwrap(variable["WorksheetVarBody"] as? [String: Any])
            return try XCTUnwrap((body["Format"] as? [String: Any])?["Value"] as? [String: Any])
        }
        for workbook in [project.workbook, try SigmaProject.decode(project.encode()).workbook] {
            let saved = try format(XCTUnwrap(workbook.sheets.first?.columns.first))
            XCTAssertEqual(saved["AutoFormat"] as? Bool, true)
            XCTAssertEqual(saved["NumDecPlaces"] as? Int, 1)
            XCTAssertEqual(saved["PlacesToLeft"] as? Int, 2)
        }
        for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false),
                                  (try MinitabProjectWriting.encode(project), true)] {
            let restored = try XCTUnwrap(WorkbookReading.readMinitab(data, isProject: isProject).sheets.first?.columns.first)
            XCTAssertEqual(restored.values, column.values)
            XCTAssertEqual(try format(restored)["NumDecPlaces"] as? Int, 1)
            XCTAssertEqual(try format(restored)["PlacesToLeft"] as? Int, 2)
        }
        var padded = column
        padded.values.append(.missing)
        XCTAssertNotNil(padded.importedAutoNumericFormat)
        padded.values.removeLast()
        XCTAssertEqual(padded.importedAutoNumericFormat, column.importedAutoNumericFormat)
        var edited = column
        edited.values[0] = .number(12.345)
        XCTAssertNotEqual(edited.autoNumericValuesDigest(), edited.importedAutoNumericFormat?.valuesDigest)
        let fresh = Column(id: edited.id, name: edited.name, kind: .numeric, values: edited.values)
        XCTAssertEqual(try format(edited)["NumDecPlaces"] as? Int, try format(fresh)["NumDecPlaces"] as? Int)
        var changedKind = column
        changedKind.kind = .text
        XCTAssertNil(changedKind.importedAutoNumericFormat)
        var explicit = column
        explicit.fixedDecimalPlaces = 3
        let saved = try format(explicit)
        XCTAssertEqual(saved["AutoFormat"] as? Bool, false)
        XCTAssertEqual(saved["NumDecPlaces"] as? Int, 3)
        var currency = column
        currency.currencyFormat = .init(locale: Locale(identifier: "en_US"))
        XCTAssertEqual(try format(currency)["Subtype"] as? Int, 3)
        var notationOnly = column
        notationOnly.numericNotation = .exponential
        let freshNotation = Column(id: column.id, name: column.name, kind: .numeric, values: column.values)
        XCTAssertEqual(try format(notationOnly)["NumDecPlaces"] as? Int, try format(freshNotation)["NumDecPlaces"] as? Int)
        var invalid = column
        invalid.importedAutoNumericFormat = .init(numeric: 0, decimalPlaces: 99, placesToLeft: 2,
                                                   showFullPrecision: false, valuesDigest: column.autoNumericValuesDigest())
        XCTAssertThrowsError(try format(invalid))
        if let destination = ProcessInfo.processInfo.environment["SIGMATAB_D59_OUTPUT"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination))
            try MinitabProjectWriting.encode(project).write(to: URL(fileURLWithPath: destination), options: .withoutOverwriting)
        }
    }

    func testReexportPreviouslyOpenedMPXWorksheetControl() throws {
        guard let reference = ProcessInfo.processInfo.environment["SIGMATAB_MPX_ORDER_REFERENCE"] else {
            throw XCTSkip("SIGMATAB_MPX_ORDER_REFERENCE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: reference))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        XCTAssertEqual(sheet.name, "Selection")
        XCTAssertEqual(sheet.columns.first?.name, "Y")
        XCTAssertEqual(sheet.columns.first?.numbers, (1...6).map { Optional(Double($0)) })
        let bytes = try MinitabProjectWriting.encode(project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: file) } }
        try bytes.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.first?.values, sheet.columns.first?.values)
        XCTAssertEqual(reopened.workbook.sheets.first?.minitabIdentity?.id, sheet.minitabIdentity?.id)
        if let output = ProcessInfo.processInfo.environment["SIGMATAB_MPX_ORDER_CONTROL_OUTPUT"] {
            try bytes.write(to: URL(fileURLWithPath: output), options: .atomic)
        }
    }

    func testKnownTableSnapshotKeepsMinitabFieldOrderAndPayload() throws {
        let key = MinitabProjectOutput.ExtraKey.gageRunChart.rawValue
        let payload = #"{"result":{"center":9.75}}"#
        func group(_ extra: [String: Any]) throws -> Data {
            let group: [String: Any] = ["ErrorPosition": -1, "Id": "sample", "ExtraInformation": extra,
                                        "Outputs": [["Data": ["ClassId": 406], "GraphDoc": ""]]]
            return try JSONSerialization.data(withJSONObject: group, options: [.sortedKeys])
        }
        XCTAssertNil(try MinitabWorksheetWriting.orderedRecognizedTableGroup(group(["Future.v2": payload])))
        XCTAssertNil(try MinitabWorksheetWriting.orderedRecognizedTableGroup(group([key: ["value": 1]])))
        let source = try group([key: payload])
        let ordered = try XCTUnwrap(MinitabWorksheetWriting.orderedRecognizedTableGroup(source))
        XCTAssertTrue(ordered.starts(with: Data(#"{"Id":"sample","ErrorPosition":-1,"ExtraInformation":"#.utf8)))
        let decoded = try JSONSerialization.jsonObject(with: ordered)
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: decoded, options: [.sortedKeys]), source)
    }

    func testOpaqueResultGroupsAreNotRewritten() throws {
        func bytes(_ data: [String: Any], graph: String = "") throws -> Data {
            let output: [String: Any] = ["Data": data, "GraphDoc": graph, "Outputs": [], "Visible": true,
                                         "Tag": "", "EditingAttributes": [:], "Class_Version": [4]]
            let group: [String: Any] = ["ErrorPosition": -1, "Outputs": [output]]
            return try JSONSerialization.data(withJSONObject: group, options: [.sortedKeys])
        }
        let recognized: [String: Any] = ["ClassId": 407, "Value": 3, "MissingNumeric": false, "Missing": false, "Format": [:]]
        let source = try bytes(recognized)
        let ordered = try XCTUnwrap(MinitabWorksheetWriting.orderedRecognizedTableGroup(source))
        let lhs = try JSONSerialization.jsonObject(with: source)
        let rhs = try JSONSerialization.jsonObject(with: ordered)
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: lhs, options: [.sortedKeys]),
                       try JSONSerialization.data(withJSONObject: rhs, options: [.sortedKeys]))
        XCTAssertNil(try MinitabWorksheetWriting.orderedRecognizedTableGroup(bytes(recognized.merging(["FutureField": 1]) { _, new in new })))
        XCTAssertNil(try MinitabWorksheetWriting.orderedRecognizedTableGroup(bytes(["ClassId": 9999])))
        XCTAssertNil(try MinitabWorksheetWriting.orderedRecognizedTableGroup(bytes(recognized, graph: "/figures/1")))
        XCTAssertNil(try MinitabWorksheetWriting.orderedRecognizedTableGroup(Data(#"{"ErrorPosition":-1,"Outputs":[NaN]}"#.utf8)))
    }

    func testTaguchiProjectResultFieldsFollowMinitabOrder() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_A7_EXPORT_REFERENCE"] else {
            throw XCTSkip("SIGMATAB_A7_EXPORT_REFERENCE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let bytes = try MinitabProjectWriting.encode(project)
        let archive = try Archive(data: bytes, accessMode: .read)
        let entry = try XCTUnwrap(archive.first { $0.path.hasSuffix("/group.json") })
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.hasPrefix(#"{"Id":"#))
        XCTAssertTrue(text.contains(#""ClassId":411,"NewGroup":"#))
        XCTAssertTrue(text.contains(#""ClassId":407,"Value":"#))
        XCTAssertTrue(text.contains(#""ClassId":408,"Missing":"#))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try bytes.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.sheets.map { $0.columns.map(\.values) }, project.workbook.sheets.map { $0.columns.map(\.values) })
        XCTAssertEqual(reopened.runs.count, project.runs.count)
        XCTAssertEqual(reopened.runs.map(\.minitabTables), project.runs.map(\.minitabTables))
        if let output = ProcessInfo.processInfo.environment["SIGMATAB_A7_FULL_OUTPUT"] {
            try bytes.write(to: URL(fileURLWithPath: output), options: .atomic)
        }
    }

    func testStandaloneWorksheetLinkFollowsWOPENFieldOrder() throws {
        let sheet = try DelimitedWorkbook.read(Data("Y\n1\n2\n3\n4\n5\n6\n".utf8), name: "Selection").sheets[0]
        let archive = try Archive(data: MinitabWorksheetWriting.encode(sheet), accessMode: .read)
        var metadata = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/sheet_metadata_20.json"])) { metadata.append($0) }
        let text = try XCTUnwrap(String(data: metadata, encoding: .utf8))
        // Minitab 22.6 reads the cells but reports "Comments" when this link is sorted alphabetically.
        var rest = text[...]
        for key in ["Version", "Worksheet", "Name", "Uri", "Comments", "Creator", "Date", "ExtraInformation"] {
            let range = try XCTUnwrap(rest.range(of: "\"\(key)\":"), key)
            rest = rest[range.upperBound...]
        }
    }

    func testWorksheetModelAndFactorialDesignKeepNativeFieldOrderAndUnknownKeys() throws {
        let model: [String: Any] = ["ClassId": 1314, "Beta": [1.5], "Class_Version": [1, 6], "Other": 7]
        let node: [String: Any] = ["ClassId": 1318, "AbbrTerms": "X", "ModelObject": model, "Class_Version": [1]]
        let design: [String: Any] = ["ClassId": 0, "DisplayUnit": 1, "Alias": 0, "DisplayOrder": 0]
        let analysis: [String: Any] = ["ClassId": 0, "AliasDisplay": 0, "ResultsDisplay": 0, "AdjCovariates": ""]
        let doe: [String: Any] = ["ClassId": 0, "HasDesign": true, "HasAnalysis": true,
                                  "Design": design, "Analysis": analysis, "HasCustomTerms": false]
        let body: [String: Any] = ["FormulaManager": ["SetNodes": [node]], "HasDOE": true, "DOE": doe]
        let document = ["Data": body]
        let path = "/sheets/0/sheet.json"
        let bytes = try MinitabWorksheetWriting.archive([(path, document)])
        let archive = try Archive(data: bytes, accessMode: .read)
        var data = Data()
        _ = try archive.extract(try XCTUnwrap(archive[path])) { data.append($0) }
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains(#""SetNodes":[{"ClassId":1318,"AbbrTerms":"#))
        XCTAssertTrue(text.contains(#""ModelObject":{"ClassId":1314,"Beta":[1.5],"Other":7,"Class_Version":[1,6]}"#))
        XCTAssertTrue(text.contains(#""HasDOE":true,"DOE":{"ClassId":0,"HasDesign":true,"HasAnalysis":true,"Design":"#))
        XCTAssertTrue(text.contains(#""Analysis":{"ClassId":0,"AliasDisplay":0,"ResultsDisplay":0,"#))
        let actual = try JSONSerialization.jsonObject(with: data)
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]),
                       try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]))
    }

    func testNewTaguchiWorksheetExportsWithOrderedDOE() throws {
        var workbook = Workbook(name: "DOE", sheets: [])
        let sheetID = try workbook.addSheet(name: "Input")
        let result = try SessionCommands.execute("OADESIGN 4 2 2;\nDESIGN.", workbook: workbook, sheetID: sheetID)
        XCTAssertNil(result.issue)
        let sheet = result.worksheet
        let bytes = try MinitabWorksheetWriting.encode(sheet)
        let archive = try Archive(data: bytes, accessMode: .read)
        var data = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/sheets/0/sheet.json"])) { data.append($0) }
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains(#""HasDOE":true,"DOE":{"ClassId":"#))
        XCTAssertTrue(text.contains(#""OADesign":{"ClassId":0,"DisplayCoded":"#))
        let decoded = try WorkbookReading.readMinitab(bytes, isProject: false)
        XCTAssertEqual(decoded.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
        XCTAssertEqual(decoded.sheets.first?.taguchiPlan, sheet.taguchiPlan)
    }

    func testTaguchiDOEFieldsFollowMinitabOrderWithoutChangingValues() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_A7_EXPORT_REFERENCE"] else {
            throw XCTSkip("SIGMATAB_A7_EXPORT_REFERENCE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let document = try MinitabWorksheetWriting.document(sheet, identifier: try XCTUnwrap(sheet.minitabIdentity?.id),
                                                             columnIDs: sheet.minitabIdentity?.columns ?? [:])
        let expected = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
        for (name, bytes) in [("MWX", try MinitabWorksheetWriting.encode(sheet)),
                              ("MPX", try MinitabProjectWriting.encode(project))] {
            let archive = try Archive(data: bytes, accessMode: .read)
            var data = Data()
            _ = try archive.extract(try XCTUnwrap(archive["/sheets/0/sheet.json"])) { data.append($0) }
            let text = try XCTUnwrap(String(data: data, encoding: .utf8))
            XCTAssertTrue(text.contains(#""HasDOE":true,"DOE":{"ClassId":"#), name)
            XCTAssertTrue(text.contains(#""OADesign":{"ClassId":0,"DisplayCoded":"#), name)
            XCTAssertTrue(text.contains(#""OAAnalysis":{"ClassId":0,"HasAnalysis":"#), name)
            let decoded = try JSONSerialization.jsonObject(with: data)
            var expectedDocument = try XCTUnwrap(JSONSerialization.jsonObject(with: expected) as? [String: Any])
            var actualDocument = try XCTUnwrap(decoded as? [String: Any])
            // Timestamps are generated when each export is made.
            for key in ["CreatedDate", "SavedDate"] { expectedDocument.removeValue(forKey: key); actualDocument.removeValue(forKey: key) }
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: actualDocument, options: [.sortedKeys]),
                           try JSONSerialization.data(withJSONObject: expectedDocument, options: [.sortedKeys]), name)
        }
        if let output = ProcessInfo.processInfo.environment["SIGMATAB_A7_NO_RESULT_OUTPUT"] {
            var withoutResults = project
            withoutResults.runs = []
            try MinitabProjectWriting.encode(withoutResults).write(to: URL(fileURLWithPath: output), options: .atomic)
        }
    }

    func testMPXWorksheetFieldsFollowObservedMinitabOrder() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Label\n1,one\n2,два\n".utf8), name: "Order")
        let encoded = try MinitabProjectWriting.encode(SigmaProject(workbook: book))
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_MPX_ORDER_SAMPLE"] {
            try encoded.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let archive = try Archive(data: encoded, accessMode: .read)
        func text(_ name: String) throws -> String {
            let entry = try XCTUnwrap(archive[name])
            var bytes = Data()
            _ = try archive.extract(entry) { bytes.append($0) }
            return try XCTUnwrap(String(data: bytes, encoding: .utf8))
        }
        let metadata = try text("/project_metadata_20.json")
        let sheet = try text("/sheets/0/sheet.json")
        XCTAssertTrue(metadata.hasPrefix("{\"Version\":"), metadata.prefix(80).description)
        XCTAssertTrue(metadata.contains("\"Worksheets\":{\"Items\":"))
        XCTAssertTrue(metadata.contains("\"Commands\":{\"Items\":"))
        XCTAssertTrue(sheet.hasPrefix("{\"Data\":{\"ClassId\":"), sheet.prefix(80).description)
        XCTAssertNotNil(sheet.range(of: #""VarId":\{[^{}]*\},"WorksheetVarBody":"#, options: .regularExpression))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: file) } }
        try encoded.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), book.sheets[0].columns.map(\.values))

        var document = try MinitabWorksheetWriting.document(book.sheets[0])
        document["Extra/Quote"] = ["text": "строка \"x\"\n/", "flag": false, "empty": NSNull()]
        let original = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes])
        let ordered = try Archive(data: MinitabWorksheetWriting.archive([("/sheets/0/sheet.json", document)]), accessMode: .read)
        var stored = Data()
        _ = try ordered.extract(try XCTUnwrap(ordered["/sheets/0/sheet.json"])) { stored.append($0) }
        let restored = try JSONSerialization.jsonObject(with: stored)
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: restored, options: [.sortedKeys, .withoutEscapingSlashes]), original)
    }

    func testProjectRetainsLastDialogAndSeparateWorksheetSettings() throws {
        let book = try DelimitedWorkbook.read(Data("Measure\n2\n4\n".utf8), name: "Source")
        let id = book.sheets[0].id
        let data = try SigmaProject(workbook: book).encode()
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let last: [String: Any] = ["identifier": "display-statistics", "worksheetID": id]
        let settings = ["display-statistics/\(id)": Data("[\"C1\",\"MEAN\"]".utf8).base64EncodedString()]
        root["lastDialog"] = last
        root["dialogSettings"] = settings
        let reopened = try SigmaProject.decode(JSONSerialization.data(withJSONObject: root))
        let resaved = try XCTUnwrap(JSONSerialization.jsonObject(with: reopened.encode()) as? [String: Any])
        XCTAssertEqual(resaved["lastDialog"] as? NSDictionary, last as NSDictionary)
        XCTAssertEqual(resaved["dialogSettings"] as? [String: String], settings)
    }

    func testFittedHistogramOverlaysGroupDensitiesAndReopensMPX() throws {
        let sheet = Worksheet(id: 1, name: "Samples", rowCount: 6, columns: [
            Column(id: "C1", name: "Value", kind: .numeric, values: [2, 1, 4, 2, 6, 3].map(Cell.number)),
            Column(id: "C2", name: "Group", kind: .text, values: ["B", "A", "B", "A", "B", "A"].map(Cell.text))
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let command = """
            HIST C1;
              CUTPOINT 0 2 4 7;
              DENSITY;
              BAR C2;
              DISTRIBUTION C2;
              NORMAL.
            """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        XCTAssertEqual(table.rows.map { $0[4].number }, [1, 2, 0, 0, 1, 2])
        XCTAssertEqual(table.rows.map { $0[5].number }, [2, 2, 2, 4, 4, 4])
        let fit = try XCTUnwrap(FittedHistogram(table: table))
        XCTAssertEqual(fit.groups.map(\.label), ["A", "B"])
        XCTAssertEqual(fit.groups.map(\.count), [3, 3])
        XCTAssertEqual(try XCTUnwrap(fit.groups[0].deviation), 1, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(fit.groups[1].deviation), 2, accuracy: 1e-12)
        for group in fit.groups {
            let area = group.bins.reduce(0.0) { $0 + group.density(in: $1) * ($1.upper - $1.lower) }
            XCTAssertEqual(area, 1, accuracy: 1e-12)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports)).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables, result.reports.first?.minitabTables)
    }

    func testAutomaticHistogramUsesMeasurementPrecisionAndSampleSize() throws {
        // Observed with the automatic midpoint routine in Minitab 22.6.
        let nearEdge = [0.163, 0.173.nextUp, 0.166, 0.168, 0.173.nextUp, 0.166,
                        0.170, 0.173.nextUp, 0.172, 0.169, 0.165, 0.164]
        let beyondEdge = nearEdge.map { $0 > 0.173 ? 0.1730000000000001 : $0 }
        let cases: [([Double], [Double], [Int])] = [
            ([-2, -1, 2], [-2.5, -1.5, -0.5, 0.5, 1.5, 2.5], [1, 1, 0, 0, 1]),
            ([0.12, 0.13, 0.15], [0.115, 0.125, 0.135, 0.145, 0.155], [1, 1, 0, 1]),
            ([100, 300, 450], [50, 150, 250, 350, 450, 550], [1, 0, 1, 0, 1]),
            ([2.5, 2.5, 2.5, 2.5], [2.45, 2.55], [4]),
            ([0], [-0.5, 0.5], [1]),
            (nearEdge, [0.163, 0.165, 0.167, 0.169, 0.171, 0.173], [2, 3, 1, 2, 4]),
            (beyondEdge, [0.163, 0.165, 0.167, 0.169, 0.171, 0.173, 0.175], [2, 3, 1, 2, 1, 3]),
            (Array(repeating: [0.0, 0.5, 0.9], count: 4).flatMap { $0 },
             [-0.05, 0.05, 0.15, 0.25, 0.35, 0.45, 0.55, 0.65, 0.75, 0.85, 0.95],
             [4, 0, 0, 0, 0, 4, 0, 0, 0, 4]),
            (Array(repeating: [0.0, 0.5, 1.0], count: 4).flatMap { $0 },
             [-0.1, 0.1, 0.3, 0.5, 0.7, 0.9, 1.1], [4, 0, 0, 4, 0, 4])
        ]
        for (values, cutpoints, frequencies) in cases {
            let column = Column(id: "C1", name: "Samples", kind: .numeric, values: values.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Test", rowCount: values.count, columns: [column])
            let workbook = Workbook(name: "Histogram", sheets: [sheet])
            let result = try SessionCommands.execute("HIST C1.", workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let bins = try XCTUnwrap(result.reports.first?.histogram)
            let first = try XCTUnwrap(bins.first)
            XCTAssertEqual([first.lower] + bins.map(\.upper), cutpoints, "Sample: \(values)")
            XCTAssertEqual(bins.map(\.count), frequencies, "Sample: \(values)")
        }
    }

    func testSessionHistogramReproducesSavedSalesGroupsAndExportsThem() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let original = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX"))
        let sheet = try XCTUnwrap(original.workbook.sheets.first { $0.name == "Quotas" })
        let result = try SessionCommands.execute("""
            HIST 'Sales';
              IGRAPH;
              NODTITLE;
              BAR;
              SEPARATE 'Associate';
              CUTPOINT 5200:14800/800;
              YFREQUENCY.
            """, workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, original.workbook)
        XCTAssertEqual(result.history.count, 1)
        let matching = original.runs.filter {
            $0.minitabGraphCommand?.members.keys.contains { $0.hasPrefix("commands/30/") } == true
        }
        let graphs = matching.flatMap { $0.minitabGraphs ?? [] }
        let sales = graphs.flatMap { $0.histograms ?? [] }.filter { $0.xAxis == "Sales" }
        let saved = sales.compactMap { $0.panels.first?.bins }
        XCTAssertEqual(saved.count, 4)
        XCTAssertEqual(result.reports.map(\.histogram), saved)
        XCTAssertEqual(result.reports.flatMap(\.histogram).reduce(0) { $0 + $1.count }, 96)
        let automatic = try SessionCommands.execute("""
            HIST 'Sales';
              SEPARATE 'Associate';
              YFREQUENCY.
            """, workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNil(automatic.issue)
        XCTAssertEqual(automatic.reports.map(\.histogram), saved)

        let values = try XCTUnwrap(sheet.columns.first { $0.name == "Sales" })
        let associate = try XCTUnwrap(sheet.columns.first { $0.name == "Associate" })
        let formReports = try HistogramAnalysis.reports(in: sheet, columns: [values], groups: [associate],
                                                       binning: .boundaries([5_200] + saved[0].map(\.upper)),
                                                       includeSummary: true)
        XCTAssertEqual(formReports.map(\.histogram), saved)
        XCTAssertEqual(formReports.map { $0.minitabSourceColumns }, result.reports.map { $0.minitabSourceColumns })


        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.map(\.worksheetID), Array(repeating: sheet.id, count: 4))
        XCTAssertEqual(reopened.runs.map(\.histogram), saved)
    }

    func testManualCutpointsDistinguishWholeUnitsAtLargeOffsets() throws {
        for center in [1e13, -1e13] {
            let edges = [center - 2e6, center, center + 2e6]
            let values = [edges[0], center - 1, center, center + 1, edges[2]]
            let sheet = Worksheet(id: 1, name: "W", rowCount: 5, columns: [
                Column(id: "C1", name: "X", kind: .numeric, values: values.map(Cell.number)),
                Column(id: "C2", name: "Cuts", kind: .numeric, values: edges.map(Cell.number) + [.missing, .missing]),
                Column(id: "C3", name: "Group", kind: .text, values: ["A", "B", "A", "B", "B"].map(Cell.text))
            ])
            let book = Workbook(name: "W", sheets: [sheet])
            let cuts = edges.map { String($0) }.joined(separator: " ")
            let cmd = "HIST C1;\nCUTPOINT \(cuts).\nHIST C1;\nCUTPOINT C2;\nSEPARATE C3."
            let output = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue, cmd)
            let saved = SigmaProject(workbook: book, runs: output.reports)
            let restored = try SigmaProject.decode(saved.encode())
            XCTAssertEqual(restored.runs.map(\.histogram), saved.runs.map(\.histogram))
            XCTAssertEqual(restored.runs.map { $0.histogram.map(\.count) }, [[2, 3], [1, 1], [1, 2]])
            let single = SigmaProject(workbook: book, runs: [try XCTUnwrap(restored.runs.first)])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try checkedLegacyGraphFixture(single).write(to: file)
            let legacy = try WorkbookReading.openProject(file)
            let histogram = try XCTUnwrap(legacy.runs.first?.minitabGraphs?.first?.histograms?.first)
            XCTAssertEqual(histogram.panels.first?.bins, single.runs[0].histogram)
            let fit = try HistogramAnalysis.reports(in: sheet, columns: [sheet.columns[0]], groups: [sheet.columns[2]],
                                                    binning: .column(sheet.columns[1]), normalFit: .init())
            let table = try XCTUnwrap(fit.first?.minitabTables?.first)
            XCTAssertEqual(table.rows.map { $0[4].number }, [1, 1, 1, 2])
            for outside in [edges[0] - 1, edges[2] + 1] {
                var changed = sheet
                changed.columns[0].values[1] = .number(outside)
                let rejected = try SessionCommands.execute("HIST C1;\nCUTPOINT C2.",
                    workbook: Workbook(name: "W", sheets: [changed]), sheetID: 1)
                XCTAssertNotNil(rejected.issue)
                XCTAssertTrue(rejected.reports.isEmpty)
            }
        }
    }

    func testDecimalCutpointRangeDoesNotLoseLastStepAtLargeOffset() throws {
        for base in [1e13, -1e13] {
            let ticks = [base, base + 0.1, base + 0.2]
            let column = Column(id: "C1", name: "X", kind: .numeric, values: ticks.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "W", rowCount: 3, columns: [column])
            let cmd = "HIST C1;\nCUTPOINT \(base):\(base + 0.2)/0.1."
            let output = try SessionCommands.execute(cmd, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, cmd)
            XCTAssertEqual(output.reports.first?.histogram.map(\.upper), Array(ticks.dropFirst()), cmd)
            XCTAssertEqual(output.reports.first?.histogram.map(\.count), [1, 2], cmd)
        }
    }

    func testManualCutpointsTreatOnlyAdjacentRoundingAsATie() throws {
        let cut = 0.3
        let values = [cut.nextDown.nextDown, cut.nextDown, cut, cut.nextUp]
        let column = Column(id: "C1", name: "X", kind: .numeric, values: values.map(Cell.number))
        let sheet = Worksheet(id: 1, name: "W", rowCount: values.count, columns: [column])
        let reports = try HistogramAnalysis.reports(in: sheet, columns: [column], binning: .boundaries([0, cut, 0.6]))
        XCTAssertEqual(reports.first?.histogram.map(\.count), [1, 3])
    }

    func testDecimalCutpointRangeUsesTheStepScaleAcrossZero() throws {
        for exponent in [-300, -150, -130, 128, 150, 280] {
            let ticks = try (-3...3).map { try XCTUnwrap(Double("\($0)e\(exponent)")) }
            let column = Column(id: "C1", name: "X", kind: .numeric, values: ticks.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "W", rowCount: 7, columns: [column])
            let cmd = "HIST C1;\nCUTPOINT -3e\(exponent):3e\(exponent)/1e\(exponent)."
            let output = try SessionCommands.execute(cmd, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, cmd)
            let bins = try XCTUnwrap(output.reports.first?.histogram)
            XCTAssertEqual(bins.map(\.lower), Array(ticks.dropLast()), cmd)
            XCTAssertEqual(bins.map(\.count), [1, 1, 1, 1, 1, 2], cmd)
        }
    }

    func testDecimalCutpointRangeCrossingZeroMatchesWrittenList() throws {
        let data = "X\n-0.3\n-0.2\n-0.1\n0\n0.1\n0.2\n0.3"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "W")
        for cuts in ["-0.3 -0.2 -0.1 0 0.1 0.2 0.3", "-0.3:0.3/0.1"] {
            let output = try SessionCommands.execute("HIST C1;\nCUTPOINT \(cuts).", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            let bins = try XCTUnwrap(output.reports.first?.histogram)
            XCTAssertEqual(bins.map(\.lower), [-0.3, -0.2, -0.1, 0, 0.1, 0.2], cuts)
            XCTAssertEqual(bins.map(\.count), [1, 1, 1, 1, 1, 2], cuts)
        }
    }

    func testSeparateHistogramsKeepTheUnsplitBoundaryRule() throws {
        let unit = 0x1p-995
        let sample = [0.0, 1, 3, 5, 4, 4, 2, 1, 5, 3, 0, 4, 1, 2, 0].map { $0 * unit }
            + [(2 * unit).nextDown]
        let groups = sample.indices.map { Cell.text($0.isMultiple(of: 2) ? "A" : "B") }
        let sheet = Worksheet(id: 1, name: "W", rowCount: sample.count, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: sample.map(Cell.number)),
            Column(id: "C2", name: "Group", kind: .text, values: groups)
        ])
        let result = try SessionCommands.execute("""
            HIST C1.
            HIST C1;
              SEPARATE C2.
            """, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let saved = try SigmaProject.decode(project.encode())
        XCTAssertEqual(saved.runs.map { $0.histogram.map(\.count) }, [
            [3, 4, 2, 2, 5], [3, 1, 1, 1, 2], [0, 3, 1, 1, 3]
        ])
    }

    func testSessionHistogramCountsBoundaryValuesAndMissingGroups() throws {
        let sheet = Worksheet(id: 1, name: "Test", rowCount: 3, columns: [
            Column(id: "C1", name: "Samples", kind: .numeric, values: [.number(0), .number(1), .number(2)]),
            Column(id: "C2", name: "Group", kind: .text, values: [.text("A"), .text("A"), .missing]),
            Column(id: "C3", name: "Boundaries: test", kind: .numeric, values: [.number(0), .number(1), .number(2)])
        ])
        let result = try SessionCommands.execute("""
            HISTOGRAM C1;
              CUTPOINT 'Boundaries: test'.
            HIST C1;
              CUTPOINT 0 1 2;
              SEPARATE C2.
            HIST C1;
              CUTPOINT 0 1 2;
              SEPARATE C2;
              NOMISS.
            """, workbook: Workbook(name: "Histogram", sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.map { $0.histogram.map(\.count) }, [[1, 2], [1, 1], [0, 1], [1, 1]])
        let reports = try HistogramAnalysis.reports(in: sheet, columns: [sheet.columns[0]],
                                                    binning: .column(sheet.columns[2]), includeSummary: true)
        let summary = try XCTUnwrap(reports.first)
        XCTAssertEqual(summary.histogram.map(\.count), [1, 2])
        XCTAssertEqual(summary.metrics.first { $0.name == "Наблюдения (N)" }?.value, 3)
        XCTAssertEqual(summary.minitabSourceColumns, ["C1", "C3"])

    }

    func testImportsAndMigratesHistoricalLinkedHistogram() throws {
        let workbook = try read("FamilyEnergyCost.MWX")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let energy = try XCTUnwrap(sheet.columns.first { $0.name == "Energy Cost" })
        let bins = try Statistics.histogram(energy.numbers)
        let run = AnalysisRun(title: "Гистограмма", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: [energy.name], parameters: [],
                              metrics: [], histogram: bins)
        let project = SigmaProject(workbook: workbook, runs: [run])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: output) }
        try checkedLegacyGraphFixture(project).write(to: output)
        let reopened = try WorkbookReading.openProject(output)
        let restored = try XCTUnwrap(reopened.runs.first)
        let histogram = try XCTUnwrap(restored.minitabGraphs?.first?.histograms?.first)
        XCTAssertEqual(histogram.xAxis, "Energy Cost")
        XCTAssertEqual(histogram.panels.first?.bins, bins)
        XCTAssertEqual(restored.worksheetID, sheet.id)
        let native = try XCTUnwrap(restored.minitabGraphCommand)
        XCTAssertEqual(native.members.keys.filter { $0.contains("/figures/") }.count, 1)
        XCTAssertEqual(native.members.keys.filter { $0.contains("/graphs/") }.count, 1)
        try MinitabProjectWriting.encode(reopened).write(to: output)
        let updated = try XCTUnwrap(WorkbookReading.openProject(output).runs.first)
        XCTAssertEqual(updated.minitabGraphs?.first?.histograms?.first?.panels.first?.bins, bins)
        XCTAssertFalse(try XCTUnwrap(updated.minitabGraphCommand).members.keys.contains { $0.hasSuffix("/graph.json") })
    }

    func testTTestGraphSubcommandsOnPublishedWorksheets() throws {
        func representations(in figure: [String: Any]) throws -> [[String: Any]] {
            let list = try XCTUnwrap((figure["DataRepList"] as? [[String: Any]])?.first)
            let entries = try XCTUnwrap(list["DataReps"] as? [[String: Any]])
            let values = try entries.map { entry in
                let value = try XCTUnwrap(entry["Value"] as? [String: Any])
                XCTAssertEqual(entry["Key"] as? Int, value["DataRepType"] as? Int)
                return value
            }
            XCTAssertEqual(Set(values.compactMap { $0["DataRepID"] as? Int }).count, values.count)
            return values
        }

        let heart = try read("RestingHeartRate.MWX")
        let paired = try SessionCommands.execute("""
            PAIR C1 C2;
              TEST 0;
              GHISTOGRAM;
              GINDPLOT;
              GBOXPLOT.
            """, workbook: heart, sheetID: heart.sheets[0].id)
        XCTAssertNil(paired.issue)
        let estimate = try XCTUnwrap(paired.reports.first?.minitabTables?.last)
        XCTAssertEqual(estimate.title, "Оценка парной разности")
        let row = try XCTUnwrap(estimate.rows.first)
        XCTAssertEqual(try XCTUnwrap(row[1].number), 3.25414715159, accuracy: 1e-10)
        XCTAssertEqual(estimate.headers.last, "ДИ 95%")
        let plots = try XCTUnwrap(paired.reports.first?.tTestPlots)
        XCTAssertEqual(plots.kinds, [.histogram, .individual, .boxplot])
        XCTAssertEqual(plots.reference, 0)
        let differences = zip(heart.sheets[0].columns[0].numbers, heart.sheets[0].columns[1].numbers)
            .compactMap { p in p.0.flatMap { a in p.1.map { a - $0 } } }
        XCTAssertEqual(plots.samples.first?.values, differences)
        XCTAssertEqual(plots.samples.first?.bins?.reduce(0) { $0 + $1.count }, 20)
        XCTAssertEqual(plots.samples.first?.box?.median, 3)

        var project = SigmaProject(workbook: paired.workbook, runs: paired.reports)
        project.sessionHistory = paired.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.tTestPlots, plots)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let mpx = try WorkbookReading.openProject(file)
        XCTAssertEqual(mpx.runs.first?.tTestPlots, plots)
        XCTAssertTrue(mpx.runs.first?.minitabTables?.contains(estimate) == true)
        XCTAssertEqual(mpx.workbook.minitabHistory, paired.history.map(\.text))
        let native = try XCTUnwrap(mpx.runs.first?.minitabGraphCommand)
        let histogram = try XCTUnwrap(mpx.runs.first?.minitabGraphs?.first?.histograms?.first)
        XCTAssertEqual(histogram.panels.first?.bins, plots.samples.first?.bins)
        XCTAssertEqual(histogram.xAxis, plots.samples.first?.label)
        let boxplot = try XCTUnwrap(mpx.runs.first?.minitabGraphs?.flatMap { $0.boxplots ?? [] }.first)
        XCTAssertEqual(boxplot.panels.first?.groups.first?.summary, plots.samples.first?.box)
        let figures = native.members.filter { $0.key.hasSuffix("/figure.json") }
        XCTAssertEqual(figures.count, 3)
        let points = try XCTUnwrap(mpx.runs.first?.minitabGraphs?.flatMap { $0.individualValuePlots ?? [] }.first)
        XCTAssertEqual(points.panels.first?.groups.first?.values, differences)
        let archivedFigures = try figures.values.map { bytes in
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            return try XCTUnwrap(payload["Figure"] as? [String: Any])
        }
        for archivedFigure in archivedFigures {
            let reps = try representations(in: archivedFigure)
            let interval = try XCTUnwrap(reps.first { $0["DataRepType"] as? Int == 29 })
            XCTAssertEqual(interval["SampleSize"] as? Int, 20)
            XCTAssertEqual(interval["Alt"] as? Int, 0)
            XCTAssertEqual(interval["ConfidenceLevel"] as? Double, 0.95)
            XCTAssertEqual(try XCTUnwrap(interval["Middle"] as? Double), 2.2, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(interval["Lower"] as? Double), 0.6770122524, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(interval["Upper"] as? Double), 3.7229877476, accuracy: 1e-9)
            XCTAssertEqual((interval["DataRepState"] as? [String: Any])?["ClassId"] as? Int, 145)
            let null = try XCTUnwrap(reps.first { $0["DataRepType"] as? Int == 31 })
            XCTAssertEqual(null["NullValue"] as? Double, 0)
            XCTAssertEqual((null["DataRepState"] as? [String: Any])?["ClassId"] as? Int, 158)
        }
        let figure = try XCTUnwrap(archivedFigures.first { $0["ClassId"] as? Int == 239 })
        let model = try XCTUnwrap((figure["GraphModels"] as? [[String: Any]])?.first)
        let x = try XCTUnwrap(model["XCol"] as? [String: Any])
        let sheet = try XCTUnwrap(x["Graphsheet"] as? [String: Any])
        let column = try XCTUnwrap((sheet["Columns"] as? [[String: Any]])?.first)
        let snapshot = try JSONDecoder().decode(MinitabHistogramDocument.FigureData.Column.self,
                                                from: JSONSerialization.data(withJSONObject: column))
        XCTAssertEqual(snapshot.values.NumericData, differences)
        try MinitabProjectWriting.encode(mpx).write(to: file)
        let exportedAgain = try WorkbookReading.openProject(file)
        XCTAssertEqual(exportedAgain.runs.first?.tTestPlots, plots)
        XCTAssertEqual(exportedAgain.runs.first?.minitabGraphCommand?.members, native.members)
        XCTAssertEqual(exportedAgain.runs.first?.minitabTables?.filter(TTestPlots.isPlotTable).count, 2)

        let hospital = try read("HospitalComparison.MWX")
        let independent = try SessionCommands.execute("""
            TWOT C1 C2;
              GINDPLOT;
              GBOXPLOT.
            """, workbook: hospital, sheetID: hospital.sheets[0].id)
        XCTAssertNil(independent.issue)
        let groups = try XCTUnwrap(independent.reports.first?.tTestPlots)
        XCTAssertEqual(groups.samples.map(\.label), ["A", "B"])
        XCTAssertEqual(groups.samples.map { $0.values.count }, [20, 20])
        XCTAssertEqual(try XCTUnwrap(groups.samples.first?.mean), 80.3, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(groups.samples.last?.mean), 59.3, accuracy: 1e-10)
        XCTAssertNil(groups.reference)
        try MinitabProjectWriting.encode(SigmaProject(workbook: independent.workbook, runs: independent.reports)).write(to: file)
        let imported = try WorkbookReading.openProject(file)
        let independentGraph = try XCTUnwrap(imported.runs.first?.minitabGraphCommand)
        let independentBoxplot = try XCTUnwrap(imported.runs.first?.minitabGraphs?.flatMap { $0.boxplots ?? [] }.first)
        XCTAssertEqual(independentBoxplot.showsMeanSymbols, true)
        XCTAssertEqual(independentBoxplot.connectsMeans, true)
        let archivedGroups = try XCTUnwrap(independentBoxplot.panels.first?.groups)
        XCTAssertEqual(archivedGroups.map(\.label), groups.samples.map(\.label))
        XCTAssertEqual(archivedGroups.map(\.count), groups.samples.map { $0.values.count })
        XCTAssertEqual(archivedGroups.map { $0.summary?.median }, groups.samples.map { $0.box?.median })
        XCTAssertEqual(archivedGroups.map(\.mean), groups.samples.map { Optional($0.mean) })
        let individual = try XCTUnwrap(imported.runs.first?.minitabGraphs?.flatMap { $0.individualValuePlots ?? [] }.first)
        XCTAssertEqual(individual.showsMeanSymbols, true)
        XCTAssertEqual(individual.connectsMeans, true)
        XCTAssertEqual(individual.panels.first?.groups.map(\.label), groups.samples.map(\.label))
        XCTAssertEqual(individual.panels.first?.groups.map(\.values), groups.samples.map(\.values))
        XCTAssertEqual(individual.panels.first?.groups.map(\.mean), groups.samples.map { Optional($0.mean) })
        let groupIntervals = try XCTUnwrap(individual.panels.first?.groups.map(\.confidenceInterval))
        let intervals = try groupIntervals.map { try XCTUnwrap($0) }
        XCTAssertEqual(archivedGroups.map(\.confidenceInterval), groupIntervals)
        XCTAssertEqual(intervals.map(\.level), [0.95, 0.95])
        for (interval, bounds) in zip(intervals, [(76.4703408979, 84.1296591021), (53.4819796171, 65.1180203829)]) {
            XCTAssertEqual(try XCTUnwrap(interval.lower), bounds.0, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(interval.upper), bounds.1, accuracy: 1e-9)
        }
        let annotatedGraphs = try independentGraph.members.filter { $0.key.hasSuffix("/graph.json") }.values.compactMap { bytes in
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            let graph = try XCTUnwrap(payload["Graph"] as? [String: Any])
            let set = try XCTUnwrap(graph["AnnotationSet"] as? [String: Any])
            let entries = try XCTUnwrap(set["GraphElements"] as? [[String: Any]])
            XCTAssertEqual(set["ElementCt"] as? Int, entries.count)
            return entries.isEmpty ? nil : entries
        }
        XCTAssertEqual(annotatedGraphs.count, 1)
        let lines = try XCTUnwrap(annotatedGraphs.first)
        XCTAssertEqual(lines.count, 2)
        for (index, entry) in lines.enumerated() {
            XCTAssertEqual(entry["Key"] as? Int, 48)
            let element = try XCTUnwrap(entry["Value"] as? [String: Any])
            XCTAssertEqual(element["Index"] as? Int, index)
            XCTAssertTrue((element["Parent"] as? String)?.hasSuffix("/Figure/GraphModels/0") == true)
            let state = try XCTUnwrap(element["ShapeState"] as? [String: Any])
            XCTAssertEqual(state["ClassId"] as? Int, 30)
            XCTAssertEqual(state["UnitDist"] as? Int, 2)
            XCTAssertEqual((state["Unit"] as? [String: Any])?["Value"] as? Double, 1)
        }
        for (path, data) in independentGraph.members where path.hasSuffix("/figure.json") {
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let figure = try XCTUnwrap(payload["Figure"] as? [String: Any])
            let native = try representations(in: figure)
            for (repType, classID) in [(37, 154), (16, 55)] {
                let mark = try XCTUnwrap(native.first { $0["DataRepType"] as? Int == repType })
                XCTAssertEqual((mark["DataRepState"] as? [String: Any])?["ClassId"] as? Int, classID)
            }
            let confidence = native.first { $0["DataRepType"] as? Int == 30 }
            if figure["ClassId"] as? Int == 248 {
                XCTAssertEqual((confidence?["DataRepState"] as? [String: Any])?["ClassId"] as? Int, 61)
                XCTAssertEqual(confidence?["NumYValuesPerMarker"] as? Int, 2)
            } else {
                XCTAssertNil(confidence)
                let root = try XCTUnwrap(figure["OverallCategoryTree"] as? [String: Any])
                let leaves = try XCTUnwrap(root["SubCategories"] as? [[String: Any]])
                for leaf in leaves {
                    let values = try XCTUnwrap(leaf["Value"] as? [String: Any])
                    XCTAssertNil(values["LowerCIEndpoint"])
                    XCTAssertNil(values["UpperCIEndpoint"])
                }
            }
        }
        try MinitabProjectWriting.encode(imported).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.first?.minitabGraphCommand?.members, independentGraph.members)
        for (alternative, upperOnly) in [(-1, true), (1, false)] {
            let outcome = try SessionCommands.execute("TWOT 90 C1 C2;\nALTERNATIVE \(alternative);\nGINDPLOT;\nGBOXPLOT.",
                                                      workbook: hospital, sheetID: hospital.sheets[0].id)
            XCTAssertNil(outcome.issue)
            let samples = try XCTUnwrap(outcome.reports.first?.tTestPlots?.samples)
            try MinitabProjectWriting.encode(SigmaProject(workbook: outcome.workbook, runs: outcome.reports)).write(to: file)
            let savedGraphs = try XCTUnwrap(WorkbookReading.openProject(file).runs.first?.minitabGraphs)
            let graph = try XCTUnwrap(savedGraphs.compactMap { $0.individualValuePlots?.first }.first)
            let boxGraph = try XCTUnwrap(savedGraphs.compactMap { $0.boxplots?.first }.first)
            let firstPanel = try XCTUnwrap(graph.panels.first)
            XCTAssertEqual(firstPanel.groups.count, 2)
            XCTAssertEqual(boxGraph.panels.first?.groups.map(\.confidenceInterval), firstPanel.groups.map(\.confidenceInterval))
            for (group, sample) in zip(firstPanel.groups, samples) {
                let confidence = try XCTUnwrap(group.confidenceInterval)
                XCTAssertEqual(confidence.level, 0.9)
                XCTAssertEqual(confidence.lower, sample.lower)
                XCTAssertEqual(confidence.upper, sample.upper)
                XCTAssertEqual(confidence.lower == nil, upperOnly)
                XCTAssertEqual(confidence.upper == nil, !upperOnly)
            }
        }
        let notSupported = try SessionCommands.execute("TWOT C1 C2;\nGHISTOGRAM.", workbook: hospital, sheetID: hospital.sheets[0].id)
        XCTAssertNotNil(notSupported.issue)

        let energy = try read("FamilyEnergyCost.MWX")
        let one = try SessionCommands.execute("ONET C2;\nTEST -50;\nALTERNATIVE 1;\nGHISTOGRAM.",
                                               workbook: energy, sheetID: energy.sheets[0].id)
        XCTAssertNil(one.issue)
        let sample = try XCTUnwrap(one.reports.first?.tTestPlots?.samples.first)
        XCTAssertEqual(sample.values.count, 25)
        XCTAssertNotNil(sample.lower)
        XCTAssertNil(sample.upper)
        let onePlots = try XCTUnwrap(one.reports.first?.tTestPlots)
        let annotations = try XCTUnwrap(MinitabTTestGraphAnnotations(onePlots))
        let bins = try XCTUnwrap(sample.bins)
        let oneHistogram = try MinitabHistogramWriting.frequency(
            bins: bins, title: "ONET", xAxis: "Energy Cost", base: "/commands/0", index: 0,
            worksheetID: "", worksheetName: "FamilyEnergyCost", archivedSource: nil, annotations: annotations
        )
        let oneFigure = try XCTUnwrap(oneHistogram.figure["Figure"] as? [String: Any])
        let oneReps = try representations(in: oneFigure)
        let lowerInterval = try XCTUnwrap(oneReps.first { $0["DataRepType"] as? Int == 29 })
        XCTAssertEqual(lowerInterval["Alt"] as? Int, 1)
        XCTAssertEqual(lowerInterval["Lower"] as? Double, sample.lower)
        XCTAssertEqual(lowerInterval["Upper"] as? Double, WorkbookReading.minitabMissingNumber)
        let panel = try XCTUnwrap((oneFigure["Panels"] as? [[String: Any]])?.first)
        let frame = try XCTUnwrap(panel["Frame"] as? [String: Any])
        let scale = try XCTUnwrap(frame["XScale"] as? [String: Any])
        XCTAssertEqual(scale["DataMin"] as? Double, -50)
        XCTAssertEqual(scale["DataMax"] as? Double, bins.last?.upper)

        let upperOnly = try SessionCommands.execute("ONET C2;\nTEST 200;\nALTERNATIVE -1;\nGBOXPLOT.",
                                                   workbook: energy, sheetID: energy.sheets[0].id)
        XCTAssertNil(upperOnly.issue)
        let upperPlots = try XCTUnwrap(upperOnly.reports.first?.tTestPlots)
        let upperBoxplot = try MinitabCategoryPlotWriting.document(
            kind: .boxplot, plots: upperPlots, base: "/commands/0", index: 0,
            worksheetID: "", worksheetName: "FamilyEnergyCost"
        )
        let upperFigure = try XCTUnwrap(upperBoxplot.figure["Figure"] as? [String: Any])
        let upperInterval = try XCTUnwrap(try representations(in: upperFigure).first { $0["DataRepType"] as? Int == 29 })
        XCTAssertEqual(upperInterval["Alt"] as? Int, -1)
        XCTAssertEqual(upperInterval["Lower"] as? Double, WorkbookReading.minitabMissingNumber)
        XCTAssertEqual(upperInterval["Upper"] as? Double, upperPlots.samples[0].upper)
        let summary = try SessionCommands.execute("ONET 25 330.56 154.2;\nGBOXPLOT.",
                                                  workbook: energy, sheetID: energy.sheets[0].id)
        XCTAssertNil(summary.issue)
        XCTAssertNil(summary.reports.first?.tTestPlots)
    }

    func testTTestReportRecoversInputsParametersAndMetricsFromMPX() throws {
        let columns = [
            Column(id: "C1", name: "Expenses", kind: .numeric, values: [1.0, 4, 6, 2, 8, 9].map(Cell.number)),
            Column(id: "C2", name: "Office", kind: .text,
                   values: ["London", "Frankfurt", "London", "Frankfurt", "London", "Frankfurt"].map(Cell.text))
        ]
        let sheet = Worksheet(id: 1, name: "Travel", rowCount: 6, columns: columns)
        let workbook = Workbook(name: "Travel", sheets: [sheet])
        let result = try SessionCommands.execute("""
            TWOT 90 C1 C2;
              TEST 2;
              ALTERNATIVE -1;
              POOLED;
              GBOXPLOT.
            ONET C1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let executed = try XCTUnwrap(result.reports.first)
        let form = AnalysisRun(title: "Двухвыборочный t-тест", worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: UUID(), inputs: ["Expenses", "Office: London − Frankfurt"],
                               parameters: ["H₀ Δ = 2.0", "H₁ Δ < 2.0", "Доверие 90%", "Равные дисперсии"],
                               metrics: executed.metrics)
        let reports = result.reports + [form]
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: reports)).write(to: output)
        let reopened = try WorkbookReading.openProject(output)
        let restored = reopened.runs
        XCTAssertEqual(restored.map(\.inputs), reports.map(\.inputs))
        XCTAssertEqual(restored.map(\.parameters), reports.map(\.parameters))
        XCTAssertEqual(restored.map(\.metrics), reports.map(\.metrics))
        XCTAssertEqual(restored.map(\.tTestPlots), reports.map(\.tTestPlots))
        let descriptive = try XCTUnwrap(restored.first?.minitabTables?.first { $0.title == "Описательная статистика" })
        XCTAssertEqual(descriptive, executed.minitabTables?.first)
        XCTAssertEqual(descriptive.rows.map { $0[0] }, [.text("Frankfurt"), .text("London")])
        XCTAssertEqual(descriptive.rows[0][1...2], [.number(3), .number(5)])
        XCTAssertEqual(try XCTUnwrap(descriptive.rows[0][3].number), sqrt(13), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(descriptive.rows[0][4].number), sqrt(13.0 / 3), accuracy: 1e-12)
        XCTAssertTrue(reopened.isOutdated(try XCTUnwrap(restored.last)))
    }

    func testTTestBoxplotPreservesOutliersAcrossRowSelectionBlocks() throws {
        var values = Array(repeating: 10.0, count: 70)
        values[63] = 100
        values[64] = -80
        values[69] = 100
        let column = Column(id: "C1", name: "Sample", kind: .numeric, values: values.map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Boxplot", rowCount: values.count, columns: [column])
        let workbook = Workbook(name: "Boxplot", sheets: [sheet])
        let run = try SessionCommands.execute("ONET C1;\nGBOXPLOT.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: run.workbook, runs: run.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let box = try XCTUnwrap(reopened.runs.first?.minitabGraphs?.first?.boxplots?.first?.panels.first?.groups.first?.summary)
        XCTAssertEqual(box.outliers, [100, -80, 100])
        XCTAssertEqual(box.median, 10)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.first?.numbers, values.map(Optional.some))
    }

    @MainActor
    func testTTestSessionCommandsOnPublishedMinitabWorksheets() async throws {
        let energy = try read("FamilyEnergyCost.MWX")
        let one = try await SessionCommands.executeInBackground("""
            ONET C2;
              TEST 200;
              SPVALUE C3;
              SCONF C4 C5.
            """, workbook: energy, sheetID: energy.sheets[0].id)
        XCTAssertNil(one.issue)
        let energyReport = try XCTUnwrap(one.reports.first)
        XCTAssertEqual(try metric("Оценка", in: energyReport), 330.56, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(one.worksheet.columns[2].numbers.first ?? nil), 0.00029119707927528613, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(one.worksheet.columns[3].numbers.first ?? nil), 266.91858206241795, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(one.worksheet.columns[4].numbers.first ?? nil), 394.20141793758205, accuracy: 1e-8)
        XCTAssertFalse(SigmaProject(workbook: one.workbook).isOutdated(energyReport))
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SessionCommands.executeInBackground("ONET C2", workbook: energy, sheetID: energy.sheets[0].id)
        }
        do {
            _ = try await cancelled.value
            XCTFail("The cancelled command started running.")
        } catch is CancellationError {}

        let hospital = try read("HospitalComparison.MWX")
        let welch = try SessionCommands.execute("TWOT 95 C1 C2;\nTEST 0.", workbook: hospital, sheetID: hospital.sheets[0].id)
        XCTAssertNil(welch.issue)
        let welchReport = try XCTUnwrap(welch.reports.first)
        XCTAssertEqual(try metric("Оценка", in: welchReport), 21, accuracy: 1e-10)
        XCTAssertEqual(try metric("Степени свободы", in: welchReport), 32.862281230391886, accuracy: 1e-9)
        XCTAssertEqual(try metric("p-value", in: welchReport), 3.952126263403991e-7, accuracy: 1e-14)

        let heart = try read("RestingHeartRate.MWX")
        let paired = try SessionCommands.execute("PAIR C1 C2;\nTEST 0.", workbook: heart, sheetID: heart.sheets[0].id)
        XCTAssertNil(paired.issue)
        XCTAssertEqual(try metric("p-value", in: XCTUnwrap(paired.reports.first)), 0.006989193823492983, accuracy: 1e-12)
        var project = SigmaProject(workbook: paired.workbook, runs: paired.reports)
        project.sessionHistory = paired.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs, paired.reports)
        let export = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: export) }
        try MinitabProjectWriting.encode(project).write(to: export)
        let mpx = try WorkbookReading.openProject(export)
        XCTAssertEqual(mpx.workbook.minitabHistory, paired.history.map(\.text))
        XCTAssertEqual(mpx.runs.first?.minitabCommandLines, ["PAIR C1 C2;", "TEST 0."])
        XCTAssertEqual(mpx.runs.first?.worksheetID, heart.sheets[0].id)
        XCTAssertEqual(mpx.runs.first?.metrics, paired.reports.first?.metrics)
        let table = try XCTUnwrap(mpx.runs.first?.minitabTables?.first)
        XCTAssertEqual(table, paired.reports.first?.minitabTables?.first)
        XCTAssertEqual(table.rows.map { $0[0] }, [.text("Before"), .text("After")])
        for (row, expected) in zip(table.rows, [[20.0, 74.50, 4.51, 1.01], [20.0, 72.30, 4.05, 0.91]]) {
            for (cell, target) in zip(row.dropFirst(), expected) {
                XCTAssertEqual(try XCTUnwrap(cell.number), target, accuracy: 0.005)
            }
        }
    }

    func testTTestSessionSummariesAndAtomicStorage() throws {
        let columns: [Column] = [
            Column(id: "C1", name: "Before", kind: .numeric, values: [1, 2, 3].map(Cell.number)),
            Column(id: "C2", name: "After", kind: .numeric, values: [3, 4, 5].map(Cell.number))
        ]
        let sheet = Worksheet(id: 0, name: "Samples", rowCount: 3, columns: columns)
        let workbook = Workbook(name: "Samples", sheets: [sheet])
        let result = try SessionCommands.execute("""
            ONET C1-C2;
              TEST 0;
              SPVALUE C3.
            PAIR 20 3 4;
              TEST 0;
              ALTERNATIVE 1;
              CONFIDENCE 90;
              SCONF C4 C5.
            TWOSAMPLE 90 C1 C2;
              TEST 0;
              POOLED.
            TWOT 3 2 1 3 4 1;
              TEST 0;
              POOLED.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 5)
        guard result.reports.count == 5 else { return }
        XCTAssertEqual(try metric("Наблюдения (N)", in: result.reports[0]), 3)
        for (report, mean) in zip(result.reports.prefix(2), [2.0, 4.0]) {
            let table = try XCTUnwrap(report.minitabTables?.first)
            XCTAssertEqual(table.rows[0][0...1], [.number(3), .number(mean)])
            XCTAssertEqual(try XCTUnwrap(table.rows[0][2].number), 1, accuracy: 1e-12)
        }
        let summary = try XCTUnwrap(result.reports[2].minitabTables?.first)
        XCTAssertEqual(summary.rows[0][0...1], [.number(3), .number(4)])
        XCTAssertEqual(summary.headers.last, "Нижняя граница 90%")
        XCTAssertEqual(summary.rows[0].last?.number, try metric("Нижняя граница ДИ", in: result.reports[2]))
        XCTAssertEqual(try metric("Пары (N)", in: result.reports[2]), 20)
        XCTAssertEqual(try metric("Статистика t", in: result.reports[3]), -sqrt(6), accuracy: 1e-12)
        XCTAssertEqual(try metric("Статистика t", in: result.reports[4]), -sqrt(6), accuracy: 1e-12)
        XCTAssertEqual(result.reports[3].minitabTables?.first?.rows.map { $0[0] }, [.text("Before"), .text("After")])
        XCTAssertEqual(result.reports[4].minitabTables?.first?.rows.map { $0[0] }, [.text("1"), .text("2")])
        XCTAssertEqual(result.worksheet.columns[2].dataRowCount, 2)
        XCTAssertEqual(result.worksheet.columns[4].values.first, Cell.missing)

        let invalid = try SessionCommands.execute("ONET C1;\nTEST 0;\nSPVALUE C3;\nSCONF C3 C4.",
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.worksheet, sheet)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    private func metric(_ name: String, in report: AnalysisRun) throws -> Double {
        try XCTUnwrap(report.metrics.first { $0.name == name }?.value)
    }

    func testMixedSignsKeepSmallObservationsInTheSampleMean() throws {
        for scale in [1e9, 1e16] {
            for values in [[1, scale, -scale], [scale, 1, -scale], [-scale, scale, 1]] {
                let sample = values.map(Optional.some) + [nil]
                XCTAssertEqual(try Statistics.describe(sample).mean, 1.0 / 3, accuracy: 1e-16)
                XCTAssertEqual(try Statistics.oneSample(sample, null: 0).estimate, 1.0 / 3, accuracy: 1e-16)
            }
        }
        let large = Double.greatestFiniteMagnitude
        XCTAssertEqual(try Statistics.describe([large, large]).mean, large)
    }

    func testTwoSamplePlotIntervalsRespectMeasurementScale() throws {
        // For df = 2 the central probability is t / sqrt(2 + t²).
        let margin = 0.95 * sqrt(2 / (3 * (1 - 0.95 * 0.95)))
        for scale in [1.0, 4e-162, 1e-170, 1e155] {
            let columns = [1.0, 2.0].enumerated().map { index, factor in
                Column(id: "C\(index + 1)", name: "Sample \(index + 1)", kind: .numeric,
                       values: [0.0, 1, 2].map { .number($0 * scale * factor) })
            }
            let sheet = Worksheet(id: 1, name: "Data", rowCount: 3, columns: columns)
            let result = try SessionCommands.execute("TWOSAMPLE 95 C1 C2;\nGINDPLOT;\nGBOXPLOT.",
                                                     workbook: Workbook(name: "Book", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let samples = try XCTUnwrap(result.reports.first?.tTestPlots?.samples)
            XCTAssertEqual(samples.count, 2)
            for (sample, factor) in zip(samples, [1.0, 2.0]) {
                XCTAssertEqual(try XCTUnwrap(sample.lower) / scale, factor * (1 - margin), accuracy: 1e-11)
                XCTAssertEqual(try XCTUnwrap(sample.upper) / scale, factor * (1 + margin), accuracy: 1e-11)
            }
        }
    }

    func testShiftedMeanDifferenceIsTestedBeforeRoundingToWorksheetUnits() throws {
        for offset in [-0x1p47, 0x1p49, -0x1p52, 0x1p52] {
            let first: [Double?] = [offset-1, nil, offset, offset+1]
            for mean in [-2.26953125, -2.265625, 2.26953125, 2.265625] {
                let second: [Double?] = [mean-1, nil, mean, mean+1]
                for pooled in [false, true] {
                    let baseline = try Statistics.twoSample([-1, nil, 0, 1], second, equalVariance: pooled)
                    let raw = try Statistics.twoSample(first, second, null: offset, equalVariance: pooled)
                    let summary = try Statistics.twoSample((3,offset,1), (3,mean,1), null: offset,
                                                           equalVariance: pooled, confidence: 0.95, alternative: .twoSided)
                    for result in [raw,summary] {
                        XCTAssertEqual(result.statistic, -mean / sqrt(2.0/3), accuracy: 1e-13)
                        XCTAssertEqual(result.p, baseline.p, accuracy: 1e-14)
                        XCTAssertEqual(result.p < 0.05, abs(mean) > 2.2669579355275196)
                    }
                    XCTAssertEqual(raw.missing, 2)
                }
            }
        }
    }

    func testPairedDecisionKeepsSubtractionTailsAtFivePercent() throws {
        // For three equally spaced differences the one-sided p is below
        // 0.05 precisely when 19 * distance² > 54.
        let cutoff = 1.6858544608470492
        for offset in [0.0, 0x1p40, 0x1p49, 0x1p51] {
            for sign in [-1.0, 1.0] {
                let origin = sign * offset
                let first: [Double?] = [origin-1, nil, origin, origin+1]
                for x in [cutoff.nextDown, cutoff, cutoff.nextUp] {
                    let y = -sign*x
                    let result = try Statistics.paired(first, [y, 4, y, y], null: origin,
                                                       alternative: sign > 0 ? .greater : .less)
                    XCTAssertEqual(result.p < 0.05, x >= cutoff)
                    if x == cutoff { XCTAssertEqual(result.p, 0.05.nextDown) }
                    XCTAssertEqual(result.missing, 1)
                }
            }
        }
    }

    func testPairShiftRetainsSmallDifferencesAndAlignedObservations() throws {
        for offset in [-0x1p47, 0x1p49, -0x1p52, 0x1p52] {
            let first: [Double?] = [offset-1, nil, offset, offset+1]
            for mean in [-2.48046875, -2.48828125, 2.48046875, 2.48828125] {
                let second: [Double?] = [mean, 9, mean, mean]
                let direct = try Statistics.paired(first, second, null: offset)
                let pair = try Statistics.pairedAnalysis(first, second, null: offset, confidence: 0.95, alternative: .twoSided)
                XCTAssertEqual(pair.differences, first.map { $0.map { $0 - mean } })
                XCTAssertEqual(pair.result.missing, 1)
                XCTAssertEqual(pair.result.p, direct.p)
                XCTAssertEqual(direct.statistic, -mean * sqrt(3), accuracy: 1e-13)
                XCTAssertEqual(direct.p, 1 - abs(mean) / sqrt(mean*mean + 2.0/3), accuracy: 1e-14)
            }
        }
        let huge = 0x1p52
        let tiny: [Double?] = [0.0625, 0.125, 0.1875]
        let same = [Double?](repeating: huge, count: 3)
        let paired = try Statistics.paired(same, tiny, null: huge)
        XCTAssertEqual(paired.statistic, -2 * sqrt(3), accuracy: 1e-12)
        XCTAssertThrowsError(try Statistics.paired(same, [0.125,0.125,0.125], null: huge))
    }

    func testTDecisionsAcrossRoundedLimitsAndMeasurementUnits() throws {
        for exponent in [-560, 0, 511] {
            let unit = Double(sign: .plus, exponent: exponent, significand: 1)
            let x: [Double?] = [-unit, nil, 0, unit]
            // df = 2 gives the two-sided probability 1 - t / sqrt(2 + t²).
            // The exact limit rounds up to this binary64 number.
            let bound = 2.484137711750331 * unit
            for mu in [bound.nextDown, bound, bound.nextUp] {
                let one = try Statistics.oneSample(x, null: -mu)
                let pair = try Statistics.paired(x, [0, 9, 0, 0], null: -mu)
                let summary = try Statistics.oneSample((3, 0, unit), null: -mu, confidence: 0.95, alternative: .twoSided)
                for result in [one, pair, summary] {
                    XCTAssertEqual(result.p < 0.05, mu >= bound)
                    XCTAssertEqual(result.lower, -bound)
                    XCTAssertEqual(result.upper, bound)
                }
            }
            let a = (3, 0.0, unit)
            for pooled in [true, false] {
                let cutoff = 2.2669579355275196 * unit
                let result = try Statistics.twoSample(a, a, null: -cutoff, equalVariance: pooled,
                                                      confidence: 0.95, alternative: .twoSided)
                XCTAssertGreaterThanOrEqual(result.p, 0.05)
                XCTAssertEqual(result.df, 4)
                XCTAssertEqual(result.upper, cutoff)
            }
        }
    }

    func testWelchPreservesFractionalDegreesAndBothOneSidedLimits() throws {
        let bound = 2.4597419921179124
        for sign in [-1.0, 1.0] {
            for mu in [bound.nextDown, bound, bound.nextUp] {
                let result = try Statistics.twoSample((2,0,1), (3,0,1), null: mu * sign, equalVariance: false,
                                                      confidence: 0.95, alternative: sign > 0 ? .less : .greater)
                XCTAssertEqual(result.df, 25.0 / 11)
                XCTAssertEqual(result.p < 0.05, mu >= bound)
                XCTAssertEqual(result.lower, sign > 0 ? nil : -bound)
                XCTAssertEqual(result.upper, sign > 0 ? bound : nil)
            }
        }
    }

    func testInferenceSurvivesChangesOfMeasurementUnits() throws {
        for scale in [1.0, 4e-162, 1e-170, 1e155] {
            let data: [Double?] = [0, scale, nil, 2 * scale]
            let summary = try Statistics.describe(data)
            XCTAssertEqual(try XCTUnwrap(summary.stdev) / scale, 1, accuracy: 1e-12)
            let one = try Statistics.oneSample(data, null: 0)
            let paired = try Statistics.pairedAnalysis(data, [0, 0, scale, 0], null: 0, confidence: 0.95, alternative: .twoSided).result
            for result in [one, paired] {
                XCTAssertEqual(result.missing, 1)
                XCTAssertEqual(result.statistic, sqrt(3), accuracy: 1e-12)
                // Two-sided Student t with two degrees of freedom.
                XCTAssertEqual(result.p, 1 - sqrt(3.0 / 5), accuracy: 1e-12)
                XCTAssertEqual(result.standardError / scale, 1 / sqrt(3), accuracy: 1e-12)
            }
            let table = try XCTUnwrap(paired.sampleStatisticsTable(labels: ["A", "B"]))
            XCTAssertEqual(try XCTUnwrap(table.rows[0][3].number) / scale, 1, accuracy: 1e-12)
            XCTAssertEqual(table.rows[1][3], .number(0))
            for pooled in [false, true] {
                let x = [0.0, 0, 2 * scale], y = [0.0, 2 * scale, 2 * scale]
                let raw = try Statistics.twoSample(x, y, equalVariance: pooled)
                let sd = 2 / sqrt(3.0) * scale
                let stats = try Statistics.twoSample((3, 2 * scale / 3, sd), (3, 4 * scale / 3, sd),
                                                     null: 0, equalVariance: pooled, confidence: 0.95, alternative: .twoSided)
                for result in [raw, stats] {
                    XCTAssertEqual(result.df, 4, accuracy: 1e-12)
                    XCTAssertEqual(result.statistic, -1 / sqrt(2), accuracy: 1e-12)
                    XCTAssertEqual(result.p, 14.0 / 27, accuracy: 1e-12)
                }
            }
        }
    }

    func testTwoSampleInferenceIsInvariantUnderCommonShift() throws {
        for shift in [0.0, 1e14, 1e16] {
            for pooled in [false, true] {
                let result = try Statistics.twoSample([shift, shift, nil, shift + 2],
                                                      [shift, shift + 2, shift + 2], equalVariance: pooled)
                XCTAssertEqual(result.missing, 1)
                XCTAssertEqual(result.estimate, -2.0 / 3, accuracy: 1e-14)
                XCTAssertEqual(result.statistic, -1 / sqrt(2.0), accuracy: 1e-14)
                XCTAssertEqual(result.p, 14.0 / 27, accuracy: 1e-14)
                XCTAssertEqual(result.df, 4, accuracy: 1e-14)
            }
        }
    }

    func testOneSampleAndStoredMeanAgreeRegardlessOfExtremeRowPosition() throws {
        let readings = [1e12] + Array(repeating: 1.0, count: 10_000)
        let expected = 1_000_000_010_000.0 / 10_001
        for values in [readings, Array(readings.reversed())] {
            let column = Column(id: "C1", name: "Reading", kind: .numeric, values: values.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Readings", rowCount: values.count, columns: [column])
            let book = Workbook(name: "Book", sheets: [sheet])
            let stored = try SessionCommands.execute("STATS C1;\nMEAN C2.", workbook: book, sheetID: 1)
            XCTAssertNil(stored.issue)
            let mean = try XCTUnwrap(stored.worksheet.columns.last?.values.first?.number)
            XCTAssertEqual(mean, expected, accuracy: expected.ulp)
            XCTAssertEqual(try Statistics.describe(column.numbers).mean, expected, accuracy: expected.ulp)
            XCTAssertEqual(try Statistics.oneSample(column.numbers, null: 0).estimate, expected, accuracy: expected.ulp)
        }
    }

    func testOneSamplePreservesVariationWhenShiftExceedsMeanPrecision() throws {
        // Both levels are exactly representable. Their mean lies between them.
        let shift = Double(1 << 40)
        let step = shift.ulp
        let expected = sqrt(63.0 / (16 * 15)) * step
        let original = Array(repeating: 0.0, count: 9) + Array(repeating: step, count: 7)
        let baseline = try DistributionIdentification.describe(original, missing: 1)
        let shifted = original.map { $0 + shift }
        let distribution = try DistributionIdentification.describe(shifted, missing: 1)
        XCTAssertEqual(distribution.sigma, expected, accuracy: 1e-18)
        XCTAssertEqual(try XCTUnwrap(distribution.skewness), try XCTUnwrap(baseline.skewness), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(distribution.kurtosis), try XCTUnwrap(baseline.kurtosis), accuracy: 1e-12)
        for values in [shifted, Array(shifted.reversed())] {
            let sample = values.map(Optional.some) + [nil]
            let summary = try Statistics.describe(sample)
            XCTAssertEqual(summary.missing, 1)
            XCTAssertEqual(try XCTUnwrap(summary.stdev), expected, accuracy: 1e-18)
            let test = try Statistics.oneSample(sample, null: shift)
            XCTAssertEqual(test.statistic, sqrt(35.0 / 3), accuracy: 1e-12)
            XCTAssertEqual(test.p, 0.003832702287830592, accuracy: 1e-14)
            XCTAssertEqual(test.lower, shift)
            XCTAssertEqual(test.upper, shift + step)
        }
    }

    func testNormalQuantileResolvesTheSmallestProbability() {
        // scipy.special.ndtri on the two smallest positive binary64 probabilities.
        let tiny = Double.leastNonzeroMagnitude
        XCTAssertEqual(Statistics.normalQuantile(tiny), -38.467405617144344, accuracy: 1e-13)
        XCTAssertLessThan(Statistics.normalQuantile(tiny), Statistics.normalQuantile(2 * tiny))
    }

    func testLargeNullDifferenceKeepsRepresentableTAndOneSidedLimit() throws {
        for unit in [1.0, 0x1p1020] {
            for sign in [1.0, -1.0] {
                let values: [Double?] = [3 * sign * unit, nil, 9 * sign * unit]
                let tail: Alternative = sign == 1 ? .greater : .less
                let t = try Statistics.oneSample(values, null: -10 * sign * unit, alternative: tail)
                XCTAssertEqual(t.statistic, sign * 16 / 3, accuracy: 1e-14)
                XCTAssertEqual(t.df, 1)
                XCTAssertEqual(t.p, atan(3.0 / 16) / .pi, accuracy: 1e-14)
                let limit = try XCTUnwrap(sign == 1 ? t.lower : t.upper)
                XCTAssertEqual(limit / unit, sign * (6 - 3 / tan(.pi / 20)), accuracy: 1e-11)
                let paired = try Statistics.paired(values, [0, 0, 0], null: -10 * sign * unit, alternative: tail)
                XCTAssertEqual(paired.statistic, t.statistic)
                XCTAssertEqual(paired.p, t.p)
            }
        }
    }

    func testOneSampleMatchesPublishedMinitabExample() throws {
        let workbook = try read("FamilyEnergyCost.MWX")
        XCTAssertTrue(workbook.unhandled.isEmpty)
        let sheet = workbook.sheets[0]
        let values = try XCTUnwrap(sheet.columns.first(where: { $0.name == "Energy Cost" })).numbers
        let result = try Statistics.oneSample(values, null: 200)
        XCTAssertEqual(result.estimate, 330.56, accuracy: 1e-10)
        XCTAssertEqual(result.statistic, 4.234075935744192, accuracy: 1e-10)
        XCTAssertEqual(result.p, 0.00029119707927528613, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(result.lower), 266.91858206241795, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(result.upper), 394.20141793758205, accuracy: 1e-8)
    }

    func testWelchAndPairedMatchPublishedExamples() throws {
        let hospital = try read("HospitalComparison.MWX").sheets[0]
        let ratings = hospital.columns[0].numbers
        let labels = hospital.columns[1].values
        func sample(_ label: String) -> [Double?] {
            zip(ratings, labels).filter { $0.1 == .text(label) }.map(\.0)
        }
        let welch = try Statistics.twoSample(sample("A"), sample("B"))
        XCTAssertEqual(welch.estimationCount, 40)
        XCTAssertEqual(welch.statistic, 6.310337493465553, accuracy: 1e-10)
        XCTAssertEqual(welch.df, 32.862281230391886, accuracy: 1e-9)
        XCTAssertEqual(welch.p, 3.952126263403991e-7, accuracy: 1e-14)
        let heart = try read("RestingHeartRate.MWX").sheets[0].columns
        let paired = try Statistics.paired(heart[0].numbers, heart[1].numbers)
        XCTAssertEqual(paired.estimationCount, 20)
        XCTAssertEqual(paired.p, 0.006989193823492983, accuracy: 1e-12)
    }

    func testCapabilityAndStableMean() throws {
        let values = try read("PistonRingDiameter.MWX").sheets[0].columns[0].numbers
        let result = try Statistics.capability(values, subgroup: 5, lower: 73.95, upper: 74.05)
        XCTAssertEqual(result.count, 125)
        XCTAssertEqual(result.cpk, 1.619230908751818, accuracy: 1e-10)
        XCTAssertEqual(result.ppk, 1.59573071141233, accuracy: 1e-10)
        let nist: [Double?] = [10_000_000.2] + (0..<500).flatMap { _ in [10_000_000.1, 10_000_000.3] }
        let summary = try Statistics.describe(nist)
        XCTAssertEqual(summary.mean, 10_000_000.2, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(summary.stdev), 0.1, accuracy: 1e-8)
    }

    func testMissingPairsPreserveAlignmentAndConstantSampleIsRejected() throws {
        let result = try Statistics.paired([10, nil, 7, 8], [6, 2, nil, 7])
        let analysis = try Statistics.pairedAnalysis([10, nil, 7, 8], [6, 2, nil, 7], null: 0,
                                                     confidence: 0.95, alternative: .twoSided)
        let rows = try XCTUnwrap(analysis.result.sampleStatisticsTable(labels: ["До", "После"])).rows
        XCTAssertEqual(rows.map { $0[1] }, [.number(2), .number(2)])
        XCTAssertEqual(rows.map { $0[2] }, [.number(9), .number(6.5)])
        XCTAssertEqual(result.estimate, 2.5)
        XCTAssertEqual(result.estimationCount, 2)
        XCTAssertThrowsError(try Statistics.oneSample([3, 3], null: 0))
    }

    func testDeliveryTimeCreationDateSurvivesNativeWorksheetAndProjectExports() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("Delivery Time.mwx")
        let project = try SigmaProject.decode(WorkbookReading.openProject(file).encode())
        let sheet = project.workbook.sheets[0]
        for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false), (try MinitabProjectWriting.encode(project), true)] {
            let copy = try WorkbookReading.readMinitab(data, isProject: isProject)
            XCTAssertEqual(copy.sheets[0].minitabIdentity?.createdDate, 43744.638815046295)
        }
    }

    func testDeliveryTimePreservesTextStorageWidthAfterEditing() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Delivery Time.mwx")
        var sheet = try WorkbookReading.read(url).sheets[0]
        let index = try XCTUnwrap(sheet.columns.firstIndex { $0.name == "Product" })
        func checkWidth(_ expected: Int) throws {
            let column = sheet.columns[index]
            XCTAssertEqual(column.importedTextWidth, 13)
            let encoded = try MinitabWorksheetWriting.encode(sheet)
            let copy = try WorkbookReading.readMinitab(encoded, isProject: false).sheets[0].columns[index]
            let layout = try XCTUnwrap(column.importedColumnLayout)
            XCTAssertEqual(layout.DisplayedWidthDouble, 12.11111111111111)
            XCTAssertEqual(layout.DisplayedWidthInt, 12)
            XCTAssertEqual(copy.importedColumnLayout, layout)
            XCTAssertEqual(copy.importedTextWidth, expected)
            XCTAssertEqual(copy.values, column.values)
        }
        try checkWidth(13)
        let id = sheet.columns[index].id
        let longer = String(repeating: "😀", count: 8)
        try sheet.editCell(row: 0, columnID: id, text: longer)
        try checkWidth(longer.utf16.count)
        sheet.columns[index].values[0] = .text(String(repeating: "Я", count: 81))
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(sheet))
    }

    func testNativeExerciseCorpusMatchesSavedManifest() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let manifestURL = directory.deletingLastPathComponent().appendingPathComponent("Упражнения_GB_SHA256.json")
        let manifestData = try Data(contentsOf: manifestURL)
        func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertEqual(digest(manifestData), "3c5adfa714056283dcc2e7354b0384ac0f0effcfb1ab2f50a7c334971ab159f1")
        let manifest = try JSONDecoder().decode([String: String].self, from: manifestData)
            .filter { URL(fileURLWithPath: $0.key).pathExtension.lowercased() == "mwx" }
        XCTAssertEqual(manifest.count, 37)
        let actual = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "mwx" }
        XCTAssertEqual(Set(actual.map(\.lastPathComponent)), Set(manifest.keys))
        for file in actual {
            guard let expected = manifest[file.lastPathComponent] else { continue }
            XCTAssertEqual(digest(try Data(contentsOf: file)), expected, file.lastPathComponent)
        }
    }

    func testRepositoryReimportKeepsExerciseSheetsDistinctAfterReopening() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder),
                                                                 includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "mwx" }.sorted { $0.path < $1.path }
        XCTAssertEqual(files.count, 37)
        let sources = try files.map { file in
            var source = try WorkbookReading.openProject(file)
            let sheet = try XCTUnwrap(source.workbook.sheets.first)
            for revision in [sheet.dataRevision, UUID()] {
                source.runs.append(AnalysisRun(title: file.lastPathComponent, worksheet: sheet.name,
                                               worksheetID: sheet.id, worksheetRevision: revision,
                                               inputs: [], metrics: []))
            }
            return source
        }
        let seed = try DelimitedWorkbook.read(Data("Seed\n42\n".utf8), name: "Seed")
        var book = seed
        var runs = [AnalysisRun]()
        for _ in 0..<2 {
            for source in sources {
                let added = try book.appendImportedWorksheets(from: source)
                let ids = Set(book.sheets.suffix(source.workbook.sheets.count).map(\.id))
                XCTAssertEqual(added.count, source.runs.count)
                for run in added { XCTAssertTrue(ids.contains(try XCTUnwrap(run.worksheetID))) }
                runs += added
            }
        }
        let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: runs).encode())
        let sheets = saved.workbook.sheets
        XCTAssertEqual(sheets.first, seed.sheets.first)
        let originals = sources.flatMap { $0.workbook.sheets }
        XCTAssertEqual(sheets.count, 1 + 2 * originals.count)
        XCTAssertEqual(Set(sheets.map(\.id)).count, sheets.count)
        XCTAssertEqual(Set(sheets.map { $0.name.lowercased() }).count, sheets.count)
        for (copy, original) in zip(sheets.dropFirst(), originals + originals) {
            XCTAssertEqual(copy.columns, original.columns, original.name)
            XCTAssertEqual(copy.rowCount, original.rowCount)
            XCTAssertEqual(copy.matrices, original.matrices)
            XCTAssertEqual(copy.constants, original.constants)
        }
        XCTAssertEqual(Set(saved.runs.map(\.id)).count, runs.count)
        let expected = sources.flatMap { source in source.runs.map { source.isOutdated($0) } }
        XCTAssertEqual(saved.runs.map { saved.isOutdated($0) }, expected + expected)
        for run in saved.runs {
            XCTAssertEqual(sheets.first { $0.id == run.worksheetID }?.name, run.worksheet)
        }
    }

    func testNativeImporterReadsLocalExerciseCorpus() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder),
                                                                 includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "mwx" }
        XCTAssertGreaterThanOrEqual(files.count, 21)
        XCTAssertTrue(files.contains { $0.lastPathComponent == "baby_doe.mwx" })
        for file in files {
            let original = try Data(contentsOf: file)
            let workbook = try WorkbookReading.read(file)
            XCTAssertFalse(workbook.sheets.isEmpty, file.lastPathComponent)
            if file.lastPathComponent == "Hotel Survey.mwx" {
                let sheet = try XCTUnwrap(workbook.sheets.first)
                XCTAssertEqual(sheet.rowCount, 1831)
                XCTAssertEqual(sheet.columns.prefix(2).map(\.name), ["Customer Group", "Result"])
                XCTAssertEqual(sheet.columns.prefix(2).map(\.kind), [.text, .text])
                XCTAssertEqual(sheet.columns.prefix(2).map { $0.values.filter { $0 != .missing }.count }, [1831, 1831])
                let project = try WorkbookReading.openProject(file)
                for (bytes, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false),
                                           (try MinitabProjectWriting.encode(project), true)] {
                    let reopened = try XCTUnwrap(WorkbookReading.readMinitab(bytes, isProject: isProject).sheets.first)
                    XCTAssertEqual(reopened.columns.map(\.values), sheet.columns.map(\.values))
                }
            } else if file.lastPathComponent == "baby_doe.mwx" {
                XCTAssertEqual(workbook.sheets[0].rowCount, 8)
                let sheet = workbook.sheets[0]
                let layout = try XCTUnwrap(sheet.factorialLayout)
                XCTAssertEqual(layout.factors, ["C5", "C6", "C7"])
                XCTAssertEqual(layout.levels["C5"], [.text("Warm"), .text("Hot")])
                XCTAssertNil(layout.plackettBurmanRuns)
                XCTAssertEqual(layout.standardOrder, "C1")
                XCTAssertEqual(layout.runOrder, "C2")
                let fit = try SessionCommands.execute("""
                    FFACTORIAL;
                      RESPONSE C8;
                      FACTOR C5 C6 C7;
                      TERMS C5 C6 C7;
                      EFFECTS C9.
                    """, workbook: workbook, sheetID: sheet.id)
                XCTAssertNil(fit.issue)
                let effects = try XCTUnwrap(fit.worksheet.columns.first { $0.id == "C9" }).sampleNumbers.compactMap { $0 }
                XCTAssertEqual(effects.count, 3)
                for (actual, expected) in zip(effects, [0.75, -2.75, -3.25]) {
                    XCTAssertEqual(actual, expected, accuracy: 1e-10)
                }
                func designDocument(_ bytes: Data) throws -> NSDictionary {
                    let archive = try Archive(data: bytes, accessMode: .read)
                    let entry = try XCTUnwrap(archive.first { $0.path.hasSuffix("/sheet.json") })
                    var sheetData = Data()
                    _ = try archive.extract(entry) { sheetData.append($0) }
                    let record = try XCTUnwrap(try JSONSerialization.jsonObject(with: sheetData) as? [String: Any])
                    return try XCTUnwrap((record["Data"] as? [String: Any])?["DOE"] as? NSDictionary)
                }
                let originalDesign = try designDocument(original)
                XCTAssertEqual(originalDesign["HasAnalysis"] as? Bool, true)
                let project = try SigmaProject.decode(WorkbookReading.openProject(file).encode())
                for (bytes, projectFile) in [(try MinitabWorksheetWriting.encode(project.workbook.sheets[0]), false),
                                              (try MinitabProjectWriting.encode(project), true)] {
                    XCTAssertEqual(try designDocument(bytes), originalDesign)
                    let copy = try WorkbookReading.readMinitab(bytes, isProject: projectFile)
                    XCTAssertEqual(copy.sheets[0].factorialLayout, layout)
                    XCTAssertEqual(copy.sheets[0].columns[7].values, sheet.columns[7].values)
                }
                var measured = project
                try measured.workbook.sheets[0].editCell(row: 0, columnID: "C8", text: "80")
                try measured.workbook.sheets[0].editCell(row: 1, columnID: "C8", text: "81")
                measured = try SigmaProject.decode(measured.encode())
                for (bytes, projectFile) in [(try MinitabWorksheetWriting.encode(measured.workbook.sheets[0]), false),
                                              (try MinitabProjectWriting.encode(measured), true)] {
                    XCTAssertEqual(try designDocument(bytes), originalDesign)
                    let copy = try WorkbookReading.readMinitab(bytes, isProject: projectFile)
                    XCTAssertEqual(Array(copy.sheets[0].columns[7].values.prefix(2)), [.number(80), .number(81)])
                }
                let adjusted = try SessionCommands.execute("LET C8 = C8 + 1", workbook: measured.workbook, sheetID: sheet.id)
                XCTAssertNil(adjusted.issue)
                measured.workbook = adjusted.workbook
                measured = try SigmaProject.decode(measured.encode())
                let adjustedCopy = try MinitabProjectWriting.encode(measured)
                XCTAssertEqual(try designDocument(adjustedCopy), originalDesign)
                XCTAssertEqual(try WorkbookReading.readMinitab(adjustedCopy, isProject: true).sheets[0].columns[7].numbers,
                               [81, 82, 71, 68, 73, 69, 76, 71])
                try measured.workbook.sheets[0].editCell(row: 0, columnID: "C5", text: "Hot")
                try measured.workbook.sheets[0].editCell(row: 0, columnID: "C8", text: "82")
                let changedDesign = try MinitabWorksheetWriting.encode(measured.workbook.sheets[0])
                XCTAssertEqual(try designDocument(changedDesign)["HasCustomDesign"] as? Bool, true)
                var renamed = sheet
                try renamed.renameColumn(id: "C5", name: "Temperature")
                let revised = try MinitabWorksheetWriting.encode(renamed)
                XCTAssertEqual(try designDocument(revised)["HasCustomDesign"] as? Bool, true)
                XCTAssertEqual(try WorkbookReading.readMinitab(revised, isProject: false).sheets[0].factorialLayout, layout)
            }
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
    }

    func testNativeTaguchiResidualGraphsRestoreSavedCoordinates() throws {
        let directory = "releases/20261218_TAGUCHI_ACCEPTANCE/"
        let orderSource = try fixture(directory + "A10-Order-native.MPX")
        let tiesSource = try fixture(directory + "A9-A10-Ties-native.MPX")
        guard FileManager.default.fileExists(atPath: orderSource.path), FileManager.default.fileExists(atPath: tiesSource.path)
        else { throw XCTSkip("Provide the A9 and A10 recordings from Minitab.") }
        let orderProject = try WorkbookReading.openProject(orderSource)
        let tiesProject = try WorkbookReading.openProject(tiesSource)
        let residuals = [2.0429662014124395, 1.2360931886240816, -3.037211717275447, -0.24184767276108943,
                         4.906494789362689, -8.18555417939923, 8.015293452547187, -4.736234062510658]
        let individual = orderProject.runs.flatMap { $0.minitabGraphs ?? [] }
        XCTAssertEqual(individual.count, 2)
        let sorted = try XCTUnwrap(individual.first?.residualScatters?.first)
        XCTAssertEqual(sorted.xAxis, "Observation Order")
        XCTAssertEqual(sorted.yAxis, "Residual")
        XCTAssertTrue(sorted.connected)
        XCTAssertEqual(sorted.points.map(\.x), (1...8).map(Double.init))
        XCTAssertEqual(sorted.points.map(\.y), [1, 3, 0, 7, 6, 4, 5, 2].map { residuals[$0] })
        let variable = try XCTUnwrap(individual.last?.residualScatters?.first)
        XCTAssertEqual(variable.xAxis, "Sequence")
        XCTAssertFalse(variable.connected)
        XCTAssertEqual(variable.points.map(\.x), [30, 10, 80, 20, 60, 70, 50, 40])
        XCTAssertEqual(variable.points.map(\.y), residuals)

        let ties = tiesProject.runs.flatMap { $0.minitabGraphs ?? [] }
        XCTAssertEqual(ties.count, 3)
        let grid = try XCTUnwrap(ties.first)
        XCTAssertEqual(grid.probabilityPlots?.first?.points.count, 8)
        XCTAssertEqual(grid.histograms?.first?.panels.first?.bins.map(\.count), [1, 1, 1, 2, 1, 1, 1])
        let panels = try XCTUnwrap(grid.residualScatters)
        XCTAssertEqual(panels.map(\.xAxis), ["Fitted Value", "Observation Order"])
        XCTAssertEqual(panels.map(\.connected), [false, true])
        XCTAssertEqual(panels.first?.points.map(\.y), residuals)
        XCTAssertEqual(panels.last?.points.map(\.x), (1...8).map(Double.init))
        XCTAssertEqual(panels.last?.points.map(\.y), [0, 2, 5, 7, 1, 3, 4, 6].map { residuals[$0] })
        XCTAssertEqual(ties.dropFirst().first?.residualScatters?.first, panels.last)
        XCTAssertEqual(ties.last?.residualScatters?.first?.points.map(\.y), [1, 3, 0, 7, 6, 5, 2, 4].map { residuals[$0] })

        for project in [orderProject, tiesProject] {
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored.runs.map(\.minitabGraphs), project.runs.map(\.minitabGraphs))
        }

        let graphURI = "/commands/4/graphs/6/graph"
        let archive = try Archive(url: orderSource, accessMode: .read)
        var bytes = Data()
        _ = try archive.extract(XCTUnwrap(archive[graphURI + ".json"])) { bytes.append($0) }
        let json = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        let reference = graphURI + "/Graph/Graphsheets/0/Columns/0/WorksheetVarBody"
        XCTAssertTrue(json.contains(reference))
        let crossGraph = json.replacingOccurrences(of: reference, with: reference.replacingOccurrences(of: "/graphs/6/", with: "/graphs/5/"))
        let unsupported = MinitabProjectOutput.linkedGraph(graphURI, in: "commands/4") { _ in Data(crossGraph.utf8) }
        XCTAssertEqual(unsupported?.title, individual.last?.title)
        XCTAssertNil(unsupported?.residualScatters)
    }

    func testNativeDOEGraphsKeepSavedCoordinatesAndEditableMembers() throws {
        let source = try fixture("20261125-analysis-components/green-belt-normality/Portion_M-DoeOriginal.MPX")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Provide Portion_M-DoeOriginal.MPX.") }
        let original = try WorkbookReading.openProject(source)
        let title = "Residual Plots for Mean"
        let member = "commands/7/graphs/10/graph.json"
        let deviationTitle = "Residual Plots for StdDev"
        let deviationMember = "commands/3/graphs/6/graph.json"
        let meanParetoTitle = "Effects Pareto for Mean"
        let deviationParetoTitle = "Effects Pareto for StdDev"
        let designTitle = "Fractional Factorial Design"
        let designMember = "commands/1/groups/2/group.json"
        func graph(in project: SigmaProject, named name: String) throws -> MinitabProjectGraph {
            try XCTUnwrap(project.runs.flatMap { $0.minitabGraphs ?? [] }.first { $0.title == name })
        }
        let raw = try XCTUnwrap(original.runs.compactMap { $0.minitabGraphCommand?.members[member] }.first)
        let rawDeviation = try XCTUnwrap(original.runs.compactMap { $0.minitabGraphCommand?.members[deviationMember] }.first)
        let report = try graph(in: original, named: title)
        let chart = try XCTUnwrap(report.probabilityPlots?.first)
        XCTAssertEqual(chart.xAxis, "Residual")
        XCTAssertEqual(chart.points.count, 16)
        XCTAssertEqual(chart.fit.count, 229)
        XCTAssertEqual(try XCTUnwrap(chart.points.first?.x), -1.6843749999999886, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.points.first?.score), -1.2609771685397866, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.fit.last?.x), 3.541399210684949, accuracy: 1e-12)
        let panels = try XCTUnwrap(report.residualScatters)
        XCTAssertEqual(panels.map(\.xAxis), ["Fitted Value", "Observation Order"])
        XCTAssertEqual(panels.map(\.yAxis), ["Residual", "Residual"])
        XCTAssertEqual(panels.map(\.connected), [false, true])
        XCTAssertEqual(panels[0].points.count, 16)
        XCTAssertEqual(panels[0].points[0].x, 106.974375, accuracy: 1e-12)
        XCTAssertEqual(panels[0].points[9].y, 3.190624999999997, accuracy: 1e-12)
        XCTAssertEqual(panels[1].points.map(\.x), (1...16).map(Double.init))
        XCTAssertEqual(panels[1].points.map(\.y), panels[0].points.map(\.y))
        XCTAssertEqual(report.histograms?.first?.panels.first?.bins.map(\.count), [1, 1, 5, 3, 3, 2, 1])
        let deviation = try graph(in: original, named: deviationTitle)
        let deviationScatters = try XCTUnwrap(deviation.residualScatters)
        XCTAssertNil(deviation.probabilityPlots)
        XCTAssertEqual(deviationScatters.map(\.yAxis), ["Ln Residual", "Ln Residual"])
        XCTAssertEqual(deviationScatters.last?.points.map(\.x), (1...16).map(Double.init))
        XCTAssertEqual(try XCTUnwrap(deviationScatters.last?.points.first?.y), -0.010502411793900256, accuracy: 1e-12)
        XCTAssertEqual(deviation.histograms?.first?.panels.first?.bins.map(\.count), [4, 1, 1, 4, 1, 2, 3])
        let meanPareto = try graph(in: original, named: meanParetoTitle)
        let deviationPareto = try graph(in: original, named: deviationParetoTitle)
        let meanEffects = try XCTUnwrap(meanPareto.effectPareto)
        let deviationEffects = try XCTUnwrap(deviationPareto.effectPareto)
        XCTAssertEqual(meanEffects.terms.map(\.name), ["CE", "A", "E", "C"])
        XCTAssertEqual(deviationEffects.terms.map(\.name), ["CD", "B", "E", "D", "C"])
        XCTAssertEqual(meanEffects.terms.map(\.value), [9.207311463187319, 8.124429253525738, 6.355252864234539, 0.9394354753947067])
        XCTAssertEqual(deviationEffects.terms.map(\.value), [6.768340079055979, 5.913611352157902, 3.883873168344813, 1.7581421818567669, 0.02265364944580251])
        XCTAssertEqual(meanEffects.threshold, 2.200985160054576, accuracy: 1e-12)
        XCTAssertEqual(deviationEffects.threshold, 2.22813885197018, accuracy: 1e-12)
        XCTAssertEqual(meanPareto.tables?.first?.rows.first, [.text("A"), .text("KnifePosition")])
        XCTAssertEqual(meanEffects.subtitle, "(response is Mean, α = 0.05)")
        let design = try XCTUnwrap(original.runs.first { $0.title == designTitle })
        let expectedSummary: [[Cell]] = [
            [.text("Factors:"), .number(5), .text("Base Design:"), .text("5, 16"), .text("Resolution:"), .text("V")],
            [.text("Runs:"), .number(16), .text("Replicates:"), .number(1), .text("Fraction:"), .text("1/2")],
            [.text("Blocks:"), .number(1), .text("Center pts (total):"), .number(0), .missing, .missing]
        ]
        XCTAssertEqual(design.minitabTables?.map(\.title), ["Design Summary", "Alias Structure"])
        XCTAssertEqual(design.minitabTables?.first?.rows, expectedSummary)
        XCTAssertEqual(design.minitabTables?.last?.rows.count, 16)
        XCTAssertEqual(design.minitabTables?.last?.rows.first, [.text("I + ABCDE")])
        XCTAssertEqual(design.minitabTables?.last?.rows.last, [.text("DE + ABC")])
        XCTAssertEqual(design.minitabOutputText, ["Design Generators: E = ABCD"])
        XCTAssertNil(original.workbook.mpxExportLosses)
        for (path, count, last) in [(member, 5, "CE +\u{a0}ABD"), (deviationMember, 6, "CD +\u{a0}ABE")] {
            let analysis = try XCTUnwrap(original.runs.first { $0.minitabGraphCommand?.members[path] != nil })
            let tables = try XCTUnwrap(analysis.minitabTables)
            let mapping = try XCTUnwrap(tables.first { $0.title == "Alias Structure" })
            XCTAssertEqual(mapping.headers, ["Factor", "Name"])
            XCTAssertEqual(mapping.rows.count, 5)
            XCTAssertEqual(mapping.rows.first, [.text("A"), .text("KnifePosition")])
            XCTAssertEqual(tables.last?.headers, ["Aliases"])
            XCTAssertEqual(tables.last?.rows.count, count)
            XCTAssertEqual(tables.last?.rows.last, [.text(last)])
        }
        let designDocument = try XCTUnwrap(design.minitabGraphCommand?.members[designMember])
        var olderProject = original
        let index = try XCTUnwrap(olderProject.runs.firstIndex { $0.minitabGraphCommand?.members[member] != nil })
        olderProject.runs[index].minitabGraphs = [MinitabProjectGraph(title: title)]
        olderProject.runs[index].minitabTables?.removeLast(2)
        olderProject.runs[index].minitabGraphCommand?.previewVersion = 22
        let restored = try SigmaProject.decode(olderProject.encode())
        XCTAssertEqual(try graph(in: restored, named: title), report)
        XCTAssertEqual(try graph(in: restored, named: deviationTitle), deviation)
        XCTAssertEqual(restored.runs[index].minitabTables, original.runs[index].minitabTables)
        XCTAssertEqual(try SigmaProject.decode(restored.encode()).runs[index].minitabTables, original.runs[index].minitabTables)
        XCTAssertEqual(try graph(in: restored, named: meanParetoTitle), meanPareto)
        XCTAssertEqual(restored.runs.first { $0.title == designTitle }?.minitabTables, design.minitabTables)
        try MinitabProjectWriting.validateExport(restored)
        let sourceSheet = try XCTUnwrap(restored.workbook.sheets.first)
        var worksheet = Worksheet(id: sourceSheet.id, name: sourceSheet.name,
                                  rowCount: sourceSheet.rowCount, columns: sourceSheet.columns)
        worksheet.minitabIdentity = sourceSheet.minitabIdentity
        worksheet.dataRevision = sourceSheet.dataRevision
        worksheet.factorialLayout = try XCTUnwrap(sourceSheet.factorialLayout)
        let runs = restored.runs.filter { run in
            run.minitabGraphCommand?.members[member] != nil || run.minitabGraphCommand?.members[deviationMember] != nil
                || run.minitabGraphCommand?.members[designMember] != nil
        }
        let chartProject = SigmaProject(workbook: Workbook(name: "Portion_M", sheets: [worksheet]),
                                        runs: runs)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let exported = scratch.appendingPathComponent("Portion_M.mpx")
        let exportedBytes = try MinitabProjectWriting.encode(chartProject)
        try exportedBytes.write(to: exported)
        let reopened = try WorkbookReading.openProject(exported)
        XCTAssertEqual(try graph(in: reopened, named: title), report)
        XCTAssertEqual(try graph(in: reopened, named: deviationTitle), deviation)
        XCTAssertEqual(try graph(in: reopened, named: meanParetoTitle), meanPareto)
        XCTAssertEqual(try graph(in: reopened, named: deviationParetoTitle), deviationPareto)
        let savedDesign = try XCTUnwrap(reopened.runs.first { $0.title == designTitle })
        XCTAssertEqual(savedDesign.minitabTables, design.minitabTables)
        XCTAssertEqual(savedDesign.minitabOutputText, design.minitabOutputText)
        XCTAssertEqual(savedDesign.minitabGraphCommand?.members[designMember], designDocument)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), worksheet.columns.map(\.values))
        XCTAssertEqual(reopened.workbook.sheets.first?.factorialLayout, worksheet.factorialLayout)
        XCTAssertEqual(reopened.runs.compactMap { $0.minitabGraphCommand?.members[member] }.first, raw)
        XCTAssertEqual(reopened.runs.compactMap { $0.minitabGraphCommand?.members[deviationMember] }.first, rawDeviation)
        for path in ["commands/7/graphs/9/graph.json", "commands/3/graphs/5/graph.json"] {
            let expected = try XCTUnwrap(original.runs.compactMap { $0.minitabGraphCommand?.members[path] }.first)
            XCTAssertEqual(reopened.runs.compactMap { $0.minitabGraphCommand?.members[path] }.first, expected)
        }
    }

    private func checkFactorialWorksheetExport(_ project: SigmaProject, replacing response: String,
                                               keeping other: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try SessionCommands.execute(#"WSAVE "Check.MWX"."#, workbook: project.workbook,
                                                 sheetID: sheet.id, availableModels: project.runs, execDirectory: folder)
        XCTAssertNil(result.issue, file: file, line: line)
        let export = try XCTUnwrap(result.worksheetExports.first)
        XCTAssertTrue(export.compatibilityWarning?.contains("факторн") == true, file: file, line: line)
        try export.data.write(to: export.destination)
        let reopened = try WorkbookReading.openProject(export.destination)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values), file: file, line: line)
        let responses = reopened.runs.compactMap { $0.factorialPredictionModel?.responseColumnID }
        XCTAssertEqual(responses, [other], file: file, line: line)

        let original = try XCTUnwrap(project.runs.first { $0.storedFactorialRegression?.responseColumnID == response })
        let latest = try XCTUnwrap(project.runs.last { $0.factorialAnalysis != nil && $0.factorialPredictionModel?.responseColumnID == response })
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored.runs.last { $0.id == latest.id }?.factorialPredictionModel, latest.factorialPredictionModel)
        let resaved = try MinitabWorksheetWriting.fileContents(sheet, runs: [latest, original], manualFormulas: false)
        XCTAssertNil(resaved.compatibilityWarning, file: file, line: line)
        try resaved.data.write(to: export.destination)
        let fresh = try WorkbookReading.openProject(export.destination)
        XCTAssertEqual(fresh.runs.compactMap { $0.factorialPredictionModel?.responseColumnID }, [response], file: file, line: line)
    }

    func testNativeDispersionWeightsFeedFactorialLocationModel() throws {
        struct Reference: Decodable {
            let weights: [Double]
            let coefficients: [Double]
            let fitted: [Double]
            let MSE: Double
        }
        let source = try fixture("20261125-analysis-components/green-belt-normality/Portion_M-DoeOriginal.MPX")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Provide Portion_M-DoeOriginal.MPX.") }
        let project = try WorkbookReading.openProject(source)
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf:
            source.deletingLastPathComponent().appendingPathComponent("Portion_M-VFACTORIAL-Weights-Reference.json")))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let execution = try SessionCommands.execute("""
            VFACTORIAL;
              RESPONSE C30;
              FACTORS C5 C6 C7 C8 C9;
              TERMS C6 C7 C8 C9 C7*C8;
              LEVELS "Shallow" "Deep" 0.75 1.25 8 12 15 30 3 4;
              SWEIGHTS C34.
            FFACTORIAL;
              RESPONSE C32;
              FACTOR C5 C6 C7 C8 C9;
              TERMS C5 C7 C9 C7*C9;
              LEVELS "Shallow" "Deep" 0.75 1.25 8 12 15 30 3 4;
              WEIGHTS C34;
              FITS C35.
            """, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.reports.count, 2)
        let output = execution.workbook.sheets[0]
        let updated = SigmaProject(workbook: execution.workbook, runs: project.runs + execution.reports)
        try checkFactorialWorksheetExport(updated, replacing: "C32", keeping: "C30")
        for (id, expected) in [("C34", reference.weights), ("C35", reference.fitted)] {
            let column = try XCTUnwrap(output.columns.first { $0.id == id })
            XCTAssertEqual(column.values.count, expected.count)
            for (stored, value) in zip(column.numbers, expected) {
                XCTAssertEqual(try XCTUnwrap(stored), value, accuracy: 1e-10)
            }
        }
        let fit = try XCTUnwrap(execution.reports.last?.factorialAnalysis?.fit)
        XCTAssertEqual(fit.s * fit.s, reference.MSE, accuracy: 1e-12)
        XCTAssertEqual(fit.coefficients.count, reference.coefficients.count)
        for (coefficient, expected) in zip(fit.coefficients, reference.coefficients) {
            XCTAssertEqual(coefficient.estimate, expected, accuracy: 1e-10)
        }
    }

    func testVariabilityWeightsCoverReplicatesAndAdjustedRepeatMeans() throws {
        let a = [-1.0, -1, 1, 1], b = [-1.0, 1, -1, 1], deviations = [1.0, 2, 3, 4]
        let means = [10.0, 20, 30, 40]
        let shifted = [12.0, 24, 36, 48]
        let scale = sqrt(2.0)
        let low: [Double] = zip(means, deviations).map { $0.0 - $0.1 / scale }
        let high: [Double] = zip(means, deviations).map { $0.0 + $0.1 / scale }
        let observations = low + high
        let arrays: [[Double]] = [a + a, b + b, deviations + deviations, [4.0, 4, 4, 4, 8, 8, 8, 8], means + shifted, observations]
        var columns = arrays.enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: "C\(index + 1)", kind: .numeric, values: values.map(Cell.number))
        }
        let covariate = [0.0, 0, 0, 0, 1, -1, 1, -1]
        columns.append(.init(id: "C13", name: "Temp", kind: .numeric, values: covariate.map(Cell.number)))
        var sheet = Worksheet(id: 0, name: "Replicated repeats", rowCount: 8, columns: columns)
        sheet.factorialLayout = .init(factors: ["C1", "C2"], coded: false, levels: [:])
        let workbook = Workbook(name: "Replicated repeats", sheets: [sheet])
        let run = try SessionCommands.execute("""
            VPREPROCESS;
              REPLICATES;
              RESPONSE C6;
              STDEV C7;
              COUNT C8.
            VFACTORIAL;
              RESPONSE C7;
              FACTOR C1 C2;
              TERMS C1 C2 C1*C2;
              SWEIGHTS C9.
            VFACTORIAL;
              RESPONSE C3;
              COUNT C4;
              FACTOR C1 C2;
              TERMS C1 C2 C1*C2;
              SADJUSTED C10;
              RMEANS C5.
            VFACTORIAL;
              RESPONSE C3;
              COUNT C4;
              FACTOR C1 C2;
              TERMS C1 C2 C1*C2;
              SADJUSTED C11;
              RMEANS C5;
              ACOVARIATES C13.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        let output = run.workbook.sheets[0]
        let replicateWeights = try XCTUnwrap(output.columns.first { $0.id == "C9" })
        let adjustedWeights = try XCTUnwrap(output.columns.first { $0.id == "C10" })
        let covariateWeights = try XCTUnwrap(output.columns.first { $0.id == "C11" })
        let adjustedBetween = (58.0 - 4.21875) / 3
        for index in 0..<8 {
            let sd = deviations[index % 4]
            let n = index < 4 ? 4.0 : 8.0
            XCTAssertEqual(try XCTUnwrap(replicateWeights.numbers[index]), 1 / (sd * sd), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(adjustedWeights.numbers[index]), 1 / (13.59375 + sd * sd / n), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(covariateWeights.numbers[index]), 1 / (adjustedBetween + sd * sd / n), accuracy: 1e-12)
        }
    }

    func testNativeVariabilityPreprocessingReplaysMinitabWorksheets() throws {
        let source = try fixture("20261125-analysis-components/green-belt-normality/Portion_M-DoeOriginal.MPX")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Provide Portion_M-DoeOriginal.MPX.") }
        let original = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let command = """
            VPREPROCESS;
              REPEATS;
              RESPONSE C10-C29;
              STDEV C34;
              COUNT C35;
              RMEAN C36.
            """
        let prepared = try SessionCommands.execute(command, workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNil(prepared.issue)
        XCTAssertTrue(prepared.reports.isEmpty)
        let output = prepared.workbook.sheets[0]
        XCTAssertEqual(Array(output.columns.prefix(sheet.columns.count)), sheet.columns)
        for (source, destination) in [("C30", "C34"), ("C31", "C35"), ("C32", "C36")] {
            let saved = try XCTUnwrap(sheet.columns.first { $0.id == source })
            let calculated = try XCTUnwrap(output.columns.first { $0.id == destination })
            for (expected, value) in zip(saved.numbers, calculated.numbers) {
                XCTAssertEqual(try XCTUnwrap(value), try XCTUnwrap(expected), accuracy: 1e-12)
            }
        }
        let draft = SigmaProject(workbook: prepared.workbook, runs: original.runs)
        let bytes = try MinitabProjectWriting.encode(draft)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let path = scratch.appendingPathComponent("Portion-preprocessed.mpx")
        try bytes.write(to: path, options: .atomic)
        let reopened = try WorkbookReading.openProject(path)
        let analyzed = try SessionCommands.execute("""
            VFACTORIAL;
              RESPONSE C34;
              FACTORS C5 C6 C7 C8 C9;
              TERMS C6 C7 C8 C9 C7*C8;
              LEVELS "Shallow" "Deep" 0.75 1.25 8 12 15 30 3 4.
            """, workbook: reopened.workbook, sheetID: sheet.id)
        XCTAssertNil(analyzed.issue)
        let result = try XCTUnwrap(analyzed.reports.last?.factorialAnalysis)
        XCTAssertEqual(result.fit.observations.count, 16)
        XCTAssertEqual(result.fit.s * result.fit.s, 0.7557068334155737, accuracy: 1e-12)

        let insulation = try fixture("20261125-analysis-components/two-level-factorial-design/InsulationStrength.MWX")
        guard FileManager.default.fileExists(atPath: insulation.path) else { throw XCTSkip("Provide InsulationStrength.MWX.") }
        let input = try WorkbookReading.openProject(insulation)
        let inputID = try XCTUnwrap(input.workbook.sheets.first?.id)
        let registered = try SessionCommands.execute("""
            VPREPROCESS;
              DEFINE C15;
              COUNT 6.
            """, workbook: input.workbook, sheetID: inputID)
        XCTAssertNil(registered.issue)
        XCTAssertTrue(registered.reports.isEmpty)
        XCTAssertEqual(registered.workbook.sheets[0].columns, input.workbook.sheets[0].columns)
        let saved = try SigmaProject.decode(SigmaProject(workbook: registered.workbook).encode())
        let fit = try SessionCommands.execute("""
            VFACTORIAL;
              RESPONSE C15;
              FACTORS C5-C8;
              TERMS C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8.
            """, workbook: saved.workbook, sheetID: inputID)
        XCTAssertNil(fit.issue)
        let insulationFit = try XCTUnwrap(fit.reports.last?.factorialAnalysis)
        XCTAssertEqual(insulationFit.fit.observations.count, 16)
        XCTAssertEqual(insulationFit.fit.rSquared, 0.9775, accuracy: 0.0001)

        var changed = original.workbook
        for index in 11...29 { try changed.sheets[0].editCell(row: 0, columnID: "C\(index)", text: "*") }
        let partial = try SessionCommands.execute(command + "\n" + """
            VFACTORIAL;
              RESPONSE C34;
              FACTORS C5 C6 C7 C8 C9;
              TERMS C6 C7 C8 C9 C7*C8;
              LEVELS "Shallow" "Deep" 0.75 1.25 8 12 15 30 3 4.
            """, workbook: changed, sheetID: sheet.id)
        XCTAssertNil(partial.issue)
        XCTAssertEqual(partial.workbook.sheets[0].columns.first { $0.id == "C34" }?.values.first, Cell.missing)
        XCTAssertEqual(partial.workbook.sheets[0].columns.first { $0.id == "C35" }?.values.first, .number(1))
        XCTAssertEqual(partial.reports.last?.factorialAnalysis?.fit.observations.count, 15)
    }

    func testVariabilityPreprocessingGroupsReplicatesWithinBlocks() throws {
        let a: [Cell] = [.text("Low"), .text("Low"), .text("High"), .text("High")]
        let b: [Cell] = [.number(0), .number(0), .number(1), .number(0)]
        let blocks: [Cell] = [.number(1), .number(2), .number(1), .number(1)]
        let shifts = [-1.0, 0.0, 1.0]
        let covariate: [Cell] = shifts.flatMap { Array(repeating: .number($0), count: 4) }
        let residuals = [-1.0, 2.0, -1.0]
        let measured = shifts.indices.flatMap { run in
            (0..<4).map { group in Double(group * 10) + 2 * shifts[run] + residuals[run] }
        }
        let columns: [Column] = [
            .init(id: "C1", name: "A", kind: .text, values: a + a + a),
            .init(id: "C2", name: "B", kind: .numeric, values: b + b + b),
            .init(id: "C3", name: "Blocks", kind: .numeric, values: blocks + blocks + blocks),
            .init(id: "C4", name: "Temp", kind: .numeric, values: covariate),
            .init(id: "C5", name: "Yield", kind: .numeric, values: measured.map(Cell.number)),
            .init(id: "C6", name: "Strength", kind: .numeric, values: measured.map { .number(2 * $0) })
        ]
        var sheet = Worksheet(id: 0, name: "Replicates", rowCount: 12, columns: columns)
        sheet.factorialLayout = .init(factors: ["C1", "C2"], block: "C3", coded: false, levels: [:])
        let workbook = Workbook(name: "Replicates", sheets: [sheet])
        let command = """
            VPREPROCESS;
              REPLICATES;
              RESPONSE C5 C6;
              STDEV C7 C8;
              COUNT C9 C10;
              COVARIATES C4.
            """
        for (text, expected) in [(command, sqrt(3.0)),
                                 (command.replacingOccurrences(of: "C10;\n  COVARIATES C4.", with: "C10."), sqrt(7.0))] {
            let result = try SessionCommands.execute(text, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            XCTAssertTrue(result.reports.isEmpty)
            let columns = result.workbook.sheets[0].columns
            for (id, scale) in [("C7", 1.0), ("C8", 2.0)] {
                let deviations = try XCTUnwrap(columns.first { $0.id == id })
                for row in 0..<4 { XCTAssertEqual(try XCTUnwrap(deviations.numbers[row]), scale * expected, accuracy: 1e-12) }
                XCTAssertTrue(deviations.values.dropFirst(4).allSatisfy { $0 == .missing })
            }
            for id in ["C9", "C10"] {
                let counts = try XCTUnwrap(columns.first { $0.id == id })
                XCTAssertEqual(Array(counts.values.prefix(4)), Array(repeating: .number(3), count: 4))
                XCTAssertTrue(counts.values.dropFirst(4).allSatisfy { $0 == .missing })
            }
        }
    }

    func testNativeVariabilityMaximumLikelihood() throws {
        struct Reference: Decodable {
            struct Fit: Decodable {
                let coefficients: [Double]
                let coefficientStandardErrors: [Double]
                let fittedStandardDeviations: [Double]
                let confidenceIntervals: [[Double]]
            }
            let asRecorded: Fit
            let modifiedCase: Fit
        }
        let source = try fixture("20261125-analysis-components/green-belt-normality/Portion_M-DoeOriginal.MPX")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Provide Portion_M-DoeOriginal.MPX.") }
        let sample = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(sample.workbook.sheets.first)
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf:
            source.deletingLastPathComponent().appendingPathComponent("Portion_M-VFACTORIAL-MLE-Reference.json")))
        let command = """
            VFACTORIAL;
              RESPONSE C30;
              COUNT C31;
              FACTORS C5 C6 C7 C8 C9;
              TERMS C6 C7 C8 C9 C7*C8;
              LEVELS "Shallow" "Deep" 0.75 1.25 8 12 15 30 3 4;
              CTPT C3;
              MLE;
              LFITS C34;
              BFITS C35;
              LRESIDUALS C36;
              RRESIDUALS C37;
              HI C38.
            """
        var changed = sample.workbook
        try changed.sheets[0].editCell(row: 0, columnID: "C30", text: "0")
        try changed.sheets[0].editCell(row: 1, columnID: "C31", text: "10")
        for (workbook, expected) in [(sample.workbook, reference.asRecorded), (changed, reference.modifiedCase)] {
            let execution = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(execution.issue)
            let report = try XCTUnwrap(execution.reports.last)
            let result = try XCTUnwrap(report.factorialAnalysis)
            if workbook.sheets[0].dataRevision == sheet.dataRevision {
                let updated = SigmaProject(workbook: execution.workbook, runs: sample.runs + execution.reports)
                try checkFactorialWorksheetExport(updated, replacing: "C30", keeping: "C32")
                let file = try MinitabProjectWriting.fileContents(updated)
                XCTAssertTrue(file.compatibilityWarning?.contains("факторн") == true)
            }
            XCTAssertTrue(result.anova.isEmpty)
            XCTAssertEqual(result.fit.coefficients.count, 6)
            for (index, coefficient) in result.fit.coefficients.enumerated() {
                XCTAssertEqual(coefficient.estimate, expected.coefficients[index], accuracy: 1e-9)
                XCTAssertEqual(coefficient.standardError, expected.coefficientStandardErrors[index], accuracy: 1e-12)
                let z = coefficient.estimate / coefficient.standardError
                XCTAssertEqual(try XCTUnwrap(coefficient.p), erfc(abs(z) / sqrt(2)), accuracy: 1e-12)
            }
            let project = SigmaProject(workbook: execution.workbook, runs: [report])
            let reopened = try SigmaProject.decode(project.encode())
            let fit = try XCTUnwrap(reopened.runs.first?.predictionFit)
            let forecast = try fit.predict(in: sheet, columns: fit.predictors.map(\.id))
            XCTAssertFalse(forecast.hasPredictionIntervals)
            XCTAssertEqual(forecast.fittedCount, 16)
            for (index, forecast) in forecast.rows.enumerated() {
                let estimate = try XCTUnwrap(forecast.estimate)
                XCTAssertEqual(estimate.fit, expected.fittedStandardDeviations[index], accuracy: 1e-9)
                XCTAssertEqual(try XCTUnwrap(estimate.lower), expected.confidenceIntervals[index][0], accuracy: 1e-9)
                XCTAssertEqual(try XCTUnwrap(estimate.upper), expected.confidenceIntervals[index][1], accuracy: 1e-9)
                XCTAssertEqual(try XCTUnwrap(execution.workbook.sheets[0].columns.first { $0.id == "C35" }?.numbers[index] ?? nil),
                               estimate.fit, accuracy: 1e-9)
            }
        }
        let withZero = try SessionCommands.execute(command, workbook: changed, sheetID: sheet.id)
        let output = withZero.workbook.sheets[0].columns
        XCTAssertEqual(output.first { $0.id == "C36" }?.values.first, Cell.missing)
        XCTAssertEqual(output.first { $0.id == "C37" }?.values.first, Cell.number(0))
        XCTAssertGreaterThan(try XCTUnwrap(output.first { $0.id == "C38" }?.numbers.first ?? nil), 0)
        let leastSquares = try SessionCommands.execute(command.replacingOccurrences(of: "MLE;", with: ""),
                                                        workbook: changed, sheetID: sheet.id)
        XCTAssertNotNil(leastSquares.issue)
    }

    func testNativeVariabilityRefitMatchesMinitabPortionModel() throws {
        let source = try fixture("20261125-analysis-components/green-belt-normality/Portion_M-DoeOriginal.MPX")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Provide Portion_M-DoeOriginal.MPX.") }
        let original = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let saved = try XCTUnwrap(original.runs.first { $0.storedFactorialRegression?.response == "StdDev" }?.predictionFit)
        let expected = try saved.predict(in: sheet, columns: saved.predictors.map(\.id))
        let command = """
            VFACTORIAL;
              RESPONSE C30;
              COUNT 'Count';
              FACTORS C5 C6 C7 C8 C9;
              TERMS C6 C7 C8 C9 C7*C8;
              CONFIDENCE 95;
              ITYPE 0;
              INUNIT 1;
              LEVELS "Shallow" "Deep" 0.75 1.25 8 12 15 30 3 4;
              CTPT C3;
              GPARETO;
              GMODEL;
              RTYPE 2;
              GFOURPACK C2;
              NODEFAULT;
              TSIMPLE;
              TMETHOD;
              TANOVA;
              TSUMMARY;
              TCOEFFICIENT;
              NOFULL;
              TEQUATION;
              TDIAGNOSTICS 0;
              TALIAS;
              LFITS C34;
              BFITS C35;
              LRESIDUALS C36;
              RRESIDUALS C37.
            """
        let execution = try SessionCommands.execute(command, workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.last)
        let result = try XCTUnwrap(report.factorialAnalysis)
        XCTAssertEqual(result.fit.errorDF, 10)
        XCTAssertEqual(result.fit.s * result.fit.s, 0.7557068334155737, accuracy: 1e-12)
        let estimates = [1.6441498431933133, 0.21408963975106693, 0.0008201268835715866,
                         0.06364977404332127, -0.14060731386183487, -0.24503326359265132]
        XCTAssertEqual(result.fit.coefficients.count, estimates.count)
        for (coefficient, expected) in zip(result.fit.coefficients, estimates) {
            XCTAssertEqual(coefficient.estimate, expected, accuracy: 1e-12)
            XCTAssertEqual(coefficient.standardError, 0.03620285930236939, accuracy: 1e-12)
        }
        let project = SigmaProject(workbook: execution.workbook, runs: [report])
        let restored = try SigmaProject.decode(project.encode())
        let model = try XCTUnwrap(restored.runs.first?.predictionFit)
        let actual = try model.predict(in: sheet, columns: model.predictors.map(\.id))
        XCTAssertFalse(actual.hasPredictionIntervals)
        XCTAssertEqual(actual.fittedCount, 16)
        let output = execution.workbook.sheets[0]
        let response = try XCTUnwrap(sheet.columns.first { $0.id == "C30" })
        for (index, pair) in zip(actual.rows, expected.rows).enumerated() {
            let (row, reference) = pair
            let value = try XCTUnwrap(row.estimate)
            let archived = try XCTUnwrap(reference.estimate)
            XCTAssertEqual(value.fit, archived.fit, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(value.lower), try XCTUnwrap(archived.lower), accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(value.upper), try XCTUnwrap(archived.upper), accuracy: 1e-10)
            let logged = try XCTUnwrap(value.modelScale?.value)
            for (column, value) in [("C34", logged), ("C35", value.fit),
                                    ("C36", log(try XCTUnwrap(response.numbers[index])) - logged),
                                    ("C37", try XCTUnwrap(response.numbers[index]) / value.fit)] {
                XCTAssertEqual(try XCTUnwrap(output.columns.first { $0.id == column }?.numbers[index] ?? nil),
                               value, accuracy: 1e-12)
            }
        }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let exchange = scratch.appendingPathComponent("Portion_M-Refitted.mpx")
        let full = SigmaProject(workbook: execution.workbook, runs: original.runs + [report])
        let bytes = try MinitabProjectWriting.encode(full)
        try bytes.write(to: exchange, options: .atomic)
        let archive = try WorkbookReading.Zip(bytes, malformed: WorkbookReading.archiveError)
        let metadata = try JSONSerialization.jsonObject(with: archive.contents(at: "project_metadata_20.json")) as? [String: Any]
        let registry = try XCTUnwrap(metadata?["Models"] as? [String: Any])
        let families = try XCTUnwrap(registry["Items"] as? [[String: Any]])
        let variability = try XCTUnwrap(families.first { $0["Type"] as? String == "VariabilityFactorial" }?["Items"] as? [[String: Any]])
        XCTAssertEqual(variability.count, 1)
        let member = try XCTUnwrap(variability.first?["Data"] as? String)
        let json = try JSONSerialization.jsonObject(with: archive.contents(at: WorkbookReading.archiveKey(member + ".json"))) as? [String: Any]
        let contents = try XCTUnwrap(json?["Model"] as? [String: Any])
        let modelMetadata = try XCTUnwrap(contents["metadata"] as? [String: Any])
        XCTAssertEqual(modelMetadata["command_id"] as? String, report.id.uuidString.lowercased())
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertNil(reopened.workbook.sheets[0].unimportedModelCount)
        XCTAssertNotNil(reopened.workbook.minitabDOEModelRegistry)
        let preservedMean = "models/25/FractionalFactorial9/26/.json"
        XCTAssertEqual(reopened.workbook.minitabDOEModelRegistry?.members[preservedMean],
                       original.workbook.minitabDOEModelRegistry?.members[preservedMean])
        XCTAssertTrue(reopened.runs.contains { $0.title == report.title && $0.factorialAnalysis == result })
        let importedFit = try XCTUnwrap(reopened.runs.first { $0.storedFactorialRegression?.response == "StdDev" }?.predictionFit)
        let predictions = try importedFit.predict(in: reopened.workbook.sheets[0], columns: importedFit.predictors.map(\.id))
        XCTAssertFalse(predictions.hasPredictionIntervals)
        XCTAssertEqual(predictions.fittedCount, 16)
        for (new, prior) in zip(predictions.rows, actual.rows) {
            let a = try XCTUnwrap(new.estimate)
            let b = try XCTUnwrap(prior.estimate)
            XCTAssertEqual(a.fit, b.fit, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(a.lower), try XCTUnwrap(b.lower), accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(a.upper), try XCTUnwrap(b.upper), accuracy: 1e-10)
        }

        XCTAssertEqual(reopened.workbook.sheets[0].columns.map(\.values), output.columns.map(\.values))
        let again = scratch.appendingPathComponent("Portion_M-Refitted-Again.mpx")
        try MinitabProjectWriting.encode(reopened).write(to: again, options: .atomic)
        let secondOpen = try WorkbookReading.openProject(again)
        XCTAssertEqual(secondOpen.workbook.minitabDOEModelRegistry, reopened.workbook.minitabDOEModelRegistry)
        XCTAssertEqual(secondOpen.runs.map(\.title).sorted(), reopened.runs.map(\.title).sorted())

        var standalone = project
        standalone.workbook.minitabDOEModelRegistry = nil
        let standaloneURL = scratch.appendingPathComponent("Portion_M-Standalone.mpx")
        try MinitabProjectWriting.encode(standalone).write(to: standaloneURL, options: .atomic)
        let standaloneOpen = try WorkbookReading.openProject(standaloneURL)
        XCTAssertEqual(standaloneOpen.workbook.minitabDOEModelRegistry?.members.count, 1)
        XCTAssertNotNil(standaloneOpen.runs.first { $0.storedFactorialRegression?.response == "StdDev" })

        let scalarCommand = command.replacingOccurrences(of: "COUNT 'Count'", with: "COUNT 20")
            .replacingOccurrences(of: "ITYPE 0", with: "ITYPE -1")
        let scalar = try SessionCommands.execute(scalarCommand, workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNil(scalar.issue)
        let scalarModel = try XCTUnwrap(scalar.reports.last?.predictionFit)
        let lowerOnly = try scalarModel.predict(in: sheet, columns: scalarModel.predictors.map(\.id))
        let first = try XCTUnwrap(lowerOnly.rows.first?.estimate)
        XCTAssertEqual(first.fit, 4.015268240027074, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(first.lower), exp(log(first.fit) - 1.81246112281168 * first.standardError), accuracy: 1e-10)
        XCTAssertNil(first.upper)
        let invalid = try SessionCommands.execute(command.replacingOccurrences(of: "COUNT 'Count'", with: "COUNT 1"),
                                                  workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook.sheets[0].columns, sheet.columns)
    }

    func testNativeVariabilityModelMatchesSavedLogFitsAndSurvivesExport() throws {
        let source = try fixture("20261125-analysis-components/green-belt-normality/Portion_M-DoeOriginal.MPX")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("Provide Portion_M-DoeOriginal.MPX.") }
        let original = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let graph = try XCTUnwrap(original.runs.flatMap { $0.minitabGraphs ?? [] }.first { $0.title == "Residual Plots for StdDev" })
        let expected = try XCTUnwrap(graph.residualScatters?.last?.points)
        func storedModel(in document: SigmaProject) throws -> AnalysisRun {
            try XCTUnwrap(document.runs.first { $0.storedFactorialRegression?.response == "StdDev" })
        }
        let run = try storedModel(in: original)
        let fit = try XCTUnwrap(run.predictionFit)
        let report = try fit.predict(in: sheet, columns: fit.predictors.map(\.id))
        XCTAssertEqual(report.fittedCount, 16)
        XCTAssertFalse(report.hasPredictionIntervals)
        XCTAssertFalse(report.displayStatistics.contains(.originalPrediction))
        let response = try XCTUnwrap(sheet.columns.first { $0.name == "StdDev" })
        for (index, row) in report.rows.enumerated() {
            let estimate = try XCTUnwrap(row.estimate)
            let logFit = try XCTUnwrap(estimate.modelScale?.value)
            let measured = try XCTUnwrap(response.numbers[index])
            XCTAssertEqual(logFit, log(measured) - expected[index].y, accuracy: 1e-12)
            XCTAssertEqual(estimate.fit, exp(logFit), accuracy: 1e-12)
            XCTAssertEqual(estimate.standardError, sqrt(6) * 0.03620285930236939, accuracy: 1e-12)
            let margin = 2.22813885197018 * estimate.standardError
            XCTAssertEqual(try XCTUnwrap(estimate.lower), exp(logFit - margin), accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(estimate.upper), exp(logFit + margin), accuracy: 1e-10)
            XCTAssertNil(estimate.predictionLower)
            XCTAssertNil(estimate.predictionUpper)
        }
        XCTAssertNil(sheet.unimportedModelCount)
        let records = try XCTUnwrap(original.workbook.minitabDOEModelRegistry)
        XCTAssertEqual(Set(records.members.keys), ["models/22/VariabilityFactorial9/23/.json", "models/25/FractionalFactorial9/26/.json"])
        let originalZip = try WorkbookReading.Zip(Data(contentsOf: source), malformed: WorkbookReading.archiveError)
        for (path, expected) in records.members { XCTAssertEqual(try originalZip.contents(at: path), expected) }
        let native = try SigmaProject.decode(original.encode())
        let roundTrip = try storedModel(in: native)
        XCTAssertEqual(roundTrip.storedFactorialRegression, run.storedFactorialRegression)
        XCTAssertEqual(native.workbook.minitabDOEModelRegistry, records)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let exported = scratch.appendingPathComponent("Portion_M.mpx")
        try MinitabProjectWriting.encode(native).write(to: exported)
        let restored = try WorkbookReading.openProject(exported)
        XCTAssertEqual(try storedModel(in: restored).storedFactorialRegression, run.storedFactorialRegression)
        XCTAssertEqual(restored.workbook.minitabDOEModelRegistry, records)
        XCTAssertEqual(restored.runs.map(\.title).sorted(), original.runs.map(\.title).sorted())
        XCTAssertEqual(restored.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
        let forecast = try SessionCommands.execute("""
            PREDICT C30;
              KPREDICTORS 0.75 12 30 3;
              PFITS C34;
              BPFITS C35.
            """, workbook: restored.workbook, sheetID: sheet.id, availableModels: restored.runs)
        XCTAssertNil(forecast.issue)
        let columns = forecast.workbook.sheets[0].columns
        XCTAssertEqual(try XCTUnwrap(columns.first { $0.id == "C34" }?.numbers.first ?? nil), 1.3901041546383228, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(columns.first { $0.id == "C35" }?.numbers.first ?? nil), 4.015268240027074, accuracy: 1e-12)
        var changed = native
        try changed.workbook.sheets[0].editCell(row: 0, columnID: "C6", text: "1,25")
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(changed))
    }

    func testProjectImportAndNativeRoundTrip() throws {
        let url = try fixture("Reports.MPX")
        let before = try Data(contentsOf: url)
        let workbook = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        XCTAssertEqual(sheet.rowCount, 319)
        XCTAssertEqual(sheet.columns.count, 6)
        XCTAssertEqual(sheet.columns[0].levelOrder, ["Central", "Eastern", "Western"].map(Cell.text))
        XCTAssertEqual(sheet.columns[4].levelOrder, ["Back order", "Late", "On time"].map(Cell.text))
        XCTAssertEqual(sheet.columns[2].kind, .dateSerial)
        XCTAssertEqual(sheet.columns[2].dateDisplay, .dateTime)
        XCTAssertEqual(sheet.columns[1].displayText(for: sheet.columns[1].values[0]), "3/4 8:34")
        XCTAssertEqual(sheet.columns[2].displayText(for: sheet.columns[2].values[0]), "3/8 15:21")
        XCTAssertEqual(workbook.savedCommands, 2)
        XCTAssertEqual(workbook.historyEntries, 20)
        XCTAssertTrue(workbook.unhandled.contains(where: { $0.contains("graph") }))
        var project = try WorkbookReading.openProject(url)
        XCTAssertEqual(project.workbook.minitabHistory?.count, 20)
        XCTAssertEqual(project.workbook.minitabHistory?.first, #"NAME c1 "Center""#)
        XCTAssertEqual(project.workbook.minitabHistory?[18], "Describe C4;\nBy C1 C5;\nMean;\nSEMean;\nStDeviation;\nMinimum;\nMaximum;\nCount.")
        let histogram = try XCTUnwrap(project.runs.first)
        XCTAssertEqual(histogram.minitabGraphs?.map(\.title), ["Histogram of Days"])
        let rendered = try XCTUnwrap(histogram.minitabGraphs?.first?.histograms?.first)
        XCTAssertEqual(rendered.xAxis, "Days")
        XCTAssertEqual(rendered.yAxis, "Frequency")
        XCTAssertEqual(rendered.panels.map(\.label), ["Central", "Eastern", "Western"])
        XCTAssertEqual(rendered.panels.map { $0.bins.reduce(0) { $0 + $1.count } }, [99, 101, 102])
        XCTAssertEqual(rendered.panels.first?.bins.map(\.count), [0, 3, 8, 7, 9, 14, 18, 13, 11, 5, 7, 3, 1, 0])
        XCTAssertEqual(rendered.panels.first?.bins.first?.lower, 0.75)
        XCTAssertEqual(rendered.panels.last?.bins.last?.upper, 7.75)
        XCTAssertEqual(rendered.panels.map { $0.fit.count }, [241, 241, 241])
        XCTAssertEqual(try XCTUnwrap(rendered.panels.first?.fit.first?.x), -0.7756427477937682, accuracy: 1e-12)
        let graph = try XCTUnwrap(histogram.minitabGraphCommand)
        XCTAssertEqual(Set(graph.members.keys), [
            "commands/1/command.json", "commands/1/groups/3/group.json",
            "commands/1/figures/2/figure.json", "commands/1/graphs/4/graph.json"
        ])
        let imported = try XCTUnwrap(project.runs.last)
        XCTAssertEqual(project.runs.count, 2)
        XCTAssertEqual(imported.title, "Descriptive Statistics: Days")
        XCTAssertEqual(imported.minitabCommandLines?.first, "Describe C4;\n")
        XCTAssertEqual(imported.worksheetID, sheet.id)
        XCTAssertFalse(project.isOutdated(imported))
        let tables = try XCTUnwrap(imported.minitabTables)
        XCTAssertEqual(tables.map(\.section), ["Results for Center = Central", "Results for Center = Eastern", "Results for Center = Western"])
        XCTAssertEqual(tables.map { $0.rows.count }, [3, 3, 2])
        let central = try XCTUnwrap(tables.first)
        XCTAssertEqual(central.headers, ["Variable", "Status", "Total Count", "Mean", "SE Mean", "StDev", "Minimum", "Maximum"])
        XCTAssertEqual(central.rows[0], [.text("Days"), .text("Back order"), .number(6), .missing, .missing, .missing, .missing, .missing])
        XCTAssertEqual(try XCTUnwrap(central.rows[1][3].number), 6.431365, accuracy: 1e-12)
        XCTAssertTrue(project.sessionHistory.isEmpty)
        XCTAssertFalse(project.workbook.unhandled.contains(where: { $0.contains("graph") }))
        project.runs.append(AnalysisRun(title: "Средние", worksheet: sheet.name, inputs: ["Days"],
            metrics: [AnalysisMetric("N", 319)]))
        let saved = try project.encode()
        XCTAssertEqual(try SigmaProject.decode(saved), project)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testRecreatedColumnCannotInheritOriginalGraphDependencies() throws {
        let source = try fixture("Reports.MPX")
        let original = try WorkbookReading.openProject(source)
        var updated = original
        func replace(_ id: String, in sheet: inout Worksheet) throws {
            let column = try XCTUnwrap(sheet.columns.first { $0.id == id })
            try sheet.deleteColumn(id: id)
            try sheet.addColumn(id: id, name: column.name, kind: column.kind)
        }

        // Distance is not used by either saved command.
        try replace("C6", in: &updated.workbook.sheets[0])
        try MinitabProjectWriting.validateExport(updated)
        // Recreate the last three columns in the same order, including Days.
        for id in ["C4", "C5", "C6"] { try replace(id, in: &updated.workbook.sheets[0]) }
        let restored = try SigmaProject.decode(updated.encode())
        XCTAssertEqual(restored.workbook.sheets[0].columns.map(\.id), original.workbook.sheets[0].columns.map(\.id))
        XCTAssertThrowsError(try MinitabProjectWriting.encode(restored)) { error in
            XCTAssertTrue(error.localizedDescription.contains("C4"))
        }
        var historical = restored
        historical.runs.removeAll { $0.minitabGraphCommand?.tableGroupPath == nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(historical).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, ["C1"])
        XCTAssertNotEqual(reopened.workbook.sheets[0].minitabIdentity?.columns["C4"],
                          original.workbook.sheets[0].minitabIdentity?.columns["C4"])
    }

    func testPreservesSalesRecodeSummaryAndStopsLossyMPXExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX")
        let bytes = try Data(contentsOf: source)
        let project = try SigmaProject.decode(WorkbookReading.openProject(source).encode())
        let recode = try XCTUnwrap(project.runs.first { $0.title == "Recode" })
        XCTAssertEqual(recode.worksheetID, project.workbook.sheets.first?.id)
        try MinitabProjectWriting.validateExport(project)
        var modified = project
        modified.workbook.sheets[0].columns.swapAt(0, 1)
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(modified)) { error in
            XCTAssertTrue(error.localizedDescription.contains("порядок исходных столбцов"))
        }
        modified.workbook.sheets.removeFirst()
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(modified))
        let tables = try XCTUnwrap(recode.minitabTables)
        XCTAssertEqual(tables.count, 2)
        XCTAssertEqual(tables[0].rows.map { $0[0].text }, ["A", "B", "C", "D"])
        XCTAssertEqual(tables[0].rows.map { $0[1].text }, ["Sedan", "Crossover", "SUV", "Luxury"])
        XCTAssertEqual(tables[1].rows, [[.text("Recoded data column"), .text("Product")]])

        let folderURL = FileManager.default.temporaryDirectory
        let roundtrip = folderURL.appendingPathComponent(UUID().uuidString + ".MPX")
        let unsupported = folderURL.appendingPathComponent(UUID().uuidString + ".MPX")
        let blocked = folderURL.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { for url in [roundtrip, unsupported, blocked] { try? FileManager.default.removeItem(at: url) } }
        try MinitabProjectWriting.encode(project).write(to: roundtrip)
        let restored = try WorkbookReading.openProject(roundtrip)
        for book in [project.workbook, restored.workbook] {
            let profit = try XCTUnwrap(book.sheets[0].columns.first { $0.name == "Profit" })
            XCTAssertEqual(profit.displayText(for: profit.values[0]), "$6,190")
            XCTAssertEqual(profit.editingText(for: profit.values[0]), "6190.0")
            XCTAssertEqual(profit.displayText(for: .number(-6190.25)), "-$6,190")
            XCTAssertEqual(profit.displayText(for: .missing), Cell.missing.text)
        }
        let sales = try XCTUnwrap(restored.workbook.sheets.first { $0.columns.contains { $0.name == "Difference" } })
        var created = try XCTUnwrap(sales.columns.first { $0.id == "C5" })
        let importedFormat = created.minitabConditionalFormat
        created.minitabConditionalFormat = nil
        try created.setLightGreenHighlightThreshold(0)
        XCTAssertEqual(created.minitabConditionalFormat, importedFormat)
        try created.setLightGreenHighlightThreshold(-12.5)
        var withThreshold = sales
        withThreshold.columns[4] = created
        let thresholdSheet = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(withThreshold), isProject: false)
        XCTAssertEqual(thresholdSheet.sheets[0].columns[4].lightGreenHighlightThreshold, -12.5)
        XCTAssertThrowsError(try created.setLightGreenHighlightThreshold(.infinity))
        XCTAssertEqual(created.lightGreenHighlightThreshold, -12.5)
        let command = try XCTUnwrap(project.workbook.minitabHistory?.first { $0.uppercased().hasPrefix("CFORMAT ") })
        var reset = restored.workbook
        let salesIndex = try XCTUnwrap(reset.sheets.firstIndex { $0.id == sales.id })
        reset.sheets[salesIndex].clearConditionalFormatting()
        let replay = try SessionCommands.execute(command, workbook: reset, sheetID: sales.id)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.worksheet.columns[4].minitabConditionalFormat, importedFormat)
        XCTAssertEqual(replay.history.count, 1)
        let rangeCommand = "CFOR C3-C5;\nGT 200;\nCOLOR 121;\nTCOLOR 9."
        let range = try SessionCommands.execute(rangeCommand, workbook: reset, sheetID: sales.id)
        XCTAssertNil(range.issue)
        XCTAssertEqual(range.worksheet.columns.compactMap(\.lightGreenHighlightThreshold), [200, 200, 200])
        let conflict = try SessionCommands.execute(rangeCommand, workbook: replay.workbook, sheetID: sales.id)
        XCTAssertNil(conflict.issue)
        let repeatedColumn = try XCTUnwrap(conflict.worksheet.columns.first { $0.id == "C5" })
        XCTAssertEqual(repeatedColumn.conditionalFormats.map(\.values), [[.number(0)], [.number(200)]])
        let originalFormat = try XCTUnwrap(project.workbook.sheets.flatMap(\.columns).first { $0.name == "Difference" }?.minitabConditionalFormat)
        XCTAssertEqual(sales.columns.first { $0.id == "C5" }?.minitabConditionalFormat, originalFormat)
        XCTAssertEqual(sales.columns.first { $0.id == "C5" }?.lightGreenHighlightThreshold, 0)
        var standalone = sales
        try standalone.renameColumn(id: "C5", name: "Отклонение")
        let mwx = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(standalone), isProject: false)
        XCTAssertEqual(mwx.sheets.first?.columns.first { $0.name == "Отклонение" }?.minitabConditionalFormat, originalFormat)
        var cleared = restored
        let index = try XCTUnwrap(cleared.workbook.sheets.firstIndex { $0.id == sales.id })
        var edited = sales
        edited.clearConditionalFormatting(columnID: "C1")
        XCTAssertEqual(edited, sales)
        edited.clearConditionalFormatting(columnID: "C5")
        try cleared.workbook.replaceSheet(edited)
        let saved = try SigmaProject.decode(cleared.encode())
        let exported = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(saved), isProject: true)
        let clearedSheet = exported.sheets[index]
        XCTAssertFalse(clearedSheet.columns.contains(where: \.hasConditionalFormatting))
        XCTAssertEqual(clearedSheet.formulas, sales.formulas)
        XCTAssertEqual(clearedSheet.columns.map(\.values), sales.columns.map(\.values))
        var all = sales
        all.clearConditionalFormatting()
        XCTAssertEqual(all, edited)
        XCTAssertEqual(sales.formulas?["C5"]?.expression, "C3 - C4")
        let edit = try SessionCommands.execute("LET C3[1] = 7000", workbook: restored.workbook, sheetID: sales.id)
        XCTAssertNil(edit.issue)
        XCTAssertEqual(edit.worksheet.columns.first { $0.name == "Difference" }?.numbers.first, 1000)
        let result = try XCTUnwrap(restored.runs.first { $0.title == "Recode" })
        XCTAssertEqual(result.minitabTables, tables)
        XCTAssertEqual(result.worksheetID, recode.worksheetID)
        XCTAssertEqual(result.minitabGraphCommand, recode.minitabGraphCommand)

        let archive = try Archive(data: bytes, accessMode: .read)
        let members = try archive.filter { $0.type == .file }.map { entry -> (String, Data) in
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            if entry.path == "/commands/2/groups/3/group.json" {
                var group = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                var nodes = try XCTUnwrap(group["Outputs"] as? [[String: Any]])
                nodes[0]["Data"] = ["ClassId": 999_999]
                group["Outputs"] = nodes
                data = try JSONSerialization.data(withJSONObject: group)
            }
            return (entry.path, data)
        }
        try MinitabWorksheetWriting.archive([], preserving: members).write(to: unsupported)
        let partial = try SigmaProject.decode(WorkbookReading.openProject(unsupported).encode())
        XCTAssertTrue(partial.workbook.mpxExportLosses?.contains("Recode") == true)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(partial).write(to: blocked)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Recode"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: blocked.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testImportedTimeSeriesAfterSourceEditPreservesHistoricalResult() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX")
        var project = try WorkbookReading.openProject(source)
        let runIndex = try XCTUnwrap(project.runs.firstIndex { $0.minitabGraphCommand?.prefix == "commands/16" })
        let run = project.runs[runIndex]
        let graphs = try XCTUnwrap(run.minitabGraphs)
        let series = graphs.compactMap(\.timeSeries)
        XCTAssertEqual(series.count, 4)
        XCTAssertFalse(MinitabProjectWriting.graphSummaryWarning(for: project)?.contains("TSPLOT") == true)
        let sheetID = try XCTUnwrap(run.worksheetID)
        let sheetIndex = try XCTUnwrap(project.workbook.sheets.firstIndex { $0.id == sheetID })
        let sales = try XCTUnwrap(project.workbook.sheets[sheetIndex].columns.first { $0.name == "Sales" })
        try project.workbook.sheets[sheetIndex].editCell(row: 0, columnID: sales.id, text: "1")
        XCTAssertTrue(project.isOutdated(run))
        let saved = try SigmaProject.decode(project.encode())
        XCTAssertTrue(saved.isOutdated(saved.runs[runIndex]))
        XCTAssertEqual(saved.runs[runIndex].minitabGraphs, graphs)
        for export in [{ try MinitabProjectWriting.validateExport(saved) },
                       { _ = try MinitabProjectWriting.encode(saved) }] {
            XCTAssertThrowsError(try export()) { error in
                XCTAssertTrue(error.localizedDescription.contains("формате Craft SigmaTab"))
            }
        }
        XCTAssertEqual(saved.workbook.sheets[sheetIndex].columns.first { $0.id == sales.id }?.values.first?.number, 1)
        XCTAssertEqual(saved.runs[runIndex].minitabGraphs?.compactMap(\.timeSeries), series)
    }

    func testImportedHeatmapAndSplitHistogramsFromMinitab() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX")
        let source = try Data(contentsOf: url)
        var project = try WorkbookReading.openProject(url)
        XCTAssertFalse(MinitabProjectWriting.graphSummaryWarning(for: project)?.contains("HIST") == true)
        let timeIndex = try XCTUnwrap(project.runs.firstIndex { $0.minitabGraphCommand?.prefix == "commands/16" })
        let timeGraphs = try XCTUnwrap(project.runs[timeIndex].minitabGraphs)
        let series = timeGraphs.compactMap(\.timeSeries)
        XCTAssertEqual(series.compactMap(\.subtitle), ["Anne", "David", "Jane", "Jose"].map { "Associate = " + $0 })
        let quotas = try XCTUnwrap(project.workbook.sheets.first { $0.name == "Quotas" })
        let sales = try XCTUnwrap(quotas.columns.first { $0.name == "Sales" })
        let month = try XCTUnwrap(quotas.columns.first { $0.name == "Month" })
        let russian = Locale.current.language.languageCode?.identifier == "ru"
        let firstMonth = russian ? "Январь 2018" : "January 2018"
        XCTAssertEqual(month.displayText(for: month.values[0]), firstMonth)
        XCTAssertTrue(month.allowsAutomaticWidening)
        var resized = month
        let savedWidth = try XCTUnwrap(month.displayedWidthInCharacters)
        try resized.setDisplayWidth(characters: savedWidth)
        XCTAssertFalse(resized.allowsAutomaticWidening)
        XCTAssertEqual(resized.displayedWidthInCharacters, savedWidth)
        XCTAssertEqual(WorksheetDates.parse("January 2018"), month.values[0].number)
        for (line, offset) in zip(series, [2, 0, 1, 3]) {
            XCTAssertEqual(line.timeAxis, "Month")
            XCTAssertEqual(line.valueAxis, "Sales")
            XCTAssertTrue(line.connected && line.symbols)
            let axes = try XCTUnwrap(line.axes)
            XCTAssertEqual([axes.xMin, axes.xMax, axes.yMin, axes.yMax], [-1.375, 98.375, 4825, 14888])
            XCTAssertEqual(axes.positions, stride(from: offset + 1, through: 96, by: 4).map(Double.init))
            XCTAssertEqual(axes.ticks, [1, 10, 20, 30, 40, 50, 60, 70, 80, 90])
            XCTAssertEqual(axes.labels.first, firstMonth)
            XCTAssertEqual(axes.labels.last, russian ? "Ноябрь 2019" : "November 2019")
            XCTAssertEqual(line.stamps.count, 24)
            XCTAssertEqual(Set(line.stamps).count, 24)
            XCTAssertEqual(line.sourceRows, Array(stride(from: offset + 1, through: 96, by: 4)))
            XCTAssertEqual(line.values, stride(from: offset, to: 96, by: 4).compactMap { sales.values[$0].number })
        }
        project.runs[timeIndex].minitabGraphs = timeGraphs.map { .init(title: $0.title) }
        project.runs[timeIndex].minitabGraphCommand?.previewVersion = 12
        let boxIndex = try XCTUnwrap(project.runs.firstIndex { $0.minitabGraphCommand?.prefix == "commands/8" })
        let boxRun = project.runs[boxIndex]
        let boxGraph = try XCTUnwrap(boxRun.minitabGraphs?.first)
        let box = try XCTUnwrap(boxGraph.boxplots?.first)
        XCTAssertEqual(boxGraph.title, "Boxplot of Profit")
        XCTAssertEqual(box.categoryAxis, "Product")
        XCTAssertEqual(box.valueAxis, "Profit")
        let groups = try XCTUnwrap(box.panels.first?.groups)
        XCTAssertEqual(groups.map(\.label), ["Crossover", "Luxury", "Sedan", "SUV"])
        XCTAssertEqual(groups.map(\.count), [24, 25, 15, 16])
        XCTAssertEqual(groups.compactMap { $0.summary?.lowerQuartile }, [4258.5, 6339.5, 3227, 5264.5])
        XCTAssertEqual(groups.compactMap { $0.summary?.median }, [4351.5, 6462, 3478, 5377.5])
        XCTAssertEqual(groups.compactMap { $0.summary?.upperQuartile }, [4682.75, 6565, 3690, 5444])
        XCTAssertEqual(groups.compactMap { $0.summary?.high }, [4799, 6768, 3790, 5532])
        XCTAssertEqual(groups.compactMap { $0.summary?.outliers }, [[], [], [], [5746]])
        let index = try XCTUnwrap(project.runs.firstIndex { $0.title == "Heatmap of Profit" })
        let map = try XCTUnwrap(project.runs[index].minitabGraphs?.first?.heatmap)
        XCTAssertEqual(map.columns, ["Anne", "David", "Jane", "Jose"])
        XCTAssertEqual(map.rows, ["Crossover", "Luxury", "Sedan", "SUV"])
        XCTAssertEqual(map.tiles.map(\.value), [
            22292, 9356, 30334, 44358, 32452, 44992, 26236, 57701,
            13956, 14068, 17334, 6843, 10824, 31965, 21584, 21626
        ])
        XCTAssertEqual(map.tiles.map { $0.y * 4 + $0.x }, Array(0..<16))
        XCTAssertEqual(map.low, 6843)
        XCTAssertEqual(map.high, 57701)
        XCTAssertNil(map.center)
        XCTAssertTrue(map.upperXAxis)
        XCTAssertEqual(map.statistic, "Sum (Profit)")

        let split = try XCTUnwrap(project.runs.first { $0.minitabGraphCommand?.prefix == "commands/30" })
        let panels = try XCTUnwrap(split.minitabGraphs).compactMap { $0.histograms?.first?.panels.first }
        XCTAssertEqual(panels.count, 4)
        XCTAssertEqual(panels.map { $0.bins.reduce(0) { $0 + $1.count } }, [24, 24, 24, 24])
        XCTAssertEqual(panels.map { $0.bins[3].count }, [2, 1, 2, 4])

        let original = try XCTUnwrap(project.runs[index].minitabGraphCommand)
        let graph = try XCTUnwrap(project.runs[index].minitabGraphs?.first)
        project.runs[index].minitabGraphs = [.init(title: graph.title)]
        project.runs[index].minitabGraphCommand?.previewVersion = nil
        project.runs[boxIndex].minitabGraphs = [.init(title: boxGraph.title)]
        project.runs[boxIndex].minitabGraphCommand?.previewVersion = 3
        let migrated = try SigmaProject.decode(project.encode())
        XCTAssertEqual(migrated.runs[index].minitabGraphs?.first?.heatmap, map)
        XCTAssertEqual(migrated.runs[index].minitabGraphCommand, original)
        XCTAssertEqual(migrated.runs[boxIndex].minitabGraphs?.first?.boxplots, [box])
        let exportedURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exportedURL) }
        try MinitabProjectWriting.encode(migrated).write(to: exportedURL)
        let reopened = try WorkbookReading.openProject(exportedURL)
        let restored = try XCTUnwrap(reopened.runs.first { $0.minitabGraphCommand?.prefix == "commands/8" })
        XCTAssertEqual(migrated.runs[timeIndex].minitabGraphs, timeGraphs)
        XCTAssertEqual(reopened.runs.first { $0.minitabGraphCommand?.prefix == "commands/16" }?.minitabGraphs, timeGraphs)
        var changed = project
        let sheetIndex = try XCTUnwrap(changed.workbook.sheets.firstIndex { $0.id == quotas.id })
        let columnIndex = try XCTUnwrap(quotas.columns.firstIndex { $0.id == sales.id })
        changed.workbook.sheets[sheetIndex].columns[columnIndex].values[0] = .number(1)
        let historicalSeries = try XCTUnwrap(SigmaProject.decode(changed.encode()).runs[timeIndex].minitabGraphs).compactMap(\.timeSeries)
        XCTAssertEqual(historicalSeries.map(\.values), series.map(\.values))
        XCTAssertTrue(historicalSeries.allSatisfy { $0.sourceRows == nil })
        XCTAssertEqual(restored.minitabGraphs, boxRun.minitabGraphs)
        XCTAssertEqual(restored.minitabGraphCommand?.members, boxRun.minitabGraphCommand?.members)
        XCTAssertEqual(try Data(contentsOf: url), source)
    }

    func testRecreatesAndExportsMinitabHeatmapFromWorksheet() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX")
        let original = try WorkbookReading.openProject(url)
        let reference = try XCTUnwrap(original.runs.first { $0.title == "Heatmap of Profit" })
        let expected = try XCTUnwrap(reference.minitabGraphs?.first?.heatmap)
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let input = """
            HMAP 'Profit';
            SUM;
            RVARIABLE 'Product';
            CVARIABLE 'Associate';
            GRADIENT;
            DIVERGING.
            """
        let outcome = try SessionCommands.execute(input, workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let generated = try XCTUnwrap(run.minitabGraphs?.first?.heatmap)
        XCTAssertEqual(generated.tiles, expected.tiles)
        XCTAssertEqual(generated.rows, expected.rows)
        XCTAssertEqual(generated.columns, expected.columns)
        let project = SigmaProject(workbook: outcome.workbook, runs: [run])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(project).write(to: output)
        let reopened = try WorkbookReading.openProject(output)
        let exported = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(exported.minitabGraphs, run.minitabGraphs)
        let archive = try XCTUnwrap(exported.minitabGraphCommand)
        let record = try XCTUnwrap(try JSONSerialization.jsonObject(with: archive.metadata) as? [String: Any])
        XCTAssertEqual((record["DependentColumns"] as? [String])?.count, 3)
        XCTAssertEqual(exported.minitabCommandLines, run.minitabCommandLines)
    }

    func testImportedLegacyChartMatchesSavedSeriesAndWorksheetSums() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX")
        let project = try SigmaProject.decode(WorkbookReading.openProject(url).encode())
        let bars = try XCTUnwrap(project.runs.first { $0.title == "Chart of Sum( Profit )" }?.minitabGraphs?.first?.bars)
        let reference = try XCTUnwrap(project.runs.first { $0.title == "Bar Chart of Sum(Profit)" }?.minitabGraphs?.first?.bars)
        XCTAssertEqual(bars.categories, reference.categories)
        XCTAssertEqual(bars.labels, reference.labels)
        XCTAssertEqual(bars.values, reference.values)
        XCTAssertEqual(bars.seriesAxis, "Associate")
        XCTAssertEqual(bars.categoryAxis, "Product")
        XCTAssertEqual(bars.valueAxis, "Sum of Profit")
        XCTAssertFalse(bars.stacked)
        let columns = try XCTUnwrap(project.workbook.sheets.first).columns
        let product = try XCTUnwrap(columns.first { $0.name == "Product" })
        let associate = try XCTUnwrap(columns.first { $0.name == "Associate" })
        let profit = try XCTUnwrap(columns.first { $0.name == "Profit" })
        for (i, label) in bars.labels.enumerated() {
            for (j, category) in bars.categories.enumerated() {
                let sum = profit.values.indices.filter {
                    product.values[$0].text == category && associate.values[$0].text == label
                }.compactMap { profit.values[$0].number }.reduce(0, +)
                XCTAssertEqual(bars.values[i][j], sum)
            }
        }
    }

    func testLegacyChartRejectsHeightsInconsistentWithTotals() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX")
        let archive = try Archive(data: Data(contentsOf: url), accessMode: .read)
        var data = Data()
        _ = try archive.extract(XCTUnwrap(archive["/commands/4/figures/5/figure.json"])) { data.append($0) }
        let raw = try XCTUnwrap(String(data: data, encoding: .utf8))
        let damaged = raw.replacingOccurrences(of: #""SumYNodesBelow":22292"#, with: #""SumYNodesBelow":22293"#)
        XCTAssertNotEqual(raw, damaged)
        let decoded = try JSONDecoder().decode(MinitabCategoryPlotDocument.LegacyBars.self, from: Data(damaged.utf8))
        XCTAssertNil(decoded.bars)
    }

    func testRecreatesMinitabGroupedBarChartAndExportsNativeSeries() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else {
            throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX")
        let original = try WorkbookReading.openProject(url)
        let expected = try XCTUnwrap(original.runs.first { $0.title == "Bar Chart of Sum(Profit)" }?.minitabGraphs?.first?.bars)
        let source = """
            NCHART 'Product' 'Associate';
            FUNCTION 'Profit';
            SUM;
            OVERLAY;
            CLUSTER 'Associate';
            CATONLY.
            """
        let outcome = try SessionCommands.execute(source, workbook: original.workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let actual = try XCTUnwrap(run.minitabGraphs?.first?.bars)
        XCTAssertEqual(actual.categories, expected.categories)
        XCTAssertEqual(actual.labels, expected.labels)
        XCTAssertEqual(actual.values, expected.values)
        XCTAssertEqual(actual.seriesAxis, "Associate")
        XCTAssertFalse(actual.stacked)
        let project = SigmaProject(workbook: outcome.workbook, runs: [run])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(project).write(to: output)
        let reopened = try WorkbookReading.openProject(output)
        XCTAssertEqual(reopened.runs.first?.minitabGraphs, run.minitabGraphs)
        XCTAssertEqual(reopened.runs.first?.minitabCommandLines, run.minitabCommandLines)
    }

    func testBarChartSeparatesAbsentMeansFromZeroCountsAndReadsClassicChart() throws {
        let sheet = Worksheet(id: 0, name: "Sparse", rowCount: 3, columns: [
            .init(id: "C1", name: "Product", kind: .text, values: [.text("A"), .text("B"), .text("A")]),
            .init(id: "C2", name: "Associate", kind: .text, values: [.text("X"), .text("X"), .text("Y")]),
            .init(id: "C3", name: "Profit", kind: .numeric, values: [.number(2), .number(-2), .number(4)])
        ])
        let workbook = Workbook(name: "Test", sheets: [sheet])
        let counts = try SessionCommands.execute("CHART C1.", workbook: workbook, sheetID: 0)
        XCTAssertNil(counts.issue)
        XCTAssertEqual(counts.reports.first?.minitabGraphs?.first?.bars?.values, [[2, 1]])
        let sums = try SessionCommands.execute("CHART SUM(C3)*C1.", workbook: workbook, sheetID: 0)
        XCTAssertNil(sums.issue)
        XCTAssertEqual(sums.reports.first?.minitabGraphs?.first?.bars?.values, [[6, -2]])
        let means = try BarChartAnalysis.report(in: sheet, categories: sheet.columns[0], series: sheet.columns[1],
                                                 response: sheet.columns[2], statistic: .mean, stacked: true)
        XCTAssertEqual(means.minitabGraphs?.first?.bars?.values, [[2, -2], [4, nil]])
        XCTAssertTrue(means.minitabGraphs?.first?.bars?.stacked == true)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: output) }
        let bytes = try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [means]))
        let archive = try Archive(data: bytes, accessMode: .read)
        let entry = try XCTUnwrap(archive.first { $0.path.hasSuffix("/group.json") })
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix(#"{"Id":"#))
        XCTAssertTrue(text.contains(#""ClassId":1384,"NewGroup":"#))
        XCTAssertTrue(text.contains(#""Series":{"ClassId":1393,"data":"#))
        XCTAssertTrue(text.contains(#""Range":{"Min":"#))
        XCTAssertTrue(text.contains("NaN"))
        try bytes.write(to: output)
        XCTAssertEqual(try WorkbookReading.openProject(output).runs.first?.minitabGraphs, means.minitabGraphs)
    }

    func testParetoMatchesPublishedFrequencyWeightedAndShiftCharts() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_PARETO_SAMPLES"] else {
            throw XCTSkip("MINITAB_PARETO_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let clothing = try WorkbookReading.read(directory.appendingPathComponent("ClothingDefect.MWX"))
        let commands = """
            PARETO C1;
            COUNTS C2;
            OTHERS 95.
            PARETO C1;
            COUNTS C4.
            """
        let results = try SessionCommands.execute(commands, workbook: clothing, sheetID: 0)
        XCTAssertNil(results.issue)
        XCTAssertEqual(results.reports.count, 2)
        let counts = try XCTUnwrap(results.reports[0].pareto?.panels.first)
        XCTAssertEqual(counts.entries.map(\.label), [
            "Missing button", "Stitching errors", "Loose thread", "Hemming errors", "Fabric flaws", "Прочие"
        ])
        XCTAssertEqual(counts.entries.map(\.frequency), [217, 112, 67, 43, 23, 18])
        XCTAssertEqual(counts.total, 480)
        XCTAssertEqual(counts.entries[1].cumulative, 68.54166666666667, accuracy: 1e-12)
        let costs = try XCTUnwrap(results.reports[1].pareto?.panels.first)
        XCTAssertEqual(costs.entries.first?.label, "Stitching errors")
        XCTAssertEqual(costs.entries.first?.frequency, 211.68)
        XCTAssertEqual(costs.entries[1].label, "Hemming errors")
        XCTAssertEqual(costs.total, 694.72, accuracy: 1e-10)
        XCTAssertEqual((costs.entries.first!.percent * 10).rounded() / 10, 30.5)

        let paint = try WorkbookReading.read(directory.appendingPathComponent("PaintFlaws.MWX"))
        let grouped = try SessionCommands.execute("PARETO C1;\nBY C2.", workbook: paint, sheetID: 0)
        XCTAssertNil(grouped.issue)
        let plot = try XCTUnwrap(grouped.reports.first?.pareto)
        XCTAssertEqual(plot.panels.map(\.total), [7, 7, 19, 7])
        XCTAssertEqual(plot.panels.map { $0.entries.map(\.label) },
                       Array(repeating: ["Peel", "Scratch", "Other", "Smudge"], count: 4))
        XCTAssertEqual(plot.panels.map { $0.entries.map(\.frequency) }, [[2, 3, 1, 1], [4, 2, 1, 0], [6, 8, 3, 2], [3, 0, 1, 3]])

        let project = SigmaProject(workbook: clothing, runs: results.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let native = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: native) }
        try MinitabProjectWriting.encode(project).write(to: native)
        let reopened = try WorkbookReading.openProject(native)
        XCTAssertEqual(reopened.runs.map(\.pareto), results.reports.map(\.pareto))
        XCTAssertEqual(reopened.runs.map(\.minitabTables), results.reports.map(\.minitabTables))
    }

    func testProcessRunChartMatchesPublishedRadonTestsAndReopensMPX() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RUN_CHART_SAMPLES"] else {
            throw XCTSkip("MINITAB_RUN_CHART_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("RadonTime.MWX")
        let workbook = try WorkbookReading.read(url)
        let outcome = try SessionCommands.execute("RUNCHART 'Radon Level' Day.", workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let chart = try XCTUnwrap(run.processRunChart)
        XCTAssertEqual(chart.points.count, 20)
        XCTAssertEqual(chart.points[0].observations, [45, 33])
        XCTAssertEqual(chart.points[0].value, 39)
        XCTAssertEqual(chart.median, 37.75)
        XCTAssertEqual(chart.medianRuns.observed, 7)
        XCTAssertEqual(chart.medianRuns.expected, 11)
        XCTAssertEqual(chart.medianRuns.longest, 5)
        XCTAssertEqual(chart.directionRuns.observed, 12)
        XCTAssertEqual(chart.directionRuns.expected, 13)
        XCTAssertEqual(chart.directionRuns.longest, 3)
        XCTAssertEqual(try XCTUnwrap(chart.medianRuns.lowerP), 0.03304054846121165, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.medianRuns.upperP), 0.9669594515387884, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.directionRuns.lowerP), 0.2890616781121427, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.directionRuns.upperP), 0.7109383218878573, accuracy: 1e-12)
        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(project).write(to: output)
        XCTAssertEqual(try WorkbookReading.openProject(output).runs.first?.processRunChart, chart)
    }

    func testTimeWeightedChartsMatchPublishedExamplesAndReopenMPX() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_WEIGHTED_CHART_SAMPLES"] else {
            throw XCTSkip("MINITAB_WEIGHTED_CHART_SAMPLES is not set")
        }
        let samples = URL(fileURLWithPath: folder)
        for (file, command) in [
            ("CrankshaftMovement.MWX", "CUSUM C1 C2;\nTARGET 0."),
            ("PigmentConcentration.MWX", "EWMACHART C2 1."),
            ("PigmentConcentration.MWX", "MACHART C2 1.")
        ] {
            let workbook = try WorkbookReading.read(samples.appendingPathComponent(file))
            let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
            XCTAssertNil(outcome.issue)
            let run = try XCTUnwrap(outcome.reports.first)
            let charts = try XCTUnwrap(run.controlCharts)
            let chart = try XCTUnwrap(charts.first)
            let last = try XCTUnwrap(chart.points.last?.limits)
            if chart.kind == .cusumUpper {
                XCTAssertEqual(chart.points.map(\.size), Array(repeating: 5, count: 13) + Array(repeating: 10, count: 6))
                XCTAssertEqual(chart.signals.map(\.index), Array(4...10))
                XCTAssertEqual(try XCTUnwrap(chart.points[0].limits?.upper), 5.864490606036, accuracy: 1e-10)
                XCTAssertEqual(last.upper, 4.146821075733, accuracy: 1e-10)
                let lower = try XCTUnwrap(charts.dropFirst().first)
                XCTAssertEqual(lower.kind, .cusumLower)
                XCTAssertTrue(lower.signals.isEmpty)
                XCTAssertEqual(try XCTUnwrap(lower.points[10].value), -2.493534674245, accuracy: 1e-10)
            } else if command.hasPrefix("MACHART") {
                XCTAssertEqual(chart.kind, .movingAverage)
                XCTAssertEqual(chart.points.count, 35)
                XCTAssertEqual(chart.signals.map(\.index), [28])
                XCTAssertEqual(try XCTUnwrap(chart.points[0].limits?.upper), 13.257733325317, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(chart.points[1].limits?.upper), 12.418515506128, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(chart.points[27].value), 12.292246843333, accuracy: 1e-10)
                XCTAssertEqual(last.lower, 8.738200717601, accuracy: 1e-10)
                XCTAssertEqual(last.upper, 12.046728212913, accuracy: 1e-10)
            } else {
                XCTAssertEqual(chart.kind, .ewma)
                XCTAssertEqual(chart.points.count, 35)
                XCTAssertTrue(chart.signals.isEmpty)
                XCTAssertEqual(last.center, 10.392464465257, accuracy: 1e-10)
                XCTAssertEqual(last.lower, 9.437374923818, accuracy: 1e-10)
                XCTAssertEqual(last.upper, 11.347554006697, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(chart.points[25].value), 10.540101344299, accuracy: 1e-10)
            }
            let project = SigmaProject(workbook: workbook, runs: [run])
            XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
            defer { try? FileManager.default.removeItem(at: output) }
            try MinitabProjectWriting.encode(project).write(to: output)
            let imported = try WorkbookReading.openProject(output).runs.first
            XCTAssertEqual(imported?.controlCharts, charts)
            XCTAssertEqual(imported?.minitabCommandLines, run.minitabCommandLines)
        }
    }

    func testMultivariateEWMAReproducesBowlConsistencyAndConfiguredARL() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MEWMA_SAMPLES"] else {
            throw XCTSkip("MINITAB_MEWMA_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("BowlConsistency.MWX")
        let workbook = try WorkbookReading.read(source)
        let outcome = try SessionCommands.execute("MEWMA C2 C3 C1.", workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let chart = try XCTUnwrap(run.controlCharts?.first)
        XCTAssertEqual(chart.kind, .mewma)
        XCTAssertEqual(chart.points.count, 34)
        XCTAssertTrue(chart.signals.isEmpty)
        XCTAssertEqual(try XCTUnwrap(chart.points[15].value), 2.627561455335, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(chart.points.first?.limits?.upper), 8.633580643527, accuracy: 1e-8)
        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        XCTAssertEqual(try WorkbookReading.openProject(path).runs.first?.controlCharts?.first, chart)

        let alternate = try SessionCommands.execute("MEWMA C2 C3 C1;\nWEIGHT 1;\nARL 100.", workbook: workbook, sheetID: 0)
        XCTAssertNil(alternate.issue)
        let configured = try XCTUnwrap(alternate.reports.first?.controlCharts?.first)
        XCTAssertEqual(try XCTUnwrap(configured.points.first?.limits?.upper), 2 * log(100), accuracy: 1e-8)
    }

    func testHotellingChartsMatchPublishedIndividualAndCombinedExamples() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_HOTELLING_SAMPLES"] else {
            throw XCTSkip("MINITAB_HOTELLING_SAMPLES is not set")
        }
        let samples = URL(fileURLWithPath: folder)
        for (filename, command) in [("SoftwareSales.MWX", "TSQUARED C2 C3 1."), ("PlasticSheets.MWX", "TSGV C2-C4 C1.")] {
            let workbook = try WorkbookReading.read(samples.appendingPathComponent(filename))
            let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
            XCTAssertNil(outcome.issue)
            let run = try XCTUnwrap(outcome.reports.first)
            let charts = try XCTUnwrap(run.controlCharts)
            let hotelling = try XCTUnwrap(charts.first)
            let limits = try XCTUnwrap(hotelling.points.first?.limits)
            XCTAssertEqual(hotelling.kind, .hotelling)
            if filename == "SoftwareSales.MWX" {
                XCTAssertEqual(charts.count, 1)
                XCTAssertEqual(hotelling.points.count, 26)
                XCTAssertEqual(hotelling.signals.map(\.index), [7])
                XCTAssertEqual(try XCTUnwrap(hotelling.points[6].value), 14.953615687081, accuracy: 1e-10)
                XCTAssertEqual(limits.center, 2.283029085933, accuracy: 1e-10)
                XCTAssertEqual(limits.upper, 13.779620837722, accuracy: 1e-8)
            } else {
                XCTAssertEqual(charts.map(\.kind), [.hotelling, .generalizedVariance])
                XCTAssertTrue(hotelling.signals.isEmpty)
                XCTAssertEqual(charts[1].signals.map(\.index), [6])
                XCTAssertEqual(try XCTUnwrap(hotelling.points[9].value), 12.193286294781, accuracy: 1e-10)
                XCTAssertEqual(limits.center, 2.338037063377, accuracy: 1e-10)
                XCTAssertEqual(limits.upper, 17.391175549284, accuracy: 1e-8)
            }
            let project = SigmaProject(workbook: workbook, runs: [run])
            XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
            defer { try? FileManager.default.removeItem(at: path) }
            try MinitabProjectWriting.encode(project).write(to: path)
            XCTAssertEqual(try WorkbookReading.openProject(path).runs.first?.controlCharts, charts)
        }
    }

    func testGeneralizedVarianceMatchesPublishedPlasticSheetsAndReopensMPX() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GENVAR_SAMPLES"] else {
            throw XCTSkip("MINITAB_GENVAR_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("PlasticSheets.MWX")
        let workbook = try WorkbookReading.read(source)
        let outcome = try SessionCommands.execute("GENVAR C2-C4 C1.", workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let chart = try XCTUnwrap(run.controlCharts?.first)
        XCTAssertEqual(chart.kind, .generalizedVariance)
        XCTAssertEqual(chart.points.map(\.size), Array(repeating: 4, count: 10))
        XCTAssertEqual(try XCTUnwrap(chart.points[5].value), 9_797.03404537037, accuracy: 1e-8)
        XCTAssertEqual(chart.signals.map(\.index), [6])
        let limits = try XCTUnwrap(chart.points.first?.limits)
        XCTAssertEqual(limits.center, 667.8828912020851, accuracy: 1e-9)
        XCTAssertEqual(limits.lower, 0)
        XCTAssertEqual(limits.upper, 6_678.828912020851, accuracy: 1e-8)
        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(project).write(to: mpx)
        XCTAssertEqual(try WorkbookReading.openProject(mpx).runs.first?.controlCharts?.first, chart)
    }

    func testGeneralizedVariancePreservesSmallGroupsAndUsesHistoricalCovariance() throws {
        let y: [Double?] = [0, 0, 2, 2, 4, 5, 6, 6, 8, nil]
        var sheet = Worksheet(id: 0, name: "Products", rowCount: 10, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: [0, 2, 0, 2, 5, 6, 10, 12, 10, 12].map(Cell.number)),
            Column(id: "C2", name: "Y", kind: .numeric, values: y.map { $0.map(Cell.number) ?? .missing }),
            Column(id: "C3", name: "Group", kind: .numeric, values: [1, 1, 1, 1, 2, 2, 3, 3, 3, 3].map(Cell.number))
        ])
        try sheet.storeMatrix([
            Column(id: "C4", name: "Variance X", kind: .numeric, values: [9, 0].map(Cell.number)),
            Column(id: "C5", name: "Variance Y", kind: .numeric, values: [0, 4].map(Cell.number))
        ], id: 1)
        let workbook = Workbook(name: "Test", sheets: [sheet])
        let outcome = try SessionCommands.execute("GENVAR C1 C2 C3;\nSIGMA M1.", workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let chart = try XCTUnwrap(run.controlCharts?.first)
        XCTAssertEqual(chart.points.map(\.size), [4, 2, 3])
        XCTAssertEqual(try XCTUnwrap(chart.points[0].value), 16.0 / 9, accuracy: 1e-12)
        XCTAssertNil(chart.points[1].value)
        XCTAssertNil(chart.points[1].limits)
        XCTAssertEqual(try XCTUnwrap(chart.points[2].value), 4.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.points[2].limits?.center), 36, accuracy: 1e-12)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [run])).write(to: path)
        let imported = try WorkbookReading.openProject(path).runs.first
        XCTAssertEqual(imported?.controlCharts?.first, chart)
        XCTAssertEqual(imported?.minitabCommandLines, run.minitabCommandLines)
    }

    func testZoneChartMatchesPublishedSignalsAndPreservesScoresInMPX() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ZONE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ZONE_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("SteelBarLength.MWX")
        let workbook = try WorkbookReading.read(source)
        let outcome = try SessionCommands.execute("ZONE C2 C1;\nRESET.", workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let chart = try XCTUnwrap(run.controlCharts?.first)
        XCTAssertEqual(chart.kind, .zone)
        XCTAssertEqual(chart.points.map(\.size), Array(repeating: 5, count: 10))
        XCTAssertEqual(chart.points.compactMap(\.zoneScore), [0, 2, 2, 4, 8, 2, 4, 2, 4, 8])
        XCTAssertEqual(chart.signals.map(\.index), [5, 10])
        let limits = try XCTUnwrap(chart.points.first?.limits)
        XCTAssertEqual(limits.center, 402.646808848, accuracy: 1e-10)
        XCTAssertEqual(limits.upper, 416.800575150986, accuracy: 1e-10)
        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(project).write(to: mpx)
        let restored = try WorkbookReading.openProject(mpx).runs.first
        XCTAssertEqual(restored?.controlCharts?.first, chart)
        XCTAssertEqual(restored?.minitabCommandLines, run.minitabCommandLines)
    }

    func testZoneChartStandardizesUnequalSubgroupsAndKeepsFractionalWeights() throws {
        let sheet = Worksheet(id: 0, name: "Lengths", rowCount: 5, columns: [
            Column(id: "C1", name: "Length", kind: .numeric, values: [2.5, 1.5, 2.5, -1.25, 3.5].map(Cell.number)),
            Column(id: "C2", name: "Group", kind: .numeric, values: [1, 2, 2, 3, 4].map(Cell.number))
        ])
        let workbook = Workbook(name: "Test", sheets: [sheet])
        let command = ["ZONE C1 C2;", "MU 0;", "SIGMA 1;", "WEIGHT 0 1.25 2.5 5."].joined(separator: "\n")
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let chart = try XCTUnwrap(outcome.reports.first?.controlCharts?.first)
        XCTAssertEqual(chart.points.map(\.size), [1, 2, 1, 1])
        XCTAssertEqual(try XCTUnwrap(chart.points[1].value), 2 * sqrt(2), accuracy: 1e-12)
        XCTAssertEqual(chart.points.first?.limits?.upper, 3)
        XCTAssertEqual(chart.points.compactMap(\.zoneScore), [2.5, 5, 1.25, 5])
        XCTAssertEqual(chart.signals.map(\.index), [2, 4])
    }

    func testVMaskUsesAnchorAndReopensUnmaskedPointsInMPX() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_WEIGHTED_CHART_SAMPLES"] else {
            throw XCTSkip("MINITAB_WEIGHTED_CHART_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("CrankshaftMovement.MWX")
        let workbook = try WorkbookReading.read(source)
        let automatic = try SessionCommands.execute("VMASK C1 C2.", workbook: workbook, sheetID: 0)
        XCTAssertNil(automatic.issue)
        let last = try XCTUnwrap(automatic.reports.first?.controlCharts?.first?.points.last)
        XCTAssertEqual(last.size, 10)
        XCTAssertEqual(try XCTUnwrap(last.value), 11.611222, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(last.limits?.lower), 7.464400924267, accuracy: 1e-10)

        let command = ["VMASK C1 C2;", "TARGET 0;", "PLAN 4 0.5;", "VMASK 8;", "SUBGROUP 5."].joined(separator: "\n")
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let chart = try XCTUnwrap(run.controlCharts?.first)
        XCTAssertEqual(chart.kind, .vMask)
        XCTAssertEqual(chart.points.count, 19)
        XCTAssertEqual(chart.signals.map(\.index), [1])
        XCTAssertEqual(try XCTUnwrap(chart.points[0].limits?.lower), 3.471924113682, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(chart.points[7].limits?.center), 14.467844, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(chart.points[7].limits?.upper), 20.332334606036, accuracy: 1e-10)
        XCTAssertTrue(chart.points.dropFirst(8).allSatisfy { $0.limits == nil })
        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(project).write(to: output)
        let imported = try WorkbookReading.openProject(output).runs.first
        XCTAssertEqual(imported?.controlCharts?.first, chart)
        XCTAssertEqual(imported?.minitabCommandLines, run.minitabCommandLines)
    }

    func testMovingAverageChartUsesUnequalSubgroupSizesAcrossRowsAndRestores() throws {
        let sheet = Worksheet(id: 0, name: "Measurements", rowCount: 3, columns: [
            Column(id: "C1", name: "Left", kind: .numeric, values: [2, 8, 10].map(Cell.number)),
            Column(id: "C2", name: "Right", kind: .numeric, values: [.number(4), .missing, .number(14)])
        ])
        let workbook = Workbook(name: "Test", sheets: [sheet])
        let command = ["MACHART;", "RSUB C1 C2;", "MU 8;", "SIGMA 1;", "SPAN 2;", "DEFTEST 1 2."].joined(separator: "\n")
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let charts = try XCTUnwrap(run.controlCharts)
        let chart = try XCTUnwrap(charts.first)
        XCTAssertEqual(chart.points.map(\.size), [2, 1, 2])
        XCTAssertEqual(chart.points.compactMap(\.value), [3, 5.5, 10])
        XCTAssertEqual(try XCTUnwrap(chart.points[1].limits?.upper), 8 + sqrt(1.5), accuracy: 1e-12)
        XCTAssertEqual(chart.signals.map(\.index), [1, 2, 3])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: output) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [run])).write(to: output)
        let imported = try WorkbookReading.openProject(output).runs.first
        XCTAssertEqual(imported?.controlCharts, charts)
        XCTAssertEqual(imported?.minitabCommandLines, run.minitabCommandLines)
    }

    func testLocalDEFTESTWidthsForEWMAAndMovingAverageMatchIndependentLimitsAndReportReplay() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n10\n14\n10".utf8), name: "Measurements")
        let cases: [(String, ControlChartKind, Double, Double, Double, Double)] = [
            ("EWMACHART", .ewma, 10, 10.64, 0.2, sqrt((1 - pow(0.8, 6.0)) / 9)),
            ("MACHART", .movingAverage, 10, 34.0 / 3.0, 1, 1 / sqrt(3.0))
        ]
        for (verb, kind, firstValue, lastValue, firstHalf, lastHalf) in cases {
            for width in [1.0, 6.0] {
                let label = "\(verb) \(width)"
                let command = ["\(verb) C1 1;", "MU 10;", "SIGMA 1;", "DEFTEST 1 \(width)."].joined(separator: "\n")
                let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNil(output.issue, label)
                let run = try XCTUnwrap(output.reports.first, label)
                let charts = try XCTUnwrap(run.controlCharts, label)
                let series = try XCTUnwrap(charts.first, label)
                XCTAssertEqual(series.kind, kind, label)
                XCTAssertEqual(series.points.count, 3, label)
                let first = try XCTUnwrap(series.points.first, label)
                let last = try XCTUnwrap(series.points.last, label)
                XCTAssertEqual(try XCTUnwrap(first.value, label), firstValue, accuracy: 1e-12, label)
                XCTAssertEqual(try XCTUnwrap(last.value, label), lastValue, accuracy: 1e-12, label)
                let firstLimits = try XCTUnwrap(first.limits, label)
                let lastLimits = try XCTUnwrap(last.limits, label)
                XCTAssertEqual(firstLimits.center, 10, accuracy: 1e-12, label)
                XCTAssertEqual(firstLimits.lower, 10 - width * firstHalf, accuracy: 1e-12, label)
                XCTAssertEqual(firstLimits.upper, 10 + width * firstHalf, accuracy: 1e-12, label)
                XCTAssertEqual(lastLimits.center, 10, accuracy: 1e-12, label)
                XCTAssertEqual(lastLimits.lower, 10 - width * lastHalf, accuracy: 1e-12, label)
                XCTAssertEqual(lastLimits.upper, 10 + width * lastHalf, accuracy: 1e-12, label)
                XCTAssertEqual(series.signals.map(\.index), width == 1 ? [2, 3] : [], label)
                let lines = try XCTUnwrap(run.minitabCommandLines, label)
                XCTAssertTrue(lines.contains { $0.hasPrefix("DEFTEST 1 \(width)") }, label)
                XCTAssertEqual(ControlChartTables.restore(tables: try XCTUnwrap(run.minitabTables), lines: lines),
                               run.controlCharts, label)
                let replay = try SessionCommands.execute(lines.joined(), workbook: book, sheetID: 0)
                XCTAssertNil(replay.issue, label)
                XCTAssertEqual(replay.reports.first?.controlCharts, run.controlCharts, label)
                XCTAssertEqual(replay.reports.first?.minitabTables, run.minitabTables, label)
                XCTAssertEqual(replay.reports.first?.minitabCommandLines, lines, label)
            }
        }
    }

    func testLocalDEFTESTRejectsWidthsOutsideOneThroughSixForEWMAAndMovingAverage() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n10\n14\n10".utf8), name: "Measurements")
        for verb in ["EWMACHART", "MACHART"] {
            for width in [0.5, 7.0] {
                let command = ["\(verb) C1 1;", "MU 10;", "SIGMA 1;", "DEFTEST 1 \(width)."].joined(separator: "\n")
                let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNotNil(output.issue, "\(verb) \(width)")
                XCTAssertTrue(output.reports.isEmpty, "\(verb) \(width)")
                XCTAssertEqual(output.workbook, book, "\(verb) \(width)")
            }
        }
    }

    func testProcessRunChartUsesDownwardTiesAndRowSubgroups() throws {
        let sheet = Worksheet(id: 0, name: "Ties", rowCount: 5, columns: [1, 2].map { index in
            Column(id: "C\(index)", name: "C\(index)", kind: .numeric, values: [1, 2, 2, 3, 1].map(Cell.number))
        })
        let workbook = Workbook(name: "Tests", sheets: [sheet])
        let outcome = try SessionCommands.execute("RUNCHART 1;\nRSUB C1-C2;\nMEDIANS.", workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let chart = try XCTUnwrap(outcome.reports.first?.processRunChart)
        XCTAssertEqual(chart.summary, .median)
        XCTAssertEqual(chart.points.map(\.value), [1, 2, 2, 3, 1])
        XCTAssertEqual(chart.directionRuns.observed, 4)
        XCTAssertEqual(chart.directionRuns.longest, 1)
    }

    func testOpensLegacyMPJWithNumericAndTextWorksheets() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LEGACY_SAMPLES"] else {
            throw XCTSkip("MINITAB_LEGACY_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let file = directory.appendingPathComponent("ANOVA-SALES.MPJ")
        let bytes = try Data(contentsOf: file)
        let project = try WorkbookReading.openProject(file)
        let sheets = project.workbook.sheets
        XCTAssertEqual(sheets.map(\.name), ["Sales data for ANOVA-Stacked", "Sales data for ANOVA-Unstacked"])
        XCTAssertEqual(sheets.map(\.rowCount), [60, 20])
        XCTAssertEqual(sheets[0].columns.map(\.name), ["Subscripts", "Sales (GBP)"])
        XCTAssertEqual(sheets[1].columns.map(\.name), ["Centre 1", "Centre 2", "Centre 3"])
        XCTAssertEqual(Array(sheets[0].columns[1].numbers.prefix(5)), [15.6, 14.8, 17.3, 14.7, 19.3])
        XCTAssertEqual(sheets[0].columns[1].numbers.compactMap { $0 }.reduce(0, +), 1261, accuracy: 1e-10)

        let proportions = try WorkbookReading.read(directory.appendingPathComponent("2 PROPORTION TEST.MPJ"))
        let stacked = proportions.sheets[1]
        XCTAssertEqual(stacked.rowCount, 180)
        XCTAssertEqual(stacked.columns[0].values.filter { $0 == .text("Satisfied") }.count, 151)
        XCTAssertEqual(proportions.sheets[0].columns[0].values.filter { $0 == .missing }.count, 20)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertThrowsError(try LegacyMinitabProject.read(Data(bytes.prefix(768)), name: "Truncated"))
    }

    func testOpensOriginalLegacyMTWVariants() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MTW_SAMPLES"] else {
            throw XCTSkip("MINITAB_MTW_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        func worksheet(_ path: String) throws -> Worksheet {
            let file = directory.appendingPathComponent(path)
            let original = try Data(contentsOf: file)
            let project = try WorkbookReading.openProject(file)
            XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
            XCTAssertEqual(try Data(contentsOf: file), original)
            XCTAssertEqual(project.workbook.sheets.count, 1)
            return try XCTUnwrap(project.workbook.sheets.first)
        }
        let flat = try worksheet("original/scrabble.MTW")
        XCTAssertEqual(flat.rowCount, 10)
        XCTAssertEqual(flat.columns.map { $0.values.first }, [.text("Nightingale"), .number(11), .number(16)])
        let bytes = try Data(contentsOf: directory.appendingPathComponent("original/scrabble.MTW"))
        XCTAssertThrowsError(try LegacyMinitabWorksheet.read(Data(bytes.dropLast()), name: "Truncated"))

        let earlyCompound = try worksheet("original/agechild.MTW")
        XCTAssertEqual(earlyCompound.rowCount, 35)
        XCTAssertEqual(earlyCompound.columns.map(\.name), ["fathers", "mothers"])
        XCTAssertEqual(earlyCompound.columns.map { $0.values.first }, [.number(23), .number(33)])

        let adhesive = try worksheet("vendor/AdhesiveStrength.MTW")
        XCTAssertEqual(adhesive.name, "AdhesiveStrength")
        XCTAssertEqual(adhesive.columns.map { $0.values.first }, [.number(229), .number(213)])
        let anode = try worksheet("vendor/Anode.MTW")
        XCTAssertEqual(anode.columns.map { $0.values.first }, [.number(6.56), .text("Before")])
        let dates = try worksheet("vendor/InvoiceMistakes.MTW")
        let date = try XCTUnwrap(dates.columns.first { $0.name == "Date" })
        XCTAssertEqual(date.kind, .dateSerial)
        XCTAssertEqual(date.dateDisplay, .date)
        XCTAssertEqual(date.values.first, .number(44_959))
    }

    func testImportsStoredConstantsFromOriginalLegacyWorksheetAndProject() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LEGACY_OBJECT_SAMPLES"] else {
            throw XCTSkip("MINITAB_LEGACY_OBJECT_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        for (file, expectedText) in [("File names.MTW", "Thickness.MTW"), ("MonthlyReport.MPJ", "Thickness.xlsx")] {
            let url = directory.appendingPathComponent(file)
            let original = try Data(contentsOf: url)
            let project = try WorkbookReading.openProject(url)
            let restored = try SigmaProject.decode(project.encode())
            let sheet = try XCTUnwrap(restored.workbook.sheets.first)
            let constants = try XCTUnwrap(sheet.constants)
            XCTAssertEqual(constants.keys.sorted(), [1, 2, 4, 5])
            XCTAssertEqual(constants[1]?.cell, .number(9))
            XCTAssertEqual(constants[2]?.name, "NumberFiles")
            XCTAssertEqual(constants[2]?.cell, .number(9))
            XCTAssertEqual(constants[4]?.cell, .text(expectedText))
            let result = try SessionCommands.execute("LET C2 = K1 + K2", workbook: restored.workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.worksheet.columns.first { $0.id == "C2" }?.values.first, .number(18))
            let exported = try MinitabWorksheetWriting.encode(sheet)
            let reopened = try WorkbookReading.readMinitab(exported, isProject: false)
            XCTAssertEqual(reopened.sheets.first?.constants, constants)
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testUnsafeAndDuplicateZIPPathsFailClosed() throws {
        for unsafe in ["../outside", "//root", "C:/drive", "nested\\bad"] {
            let archive = try Archive(accessMode: .create)
            try write(Data("x".utf8), path: unsafe, into: archive)
            XCTAssertThrowsError(try WorkbookReading.readMinitab(XCTUnwrap(archive.data), isProject: false)) {
                XCTAssertTrue($0.localizedDescription.contains("ZIP"), "\($0)")
            }
        }
        let archive = try Archive(accessMode: .create)
        try write(Data("{}".utf8), path: "/sheet_metadata.json", into: archive)
        try write(Data("{}".utf8), path: "sheet_metadata.json", into: archive)
        XCTAssertThrowsError(try WorkbookReading.readMinitab(XCTUnwrap(archive.data), isProject: false))
    }

    func testFixedDecimalPlacesSurviveWorksheetAndProjectExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("Visualizing Data.mwx")
        let project = try SigmaProject.decode(WorkbookReading.openProject(file).encode())
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false), (try MinitabProjectWriting.encode(project), true)] {
            let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
            for (name, places, rounded) in [("Data 3", 1, 15.1), ("Data 6", 2, 6.53)] {
                let column = try XCTUnwrap(reopened.sheets[0].columns.first { $0.name == name })
                XCTAssertEqual(column.fixedDecimalPlaces, places)
                XCTAssertEqual(column.values, sheet.columns.first { $0.name == name }?.values)
                XCTAssertEqual(column.displayText(for: column.values[0]), rounded.formatted(.number.precision(.fractionLength(places))))
                XCTAssertEqual(column.displayText(for: .number(10)), 10.0.formatted(.number.precision(.fractionLength(places))))
                XCTAssertEqual(column.editingText(for: column.values[0]), column.values[0].editingText)
            }
        }
    }

    func testExportsRealProjectWorksheetWithDatesAndValueOrder() throws {
        let source = try read("Reports.MPX").sheets[0]
        let data = try MinitabWorksheetWriting.encode(source)
        let archive = try Archive(data: data, accessMode: .read)
        XCTAssertEqual(archive.map(\.path), ["/sheet_metadata_20.json", "/sheets/0/sheet.json"])
        let opened = try WorkbookReading.readMinitab(data, isProject: false)
        var standalone = try XCTUnwrap(opened.sheets.first)
        XCTAssertNil(standalone.minitabIdentity?.uri)
        XCTAssertEqual(standalone.minitabIdentity?.id, source.minitabIdentity?.id)
        XCTAssertEqual(standalone.minitabIdentity?.columns, source.minitabIdentity?.columns)
        standalone.minitabIdentity = source.minitabIdentity
        XCTAssertEqual(standalone, source)
        XCTAssertTrue(opened.unhandled.isEmpty)
    }

    func testPreservesImportedDateFormatAcrossWorksheetProjectAndNativeSave() throws {
        let words = Column.DateFormatWords(modern: [1107574802, 0, 0, 0, 3801133],
                                           legacy14: [68260171, 0, 3801135], legacy17: [148506, 0, 3801133, 0])
        var date = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(40210)], dateDisplay: .date)
        date.importedDateFormat = words
        XCTAssertEqual(date.displayText(for: date.values[0]), "2010-02")
        XCTAssertEqual(date.editingText(for: date.values[0]), "2010-02-01")
        let sheet = Worksheet(id: 0, name: "AirPassengers", rowCount: 1, columns: [date])
        let project = SigmaProject(workbook: Workbook(name: "Passengers", sheets: [sheet]))
        let native = try JSONDecoder().decode(SigmaProject.self, from: project.encode())
        for (data, isProject) in [(try MinitabWorksheetWriting.encode(native.workbook.sheets[0]), false),
                                  (try MinitabProjectWriting.encode(native), true)] {
            let read = try WorkbookReading.readMinitab(data, isProject: isProject)
            XCTAssertEqual(read.sheets.first?.columns.first?.importedDateFormat, words)
            // Minitab reads the three generations of date masks in wire order.
            let archive = try Archive(data: data, accessMode: .read)
            var bytes = Data()
            _ = try archive.extract(XCTUnwrap(archive["/sheets/0/sheet.json"])) { bytes.append($0) }
            let json = String(decoding: bytes, as: UTF8.self)
            let start = try XCTUnwrap(json.range(of: #""ClassId":19,"AutoFormat""#)).upperBound
            let keys = ["TimeFmt14_DEP", "TimeFmt17_DEP", "TimeFmt", "Class_Version"]
            let positions = try keys.map { key in
                try XCTUnwrap(json[start...].range(of: "\"\(key)\"")).lowerBound
            }
            XCTAssertEqual(positions, positions.sorted(), isProject ? "MPX" : "MWX")
        }
        date.dateDisplay = .time
        XCTAssertNil(date.importedDateFormat)
    }

    func testExportRepairsPreviouslyWrittenFractionalMasks() throws {
        let value = 29_109.876 / 86_400
        for width in 1...3 {
            let old: [UInt32] = [0x420d20c4, UInt32(0x20e | ((width << 8 | 0x11) << 12)), 0, 0, 0x3a0000]
            let expected: [UInt32] = [0x420d20c4 | UInt32(width == 2 ? 0 : width) << 28, 0x20f20e, 0, 0, 0x3a0000]
            var column = Column(id: "C1", name: "Clock", kind: .dateSerial, values: [.number(value)], dateDisplay: .time)
            column.importedDateFormat = .init(modern: old, legacy14: nil, legacy17: nil)
            let sheet = Worksheet(id: 0, name: "Clock", rowCount: 1, columns: [column])
            let restored = try XCTUnwrap(WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(sheet), isProject: false).sheets.first?.columns.first)
            XCTAssertEqual(restored.importedDateFormat?.modern, expected)
            XCTAssertEqual(restored.displayText(for: .number(value)), column.displayText(for: .number(value)))
            XCTAssertEqual(restored.values.first?.number, value)
        }
        let dateValue = 45_659.0 + value
        var date = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(dateValue)], dateDisplay: .dateTime)
        date.importedDateFormat = .init(modern: [0x42044017, 0x0d20c209, 0x31120e2, 0, 0x3a002d], legacy14: nil, legacy17: nil)
        let sheet = Worksheet(id: 0, name: "Date", rowCount: 1, columns: [date])
        let restored = try XCTUnwrap(WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(sheet), isProject: false).sheets.first?.columns.first)
        XCTAssertEqual(restored.importedDateFormat?.modern, [0x72044017, 0x0d20c209, 0x20f20e2, 0, 0x3a002d])
        XCTAssertEqual(restored.displayText(for: .number(dateValue)), date.displayText(for: .number(dateValue)))
        XCTAssertEqual(restored.values.first?.number, dateValue)
    }

    func testExportUsesPackedMinitabFractionalEncoding() throws {
        for (display, value, expected) in [
            (Column.DateDisplay.time, 29_109.876 / 86_400, [UInt32(0x720d20c4), 0x20f20e, 0, 0, 0x3a0000]),
            (.dateTime, 45_659 + 29_109.876 / 86_400, [UInt32(0x72044017), 0x0d20c209, 0x20f20e2, 0, 0x3a002d])
        ] {
            let column = Column(id: "C1", name: "Clock", kind: .dateSerial, values: [.number(value)], dateDisplay: display)
            let sheet = Worksheet(id: 0, name: "Clock", rowCount: 1, columns: [column])
            let data = try MinitabWorksheetWriting.encode(sheet)
            let restored = try XCTUnwrap(WorkbookReading.readMinitab(data, isProject: false).sheets.first?.columns.first)
            XCTAssertEqual(restored.importedDateFormat?.modern, expected)
            XCTAssertEqual(restored.values.first?.number, value)
        }
    }

    func testCreatedDateTimePreservesVisibleYearAndSecondsAcrossNativeFiles() throws {
        for (day, seconds) in [(45_659.0, 29_109.0), (45_659.0, 29_109.876), (-1.0, 86_399.999)] {
            let value = day + seconds / 86_400
            let column = Column(id: "C1", name: "Timestamp", kind: .dateSerial,
                                values: [.number(value)], dateDisplay: .dateTime)
            let sheet = Worksheet(id: 0, name: "Clock", rowCount: 1, columns: [column])
            let expected = column.displayText(for: column.values[0])
            let project = SigmaProject(workbook: Workbook(name: "Clock", sheets: [sheet]), runs: [])
            for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false),
                                      (try MinitabProjectWriting.encode(project), true)] {
                let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
                let restored = try XCTUnwrap(reopened.sheets.first?.columns.first)
                XCTAssertEqual(restored.values.first?.number, value)
                let displayed = restored.displayText(for: .number(value))
                    .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
                XCTAssertEqual(displayed, expected)
                let sheetID = try XCTUnwrap(reopened.sheets.first?.id)
                let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: reopened, sheetID: sheetID).reports.first)
                let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
                XCTAssertEqual(plot.dateText(value)?.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: "."), expected)
            }
        }
    }

    func testDefaultImportedDurationMaskStillControlsDisplay() throws {
        let value = 129_909.876 / 86_400
        var column = Column(id: "C1", name: "Duration", kind: .dateSerial, values: [.number(value)], dateDisplay: .elapsedHours)
        column.importedDateFormat = MinitabWorksheetWriting.dateFormat(.elapsedHours)
        let sheet = Worksheet(id: 0, name: "Duration", rowCount: 1, columns: [column])
        let reopened = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(sheet), isProject: false)
        let restored = try XCTUnwrap(reopened.sheets.first?.columns.first)
        XCTAssertEqual(restored.displayText(for: .number(value)), "36:05:10")
        XCTAssertEqual(restored.values.first?.number, value)
    }

    func testCreatedDurationsExportSecondsAndMilliseconds() throws {
        let cases: [(Column.DateDisplay, Double, [UInt32])] = [
            (.elapsedHours, 129_909.0 / 86_400, [0x420d20c3, 0x20e, 0x20000000, 0, 0x3a0000]),
            (.elapsedHours, -129_909.876 / 86_400, [0x720d20c4, 0x20f20e, 0x20000000, 0, 0x3a0000]),
            (.elapsedMinutes, -129_909.876 / 86_400, [0x720e20d3, 0x20f, 0x20000000, 0, 0x3a0000]),
            (.elapsedHours, -1_000_000.0 + 0.123_456, [0x720d20c4, 0x20f20e, 0x20000000, 0, 0x3a0000])
        ]
        for (display, value, expectedWords) in cases {
            let column = Column(id: "C1", name: "Duration", kind: .dateSerial, values: [.number(value)], dateDisplay: display)
            let variable = try MinitabWorksheetWriting.variable(column, number: 1, type: 3)
            let body = try XCTUnwrap(variable["WorksheetVarBody"] as? [String: Any])
            let format = try XCTUnwrap(body["Format"] as? [String: Any])
            let detail = try XCTUnwrap(format["Value"] as? [String: Any])
            XCTAssertEqual(detail["TimeFmt"] as? [UInt32], expectedWords)
            let sheet = Worksheet(id: 0, name: "Duration", rowCount: 1, columns: [column])
            let project = SigmaProject(workbook: Workbook(name: "Duration", sheets: [sheet]), runs: [])
            for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false),
                                      (try MinitabProjectWriting.encode(project), true)] {
                let restored = try XCTUnwrap(WorkbookReading.readMinitab(data, isProject: isProject).sheets.first?.columns.first)
                XCTAssertEqual(restored.dateDisplay, display)
                XCTAssertEqual(restored.values, column.values)
                XCTAssertEqual(restored.displayText(for: .number(value)), column.displayText(for: .number(value)))
            }
        }
        var imported = Column(id: "C1", name: "Duration", kind: .dateSerial,
                              values: [.number(-129_909.876 / 86_400)], dateDisplay: .elapsedHours)
        let words: [UInt32] = [0x420d20c2, 0, 0x20000000, 0, 0x3a0000]
        imported.importedDateFormat = .init(modern: words, legacy14: nil, legacy17: nil)
        let variable = try MinitabWorksheetWriting.variable(imported, number: 1, type: 3)
        let body = try XCTUnwrap(variable["WorksheetVarBody"] as? [String: Any])
        let format = try XCTUnwrap(body["Format"] as? [String: Any])
        let detail = try XCTUnwrap(format["Value"] as? [String: Any])
        XCTAssertEqual(detail["TimeFmt"] as? [UInt32], words)
    }

    func testCreatedTimePreservesVisibleSecondsAcrossNativeFiles() throws {
        for seconds in [29_109.0, 29_109.876, 86_399.999] {
            let value = seconds / 86_400
            let column = Column(id: "C1", name: "Time", kind: .dateSerial,
                                values: [.number(value)], dateDisplay: .time)
            let sheet = Worksheet(id: 0, name: "Clock", rowCount: 1, columns: [column])
            let expected = column.displayText(for: column.values[0])
            let project = SigmaProject(workbook: Workbook(name: "Clock", sheets: [sheet]), runs: [])
            for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false),
                                      (try MinitabProjectWriting.encode(project), true)] {
                let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
                let restored = try XCTUnwrap(reopened.sheets.first?.columns.first)
                XCTAssertEqual(restored.values.first?.number, value)
                let displayed = restored.displayText(for: .number(value))
                    .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
                XCTAssertEqual(displayed, expected)
            }
        }
        var imported = Column(id: "C1", name: "Time", kind: .dateSerial,
                              values: [.number(29_109.876 / 86_400)], dateDisplay: .time)
        imported.importedDateFormat = .init(modern: [1_108_156_610, 0, 0, 0, 3_801_088], legacy14: nil, legacy17: nil)
        let sheet = Worksheet(id: 0, name: "Clock", rowCount: 1, columns: [imported])
        let data = try MinitabWorksheetWriting.encode(sheet)
        let restored = try XCTUnwrap(WorkbookReading.readMinitab(data, isProject: false).sheets.first?.columns.first)
        XCTAssertEqual(restored.displayText(for: restored.values[0]), "08:05")
        XCTAssertEqual(restored.importedDateFormat?.modern, imported.importedDateFormat?.modern)
    }

    func testExportsSparseColumnsTextGapsAndConstants() throws {
        var category = Column(id: "C3", name: "Категория", kind: .text,
                              values: [.text("Б"), .missing, .text(" "), .missing], storedRowCount: 3)
        category.columnDescription = "Контрольная группа\nСмена Б"
        category.levelOrder = [.text(" "), .text("Б")]
        var readings = Column(id: "C7", name: "C7", kind: .numeric, values: [.number(1), .missing, .number(-1), .missing],
                              storedRowCount: 4)
        readings.levelOrder = [.number(1), .number(-1)]
        let displays: [Column.DateDisplay] = [.date, .dateTime, .time, .elapsedMinutes, .elapsedHours]
        let dates = displays.enumerated().map { index, display in
            Column(id: "C\(index + 8)", name: "Дата \(index + 1)", kind: .dateSerial,
                   values: [.number(index < 2 ? 45_720.25 : 0.25), .missing, .number(0.5), .missing],
                   storedRowCount: 3, dateDisplay: display)
        }
        var sheet = Worksheet(id: 0, name: "Контроль", rowCount: 4, columns: [category, readings] + dates)
        sheet.sheetDescription = .init("Команда", "29.11.2026", "Линия 1\nСмена Б")
        sheet.constants = [5: .init(value: -1.25, name: "Scale"), 9: .init(value: nil, text: "🔧", name: "Label")]
        let saved = try MinitabWorksheetWriting.encode(sheet)
        let opened = try WorkbookReading.readMinitab(saved, isProject: false)
        var reopened = try XCTUnwrap(opened.sheets.first)
        let identity = try XCTUnwrap(reopened.minitabIdentity)
        XCTAssertNotNil(identity.id.flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(Set(identity.columns.values).count, sheet.columns.count)
        reopened.minitabIdentity = nil
        for index in [3, 4, 5, 6] {
            let display = try XCTUnwrap(sheet.columns[index].dateDisplay)
            sheet.columns[index].importedDateFormat = MinitabWorksheetWriting.dateFormat(display)
        }
        XCTAssertNotNil(reopened.columns[1].importedAutoNumericFormat)
        reopened.columns[1].importedAutoNumericFormat = nil
        XCTAssertEqual(reopened, sheet)
        sheet.columns[0].values[0] = .text(String(repeating: "A", count: 81))
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(sheet))
        sheet.columns[0] = category
        sheet.columns[1].values[0] = .number(WorkbookReading.minitabMissingNumber)
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(sheet))
    }

    func testSparseProjectRetainsSheetPathsIDsAndNextNumberWithoutGraphs() throws {
        let id = UUID().uuidString.lowercased()
        let uri = "/sheets/6/sheet"
        let link = ["Name": "Source", "Uri": uri, "Id": id]
        let root: [String: Any] = ["Worksheets": ["Items": [link]], "NextSheet": 12]
        let sheet: [String: Any] = ["MaxRows_DEP": 0, "Data": ["Columns": []]]
        let data = try MinitabWorksheetWriting.archive([("/project_metadata_20.json", root), (uri + ".json", sheet)])
        var book = try WorkbookReading.readMinitab(data, isProject: true)
        let discarded = try book.duplicateSheet(id: book.sheets[0].id)
        try book.deleteSheet(id: discarded)
        _ = try book.addSheet(name: "New")
        let native = try SigmaProject.decode(SigmaProject(workbook: book).encode())
        let exported = try MinitabProjectWriting.encode(native)
        let reopened = try WorkbookReading.readMinitab(exported, isProject: true)
        XCTAssertEqual(reopened.sheets.compactMap { $0.minitabIdentity?.uri }, [uri, "/sheets/13/sheet"])
        XCTAssertEqual(reopened.sheets.first?.minitabIdentity?.id, id)
        XCTAssertEqual(reopened.nextSheetID, 14)
    }

    func testProjectReportPersistsOrderedTextAndLiveAnalysisReference() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n2\n4\n6\n".utf8), name: "Source")
        let result = try SessionCommands.execute("DESCRIBE C1;\nGHISTOGRAM.", workbook: book, sheetID: book.sheets[0].id)
        let run = try XCTUnwrap(result.reports.first)
        let data = try SigmaProject(workbook: book, runs: [run]).encode()
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items: [[String: Any]] = [
            ["id": UUID().uuidString, "content": ["text": ["_0": "Контрольный вывод\nA < B & C > D"]]],
            ["id": UUID().uuidString, "content": ["analysis": ["runID": run.id.uuidString, "caption": "Выборка"]]],
            ["id": UUID().uuidString, "content": ["output": ["runID": run.id.uuidString,
                                                             "selection": ["graph": ["_0": 0]], "caption": "Только график"]]],
            ["id": UUID().uuidString, "content": ["output": ["runID": run.id.uuidString,
                                                             "selection": ["table": ["_0": 0]], "caption": ""]]]
        ]
        root["savedReports"] = [["id": UUID().uuidString, "title": "Отчёт об измерениях", "items": items]]
        let reopened = try SigmaProject.decode(JSONSerialization.data(withJSONObject: root))
        let resaved = try JSONSerialization.jsonObject(with: reopened.encode()) as? [String: Any]
        let reports = resaved?["savedReports"] as? [[String: Any]]
        XCTAssertEqual(reports?.first?["title"] as? String, "Отчёт об измерениях")
        let resavedItems = try XCTUnwrap(reports?.first?["items"] as? [[String: Any]])
        XCTAssertEqual(resavedItems as NSArray, items as NSArray)
        XCTAssertEqual(reopened.runs.first?.id, run.id)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let mpx = try MinitabProjectWriting.encode(reopened)
        let archive = try Archive(data: mpx, accessMode: .read)
        func children(of row: Int) throws -> [[String: Any]] {
            let entry = try XCTUnwrap(archive["/reports/1/reportitems/\(row)/item.json"])
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            let nativeRow = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(nativeRow["Items"] as? [[String: Any]])
        }
        let analysis = try children(of: 2)
        XCTAssertEqual(analysis.compactMap { $0["ItemType"] as? Int }, [1, 1, 2])
        let graph = try children(of: 3)
        let table = try children(of: 4)
        XCTAssertEqual(graph.compactMap { $0["ItemType"] as? Int }, [1, 2])
        XCTAssertEqual(table.compactMap { $0["ItemType"] as? Int }, [1])
        XCTAssertEqual(graph[0]["PropertyBag"] as? [String: String], analysis[1]["PropertyBag"] as? [String: String])
        XCTAssertEqual(table[0]["PropertyBag"] as? [String: String], analysis[0]["PropertyBag"] as? [String: String])
        try mpx.write(to: file)
        let imported = try WorkbookReading.openProject(file)
        XCTAssertEqual(imported.reports, reopened.reports)
        XCTAssertEqual(imported.runs.first?.minitabTables, run.minitabTables)
        XCTAssertEqual(imported.runs.first?.minitabGraphs, run.minitabGraphs)
    }

    func testMPXRoundTripPreservesRelatedFilesAndWebPages() throws {
        let links = [
            ["document_type": "FILE", "path": "C:\\Quality\\Procedure.pdf", "description": "Procedure"],
            ["document_type": "ADDRESS", "path": "https://example.org/results", "description": "Результаты"]
        ]
        let root: [String: Any] = [
            "Worksheets": ["Items": [["Name": "Data", "Uri": "/sheets/0/sheet"]]],
            "ExtraInformation": ["related_documents": links]
        ]
        let sheet: [String: Any] = ["MaxRows_DEP": 0, "Data": ["Columns": []]]
        let input = try MinitabWorksheetWriting.archive([("/project_metadata_20.json", root), ("/sheets/0/sheet.json", sheet)])
        let imported = try WorkbookReading.readMinitab(input, isProject: true)
        let project = try SigmaProject.decode(SigmaProject(workbook: imported).encode())
        let output = try MinitabProjectWriting.encode(project)
        let archive = try Archive(data: output, accessMode: .read)
        let entry = try XCTUnwrap(archive["/project_metadata_20.json"])
        var metadata = Data()
        _ = try archive.extract(entry) { metadata.append($0) }
        let exported = try XCTUnwrap(JSONSerialization.jsonObject(with: metadata) as? [String: Any])
        let extra = try XCTUnwrap(exported["ExtraInformation"] as? [String: Any])
        XCTAssertEqual(extra["related_documents"] as? [[String: String]], links)
    }

    func testMPXExportProtectsProjectReportsAndModelCollections() throws {
        let link = ["Name": "Data", "Uri": "/sheets/0/sheet"]
        for (key, items, warning) in [
            ("Reports", [["Name": "Отчёт"]], "Отчёты Minitab"),
            ("Models", [["Items": [["Name": "Модель"]]]], "Сохранённые модели Minitab")
        ] as [(String, [[String: Any]], String)] {
            let root: [String: Any] = ["Worksheets": ["Items": [link]], key: ["Items": items]]
            let sheet: [String: Any] = ["MaxRows_DEP": 0, "Data": ["Columns": []]]
            let input = try MinitabWorksheetWriting.archive([("/project_metadata_20.json", root), ("/sheets/0/sheet.json", sheet)])
            let workbook = try WorkbookReading.readMinitab(input, isProject: true)
            let project = try SigmaProject.decode(SigmaProject(workbook: workbook).encode())
            XCTAssertThrowsError(try MinitabProjectWriting.validateExport(project)) {
                XCTAssertTrue($0.localizedDescription.contains(warning))
            }
            XCTAssertThrowsError(try MinitabProjectWriting.encode(project))
        }
    }

    func testTableReportRetainsColumnReferencesAcrossRepeatedMPXExport() throws {
        let book = try DelimitedWorkbook.read(Data("First,Second\n1,2\n".utf8), name: "Data")
        let info = try SessionCommands.execute("INFO C2 C1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(info.issue)
        var project = SigmaProject(workbook: book, runs: info.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        for _ in 0..<2 {
            try MinitabProjectWriting.encode(project).write(to: file)
            project = try WorkbookReading.openProject(file)
            XCTAssertEqual(project.runs.first?.minitabSourceColumns, ["C2", "C1"])
        }
        let run = try XCTUnwrap(project.runs.first)
        let original = try XCTUnwrap(run.minitabGraphCommand)
        let bytes = try XCTUnwrap(original.members[try XCTUnwrap(original.tableGroupPath)])
        _ = try project.workbook.addSheet(name: "Other")
        try project.workbook.deleteSheet(id: book.sheets[0].id)
        try MinitabProjectWriting.encode(project).write(to: file)
        let historical = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertNil(historical.worksheetID)
        XCTAssertTrue(historical.title.contains("прежняя версия"))
        let saved = try XCTUnwrap(historical.minitabGraphCommand)
        XCTAssertEqual(saved.members[try XCTUnwrap(saved.tableGroupPath)], bytes)
    }

    func testExportsProjectWithSheetsHistoryAndOriginalTables() throws {
        let official = try fixture("Reports.MPX")
        let originalBytes = try Data(contentsOf: official)
        var project = try WorkbookReading.openProject(official)
        let description = Worksheet.Description("Автор проекта", "2026-11-29", "Первая строка\nВторая строка")
        project.workbook.projectDescription = description
        _ = try project.workbook.addSheet(name: "Контроль")
        let added = try XCTUnwrap(project.workbook.sheets.last)
        let commands = try SessionCommands.execute("LET C3 = 12", workbook: project.workbook, sheetID: added.id)
        XCTAssertNil(commands.issue)
        project.workbook = commands.workbook
        project.sessionHistory = commands.history
        let sheet = commands.worksheet
        project.runs.append(AnalysisRun(title: "Контрольный расчёт", worksheet: sheet.name, worksheetID: sheet.id,
                                        worksheetRevision: sheet.dataRevision, inputs: ["C3"], metrics: [.init("Mean", 12)]))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let originalID = try XCTUnwrap(project.workbook.minitabProjectID)
        XCTAssertEqual(reopened.workbook.minitabProjectID, originalID)
        XCTAssertEqual(reopened.workbook.projectDescription, description)
        XCTAssertEqual(reopened.workbook.sheets.map(\.name), ["ShippingData", "Контроль"])
        let expectedColumns = project.workbook.sheets.map { sheet in
            sheet.columns.map { column in
                var expected = column
                expected.storedRowCount = column.dataRowCount
                return expected
            }
        }
        var reopenedColumns = reopened.workbook.sheets.map(\.columns)
        XCTAssertEqual(reopenedColumns.map(\.count), expectedColumns.map(\.count))
        if reopenedColumns.map(\.count) == expectedColumns.map(\.count) {
            for sheet in reopenedColumns.indices {
                for column in reopenedColumns[sheet].indices where expectedColumns[sheet][column].importedAutoNumericFormat == nil {
                    reopenedColumns[sheet][column].importedAutoNumericFormat = nil
                }
            }
        }
        XCTAssertEqual(reopenedColumns, expectedColumns)
        XCTAssertEqual(reopened.workbook.minitabHistory, (project.workbook.minitabHistory ?? []) + ["LET C3 = 12"])
        XCTAssertTrue(reopened.workbook.unhandled.isEmpty)
        XCTAssertEqual(reopened.runs.map(\.id), project.runs.map(\.id))
        XCTAssertEqual(reopened.runs.map(\.worksheetID), [0, 0, 1])
        XCTAssertEqual(reopened.runs[0].minitabGraphCommand, project.runs[0].minitabGraphCommand)
        let command = try XCTUnwrap(project.runs[1].minitabGraphCommand)
        XCTAssertNotNil(command.members["commands/5/groups/6/group.json"])
        XCTAssertEqual(reopened.runs[1].minitabGraphCommand, command)
        XCTAssertEqual(reopened.runs[1].minitabTables, project.runs[1].minitabTables)
        XCTAssertEqual(reopened.runs[1].minitabCommandLines, project.runs[1].minitabCommandLines)
        XCTAssertEqual(reopened.runs.last?.minitabTables?.first?.rows, [[.text("Mean"), .number(12)]])
        XCTAssertEqual(try Data(contentsOf: official), originalBytes)
    }

    func testLiveFormulaExportRetainsReferencesAndCalculationMode() throws {
        for isProject in [false, true] {
            let book = try WorkbookReading.readMinitab(formulaArchive(isProject: isProject, manual: isProject), isProject: isProject)
            let edited = try SessionCommands.execute("LET C1[1] = 8", workbook: book, sheetID: 0)
            XCTAssertNil(edited.issue)
            let source = edited.worksheet
            let data = isProject ? try MinitabProjectWriting.encode(SigmaProject(workbook: edited.workbook))
                : try MinitabWorksheetWriting.encode(source, manualFormulas: edited.workbook.usesManualFormulas)
            let opened = try WorkbookReading.readMinitab(data, isProject: isProject)
            let sheet = try XCTUnwrap(opened.sheets.first)
            XCTAssertEqual(opened.usesManualFormulas, isProject)
            XCTAssertEqual(sheet.formulas, source.formulas)
            XCTAssertEqual(sheet.constants, source.constants)
            XCTAssertEqual(sheet.columns.map(\.values), source.columns.map(\.values))
            let updated = try SessionCommands.execute(isProject ? "LET C1[1] = 10\nCFNOW" : "LET C1[1] = 10", workbook: opened, sheetID: sheet.id)
            XCTAssertNil(updated.issue)
            XCTAssertEqual(updated.worksheet.columns[1].numbers, [28.75,13.75])
            XCTAssertEqual(updated.worksheet.constants?[9]?.value, 42.5)
        }
    }

    func testMinitabImportsConstantsAndLiveFormulasFromWorksheetAndProject() throws {
        for isProject in [false, true] {
            let data = try formulaArchive(isProject: isProject, manual: isProject)
            let book = try WorkbookReading.readMinitab(data, isProject: isProject)
            XCTAssertTrue(book.unhandled.isEmpty, book.unhandled.joined(separator: "\n"))
            XCTAssertEqual(book.usesManualFormulas, isProject)
            let sheet = book.sheets[0]
            XCTAssertEqual(sheet.columns.map(\.id), ["C1", "C3", "C4"])
            XCTAssertEqual(sheet.columns[1].numbers, [9, 14]) // Cached value intentionally differs from the expression.
            XCTAssertEqual(sheet.constants?[5]?.value, 2.5)
            XCTAssertEqual(sheet.constants?[5]?.name, "Scale")
            XCTAssertEqual(sheet.constants?[2]?.cell, .text("QA#"))
            XCTAssertEqual(sheet.constants?[7]?.kind, .text)
            XCTAssertEqual(sheet.constants?[7]?.cell, .missing)
            XCTAssertEqual(sheet.constants?[8]?.cell, .missing)
            XCTAssertEqual(sheet.formulas?["C3"]?.dependencies, ["C1", "K5"])
            XCTAssertEqual(sheet.formulas?["C4"]?.dependencies, ["C3", "K2"])
            XCTAssertEqual(sheet.formulas?["K9"]?.dependencies, ["C3"])

            let edit = try SessionCommands.execute("LET C1[1] = 8", workbook: book, sheetID: 0)
            XCTAssertNil(edit.issue)
            let project = try SigmaProject.decode(SigmaProject(workbook: edit.workbook).encode())
            XCTAssertEqual(project.workbook, edit.workbook)
            if isProject {
                XCTAssertEqual(edit.worksheet.columns[1].numbers, [9, 14])
                XCTAssertEqual(edit.worksheet.formulas?["C3"]?.stale, true)
                XCTAssertEqual(edit.worksheet.formulas?["K9"]?.stale, true)
            }
            let result = isProject
                ? try SessionCommands.execute("CFNOW", workbook: project.workbook, sheetID: 0)
                : edit
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.worksheet.columns[1].numbers, [23.75, 13.75])
            XCTAssertEqual(result.worksheet.columns[2].values, [.text("🔧QA#23.75"), .text("🔧QA#13.75")])
            XCTAssertEqual(result.worksheet.constants?[9]?.value, 37.5)
            XCTAssertNil(result.worksheet.formulas?["C3"]?.stale)
        }
    }

    func testMinitabKeepsCachedValuesWhenFormulaGraphCannotBeRecalculated() throws {
        let data = try formulaArchive(isProject: false, manual: false, cyclic: true)
        let book = try WorkbookReading.readMinitab(data, isProject: false)
        XCTAssertEqual(book.sheets[0].columns[1].numbers, [9, 14])
        XCTAssertEqual(book.sheets[0].columns[2].values, [.text("A"), .text("B")])
        XCTAssertEqual(book.sheets[0].formulas?.keys.sorted(), ["K9"])
        var legacy = SigmaProject(workbook: book)
        legacy.workbook.sheets[0].unimportedConstantCount = nil
        var restored = try SigmaProject.decode(legacy.encode())
        XCTAssertEqual(restored.workbook.sheets[0].unimportedConstantCount, 1)
        restored.workbook.sheets[0].name = "Смена"
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(restored))
        XCTAssertThrowsError(try MinitabWorksheetWriting.encode(restored.workbook.sheets[0])) { error in
            XCTAssertTrue(error.localizedDescription.contains("Смена"))
        }
        XCTAssertEqual(book.unhandled.count, 2)
        XCTAssertTrue(book.unhandled.contains(where: { $0.contains("формулы без пересчёта (2)") }))
        XCTAssertTrue(book.unhandled.contains(where: { $0.contains("константы без импорта (1)") }))
    }

    func testMinitabNumericBlobReadsLittleEndianAndRejectsInvalidReferences() throws {
        func data(link: String, bytes: Data) throws -> Data {
            let archive = try Archive(accessMode: .create)
            let meta = ["Worksheet": ["Name": "Blob values", "Uri": "/sheets/0/sheet"]]
            let sheet: [String: Any] = ["MaxRows_DEP": 4, "Data": ["Columns": [[
                "WorksheetVarBody": ["Name": "Scores", "Format": ["Key": 1],
                                     "VarData": ["Data": 1, "VarDataBody": [
                                        "CellCt": 3, "ColCt": 1, "HasNumericData": true,
                                        "HasTextData": false, "NumericData": link
                                     ]]]
            ]]]]
            try write(JSONSerialization.data(withJSONObject: meta), path: "/sheet_metadata_20.json", into: archive)
            try write(JSONSerialization.data(withJSONObject: sheet), path: "/sheets/0/sheet.json", into: archive)
            try write(bytes, path: "/blobs/blob1", into: archive)
            return try XCTUnwrap(archive.data)
        }
        var bytes = Data()
        for value in [1.5, -2.0, 1.23456e30] {
            var bits = value.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { bytes.append(contentsOf: $0) }
        }
        let valid = try WorkbookReading.readMinitab(data(link: "/blobs/blob1?size=3", bytes: bytes), isProject: false)
        XCTAssertEqual(valid.sheets[0].columns[0].numbers, [1.5, -2, nil, nil])
        XCTAssertTrue(valid.unhandled.isEmpty)
        for link in ["/blobs/blob1?size=2", "/blobs/blob2?size=3", "/blobs/../blobs/blob1?size=3"] {
            XCTAssertThrowsError(try WorkbookReading.readMinitab(data(link: link, bytes: bytes), isProject: false))
        }
        XCTAssertThrowsError(try WorkbookReading.readMinitab(data(link: "/blobs/blob1?size=3", bytes: bytes.dropLast()), isProject: false))
    }

    func testMinitabTextBlobReadsUnicodeAndChecksCellBoundaries() throws {
        func open(_ bytes: Data, link: String = "/blobs/blob1?size=3", member: String = "/blobs/blob1") throws -> Workbook {
            let archive = try Archive(accessMode: .create)
            let meta = ["Worksheet": ["Name": "Text blob", "Uri": "/sheets/0/sheet"]]
            let sheet: [String: Any] = ["MaxRows_DEP": 4, "Data": ["Columns": [[
                "WorksheetVarBody": ["Name": "Labels", "Format": ["Key": 3],
                                     "VarData": ["Data": 2, "VarDataBody": [
                                        "CellCt": 3, "ColCt": 1, "HasNumericData": false,
                                        "HasTextData": true, "TextData": link
                                     ]]]
            ]]]]
            try write(JSONSerialization.data(withJSONObject: meta), path: "/sheet_metadata_20.json", into: archive)
            try write(JSONSerialization.data(withJSONObject: sheet), path: "/sheets/0/sheet.json", into: archive)
            try write(bytes, path: member, into: archive)
            return try WorkbookReading.readMinitab(XCTUnwrap(archive.data), isProject: false)
        }
        var bytes = Data([0xff, 0xfe])
        bytes += try XCTUnwrap("Москва\u{0}\u{0}測定🔧\u{0}".data(using: .utf16LittleEndian))
        let workbook = try open(bytes)
        XCTAssertEqual(workbook.sheets[0].columns[0].values, [.text("Москва"), .missing, .text("測定🔧"), .missing])
        XCTAssertTrue(workbook.unhandled.isEmpty)
        let sheetMember = "/sheets/0/sheet/blob1"
        let sheetBlob = try open(bytes, link: sheetMember + "?size=3", member: sheetMember)
        XCTAssertEqual(sheetBlob, workbook)
        let otherSheet = "/sheets/1/sheet/blob1"
        XCTAssertThrowsError(try open(bytes, link: otherSheet + "?size=3", member: otherSheet))
        XCTAssertThrowsError(try open(bytes, link: "/blobs/blob1?size=4"))
        XCTAssertThrowsError(try open(bytes.dropLast(2)))
        XCTAssertThrowsError(try open(bytes + Data([0, 0])))
    }

    /// Synthetic archive using the member names and variable references observed in Minitab.
    private func formulaArchive(isProject: Bool, manual: Bool, cyclic: Bool = false) throws -> Data {
        let uri = "/sheets/6/sheet"
        func variable(_ id: Int, _ name: String, _ values: [Any], text: Bool = false, constant: Bool = false) -> [String: Any] {
            ["VarId": ["Variable": constant ? 2 : 3, "VarId": id], "WorksheetVarBody": [
                "Name": name, "Format": ["Key": text ? 3 : 1], "VarData": ["Data": text ? 2 : 1, "VarDataBody": [
                    "CellCt": values.count, "ColCt": 1, "HasNumericData": !text, "HasTextData": text,
                    text ? "TextData" : "NumericData": values
                ]]
            ]]
        }
        func node(_ path: String, _ expression: String, _ bindings: [(String, String)], children: [[String: Any]] = []) -> [String: Any] {
            ["ClassId": 1319, "WorksheetVar": uri + path, "Formula": expression,
             "VarPos": bindings.map { ["Key": (expression as NSString).range(of: $0.0).location, "Value": uri + $0.1] },
             "ChildNodes": children]
        }
        let link = ["Name": "Measurements", "Uri": uri]
        let meta: [String: Any] = isProject ? ["Worksheets": ["Items": [link]]] : ["Worksheet": link]
        let source = "/Data/Columns/0", product = "/Data/Columns/1", label = "/Data/Columns/2"
        let prefix = "/Data/Constants/1", scale = "/Data/Constants/0", total = "/Data/Constants/4"
        let labelNode = node(label, #"CONCATENATE("🔧",K2,TEXT('Old Product'))"#,
                             [("K2", prefix), ("'Old Product'", product)])
        var productNode = cyclic
            ? node(product, "C3 + 1", [("C3", product)], children: [labelNode])
            : node(product, "FORMULA 'Old Product' = ROUND(('Old Source' + 1,5) * K5;2)",
                   [("'Old Product'", product), ("'Old Source'", source), ("K5", scale)], children: [labelNode])
        if !cyclic {
            productNode["ListSeparator"] = ";"
            productNode["DecimalSymbol"] = ","
        }
        let totalNode = cyclic ? node(total, "MAXIMUM(C1)", [("C1", source)]) : node(total, "SUM(C3)", [("C3", product)])
        var constants = [variable(5, "Scale", [2.5], constant: true),
                         variable(2, "Prefix", ["QA#"], text: true, constant: true),
                         variable(7, "", [""], text: true, constant: true),
                         variable(8, "", [1.23456e30], constant: true),
                         variable(9, "Total", [23], constant: true)]
        if cyclic { constants.append(["VarId": ["Variable": 2, "VarId": 1]]) }
        let sheet: [String: Any] = ["MaxRows_DEP": 2, "Data": [
            "Columns": [variable(1, "Source", [2, 4]), variable(3, "Product", [9, 14]), variable(4, "Label", ["A", "B"], text: true)],
            "Constants": constants, "FormulaManager": ["UpdateAutomatically": !manual, "SetNodes": [productNode, totalNode]]
        ]]
        let archive = try Archive(accessMode: .create)
        try write(JSONSerialization.data(withJSONObject: meta), path: isProject ? "project_metadata.json" : "sheet_metadata.json", into: archive)
        try write(JSONSerialization.data(withJSONObject: sheet), path: uri + ".json", into: archive)
        return try XCTUnwrap(archive.data)
    }

    private func read(_ name: String) throws -> Workbook {
        try WorkbookReading.read(fixture(name))
    }

    private func fixture(_ name: String) throws -> URL {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        return URL(fileURLWithPath: folder, isDirectory: true).appending(path: name)
    }

    private func write(_ data: Data, path: String, into archive: Archive) throws {
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
            data.subdata(in: Int(position)..<Int(position) + size)
        }
    }
}
