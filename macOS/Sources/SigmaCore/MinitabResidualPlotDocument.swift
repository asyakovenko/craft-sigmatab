import Foundation

extension MinitabProjectGraph {
    public struct ResidualScatter: Codable, Equatable, Sendable {
        public struct Point: Codable, Equatable, Sendable {
            public let x: Double
            public let y: Double
        }

        public let xAxis: String
        public let yAxis: String
        public let connected: Bool
        public let points: [Point]

        var isValid: Bool {
            guard !xAxis.isEmpty, !yAxis.isEmpty, (1...WorkbookReading.maxCells / 4).contains(points.count),
                  points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) != WorkbookReading.minitabMissingNumber
                      && abs($0.y) != WorkbookReading.minitabMissingNumber }),
                  let lowX = points.map(\.x).min(), let highX = points.map(\.x).max(), (highX - lowX).isFinite,
                  let lowY = points.map(\.y).min(), let highY = points.map(\.y).max(), (highY - lowY).isFinite else { return false }
            return !connected || zip(points, points.dropFirst()).allSatisfy { $0.x < $1.x }
        }
    }
}

enum MinitabResidualPlotDocument {
    private typealias Column = MinitabHistogramDocument.FigureData.Column

    private struct ModelColumn: Decodable {
        private struct Variable: Decodable {
            let values: [Double]?
            let name: String?
            let reference: String?
            let blob: String?

            private enum CodingKeys: CodingKey { case WorksheetVarBody }

            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                let body = try? fields.decode(Column.Body.self, forKey: .WorksheetVarBody)
                values = body?.VarData.VarDataBody.NumericData
                name = body?.name
                reference = try? fields.decode(String.self, forKey: .WorksheetVarBody)
                blob = (try? fields.decode(BlobColumn.self, forKey: .WorksheetVarBody))?.VarData.VarDataBody.NumericData
            }

            private struct BlobColumn: Decodable {
                struct DataField: Decodable {
                    struct Body: Decodable { let NumericData: String }
                    let VarDataBody: Body
                }
                let VarData: DataField
            }
        }

        private let WorksheetVar: Variable
        var values: [Double]? { WorksheetVar.values }
        var name: String? { WorksheetVar.name }
        var reference: String? { WorksheetVar.reference }
        var blob: String? { WorksheetVar.blob }

        func numbers(count: Int, source: Worksheet?, readBlob: (String, Int) -> [Double]?) -> [Double]? {
            if let values { return values.count == count ? values : nil }
            if let blob { return readBlob(blob, count) }
            guard let reference, let source, let identity = source.minitabIdentity, let uri = identity.uri,
                  reference.hasPrefix(uri),
                  let match = reference.dropFirst(uri.count).wholeMatch(of: #/\/Data\/Columns\/([0-9]+)\/WorksheetVarBody/#),
                  let index = Int(match.1), identity.columnOrder.indices.contains(index),
                  let column = source.columns.first(where: { $0.id == identity.columnOrder[index] }),
                  column.kind == .numeric, column.dataRowCount == count else { return nil }
            return column.sampleNumbers.map { $0 ?? WorkbookReading.minitabMissingNumber }
        }
    }

    struct ProbabilitySource: Decodable {
        private struct Model: Decodable { let XCol: ModelColumn }
        private let GraphModels: [Model]
        var residuals: [Double]? { GraphModels.first?.XCol.values }
    }

    struct Scatter: Decodable {
        private struct Model: Decodable {
            struct RowsState: Decodable { let UseAllRows: Bool; let RowCt: Int }
            let ClassId: Int
            let XCol: ModelColumn
            let YCol: ModelColumn
            let Rows: RowsState
            let FilterRows: RowsState?
            let ShowData: Bool
            let YIsSecondary: Bool
            let XIsSecondary: Bool
        }

        private struct Layer: Decodable {
            struct Representation: Decodable {
                struct State: Decodable {
                    struct Attributes: Decodable {
                        struct Symbol: Decodable {
                            struct ColorVariable: Decodable {
                                struct Variable: Decodable { let DefaultBody: Bool? }
                                let VarEntered: Int?
                                let WorksheetVar: Variable?
                            }
                            struct Constant: Decodable {
                                struct Variable: Decodable {
                                    struct Identity: Decodable { let Attached: Bool? }
                                    let DefaultBody: Bool?
                                    let VarId: Identity?
                                    let WorksheetVarBody: Column.Body?
                                }
                                let VarEntered: Int?
                                let WorksheetVar: Variable?
                                var value: Double? {
                                    guard VarEntered == 0, WorksheetVar?.DefaultBody == false,
                                          WorksheetVar?.VarId?.Attached == false,
                                          let values = WorksheetVar?.WorksheetVarBody?.VarData.VarDataBody.NumericData,
                                          values.count == 1, let value = values.first, value.isFinite else { return nil }
                                    return value
                                }
                            }
                            let MarkerColor: ColorVariable?
                            let MarkerRGBA_VarEnteredType: Int?
                            let MarkerRGBA: [String]?
                            let CharTypeSymbols: Bool?
                            let MarkerType: Int?
                            let MarkerSizeType: Int?
                            let Marker: Constant?
                            let MarkerSize: Constant?

                            private enum CodingKeys: CodingKey {
                                case MarkerColor, MarkerRGBA_VarEnteredType, MarkerRGBA, CharTypeSymbols
                                case MarkerType, MarkerSizeType, Marker, MarkerSize
                            }
                            init(from decoder: any Decoder) throws {
                                let fields = try decoder.container(keyedBy: CodingKeys.self)
                                MarkerColor = try? fields.decode(ColorVariable.self, forKey: .MarkerColor)
                                MarkerRGBA_VarEnteredType = try? fields.decode(Int.self, forKey: .MarkerRGBA_VarEnteredType)
                                MarkerRGBA = try? fields.decode([String].self, forKey: .MarkerRGBA)
                                CharTypeSymbols = try? fields.decode(Bool.self, forKey: .CharTypeSymbols)
                                MarkerType = try? fields.decode(Int.self, forKey: .MarkerType)
                                MarkerSizeType = try? fields.decode(Int.self, forKey: .MarkerSizeType)
                                Marker = try? fields.decode(Constant.self, forKey: .Marker)
                                MarkerSize = try? fields.decode(Constant.self, forKey: .MarkerSize)
                            }
                        }
                        let SymbolAttrib: Symbol?
                    }
                    let Show: Bool
                    let DataRepState: Attributes?
                    private enum CodingKeys: CodingKey { case Show, DataRepState }
                    init(from decoder: any Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        Show = try fields.decode(Bool.self, forKey: .Show)
                        DataRepState = try? fields.decode(Attributes.self, forKey: .DataRepState)
                    }
                }
                let Key: Int
                let Value: State
            }
            let GraphType: Int
            let DataReps: [Representation]
        }

        private struct Panel: Decodable {
            struct Label: Decodable { let PanelLabel: String? }
            struct FrameState: Decodable {
                struct Grid: Decodable {
                    struct State: Decodable {
                        struct Variable: Decodable {
                            let isLocal: Bool
                            private enum CodingKeys: CodingKey { case VarEntered, Numeric, WorksheetVar }
                            init(from decoder: any Decoder) throws {
                                let fields = try decoder.container(keyedBy: CodingKeys.self)
                                isLocal = (try? fields.decode(Int.self, forKey: .VarEntered)) == 0
                                    && (try? fields.decode(Bool.self, forKey: .Numeric)) == true
                                    && (try? fields.decodeNil(forKey: .WorksheetVar)) == true
                            }
                        }
                        let Color: Variable?
                        let RGBA_VarEnteredType: Int?
                        let RGBA: String?
                    }
                    let Show: Bool?
                    let Active: Bool?
                    let GridState: State?
                    private enum CodingKeys: CodingKey { case Show, Active, GridState }
                    init(from decoder: any Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        Show = try? fields.decode(Bool.self, forKey: .Show)
                        Active = try? fields.decode(Bool.self, forKey: .Active)
                        GridState = try? fields.decode(State.self, forKey: .GridState)
                    }
                    var visible: Bool? { Active == true ? Show : nil }
                    var color: String? {
                        guard visible == true, GridState?.Color?.isLocal == true,
                              GridState?.RGBA_VarEnteredType == 0, let rgba = GridState?.RGBA,
                              MinitabProjectGraph.Histogram.validColor(rgba), rgba.suffix(2).lowercased() == "ff" else { return nil }
                        return rgba
                    }
                }
                struct Axis: Decodable {
                    let low: MarginalPlot.AxisDisplay?
                    let high: MarginalPlot.AxisDisplay?
                    private enum CodingKeys: CodingKey {
                        case Show, Active, LowAxisLineVisible, LowMajorTicksVisible, LowTickLabelsVisible, LowMinorTicksVisible
                        case HighAxisLineVisible, HighMajorTicksVisible, HighTickLabelsVisible, HighMinorTicksVisible
                    }
                    init(from decoder: any Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        func display(_ line: CodingKeys, _ ticks: CodingKeys, _ labels: CodingKeys, _ minor: CodingKeys) -> MarginalPlot.AxisDisplay? {
                            guard (try? fields.decode(Bool.self, forKey: .Active)) == true,
                                  let show = try? fields.decode(Bool.self, forKey: .Show) else { return nil }
                            if !show { return .init(line: false, majorTicks: false, majorLabels: false, minorTicks: false) }
                            guard let line = try? fields.decode(Bool.self, forKey: line),
                                  let ticks = try? fields.decode(Bool.self, forKey: ticks),
                                  let labels = try? fields.decode(Bool.self, forKey: labels),
                                  let minor = try? fields.decode(Bool.self, forKey: minor) else { return nil }
                            return .init(line: line, majorTicks: ticks, majorLabels: labels, minorTicks: minor)
                        }
                        low = display(.LowAxisLineVisible, .LowMajorTicksVisible, .LowTickLabelsVisible, .LowMinorTicksVisible)
                        high = display(.HighAxisLineVisible, .HighMajorTicksVisible, .HighTickLabelsVisible, .HighMinorTicksVisible)
                    }
                }
                struct Reference: Decodable {
                    struct BorderLabelRecord: Decodable {
                        struct State: Decodable {
                            struct TextVariable: Decodable {
                                struct Worksheet: Decodable {
                                    struct ID: Decodable { let Attached: Bool? }
                                    struct Body: Decodable {
                                        struct DataRecord: Decodable {
                                            struct DataBody: Decodable {
                                                let CellCt: Int?
                                                let ColCt: Int?
                                                let HasNumericData: Bool?
                                                let HasTextData: Bool?
                                                let TextData: [String]?
                                            }
                                            let VarDataBody: DataBody?
                                        }
                                        let VarData: DataRecord?
                                    }
                                    let DefaultBody: Bool?
                                    let VarId: ID?
                                    let WorksheetVarBody: Body?
                                }
                                let VarEntered: Int?
                                let WorksheetVar: Worksheet?
                                let graphsheetIsNull: Bool
                                private enum CodingKeys: CodingKey { case VarEntered, WorksheetVar, Graphsheet }
                                init(from decoder: any Decoder) throws {
                                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                                    VarEntered = try? fields.decode(Int.self, forKey: .VarEntered)
                                    WorksheetVar = try? fields.decode(Worksheet.self, forKey: .WorksheetVar)
                                    graphsheetIsNull = (try? fields.decodeNil(forKey: .Graphsheet)) == true
                                }
                            }
                            struct TextAttributes: Decodable {
                                struct Number: Decodable { let Value: Double? }
                                let TextRGBA: String?
                                let TextRGBA_VarEnteredType: Int?
                                let Bold: Number?
                                let Italic: Number?
                                let Underline: Number?
                                let Angle: Number?
                                let TextPointSize: Number?
                            }
                            let ShowLabel: Bool?
                            let BorderLabelType: Int?
                            let LabelText: TextVariable?
                            let FrameTextAttrib: TextAttributes?
                        }
                        let Show: Bool?
                        let Active: Bool?
                        let MovedByUser: Bool?
                        let IsDefaultPlacementOverridden: Bool?
                        let OutsideDataRegion: Bool?
                        let UseEdgePosition: Bool?
                        let XPlacement: Int?
                        let YPlacement: Int?
                        let XOffset: Double?
                        let YOffset: Double?
                        let BorderLabelState: State?
                        var mayBeVisible: Bool {
                            Show != false && Active != false && BorderLabelState?.ShowLabel != false
                        }
                        func label(axis: Double) -> MinitabProjectGraph.XY.ReferenceLabel? {
                            guard Show == true, Active == true, MovedByUser == false,
                                  IsDefaultPlacementOverridden == false, OutsideDataRegion == true, UseEdgePosition == true,
                                  XOffset == 0, YOffset == 0,
                                  XPlacement == (axis == 1 ? 0 : 1), YPlacement == (axis == 1 ? 1 : 0),
                                  let state = BorderLabelState, state.ShowLabel == true, state.BorderLabelType == 0,
                                  let variable = state.LabelText, variable.graphsheetIsNull, [1, 3].contains(variable.VarEntered ?? -1),
                                  let worksheet = variable.WorksheetVar, worksheet.DefaultBody == false,
                                  worksheet.VarId?.Attached == false,
                                  let body = worksheet.WorksheetVarBody?.VarData?.VarDataBody,
                                  body.CellCt == 1, body.ColCt == 1, body.HasNumericData == false, body.HasTextData == true,
                                  let texts = body.TextData, texts.count == 1, let text = texts.first, !text.isEmpty,
                                  let attributes = state.FrameTextAttrib, attributes.TextRGBA_VarEnteredType == 1,
                                  attributes.Bold?.Value == 0, attributes.Italic?.Value == 0, attributes.Underline?.Value == 0,
                                  attributes.Angle?.Value == 0, attributes.TextPointSize?.Value == 9,
                                  let color = attributes.TextRGBA, MinitabProjectGraph.Histogram.validColor(color),
                                  color.suffix(2).lowercased() == "ff" else { return nil }
                            return .init(text: text, color: color)
                        }
                    }
                    struct State: Decodable {
                        struct Position: Decodable {
                            let Value: Double
                            let Numeric: Bool?
                            let VarEntered: Int?
                            let isUnattached: Bool
                            private enum CodingKeys: CodingKey { case Value, Numeric, VarEntered, WorksheetVar, Graphsheet }
                            init(from decoder: any Decoder) throws {
                                let fields = try decoder.container(keyedBy: CodingKeys.self)
                                Value = try fields.decode(Double.self, forKey: .Value)
                                Numeric = try? fields.decode(Bool.self, forKey: .Numeric)
                                VarEntered = try? fields.decode(Int.self, forKey: .VarEntered)
                                isUnattached = (try? fields.decodeNil(forKey: .WorksheetVar)) == true
                                    && (try? fields.decodeNil(forKey: .Graphsheet)) == true
                            }
                        }
                        let ClassId: Int?
                        let Axis: Position?
                        let Color: Position?
                        let lineType: Position?
                        let Size: Position?
                        let ReferencePos: Position?
                        let RGBA_VarEnteredType: Int?
                        let RGBA: String?
                        private enum CodingKeys: String, CodingKey {
                            case ClassId, Axis, Color, Size, ReferencePos, RGBA_VarEnteredType, RGBA
                            case lineType = "Type"
                        }
                    }
                    let Show: Bool
                    let Active: Bool?
                    let LineVisible: Bool?
                    let ReferenceState: State?
                    let BorderLabel: BorderLabelRecord?
                    func position(axis: Double) -> (Double, String, MinitabProjectGraph.XY.ReferenceLabel?)? {
                        guard Show, Active == true, LineVisible == true,
                              let state = ReferenceState, state.ClassId == 168,
                              let referenceAxis = state.Axis, referenceAxis.Numeric == true, referenceAxis.VarEntered == 3,
                              referenceAxis.isUnattached, referenceAxis.Value == axis,
                              let value = state.ReferencePos, value.Numeric == true, [0, 2].contains(value.VarEntered ?? -1),
                              value.isUnattached, value.Value.isFinite, abs(value.Value) != WorkbookReading.minitabMissingNumber,
                              let color = state.Color, color.Numeric == true, [0, 2].contains(color.VarEntered ?? -1),
                              color.isUnattached, color.Value.isFinite,
                              let type = state.lineType, type.Numeric == true, [0, 2].contains(type.VarEntered ?? -1),
                              type.isUnattached, type.Value == 3,
                              let size = state.Size, size.Numeric == true, [0, 2].contains(size.VarEntered ?? -1),
                              size.isUnattached, size.Value == 1, [0, 2].contains(state.RGBA_VarEnteredType ?? -1),
                              let rgba = state.RGBA, MinitabProjectGraph.Histogram.validColor(rgba), rgba.suffix(2).lowercased() == "ff" else { return nil }
                        let label = BorderLabel?.mayBeVisible == true ? BorderLabel?.label(axis: axis) : nil
                        guard BorderLabel?.mayBeVisible != true || label != nil else { return nil }
                        return (value.Value, rgba, label)
                    }
                    var hidden: Bool { !Show || Active == false || (LineVisible == false && BorderLabel?.mayBeVisible != true) }
                }
                let XReference: [Reference]?
                let YReference: [Reference]?
                let invalidReferences: Bool
                let XGridLine: Grid?
                let YGridLine: Grid?
                let XScale: Axis?
                let YScale: Axis?
                private enum CodingKeys: CodingKey { case XReference, YReference, XGridLine, YGridLine, XScale, YScale }
                init(from decoder: any Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    XReference = try? fields.decode([Reference].self, forKey: .XReference)
                    YReference = try? fields.decode([Reference].self, forKey: .YReference)
                    invalidReferences = (fields.contains(.XReference) && (try? fields.decodeNil(forKey: .XReference)) != true && XReference == nil)
                        || (fields.contains(.YReference) && (try? fields.decodeNil(forKey: .YReference)) != true && YReference == nil)
                    XGridLine = try? fields.decode(Grid.self, forKey: .XGridLine)
                    YGridLine = try? fields.decode(Grid.self, forKey: .YGridLine)
                    XScale = try? fields.decode(Axis.self, forKey: .XScale)
                    YScale = try? fields.decode(Axis.self, forKey: .YScale)
                }
                func references(_ values: [Reference]?, axis: Double) -> (values: [Double], colors: [String], labels: [MinitabProjectGraph.XY.ReferenceLabel?], incomplete: Bool) {
                    let visible = (values ?? []).filter { !$0.hidden }
                    let lines = visible.compactMap { $0.position(axis: axis) }
                    return (lines.map(\.0), lines.map(\.1), lines.map(\.2), invalidReferences || visible.count != lines.count || lines.count > 2048)
                }
            }
            let Index: Int
            let PanelLabel: Label?
            let Frame: FrameState?
        }

        private struct Scale: Decodable {
            struct Attribute: Decodable {
                struct Value: Decodable {
                    struct Number: Decodable { let Value: Double }
                    let CalcScaleType: Int
                    let MinScaleValue: Number
                    let MaxScaleValue: Number
                }
                let Key: Int
                let Value: Value
            }
            struct Variable: Decodable {
                let VarEntered: Int?
                let Numeric: Bool?
                let Value: Double?
                let isUnattached: Bool
                private enum CodingKeys: CodingKey { case VarEntered, Numeric, Value, WorksheetVar, Graphsheet }
                init(from decoder: any Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    VarEntered = try? fields.decode(Int.self, forKey: .VarEntered)
                    Numeric = try? fields.decode(Bool.self, forKey: .Numeric)
                    Value = try? fields.decode(Double.self, forKey: .Value)
                    isUnattached = (try? fields.decodeNil(forKey: .WorksheetVar)) == true
                        && (try? fields.decodeNil(forKey: .Graphsheet)) == true
                }
            }
            let CalcScaleType: Int?
            let AttrByModel: [Attribute]?
            let Axis: Variable?
            let Color: Variable?
            let RGBA_VarEnteredType: Int?
            let RGBA: String?
            private enum CodingKeys: CodingKey { case CalcScaleType, AttrByModel, Axis, Color, RGBA_VarEnteredType, RGBA }
            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                CalcScaleType = try? fields.decode(Int.self, forKey: .CalcScaleType)
                AttrByModel = try? fields.decode([Attribute].self, forKey: .AttrByModel)
                Axis = try? fields.decode(Variable.self, forKey: .Axis)
                Color = try? fields.decode(Variable.self, forKey: .Color)
                RGBA_VarEnteredType = try? fields.decode(Int.self, forKey: .RGBA_VarEnteredType)
                RGBA = try? fields.decode(String.self, forKey: .RGBA)
            }
            func color(axis: Double) -> String? {
                guard CalcScaleType == 2, Axis?.VarEntered == 3, Axis?.Numeric == true, Axis?.isUnattached == true,
                      Axis?.Value == axis, Color?.VarEntered == 0, Color?.Numeric == true, Color?.isUnattached == true,
                      Color?.Value?.isFinite == true, RGBA_VarEnteredType == 0, let rgba = RGBA, MinitabProjectGraph.Histogram.validColor(rgba),
                      rgba.suffix(2).lowercased() == "ff" else { return nil }
                return rgba
            }

            var bounds: MinitabProjectGraph.XY.AxisBounds? {
                guard CalcScaleType == 2, let attributes = AttrByModel, attributes.count == 1,
                      let attribute = attributes.first, attribute.Key == 1, attribute.Value.CalcScaleType == 0 else { return nil }
                let bounds = MinitabProjectGraph.XY.AxisBounds(lower: attribute.Value.MinScaleValue.Value,
                                                               upper: attribute.Value.MaxScaleValue.Value)
                return bounds.isValid ? bounds : nil
            }
        }

        private struct Legend: Decodable {
            struct Section: Decodable { let ColumnVars: [Column] }
            let LegendSection: [Section]?
        }

        private let ClassId: Int?
        private let ScaleStates: [Scale]?
        private let GraphModels: [Model]
        private let AxisLabelStates: [MinitabHistogramDocument.FigureData.AxisLabelState]
        private let DataRepList: [Layer]
        private let Panels: [Panel]?
        private let Legends: [Legend]?

        private enum CodingKeys: CodingKey { case ClassId, ScaleStates, GraphModels, AxisLabelStates, DataRepList, Panels, Legends }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            ClassId = try? fields.decode(Int.self, forKey: .ClassId)
            ScaleStates = try? fields.decode([Scale].self, forKey: .ScaleStates)
            GraphModels = try fields.decode([Model].self, forKey: .GraphModels)
            AxisLabelStates = try fields.decode([MinitabHistogramDocument.FigureData.AxisLabelState].self, forKey: .AxisLabelStates)
            DataRepList = try fields.decode([Layer].self, forKey: .DataRepList)
            Panels = try? fields.decode([Panel].self, forKey: .Panels)
            Legends = try? fields.decode([Legend].self, forKey: .Legends)
        }

        var residuals: [Double]? { GraphModels.first?.YCol.values }

        func marginalXY(source: Worksheet?, readBlob: (String, Int) -> [Double]?) -> MinitabProjectGraph.XY? {
            guard ClassId == 279, GraphModels.count == 1, let model = GraphModels.first,
                  model.FilterRows?.UseAllRows == true, DataRepList.count == 1, let layer = DataRepList.first, layer.GraphType == 1,
                  Set(layer.DataReps.filter(\.Value.Show).map(\.Key)) == [32],
                  AxisLabelStates.count >= 2,
                  let data = points(model, source: source, readBlob: readBlob) else { return nil }
            let xAxis = AxisLabelStates[0].text, yAxis = AxisLabelStates[1].text
            var result = MinitabProjectGraph.XY(xAxis: xAxis, yAxis: yAxis,
                series: [.init(label: yAxis, points: data.compactMap { $0 })], connected: false)
            let symbols = layer.DataReps.filter { $0.Key == 32 && $0.Value.Show }
            if symbols.count == 1, let style = symbols[0].Value.DataRepState?.SymbolAttrib,
               style.MarkerColor?.VarEntered == 0, style.MarkerColor?.WorksheetVar?.DefaultBody == true,
               style.MarkerRGBA_VarEnteredType == 0, let colors = style.MarkerRGBA, colors.count == 1,
               let color = colors.first, MinitabProjectGraph.Histogram.validColor(color), color.suffix(2).lowercased() == "ff" {
                result.markerRGBA = color
            }
            if symbols.count == 1, let style = symbols[0].Value.DataRepState?.SymbolAttrib,
               style.CharTypeSymbols == false {
                if style.MarkerType == 3, let number = style.Marker?.value,
                   let type = Int(exactly: number), (1...30).contains(type) { result.markerType = type }
                if style.MarkerSizeType == 3, let size = style.MarkerSize?.value,
                   (0.01...100).contains(size) { result.markerSize = size }
            }
            if let panels = Panels, panels.count == 1, panels[0].Index == 0 {
                result.xGrid = panels[0].Frame?.XGridLine?.visible
                result.yGrid = panels[0].Frame?.YGridLine?.visible
                result.xGridRGBA = panels[0].Frame?.XGridLine?.color
                result.yGridRGBA = panels[0].Frame?.YGridLine?.color
                result.xLowDisplay = panels[0].Frame?.XScale?.low
                result.xHighDisplay = panels[0].Frame?.XScale?.high
                result.yLowDisplay = panels[0].Frame?.YScale?.low
                result.yHighDisplay = panels[0].Frame?.YScale?.high
            } else { result.marginalReferencesIncomplete = true }
            applyMarginalReferences(to: &result)
            if let scales = ScaleStates, scales.count >= 2 {
                result.xAxisRGBA = scales[0].color(axis: 1)
                result.yAxisRGBA = scales[1].color(axis: 2)
            }
            if let scales = ScaleStates, scales.count >= 2,
               let x = scales[0].bounds, let y = scales[1].bounds {
                result.xBounds = x
                result.yBounds = y
            }
            return result.isValid ? result : nil
        }

        private func applyMarginalReferences(to result: inout MinitabProjectGraph.XY) {
            result.xReferenceValues = nil; result.yReferenceValues = nil
            result.xReferenceColors = nil; result.yReferenceColors = nil
            result.xReferenceLabels = nil; result.yReferenceLabels = nil
            guard let panels = Panels, panels.count == 1, panels[0].Index == 0,
                  let frame = panels[0].Frame else { result.marginalReferencesIncomplete = true; return }
            let x = frame.references(frame.XReference, axis: 1)
            let y = frame.references(frame.YReference, axis: 2)
            result.marginalReferencesIncomplete = x.incomplete || y.incomplete ? true : nil
            if !x.values.isEmpty && x.values.count <= 2048 {
                result.xReferenceValues = x.values; result.xReferenceColors = x.colors
                if x.labels.contains(where: { $0 != nil }) { result.xReferenceLabels = x.labels }
            }
            if !y.values.isEmpty && y.values.count <= 2048 {
                result.yReferenceValues = y.values; result.yReferenceColors = y.colors
                if y.labels.contains(where: { $0 != nil }) { result.yReferenceLabels = y.labels }
            }
        }

        func restoringMarginalReferences(in original: MinitabProjectGraph.XY) -> MinitabProjectGraph.XY? {
            guard ClassId == 279, GraphModels.count == 1, DataRepList.count == 1,
                  DataRepList[0].GraphType == 1, Set(DataRepList[0].DataReps.filter(\.Value.Show).map(\.Key)) == [32],
                  AxisLabelStates.count >= 2, AxisLabelStates[0].text == original.xAxis,
                  AxisLabelStates[1].text == original.yAxis else { return nil }
            var restored = original
            applyMarginalReferences(to: &restored)
            return restored.isValid ? restored : nil
        }

        func predictiveXY(source: Worksheet?, readBlob: (String, Int) -> [Double]?) -> MinitabProjectGraph.XY? {
            guard (1...2).contains(GraphModels.count), DataRepList.count == 1,
                  let layer = DataRepList.first, layer.GraphType == 1, AxisLabelStates.count >= 2 else { return nil }
            let representations = Set(layer.DataReps.filter(\.Value.Show).map(\.Key))
            let connected = representations == [12, 32]
            guard connected || representations == [32, 80] else { return nil }
            let xAxis = AxisLabelStates[0].text, yAxis = AxisLabelStates[1].text
            let series: [MinitabProjectGraph.XY.Series]
            if connected {
                guard GraphModels.count == 1, let model = GraphModels.first,
                      let points = self.points(model, source: source, readBlob: readBlob) else { return nil }
                let columns = Legends?.flatMap { $0.LegendSection ?? [] }.flatMap(\.ColumnVars) ?? []
                if let column = columns.first {
                    guard columns.count == 1, let labels = column.values.TextData,
                          labels.count == points.count else { return nil }
                    let groups = Dictionary(grouping: zip(labels, points), by: { $0.0 })
                    guard (1...2).contains(groups.count) else { return nil }
                    var included = Set<String>()
                    series = labels.filter { included.insert($0).inserted }.map { label in
                        .init(label: label, points: groups[label, default: []].compactMap { $0.1 })
                    }
                } else {
                    series = [.init(label: yAxis, points: points.compactMap { $0 })]
                }
            } else {
                guard let Panels, Panels.map(\.Index) == Array(GraphModels.indices) else { return nil }
                series = zip(Panels, GraphModels).compactMap { panel, model in
                    guard let points = self.points(model, source: source, readBlob: readBlob) else { return nil }
                    let label = panel.PanelLabel?.PanelLabel ?? ""
                    return .init(label: label.isEmpty ? yAxis : label, points: points.compactMap { $0 })
                }
                guard series.count == GraphModels.count else { return nil }
            }
            let reference = connected ? Panels?.first?.Frame?.XReference?.first(where: \.Show)?.ReferenceState?.ReferencePos?.Value : nil
            let result = MinitabProjectGraph.XY(xAxis: xAxis, yAxis: yAxis, series: series, connected: connected,
                                               referenceX: reference, equalityLine: connected ? nil : true,
                                               separatePanels: series.count > 1 && !connected)
            let allPoints = series.lazy.flatMap(\.points)
            let x = allPoints.lazy.map(\.x), y = allPoints.lazy.map(\.y)
            guard result.isValid, let lowX = x.min(), let highX = x.max(), (highX - lowX).isFinite,
                  let lowY = y.min(), let highY = y.max(), (highY - lowY).isFinite else { return nil }
            return result
        }

        private func points(_ model: Model, source: Worksheet?, readBlob: (String, Int) -> [Double]?,
                            graphsheetColumn: (String) -> [Double]? = { _ in nil })
            -> [MinitabProjectGraph.ResidualScatter.Point?]? {
            let count = model.Rows.RowCt
            guard model.ClassId == 280, model.ShowData, !model.YIsSecondary, !model.XIsSecondary, model.Rows.UseAllRows,
                  (1...WorkbookReading.maxCells / 4).contains(count),
                  let x = model.XCol.numbers(count: count, source: source, readBlob: readBlob)
                    ?? model.XCol.reference.flatMap(graphsheetColumn), x.count == count,
                  let y = model.YCol.numbers(count: count, source: source, readBlob: readBlob),
                  x.allSatisfy(\.isFinite), y.allSatisfy(\.isFinite) else { return nil }
            let missing = WorkbookReading.minitabMissingNumber
            return zip(x, y).map { abs($0) == missing || abs($1) == missing ? nil : .init(x: $0, y: $1) }
        }

        func standaloneResidual(graphsheetColumn: (String) -> [Double]?) -> MinitabProjectGraph.ResidualScatter? {
            guard GraphModels.count == 1, let model = GraphModels.first,
                  model.FilterRows?.UseAllRows == true, model.YCol.name?.hasSuffix("Residual") == true,
                  DataRepList.count == 1, let layer = DataRepList.first, layer.GraphType == 1,
                  AxisLabelStates.count >= 2 else { return nil }
            let marks = layer.DataReps.filter(\.Value.Show).map(\.Key)
            let connected = marks == [12, 32] && model.XCol.name == "Order"
            guard connected || marks == [32],
                  let data = points(model, source: nil, readBlob: { _, _ in nil }, graphsheetColumn: graphsheetColumn)
            else { return nil }
            return residualPlot(data.compactMap { $0 }, connected: connected)
        }

        func plot(residuals: [Double], reference: String, connected: Bool) -> MinitabProjectGraph.ResidualScatter? {
            guard GraphModels.count == 1, let model = GraphModels.first, model.ClassId == 280, model.ShowData,
                  !model.YIsSecondary, !model.XIsSecondary, model.Rows.UseAllRows,
                  model.YCol.values == residuals || model.YCol.reference == reference,
                  let x = model.XCol.values, model.Rows.RowCt == x.count,
                  x.count == residuals.count, (1...WorkbookReading.maxCells / 4).contains(x.count),
                  DataRepList.count == 1, let layer = DataRepList.first, layer.GraphType == 1,
                  layer.DataReps.filter(\.Value.Show).map(\.Key) == (connected ? [12, 32] : [32]),
                  AxisLabelStates.count >= 2 else { return nil }
            return residualPlot(zip(x, residuals).map { .init(x: $0, y: $1) }, connected: connected)
        }

        private func residualPlot(_ points: [MinitabProjectGraph.ResidualScatter.Point], connected: Bool)
            -> MinitabProjectGraph.ResidualScatter? {
            let plot = MinitabProjectGraph.ResidualScatter(xAxis: AxisLabelStates[0].text, yAxis: AxisLabelStates[1].text,
                connected: connected, points: connected ? points.sorted { $0.x < $1.x } : points)
            return plot.isValid ? plot : nil
        }
    }
}
