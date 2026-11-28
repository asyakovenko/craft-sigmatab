import Foundation

enum MinitabHistogramWriting {
    static func frequency(bins: [HistogramBin], title: String, xAxis: String, base: String, index: Int,
                          worksheetID: String, worksheetName: String, archivedSource: Column?,
                          annotations: MinitabTTestGraphAnnotations? = nil) throws -> MinitabGraphWriting.Documents {
        guard let first = bins.first, let last = bins.last, bins.count <= 2_048,
              (last.upper - first.lower).isFinite, bins.allSatisfy({
                  $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper && $0.count >= 0
                      && $0.count <= WorkbookReading.maxCells
              }), zip(bins, bins.dropFirst()).allSatisfy({ $0.upper == $1.lower }) else {
            throw WorkbookReading.archiveError
        }
        let total = bins.reduce(0) { $0 + $1.count }
        guard (1...WorkbookReading.maxCells).contains(total) else { throw Statistics.rangeError }
        let edges = [first.lower] + bins.map(\.upper)
        let midpoints = bins.map { $0.lower * 0.5 + $0.upper * 0.5 }
        let counts = bins.map { Double($0.count) }
        let positions = bins.flatMap { [$0.lower, $0.upper] }
        let doubled = counts.flatMap { [$0, $0] }
        let yMax = counts.max() ?? 1

        let export = MinitabGraphWriting(base: base, index: index)
        let modelLink = export.figureLink + "/GraphModels/0"
        var sourceReference = MinitabGraphWriting.emptyAxis
        if let archivedSource {
            // The graphsheet is a snapshot with no reference into the editable worksheet.
            let rowCount = archivedSource.dataRowCount
            let column = Column(id: "C1", name: xAxis, kind: .numeric,
                                values: Array(archivedSource.values.prefix(rowCount)), storedRowCount: rowCount)
            sourceReference["Graphsheet"] = try MinitabGraphWriting.graphsheet([column], rows: rowCount)
            sourceReference["WorksheetVar"] = MinitabGraphWriting.reference(to: export.graphsheetLink + "/Columns/0", index: 1)
        }
        var model = MinitabGraphWriting.element(240)
        model.merge([
            "IncludeXInLabels": true, "ShowData": true, "GroupIndex": -1, "PanelColGroupNumber": -1,
            "XDataMin": first.lower, "XDataMax": last.upper, "YDataMin": 0, "YDataMax": yMax,
            "XCol": sourceReference, "YCol": MinitabGraphWriting.emptyAxis, "ZCol": MinitabGraphWriting.emptyAxis,
            "Rows": ["ClassId": 433, "UseAllRows": true, "RowCt": archivedSource?.dataRowCount ?? 0,
                     "Rows": [], "BlockSize": 0, "Blocks": [], "Class_Version": [2]],
            "NumBins": bins.count, "MidPointCol": try numericColumn(midpoints), "CutPointCol": try numericColumn(edges),
            "BarPosCol": try numericColumn(positions), "BinCountCol": try numericColumn(counts),
            "DoubledBinCountCol": try numericColumn(doubled), "BinRowMap": [],
            "XYZColumns": [
                coordinates(x: modelLink + "/BarPosCol", y: modelLink + "/DoubledBinCountCol"),
                coordinates(x: modelLink + "/MidPointCol", y: modelLink + "/BinCountCol")
            ],
            "IncludeOutputTable": false, "ShowDataLabels": true, "Class_Version": [1, 1, 3, 1]
        ]) { _, value in value }
        let scaleX = MinitabGraphWriting.scaleState(axis: 1, type: 3)
        let scaleY = MinitabGraphWriting.scaleState(axis: 2, type: 2)
        let labelX = try MinitabGraphWriting.axisLabel(xAxis, axis: 1)
        let labelY = try MinitabGraphWriting.axisLabel("Frequency", axis: 2)
        let dataRange = first.lower...last.upper
        let xRange = annotations?.extent(in: dataRange) ?? dataRange
        let frame = MinitabGraphWriting.element(0).merging([
            "XScale": MinitabGraphWriting.scale(axis: 1, minimum: xRange.lowerBound, maximum: xRange.upperBound),
            "YScale": MinitabGraphWriting.scale(axis: 2, minimum: 0, maximum: yMax), "ZScale": NSNull(),
            "XReference": [], "YReference": [], "XPtile": [], "YPtile": [], "Class_Version": [1, 2, 1, 1]
        ]) { _, value in value }
        let bars = MinitabGraphWriting.element(0).merging([
            "DataRepType": 4, "Show": true, "Active": true, "Tag": "Bars",
            "DataRepID": 0, "ModelAttrIndex": 0, "OverlayMode": 0, "RequiresRawData": false,
            "DataRepState": ["ClassId": 44, "UserEntered": false, "Class_Version": [1, 1, 1, 2]],
            "Class_Version": [1, 1, 1, 3, 1, 1]
        ]) { _, value in value }
        let representations = [["Key": 4, "Value": bars]] +
            (annotations?.representations(startingAt: 1, x: xRange, y: 0...yMax) ?? [])
        var figure = MinitabGraphWriting.element(239, type: 2)
        figure.merge([
            "GraphModels": [model], "ScaleStates": [scaleX, scaleY], "AxisLabelStates": [labelX, labelY],
            "Panels": [MinitabGraphWriting.element(160).merging(["PanelLabel": ["PanelLabel": "", "Show": false],
                                            "GraphModels": [0], "Frame": frame, "FrameType": 1,
                                            "ShowDataRegion": true, "Class_Version": [1, 1]]) { _, right in right }],
            "DataRepList": [MinitabGraphWriting.element(105).merging(["GraphType": 3, "PanelIndices": [0],
                                                "DataReps": representations, "Class_Version": [1, 1, 1]]) { _, right in right }],
            "Legends": [], "OutputElements": [], "GraphicsGroups": [],
            "XScaleShared": false, "YScaleShared": false, "ScalesShared": true, "ShowPanelLabels": false,
            "FigureStateType": 2, "FigureState": ["ClassId": 143, "UnitDist": -1, "ModelDist": 0,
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
