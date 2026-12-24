import Foundation

struct MinitabAreaDocument: Decodable {
    private struct FigureData: Decodable {
        struct Model: Decodable {
            let ClassId, StackOrderID: Int
            let ShowData: Bool
            let Rows: MinitabCategoryPlotDocument.RowSelection
            let YCol: MinitabPlotColumnLink
            let NonTransformedModifiedYCol: MinitabHistogramDocument.FigureData.Column
        }
        struct Panel: Decodable { let GraphModels: [Int] }
        struct State: Decodable {
            struct Option: Decodable { let Value: Double }
            struct StartColumn: Decodable { let WorksheetVar: MinitabHistogramDocument.FigureData.Column }
            let Unstacked: Bool
            let Order, Increment: Option
            let Start: StartColumn
        }
        let ClassId: Int
        let GraphModels: [Model]
        let DataRepList: [MinitabContourDocument.Layer]
        let Panels: [Panel]
        let FigureState: State
    }
    private let Figure: FigureData

    func table(source: Worksheet?) -> MinitabProjectTable? {
        let models = Figure.GraphModels, state = Figure.FigureState
        guard let source, Figure.ClassId == 199, !state.Unstacked, state.Order.Value == 0,
              state.Increment.Value == 1, state.Start.WorksheetVar.values.NumericData == [1],
              Figure.Panels.count == 1, Figure.Panels[0].GraphModels == Array(models.indices),
              Figure.DataRepList.count == 1, let layer = Figure.DataRepList.first, layer.GraphType == 10,
              layer.DataReps.filter(\.Value.Show).map(\.Key) == [58],
              (1...2048).contains(models.count), let count = models.first?.Rows.RowCt,
              count > 0, count <= WorkbookReading.maxCells / models.count else { return nil }
        var columns = [Column]()
        var totals = Array(repeating: 0.0, count: count)
        // Minitab stores cumulative boundaries from the last series upwards.
        for i in models.indices.reversed() {
            let model = models[i]
            guard model.ClassId == 200, model.StackOrderID == i, model.ShowData,
                  model.Rows.UseAllRows, model.Rows.RowCt == count,
                  let column = model.YCol.column(in: source), column.kind == .numeric,
                  column.dataRowCount == count, column.values.count >= count,
                  let boundary = model.NonTransformedModifiedYCol.values.NumericData,
                  boundary.count == count else { return nil }
            for row in totals.indices {
                guard let value = column.values[row].number else { return nil }
                totals[row] += value
                guard totals[row].isFinite, boundary[row].isFinite,
                      boundary[row] != WorkbookReading.minitabMissingNumber,
                      abs(totals[row] - boundary[row]) <= 1e-12 * max(1, abs(boundary[row])) else { return nil }
            }
            columns.append(column)
        }
        columns.reverse()
        let rows = totals.indices.map { row in columns.map { $0.values[row] } }
        return MinitabProjectTable(section: "ARGRAPH", title: nil, headers: columns.map(\.name), rows: rows)
    }
}

extension MinitabProjectTable {
    public var stackedAreaPlot: TimeSeriesPlot.Result? {
        guard section == "ARGRAPH", (try? validate()) != nil else { return nil }
        let columns = headers.indices.map { i in
            Column(id: "C\(i + 1)", name: headers[i], kind: .numeric, values: rows.map { $0[i] })
        }
        var options = TimeSeriesPlot.Options()
        options.area = .init()
        options.title = TimeSeriesPlot.areaTitle
        options.layout = .overlay
        options.connect = false
        options.symbols = false
        return try? TimeSeriesPlot.build(columns, options: options)
    }
}
