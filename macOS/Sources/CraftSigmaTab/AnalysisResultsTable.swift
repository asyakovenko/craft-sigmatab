import SigmaCore
import SwiftUI

// Preserve the side of the 5% boundary when the table rounds a p-value to 0.05.
func reportedPValue(_ value: Double?, format: (Double?) -> String) -> String {
    let text = format(value)
    guard let value, value.isFinite, value != 0.05, text == format(0.05) else { return text }
    return (value < 0.05 ? "< " : "> ") + text
}

extension MinitabProjectTable {
    func probabilityColumn(generalLinear: Bool) -> Int? {
        if generalLinear { return headers.firstIndex(of: "p") }
        guard title == "Проверка гипотезы" || title == "Критерии равенства дисперсий" else { return nil }
        return headers.firstIndex(of: "p-value")
    }
}

struct AnalysisResultsTable: View {
    @Environment(\.workspacePrintLayout) private var printLayout

    let header: [String]
    let rows: [[String]]
    var scrolls = true
    var selection: Binding<Int>? = nil
    var rowOffset = 0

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
                    if selection != nil {
                        Text("Решение").font(printLayout ? .custom("Helvetica", size: 10).weight(.semibold) : .caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    ForEach(header.indices, id: \.self) { i in
                        Text(header[i]).font(printLayout ? .custom("Helvetica", size: 10).weight(.semibold) : .caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
            }
            ForEach(rows.indices, id: \.self) { i in
                GridRow {
                    if let selection {
                        let index = rowOffset + i
                        Button(String(index + 1)) { selection.wrappedValue = index }
                            .buttonStyle(.bordered)
                            .overlay {
                                if selection.wrappedValue == index {
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                                        .allowsHitTesting(false)
                                }
                            }
                            .accessibilityLabel("Решение \(index + 1)")
                            .accessibilityAddTraits(selection.wrappedValue == index ? .isSelected : [])
                    }
                    ForEach(rows[i].indices, id: \.self) { j in
                        if let selection {
                            Text(rows[i][j]).font(printLayout ? .custom("Helvetica", size: 12) : .callout).monospacedDigit()
                                .onTapGesture { selection.wrappedValue = rowOffset + i }
                        } else {
                            Text(rows[i][j]).font(printLayout ? .custom("Helvetica", size: 12) : .callout).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: !printLayout, vertical: false)
        .padding(12)
    }
}
