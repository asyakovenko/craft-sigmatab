import Foundation

enum MinitabHistogramWriting {
    struct Documents {
        let graphPath: String
        let graph: [String: Any]
        let figurePath: String
        let figure: [String: Any]
        let command: [String: Any]
    }

    static func frequency(bins: [HistogramBin], title: String, xAxis: String, base: String, index: Int,
                          worksheetID: String, worksheetName: String, archivedSource: Column?) throws -> Documents {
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

        let figurePath = base + "/figures/\(index + 1)/figure"
        let graphPath = base + "/graphs/\(index + 3)/graph"
        let figureLink = figurePath + "/Figure"
        let modelLink = figureLink + "/GraphModels/0"
        let graphsheetLink = modelLink + "/XCol/Graphsheet"
        let variableLink = graphsheetLink + "/Columns/0"
        let commandLink = graphPath + "/CmndsToGraphsheets/1/Key"
        var sourceReference: [String: Any] = emptyAxis
        if let archivedSource {
            // The graphsheet is a snapshot with no reference into the editable worksheet.
            let rowCount = archivedSource.dataRowCount
            let column = Column(id: "C1", name: xAxis, kind: .numeric,
                                values: Array(archivedSource.values.prefix(rowCount)), storedRowCount: rowCount)
            let sheet = Worksheet(id: 0, name: "", rowCount: rowCount, columns: [column])
            let payload = try MinitabWorksheetWriting.document(sheet)
            guard var graphsheet = payload["Data"] as? [String: Any] else { throw WorkbookReading.archiveError }
            graphsheet["ClassId"] = 132
            graphsheet["Class_Version"] = [1, 7]
            sourceReference["Graphsheet"] = graphsheet
            sourceReference["WorksheetVar"] = [
                "ClassId": 434, "DefaultBody": false, "VarId": variableID(1, attached: true),
                "WorksheetVarBody": variableLink + "/WorksheetVarBody", "WorksheetVar": variableLink,
                "Id": "", "Class_Version": [1, 2]
            ]
        }
        var model = element(240)
        model.merge([
            "IncludeXInLabels": true, "ShowData": true, "GroupIndex": -1, "PanelColGroupNumber": -1,
            "XDataMin": first.lower, "XDataMax": last.upper, "YDataMin": 0, "YDataMax": yMax,
            "XCol": sourceReference, "YCol": emptyAxis, "ZCol": emptyAxis,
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
        let scaleX = scaleState(axis: 1, type: 3)
        let scaleY = scaleState(axis: 2, type: 2)
        let labelX = try axisLabel(xAxis, axis: 1)
        let labelY = try axisLabel("Frequency", axis: 2)
        let frame = element(0).merging([
            "XScale": scale(axis: 1, minimum: first.lower, maximum: last.upper),
            "YScale": scale(axis: 2, minimum: 0, maximum: yMax), "ZScale": NSNull(),
            "XReference": [], "YReference": [], "XPtile": [], "YPtile": [], "Class_Version": [1, 2, 1, 1]
        ]) { _, value in value }
        let bars = element(0).merging([
            "DataRepType": 4, "Show": true, "Active": true, "Tag": "Bars",
            "DataRepID": 0, "ModelAttrIndex": 0, "OverlayMode": 0, "RequiresRawData": false,
            "DataRepState": ["ClassId": 44, "UserEntered": false, "Class_Version": [1, 1, 1, 2]],
            "Class_Version": [1, 1, 1, 3, 1, 1]
        ]) { _, value in value }
        var figure = element(239, type: 2)
        figure.merge([
            "GraphModels": [model], "ScaleStates": [scaleX, scaleY], "AxisLabelStates": [labelX, labelY],
            "Panels": [element(160).merging(["PanelLabel": ["PanelLabel": "", "Show": false],
                                            "GraphModels": [0], "Frame": frame, "FrameType": 1,
                                            "ShowDataRegion": true, "Class_Version": [1, 1]]) { _, right in right }],
            "DataRepList": [element(105).merging(["GraphType": 3, "PanelIndices": [0],
                                                "DataReps": [["Key": 4, "Value": bars]], "Class_Version": [1, 1, 1]]) { _, right in right }],
            "Legends": [], "OutputElements": [], "GraphicsGroups": [],
            "XScaleShared": false, "YScaleShared": false, "ScalesShared": true, "ShowPanelLabels": false,
            "FigureStateType": 2, "FigureState": ["ClassId": 143, "UnitDist": -1, "ModelDist": 0,
                                                 "NoDTitle": true, "Class_Version": [2, 1, 7]],
            "Class_Version": [2, 2, 8, 1]
        ]) { _, value in value }

        let figureList = element(77, type: 3).merging([
            "AutoSpace": true, "AutoPosition": true, "NumFigRows": 1, "NumFigCols": 1, "FigureNextID": 1,
            "Figures": [figureLink], "XMin": 0, "XMax": 1, "YMin": 0, "YMax": 1, "Class_Version": [1, 6, 1]
        ]) { _, value in value }
        let sheetLinks = archivedSource == nil ? [] : [graphsheetLink]
        let dependencies = worksheetID.isEmpty ? [] : [worksheetID]
        let body = element(131).merging([
            "Title": title, "Type_DEP": 1213223495, "FitWindow": true, "FigureListNextID": 1,
            "Graphsheets": sheetLinks, "WorksheetDependencies": dependencies, "FigureList": [figureList],
            "GraphicsLinkID": index, "GraphMagPercent": 100, "UseOpenGLDriver": true,
            "AnnotationSet": ["ClassId": 0, "ElementCt": 0, "GraphElements": []],
            "Class_Version": [1, 7, 1]
        ]) { _, value in value }
        let statement = archivedSource.map { "HIST \($0.id);" } ?? "HIST."
        let subcommand: [String: Any] = [
            "ClassId": 10, "CmndName": "YFREQUENCY", "CompleteCmnd": "YFREQUENCY.\n",
            "ArgPatternName": "", "SubCmnds": [], "InputArgs": [], "OutputArgs": [], "Class_Version": [1, 1, 1]
        ]
        let arguments: [[String: Any]] = archivedSource == nil ? [] : [
            ["ClassId": 0, "ArgType": 3, "RangeArg": NSNull(), "WorksheetVar": sourceReference["WorksheetVar"] ?? NSNull()]
        ]
        let commandKey: [String: Any] = [
            "ClassId": 238, "CommandType": 0, "Frequencies": ["ClassId": 57, "FreqencyCols": [], "VarFreqs": [], "Class_Version": [1, 1]],
            "MiniCmnd": ["ClassId": 5, "CmndName": "HIST", "CompleteCmnd": statement + "\n", "ArgPatternName": "",
                         "SubCmnds": [subcommand], "MatrixPlot": false, "NumMatrRows": 0, "NumMatrCols": 0,
                         "GraphicsGroups": [["ClassId": 4, "MaxNumAxisArgs": 0, "AxisFunctions": [0], "AxisArgs": arguments]],
                         "Class_Version": [1, 1]],
            "WorksheetId": worksheetID, "OriginatingWorksheetTitle": worksheetName, "LiveLinked": false,
            "FigureList": [graphPath + "/Graph/FigureList/0"], "IsInteractive": true, "Class_Version": [1, 2, 1, 4]
        ]
        let links: [[String: Any]] = archivedSource == nil ? [] : [
            ["KeyType_DEP": 0, "Key": 0, "Value": graphsheetLink],
            ["KeyType_DEP": 3, "Key": commandKey, "Value": graphsheetLink]
        ]
        let graph: [String: Any] = [
            "Format": 19, "LiveLinked": false, "WorksheetClosed": false, "GraphicsLinkID": index, "Graph": body,
            "CmndsToGraphsheets": links, "FigureCmnds": archivedSource == nil ? [] : [commandLink],
            "Word_DEP": 0, "CreationDate": 0, "LastSavedDate": 0, "Version": 20200604.0,
            "SaveAsVersion": 20200604.0, "OSVersion_DEP": 0, "CodePage_DEP": 0
        ]
        return Documents(graphPath: graphPath, graph: graph, figurePath: figurePath,
                         figure: ["Figure": figure], command: ["Cmnds": archivedSource == nil ? [] : [commandLink]])
    }

    private static func element(_ classID: Int, type: Int = 0) -> [String: Any] {
        ["ClassId": classID, "ElementType": type, "Drawable": false, "Floating": false,
         "IsSelectable": true, "PreprocessingComplete": true, "Index": 0, "ShowToolTips": true]
    }

    private static var emptyAxis: [String: Any] {
        ["ClassId": 133, "ObjectType": 3, "VarEntered": 0, "CanBeChanged": true,
         "Graphsheet": NSNull(), "WorksheetVar": NSNull(), "Class_Version": [1, 1]]
    }

    private static func variableID(_ index: Int, attached: Bool = false) -> [String: Any] {
        ["ClassId": 440, "Variable": 3, "Copy": false, "Attached": attached, "VarId": index]
    }

    private static func numericColumn(_ data: [Double]) throws -> [String: Any] {
        let column = Column(id: "C1", name: "C1", kind: .numeric, values: data.map(Cell.number))
        var variable = try MinitabWorksheetWriting.variable(column, number: 0, type: 3, identifier: "")
        variable["VarId"] = variableID(0)
        return variable
    }

    private static func coordinates(x: String, y: String) -> [String: Any] {
        func reference(_ path: String) -> [String: Any] {
            ["ClassId": 434, "DefaultBody": false, "VarId": variableID(0),
             "WorksheetVarBody": path + "/WorksheetVarBody", "WorksheetVar": NSNull(), "Id": "", "Class_Version": [1, 2]]
        }
        return ["ClassId": 0, "XCols": [reference(x)], "YCols": [reference(y)], "ZCols": []]
    }

    private static func setting(_ value: Double) -> [String: Any] {
        ["ClassId": 134, "ObjectType": 2, "VarEntered": 0, "CanBeChanged": true, "Graphsheet": NSNull(),
         "WorksheetVar": NSNull(), "Numeric": true, "Value": value, "Class_Version": [1, 1]]
    }

    private static func scaleState(axis: Int, type: Int) -> [String: Any] {
        ["ClassId": 64, "StateType": 3, "Axis": setting(Double(axis)), "Type": setting(1),
         "CalcScaleType": type, "UserEntered": false, "Class_Version": [3, 2, 3]]
    }

    private static func scale(axis: Int, minimum: Double, maximum: Double) -> [String: Any] {
        element(axis == 1 ? 178 : 179, type: axis == 1 ? 12 : 13).merging([
            "DataMin": minimum, "DataMax": maximum, "Show": true, "Active": true,
            "TickSpec": 0, "LowAxisLineVisible": true, "LowMajorTicksVisible": true, "LowTickLabelsVisible": true,
            "LowMinorTicksVisible": false, "MinorTickValues": [], "Class_Version": [1, 1, 1, 2, 1, 1]
        ]) { _, value in value }
    }

    private static func axisLabel(_ text: String, axis: Int) throws -> [String: Any] {
        let column = Column(id: "C1", name: "C1", kind: .text, values: [.text(text)])
        var label = emptyAxis
        label["VarEntered"] = 3
        label["WorksheetVar"] = try MinitabWorksheetWriting.variable(column, number: 0, type: 3, identifier: "")
        return ["ClassId": 41, "Axis": setting(Double(axis)), "Secondary": setting(0),
                "DisplayPos": setting(1), "Model": setting(0), "NumberOfLevels": 1,
                "AxisLabel": ["ClassId": 441, "LabelText": label, "LabelNumeric": emptyAxis, "Values": [],
                              "CommandToFindA": "LABEL", "Class_Version": [1, 1]],
                "AxisLabels": [], "Class_Version": [1, 1]]
    }
}
