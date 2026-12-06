import Foundation

enum MinitabTimeSeriesWriting {
    static func usesSnapshot(_ plot: TimeSeriesPlot.Result) -> Bool {
        plot.options.categoricalLinePlot == true || plot.options.area != nil
            || plot.options.title == AssistantGraphicalAnalysis.Kind.timeSeries.reportTitle
            || !plot.grouping.isEmpty || plot.facets.count > 1 || plot.facets.first?.title.isEmpty == false
    }

    static func strataTable(_ plot: TimeSeriesPlot.Result) -> MinitabProjectTable {
        var rows: [[Cell]] = []
        for facet in plot.facets {
            if let ids = plot.groupIDs {
                let counts = facet.rows.reduce(into: [Int: Int]()) { $0[ids[$1], default: 0] += 1 }
                rows += counts.keys.sorted().map { group in
                    [.text(facet.title), .text(plot.groupNames[group]), .number(Double(counts[group]!))]
                }
            } else {
                rows.append([.text(facet.title), .text(""), .number(Double(facet.rows.count))])
            }
        }
        return MinitabProjectTable(section: nil, title: "Страты временного ряда",
                                   headers: ["Панель", "Группа", "Строки"], rows: rows)
    }

    static func validate(_ plot: TimeSeriesPlot.Result) throws {
        try plot.validate()
        if usesSnapshot(plot) { return }
        var supported = TimeSeriesPlot.Options()
        supported.xTitle = plot.options.xTitle
        supported.yTitle = plot.options.yTitle
        supported.title = plot.options.title
        supported.windowTitle = plot.options.windowTitle
        supported.subtitle = plot.options.subtitle
        supported.footnote = plot.options.footnote
        supported.connect = plot.options.connect
        supported.symbols = plot.options.symbols
        supported.timeAxis = plot.options.timeAxis
        let hasStamp: Bool
        switch supported.timeAxis.scale {
        case nil: hasStamp = true
        case .stamps(let columns): hasStamp = columns.allSatisfy { column in
            !column.name.isEmpty && column.values.count == plot.rowCount && column.values.allSatisfy { cell in
                switch cell {
                case .number(let value):
                    return column.kind == .dateSerial
                        ? WorksheetDates.format(value, as: column.dateDisplay ?? .dateTime) != nil
                        : value != WorkbookReading.minitabMissingNumber
                case .text(let value): return !value.isEmpty
                case .missing: return false
                }
            }
        }
        case .calendar: hasStamp = false
        }
        guard plot.options == supported, hasStamp, plot.grouping.isEmpty, plot.smoothers?.isEmpty != false,
              plot.facets.count == 1, plot.facets[0].title.isEmpty, plot.facets[0].rows.count == plot.rowCount,
              plot.series.allSatisfy({ $0.kind == .numeric && $0.values.count == plot.rowCount
                  && $0.values.allSatisfy { $0.number != nil } }) else {
            throw SigmaError.invalid("Экспорт MPX пока поддерживает отдельные временные ряды без пропусков с индексом или метками из одного, двух или трёх столбцов. Сохраните проект в формате .sigmatab, чтобы сохранить все параметры.")
        }
    }

    static func document(_ plot: TimeSeriesPlot.Result, series: Column, title: String, base: String,
                         index: Int, sheet: String, name: String, sourceColumnPath: String? = nil) throws -> MinitabGraphWriting.Documents {
        let export = MinitabGraphWriting(base: base, index: index)
        let graphsheet = export.figureLink + "/GraphModels/0/YCol/Graphsheet"
        let positions = try (1...plot.rowCount).map { row in
            guard let position = Double(exactly: plot.options.timeAxis.index(for: row)) else { throw Statistics.rangeError }
            return position
        }
        let xName: String
        var columns: [Column] = []
        if case .stamps(let stamps) = plot.options.timeAxis.scale {
            columns = stamps
            xName = stamps.map(\.name).joined(separator: " · ")
        } else {
            xName = "Index"
        }
        let yIndex = columns.count
        columns.append(series)
        // Graphsheet references are local to this snapshot, independent of the current worksheet.
        var usedNames: Set<String> = [series.name.lowercased()]
        columns = columns.enumerated().map { index, original in
            var column = original
            column.id = "C" + String(index + 1)
            if index < yIndex, !usedNames.insert(column.name.lowercased()).inserted {
                // The axis label keeps the display name. Graphsheet columns must have unique names.
                column.name = column.id
            }
            return column
        }
        var yRef = MinitabGraphWriting.reference(to: graphsheet + "/Columns/" + String(yIndex), index: yIndex + 1)
        var data = try MinitabGraphWriting.graphsheet(columns, rows: plot.rowCount)
        if let sourceColumnPath {
            func link(_ variable: inout [String: Any]) {
                var identifier = variable["VarId"] as? [String: Any] ?? [:]
                identifier["Copy"] = true
                variable["VarId"] = identifier
                variable["WorksheetVar"] = sourceColumnPath
            }
            guard var snapshot = data["Columns"] as? [[String: Any]], snapshot.indices.contains(yIndex) else {
                throw WorkbookReading.archiveError
            }
            link(&yRef)
            link(&snapshot[yIndex])
            data["Columns"] = snapshot
        }
        var y = MinitabGraphWriting.emptyAxis
        y["Graphsheet"] = data
        y["WorksheetVar"] = yRef
        var x = MinitabGraphWriting.emptyAxis
        let xColumn = Column(id: "C1", name: "", kind: .numeric, values: positions.map(Cell.number))
        x["WorksheetVar"] = try MinitabWorksheetWriting.variable(xColumn, number: 0, type: 3)
        let values = series.values.compactMap(\.number)
        guard let low = values.min(), let high = values.max(), let first = positions.first, let last = positions.last else {
            throw WorkbookReading.archiveError
        }
        let model = MinitabGraphWriting.element(381).merging([
            "XCol": x, "YCol": y, "ZCol": MinitabGraphWriting.emptyAxis,
            "ShowData": true, "GroupIndex": -1, "PanelColGroupNumber": -1,
            "XDataMin": first, "XDataMax": last, "YDataMin": low, "YDataMax": high,
            "Rows": ["ClassId": 433, "UseAllRows": true, "RowCt": plot.rowCount, "Rows": [],
                     "BlockSize": 0, "Blocks": [], "Class_Version": [2]], "Class_Version": [1, 2, 3, 1]
        ]) { _, value in value }
        let reps: [[String: Any]] = [(50, 63, "Connect Line", plot.options.connect), (33, 176, "Symbols", plot.options.symbols)].map { key, state, tag, show in
            ["Key": key, "Value": MinitabGraphWriting.element(0).merging([
                "DataRepType": key, "Tag": tag, "Show": show, "Active": true,
                "DataRepState": ["ClassId": state, "UserEntered": true, "Class_Version": key == 50 ? [1, 2, 1, 2] : [1, 2, 2]],
                "Class_Version": key == 50 ? [1, 1, 3, 1, 3, 1, 1] : [1, 4, 1, 3, 1, 1]
            ]) { _, value in value }]
        }
        let frame = MinitabGraphWriting.element(0).merging([
            "XScale": MinitabGraphWriting.scale(axis: 1, minimum: first, maximum: last),
            "YScale": MinitabGraphWriting.scale(axis: 2, minimum: low, maximum: high), "Class_Version": [1, 2, 1, 1]
        ]) { _, value in value }
        var xState = MinitabGraphWriting.scaleState(axis: 1, type: 5)
        xState["ClassId"] = 52
        xState["StateType"] = 4
        xState["Class_Version"] = [1, 2, 3]
        var figureState: [String: Any] = ["ClassId": 0, "Class_Version": [1, 3, 1, 7],
            "StartPerModel": [first], "Increment": MinitabGraphWriting.setting(Double(plot.options.timeAxis.increment))]
        var clauses: [(verb: String, text: String, arguments: [[String: Any]])] = []
        if plot.options.connect != plot.options.symbols {
            let visible = plot.options.connect ? "CONNECT" : "SYMBOL"
            clauses.append((visible, visible, []))
        }
        if plot.options.timeAxis.scale == nil {
            for (verb, value) in [("START", plot.options.timeAxis.start), ("INCREMENT", plot.options.timeAxis.increment)] where value != 1 {
                guard let number = Double(exactly: value) else { throw Statistics.rangeError }
                clauses.append((verb, verb + " " + String(value), [try literalArgument(.number(number))]))
                if verb == "START" {
                    var start = MinitabGraphWriting.emptyAxis
                    start["VarEntered"] = 2
                    let column = Column(id: "C1", name: "", kind: .numeric, values: [.number(number)])
                    start["WorksheetVar"] = try MinitabWorksheetWriting.variable(column, number: 0, type: 3, identifier: "")
                    figureState["Start"] = start
                } else {
                    var increment = MinitabGraphWriting.setting(number)
                    increment["VarEntered"] = 2
                    figureState["Increment"] = increment
                }
            }
        }
        var xLabel = try MinitabGraphWriting.axisLabel(plot.options.xTitle ?? xName, axis: 1)
        if case .stamps(let stamps) = plot.options.timeAxis.scale {
            let references = stamps.indices.map { index in
                MinitabGraphWriting.reference(to: graphsheet + "/Columns/" + String(index), index: index + 1)
            }
            clauses.append(("STAMP", "STAMP " + stamps.map(\.id).joined(separator: " "),
                            references.map(MinitabGraphWriting.columnArgument)))
            let links = references.map { reference in
                var stamp = MinitabGraphWriting.emptyAxis
                stamp["VarEntered"] = 1
                stamp["Graphsheet"] = graphsheet
                stamp["WorksheetVar"] = reference
                return stamp
            }
            figureState["StampVars"] = ["ClassId": 135, "UserEntered": true, "GraphVarGroup": links]
            figureState["TimeUnitsBitMask"] = 128
            xLabel["AxisLabels"] = try stamps.map { column -> [String: Any] in
                let state = try MinitabGraphWriting.axisLabel(column.name, axis: 1)
                guard let label = state["AxisLabel"] as? [String: Any] else { throw WorkbookReading.archiveError }
                return label
            }
            xLabel["NumberOfLevels"] = stamps.count
        }
        let figure = MinitabGraphWriting.element(380, type: 2).merging([
            "GraphModels": [model], "ScaleStates": [xState,
                                                    MinitabGraphWriting.scaleState(axis: 2, type: 2)],
            "AxisLabelStates": [xLabel,
                                try MinitabGraphWriting.axisLabel(plot.options.yTitle ?? series.name, axis: 2)],
            "Panels": [MinitabGraphWriting.element(160).merging(["GraphModels": [0], "Frame": frame,
                                                                 "FrameType": 1, "Class_Version": [1, 1]]) { _, value in value }],
            "DataRepList": [MinitabGraphWriting.element(110).merging(["GraphType": 8, "PanelIndices": [0],
                                                                      "DataReps": reps, "Class_Version": [1, 1, 1]]) { _, value in value }],
            "FigureStateType": 7, "FigureState": figureState, "Class_Version": [1, 1, 8, 1]
        ]) { _, value in value }
        for (side, label) in [(1, plot.options.xTitle), (2, plot.options.yTitle)] {
            guard let label else { continue }
            let quoted = SessionSyntax.Token(value: label, quoted: true, quotedTextValue: true).text
            clauses.append(("AXLABEL", "AXLABEL " + String(side) + " " + quoted,
                            [try literalArgument(.number(Double(side))), try literalArgument(.text(label))]))
        }
        let customTitle = plot.options.title == TimeSeriesPlot.Options().title ? nil : plot.options.title
        for (verb, caption) in [("TITLE", customTitle), ("WTITLE", plot.options.windowTitle),
                                ("SUBTITLE", plot.options.subtitle), ("FOOTNOTE", plot.options.footnote)] {
            if let caption {
                let quoted = SessionSyntax.Token(value: caption, quoted: true, quotedTextValue: true).text
                clauses.append((verb, verb + " " + quoted, [try literalArgument(.text(caption))]))
            }
        }
        let subcommands: [[String: Any]] = clauses.enumerated().map { index, clause in
            ["ClassId": 10, "CmndName": clause.verb, "ArgPatternName": "NONAME",
             "CompleteCmnd": clause.text + (index == clauses.count - 1 ? ".\n" : ";\n"),
             "InputArgs": clause.arguments, "OutputArgs": [], "SubCmnds": [], "Class_Version": [1, 1, 1]]
        }
        var annotations = [[String: Any]]()
        for (key, label, caption) in [(44, "Subtitle", plot.options.subtitle), (45, "Footnote", plot.options.footnote)] {
            guard let caption else { continue }
            let field: [String: Any] = ["ClassId": 134, "ObjectType": 2, "VarEntered": 3, "CanBeChanged": true,
                                        "Graphsheet": NSNull(), "WorksheetVar": NSNull(), "Numeric": false,
                                        "Value": caption, "Class_Version": [1, 1]]
            var element = MinitabGraphWriting.element(0, type: key)
            element.merge(["Drawable": true, "Show": true, "Active": true, "Index": annotations.count,
                           "Tag": label + ": " + caption, "Parent": export.figureLink,
                           "StateObject": ["ClassId": 34, "Text": field, "Class_Version": [1, 2, 1, 1]],
                           "Class_Version": [1, key == 45 ? 2 : 1, 1, 1, 1, 1, 1]]) { _, value in value }
            annotations.append(["Key": key, "Value": element])
        }
        return export.documents(figure: figure, title: title, worksheetID: sheet, worksheetName: name,
                                kind: .timeSeries, statement: "TSPLOT " + series.id + (subcommands.isEmpty ? "." : ";"),
                                variables: [yRef], annotations: annotations, sourceSheet: graphsheet, subcommands: subcommands)
    }
    private static func literalArgument(_ cell: Cell) throws -> [String: Any] {
        let literal = Column(id: "K1", name: "", kind: cell.number == nil ? .text : .numeric, values: [cell])
        let variable = try MinitabWorksheetWriting.variable(literal, number: -1, type: 1, identifier: "")
        guard let body = variable["WorksheetVarBody"] as? [String: Any] else { throw WorkbookReading.archiveError }
        let argument: [String: Any] = [
            "ClassId": 435, "DefaultBody": false,
            "VarId": ["ClassId": 440, "Variable": 1, "Copy": true, "Attached": false, "VarId": -1],
            "WorksheetVarBody": body, "WorksheetVar": NSNull(), "Id": "", "Class_Version": [1, 2]
        ]
        return ["ClassId": 0, "ArgType": 2, "RangeArg": NSNull(), "WorksheetVar": argument]
    }

}
