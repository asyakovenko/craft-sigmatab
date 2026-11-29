import SigmaCore
import SwiftUI

struct AssistantReportCardView: View {
    let card: MinitabProjectGraph.ReportCard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(card.headers.indices, id: \.self) { i in
                    Text(verbatim: card.headers[i]).font(.caption.bold()).foregroundStyle(.secondary)
                        .frame(width: i == 0 ? 110 : i == 1 ? 52 : nil, alignment: .leading)
                }
            }
            ForEach(card.rows.indices, id: \.self) { i in
                Divider()
                let row = card.rows[i]
                HStack(alignment: .top, spacing: 14) {
                    Text(verbatim: row.check).fontWeight(.medium).frame(width: 110, alignment: .leading)
                    Group {
                        if row.status == 4 {
                            Image(systemName: "info.circle.fill").foregroundStyle(.blue)
                                .accessibilityLabel("Информация")
                        } else {
                            Text(verbatim: String(row.status)).accessibilityLabel("Код статуса Minitab \\(row.status)")
                        }
                    }.frame(width: 52, alignment: .leading)
                    Text(verbatim: row.detail.trimmingCharacters(in: .newlines))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
        .textSelection(.enabled)
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
}
