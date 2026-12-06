import AppKit
import SwiftUI

struct GraphBrushing {
    let rows: IndexSet
    let update: (IndexSet, Bool) -> Void
    let storeIndicator: () -> Void
    let subset: (Bool) -> Void
}

struct GraphBrushControls: View {
    let brushing: GraphBrushing
    let sourceRows: IndexSet
    @Binding var active: Bool
    @State private var rowText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button(active ? "Завершить выделение" : "Выделить точки") { active.toggle() }
                if !brushing.rows.isEmpty {
                    Text("Выделено строк: \(brushing.rows.count)").monospacedDigit()
                    Menu("Строки") {
                        Button("Записать столбец-индикатор", action: brushing.storeIndicator)
                        Button("Новый лист с выделенными строками") { brushing.subset(true) }
                        Button("Новый лист без выделенных строк") { brushing.subset(false) }
                        Button("Снять выделение") { brushing.update([], false) }
                    }
                }
            }
            if active {
                HStack(spacing: 8) {
                    let row = Int(rowText.trimmingCharacters(in: .whitespaces))
                    TextField("Номер строки", text: $rowText).frame(width: 100)
                    Button("Добавить строку") {
                        if let row { brushing.update(IndexSet(integer: row), true) }
                    }.disabled(row.map(sourceRows.contains) != true)
                }
            }
        }.controlSize(.small).font(.caption)
    }
}

struct GraphBrushOverlay: View {
    let frame: CGRect
    let points: () -> [(row: Int, position: CGPoint)]
    let update: (IndexSet, Bool) -> Void
    @State private var brushBounds: CGRect?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).gesture(gesture)
            if let brushBounds {
                Path(brushBounds).fill(.orange.opacity(0.18)).allowsHitTesting(false)
                Path(brushBounds).stroke(.orange, lineWidth: 1).allowsHitTesting(false)
            }
        }
    }

    private var gesture: some Gesture {
        func bounds(_ event: DragGesture.Value) -> CGRect {
            let a = event.startLocation, b = event.location
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { event in
                if frame.insetBy(dx: -3, dy: -3).contains(event.startLocation) {
                    let region = bounds(event).intersection(frame)
                    brushBounds = region.isNull ? nil : region
                }
            }
            .onEnded { event in
                brushBounds = nil
                guard frame.insetBy(dx: -3, dy: -3).contains(event.startLocation) else { return }
                let target = bounds(event), points = points()
                var selected = IndexSet()
                if max(target.width, target.height) < 4 {
                    var nearest: CGPoint?, distance = CGFloat(8)
                    for (_, point) in points where frame.insetBy(dx: -0.01, dy: -0.01).contains(point) {
                        let radius = hypot(point.x - event.location.x, point.y - event.location.y)
                        if radius < distance { nearest = point; distance = radius }
                    }
                    if let nearest {
                        for (row, point) in points where point == nearest { selected.insert(row) }
                    }
                } else {
                    let region = target.intersection(frame).insetBy(dx: -0.01, dy: -0.01)
                    for (row, point) in points where region.contains(point) { selected.insert(row) }
                }
                let modifiers = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                update(selected, modifiers.contains(.shift))
            }
    }
}
