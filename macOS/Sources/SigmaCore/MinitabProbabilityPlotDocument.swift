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
        public struct Limits: Codable, Equatable, Sendable {
            public let lower: [Point]
            public let upper: [Point]
        }
        public internal(set) var limits: Limits? = nil

        public struct Axis: Codable, Equatable, Sendable {
            public let lower, upper: Double
            public let ticks: [Double]
            public let grid: Bool

            var isValid: Bool {
                lower < upper && (upper - lower).isFinite && (1...2048).contains(ticks.count)
                    && ticks.allSatisfy { (lower...upper).contains($0) }
                    && zip(ticks, ticks.dropFirst()).allSatisfy(<)
            }
        }
        public internal(set) var xScale: Axis? = nil
        public internal(set) var yScale: Axis? = nil

        var isValid: Bool {
            guard (xScale == nil) == (yScale == nil) else { return false }
            if let xScale, !xScale.isValid { return false }
            if let yScale, !yScale.isValid || yScale.lower < -40 || yScale.upper > 40 { return false }
            guard !xAxis.isEmpty, !points.isEmpty, fit.count >= 2,
                  points.count <= WorkbookReading.maxCells / 4, fit.count <= WorkbookReading.maxCells / 4,
                  let first = fit.first, let last = fit.last, first.score < last.score else { return false }
            if let limits {
                guard limits.lower.count == fit.count, limits.upper.count == fit.count,
                      fit.indices.allSatisfy({ i in
                          let low = limits.lower[i], high = limits.upper[i]
                          return low.score == fit[i].score && high.score == fit[i].score
                              && low.x.isFinite && high.x.isFinite
                              && abs(low.x) != WorkbookReading.minitabMissingNumber
                              && abs(high.x) != WorkbookReading.minitabMissingNumber
                              && low.x <= fit[i].x && fit[i].x <= high.x
                      }) else { return false }
            }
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
        struct Panel: Decodable {
            let frame: MinitabPlotFrame?

            private enum CodingKeys: CodingKey { case Frame }
            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                frame = try? fields.decode(MinitabPlotFrame.self, forKey: .Frame)
            }
        }
        let Panels: [Panel]?
        let GraphModels: [Model]

        var plot: MinitabProjectGraph.ProbabilityPlot? {
            guard ClassId == 283, IsAnEffectsPlot != true, FigureState.ClassId == 285,
                  FigureState.DistributionType.DistributionType == 1, FigureState.YScaleType.Value == 2,
                  GraphModels.count == 1, let model = GraphModels.first,
                  model.ClassId == 284, model.XYZColumns.count == 2,
                  let curves = model.XYZColumns[0].points, let points = model.XYZColumns[1].points,
                  let xAxis = model.XYZColumns[1].XCols.first?.WorksheetVarBody.Name else { return nil }
            // Normal PPLOT stores fit, upper and lower limits in that order, separated by paired missing values.
            let parts = curves.split(maxSplits: 2, omittingEmptySubsequences: false) {
                $0.x == WorkbookReading.minitabMissingNumber && $0.score == WorkbookReading.minitabMissingNumber
            }
            guard parts.count == (FigureState.CIAvailable == true ? 3 : 1) else { return nil }
            var plot = MinitabProjectGraph.ProbabilityPlot(xAxis: xAxis, points: points, fit: Array(parts[0]))
            if parts.count == 3 {
                plot.limits = .init(lower: Array(parts[2]), upper: Array(parts[1]))
            }
            if Panels?.count == 1, let frame = Panels?.first?.frame {
                func axis(_ scale: MinitabPlotFrame.Scale, _ grid: MinitabPlotFrame.Grid)
                    -> MinitabProjectGraph.ProbabilityPlot.Axis {
                    .init(lower: scale.CalcScale.AdjScaleMin, upper: scale.CalcScale.AdjScaleMax,
                          ticks: grid.MajorTickPositions, grid: grid.Show)
                }
                let x = axis(frame.XScale, frame.XGridLine), y = axis(frame.YScale, frame.YGridLine)
                if x.isValid && y.isValid && y.lower >= -40 && y.upper <= 40 {
                    plot.xScale = x
                    plot.yScale = y
                }
            }
            return plot.isValid ? plot : nil
        }
    }

    let Figure: Figure
}
