import Foundation

enum MinitabCategoryPlotWriting {
    static let seriesColumn = "Craft SigmaTab · Ряд"
    private typealias Sample = (label: String, values: [Double], mean: Double, lower: Double?, upper: Double?, box: BoxPlotSummary?)

    static func document(kind: MinitabGraphWriting.Kind, plots: TTestPlots, base: String, index: Int, worksheetID: String,
                         worksheetName: String) throws -> MinitabGraphWriting.Documents {
        let samples: [Sample] = plots.samples.map { ($0.label, $0.values, $0.mean, $0.lower, $0.upper, $0.box) }
        let plotKind: TTestPlots.Kind = kind == .boxplot ? .boxplot : .individual
        return try document(kind: kind, samples: samples, title: plotKind.title, categoryAxis: "Выборка",
                            valueAxis: samples.count == 1 ? samples[0].label : "Значение", tTest: plots,
                            base: base, index: index, worksheetID: worksheetID, worksheetName: worksheetName)
    }

    static func document(_ plot: MinitabProjectGraph.IndividualValuePlot, title: String, base: String, index: Int,
                         worksheetID: String, worksheetName: String) throws -> MinitabGraphWriting.Documents {
        guard plot.isValid else { throw WorkbookReading.archiveError }
        var nodeOffset = 0
        let pieces = try plot.panels.enumerated().map { i, panel in
            let samples: [Sample] = try panel.groups.map {
                ($0.label, $0.values, try Statistics.center($0.values), nil, nil, nil)
            }
            let piece = try document(kind: .individual, samples: samples, title: title, categoryAxis: plot.categoryAxis,
                valueAxis: plot.valueAxis, tTest: nil, reference: plot.reference, dateDisplay: plot.valueDateDisplay,
                valueRange: plot.valueRange, panelIndex: i, panelLabel: panel.label, panelLayout: plot.panelLayout,
                nodeOffset: nodeOffset, jitter: plot.jitter,
                showMeans: plot.showsMeanSymbols == true, connectMeans: plot.connectsMeans == true, base: base,
                index: index, worksheetID: worksheetID, worksheetName: worksheetName)
            nodeOffset += samples.count + 1
            return piece
        }
        return try combine(pieces, autoPosition: plot.panelLayout?.rows == nil)
    }

    static func document(_ plot: MinitabProjectGraph.Boxplot, title: String, base: String, index: Int,
                         worksheetID: String, worksheetName: String) throws -> MinitabGraphWriting.Documents {
        guard plot.isValid else { throw WorkbookReading.archiveError }
        var nodeOffset = 0
        let pieces = try plot.panels.enumerated().map { i, panel in
            let samples: [Sample] = try panel.groups.map {
                guard let values = $0.observations, let box = $0.summary else { throw WorkbookReading.archiveError }
                return ($0.label, values, try Statistics.center(values), nil, nil, box)
            }
            let piece = try document(kind: .boxplot, samples: samples, title: title, categoryAxis: plot.categoryAxis,
                valueAxis: plot.valueAxis, tTest: nil, dateDisplay: plot.valueDateDisplay, valueRange: plot.valueRange,
                panelIndex: i, panelLabel: panel.label, panelLayout: plot.panelLayout, nodeOffset: nodeOffset,
                showMeans: plot.showsMeanSymbols == true, connectMeans: plot.connectsMeans == true, base: base,
                index: index, worksheetID: worksheetID, worksheetName: worksheetName)
            nodeOffset += samples.count + 1
            return piece
        }
        return try combine(pieces, autoPosition: plot.panelLayout?.rows == nil)
    }

    static func intervalDocument(_ rows: [TwoVarianceSummary.Interval], confidence: Double, reference: Double?,
                                 title: String, categoryAxis: String, valueAxis: String, base: String, index: Int,
                                 worksheetID: String, worksheetName: String, errorBarMultiplier: Double? = nil,
                                 dateDisplay: Column.DateDisplay? = nil) throws -> MinitabGraphWriting.Documents {
        let missing = WorkbookReading.minitabMissingNumber
        guard !rows.isEmpty, rows.allSatisfy({
            [$0.estimate, $0.lower, $0.upper].compactMap { $0 }.allSatisfy { abs($0) != missing }
        }) else { throw WorkbookReading.archiveError }
        let samples: [Sample] = rows.map {
            // External intervals store each category in lower, estimate, upper order.
            ($0.label, [$0.lower ?? missing, $0.estimate, $0.upper ?? missing], $0.estimate, $0.lower, $0.upper, nil)
        }
        return try document(kind: .interval, samples: samples, title: title, categoryAxis: categoryAxis,
                            valueAxis: valueAxis, tTest: nil, confidence: confidence, reference: reference,
                            errorBarMultiplier: errorBarMultiplier, dateDisplay: dateDisplay, base: base,
                            index: index, worksheetID: worksheetID, worksheetName: worksheetName)
    }

    static func intervalDocument(_ plot: MinitabProjectGraph.IndividualValuePlot, title: String, base: String, index: Int,
                                 worksheetID: String, worksheetName: String) throws -> MinitabGraphWriting.Documents {
        guard plot.isValid else { throw WorkbookReading.archiveError }
        let missing = WorkbookReading.minitabMissingNumber
        let confidence = plot.panels.flatMap(\.groups).compactMap(\.confidenceInterval).first?.level ?? 0.95
        var nodeOffset = 0
        let pieces = try plot.panels.enumerated().map { i, panel in
            let samples: [Sample] = try panel.groups.map { group in
                guard let estimate = group.mean, abs(estimate) != missing else { throw WorkbookReading.archiveError }
                let lower = group.confidenceInterval?.lower, upper = group.confidenceInterval?.upper
                guard lower != missing, upper != missing else { throw WorkbookReading.archiveError }
                return (group.label, [lower ?? missing, estimate, upper ?? missing], estimate, lower, upper, nil)
            }
            let series = panel.groups.map { $0.series ?? "" }
            let output = try document(kind: .interval, samples: samples, title: title, categoryAxis: plot.categoryAxis,
                valueAxis: plot.valueAxis, tTest: nil, confidence: confidence, reference: plot.reference,
                errorBarMultiplier: plot.errorBarMultiplier, dateDisplay: plot.valueDateDisplay, valueRange: plot.valueRange,
                panelIndex: i, panelLabel: panel.label, panelLayout: plot.panelLayout, nodeOffset: nodeOffset, series: series,
                base: base, index: index, worksheetID: worksheetID, worksheetName: worksheetName)
            nodeOffset += samples.count + 1
            return output
        }
        return try combine(pieces, autoPosition: plot.panelLayout?.rows == nil)
    }

    private static func combine(_ pieces: [MinitabGraphWriting.Documents], autoPosition: Bool = true)
        throws -> MinitabGraphWriting.Documents {
        guard let first = pieces.first else { throw WorkbookReading.archiveError }
        if pieces.count == 1 { return first }
        let figures = pieces.compactMap { $0.figure["Figure"] as? [String: Any] }
        let graphs = pieces.compactMap { $0.graph["Graph"] as? [String: Any] }
        guard figures.count == pieces.count, graphs.count == pieces.count, var figure = figures.first,
              var body = graphs.first, var representation = (figure["DataRepList"] as? [[String: Any]])?.first else {
            throw WorkbookReading.archiveError
        }
        for key in ["Panels", "GraphModels", "PanelCategoryTrees", "GraphicsGroups"] {
            figure[key] = figures.flatMap { $0[key] as? [[String: Any]] ?? [] }
        }
        representation["PanelIndices"] = Array(pieces.indices)
        figure["DataRepList"] = [representation]
        figure["PanelNextID"] = pieces.count
        figure["PanelAutoPosition"] = autoPosition
        figure["PanelResetRequired"] = true
        figure["ShowPanelLabels"] = true
        figure["ScalesShared"] = figure["YScaleShared"] as? Bool == true
        body["Graphsheets"] = graphs.flatMap { $0["Graphsheets"] as? [String] ?? [] }
        let annotations = graphs.compactMap { $0["AnnotationSet"] as? [String: Any] }
            .flatMap { $0["GraphElements"] as? [[String: Any]] ?? [] }
        body["AnnotationSet"] = ["ClassId": 0, "UseDataCoordinates": true,
                                 "ElementCt": annotations.count, "GraphElements": annotations]
        var graph = first.graph
        let links = pieces.flatMap { $0.graph["CmndsToGraphsheets"] as? [[String: Any]] ?? [] }
        let commandLinks = links.indices.filter { links[$0]["KeyType_DEP"] as? Int != 0 }
            .map { first.graphPath + "/CmndsToGraphsheets/\($0)/Key" }
        graph["Graph"] = body
        graph["CmndsToGraphsheets"] = links
        graph["FigureCmnds"] = commandLinks
        return .init(kind: first.kind, graphPath: first.graphPath, graph: graph, figurePath: first.figurePath,
                     figure: ["Figure": figure], commandLinks: commandLinks)
    }

    private static func document(kind: MinitabGraphWriting.Kind, samples: [Sample], title: String,
                                 categoryAxis: String, valueAxis: String, tTest: TTestPlots?,
                                 confidence: Double? = nil, reference: Double? = nil,
                                 errorBarMultiplier: Double? = nil, dateDisplay: Column.DateDisplay? = nil,
                                 valueRange: ClosedRange<Double>? = nil, panelIndex: Int = 0, panelLabel: String = "",
                                 panelLayout: MinitabProjectGraph.IndividualValuePlot.PanelLayout? = nil,
                                 nodeOffset: Int = 0, series: [String] = [], jitter: MinitabProjectGraph.IndividualValuePlot.Jitter? = nil,
                                 showMeans: Bool = false, connectMeans: Bool = false,
                                 base: String, index: Int, worksheetID: String,
                                 worksheetName: String) throws -> MinitabGraphWriting.Documents {
        let boxplot = kind == .boxplot
        let external = kind == .interval
        let nodeClass = boxplot ? 201 : 246
        let export = MinitabGraphWriting(base: base, index: index)
        let modelPath = export.figureLink + "/GraphModels/\(panelIndex)"
        let graphsheet = modelPath + "/XCol/Graphsheet"
        let values = samples.flatMap(\.values)
        let missing = WorkbookReading.minitabMissingNumber
        let finiteValues = external ? values.filter { $0 != missing } : values
        guard let minimum = finiteValues.min(), let maximum = finiteValues.max() else { throw WorkbookReading.archiveError }
        let groupedIntervals = tTest != nil && !boxplot && samples.count == 2
        let intervals = samples.count == 2 ? samples.flatMap { [$0.lower, $0.upper].compactMap { $0 } } : []
        let extent = min(minimum, intervals.min() ?? minimum)...max(maximum, intervals.max() ?? maximum)
        let labels = samples.map(\.label)
        let sameLabels = Set(labels).count != labels.count
        let keys = labels.enumerated().flatMap { index, label in
            Array(repeating: Cell.text(sameLabels ? "\(label) (\(index + 1))" : label),
                  count: samples[index].values.count)
        }
        let cells = values.map { external && $0 == missing ? Cell.missing : .number($0) }
        var columns = [Column(id: "C1", name: external ? valueAxis : "Значение", kind: dateDisplay == nil ? .numeric : .dateSerial,
                              values: cells, dateDisplay: dateDisplay),
                       Column(id: "C2", name: categoryAxis, kind: .text, values: keys)]
        if series.contains(where: { !$0.isEmpty }) {
            let values = zip(samples, series).flatMap { Array(repeating: Cell.text($1), count: $0.values.count) }
            columns.append(Column(id: "C3", name: seriesColumn, kind: .text, values: values))
        }
        let response = MinitabGraphWriting.reference(to: graphsheet + "/Columns/0", index: 1)
        let grouping = MinitabGraphWriting.reference(to: graphsheet + "/Columns/1", index: 2)
        let xAxis = MinitabGraphWriting.emptyAxis.merging([
            "Graphsheet": try MinitabGraphWriting.graphsheet(columns, rows: values.count), "WorksheetVar": grouping
        ]) { _, value in value }
        let yAxis = MinitabGraphWriting.emptyAxis.merging([
            "Graphsheet": graphsheet, "WorksheetVar": response
        ]) { _, value in value }
        let model = MinitabGraphWriting.element(boxplot ? 204 : 249).merging([
            "ShowData": true, "GroupIndex": -1, "PanelColGroupNumber": panelLabel.isEmpty ? -1 : panelIndex, "XDataMin": 0, "XDataMax": 10,
            "YDataMin": minimum, "YDataMax": maximum, "XCol": xAxis, "YCol": yAxis,
            "ZCol": MinitabGraphWriting.emptyAxis, "NewModifiedYColExists": true, "NewModifiedYCol": response,
            "Rows": rowSelection(0..<values.count, all: true),
            "Class_Version": boxplot ? [1, 1, 4, 3, 1] : [1, 4, 3, 1]
        ]) { _, value in value }

        let panelModel = ["ClassId": 0, "PanelIndex": panelIndex, "ModelIndex": 0]
        let leafWidth = 10.0 / Double(samples.count)
        var rowStart = 0
        var leaves: [[String: Any]] = []
        for (sampleIndex, sample) in samples.enumerated() {
            let rowEnd = rowStart + sample.values.count
            let rows = rowStart..<rowEnd
            let observed = external ? sample.values.filter { $0 != missing } : sample.values
            guard let low = observed.min(), let high = observed.max() else {
                throw WorkbookReading.archiveError
            }
            rowStart = rowEnd
            let leaf = node(classID: nodeClass, id: nodeOffset + sampleIndex + 1, path: export.figureLink, label: sample.label,
                            leaf: true, panelModel: panelModel)
            let selection = rowSelection(rows)
            var state: [String: Any] = [
                "OriginalGroupNum": sampleIndex, "NumLeafNodesAtAndBelow": 1,
                "XValueMin": (Double(sampleIndex) + 0.25) * leafWidth,
                "XValueMax": (Double(sampleIndex) + 0.75) * leafWidth,
                "NonMissingSampleSizeAtNode": observed.count, "TotalSampleSizeAtNode": sample.values.count,
                "DataMin": low, "DataMax": high, "Mean": sample.mean,
                "TreeRows": selection, "IndividualRows": external ? rowSelection(rows.filter { values[$0] != missing }) : selection
            ]
            if external {
                state.merge(["ConfIntBarType": 2, "IntervalBarMin": sample.lower ?? missing,
                             "IntervalBarMax": sample.upper ?? missing]) { _, value in value }
            }
            if groupedIntervals {
                state.merge([
                    "ConfIntBarType": 0,
                    "IntervalBarMin": sample.lower ?? extent.lowerBound,
                    "IntervalBarMax": sample.upper ?? extent.upperBound
                ]) { _, value in value }
            }
            if boxplot {
                guard let box = sample.box else { throw WorkbookReading.archiveError }
                let outliers = rows.filter { values[$0] < box.low || values[$0] > box.high }
                guard outliers.map({ values[$0] }).sorted() == box.outliers.sorted() else {
                    throw WorkbookReading.archiveError
                }
                state.merge([
                    "Median": box.median, "FirstQuartile": box.lowerQuartile, "ThirdQuartile": box.upperQuartile,
                    "BoxYMin": [missing, box.lowerQuartile, low], "BoxYMax": [-missing, box.upperQuartile, high],
                    "AdjValueMin": [box.low, box.low, low], "AdjValueMax": [box.high, box.high, high],
                    "WhiskerYMin": [low, box.low, missing], "WhiskerYMax": [high, box.high, -missing],
                    "OutlierRows": rowSelection(outliers)
                ]) { _, value in value }
            }
            leaves.append(["Key": 2, "Value": leaf.merging(state) { _, value in value }])
        }
        let tree = node(classID: nodeClass, id: nodeOffset + samples.count + 1, path: export.figureLink, label: valueAxis,
                        leaf: false, panelModel: panelModel).merging([
            "SubCategories": leaves, "NumNonEmptySubCat": samples.count, "NumLeafNodesAtAndBelow": samples.count,
            "XValueMin": 0.25 * leafWidth, "XValueMax": (Double(samples.count) - 0.25) * leafWidth
        ]) { _, value in value }
        let annotations = tTest.flatMap(MinitabTTestGraphAnnotations.init)
        let xRange = 0.5...(Double(samples.count) + 0.5)
        let yRange = valueRange ?? reference.map { min($0, extent.lowerBound)...max($0, extent.upperBound) }
            ?? annotations?.extent(in: extent) ?? extent
        let frame = MinitabGraphWriting.element(0).merging([
            "XScale": MinitabGraphWriting.scale(axis: 1, minimum: xRange.lowerBound, maximum: xRange.upperBound),
            "YScale": MinitabGraphWriting.scale(axis: 2, minimum: yRange.lowerBound, maximum: yRange.upperBound), "ZScale": NSNull(),
            "XReference": [], "YReference": [], "XPtile": [], "YPtile": [], "Class_Version": [1, 2, 1, 1]
        ]) { _, value in value }
        let panel = MinitabGraphWriting.element(160).merging([
            "Index": panelIndex, "PanelLabel": ["PanelLabel": panelLabel, "Show": !panelLabel.isEmpty],
            "GraphModels": [panelIndex], "Frame": frame,
            "FrameType": 1, "ShowDataRegion": true, "Class_Version": [1, 1]
        ]) { _, value in value }
        let boxState: [String: Any] = ["ClassId": 146, "Hinge": MinitabGraphWriting.setting(0),
                                       "UserEntered": false, "Class_Version": [1, 1, 1, 2]]
        let outlierState: [String: Any] = ["ClassId": 159, "UserEntered": false, "Class_Version": [1, 2, 2]]
        let boxRepresentations = [
            representation(type: 7, id: 1, tag: "Interquartile Range Box", state: boxState, version: [1, 1, 1, 3, 1, 1]),
            representation(type: 35, id: 4, tag: "Outlier Symbols", state: outlierState, version: [1, 4, 1, 3, 1, 1])
        ]
        let individual = representation(type: 36, id: 0, tag: "Individual Symbols",
            state: ["ClassId": 144, "UserEntered": false, "Class_Version": [1, 2, 2]],
            version: [4, 1, 3, 1, 1])
        let firstAvailableID = boxplot ? 5 : 1
        let testMeans = tTest != nil && samples.count == 2
        var means: [[String: Any]] = []
        if testMeans || showMeans {
            means.append(representation(type: 37, id: firstAvailableID, tag: "Mean Symbols",
                state: ["ClassId": 154, "UserEntered": false, "Class_Version": [1, 2, 2]],
                version: [4, 1, 3, 1, 1]))
        }
        if testMeans || connectMeans {
            means.append(representation(type: 16, id: firstAvailableID + means.count, tag: "Mean Connect Line",
                state: ["ClassId": 55, "UserEntered": false, "Class_Version": [2, 1, 2]],
                version: [1, 3, 1, 3, 1, 1]))
        }
        var representations = (boxplot ? boxRepresentations : (external ? [] : [individual])) + means +
            (annotations?.representations(startingAt: firstAvailableID, x: xRange, y: yRange) ?? [])
        if let level = external ? confidence : (groupedIntervals ? tTest?.confidence : nil) {
            // SIDE describes the endpoint retained, including for external intervals.
            let side = samples.allSatisfy { $0.upper == nil } ? -1 : (samples.allSatisfy { $0.lower == nil } ? 1 : 0)
            func option(_ value: Double) -> [String: Any] {
                MinitabGraphWriting.setting(value).merging(["VarEntered": 2]) { _, entered in entered }
            }
            var state: [String: Any] = [
                "ClassId": 61, "UserEntered": false, "Class_Version": [2, 1, 2],
                "CICoeff": option(level), "CIFlag": option(external ? 0 : 1), "Side": option(Double(side)),
                "ShowSymbols": external, "VerticalBar": true, "NumOfCIBarsOnFig": samples.count
            ]
            if external { state["ExternalFlag"] = option(1) }
            if let errorBarMultiplier { state["ErrbarMultiplier"] = option(errorBarMultiplier) }
            representations.append(representation(type: 30, id: external ? 0 : firstAvailableID + means.count,
                tag: "Confidence Interval Bar", state: state, version: [3, 1, 3, 1, 1],
                settings: ["NumXValuesPerMarker": 1, "NumYValuesPerMarker": 2, "NodeIDsBeingRendered": [Int]()]))
        }
        let dataRepList = MinitabGraphWriting.element(boxplot ? 105 : 128).merging([
            "GraphType": boxplot ? 17 : 18, "PanelIndices": [panelIndex],
            "DataReps": representations, "Class_Version": [1, 1, 1]
        ]) { _, value in value }
        let categoryScale = MinitabGraphWriting.scaleState(axis: 1, type: 7).merging([
            "ClassId": 52, "StateType": 4, "Class_Version": [1, 2, 3]
        ]) { _, value in value }
        var figureState: [String: Any] = ["ClassId": boxplot ? 205 : 0, "UnitDist": -1,
            "ModelDist": 0, "NoDTitle": true, "Class_Version": [1, 1, 7, 1, 7]]
        if let jitter {
            func entered(_ value: Double) -> [String: Any] {
                MinitabGraphWriting.setting(value).merging(["VarEntered": 2]) { _, entered in entered }
            }
            figureState["JitterAttr"] = ["ClassId": 0, "UserEntered": true, "JitterState_DEP": 0, "JitterState": 3,
                                          "XJitter": entered(jitter.x), "YJitter": entered(jitter.y),
                                          "ZJitter": MinitabGraphWriting.setting(0), "Base": MinitabGraphWriting.emptyAxis,
                                          "Class_Version": [1, 2]] as [String: Any]
        }
        if !boxplot {
            var active = MinitabGraphWriting.setting(external ? 0 : 1)
            active["VarEntered"] = 2
            figureState["IndPlotActive"] = active
        }
        if let panelLayout {
            var attributes: [String: Any] = ["ClassId": 0, "UserEntered": true, "Class_Version": [1, 1]]
            func setting(_ key: String, _ value: Double) {
                var option = MinitabGraphWriting.setting(value)
                option["VarEntered"] = 2
                attributes[key] = option
            }
            if let rows = panelLayout.rows, let columns = panelLayout.columns {
                setting("Rows", Double(rows))
                setting("Cols", Double(columns))
            }
            if let margin = panelLayout.margin { setting("Margin", margin) }
            if let first = panelLayout.variablesFirst { setting(first ? "VFirst" : "VLast", 1) }
            figureState["RegionMgr"] = ["ClassId": 0, "Class_Version": [3], "UserEntered": true,
                                        "PanelEntered": true, "PanelAttr": attributes]
        }
        var figure = MinitabGraphWriting.element(boxplot ? 203 : 248, type: 2).merging([
            "GraphModels": [model], "Panels": [panel], "DataRepList": [dataRepList],
            "ScaleStates": [categoryScale, MinitabGraphWriting.scaleState(axis: 2, type: 2)],
            "AxisLabelStates": [try MinitabGraphWriting.axisLabel(categoryAxis, axis: 1),
                                try MinitabGraphWriting.axisLabel(valueAxis, axis: 2)],
            "OverallTreeType": 2, "OverallCategoryTree": tree, "PanelCategoryTrees": [["Key": 2, "Value": tree]],
            "Legends": [], "OutputElements": [], "GraphicsGroups": [MinitabGraphWriting.graphicsGroup([response, grouping])],
            "FigMaxSampleSize": samples.map { $0.values.count }.max() ?? 0,
            "ScalesShared": !external || valueRange != nil, "YScaleShared": valueRange != nil,
            "ShowPanelLabels": !panelLabel.isEmpty, "FigureStateType": boxplot ? 36 : 37,
            "FigureState": figureState, "Class_Version": [1, 2, 3, 8, 1]
        ]) { _, value in value }
        if let panelLayout {
            figure["PanelAutoPosition"] = panelLayout.rows == nil
            if let margin = panelLayout.margin { figure["UsePanelMargins"] = margin > 0 }
        }
        let lines: [[String: Any]]
        if let reference {
            lines = [try MinitabBoxplotIntervalAnnotations.horizontalReference(reference, range: xRange, parent: modelPath)]
        } else if boxplot, samples.count == 2, let tTest {
            lines = try MinitabBoxplotIntervalAnnotations.lines(for: tTest, range: yRange,
                                                                 parent: export.figureLink + "/GraphModels/0")
        } else {
            lines = []
        }
        let verb: String
        switch kind {
        case .boxplot: verb = "BOXPLOT"
        case .individual: verb = "INDPLOT"
        case .interval: verb = "INTPLOT"
        case .histogram, .timeSeries: throw WorkbookReading.archiveError
        }
        return export.documents(figure: figure, title: title, worksheetID: worksheetID,
                                worksheetName: worksheetName, kind: kind,
                                statement: "\(verb) C1 * C2;",
                                variables: [response, grouping], annotations: lines, sourceSheet: graphsheet)
    }

    private static func node(classID: Int, id: Int, path: String, label: String, leaf: Bool,
                             panelModel: [String: Int]) -> [String: Any] {
        ["ClassId": classID, "Leaf": leaf, "LeafNodeID": id, "NodeID": id, "CategoryFigure": path, "TickLabel": label,
         "PanelModels": [panelModel], "SubCategories": [], "Class_Version": [1, 2, 3]]
    }

    private static func representation(type: Int, id: Int, tag: String, state: [String: Any],
                                       version: [Int], settings: [String: Any] = [:]) -> [String: Any] {
        let value = MinitabGraphWriting.element(0).merging([
            "DataRepType": type, "DataRepID": id, "Show": true, "Active": true, "Tag": tag,
            "ModelAttrIndex": 0, "OverlayMode": 0, "RequiresRawData": false,
            "DataRepState": state, "Class_Version": version
        ]) { _, value in value }.merging(settings) { _, value in value }
        return ["Key": type, "Value": value]
    }

    static func rowSelection(_ rows: some Collection<Int>, all: Bool = false) -> [String: Any] {
        var masks: [Int: UInt64] = [:]
        if !all {
            for row in rows { masks[row / 64, default: 0] |= UInt64(1) << (row % 64) }
        }
        let blocks = masks.keys.sorted().flatMap { word -> [UInt8] in
            let start = UInt64(word * 64 + 1).littleEndian
            let mask = masks[word]!.littleEndian
            return withUnsafeBytes(of: start) { Array($0) } + withUnsafeBytes(of: mask) { Array($0) }
        }
        return ["ClassId": 433, "UseAllRows": all || rows.isEmpty, "RowCt": rows.count, "Rows": [],
                "BlockSize": masks.count, "Blocks": blocks, "Class_Version": [2]]
    }
}
