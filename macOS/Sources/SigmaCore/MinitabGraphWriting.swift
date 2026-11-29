import Foundation

struct MinitabGraphWriting {
    enum Kind: String {
        case histogram, boxplot, individual, interval, timeSeries
    }

    struct Documents {
        let kind: Kind
        let graphPath: String
        let graph: [String: Any]
        let figurePath: String
        let figure: [String: Any]
        let commandLinks: [String]
    }

    let base: String
    let index: Int
    var figurePath: String { base + "/figures/\(index + 1)/figure" }
    var graphPath: String { base + "/graphs/\(index + 3)/graph" }
    var figureLink: String { figurePath + "/Figure" }
    var graphsheetLink: String { figureLink + "/GraphModels/0/XCol/Graphsheet" }

    func documents(figure: [String: Any], title: String, worksheetID: String, worksheetName: String,
                   kind: Kind, statement: String, variables: [[String: Any]],
                   annotations: [[String: Any]] = [], sourceSheet: String? = nil,
                   subcommands: [[String: Any]] = []) -> Documents {
        let attachedSheet = sourceSheet ?? graphsheetLink
        let figureList = Self.element(77, type: 3).merging([
            "AutoSpace": true, "AutoPosition": true, "NumFigRows": 1, "NumFigCols": 1, "FigureNextID": 1,
            "Figures": [figureLink], "XMin": 0, "XMax": 1, "YMin": 0, "YMax": 1, "Class_Version": [1, 6, 1]
        ]) { _, value in value }
        let attached = !variables.isEmpty
        let body = Self.element(131).merging([
            "Title": title, "Type_DEP": 1213223495, "FitWindow": true, "FigureListNextID": 1,
            "Graphsheets": attached ? [attachedSheet] : [], "WorksheetDependencies": worksheetID.isEmpty ? [] : [worksheetID],
            "FigureList": [figureList], "GraphicsLinkID": index, "GraphMagPercent": 100, "UseOpenGLDriver": true,
            "AnnotationSet": ["ClassId": 0, "UseDataCoordinates": true,
                              "ElementCt": annotations.count, "GraphElements": annotations], "Class_Version": [1, 7, 1]
        ]) { _, value in value }
        let histogram = kind == .histogram
        let verb: String
        let options: [String]
        let keyType: Int
        switch kind {
        case .timeSeries: (verb, options, keyType) = ("TSPLOT", [], 8)
        case .histogram: (verb, options, keyType) = ("HIST", ["YFREQUENCY"], 3)
        case .boxplot: (verb, options, keyType) = ("BOXPLOT", ["IQRBOX", "OUTLIER"], 17)
        case .individual: (verb, options, keyType) = ("INDPLOT", ["INDIVIDUAL"], 18)
        case .interval: (verb, options, keyType) = ("INTPLOT", ["INTBAR"], 18)
        }
        let defaultSubcommands: [[String: Any]] = options.enumerated().map { offset, name in
            ["ClassId": 10, "CmndName": name,
             "CompleteCmnd": name + (offset == options.count - 1 ? ".\n" : ";\n"),
             "ArgPatternName": histogram ? "" : "NONAME", "SubCmnds": [], "InputArgs": [], "OutputArgs": [],
             "Class_Version": [1, 1, 1]]
        }
        let commandKey: [String: Any] = [
            "ClassId": kind == .timeSeries ? 379 : (histogram ? 238 : 202), "CommandType": 0,
            "Frequencies": ["ClassId": 57, "FreqencyCols": [], "VarFreqs": [], "Class_Version": [1, 1]],
            "MiniCmnd": ["ClassId": 5, "CmndName": verb,
                         "CompleteCmnd": statement + "\n", "ArgPatternName": "", "SubCmnds": defaultSubcommands + subcommands,
                         "MatrixPlot": false, "NumMatrRows": 0, "NumMatrCols": 0,
                         "GraphicsGroups": [Self.graphicsGroup(variables)],
                         "Class_Version": [1, 1]],
            "WorksheetId": worksheetID, "OriginatingWorksheetTitle": worksheetName, "LiveLinked": false,
            "FigureList": [graphPath + "/Graph/FigureList/0"], "IsInteractive": histogram,
            "Class_Version": histogram || kind == .timeSeries ? [1, 2, 1, 4] : [1, 1, 1, 2, 1, 4]
        ]
        let links: [[String: Any]] = attached ? [
            ["KeyType_DEP": 0, "Key": 0, "Value": attachedSheet],
            ["KeyType_DEP": keyType, "Key": commandKey, "Value": attachedSheet]
        ] : []
        let commandLinks = attached ? [graphPath + "/CmndsToGraphsheets/1/Key"] : []
        let graph: [String: Any] = [
            "Format": 19, "LiveLinked": false, "WorksheetClosed": false, "GraphicsLinkID": index, "Graph": body,
            "CmndsToGraphsheets": links, "FigureCmnds": commandLinks,
            "Word_DEP": 0, "CreationDate": 0, "LastSavedDate": 0, "Version": 20200604.0,
            "SaveAsVersion": 20200604.0, "OSVersion_DEP": 0, "CodePage_DEP": 0
        ]
        return .init(kind: kind, graphPath: graphPath, graph: graph, figurePath: figurePath,
                     figure: ["Figure": figure], commandLinks: commandLinks)
    }

    static func graphsheet(_ columns: [Column], rows: Int) throws -> [String: Any] {
        let sheet = Worksheet(id: 0, name: "", rowCount: rows, columns: columns)
        let payload = try MinitabWorksheetWriting.document(sheet)
        guard var graphsheet = payload["Data"] as? [String: Any] else { throw WorkbookReading.archiveError }
        graphsheet["ClassId"] = 132
        graphsheet["Class_Version"] = [1, 7]
        return graphsheet
    }

    static func columnArgument(_ variable: [String: Any]) -> [String: Any] {
        ["ClassId": 0, "ArgType": 3, "RangeArg": NSNull(), "WorksheetVar": variable]
    }

    static func graphicsGroup(_ variables: [[String: Any]]) -> [String: Any] {
        let arguments = variables.map(columnArgument)
        return ["ClassId": 4, "MaxNumAxisArgs": 0, "AxisFunctions": Array(repeating: 0, count: variables.count),
                "AxisArgs": arguments]
    }

    static func reference(to path: String, index: Int) -> [String: Any] {
        ["ClassId": 434, "DefaultBody": false, "VarId": variableID(index, attached: true),
         "WorksheetVarBody": path + "/WorksheetVarBody", "WorksheetVar": path,
         "Id": "", "Class_Version": [1, 2]]
    }

    static func element(_ classID: Int, type: Int = 0) -> [String: Any] {
        ["ClassId": classID, "ElementType": type, "Drawable": false, "Floating": false,
         "IsSelectable": true, "PreprocessingComplete": true, "Index": 0, "ShowToolTips": true]
    }

    static var emptyAxis: [String: Any] {
        ["ClassId": 133, "ObjectType": 3, "VarEntered": 0, "CanBeChanged": true,
         "Graphsheet": NSNull(), "WorksheetVar": NSNull(), "Class_Version": [1, 1]]
    }

    static func variableID(_ index: Int, attached: Bool = false) -> [String: Any] {
        ["ClassId": 440, "Variable": 3, "Copy": false, "Attached": attached, "VarId": index]
    }

    static func setting(_ value: Double) -> [String: Any] {
        ["ClassId": 134, "ObjectType": 2, "VarEntered": 0, "CanBeChanged": true, "Graphsheet": NSNull(),
         "WorksheetVar": NSNull(), "Numeric": true, "Value": value, "Class_Version": [1, 1]]
    }

    static func scaleState(axis: Int, type: Int) -> [String: Any] {
        ["ClassId": 64, "StateType": 3, "Axis": setting(Double(axis)), "Type": setting(1),
         "CalcScaleType": type, "UserEntered": false, "Class_Version": [3, 2, 3]]
    }

    static func scale(axis: Int, minimum: Double, maximum: Double) -> [String: Any] {
        element(axis == 1 ? 178 : 179, type: axis == 1 ? 12 : 13).merging([
            "DataMin": minimum, "DataMax": maximum, "Show": true, "Active": true,
            "TickSpec": 0, "LowAxisLineVisible": true, "LowMajorTicksVisible": true, "LowTickLabelsVisible": true,
            "LowMinorTicksVisible": false, "MinorTickValues": [], "Class_Version": [1, 1, 1, 2, 1, 1]
        ]) { _, value in value }
    }

    static func axisLabel(_ text: String, axis: Int) throws -> [String: Any] {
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
