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
            let reference: String?
            let blob: String?

            private enum CodingKeys: CodingKey { case WorksheetVarBody }

            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                values = (try? fields.decode(Column.Body.self, forKey: .WorksheetVarBody))?.VarData.VarDataBody.NumericData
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
                struct State: Decodable { let Show: Bool }
                let Key: Int
                let Value: State
            }
            let GraphType: Int
            let DataReps: [Representation]
        }

        private struct Panel: Decodable {
            struct Label: Decodable { let PanelLabel: String? }
            struct FrameState: Decodable {
                struct Reference: Decodable {
                    struct State: Decodable {
                        struct Position: Decodable { let Value: Double }
                        let ReferencePos: Position?
                    }
                    let Show: Bool
                    let ReferenceState: State?
                }
                let XReference: [Reference]?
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
            let CalcScaleType: Int?
            let AttrByModel: [Attribute]?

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
            if let scales = ScaleStates, scales.count >= 2,
               let x = scales[0].bounds, let y = scales[1].bounds {
                result.xBounds = x
                result.yBounds = y
            }
            return result.isValid ? result : nil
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

        private func points(_ model: Model, source: Worksheet?, readBlob: (String, Int) -> [Double]?)
            -> [MinitabProjectGraph.ResidualScatter.Point?]? {
            let count = model.Rows.RowCt
            guard model.ClassId == 280, model.ShowData, !model.YIsSecondary, !model.XIsSecondary, model.Rows.UseAllRows,
                  (1...WorkbookReading.maxCells / 4).contains(count),
                  let x = model.XCol.numbers(count: count, source: source, readBlob: readBlob),
                  let y = model.YCol.numbers(count: count, source: source, readBlob: readBlob),
                  x.allSatisfy(\.isFinite), y.allSatisfy(\.isFinite) else { return nil }
            let missing = WorkbookReading.minitabMissingNumber
            return zip(x, y).map { abs($0) == missing || abs($1) == missing ? nil : .init(x: $0, y: $1) }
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
            let plot = MinitabProjectGraph.ResidualScatter(xAxis: AxisLabelStates[0].text, yAxis: AxisLabelStates[1].text,
                                                           connected: connected, points: zip(x, residuals).map { .init(x: $0, y: $1) })
            return plot.isValid ? plot : nil
        }
    }
}
