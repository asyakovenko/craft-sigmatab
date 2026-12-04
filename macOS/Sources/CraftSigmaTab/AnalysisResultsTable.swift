import SwiftUI

struct AnalysisResultsTable: View {
    @Environment(\.workspacePrintLayout) private var printLayout

    let header: [String]
    let rows: [[String]]
    var scrolls = true

    var body: some View {
        Group {
            if scrolls && !printLayout { ScrollView(.horizontal) { cells } }
            else { cells }
        }
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private var cells: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
            if header.contains(where: { !$0.isEmpty }) {
                GridRow {
                    ForEach(header.indices, id: \.self) { i in
                        Text(header[i]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
            }
            ForEach(rows.indices, id: \.self) { i in
                GridRow {
                    ForEach(rows[i].indices, id: \.self) { j in
                        Text(rows[i][j]).font(.callout).monospacedDigit().textSelection(.enabled)
                    }
                }
            }
        }
        .fixedSize(horizontal: !printLayout, vertical: false)
        .padding(12)
    }
}
