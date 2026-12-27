import Foundation

struct MinitabCategoryPlotDocument: Decodable {
    private typealias FigureStorage = MinitabHistogramDocument.FigureData

    private struct Variable: Decodable {
        enum Body: Decodable {
            case embedded(FigureStorage.Column.Body)
            case reference(String)

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let reference = try? container.decode(String.self) {
                    self = .reference(reference)
                } else {
                    self = .embedded(try container.decode(FigureStorage.Column.Body.self))
                }
            }
        }

        let WorksheetVarBody: Body?
        let WorksheetVar: String?

        private enum CodingKeys: CodingKey { case WorksheetVarBody, WorksheetVar }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            WorksheetVarBody = try fields.decodeIfPresent(Body.self, forKey: .WorksheetVarBody)
            WorksheetVar = try? fields.decode(String.self, forKey: .WorksheetVar)
        }
    }

    private struct GraphModel: Decodable {
        struct Axis: Decodable {
            struct Sheet: Decodable { let Columns: [Variable] }
            let sheet: Sheet?
            let variable: Variable?
            private enum CodingKeys: CodingKey { case Graphsheet, WorksheetVar }

            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                sheet = try? fields.decode(Sheet.self, forKey: .Graphsheet)
                variable = try? fields.decode(Variable.self, forKey: .WorksheetVar)
            }
        }

        let ClassId: Int
        let XCol: Axis?
        let YCol: Axis?
        let Rows: RowSelection?
        let IncludeRows: RowSelection?
        let CompressedXCol: Variable?
        let CompressedYCol: Variable?
        let NewModifiedYCol: Variable?
    }

    struct RowSelection: Decodable {
        let ClassId: Int
        let UseAllRows: Bool
        let RowCt: Int
        let BlockSize: Int
        let Blocks: [UInt8]

        func worksheetIndices(in count: Int) -> [Int]? {
            // Minitab can omit the bitmap for a contiguous prefix of the worksheet.
            guard RowCt <= count else { return nil }
            return indices(in: UseAllRows ? RowCt : count, allowingAllRows: true)
        }

        func indices(in count: Int, allowingAllRows: Bool = false) -> [Int]? {
            guard ClassId == 433, RowCt >= 0, RowCt <= count else { return nil }
            if RowCt == 0 { return [] }
            if allowingAllRows && UseAllRows {
                return RowCt == count && BlockSize == 0 && Blocks.isEmpty ? Array(0..<count) : nil
            }
            guard !UseAllRows, BlockSize > 0, BlockSize <= (count + 63) / 64,
                  Blocks.count == BlockSize * 16 else { return nil }
            func word(at offset: Int) -> UInt64 {
                (0..<8).reduce(0) { $0 | (UInt64(Blocks[offset + $1]) << (8 * $1)) }
            }
            var result: [Int] = []
            var previous = -64
            for offset in stride(from: 0, to: Blocks.count, by: 16) {
                // Every bitmap word starts with the one-based index of its first row.
                guard let start = Int(exactly: word(at: offset)), (1...count).contains(start),
                      start - 1 >= previous + 64, (start - 1).isMultiple(of: 64) else { return nil }
                previous = start - 1
                var mask = word(at: offset + 8)
                while mask != 0 {
                    let index = previous + mask.trailingZeroBitCount
                    guard index < count, result.count < RowCt else { return nil }
                    result.append(index)
                    mask &= mask - 1
                }
            }
            return result.count == RowCt ? result : nil
        }
    }

    private struct Node: Decodable {
        struct Branch: Decodable { let Value: Node }
        struct PanelModel: Decodable, Hashable { let PanelIndex: Int; let ModelIndex: Int }

        let ClassId: Int
        let Leaf: Bool
        let TickLabel: String?
        let SubCategories: [Branch]?
        let PanelModels: [PanelModel]?
        let NonMissingSampleSizeAtNode: Int?
        let Mean: Double?
        let IntervalBarMin: Double?
        let IntervalBarMax: Double?
        let Median: Double?
        let BoxYMin: [Double]?
        let BoxYMax: [Double]?
        let WhiskerYMin: [Double]?
        let WhiskerYMax: [Double]?
        let OutlierRows: RowSelection?
        let IndividualRows: RowSelection?
        var mean: Double? {
            guard let Mean, Mean.isFinite, abs(Mean) != WorkbookReading.minitabMissingNumber else { return nil }
            return Mean
        }

        func confidenceInterval(level: Double, side: Double) -> MinitabProjectGraph.IndividualValuePlot.ConfidenceInterval? {
            guard side == -1 || side == 0 || side == 1 else { return nil }
            func endpoint(_ value: Double?) -> Double? {
                guard let value, value.isFinite, abs(value) != WorkbookReading.minitabMissingNumber else { return nil }
                return value
            }
            let interval = MinitabProjectGraph.IndividualValuePlot.ConfidenceInterval(
                lower: side == 1 ? nil : endpoint(IntervalBarMin),
                upper: side == -1 ? nil : endpoint(IntervalBarMax),
                level: level
            )
            return interval.isValid ? interval : nil
        }

        func appendLeaves(classID: Int, path: [String], depth: Int, to result: inout [(label: String, node: Node)]) -> Bool {
            guard ClassId == classID, depth < 12, result.count < 2_048 else { return false }
            let next = path + (TickLabel.flatMap { $0.isEmpty ? nil : [$0] } ?? [])
            if Leaf {
                result.append((next.joined(separator: " · "), self))
                return true
            }
            return SubCategories?.allSatisfy {
                $0.Value.appendLeaves(classID: classID, path: next, depth: depth + 1, to: &result)
            } ?? false
        }
    }

    private struct FigureData: Decodable {
        struct Representation: Decodable {
            struct Element: Decodable {
                struct Plot: Decodable {
                    struct State: Decodable {
                        struct Option: Decodable { let Value: Double?; let VarEntered: Int? }
                        let Hinge: Option?
                        let CICoeff: Option?
                        let CIFlag: Option?
                        let ExternalFlag: Option?
                        let ErrbarFlag: Option?
                        let ErrbarMultiplier: Option?
                        let Side: Option?

                        private enum CodingKeys: CodingKey { case Hinge, CICoeff, CIFlag, ExternalFlag, ErrbarFlag, ErrbarMultiplier, Side }

                        init(from decoder: any Decoder) throws {
                            let values = try decoder.container(keyedBy: CodingKeys.self)
                            Hinge = try? values.decode(Option.self, forKey: .Hinge)
                            CICoeff = try? values.decode(Option.self, forKey: .CICoeff)
                            CIFlag = try? values.decode(Option.self, forKey: .CIFlag)
                            ExternalFlag = try? values.decode(Option.self, forKey: .ExternalFlag)
                            ErrbarFlag = try? values.decode(Option.self, forKey: .ErrbarFlag)
                            ErrbarMultiplier = try? values.decode(Option.self, forKey: .ErrbarMultiplier)
                            Side = try? values.decode(Option.self, forKey: .Side)
                        }
                    }
                    let DataRepState: State?
                    let Show: Bool?
                    let Active: Bool?
                }
                let Key: Int
                let Value: Plot
            }
            let GraphType: Int
            let DataReps: [Element]

            func shows(_ type: Int) -> Bool {
                DataReps.contains { $0.Key == type && $0.Value.Show != false && $0.Value.Active != false }
            }
        }
        struct PanelTree: Decodable { let Value: Node }
        struct Panel: Decodable {
            struct Frame: Decodable {
                struct Grid: Decodable { let Show: Bool?; let MajorTickPositions: [Double]? }
                struct Scale: Decodable {
                    struct Calculation: Decodable {
                        let AdjScaleMin: Double?
                        let AdjScaleMax: Double?
                        let StampIndices: [Int]?
                    }
                    let DataMin: Double?
                    let DataMax: Double?
                    let CalcScale: Calculation?

                    private enum CodingKeys: CodingKey { case DataMin, DataMax, CalcScale }
                    init(from decoder: any Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        DataMin = try fields.decodeIfPresent(Double.self, forKey: .DataMin)
                        DataMax = try fields.decodeIfPresent(Double.self, forKey: .DataMax)
                        CalcScale = try? fields.decode(Calculation.self, forKey: .CalcScale)
                    }
                }
                let XScale: Scale?
                let YScale: Scale?
                let XGridLine: Grid?
                let YGridLine: Grid?

                private enum CodingKeys: CodingKey { case XScale, YScale, XGridLine, YGridLine }
                init(from decoder: any Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    XScale = try fields.decodeIfPresent(Scale.self, forKey: .XScale)
                    YScale = try fields.decodeIfPresent(Scale.self, forKey: .YScale)
                    XGridLine = try? fields.decode(Grid.self, forKey: .XGridLine)
                    YGridLine = try? fields.decode(Grid.self, forKey: .YGridLine)
                }
            }
            let PanelLabel: FigureStorage.Panel.Label?
            let GraphModels: [Int]?
            let Frame: Frame?
        }
        struct AxisLabels: Decodable {
            let AxisLabel: FigureStorage.AxisLabelState.Label?
            let AxisLabels: [FigureStorage.AxisLabelState.Label]?

            var enteredText: String? {
                guard let label = AxisLabel?.LabelText, label.VarEntered == 3 else { return nil }
                return label.WorksheetVar?.values.TextData?.first
            }
            var text: String {
                let explicit = AxisLabel?.LabelText?.WorksheetVar?.values.TextData?.first
                if let explicit, !explicit.isEmpty, explicit != "Default Axis Label" { return explicit }
                return (AxisLabels ?? []).compactMap { $0.LabelText?.WorksheetVar?.values.TextData?.first }
                    .filter { !$0.isEmpty && $0 != "Default Axis Label" }.joined(separator: " · ")
            }
            var isIndex: Bool {
                let labels = (AxisLabels ?? []).compactMap { $0.LabelText?.WorksheetVar?.values.TextData?.first }
                    .filter { !$0.isEmpty && $0 != "Default Axis Label" }
                if !labels.isEmpty { return labels == ["Index"] }
                return (enteredText ?? text) == "Index"
            }
        }
        struct State: Decodable {
            struct RegionManager: Decodable {
                struct PanelAttributes: Decodable {
                    struct Option: Decodable {
                        let VarEntered: Int?
                        let Value: Double?
                        var entered: Double? { VarEntered == 2 || VarEntered == 3 ? Value : nil }
                    }
                    let Rows: Option?
                    let Cols: Option?
                    let Margin: Option?
                    let VFirst: Option?
                    let VLast: Option?

                    var layout: MinitabProjectGraph.IndividualValuePlot.PanelLayout? {
                        let result = MinitabProjectGraph.IndividualValuePlot.PanelLayout(
                            rows: Rows?.entered.flatMap { Int(exactly: $0) },
                            columns: Cols?.entered.flatMap { Int(exactly: $0) },
                            margin: Margin?.entered,
                            variablesFirst: VFirst?.entered == 1 ? true : (VLast?.entered == 1 ? false : nil))
                        return result == .init() ? nil : result
                    }
                }
                let PanelAttr: PanelAttributes?
            }
            struct JitterAttributes: Decodable {
                struct Amount: Decodable { let Value: Double? }
                let JitterState: Int?
                let XJitter: Amount?
                let YJitter: Amount?
                var jitter: MinitabProjectGraph.IndividualValuePlot.Jitter? {
                    guard JitterState == 3, let x = XJitter?.Value, let y = YJitter?.Value else { return nil }
                    let result = MinitabProjectGraph.IndividualValuePlot.Jitter(x: x, y: y)
                    return result.isValid ? result : nil
                }
            }
            struct StampVariables: Decodable {
                let axes: [GraphModel.Axis]?
                private enum CodingKeys: CodingKey { case GraphVarGroup }
                init(from decoder: any Decoder) throws {
                    let fields = try? decoder.container(keyedBy: CodingKeys.self)
                    axes = try? fields?.decode([GraphModel.Axis].self, forKey: .GraphVarGroup)
                }
            }
            let TimeUnitsBitMask: Int?
            let StampVars: StampVariables?
            let JitterAttr: JitterAttributes?
            let RegionMgr: RegionManager?
            let NoBrush: RegionManager.PanelAttributes.Option?
            let Gaps: Bool?
        }

        let ClassId: Int
        let GraphModels: [GraphModel]
        let Panels: [Panel]
        let DataRepList: [Representation]
        let ScaleStates: [FigureStorage.Scale]?
        let AxisLabelStates: [AxisLabels]?
        let OverallCategoryTree: Node?
        let PanelCategoryTrees: [PanelTree]?
        let YScaleShared: Bool?
        let FigureState: State?
    }

    private struct ReferencePanel: Decodable {
        struct FrameData: Decodable {
            struct Reference: Decodable {
                struct State: Decodable {
                    struct Position: Decodable { let Value: Double }
                    let ReferencePos: Position
                }
                let ReferenceState: State
            }
            let YReference: [Reference]
        }
        let Frame: FrameData
        let PanelLabel: FigureStorage.Panel.Label
        let GraphModels: [Int]
    }

    // Validate the saved layout and literal options without executing project commands.
    struct Gage: Decodable {
        private struct Body: Decodable {
            struct Group: Decodable {
                struct Figure: Decodable {
                    let Panels: [ReferencePanel]
                    let GraphModels: [GraphModel]
                }
                let HelpHome: Int
                let Figures: [Figure]
            }
            struct Sheet: Decodable { let Columns: [FigureStorage.Column] }
            let FigureList: [Group]
            let Graphsheets: [Sheet]
        }
        private let Graph: Body

        static func restore(_ bytes: Data, path: String, lines: [String], source: Worksheet?,
                            columns: [String]) -> GageRunChart.Result? {
            guard let source, (3...4).contains(columns.count),
                  lines.count == columns.count + 1 || lines.count == columns.count + 2,
                  let main = try? SessionSyntax.read(lines[0][...], number: 1),
                  main.verb == "RNGAGE", main.tokens.count == 1, !main.tokens[0].quoted, main.ending == .subcommand
            else { return nil }
            var inputs: [Column] = []
            let roles = ["PARTS", "OPERS", "RESPONSE", "TRIALS"].prefix(columns.count)
            for (i, verb) in roles.enumerated() {
                guard let line = try? SessionSyntax.read(lines[i + 1][...], number: i + 2),
                      line.verb == verb, line.tokens.count == 2, !line.tokens[0].quoted,
                      line.ending == (i + 2 == lines.count ? .period : .subcommand),
                      let input = try? SessionCommands.column(line.tokens[1], in: source),
                      columns.contains(input.id) else { return nil }
                inputs.append(input)
            }
            var options = GageRunChart.Options()
            if lines.count == columns.count + 2 {
                guard let line = try? SessionSyntax.read(lines[lines.count - 1][...], number: lines.count),
                      line.verb == "MU", line.tokens.count == 2, !line.tokens[0].quoted, line.ending == .period,
                      let mean = line.tokens[1].number, mean.isFinite, abs(mean) != WorkbookReading.minitabMissingNumber
                else { return nil }
                options.historicalMean = mean
            }
            // DependentColumns is unordered. Roles come from the validated clauses.
            guard Set(inputs.map(\.id)) == Set(columns) else { return nil }
            let rowCount = inputs[2].dataRowCount
            guard let graph = try? JSONDecoder().decode(Self.self, from: bytes).Graph,
                  graph.FigureList.count == 1, let group = graph.FigureList.first, group.HelpHome == 121050,
                  group.Figures.count == 1, let figure = group.Figures.first,
                  graph.Graphsheets.count == 1, let data = graph.Graphsheets.first?.Columns, data.count == 1,
                  data[0].WorksheetVarBody.name == inputs[2].name, let y = data[0].values.NumericData,
                  // With unequal repetitions Minitab can append a missing Y at the final X slot.
                  y.count == rowCount || (y.count == rowCount + 1 && y.last == WorkbookReading.minitabMissingNumber),
                  case .embedded(let axis) = figure.GraphModels.first?.XCol?.variable?.WorksheetVarBody,
                  axis.name == inputs[1].name, let x = axis.VarData.VarDataBody.NumericData, x.count == y.count,
                  let labels = axis.numericLabels,
                  let chart = try? GageRunChart.fit(parts: inputs[0], operators: inputs[1], measurements: inputs[2],
                                                    trials: inputs.count == 4 ? inputs[3] : nil, options: options),
                  figure.Panels.count == chart.panels.count, figure.GraphModels.count == chart.panels.count
            else { return nil }

            let root = "/" + path + "/Graph/"
            let horizontal = root + "FigureList/0/Figures/0/GraphModels/0/XCol/WorksheetVar/WorksheetVarBody"
            let vertical = root + "Graphsheets/0/Columns/0/WorksheetVarBody"
            for (i, part) in chart.panels.enumerated() {
                let panel = figure.Panels[i], model = figure.GraphModels[i]
                guard panel.GraphModels == [i], panel.PanelLabel.PanelLabel == part.id.text,
                      panel.Frame.YReference.count == 1,
                      let center = panel.Frame.YReference.first?.ReferenceState.ReferencePos.Value,
                      abs(center - chart.center) <= 1e-13 * max(1, abs(chart.center)),
                      model.ClassId == 280, case .reference(vertical) = model.YCol?.variable?.WorksheetVarBody,
                      let rows = model.Rows?.worksheetIndices(in: rowCount),
                      rows == part.series.flatMap({ $0.points.map { $0.id - 1 } }).sorted() else { return nil }
                if i > 0 {
                    guard case .reference(horizontal) = model.XCol?.variable?.WorksheetVarBody else { return nil }
                }
                for series in part.series {
                    let name = chart.operators[series.id].text
                    // X encodes the rank within the series, even for trial labels like 10, 20.
                    for (rank, point) in series.points.enumerated() {
                        let row = point.id - 1
                        let slot = series.id * chart.maxTrials + rank
                        guard y[row] == point.value, x[row] == Double(slot),
                              labels.indices.contains(slot), labels[slot].Key == Double(slot),
                              labels[slot].Value == name else { return nil }
                    }
                }
            }
            return chart
        }
    }

    struct MainEffects: Decodable {
        private struct Model: Decodable { let ClassId: Int }
        private let Panels: [ReferencePanel]
        private let GraphModels: [Model]
        private let PanelCategoryTrees: [FigureData.PanelTree]
        private let DataRepList: [FigureData.Representation]
        private let YScaleShared: Bool

        var tables: [MinitabProjectTable]? {
            guard YScaleShared, (1...32).contains(Panels.count),
                  Panels.count == PanelCategoryTrees.count, Panels.count == GraphModels.count,
                  GraphModels.allSatisfy({ $0.ClassId == 204 }), DataRepList.count == Panels.count,
                  DataRepList.allSatisfy({ $0.GraphType == 17 && $0.shows(16) && $0.shows(37) }),
                  let response = PanelCategoryTrees.first?.Value.TickLabel, !response.isEmpty,
                  let grand = Panels.first?.Frame.YReference.first?.ReferenceState.ReferencePos.Value,
                  grand.isFinite, abs(grand) != WorkbookReading.minitabMissingNumber else { return nil }
            var panels = [MinitabProjectTable]()
            for i in Panels.indices {
                let panel = Panels[i], root = PanelCategoryTrees[i].Value
                guard panel.GraphModels == [i], let name = panel.PanelLabel.PanelLabel, !name.isEmpty,
                      panel.Frame.YReference.count == 1, panel.Frame.YReference[0].ReferenceState.ReferencePos.Value == grand,
                      root.ClassId == 201, root.TickLabel == response, let levels = root.SubCategories,
                      (2...2048).contains(levels.count) else { return nil }
                var rows = [[Cell]]()
                for level in levels {
                    let node = level.Value
                    guard node.ClassId == 201, node.Leaf, let label = node.TickLabel, !label.isEmpty,
                          node.PanelModels?.count == 1, node.PanelModels?.first?.PanelIndex == i,
                          node.PanelModels?.first?.ModelIndex == i, let mean = node.mean else { return nil }
                    rows.append([.text(label), .missing, .number(mean)])
                }
                panels.append(.init(section: RawEffectsPlot.panelSection, title: name,
                                    headers: [name, "", response], rows: rows))
            }
            return [RawEffectsPlot.options(factors: panels.map { $0.headers[0] }, interaction: false,
                                           grand: grand, title: nil)] + panels
        }
    }

    struct Interactions: Decodable {
        private struct Legend: Decodable {
            struct Section: Decodable {
                struct Header: Decodable { let SectionHeader: [String] }
                let SectionHeader: Header
            }
            let LegendSection: [Section]

            var name: String? {
                guard LegendSection.count == 1, let labels = LegendSection.first?.SectionHeader.SectionHeader,
                      labels.count == 1 else { return nil }
                return labels.first
            }
        }
        private struct Model: Decodable {
            struct Axis: Decodable {
                struct Variable: Decodable {
                    struct Body: Decodable { let Name: String }
                    let WorksheetVarBody: Body
                }
                let WorksheetVar: Variable
                var name: String { WorksheetVar.WorksheetVarBody.Name }
            }
            let ClassId: Int
            let ShowData: Bool
            let XCol, YCol: Axis
        }
        private struct Panel: Decodable { let GraphModels: [Int] }
        private let Panels: [Panel]
        private let GraphModels: [Model]
        private let Legends: [Legend]
        private let PanelCategoryTrees: [FigureData.PanelTree]
        private let DataRepList: [MinitabContourDocument.Layer]

        var tables: [MinitabProjectTable]? {
            guard (1...64).contains(Panels.count), !Legends.isEmpty, Panels.count.isMultiple(of: Legends.count),
                  GraphModels.count == Panels.count, PanelCategoryTrees.count == Panels.count,
                  DataRepList.count == Panels.count, let response = GraphModels.first?.YCol.name,
                  !response.isEmpty else { return nil }
            // Legends describe matrix rows independently of the horizontal factor order.
            let rows = Legends.compactMap(\.name)
            let columns = GraphModels.prefix(Panels.count / Legends.count).map { $0.XCol.name }
            guard rows.count == Legends.count, Set(rows).count == rows.count, Set(columns).count == columns.count,
                  !rows.contains(""), !columns.contains("") else { return nil }
            var panels = [MinitabProjectTable]()
            var remaining = WorkbookReading.maxCells / 3
            for (i, model) in GraphModels.enumerated() {
                let axis = columns[i % columns.count], group = rows[i / columns.count]
                guard model.ClassId == 245, model.XCol.name == axis, model.YCol.name == response,
                      Panels[i].GraphModels == [i] else { return nil }
                guard model.ShowData else { continue }
                let layer = DataRepList[i], root = PanelCategoryTrees[i].Value
                guard layer.GraphType == 57, layer.DataReps.filter(\.Value.Show).map(\.Key) == [16, 37],
                      root.ClassId == 201, let levels = root.SubCategories, !levels.isEmpty else { return nil }
                var points = [[Cell]]()
                for level in levels {
                    let x = level.Value
                    guard x.ClassId == 201, let label = x.TickLabel, !label.isEmpty,
                          let series = x.SubCategories, !series.isEmpty, series.count <= remaining else { return nil }
                    remaining -= series.count
                    for entry in series {
                        let node = entry.Value
                        guard node.ClassId == 201, node.Leaf, let key = node.TickLabel, !key.isEmpty,
                              node.PanelModels?.count == 1, node.PanelModels?.first?.PanelIndex == i,
                              node.PanelModels?.first?.ModelIndex == i, let mean = node.mean else { return nil }
                        points.append([.text(label), .text(key), .number(mean)])
                    }
                }
                panels.append(.init(section: RawEffectsPlot.panelSection, title: axis + " × " + group,
                                    headers: [axis, group, response], rows: points))
            }
            guard !panels.isEmpty else { return nil }
            return [TaguchiAnalysis.matrixSettings(rowNames: rows, columnNames: columns, title: nil)] + panels
        }
    }

    // Legacy CHART links its bar style to the legend. The panel tree stores the actual heights.
    struct LegacyBars: Decodable {
        private struct Chart: Decodable {
            struct Model: Decodable { let ClassId: Int; let ShowData, XIsSecondary, YIsSecondary: Bool }
            struct State: Decodable { let StackedData: Bool; let AxisFunctions: [Int] }
            struct Layer: Decodable {
                struct Mark: Decodable {
                    struct Style: Decodable { let Show, Active: Bool }
                    let Key: Int
                    let Value: Style
                }
                let GraphType: Int
                let DataReps: [Mark]
            }
            struct Tree: Decodable {
                struct Branch: Decodable { let Value: Tree }
                let ClassId: Int
                let Leaf, Empty, Missing: Bool
                let TickLabel: String
                let YValueMin, YValueMax, SumYNodesBelow: Double
                let SubCategories: [Branch]
            }
            struct PanelTree: Decodable { let Value: Tree }
            let ClassId: Int
            let GraphModels: [Model]
            let FigureState: State
            let DataRepList: [Layer]
            let Panels: [FigureData.Panel]
            let PanelCategoryTrees: [PanelTree]
            let AxisLabelStates: [FigureData.AxisLabels]
            let ScaleStates: [FigureStorage.Scale]
        }
        private let Figure: Chart

        static func connectedCategories(from decoder: Decoder) -> MinitabProjectGraph.TimeSeries? {
            guard let figure = try? Chart(from: decoder) else { return nil }
            return LegacyBars(Figure: figure).line
        }

        var preview: (bars: MinitabProjectGraph.Bars?, line: MinitabProjectGraph.TimeSeries?)? {
            if let bars { return (bars, nil) }
            if let line { return (nil, line) }
            return nil
        }

        private var line: MinitabProjectGraph.TimeSeries? {
            guard let data = categories(connected: true),
                  let row = data.values.first else { return nil }
            let series = MinitabProjectGraph.TimeSeries(subtitle: nil, footnote: nil, timeAxis: data.categoryAxis,
                                                        valueAxis: data.valueAxis, stamps: data.categories,
                                                        values: row.compactMap { $0 }, connected: true, symbols: true)
            return series.isValid ? series : nil
        }

        var bars: MinitabProjectGraph.Bars? { categories(connected: false) }

        private func categories(connected: Bool) -> MinitabProjectGraph.Bars? {
            let meanPlot = connected && Figure.ClassId == 620
            guard meanPlot || Figure.ClassId == 208, Figure.GraphModels.count == 1, let model = Figure.GraphModels.first,
                  model.ClassId == (meanPlot ? 621 : 209), model.ShowData, !model.XIsSecondary, !model.YIsSecondary,
                  !Figure.FigureState.StackedData,
                  Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == (meanPlot ? 68 : 4),
                  layer.DataReps.filter({ $0.Value.Show && $0.Value.Active }).map(\.Key) == (connected ? [50, 32] : [4]),
                  Figure.Panels.count == 1, Figure.Panels[0].GraphModels == [0],
                  Figure.PanelCategoryTrees.count == 1, Figure.ScaleStates.map(\.CalcScaleType) == [7, 2],
                  Figure.AxisLabelStates.count == 2, let axes = Figure.AxisLabelStates[0].AxisLabels,
                  let category = axes.last?.LabelText?.WorksheetVar?.values.TextData?.first else { return nil }
            let groups = Figure.PanelCategoryTrees[0].Value.SubCategories
            guard let first = groups.first else { return nil }
            let valueAxis = Figure.AxisLabelStates[1].text
            let series: String?
            let labels: [String]
            switch Figure.FigureState.AxisFunctions {
            case [meanPlot ? 2 : (connected ? 8 : 0)] where axes.count == 1:
                series = nil
                labels = [valueAxis]
            case [1] where !connected && axes.count == 2:
                guard let name = axes[0].LabelText?.WorksheetVar?.values.TextData?.first,
                      !first.Value.SubCategories.isEmpty else { return nil }
                series = name
                labels = first.Value.SubCategories.map { $0.Value.TickLabel }
            default: return nil
            }
            guard labels.count <= 2048 / groups.count else { return nil }
            var values = Array(repeating: [Double?](), count: labels.count)
            for group in groups {
                guard group.Value.Leaf == (series == nil) else { return nil }
                let entries = series == nil ? [group] : group.Value.SubCategories
                guard entries.count == labels.count else { return nil }
                for (i, entry) in entries.enumerated() {
                    let bar = entry.Value, value = bar.SumYNodesBelow
                    guard bar.ClassId == (meanPlot ? 617 : 206), bar.Leaf, !bar.Empty, !bar.Missing, bar.SubCategories.isEmpty,
                          series == nil || bar.TickLabel == labels[i],
                          value.isFinite, abs(value) != WorkbookReading.minitabMissingNumber,
                          bar.YValueMin == min(0, value), bar.YValueMax == max(0, value) else { return nil }
                    values[i].append(value)
                }
            }
            let chart = MinitabProjectGraph.Bars(categories: groups.map { $0.Value.TickLabel }, labels: labels,
                                                 values: values, categoryAxis: category, valueAxis: valueAxis,
                                                 stacked: false, seriesAxis: series)
            return chart.isValid ? chart : nil
        }
    }

    private let Figure: FigureData

    func timeSeries(path: String, command: String, read: (String) -> Data?, sourceWorksheet: Worksheet?,
                    subtitle: String?, footnotes: [String]) -> MinitabProjectGraph.TimeSeries? {
        let footnote = footnotes.isEmpty ? nil : footnotes.joined(separator: "\n")
        if let indexed = indexedSourceTimeSeries(path: path, sourceWorksheet: sourceWorksheet, subtitle: subtitle, footnote: footnote) {
            return indexed
        }
        if Figure.FigureState?.Gaps != true, let selected = selectedSourceTimeSeries(sourceWorksheet: sourceWorksheet, subtitle: subtitle, footnote: footnote) {
            return selected
        }
        guard Figure.GraphModels.count == 1, Figure.Panels.count == 1,
              Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == 8,
              let model = Figure.GraphModels.first, model.ClassId == 381,
              case .reference(let reference) = model.YCol?.variable?.WorksheetVarBody,
              let match = reference.wholeMatch(of: #//(commands/[0-9]+/figures/[0-9]+/figure)/Figure/GraphModels/0/YCol/Graphsheet/Columns/([0-9]+)/WorksheetVarBody/#),
              let column = Int(match.2), match.1.hasPrefix(command + "/figures/") else { return nil }
        let source: Self
        if match.1 == path {
            source = self
        } else {
            guard let bytes = read(String(match.1) + ".json"),
                  let other = try? JSONDecoder().decode(Self.self, from: bytes) else { return nil }
            source = other
        }
        guard let columns = source.Figure.GraphModels.first?.YCol?.sheet?.Columns, columns.indices.contains(column),
              case .embedded(let sales) = columns[column].WorksheetVarBody,
              let values = sales.VarData.VarDataBody.NumericData, values.count <= WorkbookReading.maxCells,
              let rows = model.Rows?.indices(in: values.count, allowingAllRows: true),
              let horizontal = Figure.AxisLabelStates?.first else { return nil }
        func applyGaps(to result: inout MinitabProjectGraph.TimeSeries) -> Bool {
            guard Figure.FigureState?.Gaps == true else { return true }
            guard case .embedded(let x) = model.XCol?.variable?.WorksheetVarBody,
                  let positions = x.VarData.VarDataBody.NumericData, positions.count == values.count else { return false }
            if let included = model.IncludeRows, included.indices(in: values.count) != rows { return false }
            result.positions = rows.map { positions[$0] }
            var segment = 0
            result.segments = rows.enumerated().map { index, row in
                if index > 0 && row != rows[index - 1] + 1 { segment += 1 }
                return segment
            }
            return result.isValid
        }
        let sourceRows: [Int]?
        if Figure.FigureState?.NoBrush?.Value != 1, let sourceWorksheet,
           let link = model.YCol?.variable?.WorksheetVar, let column = MinitabPlotColumnLink.column(path: link, in: sourceWorksheet) {
            if column.kind != .text, column.dataRowCount == values.count, column.values.count >= values.count,
               zip(column.values, values).allSatisfy({ ($0.number ?? WorkbookReading.minitabMissingNumber) == $1 }) {
                sourceRows = rows.map { $0 + 1 }
            } else { sourceRows = nil }
        } else { sourceRows = nil }
        let axis = horizontal.enteredText ?? horizontal.text
        let valueAxis = Figure.AxisLabelStates?.dropFirst().first?.enteredText ?? sales.name ?? ""
        let stamps: [FigureStorage.Column.Body]
        if let links = Figure.FigureState?.StampVars?.axes, !links.isEmpty {
            let prefix = "/" + String(match.1) + "/Figure/GraphModels/0/YCol/Graphsheet/Columns/"
            guard links.count <= 3 else { return nil }
            stamps = links.compactMap { entry in
                guard case .reference(let link) = entry.variable?.WorksheetVarBody,
                      link.hasPrefix(prefix),
                      let tail = link.dropFirst(prefix.count).wholeMatch(of: #/([0-9]+)/WorksheetVarBody/#),
                      let index = Int(tail.1), columns.indices.contains(index),
                      case .embedded(let body) = columns[index].WorksheetVarBody else { return nil }
                return body
            }
            guard stamps.count == links.count else { return nil }
        } else {
            let dates = columns.compactMap { element -> FigureStorage.Column.Body? in
                guard case .embedded(let body) = element.WorksheetVarBody, body.name == axis, body.dateDisplay != nil else { return nil }
                return body
            }
            guard dates.count <= 1 else { return nil }
            stamps = dates
        }
        let indexScale = axis == "Index" || (horizontal.enteredText != nil && (Figure.FigureState?.TimeUnitsBitMask ?? 0) == 0)
        if stamps.isEmpty, indexScale, case .embedded(let x) = model.XCol?.variable?.WorksheetVarBody,
           let positions = x.VarData.VarDataBody.NumericData, positions.count == values.count {
            var result = MinitabProjectGraph.TimeSeries(subtitle: subtitle, footnote: footnote, timeAxis: axis, valueAxis: valueAxis,
                stamps: rows.map { Cell.number(positions[$0]).text }, values: rows.map { values[$0] },
                connected: layer.shows(50), symbols: layer.shows(33), sourceRows: sourceRows)
            return applyGaps(to: &result) && result.isValid ? result : nil
        }
        guard !stamps.isEmpty, stamps.allSatisfy({ stamp in
            let data = stamp.VarData.VarDataBody
            return (data.TextData?.count ?? data.NumericData?.count) == values.count
        }) else { return nil }
        func label(_ row: Int) -> String? {
            let parts: [String] = stamps.compactMap { stamp in
                let data = stamp.VarData.VarDataBody
                if let text = data.TextData { return text[row] }
                guard let number = data.NumericData?[row], number != WorkbookReading.minitabMissingNumber else { return nil }
                return stamp.dateDisplay == nil ? Cell.number(number).text : stamp.dateLabel(number)
            }
            return parts.count == stamps.count ? parts.joined(separator: " · ") : nil
        }
        var result = MinitabProjectGraph.TimeSeries(subtitle: subtitle, footnote: footnote, timeAxis: axis, valueAxis: valueAxis,
            stamps: rows.compactMap(label), values: rows.map { values[$0] },
            connected: layer.shows(50), symbols: layer.shows(33), sourceRows: sourceRows)
        let frame = Figure.Panels.first?.Frame
        if let x = frame?.XScale?.CalcScale, let y = frame?.YScale?.CalcScale,
           let xMin = x.AdjScaleMin, let xMax = x.AdjScaleMax, let yMin = y.AdjScaleMin, let yMax = y.AdjScaleMax,
           let ticks = x.StampIndices, (1...2048).contains(ticks.count), ticks.allSatisfy({ $0 > 0 && $0 <= values.count }),
           case .embedded(let time) = model.XCol?.variable?.WorksheetVarBody,
           let positions = time.VarData.VarDataBody.NumericData, positions.count == values.count {
            let axes = MinitabProjectGraph.TimeSeries.Axes(xMin: xMin, xMax: xMax, yMin: yMin, yMax: yMax,
                positions: rows.map { positions[$0] }, ticks: ticks.map { positions[$0 - 1] },
                labels: ticks.compactMap { label($0 - 1) })
            if axes.valid(count: rows.count) { result.axes = axes }
        }
        return applyGaps(to: &result) && result.isValid ? result : nil
    }

    private func indexedSourceTimeSeries(path: String, sourceWorksheet: Worksheet?, subtitle: String?, footnote: String?)
        -> MinitabProjectGraph.TimeSeries? {
        guard let state = Figure.FigureState, state.NoBrush?.Value == 0,
              Figure.GraphModels.count == 1, Figure.Panels.count == 1,
              Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == 8,
              let model = Figure.GraphModels.first, model.ClassId == 381,
              let sheet = sourceWorksheet, let link = model.YCol?.variable?.WorksheetVar,
              let column = MinitabPlotColumnLink.column(path: link, in: sheet),
              case .reference(let yReference) = model.YCol?.variable?.WorksheetVarBody,
              let horizontal = Figure.AxisLabelStates?.first,
              horizontal.isIndex,
              Figure.FigureState?.StampVars?.axes?.isEmpty != false,
              case .embedded(let x) = model.XCol?.variable?.WorksheetVarBody,
              let positions = x.VarData.VarDataBody.NumericData else { return nil }
        guard column.kind != .text else { return nil }
        let snapshot: [Double]
        if yReference == link + "/WorksheetVarBody" {
            guard column.values.count >= column.dataRowCount else { return nil }
            snapshot = column.values.prefix(column.dataRowCount).map { $0.number ?? WorkbookReading.minitabMissingNumber }
        } else {
            let prefix = "/" + path + "/Figure/GraphModels/0/YCol/Graphsheet/Columns/"
            guard yReference.hasPrefix(prefix),
                  let match = yReference.dropFirst(prefix.count).wholeMatch(of: #/([0-9]+)/WorksheetVarBody/#),
                  let index = Int(match.1), let columns = model.YCol?.sheet?.Columns, columns.indices.contains(index),
                  case .embedded(let body) = columns[index].WorksheetVarBody,
                  let saved = body.VarData.VarDataBody.NumericData else { return nil }
            snapshot = saved
        }
        // A complete indexed series uses the worksheet directly. Compressed subsets
        // must keep their saved coordinates, even when the worksheet has since changed.
        let full = state.Gaps == false && model.IncludeRows?.UseAllRows == true
        guard state.Gaps == true || (full && model.CompressedXCol == nil && model.CompressedYCol == nil
              && model.NewModifiedYCol == nil && positions.count == snapshot.count),
              snapshot.count <= WorkbookReading.maxCells,
              let selected = model.IncludeRows?.indices(in: snapshot.count, allowingAllRows: full), !selected.isEmpty,
              selected.allSatisfy({ positions.indices.contains($0) && positions[$0] == Double($0 + 1) }),
              let displayedRows = model.Rows?.indices(in: positions.count, allowingAllRows: true),
              Set(selected).isSubset(of: Set(displayedRows)) else { return nil }
        let values = selected.map { snapshot[$0] }
        let sourceRows: [Int]? = column.values.count >= column.dataRowCount
            && selected.allSatisfy { $0 < column.dataRowCount && column.values[$0].number == snapshot[$0] }
            ? selected.map { $0 + 1 } : nil
        var segment = 0
        var segments = [0]
        for (previous, current) in zip(selected, selected.dropFirst()) {
            if current != previous + 1 { segment += 1 }
            segments.append(segment)
        }
        var result = MinitabProjectGraph.TimeSeries(subtitle: subtitle, footnote: footnote,
            timeAxis: horizontal.enteredText ?? horizontal.text,
            valueAxis: Figure.AxisLabelStates?.dropFirst().first?.enteredText ?? column.name,
            stamps: selected.map { String($0 + 1) }, values: values,
            connected: layer.shows(50), symbols: layer.shows(33), sourceRows: sourceRows)
        let selectedPositions = selected.map { positions[$0] }
        result.positions = selectedPositions
        result.segments = segments
        result.axes = indexAxes(positions: selectedPositions)
        return result.isValid ? result : nil
    }

    private func indexAxes(positions: [Double]) -> MinitabProjectGraph.TimeSeries.Axes? {
        guard let frame = Figure.Panels.first?.Frame,
              let x = frame.XScale?.CalcScale, let y = frame.YScale?.CalcScale,
              let xMin = x.AdjScaleMin, let xMax = x.AdjScaleMax,
              let yMin = y.AdjScaleMin, let yMax = y.AdjScaleMax,
              let ticks = frame.XGridLine?.MajorTickPositions,
              (1...2048).contains(ticks.count),
              ticks.allSatisfy({ $0.isFinite && abs($0) <= Double(WorkbookReading.maxCells) && $0.rounded() == $0 }) else { return nil }
        var axes = MinitabProjectGraph.TimeSeries.Axes(xMin: xMin, xMax: xMax, yMin: yMin, yMax: yMax,
            positions: positions, ticks: ticks, labels: ticks.map { String(Int($0)) })
        axes.xGrid = frame.XGridLine?.Show
        axes.yGrid = frame.YGridLine?.Show
        if let yTicks = frame.YGridLine?.MajorTickPositions,
           (1...2048).contains(yTicks.count), yTicks.allSatisfy(\.isFinite), zip(yTicks, yTicks.dropFirst()).allSatisfy(<) {
            axes.yTicks = yTicks
        }
        return axes.valid(count: positions.count) ? axes : nil
    }

    private func selectedSourceTimeSeries(sourceWorksheet: Worksheet?, subtitle: String?, footnote: String?)
        -> MinitabProjectGraph.TimeSeries? {
        guard Figure.GraphModels.count == 1, Figure.Panels.count == 1,
              Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == 8,
              let model = Figure.GraphModels.first, model.ClassId == 381,
              Figure.FigureState?.NoBrush?.Value == 0,
              let sheet = sourceWorksheet, let link = model.YCol?.variable?.WorksheetVar,
              let column = MinitabPlotColumnLink.column(path: link, in: sheet),
              let horizontal = Figure.AxisLabelStates?.first,
              horizontal.isIndex,
              Figure.FigureState?.StampVars?.axes?.isEmpty != false,
              case .embedded(let y) = model.CompressedYCol?.WorksheetVarBody,
              case .embedded(let x) = model.CompressedXCol?.WorksheetVarBody,
              let values = y.VarData.VarDataBody.NumericData, let positions = x.VarData.VarDataBody.NumericData,
              values.count <= WorkbookReading.maxCells, positions.count == values.count,
              positions.allSatisfy({ $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber }),
              let rows = model.Rows?.indices(in: values.count, allowingAllRows: true), rows.count == values.count else { return nil }
        guard column.kind != .text else { return nil }
        let selected = model.IncludeRows?.indices(in: column.dataRowCount)
        let sourceRows: [Int]?
        if let selected, selected.count == values.count, column.values.count >= column.dataRowCount,
           zip(selected, values).allSatisfy({ column.values[$0.0].number == $0.1 }) {
            sourceRows = selected.map { $0 + 1 }
        } else { sourceRows = nil }
        let axis = horizontal.enteredText ?? horizontal.text
        let valueAxis = Figure.AxisLabelStates?.dropFirst().first?.enteredText ?? column.name
        var result = MinitabProjectGraph.TimeSeries(subtitle: subtitle, footnote: footnote, timeAxis: axis,
            valueAxis: valueAxis, stamps: positions.map { Cell.number($0).text }, values: values,
            connected: layer.shows(50), symbols: layer.shows(33), sourceRows: sourceRows)
        if let axes = indexAxes(positions: positions) {
            result.positions = positions
            result.axes = axes
        }
        return result.isValid ? result : nil
    }

    func boxplot(path: String, intervals: [Int: MinitabProjectGraph.ConfidenceInterval] = [:],
                 source: Worksheet? = nil) -> MinitabProjectGraph.Boxplot? {
        let figure = Figure
        guard figure.ClassId == 203, (1...32).contains(figure.Panels.count), (1...64).contains(figure.GraphModels.count),
              figure.GraphModels.allSatisfy({ $0.ClassId == 204 }),
              figure.ScaleStates?.map(\.CalcScaleType) == [7, 2],
              figure.DataRepList.count == 1, let model = figure.DataRepList.first, model.GraphType == 17,
              model.DataReps.first(where: { $0.Key == 7 })?.Value.DataRepState?.Hinge?.Value == 0,
              let categories = categoryPanels(classID: 201) else { return nil }
        let symbols = model.shows(37)
        let connect = model.shows(16)
        let annotations = categories.count == 1 && figure.GraphModels.count == 1 ? intervals : [:]
        var remaining = WorkbookReading.maxCells
        let panels = categories.compactMap { panel -> MinitabProjectGraph.Boxplot.Panel? in
            let groups = panel.leaves.enumerated().compactMap { index, leaf in
                var decoded = group(label: leaf.label, node: leaf.node, path: path, source: source,
                                    showsMean: symbols || connect, remaining: &remaining)
                if decoded?.summary != nil {
                    decoded?.confidenceInterval = annotations[index]
                }
                return decoded
            }
            return groups.count == panel.leaves.count ? .init(label: panel.label, groups: groups) : nil
        }
        guard panels.count == categories.count else { return nil }
        let layout = figure.FigureState?.RegionMgr?.PanelAttr?.layout
        let plot = MinitabProjectGraph.Boxplot(
            categoryAxis: figure.AxisLabelStates?.first?.text ?? "",
            valueAxis: figure.AxisLabelStates?.dropFirst().first?.text ?? "", panels: panels,
            showsMeanSymbols: symbols ? true : nil, connectsMeans: connect ? true : nil,
            valueRange: sharedYRange,
            valueDateDisplay: categories.first.flatMap {
                columnBody(panel: $0.index, model: 0, path: path, allowingUnmodified: true)?.dateDisplay
            }, panelLayout: layout?.isValid(for: panels.count) == true ? layout : nil
        )
        return plot.isValid ? plot : nil
    }

    func individualValuePlot(path: String, reference: Double? = nil, source: Worksheet? = nil,
                             savedRows: MinitabProjectGraph.IndividualValuePlot.SourceRows? = nil) -> MinitabProjectGraph.IndividualValuePlot? {
        let figure = Figure
        guard figure.ClassId == 248, (1...32).contains(figure.Panels.count), (1...64).contains(figure.GraphModels.count),
              figure.GraphModels.allSatisfy({ $0.ClassId == 249 }), figure.ScaleStates?.map(\.CalcScaleType) == [7, 2],
              figure.DataRepList.count == 1, let model = figure.DataRepList.first, model.GraphType == 18,
              let categories = categoryPanels(classID: 246) else { return nil }
        let individuals = model.shows(36)
        let symbols = model.shows(37)
        let connect = model.shows(16)
        let intervalState = model.DataReps.first { $0.Key == 30 && $0.Value.Show != false && $0.Value.Active != false }?
            .Value.DataRepState
        let external = intervalState?.ExternalFlag?.Value == 1
        let errors = intervalState?.ErrbarFlag?.Value == 1 || (external && intervalState?.ErrbarMultiplier?.VarEntered == 2)
        let multiplier = errors ? intervalState?.ErrbarMultiplier?.Value ?? 1 : nil
        let hasConfidence = intervalState?.CIFlag?.Value == 1 || external
        let level = errors ? 0.95 : (hasConfidence ? intervalState?.CICoeff?.Value : nil)
        guard individuals || level != nil else { return nil }
        var remaining = WorkbookReading.maxCells
        var directLinks: [Node.PanelModel: Bool] = [:]
        var linkedRows: [Node.PanelModel: Set<Int>] = [:]
        var panels: [MinitabProjectGraph.IndividualValuePlot.Panel] = []
        for (panelIndex, panel) in categories.enumerated() {
            var groups: [MinitabProjectGraph.IndividualValuePlot.Group] = []
            for (groupIndex, leaf) in panel.leaves.enumerated() {
                let (label, node) = leaf
                let interval = level.flatMap { node.confidenceInterval(level: $0, side: intervalState?.Side?.Value ?? 0) }
                if !individuals {
                    guard let estimate = node.mean else { continue }
                    let series = intervalSeries(panel: panel.index, node: node)
                    groups.append(.init(label: label, values: [estimate], mean: estimate, confidenceInterval: interval, series: series))
                    continue
                }
                guard let selection = node.IndividualRows, (0...remaining).contains(selection.RowCt),
                      selection.RowCt == node.NonMissingSampleSizeAtNode else { return nil }
                if selection.RowCt == 0 {
                    groups.append(.init(label: label, values: []))
                    continue
                }
                guard let assignments = node.PanelModels, assignments.count == 1, let assignment = assignments.first else { return nil }
                let rows: [Int], observations: [Double]
                if let column = values(panel: assignment.PanelIndex, model: assignment.ModelIndex, path: path,
                                       allowingUnmodified: true) {
                    guard let indices = selection.indices(in: column.count, allowingAllRows: true) else { return nil }
                    rows = indices
                    observations = rows.map { column[$0] }
                    if let source, directLinks[assignment] == nil {
                        directLinks[assignment] = matchesSourceColumn(assignment, values: column, source: source)
                    }
                } else {
                    guard let source, let column = linkedIndividualColumn(assignment, source: source),
                          let indices = selection.worksheetIndices(in: column.dataRowCount),
                          indices.allSatisfy({ linkedRows[assignment, default: []].insert($0).inserted }) else { return nil }
                    rows = indices
                    observations = rows.compactMap { column.values[$0].number }
                    guard observations.count == rows.count, let expected = node.mean,
                          let actual = try? Statistics.center(observations),
                          abs(actual - expected) <= 1e-12 * max(1, abs(expected)) else { return nil }
                    directLinks[assignment] = true
                }
                guard observations.allSatisfy({ $0 != WorkbookReading.minitabMissingNumber }) else { return nil }
                remaining -= observations.count
                var sourceRows: [Int]?
                if let source, let savedRows, savedRows.count == categories.count,
                   savedRows[panelIndex].count == panel.leaves.count,
                   let saved = savedRows[panelIndex][groupIndex], saved.count == observations.count,
                   saved.allSatisfy({ $0 <= source.rowCount }) {
                    sourceRows = saved
                } else if directLinks[assignment] == true, Figure.FigureState?.NoBrush?.Value != 1 {
                    sourceRows = rows.map { $0 + 1 }
                }
                groups.append(.init(label: label, values: observations, mean: symbols || connect ? node.mean : nil,
                                    confidenceInterval: interval, sourceRows: sourceRows))
            }
            if !groups.isEmpty { panels.append(.init(label: panel.label, groups: groups)) }
        }
        let date = categories.first.flatMap { columnBody(panel: $0.index, model: 0, path: path, allowingUnmodified: true)?.dateDisplay }
        let layout = figure.FigureState?.RegionMgr?.PanelAttr?.layout
        let plot = MinitabProjectGraph.IndividualValuePlot(
            categoryAxis: figure.AxisLabelStates?.first?.text ?? "",
            valueAxis: figure.AxisLabelStates?.dropFirst().first?.text ?? "", panels: panels,
            showsMeanSymbols: symbols ? true : nil, connectsMeans: connect ? true : nil,
            jitter: figure.FigureState?.JitterAttr?.jitter, showsIndividualSymbols: individuals ? nil : false, reference: reference,
            errorBarMultiplier: multiplier, valueDateDisplay: date, valueRange: sharedYRange,
            panelLayout: layout?.isValid(for: panels.count) == true ? layout : nil
        )
        return plot.isValid ? plot : nil
    }

    private var sharedYRange: ClosedRange<Double>? {
        guard Figure.YScaleShared == true, let scale = Figure.Panels.first?.Frame?.YScale,
              let minimum = scale.DataMin, let maximum = scale.DataMax,
              minimum <= maximum, (maximum - minimum).isFinite else { return nil }
        return minimum...maximum
    }

    private func intervalSeries(panel: Int, node: Node) -> String? {
        guard let index = Figure.Panels[panel].GraphModels?.first, Figure.GraphModels.indices.contains(index),
              let columns = Figure.GraphModels[index].XCol?.sheet?.Columns, columns.indices.contains(2),
              case .embedded(let body) = columns[2].WorksheetVarBody,
              body.name == MinitabCategoryPlotWriting.seriesColumn,
              let labels = body.VarData.VarDataBody.TextData,
              let row = node.IndividualRows?.indices(in: labels.count, allowingAllRows: true)?.first,
              !labels[row].isEmpty else { return nil }
        return labels[row]
    }

    private func categoryPanels(classID: Int) -> [(index: Int, label: String, leaves: [(label: String, node: Node)])]? {
        let figure = Figure
        let trees = figure.PanelCategoryTrees?.map(\.Value) ?? [figure.OverallCategoryTree].compactMap { $0 }
        guard trees.count == figure.Panels.count else { return nil }
        var panels: [(index: Int, label: String, leaves: [(label: String, node: Node)])] = []
        for tree in trees {
            var leaves: [(label: String, node: Node)] = []
            if tree.Leaf {
                guard tree.appendLeaves(classID: classID, path: [], depth: 0, to: &leaves) else { return nil }
            } else {
                guard tree.ClassId == classID, tree.SubCategories?.allSatisfy({
                    $0.Value.appendLeaves(classID: classID, path: [], depth: 1, to: &leaves)
                }) == true else { return nil }
            }
            let panelIndices = Set(leaves.flatMap { ($0.node.PanelModels ?? []).map(\.PanelIndex) })
            guard let index = panelIndices.first ?? (trees.count == 1 ? 0 : nil),
                  panelIndices.count <= 1, figure.Panels.indices.contains(index),
                  !panels.contains(where: { $0.index == index }) else { return nil }
            panels.append((index, figure.Panels[index].PanelLabel?.PanelLabel ?? "", leaves))
        }
        return panels.sorted { $0.index < $1.index }
    }

    private func group(label: String, node: Node, path: String, source: Worksheet?,
                       showsMean: Bool, remaining: inout Int) -> MinitabProjectGraph.Boxplot.Group? {
        guard let count = node.NonMissingSampleSizeAtNode, count >= 0 else { return nil }
        if count == 0 { return .init(label: label, count: 0, summary: nil) }
        func iqrCoordinate(_ values: [Double]?) -> Double? {
            guard let values, values.count == 3,
                  abs(values[1]) != WorkbookReading.minitabMissingNumber else { return nil }
            return values[1]
        }
        guard let low = iqrCoordinate(node.WhiskerYMin), let high = iqrCoordinate(node.WhiskerYMax),
              let q1 = iqrCoordinate(node.BoxYMin), let q3 = iqrCoordinate(node.BoxYMax),
              let median = node.Median, abs(median) != WorkbookReading.minitabMissingNumber,
              let selection = node.OutlierRows, selection.ClassId == 433, (0...count).contains(selection.RowCt) else { return nil }
        var outliers: [Double] = []
        var linkedObservations: [Double]?
        if selection.RowCt > 0 {
            guard let assignment = node.PanelModels?.first, node.PanelModels?.count == 1 else { return nil }
            if let y = values(panel: assignment.PanelIndex, model: assignment.ModelIndex, path: path) {
                guard y.count <= WorkbookReading.maxCells, let rows = selection.indices(in: y.count) else { return nil }
                outliers = rows.map { y[$0] }
            } else {
                // Native MPX can point directly at the sheet. Verify both row masks and the saved
                // statistics before showing any values from a potentially changed worksheet.
                guard let source, let column = linkedIndividualColumn(assignment, source: source),
                      let members = node.IndividualRows, members.RowCt <= remaining,
                      let rows = members.indices(in: column.dataRowCount, allowingAllRows: true),
                      let flagged = selection.indices(in: column.dataRowCount) else { return nil }
                remaining -= rows.count
                let observed = rows.compactMap { column.values[$0].number }
                guard observed.count == count, let mean = node.mean, let actual = try? Statistics.center(observed),
                      abs(mean - actual) <= 1e-12 * max(1, abs(mean)),
                      let fitted = BoxPlotSummary.fit(observed, whiskersAtObservations: true),
                      fitted.low == low, fitted.high == high, fitted.median == median,
                      fitted.lowerQuartile == q1, fitted.upperQuartile == q3,
                      rows.filter({ column.values[$0].number.map { $0 < low || $0 > high } ?? false }) == flagged
                else { return nil }
                outliers = flagged.compactMap { column.values[$0].number }
                linkedObservations = observed
            }
            guard outliers.allSatisfy({ abs($0) != WorkbookReading.minitabMissingNumber }) else { return nil }
        }
        let box = BoxPlotSummary(low: low, lowerQuartile: q1, median: median, upperQuartile: q3, high: high, outliers: outliers)
        guard box.isValid else { return nil }
        var group = MinitabProjectGraph.Boxplot.Group(label: label, count: count, summary: box, mean: showsMean ? node.mean : nil)
        if let linkedObservations {
            group.observations = linkedObservations
            return group
        }
        if let selection = node.IndividualRows, selection.RowCt == count, count <= remaining,
           let assignments = node.PanelModels, assignments.count == 1, let assignment = assignments.first,
           let column = values(panel: assignment.PanelIndex, model: assignment.ModelIndex, path: path, allowingUnmodified: true),
           column.count <= WorkbookReading.maxCells,
           let rows = selection.indices(in: column.count, allowingAllRows: true) {
            let observations = rows.map { column[$0] }
            if observations.allSatisfy({ $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber }),
               let fitted = BoxPlotSummary.fit(observations, whiskersAtObservations: true),
               fitted.low == box.low, fitted.lowerQuartile == box.lowerQuartile, fitted.median == box.median,
               fitted.upperQuartile == box.upperQuartile, fitted.high == box.high,
               fitted.outliers.sorted() == box.outliers.sorted(),
               !showsMean || node.mean == (try? Statistics.center(observations)) {
                group.observations = observations
                remaining -= observations.count
            }
        }
        return group
    }

    private func values(panel: Int, model index: Int, path: String, allowingUnmodified: Bool = false) -> [Double]? {
        columnBody(panel: panel, model: index, path: path, allowingUnmodified: allowingUnmodified)?.VarData.VarDataBody.NumericData
    }

    private func graphModel(panel: Int, index: Int) -> GraphModel? {
        guard Figure.Panels.indices.contains(panel), let links = Figure.Panels[panel].GraphModels,
              links.indices.contains(index), Figure.GraphModels.indices.contains(links[index]) else { return nil }
        return Figure.GraphModels[links[index]]
    }

    private func linkedIndividualColumn(_ assignment: Node.PanelModel, source: Worksheet) -> Column? {
        guard let model = graphModel(panel: assignment.PanelIndex, index: assignment.ModelIndex),
              let variable = model.NewModifiedYCol ?? model.YCol?.variable,
              let link = variable.WorksheetVar, case .reference(let body) = variable.WorksheetVarBody,
              body == link + "/WorksheetVarBody", let column = MinitabPlotColumnLink.column(path: link, in: source),
              column.kind == .numeric, column.values.count >= column.dataRowCount,
              model.Rows?.RowCt == column.dataRowCount, model.Rows?.UseAllRows == true else { return nil }
        return column
    }

    private func matchesSourceColumn(_ assignment: Node.PanelModel, values: [Double], source: Worksheet) -> Bool {
        let model = graphModel(panel: assignment.PanelIndex, index: assignment.ModelIndex)
        guard let link = model?.NewModifiedYCol?.WorksheetVar ?? model?.YCol?.variable?.WorksheetVar,
              let column = MinitabPlotColumnLink.column(path: link, in: source) else { return false }
        return column.kind != .text && column.dataRowCount == values.count && column.values.count >= values.count
            && zip(column.values, values).allSatisfy { ($0.number ?? WorkbookReading.minitabMissingNumber) == $1 }
    }

    private func columnBody(panel: Int, model index: Int, path: String,
                            allowingUnmodified: Bool) -> FigureStorage.Column.Body? {
        let models = Figure.GraphModels
        let root = "/" + path + "/Figure/GraphModels/"
        guard let model = graphModel(panel: panel, index: index), let body = model.NewModifiedYCol?.WorksheetVarBody
            ?? (allowingUnmodified ? model.YCol?.variable?.WorksheetVarBody : nil) else { return nil }
        switch body {
        case .embedded(let column): return column
        case .reference(let reference):
            guard reference.hasPrefix(root),
                  let match = reference.dropFirst(root.count)
                    .wholeMatch(of: #/([0-9]+)\/(XCol|YCol)\/Graphsheet\/Columns\/([0-9]+)\/WorksheetVarBody/#),
                  let modelIndex = Int(match.1), let columnIndex = Int(match.3), models.indices.contains(modelIndex)
            else { return nil }
            let axis = match.2 == "XCol" ? models[modelIndex].XCol : models[modelIndex].YCol
            guard let columns = axis?.sheet?.Columns, columns.indices.contains(columnIndex),
                  case .embedded(let column) = columns[columnIndex].WorksheetVarBody else { return nil }
            return column
        }
    }
}
