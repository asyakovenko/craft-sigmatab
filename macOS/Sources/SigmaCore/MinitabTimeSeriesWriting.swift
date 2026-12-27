import Foundation

enum MinitabTimeSeriesWriting {
    static func usesSnapshot(_ plot: TimeSeriesPlot.Result) -> Bool {
        plot.options.categoricalLinePlot == true || plot.options.area != nil
            || plot.options.title == AssistantGraphicalAnalysis.Kind.timeSeries.reportTitle
            || !plot.grouping.isEmpty || plot.facets.count > 1 || plot.facets.first?.title.isEmpty == false
            || usesSubsetSnapshot(plot)
    }

    static func writesGraph(_ plot: TimeSeriesPlot.Result) -> Bool {
        !usesSnapshot(plot) || (usesSubsetSnapshot(plot) && supportsNative(plot))
    }

    static func usesSubsetSnapshot(_ plot: TimeSeriesPlot.Result) -> Bool {
        plot.options.categoricalLinePlot != true && plot.options.area == nil
            && plot.options.title != AssistantGraphicalAnalysis.Kind.timeSeries.reportTitle
            && plot.grouping.isEmpty && plot.facets.count == 1 && plot.facets[0].title.isEmpty
            && plot.facets[0].rows.count != plot.rowCount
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
        if usesSnapshot(plot) && !usesSubsetSnapshot(plot) { return }
        guard supportsNative(plot) else {
            throw SigmaError.invalid("Экспорт MPX пока поддерживает отдельные временные ряды без пропусков с индексом или метками из одного, двух или трёх столбцов. Сохраните проект в формате .sigmatab, чтобы сохранить все параметры.")
        }
    }

    static func supportsNative(_ plot: TimeSeriesPlot.Result) -> Bool {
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
        supported.preserveGaps = plot.options.preserveGaps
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
        return plot.options == supported && hasStamp && plot.grouping.isEmpty && plot.smoothers?.isEmpty != false
            && plot.facets.count == 1 && plot.facets[0].title.isEmpty
            && plot.series.allSatisfy { $0.kind == .numeric && $0.values.count == plot.rowCount
                && $0.values.allSatisfy { $0.number != nil } }
    }

    static func document(_ plot: TimeSeriesPlot.Result, series: Column, title: String, base: String,
                         index: Int, sheet: String, name: String, sourceColumnPath: String? = nil) throws -> MinitabGraphWriting.Documents {
        let export = MinitabGraphWriting(base: base, index: index)
        let graphsheet = export.figureLink + "/GraphModels/0/YCol/Graphsheet"
        let selected = plot.facets[0].rows
        let filtered = selected.count != plot.rowCount
        let compact = filtered && !plot.options.preserveGaps
        var ordinal = 0
        var selectedIndex = 0
        let positions = try (0..<plot.rowCount).map { row -> Double in
            if selectedIndex < selected.count, selected[selectedIndex] == row {
                ordinal += 1
                selectedIndex += 1
            }
            let period = compact ? max(1, ordinal) : row + 1
            let index = compact && plot.options.timeAxis.scale != nil ? period : plot.options.timeAxis.index(for: period)
            guard let position = Double(exactly: index) else { throw Statistics.rangeError }
            return position
        }
        let xName: String
        var columns: [Column] = []
        let syntheticIndex = compact && plot.options.timeAxis.scale == nil
        if case .stamps(let stamps) = plot.options.timeAxis.scale {
            columns = stamps
            xName = stamps.map(\.name).joined(separator: " · ")
        } else {
            xName = "Index"
            if syntheticIndex {
                columns = [Column(id: "C1", name: xName, kind: .text,
                                  values: positions.map { .text(Cell.number($0).text) })]
            }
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
        let values = selected.compactMap { series.values[$0].number }
        let firstPosition = plot.options.preserveGaps ? positions.first : selected.first.map { positions[$0] }
        let lastPosition = plot.options.preserveGaps ? positions.last : selected.last.map { positions[$0] }
        guard let low = values.min(), let high = values.max(), let first = firstPosition, let last = lastPosition else {
            throw WorkbookReading.archiveError
        }
        let model = MinitabGraphWriting.element(381).merging([
            "XCol": x, "YCol": y, "ZCol": MinitabGraphWriting.emptyAxis,
            "ShowData": true, "GroupIndex": -1, "PanelColGroupNumber": -1,
            "XDataMin": first, "XDataMax": last, "YDataMin": low, "YDataMax": high,
            "Rows": MinitabCategoryPlotWriting.rowSelection(selected, all: !filtered), "Class_Version": [1, 2, 3, 1]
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
            "StartPerModel": [first], "Increment": MinitabGraphWriting.setting(Double(compact && plot.options.timeAxis.scale != nil ? 1 : plot.options.timeAxis.increment)),
            "Gaps": plot.options.preserveGaps]
        var clauses: [(verb: String, text: String, arguments: [[String: Any]])] = []
        if plot.options.connect != plot.options.symbols {
            let visible = plot.options.connect ? "CONNECT" : "SYMBOL"
            clauses.append((visible, visible, []))
        }
        if plot.options.timeAxis.scale == nil {
            for (verb, value) in [("START", plot.options.timeAxis.start), ("INCREMENT", plot.options.timeAxis.increment)] where value != 1 {
                guard let number = Double(exactly: value) else { throw Statistics.rangeError }
                clauses.append((verb, verb + " " + String(value), [try literalArgument(.number(number))]))
                if verb == "START" && !compact {
                    var start = MinitabGraphWriting.emptyAxis
                    start["VarEntered"] = 2
                    let column = Column(id: "C1", name: "", kind: .numeric, values: [.number(number)])
                    start["WorksheetVar"] = try MinitabWorksheetWriting.variable(column, number: 0, type: 3, identifier: "")
                    figureState["Start"] = start
                } else if verb == "INCREMENT" && !compact {
                    var increment = MinitabGraphWriting.setting(number)
                    increment["VarEntered"] = 2
                    figureState["Increment"] = increment
                }
            }
        }
        var xLabel = try MinitabGraphWriting.axisLabel(plot.options.xTitle ?? xName, axis: 1)
        if !columns.dropLast().isEmpty {
            let stamps = Array(columns.dropLast())
            let references = stamps.indices.map { index in
                MinitabGraphWriting.reference(to: graphsheet + "/Columns/" + String(index), index: index + 1)
            }
            if case .stamps(let sourceStamps) = plot.options.timeAxis.scale {
                clauses.append(("STAMP", "STAMP " + sourceStamps.map(\.id).joined(separator: " "),
                                references.map(MinitabGraphWriting.columnArgument)))
            }
            let links = references.map { reference in
                var stamp = MinitabGraphWriting.emptyAxis
                stamp["VarEntered"] = 1
                stamp["Graphsheet"] = graphsheet
                stamp["WorksheetVar"] = reference
                return stamp
            }
            figureState["StampVars"] = ["ClassId": 135, "UserEntered": true, "GraphVarGroup": links]
            figureState["TimeUnitsBitMask"] = 128
            let labelColumns: [Column]
            if case .stamps(let sourceStamps) = plot.options.timeAxis.scale { labelColumns = sourceStamps }
            else { labelColumns = stamps }
            xLabel["AxisLabels"] = try labelColumns.map { column -> [String: Any] in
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
        if filtered {
            let exclude = plot.rowCount - selected.count < selected.count
            let numbers: [Int]
            if exclude {
                var omitted: [Int] = []
                omitted.reserveCapacity(plot.rowCount - selected.count)
                var cursor = 0
                for row in 0..<plot.rowCount {
                    if cursor < selected.count, selected[cursor] == row { cursor += 1 }
                    else { omitted.append(row + 1) }
                }
                numbers = omitted
            } else {
                numbers = selected.map { $0 + 1 }
            }
            let mode = exclude ? "EXCLUDE" : "INCLUDE"
            clauses.append((mode, mode, []))
            clauses.append(("ROWS", "ROWS " + numbers.map(String.init).joined(separator: " "),
                            try numbers.map { try literalArgument(.number(Double($0))) }))
            if plot.options.preserveGaps { clauses.append(("GAPS", "GAPS", [])) }
        }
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
        var subcommands: [[String: Any]] = clauses.enumerated().map { index, clause in
            ["ClassId": 10, "CmndName": clause.verb, "ArgPatternName": "NONAME",
             "CompleteCmnd": clause.text + (index == clauses.count - 1 ? ".\n" : ";\n"),
             "InputArgs": clause.arguments, "OutputArgs": [], "SubCmnds": [], "Class_Version": [1, 1, 1]]
        }
        if filtered {
            guard let mode = subcommands.firstIndex(where: { ["INCLUDE", "EXCLUDE"].contains($0["CmndName"] as? String ?? "") }),
                  mode + 1 < subcommands.count, subcommands[mode + 1]["CmndName"] as? String == "ROWS" else {
                throw WorkbookReading.archiveError
            }
            let rows = subcommands.remove(at: mode + 1)
            subcommands[mode]["SubCmnds"] = [rows]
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
        var argument: [String: Any] = [
            "ClassId": 435, "DefaultBody": false,
            "VarId": ["ClassId": 440, "Variable": 1, "Copy": true, "Attached": false, "VarId": -1],
            "WorksheetVarBody": body, "WorksheetVar": NSNull(), "Id": "", "Class_Version": [1, 2]
        ]
        if cell.number != nil {
            argument["ReadOnly"] = variable["ReadOnly"]
            argument["OriginalVarId"] = variable["OriginalVarId"]
            argument["Imported"] = false
        }
        return ["ClassId": 0, "ArgType": 2, "RangeArg": NSNull(), "WorksheetVar": argument]
    }

}
