import Foundation

// Native CONTOURPLOT stores a row-major fitted mesh separately from the original observations.
struct MinitabContourDocument: Decodable {
    struct Grid: Decodable {
        let IsOnRegularGrid: Bool
        let XMeshSize, YMeshSize: Int
        let XMesh, YMesh, ZValues, XData, YData, ZData: [Double]

        var mesh: FittedGraphMesh? {
            let width = XMesh.count, height = YMesh.count
            guard (2...2047).contains(width), (2...2047).contains(height),
                  width == XMeshSize, height == YMeshSize,
                  FittedGraphMesh.validAxis(XMesh), FittedGraphMesh.validAxis(YMesh),
                  height + 1 <= WorkbookReading.maxCells / (width + 1), ZValues.count == width * height,
                  (1...WorkbookReading.maxCells / 4).contains(XData.count),
                  XData.count == YData.count, XData.count == ZData.count,
                  [XMesh, YMesh, ZValues, XData, YData, ZData]
                    .allSatisfy({ $0.allSatisfy { $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber } })
            else { return nil }
            let rows = stride(from: 0, to: ZValues.count, by: width).map { Array(ZValues[$0..<($0 + width)]) }
            return FittedGraphMesh(xs: XMesh, ys: YMesh, values: rows, isRegular: IsOnRegularGrid)
        }
    }

    private struct Model: Decodable {
        let ClassId: Int
        let ShowData: Bool
        let ContourGrid: Grid
    }

    private struct Legend: Decodable {
        struct Section: Decodable {
            struct Header: Decodable { let SectionHeader: [String] }
            let SectionHeader: Header
        }
        let Show: Bool
        let LegendSection: [Section]
    }

    struct Layer: Decodable {
        struct Mark: Decodable {
            struct Style: Decodable { let Show: Bool }
            let Key: Int
            let Value: Style
        }
        let GraphType: Int
        let DataReps: [Mark]
    }

    private struct FigureData: Decodable {
        struct Panel: Decodable { let GraphModels: [Int] }
        struct State: Decodable {
            struct Count: Decodable { let Value: Int }
            let NumContourLevels: Count
        }
        let ClassId: Int
        let FigureState: State
        let GraphModels: [Model]
        let Panels: [Panel]
        let DataRepList: [Layer]
        let ContourLevelsC: [Double]
        let AxisLabelStates: [MinitabHistogramDocument.FigureData.AxisLabelState]
        let Legends: [Legend]
    }

    private let Figure: FigureData

    func tables() -> [MinitabProjectTable]? {
        let count = Figure.FigureState.NumContourLevels.Value
        guard Figure.ClassId == 214, Figure.GraphModels.count == 1, let model = Figure.GraphModels.first,
              model.ClassId == 215, model.ShowData, Figure.Panels.count == 1, Figure.Panels[0].GraphModels == [0],
              Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == 13,
              layer.DataReps.filter(\.Value.Show).map(\.Key) == [2],
              Figure.Legends.count == 1, let legend = Figure.Legends.first, legend.LegendSection.count == 1,
              let response = legend.LegendSection[0].SectionHeader.SectionHeader.first, !response.isEmpty,
              Figure.AxisLabelStates.count >= 2, (2...11).contains(count), Figure.ContourLevelsC.count == count + 1,
              Figure.ContourLevelsC.allSatisfy({ $0.isFinite && abs($0) != WorkbookReading.minitabMissingNumber })
        else { return nil }
        let grid = model.ContourGrid
        guard let mesh = grid.mesh else { return nil }
        let samples = grid.XData.indices.map {
            ContourPlot.Sample(row: $0 + 1, x: grid.XData[$0], y: grid.YData[$0], z: grid.ZData[$0])
        }
        var settings = ContourPlot.Settings()
        settings.levels = Array(Figure.ContourLevelsC.prefix(count))
        settings.showsLegend = legend.Show
        let x = Column(id: "X", name: Figure.AxisLabelStates[0].text, kind: .numeric, values: [])
        let y = Column(id: "Y", name: Figure.AxisLabelStates[1].text, kind: .numeric, values: [])
        guard !x.name.isEmpty, !y.name.isEmpty else { return nil }
        return try? ContourPlot.fitted(response: response, x: x, y: y, mesh: mesh, probability: false,
                                       settings: settings, designPoints: samples).tables()
    }
}
