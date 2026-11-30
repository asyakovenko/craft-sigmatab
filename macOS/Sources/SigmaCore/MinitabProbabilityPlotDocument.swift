import Foundation

extension MinitabProjectGraph {
    public struct ProbabilityPlot: Codable, Equatable, Sendable {
        public struct Point: Codable, Equatable, Sendable {
            public let x: Double
            public let score: Double
        }

        public let xAxis: String
        public let points: [Point]
        public let fit: [Point]

        var isValid: Bool {
            guard !xAxis.isEmpty, !points.isEmpty, fit.count >= 2,
                  points.count <= WorkbookReading.maxCells / 4, fit.count <= WorkbookReading.maxCells / 4,
                  let first = fit.first, let last = fit.last, first.score < last.score else { return false }
            return [points, fit].allSatisfy { series in
                series.allSatisfy {
                    $0.x.isFinite && $0.score.isFinite && abs($0.x) != WorkbookReading.minitabMissingNumber
                        && abs($0.score) <= 40
                }
            } && zip(fit, fit.dropFirst()).allSatisfy { $0.x <= $1.x && $0.score <= $1.score }
        }
    }
}

struct MinitabProbabilityPlotDocument: Decodable {
    struct Figure: Decodable {
        struct Column: Decodable {
            struct Body: Decodable {
                struct Data: Decodable {
                    struct Values: Decodable { let NumericData: [Double] }
                    let VarDataBody: Values
                }
                let Name: String?
                let VarData: Data
            }
            let WorksheetVarBody: Body
        }
        struct XY: Decodable {
            let XCols: [Column]
            let YCols: [Column]

            var points: [MinitabProjectGraph.ProbabilityPlot.Point]? {
                guard XCols.count == 1, YCols.count == 1 else { return nil }
                let x = XCols[0].WorksheetVarBody.VarData.VarDataBody.NumericData
                let y = YCols[0].WorksheetVarBody.VarData.VarDataBody.NumericData
                guard x.count == y.count, x.count <= WorkbookReading.maxCells / 4 else { return nil }
                return zip(x, y).map { .init(x: $0, score: $1) }
            }
        }
        struct Model: Decodable {
            let ClassId: Int
            let XYZColumns: [XY]
        }
        struct State: Decodable {
            struct Distribution: Decodable { let DistributionType: Int }
            struct Scale: Decodable { let Value: Int }
            let ClassId: Int
            let DistributionType: Distribution
            let YScaleType: Scale
            let CIAvailable: Bool?
        }

        let ClassId: Int
        let IsAnEffectsPlot: Bool?
        let FigureState: State
        let GraphModels: [Model]

        var plot: MinitabProjectGraph.ProbabilityPlot? {
            guard ClassId == 283, IsAnEffectsPlot != true, FigureState.ClassId == 285,
                  FigureState.DistributionType.DistributionType == 1, FigureState.YScaleType.Value == 2,
                  FigureState.CIAvailable != true, GraphModels.count == 1, let model = GraphModels.first,
                  model.ClassId == 284, model.XYZColumns.count == 2,
                  let fit = model.XYZColumns[0].points, let points = model.XYZColumns[1].points,
                  let xAxis = model.XYZColumns[1].XCols.first?.WorksheetVarBody.Name else { return nil }
            let plot = MinitabProjectGraph.ProbabilityPlot(xAxis: xAxis, points: points, fit: fit)
            return plot.isValid ? plot : nil
        }
    }

    let Figure: Figure
}
