import SigmaCore
import SwiftUI

@ViewBuilder func panelGrid<Content: View>(count: Int, layout: MinitabProjectGraph.IndividualValuePlot.PanelLayout?, columnLimit: Int? = nil,
                                                   @ViewBuilder panel: @escaping (Int) -> Content) -> some View {
    if let layout {
        let requestedColumns = layout.columns ?? Int(ceil(sqrt(Double(count))))
        let columns = min(requestedColumns, columnLimit ?? requestedColumns)
        let rows = columnLimit == nil ? (layout.rows ?? (count + columns - 1) / columns) : (count + columns - 1) / columns
        let horizontal = layout.margin.map { $0 * 480 } ?? 14
        let vertical = layout.margin.map { $0 * 320 } ?? 14
        let minimumWidth = 220 * Double(columns) + horizontal * Double(columns - 1)
        let grid = Grid(alignment: .topLeading, horizontalSpacing: horizontal, verticalSpacing: vertical) {
            ForEach(0..<rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < count {
                            VStack(alignment: .leading, spacing: 5) {
                                panel(index)
                            }
                            .frame(minWidth: 220, maxWidth: .infinity, alignment: .topLeading)
                        } else {
                            Color.clear.frame(minWidth: 220, minHeight: 240).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .frame(minWidth: minimumWidth)
        if columnLimit != nil { grid }
        else {
            ViewThatFits(in: .horizontal) {
                grid
                ScrollView(.horizontal) { grid }
            }
        }
    } else {
        ForEach(0..<count, id: \.self) { index in
            panel(index)
        }
    }
}
