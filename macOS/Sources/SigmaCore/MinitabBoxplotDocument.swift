import Foundation

struct MinitabBoxplotDocument: Decodable {
    private typealias FigureStorage = MinitabHistogramDocument.FigureData

    private struct Variable: Decodable {
        enum Body: Decodable {
            case embedded(FigureStorage.Column.Body)
            case reference(String)

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let reference = try? container.decode(String.self) {
                    self = .reference(reference)
                } else {
                    self = .embedded(try container.decode(FigureStorage.Column.Body.self))
                }
            }
        }

        let WorksheetVarBody: Body?
    }

    private struct GraphModel: Decodable {
        struct Axis: Decodable {
            struct Sheet: Decodable { let Columns: [Variable] }
            let sheet: Sheet?
            private enum CodingKeys: CodingKey { case Graphsheet }

            init(from decoder: any Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                sheet = try? fields.decode(Sheet.self, forKey: .Graphsheet)
            }
        }

        let ClassId: Int
        let XCol: Axis?
        let YCol: Axis?
        let NewModifiedYCol: Variable?
    }

    private struct RowSelection: Decodable {
        let ClassId: Int
        let UseAllRows: Bool
        let RowCt: Int
        let BlockSize: Int
        let Blocks: [UInt8]

        func indices(in count: Int) -> [Int]? {
            guard ClassId == 433, RowCt >= 0, RowCt <= count else { return nil }
            if RowCt == 0 { return [] }
            guard !UseAllRows, BlockSize > 0, BlockSize <= (count + 63) / 64,
                  Blocks.count == BlockSize * 16 else { return nil }
            func word(at offset: Int) -> UInt64 {
                (0..<8).reduce(0) { $0 | (UInt64(Blocks[offset + $1]) << (8 * $1)) }
            }
            var result: [Int] = []
            var previous = -64
            for offset in stride(from: 0, to: Blocks.count, by: 16) {
                // Every bitmap word starts with the one-based index of its first row.
                guard let start = Int(exactly: word(at: offset)), (1...count).contains(start),
                      start - 1 >= previous + 64, (start - 1).isMultiple(of: 64) else { return nil }
                previous = start - 1
                var mask = word(at: offset + 8)
                while mask != 0 {
                    let index = previous + mask.trailingZeroBitCount
                    guard index < count, result.count < RowCt else { return nil }
                    result.append(index)
                    mask &= mask - 1
                }
            }
            return result.count == RowCt ? result : nil
        }
    }

    private struct Node: Decodable {
        struct Branch: Decodable { let Value: Node }
        struct PanelModel: Decodable { let PanelIndex: Int; let ModelIndex: Int }

        let ClassId: Int
        let Leaf: Bool
        let TickLabel: String?
        let SubCategories: [Branch]?
        let PanelModels: [PanelModel]?
        let NonMissingSampleSizeAtNode: Int?
        let Median: Double?
        let BoxYMin: [Double]?
        let BoxYMax: [Double]?
        let WhiskerYMin: [Double]?
        let WhiskerYMax: [Double]?
        let OutlierRows: RowSelection?

        func appendLeaves(path: [String], depth: Int, to result: inout [(label: String, node: Node)]) -> Bool {
            guard ClassId == 201, depth < 12, result.count < 2_048 else { return false }
            let next = path + (TickLabel.flatMap { $0.isEmpty ? nil : [$0] } ?? [])
            if Leaf {
                result.append((next.joined(separator: " · "), self))
                return true
            }
            return SubCategories?.allSatisfy {
                $0.Value.appendLeaves(path: next, depth: depth + 1, to: &result)
            } ?? false
        }
    }

    private struct FigureData: Decodable {
        struct Representation: Decodable {
            struct Element: Decodable {
                struct Plot: Decodable {
                    struct State: Decodable {
                        struct Option: Decodable { let Value: Double? }
                        let Hinge: Option?
                    }
                    let DataRepState: State?
                }
                let Key: Int
                let Value: Plot
            }
            let GraphType: Int
            let DataReps: [Element]
        }
        struct PanelTree: Decodable { let Value: Node }
        struct Panel: Decodable {
            let PanelLabel: FigureStorage.Panel.Label?
            let GraphModels: [Int]?
        }
        struct AxisLabels: Decodable {
            let AxisLabel: FigureStorage.AxisLabelState.Label?
            let AxisLabels: [FigureStorage.AxisLabelState.Label]?

            var text: String {
                let explicit = AxisLabel?.LabelText?.WorksheetVar?.values.TextData?.first
                if let explicit, !explicit.isEmpty, explicit != "Default Axis Label" { return explicit }
                return (AxisLabels ?? []).compactMap { $0.LabelText?.WorksheetVar?.values.TextData?.first }
                    .filter { !$0.isEmpty && $0 != "Default Axis Label" }.joined(separator: " · ")
            }
        }

        let ClassId: Int
        let GraphModels: [GraphModel]
        let Panels: [Panel]
        let DataRepList: [Representation]
        let ScaleStates: [FigureStorage.Scale]?
        let AxisLabelStates: [AxisLabels]?
        let OverallCategoryTree: Node?
        let PanelCategoryTrees: [PanelTree]?
    }

    private let Figure: FigureData

    func boxplot(path: String) -> MinitabProjectGraph.Boxplot? {
        let figure = Figure
        guard figure.ClassId == 203, (1...32).contains(figure.Panels.count), (1...64).contains(figure.GraphModels.count),
              figure.GraphModels.allSatisfy({ $0.ClassId == 204 }),
              figure.ScaleStates?.map(\.CalcScaleType) == [7, 2],
              figure.DataRepList.count == 1, let model = figure.DataRepList.first, model.GraphType == 17,
              model.DataReps.first(where: { $0.Key == 7 })?.Value.DataRepState?.Hinge?.Value == 0 else { return nil }
        let trees = figure.PanelCategoryTrees?.map(\.Value) ?? [figure.OverallCategoryTree].compactMap { $0 }
        guard trees.count == figure.Panels.count else { return nil }
        var panels: [(index: Int, panel: MinitabProjectGraph.Boxplot.Panel)] = []
        for tree in trees {
            var leaves: [(label: String, node: Node)] = []
            if tree.Leaf {
                guard tree.appendLeaves(path: [], depth: 0, to: &leaves) else { return nil }
            } else {
                guard tree.ClassId == 201, tree.SubCategories?.allSatisfy({
                    $0.Value.appendLeaves(path: [], depth: 1, to: &leaves)
                }) == true else { return nil }
            }
            let panelIndices = Set(leaves.flatMap { ($0.node.PanelModels ?? []).map(\.PanelIndex) })
            guard let index = panelIndices.first ?? (trees.count == 1 ? 0 : nil),
                  panelIndices.count <= 1, figure.Panels.indices.contains(index),
                  !panels.contains(where: { $0.index == index }) else { return nil }
            let groups = leaves.compactMap { label, node in group(label: label, node: node, path: path) }
            guard groups.count == leaves.count else { return nil }
            panels.append((index, .init(label: figure.Panels[index].PanelLabel?.PanelLabel ?? "", groups: groups)))
        }
        let plot = MinitabProjectGraph.Boxplot(
            categoryAxis: figure.AxisLabelStates?.first?.text ?? "",
            valueAxis: figure.AxisLabelStates?.dropFirst().first?.text ?? "",
            panels: panels.sorted { $0.index < $1.index }.map(\.panel)
        )
        return plot.isValid ? plot : nil
    }

    private func group(label: String, node: Node, path: String) -> MinitabProjectGraph.Boxplot.Group? {
        guard let count = node.NonMissingSampleSizeAtNode, count >= 0 else { return nil }
        if count == 0 { return .init(label: label, count: 0, summary: nil) }
        func iqrCoordinate(_ values: [Double]?) -> Double? {
            guard let values, values.count == 3,
                  abs(values[1]) != WorkbookReading.minitabMissingNumber else { return nil }
            return values[1]
        }
        guard let low = iqrCoordinate(node.WhiskerYMin), let high = iqrCoordinate(node.WhiskerYMax),
              let q1 = iqrCoordinate(node.BoxYMin), let q3 = iqrCoordinate(node.BoxYMax),
              let median = node.Median, abs(median) != WorkbookReading.minitabMissingNumber,
              let selection = node.OutlierRows, selection.ClassId == 433, (0...count).contains(selection.RowCt) else { return nil }
        var outliers: [Double] = []
        if selection.RowCt > 0 {
            guard let assignment = node.PanelModels?.first, node.PanelModels?.count == 1,
                  let y = values(panel: assignment.PanelIndex, model: assignment.ModelIndex, path: path),
                  y.count <= WorkbookReading.maxCells,
                  let rows = selection.indices(in: y.count) else { return nil }
            outliers = rows.map { y[$0] }
            guard outliers.allSatisfy({ abs($0) != WorkbookReading.minitabMissingNumber }) else { return nil }
        }
        let box = BoxPlotSummary(low: low, lowerQuartile: q1, median: median, upperQuartile: q3, high: high, outliers: outliers)
        return box.isValid ? .init(label: label, count: count, summary: box) : nil
    }

    private func values(panel: Int, model index: Int, path: String) -> [Double]? {
        let models = Figure.GraphModels
        let root = "/" + path + "/Figure/GraphModels/"
        guard Figure.Panels.indices.contains(panel), let modelLinks = Figure.Panels[panel].GraphModels,
              modelLinks.indices.contains(index), models.indices.contains(modelLinks[index]),
              let body = models[modelLinks[index]].NewModifiedYCol?.WorksheetVarBody else { return nil }
        switch body {
        case .embedded(let column): return column.VarData.VarDataBody.NumericData
        case .reference(let reference):
            guard reference.hasPrefix(root),
                  let match = reference.dropFirst(root.count)
                    .wholeMatch(of: #/([0-9]+)\/(XCol|YCol)\/Graphsheet\/Columns\/([0-9]+)\/WorksheetVarBody/#),
                  let modelIndex = Int(match.1), let columnIndex = Int(match.3), models.indices.contains(modelIndex)
            else { return nil }
            let axis = match.2 == "XCol" ? models[modelIndex].XCol : models[modelIndex].YCol
            guard let columns = axis?.sheet?.Columns, columns.indices.contains(columnIndex),
                  case .embedded(let column) = columns[columnIndex].WorksheetVarBody else { return nil }
            return column.VarData.VarDataBody.NumericData
        }
    }
}
