import Foundation

struct MinitabSpatialDocument: Decodable {
    private struct Vector: Decodable {
        let WorksheetVar: MinitabHistogramDocument.FigureData.Column
        var values: [Double]? { WorksheetVar.values.NumericData }
        var xyz: SIMD3<Double>? {
            guard let values, values.count == 3 else { return nil }
            return SIMD3(values)
        }
    }

    private struct State: Decodable {
        struct Option: Decodable { let Value: Int }
        struct Light: Decodable {
            let Position: Vector
            let Colors: [Int]
            let Visible: Option
        }
        let VPosition, VAspect, VUp, VField: Vector
        let VBox, VProjection, LBright: Option
        let LightStates: [Light]
    }

    private struct Panel: Decodable {
        struct FrameData: Decodable {
            struct Scale: Decodable {
                struct Limits: Decodable { let AdjScaleMin, AdjScaleMax: Double }
                let CalcScale: Limits
            }
            struct Grid: Decodable { let Show: Bool; let MajorTickPositions: [Double] }
            let XScale, YScale, ZScale: Scale
            let XGridLine, YGridLine, ZGridLine: Grid
        }
        let Frame: FrameData
        let GraphModels: [Int]
    }

    private struct Model: Decodable {
        let ClassId: Int
        let ShowData: Bool
        let Rows, FilterRows: MinitabCategoryPlotDocument.RowSelection
        let XCol, YCol, ZCol: MinitabPlotColumnLink?
        let ContourGrid: MinitabContourDocument.Grid?
    }

    private struct FigureData: Decodable {
        let ClassId: Int
        let FigureState: State
        let GraphModels: [Model]
        let Panels: [Panel]
        let AxisLabelStates: [MinitabHistogramDocument.FigureData.AxisLabelState]
        let DataRepList: [MinitabContourDocument.Layer]
    }
    private let Figure: FigureData

    func tables(source: Worksheet?) -> [MinitabProjectTable]? {
        let state = Figure.FigureState
        guard Figure.GraphModels.count == 1, let model = Figure.GraphModels.first, model.ShowData,
              model.FilterRows.UseAllRows, model.Rows.UseAllRows,
              (1...WorkbookReading.maxCells / 4).contains(model.Rows.RowCt),
              Figure.Panels.count == 1, let panel = Figure.Panels.first, panel.GraphModels == [0],
              Figure.AxisLabelStates.count >= 3, Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first,
              state.VProjection.Value == 0, let position = state.VPosition.xyz, let up = state.VUp.xyz,
              let aspect = state.VAspect.xyz, let field = state.VField.values, field.count == 2 else { return nil }
        var settings = ScatterPlot3D.Settings()
        settings.position = position
        settings.up = up
        settings.aspect = aspect
        settings.field = SIMD2(field)
        settings.box = state.VBox.Value
        let frame = panel.Frame
        let grids = [frame.XGridLine, frame.YGridLine, frame.ZGridLine]
        for (i, scale) in [frame.XScale, frame.YScale, frame.ZScale].enumerated() {
            settings.axes[i].label = Figure.AxisLabelStates[i].text
            settings.axes[i].minimum = scale.CalcScale.AdjScaleMin
            settings.axes[i].maximum = scale.CalcScale.AdjScaleMax
            settings.axes[i].ticks = grids[i].MajorTickPositions
            settings.axes[i].grid = grids[i].Show
        }
        let marks = layer.DataReps.filter(\.Value.Show).map(\.Key)
        switch (Figure.ClassId, model.ClassId, layer.GraphType) {
        case (187, 188, 15) where marks == [32]:
            guard let source else { return nil }
            var columns: [Column] = []
            for link in [model.XCol, model.YCol, model.ZCol] {
                guard let column = link?.column(in: source), column.dataRowCount == model.Rows.RowCt else { return nil }
                columns.append(column)
            }
            guard let plot = try? ScatterPlot3D.make(columns: columns, groups: [], selection: nil,
                                                    settings: settings, cancellation: {}),
                  plot.points.count == model.Rows.RowCt else { return nil }
            return try? plot.tables()
        case (190, 191, 28) where marks == [40]:
            guard let grid = model.ContourGrid, grid.XData.count == model.Rows.RowCt,
                  let mesh = grid.mesh, state.LightStates.count <= 3 else { return nil }
            var style = ScatterPlot3D.SurfaceStyle()
            style.brightness = state.LBright.Value
            for (i, light) in state.LightStates.enumerated() {
                guard let vector = light.Position.xyz, let color = light.Colors.first else { return nil }
                style.lights[i + 1] = .init(position: vector, color: color == 0 ? nil : color, visible: light.Visible.Value == 1)
            }
            settings.surfacePlot = true
            settings.surfaceStyle = style
            settings.symbols = false
            settings.modelPanel = false
            let x = Column(id: "X", name: settings.axes[0].label, kind: .numeric, values: [])
            let y = Column(id: "Y", name: settings.axes[1].label, kind: .numeric, values: [])
            return try? ScatterPlot3D.fitted(response: settings.axes[2].label, x: x, y: y, mesh: mesh,
                                             probability: false, settings: settings).tables()
        default: return nil
        }
    }
}
