import Foundation

enum MinitabCategoryPlotWriting {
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
        guard plot.isValid, plot.panels.count == 1 else { throw WorkbookReading.archiveError }
        let samples: [Sample] = try plot.panels[0].groups.map {
            ($0.label, $0.values, try Statistics.center($0.values), nil, nil, nil)
        }
        return try document(kind: .individual, samples: samples, title: title, categoryAxis: plot.categoryAxis,
                            valueAxis: plot.valueAxis, tTest: nil, base: base, index: index,
                            worksheetID: worksheetID, worksheetName: worksheetName)
    }

    static func document(_ plot: MinitabProjectGraph.Boxplot, title: String, base: String, index: Int,
                         worksheetID: String, worksheetName: String) throws -> MinitabGraphWriting.Documents {
        guard plot.isValid, plot.panels.count == 1 else { throw WorkbookReading.archiveError }
        let samples: [Sample] = try plot.panels[0].groups.map {
            guard let values = $0.observations, let box = $0.summary else { throw WorkbookReading.archiveError }
            return ($0.label, values, try Statistics.center(values), nil, nil, box)
        }
        return try document(kind: .boxplot, samples: samples, title: title, categoryAxis: plot.categoryAxis,
                            valueAxis: plot.valueAxis, tTest: nil, base: base, index: index,
                            worksheetID: worksheetID, worksheetName: worksheetName)
    }

    private static func document(kind: MinitabGraphWriting.Kind, samples: [Sample], title: String,
                                 categoryAxis: String, valueAxis: String, tTest: TTestPlots?,
                                 base: String, index: Int, worksheetID: String,
                                 worksheetName: String) throws -> MinitabGraphWriting.Documents {
        let boxplot = kind == .boxplot
        let nodeClass = boxplot ? 201 : 246
        let export = MinitabGraphWriting(base: base, index: index)
        let values = samples.flatMap(\.values)
        guard let minimum = values.min(), let maximum = values.max() else { throw WorkbookReading.archiveError }
        let groupedIntervals = tTest != nil && !boxplot && samples.count == 2
        let intervals = samples.count == 2 ? samples.flatMap { [$0.lower, $0.upper].compactMap { $0 } } : []
        let extent = min(minimum, intervals.min() ?? minimum)...max(maximum, intervals.max() ?? maximum)
        let labels = samples.map(\.label)
        let sameLabels = Set(labels).count != labels.count
        let keys = labels.enumerated().flatMap { index, label in
            Array(repeating: Cell.text(sameLabels ? "\(label) (\(index + 1))" : label),
                  count: samples[index].values.count)
        }
        let columns = [Column(id: "C1", name: "Значение", kind: .numeric, values: values.map(Cell.number)),
                       Column(id: "C2", name: categoryAxis, kind: .text, values: keys)]
        let response = MinitabGraphWriting.reference(to: export.graphsheetLink + "/Columns/0", index: 1)
        let grouping = MinitabGraphWriting.reference(to: export.graphsheetLink + "/Columns/1", index: 2)
        let xAxis = MinitabGraphWriting.emptyAxis.merging([
            "Graphsheet": try MinitabGraphWriting.graphsheet(columns, rows: values.count), "WorksheetVar": grouping
        ]) { _, value in value }
        let yAxis = MinitabGraphWriting.emptyAxis.merging([
            "Graphsheet": export.graphsheetLink, "WorksheetVar": response
        ]) { _, value in value }
        let model = MinitabGraphWriting.element(boxplot ? 204 : 249).merging([
            "ShowData": true, "GroupIndex": -1, "PanelColGroupNumber": -1, "XDataMin": 0, "XDataMax": 10,
            "YDataMin": minimum, "YDataMax": maximum, "XCol": xAxis, "YCol": yAxis,
            "ZCol": MinitabGraphWriting.emptyAxis, "NewModifiedYColExists": true, "NewModifiedYCol": response,
            "Rows": rowSelection(0..<values.count, all: true),
            "Class_Version": boxplot ? [1, 1, 4, 3, 1] : [1, 4, 3, 1]
        ]) { _, value in value }

        let missing = WorkbookReading.minitabMissingNumber
        let panelModel = ["ClassId": 0, "PanelIndex": 0, "ModelIndex": 0]
        let leafWidth = 10.0 / Double(samples.count)
        var rowStart = 0
        var leaves: [[String: Any]] = []
        for (sampleIndex, sample) in samples.enumerated() {
            guard let low = sample.values.min(), let high = sample.values.max() else {
                throw WorkbookReading.archiveError
            }
            let rowEnd = rowStart + sample.values.count
            let rows = rowStart..<rowEnd
            rowStart = rowEnd
            let leaf = node(classID: nodeClass, id: sampleIndex + 1, path: export.figureLink, label: sample.label,
                            leaf: true, panelModel: panelModel)
            let selection = rowSelection(rows)
            var state: [String: Any] = [
                "OriginalGroupNum": sampleIndex, "NumLeafNodesAtAndBelow": 1,
                "XValueMin": (Double(sampleIndex) + 0.25) * leafWidth,
                "XValueMax": (Double(sampleIndex) + 0.75) * leafWidth,
                "NonMissingSampleSizeAtNode": sample.values.count, "TotalSampleSizeAtNode": sample.values.count,
                "DataMin": low, "DataMax": high, "Mean": sample.mean,
                "TreeRows": selection, "IndividualRows": selection
            ]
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
        let tree = node(classID: nodeClass, id: samples.count + 1, path: export.figureLink, label: valueAxis,
                        leaf: false, panelModel: panelModel).merging([
            "SubCategories": leaves, "NumNonEmptySubCat": samples.count, "NumLeafNodesAtAndBelow": samples.count,
            "XValueMin": 0.25 * leafWidth, "XValueMax": (Double(samples.count) - 0.25) * leafWidth
        ]) { _, value in value }
        let annotations = tTest.flatMap(MinitabTTestGraphAnnotations.init)
        let xRange = 0.5...(Double(samples.count) + 0.5)
        let yRange = annotations?.extent(in: extent) ?? extent
        let frame = MinitabGraphWriting.element(0).merging([
            "XScale": MinitabGraphWriting.scale(axis: 1, minimum: xRange.lowerBound, maximum: xRange.upperBound),
            "YScale": MinitabGraphWriting.scale(axis: 2, minimum: yRange.lowerBound, maximum: yRange.upperBound), "ZScale": NSNull(),
            "XReference": [], "YReference": [], "XPtile": [], "YPtile": [], "Class_Version": [1, 2, 1, 1]
        ]) { _, value in value }
        let panel = MinitabGraphWriting.element(160).merging([
            "PanelLabel": ["PanelLabel": "", "Show": false], "GraphModels": [0], "Frame": frame,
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
        let means = tTest != nil && samples.count == 2 ? [
            representation(type: 37, id: firstAvailableID, tag: "Mean Symbols",
                state: ["ClassId": 154, "UserEntered": false, "Class_Version": [1, 2, 2]],
                version: [4, 1, 3, 1, 1]),
            representation(type: 16, id: firstAvailableID + 1, tag: "Mean Connect Line",
                state: ["ClassId": 55, "UserEntered": false, "Class_Version": [2, 1, 2]],
                version: [1, 3, 1, 3, 1, 1])
        ] : []
        var representations = (boxplot ? boxRepresentations : [individual]) + means +
            (annotations?.representations(startingAt: firstAvailableID, x: xRange, y: yRange) ?? [])
        if groupedIntervals, let sample = samples.first, let tTest {
            // INTBAR's SIDE describes the endpoint retained, independently of the t-test alternative.
            let side = sample.upper == nil ? -1 : (sample.lower == nil ? 1 : 0)
            func option(_ value: Double) -> [String: Any] {
                MinitabGraphWriting.setting(value).merging(["VarEntered": 2]) { _, entered in entered }
            }
            let state: [String: Any] = [
                "ClassId": 61, "UserEntered": false, "Class_Version": [2, 1, 2],
                "CICoeff": option(tTest.confidence), "CIFlag": option(1), "Side": option(Double(side)),
                "ShowSymbols": false, "VerticalBar": true, "NumOfCIBarsOnFig": samples.count
            ]
            representations.append(representation(type: 30, id: firstAvailableID + means.count,
                tag: "Confidence Interval Bar", state: state, version: [3, 1, 3, 1, 1],
                settings: ["NumXValuesPerMarker": 1, "NumYValuesPerMarker": 2, "NodeIDsBeingRendered": [Int]()]))
        }
        let dataRepList = MinitabGraphWriting.element(boxplot ? 105 : 128).merging([
            "GraphType": boxplot ? 17 : 18, "PanelIndices": [0],
            "DataReps": representations, "Class_Version": [1, 1, 1]
        ]) { _, value in value }
        let categoryScale = MinitabGraphWriting.scaleState(axis: 1, type: 7).merging([
            "ClassId": 52, "StateType": 4, "Class_Version": [1, 2, 3]
        ]) { _, value in value }
        var figureState: [String: Any] = ["ClassId": boxplot ? 205 : 0, "UnitDist": -1,
            "ModelDist": 0, "NoDTitle": true, "Class_Version": [1, 1, 7, 1, 7]]
        if !boxplot {
            var active = MinitabGraphWriting.setting(1)
            active["VarEntered"] = 2
            figureState["IndPlotActive"] = active
        }
        let figure = MinitabGraphWriting.element(boxplot ? 203 : 248, type: 2).merging([
            "GraphModels": [model], "Panels": [panel], "DataRepList": [dataRepList],
            "ScaleStates": [categoryScale, MinitabGraphWriting.scaleState(axis: 2, type: 2)],
            "AxisLabelStates": [try MinitabGraphWriting.axisLabel(categoryAxis, axis: 1),
                                try MinitabGraphWriting.axisLabel(valueAxis, axis: 2)],
            "OverallTreeType": 2, "OverallCategoryTree": tree, "PanelCategoryTrees": [["Key": 2, "Value": tree]],
            "Legends": [], "OutputElements": [], "GraphicsGroups": [MinitabGraphWriting.graphicsGroup([response, grouping])],
            "FigMaxSampleSize": samples.map { $0.values.count }.max() ?? 0,
            "ScalesShared": true, "ShowPanelLabels": false, "FigureStateType": boxplot ? 36 : 37,
            "FigureState": figureState, "Class_Version": [1, 2, 3, 8, 1]
        ]) { _, value in value }
        let lines: [[String: Any]]
        if boxplot, samples.count == 2, let tTest {
            lines = try MinitabBoxplotIntervalAnnotations.lines(for: tTest, range: yRange,
                                                                 parent: export.figureLink + "/GraphModels/0")
        } else {
            lines = []
        }
        return export.documents(figure: figure, title: title, worksheetID: worksheetID,
                                worksheetName: worksheetName, kind: kind,
                                statement: boxplot ? "BOXPLOT C1 * C2;" : "INDPLOT C1 * C2;",
                                variables: [response, grouping], annotations: lines)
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

    private static func rowSelection(_ rows: some Collection<Int>, all: Bool = false) -> [String: Any] {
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
