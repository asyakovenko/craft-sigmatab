import Foundation

struct MinitabHistogramDocument: Decodable {
    struct FigureData: Decodable {
        struct Column: Decodable {
            struct Body: Decodable {
                struct Storage: Decodable {
                    struct Values: Decodable { let NumericData: [Double]?; let TextData: [String]? }
                    let VarDataBody: Values
                }
                let VarData: Storage
                let name: String?
                private let Format: DateFormat?

                struct NumericLabel: Decodable { let Key: Double; let Value: String }
                var numericLabels: [NumericLabel]? { Format?.Value.DataToStr }

                private struct DateFormat: Decodable {
                    struct Fields: Decodable {
                        let TimeFmt: [UInt32]?
                        let DataToStr: [NumericLabel]?

                        private enum CodingKeys: CodingKey { case TimeFmt, DataToStr }
                        init(from decoder: any Decoder) throws {
                            let fields = try decoder.container(keyedBy: CodingKeys.self)
                            TimeFmt = try fields.decodeIfPresent([UInt32].self, forKey: .TimeFmt)
                            DataToStr = try? fields.decode([NumericLabel].self, forKey: .DataToStr)
                        }
                    }
                    let Key: Int
                    let Value: Fields
                }

                var dateDisplay: SigmaCore.Column.DateDisplay? {
                    guard Format?.Key == 2 else { return nil }
                    return WorksheetDates.importedDisplay(Format?.Value.TimeFmt) ?? .dateTime
                }

                func dateLabel(_ serial: Double) -> String? {
                    guard let display = dateDisplay else { return nil }
                    if display == .date, let packed = Format?.Value.TimeFmt,
                       let label = WorksheetDates.calendarDate(serial, format: packed) { return label }
                    return WorksheetDates.format(serial, as: display)
                }

                private enum CodingKeys: CodingKey { case VarData, Format, Name }

                init(from decoder: any Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    VarData = try fields.decode(Storage.self, forKey: .VarData)
                    name = try? fields.decode(String.self, forKey: .Name)
                    Format = try? fields.decode(DateFormat.self, forKey: .Format)
                }
            }
            let WorksheetVarBody: Body
            var values: Body.Storage.Values { WorksheetVarBody.VarData.VarDataBody }
        }
        struct Model: Decodable {
            let ClassId: Int
            let PanelColGroupNumber: Int
            let NumBins: Int
            let CutPointCol: Column
            let BinCountCol: Column

            var bins: [HistogramBin]? {
                guard (1...2_048).contains(NumBins), let edges = CutPointCol.values.NumericData,
                      let counts = BinCountCol.values.NumericData, edges.count == NumBins + 1,
                      counts.count == NumBins else { return nil }
                let integers = counts.compactMap { Int(exactly: $0) }
                guard integers.count == counts.count else { return nil }
                return integers.indices.map { .init(lower: edges[$0], upper: edges[$0 + 1], count: integers[$0]) }
            }
        }
        struct Panel: Decodable {
            struct Label: Decodable { let PanelLabel: String? }
            let PanelLabel: Label?
        }
        struct Representation: Decodable {
            struct Element: Decodable {
                struct Plot: Decodable {
                    struct State: Decodable {
                        struct Fill: Decodable {
                            struct ColorVariable: Decodable {
                                struct Variable: Decodable { let DefaultBody: Bool? }
                                let VarEntered: Int?
                                let WorksheetVar: Variable?
                            }
                            let FillRGBA: [String]?
                            let FillRGBA_VarEnteredType: Int?
                            let Transparency: Double?
                            let FillColor: ColorVariable?
                        }
                        let FillAttrib: Fill?
                    }
                    struct FitPanel: Decodable {
                        struct XY: Decodable { let X: [[Double]]; let Y: [[Double]] }
                        let first: XY?
                        private enum CodingKeys: String, CodingKey { case first = "0" }

                        var points: [MinitabProjectGraph.Histogram.Panel.Point] {
                            guard let x = first?.X.first, let y = first?.Y.first,
                                  x.count == y.count, x.count <= 4_096 else { return [] }
                            return zip(x, y).map { .init(x: $0, y: $1) }
                        }
                    }
                    let ShowCurve: Bool?
                    let XYOut: [FitPanel]?
                    let DataRepState: State?

                    private enum CodingKeys: CodingKey { case ShowCurve, XYOut, DataRepState }
                    init(from decoder: any Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        ShowCurve = try fields.decodeIfPresent(Bool.self, forKey: .ShowCurve)
                        XYOut = try fields.decodeIfPresent([FitPanel].self, forKey: .XYOut)
                        DataRepState = try? fields.decode(State.self, forKey: .DataRepState)
                    }
                }
                let Key: Int
                let Value: Plot
            }
            let GraphType: Int
            let DataReps: [Element]
        }
        struct AxisLabelState: Decodable {
            struct Label: Decodable {
                struct Text: Decodable {
                    let WorksheetVar: Column?
                    let VarEntered: Int?
                }
                let LabelText: Text?
            }
            let AxisLabel: Label?
            var text: String { AxisLabel?.LabelText?.WorksheetVar?.values.TextData?.first ?? "" }
        }
        struct Scale: Decodable { let CalcScaleType: Int? }

        let ClassId: Int
        let GraphModels: [Model]
        let Panels: [Panel]
        let DataRepList: [Representation]
        let ScaleStates: [Scale]?
        let AxisLabelStates: [AxisLabelState]?
        let YScaleShared: Bool?

        var histogram: MinitabProjectGraph.Histogram? {
            guard ClassId == 239, GraphModels.count == Panels.count, (1...32).contains(Panels.count),
                  let representation = DataRepList.first, DataRepList.count == 1, representation.GraphType == 3,
                  representation.DataReps.contains(where: { $0.Key == 4 }),
                  ScaleStates?.dropFirst().first?.CalcScaleType == 2,
                  GraphModels.allSatisfy({ $0.ClassId == 240 }) else { return nil }
            let models = GraphModels.sorted { $0.PanelColGroupNumber < $1.PanelColGroupNumber }
            guard models.count == 1 || models.map(\.PanelColGroupNumber) == Array(Panels.indices) else { return nil }
            let curve = representation.DataReps.first { $0.Key == 23 && $0.Value.ShowCurve == true }?.Value.XYOut ?? []
            let panels: [MinitabProjectGraph.Histogram.Panel] = models.enumerated().compactMap { index, model in
                guard let bins = model.bins else { return nil }
                return .init(label: Panels[index].PanelLabel?.PanelLabel ?? "", bins: bins,
                             fit: curve.indices.contains(index) ? curve[index].points : [])
            }
            guard panels.count == Panels.count else { return nil }
            var chart = MinitabProjectGraph.Histogram(xAxis: AxisLabelStates?.first?.text ?? "",
                yAxis: AxisLabelStates?.dropFirst().first?.text ?? "", panels: panels, sharedY: YScaleShared == true)
            let bars = representation.DataReps.filter { $0.Key == 4 }
            if bars.count == 1, let fill = bars[0].Value.DataRepState?.FillAttrib,
               fill.FillRGBA_VarEnteredType == 0, fill.Transparency == 0,
               fill.FillColor?.VarEntered == 0, fill.FillColor?.WorksheetVar?.DefaultBody == true,
               let colors = fill.FillRGBA, colors.count == 1, let color = colors.first,
               MinitabProjectGraph.Histogram.validColor(color), color.suffix(2).lowercased() == "ff" {
                chart.fillRGBA = color
            }
            return chart.isValid ? chart : nil
        }
    }

    let Figure: FigureData
}

// The central marginal figure can refer to tick positions owned by its histogram figures.
struct MinitabMarginalTickDocument: Decodable {
    struct FigureData: Decodable {
        struct Scale: Decodable {
            struct Attribute: Decodable {
                struct Value: Decodable {
                    struct Bound: Decodable { let Numeric: Bool; let Value: Double }
                    struct Tick: Decodable {
                        struct Variable: Decodable {
                            private struct Body: Decodable {
                                struct Storage: Decodable {
                                    struct Values: Decodable {
                                        let CellCt: Int
                                        let ColCt: Int
                                        let HasNumericData: Bool
                                        let NumericData: [Double]
                                    }
                                    let VarDataBody: Values
                                }
                                let VarData: Storage
                            }
                            let reference: String?
                            let values: [Double]?
                            private enum CodingKeys: CodingKey { case WorksheetVarBody }
                            init(from decoder: any Decoder) throws {
                                let fields = try decoder.container(keyedBy: CodingKeys.self)
                                reference = try? fields.decode(String.self, forKey: .WorksheetVarBody)
                                let data = (try? fields.decode(Body.self, forKey: .WorksheetVarBody))?.VarData.VarDataBody
                                values = data.flatMap { $0.HasNumericData && $0.ColCt == 1 && $0.CellCt == $0.NumericData.count ? $0.NumericData : nil }
                            }
                        }
                        let ObjectType: Int?
                        let WorksheetVar: Variable?
                    }
                    let CalcScaleType: Int?
                    let TickPos: Tick?
                    private let MinScaleValue: Bound?
                    private let MaxScaleValue: Bound?

                    private enum CodingKeys: CodingKey { case CalcScaleType, TickPos, MinScaleValue, MaxScaleValue }

                    init(from decoder: any Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        CalcScaleType = try fields.decodeIfPresent(Int.self, forKey: .CalcScaleType)
                        TickPos = try fields.decodeIfPresent(Tick.self, forKey: .TickPos)
                        MinScaleValue = try? fields.decode(Bound.self, forKey: .MinScaleValue)
                        MaxScaleValue = try? fields.decode(Bound.self, forKey: .MaxScaleValue)
                    }

                    var bounds: ClosedRange<Double>? {
                        guard let low = MinScaleValue, let high = MaxScaleValue, low.Numeric, high.Numeric,
                              low.Value.isFinite, high.Value.isFinite, low.Value < high.Value,
                              (high.Value - low.Value).isFinite else { return nil }
                        return low.Value...high.Value
                    }
                }
                let Key: Int?
                let Value: Value?
            }
            let CalcScaleType: Int?
            let UnitsConverted: Bool?
            let AttrByModel: [Attribute]?
            var tick: Attribute.Value.Tick? {
                guard let attributes = AttrByModel, attributes.count == 1, attributes[0].Key == 1,
                      attributes[0].Value?.CalcScaleType == 0,
                      let tick = attributes[0].Value?.TickPos, tick.ObjectType == 3 else { return nil }
                return tick
            }
        }
        let ScaleStates: [Scale]?
    }
    let Figure: FigureData
}
