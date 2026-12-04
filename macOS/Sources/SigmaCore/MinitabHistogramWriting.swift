import Foundation

enum MinitabHistogramWriting {
    static func frequency(bins: [HistogramBin], title: String, xAxis: String, base: String, index: Int,
                          worksheetID: String, worksheetName: String, archivedSource: Column?,
                          annotations: MinitabTTestGraphAnnotations? = nil) throws -> MinitabGraphWriting.Documents {
        let histogram = MinitabProjectGraph.Histogram(xAxis: xAxis, yAxis: "Frequency",
            panels: [.init(label: "", bins: bins, fit: [])], sharedY: false)
        return try document(histogram, title: title, base: base, index: index, worksheetID: worksheetID,
                            worksheetName: worksheetName, archivedSource: archivedSource, annotations: annotations)
    }

    static func document(_ histogram: MinitabProjectGraph.Histogram, title: String, base: String, index: Int,
                         worksheetID: String, worksheetName: String, archivedSource: Column? = nil,
                         annotations: MinitabTTestGraphAnnotations? = nil) throws -> MinitabGraphWriting.Documents {
        guard histogram.isValid, histogram.panels.allSatisfy({ panel in
            panel.bins.allSatisfy { $0.count <= WorkbookReading.maxCells }
        }) else {
            throw WorkbookReading.archiveError
        }
        let panels = histogram.panels
        let grouped = panels.count > 1
        let hasFit = panels.contains { !$0.fit.isEmpty }
        let sampleSizes = panels.map { $0.bins.reduce(0) { $0 + $1.count } }
        guard sampleSizes.allSatisfy({ (1...WorkbookReading.maxCells).contains($0) }) else {
            throw Statistics.rangeError
        }
        let export = MinitabGraphWriting(base: base, index: index)
        var sourceReference = MinitabGraphWriting.emptyAxis
        if let archivedSource {
            // The graphsheet is a snapshot with no reference into the editable worksheet.
            let rowCount = archivedSource.dataRowCount
            let column = Column(id: "C1", name: histogram.xAxis, kind: .numeric,
                                values: Array(archivedSource.values.prefix(rowCount)), storedRowCount: rowCount)
            sourceReference["Graphsheet"] = try MinitabGraphWriting.graphsheet([column], rows: rowCount)
            sourceReference["WorksheetVar"] = MinitabGraphWriting.reference(to: export.graphsheetLink + "/Columns/0", index: 1)
        }
        let xRanges = panels.map { panel in
            let lower = panel.bins[0].lower
            let upper = panel.bins[panel.bins.count - 1].upper
            return min(lower, panel.fit.first?.x ?? lower)...max(upper, panel.fit.last?.x ?? upper)
        }
        let yMaxima = panels.map { panel in
            max(Double(panel.bins.map(\.count).max() ?? 1), panel.fit.map(\.y).max() ?? 0)
        }
        let xRange = xRanges.dropFirst().reduce(xRanges[0]) {
            min($0.lowerBound, $1.lowerBound)...max($0.upperBound, $1.upperBound)
        }
        let annotatedX = annotations?.extent(in: xRange) ?? xRange
        let commonYMax = yMaxima.max() ?? 1
        let models = try panels.enumerated().map { offset, panel in
            let bins = panel.bins
            let modelLink = export.figureLink + "/GraphModels/\(offset)"
            let counts = bins.map { Double($0.count) }
            let edges = [bins[0].lower] + bins.map(\.upper)
            return MinitabGraphWriting.element(240).merging([
                "IncludeXInLabels": true, "ShowData": true, "GroupIndex": -1, "PanelColGroupNumber": grouped ? offset : -1,
                "XDataMin": xRanges[offset].lowerBound, "XDataMax": xRanges[offset].upperBound,
                "YDataMin": 0, "YDataMax": yMaxima[offset],
                "XCol": sourceReference, "YCol": MinitabGraphWriting.emptyAxis, "ZCol": MinitabGraphWriting.emptyAxis,
                "Rows": ["ClassId": 433, "UseAllRows": true, "RowCt": archivedSource?.dataRowCount ?? 0,
                         "Rows": [], "BlockSize": 0, "Blocks": [], "Class_Version": [2]],
                "NumBins": bins.count, "CutPointCol": try numericColumn(edges),
                "MidPointCol": try numericColumn(bins.map { $0.lower * 0.5 + $0.upper * 0.5 }),
                "BarPosCol": try numericColumn(bins.flatMap { [$0.lower, $0.upper] }),
                "BinCountCol": try numericColumn(counts),
                "DoubledBinCountCol": try numericColumn(counts.flatMap { [$0, $0] }), "BinRowMap": [],
                "XYZColumns": [
                    coordinates(x: modelLink + "/BarPosCol", y: modelLink + "/DoubledBinCountCol"),
                    coordinates(x: modelLink + "/MidPointCol", y: modelLink + "/BinCountCol")
                ],
                "IncludeOutputTable": false, "ShowDataLabels": true, "Class_Version": [1, 1, 3, 1]
            ]) { _, value in value }
        }
        let scaleX = MinitabGraphWriting.scaleState(axis: 1, type: 3)
        let scaleY = MinitabGraphWriting.scaleState(axis: 2, type: 2)
        let labelX = try MinitabGraphWriting.axisLabel(histogram.xAxis, axis: 1)
        let labelY = try MinitabGraphWriting.axisLabel(histogram.yAxis, axis: 2)
        let frames = panels.enumerated().map { offset, panel in
            let frame = MinitabGraphWriting.element(0).merging([
                "XScale": MinitabGraphWriting.scale(axis: 1, minimum: annotatedX.lowerBound, maximum: annotatedX.upperBound),
                "YScale": MinitabGraphWriting.scale(axis: 2, minimum: 0, maximum: histogram.sharedY ? commonYMax : yMaxima[offset]),
                "ZScale": NSNull(), "XReference": [], "YReference": [], "XPtile": [], "YPtile": [],
                "Class_Version": [1, 2, 1, 1]
            ]) { _, value in value }
            let label = MinitabGraphWriting.element(0, type: 56).merging([
                "PanelLabel": panel.label, "Show": !panel.label.isEmpty, "Active": true, "Tag": "Panels",
                "PanelLabelLocation": 1, "Class_Version": [2, 1, 1]
            ]) { _, value in value }
            return MinitabGraphWriting.element(160).merging([
                "Index": offset, "PanelLabel": label, "GraphModels": [offset], "Frame": frame,
                "FrameType": 1, "ShowDataRegion": true, "Class_Version": [1, 1]
            ]) { _, value in value }
        }
        let bars = MinitabGraphWriting.element(0).merging([
            "DataRepType": 4, "Show": true, "Active": true, "Tag": "Bars",
            "DataRepID": 0, "ModelAttrIndex": 0, "OverlayMode": 0, "RequiresRawData": false,
            "DataRepState": ["ClassId": 44, "UserEntered": false, "Class_Version": [1, 1, 1, 2]],
            "Class_Version": [1, 1, 1, 3, 1, 1]
        ]) { _, value in value }
        var representations = [["Key": 4, "Value": bars]]
        if hasFit {
            let xyOut = panels.map { panel in
                var xy: [String: Any] = ["Model_Size_DEP": panels.count]
                for model in panels.indices {
                    let points = model == 0 ? panel.fit : []
                    xy[String(model)] = ["X": [points.map(\.x)], "Y": [points.map(\.y)]]
                }
                return xy
            }
            let secondary = panels.map { _ in Array(repeating: false, count: panels.count) }
            let fit = MinitabGraphWriting.element(0).merging([
                "DataRepType": 23, "Show": true, "Active": true, "Tag": "Distribution Fit",
                "DataRepID": 2, "ModelAttrIndex": 0, "OverlayMode": 0, "RequiresRawData": false,
                "DataVectorsPopulated": true, "ShowCurve": true, "SkipBegin": 0, "SkipEnd": 0,
                "XYOut_Size_DEP": xyOut.count, "XYOut": xyOut, "IsXSecondary": secondary, "IsYSecondary": secondary,
                "DataCount": sampleSizes.map { [[Double($0)]] },
                "DataRepState": ["ClassId": 72, "UserEntered": true, "NumDistParms": 2,
                                 "DistributionType": ["ClassId": 0, "DistributionType": 1],
                                 "Class_Version": [1, 2, 2, 1, 2]],
                "Class_Version": [1, 3, 3, 1, 3, 1, 1]
            ]) { _, value in value }
            representations.append(["Key": 23, "Value": fit])
        }
        representations += annotations?.representations(startingAt: hasFit ? 3 : 1, x: annotatedX, y: 0...commonYMax) ?? []
        var figure = MinitabGraphWriting.element(239, type: 2)
        figure.merge([
            "GraphModels": models, "ScaleStates": [scaleX, scaleY], "AxisLabelStates": [labelX, labelY],
            "Panels": frames, "PanelNextID": panels.count, "PanelAutoPosition": true,
            "DataRepList": [MinitabGraphWriting.element(105).merging(["GraphType": 3, "PanelIndices": Array(panels.indices),
                                                "DataReps": representations, "Class_Version": [1, 1, 1]]) { _, right in right }],
            "Legends": [], "OutputElements": [], "GraphicsGroups": [],
            "XScaleShared": grouped, "YScaleShared": histogram.sharedY, "ScalesShared": true,
            "ShowPanelLabels": panels.contains { !$0.label.isEmpty },
            "FigureStateType": 2, "FigureState": ["ClassId": 143, "UnitDist": hasFit ? -2 : -1, "ModelDist": 0,
                                                 "NoDTitle": true, "Class_Version": [2, 1, 7]],
            "Class_Version": [2, 2, 8, 1]
        ]) { _, value in value }

        return export.documents(figure: figure, title: title, worksheetID: worksheetID, worksheetName: worksheetName,
                                kind: .histogram, statement: archivedSource.map { "HIST \($0.id);" } ?? "",
                                variables: [sourceReference["WorksheetVar"] as? [String: Any]].compactMap { $0 })
    }

    private static func numericColumn(_ data: [Double]) throws -> [String: Any] {
        let column = Column(id: "C1", name: "C1", kind: .numeric, values: data.map(Cell.number))
        var variable = try MinitabWorksheetWriting.variable(column, number: 0, type: 3, identifier: "")
        variable["VarId"] = MinitabGraphWriting.variableID(0)
        return variable
    }

    private static func coordinates(x: String, y: String) -> [String: Any] {
        func reference(_ path: String) -> [String: Any] {
            ["ClassId": 434, "DefaultBody": false, "VarId": MinitabGraphWriting.variableID(0),
             "WorksheetVarBody": path + "/WorksheetVarBody", "WorksheetVar": NSNull(), "Id": "", "Class_Version": [1, 2]]
        }
        return ["ClassId": 0, "XCols": [reference(x)], "YCols": [reference(y)], "ZCols": []]
    }

}
