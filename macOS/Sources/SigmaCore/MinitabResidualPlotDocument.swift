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

            private enum CodingKeys: CodingKey { case WorksheetVarBody }

            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                values = (try? fields.decode(Column.Body.self, forKey: .WorksheetVarBody))?.VarData.VarDataBody.NumericData
                reference = try? fields.decode(String.self, forKey: .WorksheetVarBody)
            }
        }

        private let WorksheetVar: Variable
        var values: [Double]? { WorksheetVar.values }
        var reference: String? { WorksheetVar.reference }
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

        private let GraphModels: [Model]
        private let AxisLabelStates: [MinitabHistogramDocument.FigureData.AxisLabelState]
        private let DataRepList: [Layer]

        var residuals: [Double]? { GraphModels.first?.YCol.values }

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
