import XCTest
import Foundation
@testable import SigmaCore
@testable import CraftSigmaTab

final class TimeSeriesAreaFormTests: XCTestCase {
    func testTimeSeriesAxisFormMapsIndexAndCleansStampColumns() throws {
        let stamp = Column(id: "C2", name: "Stamp", kind: .text, values: [.text("s1"), .text("s2")])
        let other = Column(id: "C3", name: "Other", kind: .numeric, values: [1, 2].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Data", rowCount: 2, columns: [stamp, other])

        var form = TimeSeriesAxisFields.Form()
        form.mode = .index
        form.indexStart = " -5 "
        form.increment = "2"
        let axis = try form.axis(in: sheet)
        XCTAssertEqual(axis, TimeSeriesAxis.Settings(start: -5, increment: 2))
        XCTAssertEqual(axis.index(for: 5), 3)
        XCTAssertNil(axis.scale)

        form.mode = .stamps
        form.stamps = ["C2", "C2", "C999"]
        form.sanitize(for: sheet)
        XCTAssertEqual(form.stamps, ["C2", nil, nil])
        XCTAssertEqual(try form.axis(in: sheet), TimeSeriesAxis.Settings(scale: .stamps([stamp])))

        var duplicate = form
        duplicate.stamps = ["C2", "C2", nil]
        XCTAssertThrowsError(try duplicate.axis(in: sheet))
        duplicate.mode = .index
        duplicate.increment = "0"
        XCTAssertThrowsError(try duplicate.axis(in: sheet))
    }

    func testTimeSeriesFormSanitizesStaleTextAndDuplicateColumnsBeforeIDReuse() throws {
        var sheet = Worksheet(id: 1, name: "Data", rowCount: 3, columns: [
            Column(id: "C1", name: "Primary", kind: .numeric, values: [1, 2, 3].map(Cell.number)),
            Column(id: "C2", name: "Extra", kind: .numeric, values: [4, 5, 6].map(Cell.number)),
            Column(id: "C3", name: "Group", kind: .text, values: ["A", "A", "B"].map(Cell.text)),
            Column(id: "C4", name: "Second extra", kind: .numeric, values: [7, 8, 9].map(Cell.number))
        ])
        var form = TimeSeriesPlotFields.Form()
        form.primaryID = "C2"
        form.additionalSeries = ["C2", "C3", "C4", "C999"]
        form.secondary = ["C2", "C3", "C999"]
        form.grouping = ["C3", "C3", "C999"]
        form.panels = ["C4", "C999", "C4"]
        form.axis.mode = .stamps
        form.axis.stamps = ["C3", "C3", "C999"]
        form.sanitize(for: sheet)
        XCTAssertEqual(form.additionalSeries, Set(["C2", "C4"]))
        XCTAssertEqual(form.secondary, Set(["C2"]))
        XCTAssertEqual(form.grouping, ["C3", nil, nil])
        XCTAssertEqual(form.panels, ["C4", nil, nil])
        XCTAssertEqual(form.axis.stamps, ["C3", nil, nil])
        let encoded = try JSONEncoder().encode(form)
        XCTAssertEqual(try JSONDecoder().decode(TimeSeriesPlotFields.Form.self, from: encoded), form)

        try sheet.deleteColumn(id: "C2")
        form.sanitize(for: sheet)
        XCTAssertNil(form.primaryID)
        XCTAssertEqual(form.additionalSeries, Set(["C4"]))
        XCTAssertTrue(form.secondary.isEmpty)
        try sheet.addColumn(name: "Replacement", kind: .numeric)
        XCTAssertEqual(sheet.columns.last?.id, "C2")
        XCTAssertFalse(form.additionalSeries.contains("C2"))
        XCTAssertFalse(form.secondary.contains("C2"))
    }

    func testTimeSeriesFormRunMapsOptionsAndIgnoresHiddenSecondaryAxis() throws {
        let sheet = Worksheet(id: 1, name: "Series", rowCount: 8, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [1, 2, 3, 4, 5, 6, 7, 8].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .numeric, values: [8, 7, 6, 5, 4, 3, 2, 1].map(Cell.number)),
            Column(id: "C3", name: "Group", kind: .text, values: ["X", "X", "X", "X", "Y", "Y", "Y", "Y"].map(Cell.text)),
            Column(id: "C4", name: "Panel", kind: .text, values: ["P", "P", "P", "P", "Q", "Q", "Q", "Q"].map(Cell.text))
        ])
        let book = Workbook(name: "Series", sheets: [sheet])
        let primary = sheet.columns[0]
        var single = TimeSeriesPlotFields.Form()
        single.secondary = ["C1"]
        single.options.secondaryY = .init(columnIDs: ["C1"], title: "Old")
        single.primaryID = "C2"
        let restoredSingle = try JSONDecoder().decode(TimeSeriesPlotFields.Form.self, from: JSONEncoder().encode(single))
        XCTAssertEqual(restoredSingle.primaryID, "C2")
        XCTAssertThrowsError(try restoredSingle.run(primary: primary, in: sheet, subset: nil, cancellation: {}))
        single.primaryID = primary.id
        let singleRun = try single.run(primary: primary, in: sheet, subset: nil, cancellation: {})
        XCTAssertNil(try XCTUnwrap(singleRun.timeSeriesPlot).options.secondaryY)

        var form = TimeSeriesPlotFields.Form()
        form.additionalSeries = ["C2"]
        form.options.layout = .overlay
        form.options.title = "Продажи"
        form.options.connect = false
        form.options.symbols = true
        form.options.project = true
        form.options.omitMissingGroups = true
        form.options.commonY = true
        form.options.showLegend = false
        form.options.yGrid = false
        form.options.xGrid = true
        form.secondary = ["C2"]
        form.secondaryTitle = "Правая"
        form.grouping = ["C3", nil, nil]
        form.panels = ["C4", nil, nil]
        form.useLowess = true
        form.fraction = "0,75"
        form.steps = "2"
        form.smoothGroups = true
        form.axis.mode = .index
        form.axis.indexStart = "-5"
        form.axis.increment = "2"
        let run = try form.run(primary: primary, in: sheet, subset: nil, cancellation: {})
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertEqual(run.title, "Продажи")
        XCTAssertEqual(run.inputs, ["A", "B"])
        XCTAssertEqual(plot.series.map(\.name), ["A", "B"])
        XCTAssertEqual(plot.options.layout, .overlay)
        XCTAssertEqual(plot.options.timeAxis, TimeSeriesAxis.Settings(start: -5, increment: 2))
        XCTAssertEqual(plot.options.secondaryY?.columnIDs, ["C2"])
        XCTAssertEqual(plot.options.secondaryY?.title, "Правая")
        XCTAssertEqual(plot.options.secondaryY?.references, [Double]())
        XCTAssertEqual(plot.options.omitMissingGroups, true)
        XCTAssertEqual(plot.options.commonY, true)
        XCTAssertFalse(plot.options.connect)
        XCTAssertTrue(plot.options.symbols && plot.options.project && plot.options.xGrid)
        XCTAssertFalse(plot.options.showLegend || plot.options.yGrid)
        XCTAssertEqual(plot.grouping, ["Group"])
        XCTAssertEqual(plot.groupNames, ["X", "Y"])
        XCTAssertEqual(plot.facets.map(\.title), ["P", "Q"])
        XCTAssertEqual(plot.facets.map(\.rows), [[0, 1, 2, 3], [4, 5, 6, 7]])
        let smoother = try XCTUnwrap(plot.smoothers?.first)
        XCTAssertEqual(smoother.options, Lowess.Options(fraction: 0.75, steps: 2))
        XCTAssertEqual(smoother.grouping, ["Group"])

        let project = SigmaProject(workbook: book, runs: [run])
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored.runs.first?.timeSeriesPlot, plot)
    }

    func testTimeSeriesFormKeepsOriginalIndexOnlyWithRequestedGaps() throws {
        let sheet = Worksheet(id: 1, name: "Gaps", rowCount: 4, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [1, 2, 3, 4].map(Cell.number))
        ])
        let primary = sheet.columns[0]
        let subset = TimeSeriesPlot.Subset(include: true, rows: [1, 3])
        var form = TimeSeriesPlotFields.Form()
        form.axis.mode = .index
        form.axis.indexStart = "-5"
        form.axis.increment = "2"
        let compact = try form.run(primary: primary, in: sheet, subset: subset, cancellation: {})
        let compactPlot = try XCTUnwrap(compact.timeSeriesPlot)
        XCTAssertFalse(compactPlot.options.preserveGaps)
        XCTAssertFalse(compactPlot.usesOriginalIndex)
        XCTAssertEqual(compactPlot.facets[0].rows, [0, 2])
        XCTAssertEqual(compactPlot.options.timeAxis.index(for: 2), -3)

        form.options.preserveGaps = true
        let gaps = try form.run(primary: primary, in: sheet, subset: subset, cancellation: {})
        let gapsPlot = try XCTUnwrap(gaps.timeSeriesPlot)
        XCTAssertTrue(gapsPlot.options.preserveGaps)
        XCTAssertTrue(gapsPlot.usesOriginalIndex)
        XCTAssertEqual(gapsPlot.facets[0].rows, [0, 2])
        XCTAssertEqual(gapsPlot.options.timeAxis.index(for: 3), -1)
    }

    func testAreaGraphFormSanitizesStaleAndDuplicateSeriesKeepingLayerOrder() throws {
        var sheet = Worksheet(id: 1, name: "Area", rowCount: 3, columns: [
            Column(id: "C1", name: "Trade", kind: .numeric, values: [3, 4, 3].map(Cell.number)),
            Column(id: "C2", name: "Food", kind: .numeric, values: [6, 2, 7].map(Cell.number)),
            Column(id: "C3", name: "Note", kind: .text, values: ["a", "b", "c"].map(Cell.text)),
            Column(id: "C4", name: "Metals", kind: .numeric, values: [1, 3, 1].map(Cell.number))
        ])
        var form = AreaGraphForm()
        form.series = ["C4", "C3", "C999", "C1", "C4", "C2"]
        form.panels = ["C3", "C999"]
        form.axis.mode = .stamps
        form.axis.stamps = ["C3", "C3", "C999"]
        form.sanitize(for: sheet)
        XCTAssertEqual(form.series, ["C4", "C1", "C2"])
        XCTAssertEqual(form.panels, Set(["C3"]))
        XCTAssertEqual(form.axis.stamps, ["C3", nil, nil])
        let encoded = try JSONEncoder().encode(form)
        XCTAssertEqual(try JSONDecoder().decode(AreaGraphForm.self, from: encoded), form)

        try sheet.deleteColumn(id: "C4")
        XCTAssertThrowsError(try form.run(in: sheet))
        form.sanitize(for: sheet)
        XCTAssertEqual(form.series, ["C1", "C2"])
        try sheet.addColumn(name: "Replacement", kind: .numeric)
        XCTAssertEqual(sheet.columns.last?.id, "C4")
        XCTAssertEqual(form.series, ["C1", "C2"])
    }

    func testAreaGraphFormRunMapsStackOrderOptionsAndSavesResult() throws {
        let book = Workbook(name: "Area", sheets: [Worksheet(id: 1, name: "Area", rowCount: 3, columns: [
            Column(id: "C1", name: "Trade", kind: .numeric, values: [3, 4, 3].map(Cell.number)),
            Column(id: "C2", name: "Food", kind: .numeric, values: [6, 2, 7].map(Cell.number)),
            Column(id: "C3", name: "Metals", kind: .numeric, values: [1, 3, 1].map(Cell.number)),
            Column(id: "C4", name: "Group", kind: .text, values: ["A", "A", "B"].map(Cell.text))
        ])])
        let sheet = book.sheets[0]
        var form = AreaGraphForm()
        form.series = ["C3", "C1", "C2"]
        form.panels = ["C4"]
        form.legend = false
        form.options.separatePanels = true
        form.options.orderByVariation = false
        form.axis.mode = .index
        form.axis.indexStart = "10"
        form.axis.increment = "5"
        let run = try form.run(in: sheet, lowerY: 0, upperY: 12)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertEqual(plot.series.map(\.name), ["Metals", "Trade", "Food"])
        XCTAssertEqual(plot.areaBands(at: 0).map { $0?.base }, [9, 6, 0])
        XCTAssertEqual(plot.areaBands(at: 0).map { $0?.total }, [10, 9, 6])
        XCTAssertEqual(plot.facets.map(\.title), ["A", "B"])
        XCTAssertEqual(plot.facets.map(\.rows), [[0, 1], [2]])
        XCTAssertEqual(plot.options.timeAxis, TimeSeriesAxis.Settings(start: 10, increment: 5))
        XCTAssertEqual(plot.options.area?.orderByVariation, false)
        XCTAssertEqual(plot.options.area?.separatePanels, true)
        XCTAssertEqual(plot.options.area?.lowerY, 0.0)
        XCTAssertEqual(plot.options.area?.upperY, 12.0)
        XCTAssertEqual(plot.options.layout, .overlay)
        XCTAssertEqual(plot.options.showLegend, false)
        XCTAssertFalse(plot.options.connect || plot.options.symbols)
        XCTAssertEqual(plot.options.title, TimeSeriesPlot.areaTitle)
        XCTAssertEqual(plot.options.yTitle, "Значение")
        XCTAssertEqual(plot.yDomain(indices: Array(plot.series.indices), facet: plot.facets[0], secondary: false), 0...12)
        XCTAssertEqual(run.title, TimeSeriesPlot.areaTitle)
        XCTAssertEqual(run.inputs, ["Metals", "Trade", "Food"])
        XCTAssertEqual(run.minitabSourceColumns, ["C3", "C1", "C2", "C4"])

        let project = SigmaProject(workbook: book, runs: [run])
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored.runs.first?.timeSeriesPlot, plot)
        XCTAssertEqual(restored.runs.first?.minitabSourceColumns, ["C3", "C1", "C2", "C4"])
        XCTAssertFalse(restored.isOutdated(try XCTUnwrap(restored.runs.first)))
        var changed = book
        try changed.sheets[0].editCell(row: 0, columnID: "C1", text: "5")
        XCTAssertTrue(SigmaProject(workbook: changed, runs: [run]).isOutdated(run))
    }
}
