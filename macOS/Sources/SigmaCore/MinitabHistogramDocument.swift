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

                private struct DateFormat: Decodable {
                    struct Fields: Decodable { let TimeFmt: [UInt32]? }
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
            let chart = MinitabProjectGraph.Histogram(xAxis: AxisLabelStates?.first?.text ?? "",
                yAxis: AxisLabelStates?.dropFirst().first?.text ?? "", panels: panels, sharedY: YScaleShared == true)
            return chart.isValid ? chart : nil
        }
    }

    let Figure: FigureData
}
