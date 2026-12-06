import SigmaCore
import SwiftUI

struct CARTTreeDiagram: View {
    private struct Item: Identifiable {
        let id: Int
        let label: String
        let summary: String
        let rule: String
        let children: [Int]
    }

    private let items: [Item]
    private let positions: [Int: CGPoint]
    private let size: CGSize

    init?(table: MinitabProjectTable) {
        guard table.title == "Узлы дерева", (1...63).contains(table.rows.count) else { return nil }
        var indices: [Cell: Int] = [:]
        for (index, row) in table.rows.enumerated() {
            guard row.count >= 6, row[0] != .missing, indices.updateValue(index + 1, forKey: row[0]) == nil else { return nil }
        }
        let items = table.rows.enumerated().compactMap { index, row -> Item? in
            let namedChildren = row[4...5].filter { $0 != .missing }
            let children = namedChildren.compactMap { indices[$0] }
            guard children.count == namedChildren.count, children.count != 1 else { return nil }
            let label = row[0].number == nil ? row[0].text : "Узел \(row[0].text)"
            return Item(id: index + 1, label: label, summary: "N = \(row[1].text) · \(row[2].text)",
                        rule: row[3].text, children: children)
        }
        guard items.count == table.rows.count else { return nil }
        var x: [Int: CGFloat] = [:], y: [Int: CGFloat] = [1: 48]
        var leaves = 0
        for item in items.reversed() {
            if item.children.isEmpty {
                leaves += 1
                x[item.id] = -CGFloat(leaves) * 164
            } else {
                guard let left = x[item.children[0]], let right = x[item.children[1]] else { return nil }
                x[item.id] = (left + right) / 2
            }
        }
        for item in items {
            guard let parent = y[item.id] else { return nil }
            for child in item.children {
                guard y[child] == nil else { return nil }
                y[child] = parent + 102
            }
        }
        let offset = CGFloat(leaves) * 164 + 82
        positions = Dictionary(uniqueKeysWithValues: items.map {
            ($0.id, CGPoint(x: x[$0.id, default: 0] + offset, y: y[$0.id, default: 0]))
        })
        size = CGSize(width: CGFloat(leaves) * 164, height: (y.values.max() ?? 48) + 48)
        self.items = items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Диаграмма дерева").font(.subheadline)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Path { path in
                        for item in items {
                            guard let parent = positions[item.id] else { continue }
                            for child in item.children {
                                guard let point = positions[child] else { continue }
                                path.move(to: CGPoint(x: parent.x, y: parent.y + 31))
                                path.addLine(to: CGPoint(x: point.x, y: point.y - 31))
                            }
                        }
                    }
                    .stroke(.secondary.opacity(0.7), lineWidth: 1.25)
                    ForEach(items) { item in
                        if let point = positions[item.id] {
                            VStack(spacing: 2) {
                                Text(item.label).font(.caption.weight(.semibold))
                                Text(item.summary).font(.caption.monospacedDigit()).lineLimit(1)
                                Text(item.rule).font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                            }
                            .frame(width: 146, height: 62)
                            .background(.background, in: RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(item.children.isEmpty ? Color.accentColor.opacity(0.65) : Color.secondary.opacity(0.45))
                            }
                            .position(point)
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
            }
            .frame(height: min(size.height, 345))
        }
    }
}
